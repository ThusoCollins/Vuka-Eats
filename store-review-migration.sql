-- Dash Express administrator store verification and publishing
-- Apply after merchant-dashboard-migration.sql and marketplace-public-listings-migration.sql.

ALTER TABLE public.stores
  ADD COLUMN IF NOT EXISTS publication_review_status text NOT NULL DEFAULT 'pending',
  ADD COLUMN IF NOT EXISTS publication_review_notes text,
  ADD COLUMN IF NOT EXISTS publication_reviewed_by uuid REFERENCES public.users(id),
  ADD COLUMN IF NOT EXISTS publication_reviewed_at timestamptz;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'stores_publication_review_status_check'
      AND conrelid = 'public.stores'::regclass
  ) THEN
    ALTER TABLE public.stores
      ADD CONSTRAINT stores_publication_review_status_check
      CHECK (publication_review_status IN ('pending','approved','changes_requested'));
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_list_stores_for_review()
RETURNS TABLE (
  store_id uuid,
  merchant_id uuid,
  store_name text,
  store_slug text,
  store_description text,
  store_category text,
  store_address text,
  store_phone text,
  delivery_area text,
  is_open boolean,
  is_published boolean,
  publication_review_status text,
  publication_review_notes text,
  publication_reviewed_at timestamptz,
  merchant_name text,
  merchant_contact_person text,
  merchant_contact_email text,
  products jsonb,
  store_hours jsonb
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required';
  END IF;

  RETURN QUERY
  SELECT
    s.id,
    s.merchant_id,
    s.name,
    s.slug,
    s.description,
    s.category,
    s.address,
    s.phone,
    s.delivery_area,
    s.is_open,
    s.is_published,
    s.publication_review_status,
    s.publication_review_notes,
    s.publication_reviewed_at,
    m.trading_name,
    m.contact_person,
    m.contact_email,
    COALESCE((
      SELECT jsonb_agg(
        jsonb_build_object(
          'id', p.id,
          'name', p.name,
          'description', p.description,
          'category', pc.name,
          'price_cents', p.price_cents,
          'image_url', p.image_url,
          'is_available', p.is_available,
          'stock_quantity', p.stock_quantity
        )
        ORDER BY p.created_at DESC
      )
      FROM public.products p
      LEFT JOIN public.product_categories pc ON pc.id = p.category_id
      WHERE p.store_id = s.id
    ), '[]'::jsonb),
    COALESCE((
      SELECT jsonb_agg(
        jsonb_build_object(
          'weekday', sh.weekday,
          'opens_at', sh.opens_at,
          'closes_at', sh.closes_at,
          'is_closed', sh.is_closed
        )
        ORDER BY sh.weekday
      )
      FROM public.store_hours sh
      WHERE sh.store_id = s.id
    ), '[]'::jsonb)
  FROM public.stores s
  JOIN public.merchants m ON m.id = s.merchant_id
  ORDER BY s.created_at DESC;
END;
$$;

REVOKE ALL ON FUNCTION public.admin_list_stores_for_review() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.admin_list_stores_for_review() TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_review_store(
  p_store_id uuid,
  p_decision text,
  p_review_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE
  v_store public.stores%ROWTYPE;
  v_product_count integer;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required';
  END IF;

  IF p_decision NOT IN ('approved','changes_requested','unpublished') THEN
    RAISE EXCEPTION 'Invalid store review decision';
  END IF;

  SELECT * INTO v_store
  FROM public.stores
  WHERE id = p_store_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Store not found';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.merchants m
    WHERE m.id = v_store.merchant_id
      AND m.verification_status = 'approved'
  ) THEN
    RAISE EXCEPTION 'The merchant must be approved before the store can be published';
  END IF;

  IF p_decision = 'approved' THEN
    IF nullif(trim(v_store.name), '') IS NULL
      OR nullif(trim(v_store.category), '') IS NULL
      OR nullif(trim(v_store.address), '') IS NULL
      OR nullif(trim(coalesce(v_store.phone, '')), '') IS NULL
      OR nullif(trim(coalesce(v_store.delivery_area, '')), '') IS NULL THEN
      RAISE EXCEPTION 'Complete the store name, category, address, phone number and delivery area before publishing';
    END IF;

    SELECT count(*) INTO v_product_count
    FROM public.products p
    WHERE p.store_id = p_store_id
      AND p.is_available = true
      AND nullif(trim(p.name), '') IS NOT NULL
      AND p.price_cents > 0;

    IF v_product_count = 0 THEN
      RAISE EXCEPTION 'Add at least one available menu item with a valid price before publishing';
    END IF;
  END IF;

  UPDATE public.stores
  SET is_published = (p_decision = 'approved'),
      publication_review_status = CASE
        WHEN p_decision = 'approved' THEN 'approved'
        WHEN p_decision = 'changes_requested' THEN 'changes_requested'
        ELSE 'pending'
      END,
      publication_review_notes = nullif(trim(coalesce(p_review_notes, '')), ''),
      publication_reviewed_by = auth.uid(),
      publication_reviewed_at = now()
  WHERE id = p_store_id;

  RETURN p_store_id;
END;
$$;

REVOKE ALL ON FUNCTION public.admin_review_store(uuid,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.admin_review_store(uuid,text,text) TO authenticated;

COMMENT ON COLUMN public.stores.publication_review_status IS
  'Administrator review status for the store listing, separate from merchant approval.';

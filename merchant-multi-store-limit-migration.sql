-- Dash Express: allow each approved merchant account to operate up to three stores.
-- Apply in Supabase SQL Editor after merchant-onboarding-migration.sql and merchant-dashboard-migration.sql.

-- Serialize store creation per owner, including inserts made outside the application workflow.
CREATE OR REPLACE FUNCTION public.enforce_merchant_store_limit()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_owner_user_id uuid;
  v_store_count integer;
BEGIN
  SELECT m.owner_user_id
  INTO v_owner_user_id
  FROM public.merchants m
  WHERE m.id = NEW.merchant_id;

  IF v_owner_user_id IS NULL THEN
    RAISE EXCEPTION 'A valid merchant account is required for this store';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(v_owner_user_id::text, 0));

  SELECT count(*)::integer
  INTO v_store_count
  FROM public.stores s
  JOIN public.merchants m ON m.id = s.merchant_id
  WHERE m.owner_user_id = v_owner_user_id;

  IF v_store_count >= 3 THEN
    RAISE EXCEPTION 'Each approved merchant account can operate a maximum of three stores';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS stores_enforce_merchant_store_limit ON public.stores;
CREATE TRIGGER stores_enforce_merchant_store_limit
BEFORE INSERT ON public.stores
FOR EACH ROW
EXECUTE FUNCTION public.enforce_merchant_store_limit();

-- Reuse the owner's existing approved merchant account for every subsequent
-- approved business application. Each application still creates a separately
-- named store and receives its own store record.
CREATE OR REPLACE FUNCTION public.review_merchant_application(
  p_application_id uuid,
  p_decision text,
  p_review_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private
AS $$
DECLARE
  v_app public.merchant_applications%ROWTYPE;
  v_merchant_id uuid;
  v_store_id uuid;
  v_slug text;
  v_store_count integer;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required';
  END IF;

  IF p_decision NOT IN ('approved','rejected','under_review') THEN
    RAISE EXCEPTION 'Invalid application decision';
  END IF;

  SELECT * INTO v_app
  FROM public.merchant_applications
  WHERE id = p_application_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Merchant application not found';
  END IF;

  IF v_app.application_status = 'approved' OR v_app.merchant_id IS NOT NULL THEN
    RAISE EXCEPTION 'This application has already been approved';
  END IF;

  IF p_decision = 'approved' THEN
    PERFORM pg_advisory_xact_lock(hashtextextended(v_app.user_id::text, 0));

    SELECT m.id
    INTO v_merchant_id
    FROM public.merchants m
    WHERE m.owner_user_id = v_app.user_id
      AND m.verification_status = 'approved'
    ORDER BY m.created_at
    LIMIT 1
    FOR UPDATE;

    IF v_merchant_id IS NULL THEN
      INSERT INTO public.merchants (
        owner_user_id, legal_name, trading_name, registration_number,
        verification_status, merchant_type, contact_person, contact_email
      ) VALUES (
        v_app.user_id,
        v_app.business_name,
        v_app.business_name,
        CASE WHEN v_app.registration_status = 'registered' THEN v_app.registration_number ELSE NULL END,
        'approved',
        v_app.merchant_type,
        v_app.contact_person,
        v_app.contact_email
      )
      RETURNING id INTO v_merchant_id;
    END IF;

    SELECT count(*)::integer
    INTO v_store_count
    FROM public.stores s
    JOIN public.merchants m ON m.id = s.merchant_id
    WHERE m.owner_user_id = v_app.user_id;

    IF v_store_count >= 3 THEN
      RAISE EXCEPTION 'This merchant account already operates the maximum of three stores';
    END IF;

    v_slug := trim(both '-' from regexp_replace(lower(v_app.business_name), '[^a-z0-9]+', '-', 'g'));
    IF v_slug = '' THEN v_slug := 'dash-store'; END IF;
    v_slug := left(v_slug, 70) || '-' || left(replace(gen_random_uuid()::text, '-', ''), 8);

    INSERT INTO public.stores (
      merchant_id, name, slug, description, category, address, phone,
      is_open, is_published
    ) VALUES (
      v_merchant_id,
      v_app.business_name,
      v_slug,
      v_app.business_description,
      v_app.food_category,
      concat_ws(', ', v_app.street_address, v_app.area, v_app.city),
      v_app.contact_phone,
      false,
      false
    )
    RETURNING id INTO v_store_id;

    IF v_app.opening_time IS NOT NULL AND v_app.closing_time IS NOT NULL THEN
      INSERT INTO public.store_hours (store_id, weekday, opens_at, closes_at, is_closed)
      SELECT v_store_id,
        CASE day_name
          WHEN 'Sunday' THEN 0 WHEN 'Monday' THEN 1 WHEN 'Tuesday' THEN 2
          WHEN 'Wednesday' THEN 3 WHEN 'Thursday' THEN 4 WHEN 'Friday' THEN 5
          WHEN 'Saturday' THEN 6
        END,
        v_app.opening_time, v_app.closing_time, false
      FROM unnest(v_app.operating_days) AS day_name;
    END IF;

    UPDATE public.users SET role = 'merchant_owner'
    WHERE id = v_app.user_id;
  END IF;

  UPDATE public.merchant_applications
  SET application_status = p_decision,
      review_notes = nullif(trim(coalesce(p_review_notes,'')), ''),
      reviewed_by = auth.uid(),
      reviewed_at = now(),
      merchant_id = v_merchant_id,
      store_id = v_store_id,
      updated_at = now()
  WHERE id = p_application_id;

  RETURN p_application_id;
END;
$$;

REVOKE ALL ON FUNCTION public.review_merchant_application(uuid,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.review_merchant_application(uuid,text,text) TO authenticated;

COMMENT ON FUNCTION public.enforce_merchant_store_limit() IS
  'Enforces a maximum of three stores across all merchant records owned by the same user.';


-- Return only orders belonging to the currently selected store in the
-- multi-store merchant dashboard.
CREATE OR REPLACE FUNCTION public.merchant_get_store_orders(p_store_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_orders jsonb;
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.users
    WHERE id=auth.uid()
      AND role::text IN ('merchant_owner','merchant_staff')
      AND is_active=true
  ) THEN
    RAISE EXCEPTION 'This Dash Express merchant account is inactive or unavailable.';
  END IF;

  IF NOT public.merchant_owns_store(p_store_id) THEN
    RAISE EXCEPTION 'You are not authorised to view orders for this store.';
  END IF;

  SELECT coalesce(jsonb_agg(order_row ORDER BY created_at DESC),'[]'::jsonb)
  INTO v_orders
  FROM (
    SELECT
      o.id,o.order_number,o.status,o.created_at,o.subtotal_cents,
      o.delivery_fee_cents,o.total_cents,o.customer_note,
      coalesce(o.guest_name,'Customer') AS customer_name,
      o.guest_phone AS customer_phone,
      a.address_line,a.city AS delivery_area,a.delivery_instructions,
      coalesce((
        SELECT jsonb_agg(jsonb_build_object(
          'name',oi.product_name_snapshot,
          'quantity',oi.quantity,
          'unit_price_cents',oi.unit_price_cents,
          'line_total_cents',oi.line_total_cents
        ) ORDER BY oi.id)
        FROM public.order_items oi WHERE oi.order_id=o.id
      ),'[]'::jsonb) AS items,
      o.created_at AS sort_created_at
    FROM public.orders o
    LEFT JOIN public.customer_addresses a ON a.id=o.address_id
    WHERE o.store_id=p_store_id
      AND o.status IN ('placed','accepted','preparing','ready_for_pickup','assigned','picked_up','in_transit','cancelled','delivered')
  ) AS order_row;

  RETURN v_orders;
END;
$$;

REVOKE ALL ON FUNCTION public.merchant_get_store_orders(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.merchant_get_store_orders(uuid) TO authenticated;

-- Dash Express public marketplace listings
-- Apply after database-schema.sql and merchant-onboarding-migration.sql.
-- Exposes only published stores from approved merchants and available products.

ALTER TABLE public.stores
  ADD COLUMN IF NOT EXISTS delivery_area text,
  ADD COLUMN IF NOT EXISTS delivery_area_key text;

-- Backfill the delivery area from the merchant's approved application.
WITH store_areas AS (
  SELECT DISTINCT ON (s.id)
    s.id AS store_id,
    ma.area
  FROM public.stores AS s
  JOIN public.merchants AS m ON m.id = s.merchant_id
  JOIN public.merchant_applications AS ma ON ma.user_id = m.owner_user_id
  WHERE s.delivery_area_key IS NULL
    AND (
      ma.store_id = s.id
      OR ma.merchant_id = s.merchant_id
      OR ma.application_status = 'approved'
    )
  ORDER BY s.id, ma.reviewed_at DESC NULLS LAST, ma.submitted_at DESC
)
UPDATE public.stores AS s
SET delivery_area = store_areas.area,
    delivery_area_key = lower(regexp_replace(trim(store_areas.area), '\s+', ' ', 'g'))
FROM store_areas
WHERE s.id = store_areas.store_id;

CREATE OR REPLACE FUNCTION public.set_store_delivery_area_from_application()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_area text;
BEGIN
  IF NEW.delivery_area IS NULL OR trim(NEW.delivery_area) = '' THEN
    SELECT ma.area
      INTO v_area
    FROM public.merchants AS m
    JOIN public.merchant_applications AS ma ON ma.user_id = m.owner_user_id
    WHERE m.id = NEW.merchant_id
    ORDER BY ma.reviewed_at DESC NULLS LAST, ma.submitted_at DESC
    LIMIT 1;

    IF v_area IS NOT NULL THEN
      NEW.delivery_area := v_area;
    END IF;
  END IF;

  IF NEW.delivery_area IS NOT NULL THEN
    NEW.delivery_area_key := lower(regexp_replace(trim(NEW.delivery_area), '\s+', ' ', 'g'));
  ELSE
    NEW.delivery_area_key := NULL;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS stores_set_delivery_area ON public.stores;
CREATE TRIGGER stores_set_delivery_area
BEFORE INSERT OR UPDATE OF merchant_id, delivery_area
ON public.stores
FOR EACH ROW
EXECUTE FUNCTION public.set_store_delivery_area_from_application();

-- SECURITY DEFINER keeps merchant verification details private while allowing
-- the store policy to check approval status safely.
CREATE OR REPLACE FUNCTION public.merchant_is_approved(p_merchant_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.merchants AS m
    WHERE m.id = p_merchant_id
      AND m.verification_status = 'approved'
  );
$$;

REVOKE ALL ON FUNCTION public.merchant_is_approved(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.merchant_is_approved(uuid) TO anon, authenticated;

ALTER TABLE public.stores ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Public can view published approved stores" ON public.stores;
CREATE POLICY "Public can view published approved stores"
ON public.stores
FOR SELECT
TO anon, authenticated
USING (
  is_published = true
  AND public.merchant_is_approved(merchant_id)
);

ALTER TABLE public.products ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Public can view available products in published stores" ON public.products;
CREATE POLICY "Public can view available products in published stores"
ON public.products
FOR SELECT
TO anon, authenticated
USING (
  is_available = true
  AND EXISTS (
    SELECT 1
    FROM public.stores AS s
    WHERE s.id = products.store_id
      AND s.is_published = true
      AND public.merchant_is_approved(s.merchant_id)
  )
);

ALTER TABLE public.product_categories ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Public can view product categories" ON public.product_categories;
CREATE POLICY "Public can view product categories"
ON public.product_categories
FOR SELECT
TO anon, authenticated
USING (true);

GRANT SELECT ON public.stores, public.products, public.product_categories
TO anon, authenticated;

COMMENT ON COLUMN public.stores.delivery_area IS
  'Customer-facing delivery area copied from the merchant application.';
COMMENT ON COLUMN public.stores.delivery_area_key IS
  'Normalised delivery area used for case-insensitive marketplace filtering.';


CREATE INDEX IF NOT EXISTS idx_stores_public_delivery_area
ON public.stores(delivery_area_key)
WHERE is_published = true;

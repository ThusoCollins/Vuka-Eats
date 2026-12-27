-- Dash Express: central delivery-area centre catalogue workflow.
-- Requires radius-based-delivery-eligibility-migration.sql to have been applied.
-- Delivery-area centres belong to the shared catalogue, not to individual stores.
BEGIN;

CREATE OR REPLACE FUNCTION public.admin_list_delivery_area_fees()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE v_result jsonb;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'id',id,
    'area_name',area_name,
    'fee_cents',fee_cents,
    'is_active',is_active,
    'centre_latitude',centre_latitude,
    'centre_longitude',centre_longitude,
    'updated_at',updated_at
  ) ORDER BY area_name),'[]'::jsonb)
  INTO v_result
  FROM public.delivery_area_fees;
  RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.admin_list_delivery_area_fees() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.admin_list_delivery_area_fees() TO authenticated;

COMMIT;

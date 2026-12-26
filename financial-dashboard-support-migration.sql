-- Dash Express financial dashboard support.
-- Read-only settings RPC for authenticated administrators.

CREATE OR REPLACE FUNCTION public.admin_get_financial_settings()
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

  SELECT jsonb_build_object(
    'service_fee_cents',1000,
    'driver_earning_cents',driver_earning_cents,
    'updated_at',updated_at
  )
  INTO v_result
  FROM public.platform_financial_settings
  WHERE singleton=true;

  IF v_result IS NULL THEN
    RAISE EXCEPTION 'Dash Express financial settings have not been configured.';
  END IF;

  RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.admin_get_financial_settings() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.admin_get_financial_settings() TO authenticated;

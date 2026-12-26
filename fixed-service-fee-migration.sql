-- Dash Express fixed service fee migration.
-- Applies to new orders only. Existing orders and their financial ledger entries are not changed.
-- The service fee is R10.00 per order, independent of food subtotal.

CREATE OR REPLACE FUNCTION private.snapshot_order_financial_allocations()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE
  v_driver_earning integer;
BEGIN
  SELECT driver_earning_cents
    INTO v_driver_earning
  FROM public.platform_financial_settings
  WHERE singleton=true;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Dash Express financial settings have not been configured.';
  END IF;

  -- The customer service fee is fixed at R10.00 for every order.
  NEW.service_fee_rate_basis_points := 0;
  NEW.service_fee_cents := 1000;
  NEW.driver_earning_cents_snapshot := v_driver_earning;
  NEW.total_cents := NEW.subtotal_cents + NEW.service_fee_cents + NEW.delivery_fee_cents;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_checkout_fee_quote(
  p_area text,
  p_subtotal_cents integer
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_delivery_fee integer;
  v_service_fee integer := 1000;
BEGIN
  IF p_subtotal_cents IS NULL OR p_subtotal_cents < 0 THEN
    RAISE EXCEPTION 'Invalid food subtotal.';
  END IF;

  SELECT fee_cents INTO v_delivery_fee
  FROM public.delivery_area_fees
  WHERE area_key=lower(regexp_replace(trim(coalesce(p_area,'')), '[[:space:]]+', ' ', 'g'))
    AND is_active=true
  LIMIT 1;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Delivery has not been configured for this area yet.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.platform_financial_settings WHERE singleton=true
  ) THEN
    RAISE EXCEPTION 'Dash Express financial settings have not been configured.';
  END IF;

  RETURN jsonb_build_object(
    'food_subtotal_cents',p_subtotal_cents,
    'service_fee_basis_points',0,
    'service_fee_cents',v_service_fee,
    'delivery_fee_cents',v_delivery_fee,
    'total_cents',p_subtotal_cents+v_service_fee+v_delivery_fee
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_update_financial_settings(
  p_service_fee_basis_points integer,
  p_driver_earning_cents integer
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;
  -- p_service_fee_basis_points is retained for RPC compatibility but is no longer used.
  IF p_driver_earning_cents IS NULL OR p_driver_earning_cents NOT BETWEEN 0 AND 100000 THEN
    RAISE EXCEPTION 'Driver earnings must be between R0.00 and R1,000.00 per delivery.';
  END IF;

  UPDATE public.platform_financial_settings
  SET service_fee_basis_points=0,
      driver_earning_cents=p_driver_earning_cents,
      updated_at=now(),
      updated_by=auth.uid()
  WHERE singleton=true;

  RETURN true;
END;
$$;

COMMENT ON COLUMN public.orders.service_fee_rate_basis_points IS
  'Legacy percentage field. New orders use a fixed R10.00 service fee.';


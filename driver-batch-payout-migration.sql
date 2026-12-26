-- Dash Express: batch driver payout recording
-- Allows an administrator to record one bank transfer against all
-- currently outstanding completed deliveries for a selected driver.

CREATE OR REPLACE FUNCTION public.admin_mark_driver_payout_paid(
  p_driver_id uuid,
  p_payout_reference text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE
  v_count integer;
  v_total integer;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;

  IF p_driver_id IS NULL THEN
    RAISE EXCEPTION 'Select a driver.';
  END IF;

  IF length(trim(coalesce(p_payout_reference,''))) < 2 THEN
    RAISE EXCEPTION 'Enter the bank transfer or payout reference.';
  END IF;

  WITH paid AS (
    UPDATE public.driver_earnings
    SET status='paid',
        paid_at=now(),
        payout_reference=trim(p_payout_reference)
    WHERE driver_id=p_driver_id
      AND status='outstanding'
    RETURNING order_id,amount_cents
  ),
  totals AS (
    SELECT count(*)::integer AS delivery_count,
           coalesce(sum(amount_cents),0)::integer AS total_cents
    FROM paid
  ),
  ledger_update AS (
    UPDATE public.order_financial_ledger l
    SET driver_payout_state='paid',updated_at=now()
    FROM paid p
    WHERE l.order_id=p.order_id
    RETURNING l.order_id
  )
  SELECT delivery_count,total_cents
  INTO v_count,v_total
  FROM totals;

  IF v_count=0 THEN
    RAISE EXCEPTION 'This driver has no outstanding completed deliveries to pay.';
  END IF;

  RETURN jsonb_build_object(
    'driver_id',p_driver_id,
    'deliveries_paid',v_count,
    'total_paid_cents',v_total,
    'payout_reference',trim(p_payout_reference)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.admin_mark_driver_payout_paid(uuid,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.admin_mark_driver_payout_paid(uuid,text) TO authenticated;

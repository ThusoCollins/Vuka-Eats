-- Dash Express: exclude the fixed service fee from manual EFT refunds.
-- Refunds cover the food subtotal and delivery fee only.
-- Apply after order-cancellation-refunds-migration.sql.

CREATE OR REPLACE FUNCTION private.create_order_refund_request(
  p_order_id uuid,
  p_reason text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_payment public.payments%ROWTYPE;
  v_order public.orders%ROWTYPE;
  v_refund_amount integer;
BEGIN
  SELECT * INTO v_order
  FROM public.orders
  WHERE id=p_order_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN;
  END IF;

  -- The customer receives the food subtotal and delivery fee.
  -- The fixed Dash Express service fee is non-refundable.
  v_refund_amount := coalesce(v_order.subtotal_cents,0)
                   + coalesce(v_order.delivery_fee_cents,0);

  IF v_refund_amount <= 0 THEN
    RETURN;
  END IF;

  SELECT * INTO v_payment
  FROM public.payments
  WHERE order_id=p_order_id AND provider='manual_eft'
  FOR UPDATE;

  IF NOT FOUND OR v_payment.status<>'paid' THEN
    RETURN;
  END IF;

  INSERT INTO public.order_refunds(order_id,payment_id,amount_cents,reason)
  VALUES(
    p_order_id,
    v_payment.id,
    v_refund_amount,
    left(trim(coalesce(p_reason,'Cancellation refund. Service fee is non-refundable.')),500)
  )
  ON CONFLICT(order_id) DO NOTHING;
END;
$$;

-- Correct any refund requests that are still pending.
-- Completed refunds are not changed.
UPDATE public.order_refunds r
SET amount_cents = o.subtotal_cents + o.delivery_fee_cents,
    reason = CASE
      WHEN position('service fee is non-refundable' IN lower(r.reason)) > 0
        THEN r.reason
      ELSE left(r.reason || ' Service fee is non-refundable.',500)
    END
FROM public.orders o
WHERE o.id=r.order_id
  AND r.status='pending'
  AND o.subtotal_cents + o.delivery_fee_cents > 0;

COMMENT ON FUNCTION private.create_order_refund_request(uuid,text) IS
  'Creates a manual EFT refund request for food subtotal plus delivery fee only. The fixed Dash Express service fee is non-refundable.';

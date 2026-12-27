-- Dash Express: measure the 15-minute customer cancellation window from order placement.
-- Apply after customer-refund-request-workflow-migration.sql.
-- This replaces only the cancellation RPC; existing function permissions are preserved.

CREATE OR REPLACE FUNCTION public.cancel_customer_order(
  p_tracking_token uuid,
  p_reason text DEFAULT NULL
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE
  v_order public.orders%ROWTYPE;
  v_payment public.payments%ROWTYPE;
  v_reason text;
BEGIN
  IF p_tracking_token IS NULL THEN
    RAISE EXCEPTION 'A valid order tracking code is required.';
  END IF;

  SELECT * INTO v_order
  FROM public.orders
  WHERE guest_access_token=p_tracking_token
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'No order was found for that tracking code.';
  END IF;

  IF v_order.status='pending_payment' THEN
    v_reason := 'Customer cancelled before EFT payment was verified.';
    UPDATE public.orders SET status='cancelled',updated_at=now() WHERE id=v_order.id;
    UPDATE public.products p
    SET stock_quantity=p.stock_quantity+oi.quantity
    FROM public.order_items oi
    WHERE oi.order_id=v_order.id AND oi.product_id=p.id AND p.stock_quantity IS NOT NULL;
    UPDATE public.payments SET status='failed'
    WHERE order_id=v_order.id AND provider='manual_eft' AND status='pending';
    UPDATE public.order_financial_ledger SET payment_state='failed',updated_at=now()
    WHERE order_id=v_order.id AND payment_state='pending';

  ELSIF v_order.status='placed' THEN
    SELECT * INTO v_payment
    FROM public.payments
    WHERE order_id=v_order.id AND provider='manual_eft'
    FOR UPDATE;

    IF NOT FOUND OR v_payment.status<>'paid' OR v_payment.verified_at IS NULL THEN
      RAISE EXCEPTION 'This paid order is not eligible for a cancellation request.';
    END IF;

    IF now() < v_order.created_at + interval '15 minutes' THEN
      RAISE EXCEPTION 'You can request cancellation 15 minutes after placing your order.';
    END IF;

    IF length(trim(coalesce(p_reason,''))) NOT BETWEEN 3 AND 500 THEN
      RAISE EXCEPTION 'Select a cancellation reason before submitting your request.';
    END IF;

    v_reason := 'Customer requested cancellation after the merchant acceptance window. Reason: '||trim(p_reason);
    PERFORM private.create_order_refund_request(
      v_order.id,
      trim(p_reason)
    );

    UPDATE public.orders SET status='cancelled',updated_at=now() WHERE id=v_order.id;
    UPDATE public.products p
    SET stock_quantity=p.stock_quantity+oi.quantity
    FROM public.order_items oi
    WHERE oi.order_id=v_order.id AND oi.product_id=p.id AND p.stock_quantity IS NOT NULL;

  ELSE
    RAISE EXCEPTION 'This order cannot be cancelled online. If the order has already been accepted, contact Dash Express for assistance.';
  END IF;

  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  VALUES(v_order.id,auth.uid(),v_order.status,'cancelled',v_reason);

  RETURN true;
END;
$$;

COMMENT ON FUNCTION public.cancel_customer_order(uuid,text) IS
  'Cancels unpaid pending EFT orders immediately. For paid placed orders, permits a customer cancellation request only 15 minutes after orders.created_at, provided the merchant has not accepted the order.';

-- Dash Express order cancellation and manual EFT refund controls
-- Apply after customer-order-cancellation-migration.sql and manual-eft-payments-migration.sql.
-- Refunds are recorded only after an administrator has sent the bank transfer.

CREATE TABLE IF NOT EXISTS public.order_refunds (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id uuid NOT NULL UNIQUE REFERENCES public.orders(id) ON DELETE RESTRICT,
  payment_id uuid NOT NULL UNIQUE REFERENCES public.payments(id) ON DELETE RESTRICT,
  amount_cents integer NOT NULL CHECK (amount_cents > 0),
  reason text NOT NULL,
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','refunded')),
  requested_at timestamptz NOT NULL DEFAULT now(),
  refunded_at timestamptz,
  bank_transfer_reference text,
  recorded_by uuid REFERENCES public.users(id),
  CHECK (
    (status='pending' AND refunded_at IS NULL AND bank_transfer_reference IS NULL AND recorded_by IS NULL)
    OR
    (status='refunded' AND refunded_at IS NOT NULL AND bank_transfer_reference IS NOT NULL AND recorded_by IS NOT NULL)
  )
);

CREATE INDEX IF NOT EXISTS order_refunds_status_requested_idx
  ON public.order_refunds(status,requested_at);

ALTER TABLE public.order_refunds ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.order_refunds FROM anon,authenticated;

CREATE OR REPLACE FUNCTION private.create_order_refund_request(
  p_order_id uuid,
  p_reason text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE v_payment public.payments%ROWTYPE;
BEGIN
  SELECT * INTO v_payment
  FROM public.payments
  WHERE order_id=p_order_id AND provider='manual_eft'
  FOR UPDATE;

  IF NOT FOUND OR v_payment.status<>'paid' THEN
    RETURN;
  END IF;

  INSERT INTO public.order_refunds(order_id,payment_id,amount_cents,reason)
  VALUES(p_order_id,v_payment.id,v_refund_amount,left(trim(p_reason),500))
  ON CONFLICT(order_id) DO NOTHING;
END;
$$;

CREATE OR REPLACE FUNCTION public.cancel_customer_order(p_tracking_token uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE
  v_order public.orders%ROWTYPE;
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

  IF v_order.status NOT IN ('pending_payment','placed') THEN
    RAISE EXCEPTION 'This order can no longer be cancelled online. Contact Dash Express for assistance.';
  END IF;

  v_reason := CASE
    WHEN v_order.status='pending_payment' THEN 'Customer cancelled before EFT payment was verified.'
    ELSE 'Customer cancelled before merchant acceptance.'
  END;

  UPDATE public.orders SET status='cancelled',updated_at=now() WHERE id=v_order.id;

  UPDATE public.products p
  SET stock_quantity=p.stock_quantity+oi.quantity
  FROM public.order_items oi
  WHERE oi.order_id=v_order.id AND oi.product_id=p.id AND p.stock_quantity IS NOT NULL;

  UPDATE public.payments SET status='failed'
  WHERE order_id=v_order.id AND provider='manual_eft' AND status='pending';

  UPDATE public.order_financial_ledger SET payment_state='failed',updated_at=now()
  WHERE order_id=v_order.id AND payment_state='pending';

  PERFORM private.create_order_refund_request(v_order.id,'Customer cancellation. Refund food subtotal and delivery fee; service fee is non-refundable.');

  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  VALUES(v_order.id,auth.uid(),v_order.status,'cancelled',v_reason);

  RETURN true;
END;
$$;

CREATE OR REPLACE FUNCTION public.merchant_update_order_status(
  p_order_id uuid,
  p_new_status text,
  p_note text DEFAULT NULL
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE
  v_order public.orders%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required.'; END IF;

  SELECT o.* INTO v_order
  FROM public.orders o
  JOIN public.stores s ON s.id=o.store_id
  JOIN public.merchants m ON m.id=s.merchant_id
  WHERE o.id=p_order_id AND m.owner_user_id=auth.uid()
  FOR UPDATE OF o;

  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found for this merchant.'; END IF;

  IF NOT (
    (v_order.status='placed' AND p_new_status IN ('accepted','cancelled'))
    OR (v_order.status='accepted' AND p_new_status IN ('preparing','cancelled'))
    OR (v_order.status='preparing' AND p_new_status='ready_for_pickup')
  ) THEN
    RAISE EXCEPTION 'This order cannot be moved to that status.';
  END IF;

  IF p_new_status='cancelled' THEN
    UPDATE public.products p
    SET stock_quantity=p.stock_quantity+oi.quantity
    FROM public.order_items oi
    WHERE oi.order_id=v_order.id AND oi.product_id=p.id AND p.stock_quantity IS NOT NULL;

    PERFORM private.create_order_refund_request(
      v_order.id,
      'Food business cancelled the order. Refund food subtotal and delivery fee; service fee is non-refundable.'
    );
  END IF;

  UPDATE public.orders SET status=p_new_status::order_status,updated_at=now()
  WHERE id=v_order.id;

  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  VALUES(v_order.id,auth.uid(),v_order.status,p_new_status::order_status,
    coalesce(nullif(trim(coalesce(p_note,'')),''),CASE WHEN p_new_status='cancelled' THEN 'Food business cancelled the order.' ELSE NULL END));

  RETURN true;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_list_pending_order_refunds()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE v_result jsonb;
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'refund_id',r.id,
    'order_id',r.order_id,
    'order_number',o.order_number,
    'customer_name',coalesce(o.guest_name,'Customer'),
    'customer_phone',o.guest_phone,
    'store_name',s.name,
    'amount_cents',r.amount_cents,
    'reason',r.reason,
    'requested_at',r.requested_at,
    'payment_reference',p.provider_reference
  ) ORDER BY r.requested_at),'[]'::jsonb)
  INTO v_result
  FROM public.order_refunds r
  JOIN public.orders o ON o.id=r.order_id
  JOIN public.stores s ON s.id=o.store_id
  JOIN public.payments p ON p.id=r.payment_id
  WHERE r.status='pending';

  RETURN v_result;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_mark_order_refund_paid(
  p_refund_id uuid,
  p_bank_transfer_reference text
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE
  v_refund public.order_refunds%ROWTYPE;
  v_payment_id uuid;
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;
  IF length(trim(coalesce(p_bank_transfer_reference,''))) NOT BETWEEN 2 AND 120 THEN
    RAISE EXCEPTION 'Enter the bank transfer reference for the completed refund.';
  END IF;

  SELECT * INTO v_refund FROM public.order_refunds
  WHERE id=p_refund_id FOR UPDATE;

  IF NOT FOUND OR v_refund.status<>'pending' THEN
    RAISE EXCEPTION 'Pending refund not found. Refresh the list.';
  END IF;

  UPDATE public.payments
  SET status='refunded'
  WHERE id=v_refund.payment_id AND status='paid'
  RETURNING id INTO v_payment_id;

  IF v_payment_id IS NULL THEN
    RAISE EXCEPTION 'The associated EFT payment is not in paid status. Review the payment before recording a refund.';
  END IF;

  UPDATE public.order_refunds
  SET status='refunded',
      refunded_at=now(),
      bank_transfer_reference=trim(p_bank_transfer_reference),
      recorded_by=auth.uid()
  WHERE id=p_refund_id;

  UPDATE public.order_financial_ledger
  SET payment_state='refunded',updated_at=now()
  WHERE order_id=v_refund.order_id;

  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  SELECT o.id,auth.uid(),o.status,o.status,
    'EFT refund (food subtotal and delivery fee; service fee excluded) transferred to customer. Bank reference: '||trim(p_bank_transfer_reference)
  FROM public.orders o WHERE o.id=v_refund.order_id;

  RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION private.create_order_refund_request(uuid,text) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.cancel_customer_order(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.merchant_update_order_status(uuid,text,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_list_pending_order_refunds() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_mark_order_refund_paid(uuid,text) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.cancel_customer_order(uuid) TO anon,authenticated;
GRANT EXECUTE ON FUNCTION public.merchant_update_order_status(uuid,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_list_pending_order_refunds() TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_mark_order_refund_paid(uuid,text) TO authenticated;

COMMENT ON TABLE public.order_refunds IS
  'Full manual EFT refunds requested after a paid order is cancelled. Status changes to refunded only after an administrator records the completed bank transfer.';

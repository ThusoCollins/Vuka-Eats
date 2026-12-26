-- Dash Express customer cancellation requests, 15-minute merchant acceptance window,
-- and customer-visible refund approval/completion statuses.
-- Apply after refund-service-fee-exclusion-migration.sql.

ALTER TABLE public.order_refunds
  ADD COLUMN IF NOT EXISTS approved_at timestamptz,
  ADD COLUMN IF NOT EXISTS approved_by uuid REFERENCES public.users(id);

DO $$
DECLARE c record;
BEGIN
  FOR c IN
    SELECT conname
    FROM pg_constraint
    WHERE conrelid='public.order_refunds'::regclass AND contype='c'
  LOOP
    EXECUTE format('ALTER TABLE public.order_refunds DROP CONSTRAINT %I',c.conname);
  END LOOP;
END;
$$;

UPDATE public.order_refunds
SET approved_at=coalesce(approved_at,refunded_at),
    approved_by=coalesce(approved_by,recorded_by)
WHERE status='refunded';

ALTER TABLE public.order_refunds
  ADD CONSTRAINT order_refunds_amount_positive CHECK(amount_cents>0),
  ADD CONSTRAINT order_refunds_status_check CHECK(status IN ('pending','approved','refunded')),
  ADD CONSTRAINT order_refunds_lifecycle_check CHECK(
    (status='pending' AND approved_at IS NULL AND approved_by IS NULL AND refunded_at IS NULL AND bank_transfer_reference IS NULL AND recorded_by IS NULL)
    OR
    (status='approved' AND approved_at IS NOT NULL AND approved_by IS NOT NULL AND refunded_at IS NULL AND bank_transfer_reference IS NULL AND recorded_by IS NULL)
    OR
    (status='refunded' AND approved_at IS NOT NULL AND approved_by IS NOT NULL AND refunded_at IS NOT NULL AND bank_transfer_reference IS NOT NULL AND recorded_by IS NOT NULL)
  );

-- Remove the earlier one-argument RPC so it cannot bypass the 15-minute rule.
DROP FUNCTION IF EXISTS public.cancel_customer_order(uuid);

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

    IF now() < v_payment.verified_at + interval '15 minutes' THEN
      RAISE EXCEPTION 'You can request cancellation 15 minutes after Dash Express verifies your payment and releases the order to the food business.';
    END IF;

    IF length(trim(coalesce(p_reason,''))) NOT BETWEEN 3 AND 500 THEN
      RAISE EXCEPTION 'Select a cancellation reason before submitting your request.';
    END IF;

    v_reason := 'Customer requested cancellation after the merchant acceptance window. Reason: '||trim(p_reason);
    PERFORM private.create_order_refund_request(
      v_order.id,
      'Customer reason: '||trim(p_reason)||'. Refund includes food subtotal and delivery fee; service fee is non-refundable.'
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
    'status',r.status,
    'requested_at',r.requested_at,
    'approved_at',r.approved_at,
    'payment_reference',p.provider_reference
  ) ORDER BY CASE r.status WHEN 'pending' THEN 0 ELSE 1 END,r.requested_at),'[]'::jsonb)
  INTO v_result
  FROM public.order_refunds r
  JOIN public.orders o ON o.id=r.order_id
  JOIN public.stores s ON s.id=o.store_id
  JOIN public.payments p ON p.id=r.payment_id
  WHERE r.status IN ('pending','approved');

  RETURN v_result;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_approve_order_refund(p_refund_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE v_refund public.order_refunds%ROWTYPE;
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;

  SELECT * INTO v_refund FROM public.order_refunds
  WHERE id=p_refund_id FOR UPDATE;

  IF NOT FOUND OR v_refund.status<>'pending' THEN
    RAISE EXCEPTION 'Pending refund request not found. Refresh the list.';
  END IF;

  UPDATE public.order_refunds
  SET status='approved',approved_at=now(),approved_by=auth.uid()
  WHERE id=p_refund_id;

  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  SELECT o.id,auth.uid(),o.status,o.status,'Customer refund request approved. Refund amount: '||
    to_char(v_refund.amount_cents/100.0,'FM999999990.00')||' ZAR. Bank transfer still required.'
  FROM public.orders o WHERE o.id=v_refund.order_id;

  RETURN true;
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

  IF NOT FOUND OR v_refund.status<>'approved' THEN
    RAISE EXCEPTION 'Approved refund not found. Approve the request before recording the transfer.';
  END IF;

  UPDATE public.payments SET status='refunded'
  WHERE id=v_refund.payment_id AND status='paid'
  RETURNING id INTO v_payment_id;

  IF v_payment_id IS NULL THEN
    RAISE EXCEPTION 'The associated EFT payment is not in paid status. Review the payment before recording a refund.';
  END IF;

  UPDATE public.order_refunds
  SET status='refunded',refunded_at=now(),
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

CREATE OR REPLACE FUNCTION public.get_customer_order_status(p_tracking_token uuid)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT jsonb_build_object(
    'order_number',o.order_number,
    'status',o.status,
    'updated_at',o.updated_at,
    'created_at',o.created_at,
    'store_name',s.name,
    'total_cents',o.total_cents,
    'payment_method',o.payment_method,
    'payment_status',pay.status,
    'payment_reference',pay.provider_reference,
    'bank_statement_reference',pay.bank_statement_reference,
    'payment_verified_at',pay.verified_at,
    'refund',CASE WHEN r.id IS NULL THEN NULL ELSE jsonb_build_object(
      'status',r.status,
      'amount_cents',r.amount_cents,
      'reason',r.reason,
      'requested_at',r.requested_at,
      'approved_at',r.approved_at,
      'refunded_at',r.refunded_at,
      'bank_transfer_reference',r.bank_transfer_reference
    ) END,
    'eft_bank_details',CASE WHEN pay.status='pending' THEN public.get_public_eft_bank_details() ELSE NULL END,
    'delivery_pin',CASE WHEN o.status IN ('assigned','picked_up','in_transit') THEN o.delivery_pin ELSE NULL END,
    'items',coalesce((
      SELECT jsonb_agg(jsonb_build_object('name',oi.product_name_snapshot,'quantity',oi.quantity) ORDER BY oi.id)
      FROM public.order_items oi WHERE oi.order_id=o.id
    ),'[]'::jsonb),
    'events',coalesce((
      SELECT jsonb_agg(jsonb_build_object('from_status',oe.from_status,'to_status',oe.to_status,'created_at',oe.created_at) ORDER BY oe.created_at,oe.id)
      FROM public.order_events oe WHERE oe.order_id=o.id
    ),'[]'::jsonb)
  )
  FROM public.orders o
  JOIN public.stores s ON s.id=o.store_id
  LEFT JOIN public.payments pay ON pay.order_id=o.id AND pay.provider='manual_eft'
  LEFT JOIN public.order_refunds r ON r.order_id=o.id
  WHERE o.guest_access_token=p_tracking_token
  LIMIT 1;
$$;

REVOKE ALL ON FUNCTION public.cancel_customer_order(uuid,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_list_pending_order_refunds() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_approve_order_refund(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_mark_order_refund_paid(uuid,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_customer_order_status(uuid) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.cancel_customer_order(uuid,text) TO anon,authenticated;
GRANT EXECUTE ON FUNCTION public.admin_list_pending_order_refunds() TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_approve_order_refund(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_mark_order_refund_paid(uuid,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_customer_order_status(uuid) TO anon,authenticated;

COMMENT ON TABLE public.order_refunds IS
  'Manual EFT refund requests with separate pending, approved and refunded states. Refund amount excludes the fixed Dash Express service fee.';

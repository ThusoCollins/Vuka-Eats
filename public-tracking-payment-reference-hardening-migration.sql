-- Remove the internal bank statement reconciliation reference from public order tracking.
-- Preserve the existing tracking response, delivery PIN visibility, refund details,
-- function security context, and execute permissions.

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

REVOKE ALL ON FUNCTION public.get_customer_order_status(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_customer_order_status(uuid) TO anon,authenticated;

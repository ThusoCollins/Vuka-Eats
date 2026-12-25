-- Dash Express customer order timeline
-- Apply after delivery-pin-tracking-migration.sql.
-- Keeps the existing tracking token as the access credential and returns
-- the recorded order_events in chronological order.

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
    'delivery_pin',o.delivery_pin,
    'items',coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'name',oi.product_name_snapshot,
        'quantity',oi.quantity
      ) ORDER BY oi.id)
      FROM public.order_items oi WHERE oi.order_id=o.id
    ),'[]'::jsonb),
    'events',coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'from_status',oe.from_status,
        'to_status',oe.to_status,
        'created_at',oe.created_at
      ) ORDER BY oe.created_at,oe.id)
      FROM public.order_events oe
      WHERE oe.order_id=o.id
    ),'[]'::jsonb)
  )
  FROM public.orders o
  JOIN public.stores s ON s.id=o.store_id
  WHERE o.guest_access_token=p_tracking_token
  LIMIT 1;
$$;

REVOKE ALL ON FUNCTION public.get_customer_order_status(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_customer_order_status(uuid) TO anon,authenticated;

COMMENT ON FUNCTION public.get_customer_order_status(uuid) IS
  'Returns order status, items, delivery PIN and chronological status events to a holder of the order tracking token.';

-- Dash Express: release the customer delivery PIN only after a driver accepts the delivery.
-- Apply in Supabase SQL Editor after delivery-pin-tracking-migration.sql.
-- The PIN remains hidden while the food business prepares the order and after delivery ends.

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
    'store_name',s.name,
    'total_cents',o.total_cents,
    'delivery_pin',CASE
      WHEN o.status IN ('assigned','picked_up','in_transit') THEN o.delivery_pin
      ELSE NULL
    END,
    'items',coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'name',oi.product_name_snapshot,
        'quantity',oi.quantity
      ) ORDER BY oi.id)
      FROM public.order_items oi WHERE oi.order_id=o.id
    ),'[]'::jsonb)
  )
  FROM public.orders o
  JOIN public.stores s ON s.id=o.store_id
  WHERE o.guest_access_token=p_tracking_token
  LIMIT 1;
$$;

REVOKE ALL ON FUNCTION public.get_customer_order_status(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_customer_order_status(uuid) TO anon,authenticated;

COMMENT ON COLUMN public.orders.delivery_pin IS
  'Six-digit customer delivery PIN. Exposed through the tracking RPC only after a driver accepts the delivery and until delivery is completed.';

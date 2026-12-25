-- Dash Express: restore order dates and event history on the customer tracking RPC.
-- Apply in Supabase SQL Editor after delivery-pin-release-migration.sql.
-- Preserves the PIN release rule introduced by that migration.

CREATE OR REPLACE FUNCTION public.get_customer_order_status(p_tracking_token uuid)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT jsonb_build_object(
    'order_number', o.order_number,
    'status', o.status,
    'created_at', o.created_at,
    'updated_at', o.updated_at,
    'store_name', s.name,
    'total_cents', o.total_cents,
    'delivery_pin', CASE
      WHEN o.status IN ('assigned', 'picked_up', 'in_transit') THEN o.delivery_pin
      ELSE NULL
    END,
    'events', coalesce((
      SELECT jsonb_agg(
        jsonb_build_object(
          'to_status', oe.to_status,
          'created_at', oe.created_at
        )
        ORDER BY oe.created_at ASC
      )
      FROM public.order_events oe
      WHERE oe.order_id = o.id
    ), '[]'::jsonb),
    'items', coalesce((
      SELECT jsonb_agg(
        jsonb_build_object(
          'name', oi.product_name_snapshot,
          'quantity', oi.quantity
        )
        ORDER BY oi.id
      )
      FROM public.order_items oi
      WHERE oi.order_id = o.id
    ), '[]'::jsonb)
  )
  FROM public.orders o
  JOIN public.stores s ON s.id = o.store_id
  WHERE o.guest_access_token = p_tracking_token
  LIMIT 1;
$$;

REVOKE ALL ON FUNCTION public.get_customer_order_status(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_customer_order_status(uuid) TO anon, authenticated;

-- Dash Express customer account order history
-- Apply in Supabase SQL Editor after customer-orders-migration.sql
-- and delivery-pin-tracking-migration.sql.

CREATE INDEX IF NOT EXISTS orders_customer_history_idx
  ON public.orders(customer_id, created_at DESC)
  WHERE customer_id IS NOT NULL;

CREATE OR REPLACE FUNCTION public.get_my_customer_orders()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT coalesce(
    jsonb_agg(order_row ORDER BY order_created_at DESC),
    '[]'::jsonb
  )
  FROM (
    SELECT
      jsonb_build_object(
        'id', o.id,
        'order_number', o.order_number,
        'status', o.status,
        'created_at', o.created_at,
        'updated_at', o.updated_at,
        'store_name', s.name,
        'subtotal_cents', o.subtotal_cents,
        'delivery_fee_cents', o.delivery_fee_cents,
        'service_fee_cents', o.service_fee_cents,
        'discount_cents', o.discount_cents,
        'total_cents', o.total_cents,
        'delivery_area', coalesce(o.delivery_area, a.city),
        'address_line', a.address_line,
        'delivery_instructions', o.delivery_instructions,
        'delivery_pin', o.delivery_pin,
        'tracking_token', o.guest_access_token,
        'items', coalesce((
          SELECT jsonb_agg(
            jsonb_build_object(
              'name', oi.product_name_snapshot,
              'quantity', oi.quantity,
              'unit_price_cents', oi.unit_price_cents,
              'line_total_cents', oi.line_total_cents
            ) ORDER BY oi.id
          )
          FROM public.order_items oi
          WHERE oi.order_id = o.id
        ), '[]'::jsonb)
      ) AS order_row,
      o.created_at AS order_created_at
    FROM public.orders o
    JOIN public.stores s ON s.id = o.store_id
    LEFT JOIN public.customer_addresses a ON a.id = o.address_id
    WHERE o.customer_id = auth.uid()
    ORDER BY o.created_at DESC
    LIMIT 50
  ) customer_orders;
$$;

REVOKE ALL ON FUNCTION public.get_my_customer_orders() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_my_customer_orders() TO authenticated;

-- Restrict customer account history to the intended delivery PIN release window.
-- The PIN is returned only after a driver has been assigned.
-- Existing customer ownership and role checks remain unchanged.

CREATE OR REPLACE FUNCTION public.get_my_customer_orders()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE
  v_orders jsonb;
BEGIN
  IF auth.uid() IS NULL OR NOT private.is_customer_account(auth.uid()) THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'DASH_CUSTOMER_ACCOUNT_REQUIRED';
  END IF;

  SELECT coalesce(jsonb_agg(order_row ORDER BY order_created_at DESC), '[]'::jsonb)
  INTO v_orders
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
        'delivery_pin', CASE
          WHEN o.status IN ('assigned', 'picked_up', 'in_transit') THEN o.delivery_pin
          ELSE NULL
        END,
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

  RETURN v_orders;
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_customer_orders() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_customer_orders() TO authenticated;

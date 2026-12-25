-- Dash Express customer order cancellation
-- Customers may cancel only while an order is still awaiting merchant acceptance.
-- The tracking token acts as the private order-access credential for guest and account orders.

CREATE OR REPLACE FUNCTION public.cancel_customer_order(p_tracking_token uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_order_id uuid;
  v_status public.order_status;
BEGIN
  IF p_tracking_token IS NULL THEN
    RAISE EXCEPTION 'A valid order tracking code is required.';
  END IF;

  SELECT id,status
  INTO v_order_id,v_status
  FROM public.orders
  WHERE guest_access_token=p_tracking_token
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'No order was found for that tracking code.';
  END IF;

  IF v_status <> 'placed' THEN
    RAISE EXCEPTION 'This order can no longer be cancelled online. Contact the food business directly for assistance.';
  END IF;

  UPDATE public.orders
  SET status='cancelled',updated_at=now()
  WHERE id=v_order_id;

  -- Restore finite menu stock that was reserved when the order was placed.
  UPDATE public.products p
  SET stock_quantity=p.stock_quantity+oi.quantity
  FROM public.order_items oi
  WHERE oi.order_id=v_order_id
    AND oi.product_id=p.id
    AND p.stock_quantity IS NOT NULL;

  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  VALUES(v_order_id,auth.uid(),'placed','cancelled','Customer cancelled before merchant acceptance.');

  RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION public.cancel_customer_order(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.cancel_customer_order(uuid) TO anon,authenticated;

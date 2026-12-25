-- Dash Express customer PIN verification and tracking-page display
-- Stores the six-digit PIN so the customer can retrieve it from order tracking.
-- Anyone with the tracking code can view the PIN, as requested.
-- Apply in Supabase SQL Editor after customer-orders-migration.sql and driver-fulfilment-migration.sql.

CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;

ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS delivery_pin_hash text,
  ADD COLUMN IF NOT EXISTS delivery_pin text,
  ADD COLUMN IF NOT EXISTS delivery_pin_verified_at timestamptz,
  ADD COLUMN IF NOT EXISTS delivery_pin_attempts integer NOT NULL DEFAULT 0 CHECK (delivery_pin_attempts >= 0);

-- Recreate checkout so every new order receives a random six-digit customer PIN.
CREATE OR REPLACE FUNCTION public.place_customer_order(
  p_customer_name text,
  p_customer_phone text,
  p_customer_email text,
  p_address_line text,
  p_delivery_area text,
  p_delivery_instructions text,
  p_latitude numeric,
  p_longitude numeric,
  p_items jsonb,
  p_customer_note text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_store_id uuid;
  v_store public.stores%ROWTYPE;
  v_product public.products%ROWTYPE;
  v_item jsonb;
  v_lines jsonb := '[]'::jsonb;
  v_qty integer;
  v_product_id uuid;
  v_subtotal integer := 0;
  v_delivery_fee integer := 0;
  v_address_id uuid;
  v_order_id uuid;
  v_order_number bigint;
  v_token uuid;
  v_random bytea := gen_random_bytes(4);
  v_pin text := lpad(mod(
    get_byte(v_random,0)::bigint*16777216 + get_byte(v_random,1)::bigint*65536 +
    get_byte(v_random,2)::bigint*256 + get_byte(v_random,3)::bigint,1000000
  )::text,6,'0');
  v_pin_hash text;
  v_name text := trim(coalesce(p_customer_name,''));
  v_phone text := trim(coalesce(p_customer_phone,''));
  v_email text := nullif(trim(coalesce(p_customer_email,'')),'');
BEGIN
  IF length(v_name) NOT BETWEEN 2 AND 120 THEN RAISE EXCEPTION 'Enter the recipient name.'; END IF;
  IF length(v_phone) NOT BETWEEN 7 AND 30 THEN RAISE EXCEPTION 'Enter a valid mobile number.'; END IF;
  IF length(trim(coalesce(p_address_line,''))) NOT BETWEEN 5 AND 300 THEN RAISE EXCEPTION 'Enter the delivery address.'; END IF;
  IF length(trim(coalesce(p_delivery_area,''))) NOT BETWEEN 2 AND 120 THEN RAISE EXCEPTION 'Enter the delivery area.'; END IF;
  IF coalesce(jsonb_typeof(p_items),'') <> 'array' OR jsonb_array_length(p_items) NOT BETWEEN 1 AND 30 THEN
    RAISE EXCEPTION 'Your basket is empty or contains too many items.';
  END IF;

  IF v_user_id IS NOT NULL THEN
    INSERT INTO public.users(id,email,phone,full_name,role)
    VALUES(v_user_id,coalesce(v_email,auth.jwt()->>'email'),v_phone,v_name,'customer')
    ON CONFLICT (id) DO UPDATE
      SET email=coalesce(EXCLUDED.email,public.users.email),
          phone=coalesce(EXCLUDED.phone,public.users.phone),
          full_name=EXCLUDED.full_name;
  END IF;

  FOR v_item IN SELECT value FROM jsonb_array_elements(p_items)
  LOOP
    v_product_id := (v_item->>'product_id')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    IF v_qty NOT BETWEEN 1 AND 20 THEN RAISE EXCEPTION 'Each item quantity must be between 1 and 20.'; END IF;

    SELECT p.* INTO v_product FROM public.products p WHERE p.id=v_product_id FOR UPDATE;
    IF NOT FOUND OR NOT v_product.is_available THEN
      RAISE EXCEPTION 'One of the selected menu items is no longer available. Refresh your basket.';
    END IF;
    IF v_product.stock_quantity IS NOT NULL AND v_product.stock_quantity < v_qty THEN
      RAISE EXCEPTION 'There is not enough stock for %.',v_product.name;
    END IF;

    IF v_store_id IS NULL THEN
      v_store_id := v_product.store_id;
      SELECT * INTO v_store FROM public.stores WHERE id=v_store_id FOR UPDATE;
      IF NOT FOUND OR NOT v_store.is_published OR NOT v_store.is_open THEN
        RAISE EXCEPTION 'This food business is not currently accepting orders.';
      END IF;
      IF coalesce(v_store.delivery_area_key,'') <> lower(regexp_replace(trim(p_delivery_area), '\\s+', ' ', 'g')) THEN
        RAISE EXCEPTION 'This food business does not deliver to the selected area.';
      END IF;
      v_delivery_fee := v_store.delivery_fee_cents;
    ELSIF v_product.store_id <> v_store_id THEN
      RAISE EXCEPTION 'An order can only contain items from one food business.';
    END IF;

    v_subtotal := v_subtotal + (v_product.price_cents*v_qty);
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'product_id',v_product.id,'name',v_product.name,'price_cents',v_product.price_cents,
      'quantity',v_qty,'line_total_cents',v_product.price_cents*v_qty
    ));
  END LOOP;

  v_pin_hash := crypt(v_pin,gen_salt('bf',10));
  INSERT INTO public.customer_addresses(user_id,recipient_name,phone,address_line,city,delivery_instructions,latitude,longitude)
  VALUES(v_user_id,v_name,v_phone,trim(p_address_line),trim(p_delivery_area),
    nullif(trim(coalesce(p_delivery_instructions,'')),''),p_latitude,p_longitude)
  RETURNING id INTO v_address_id;

  v_token := gen_random_uuid();
  INSERT INTO public.orders(
    customer_id,store_id,address_id,status,currency,subtotal_cents,delivery_fee_cents,
    service_fee_cents,total_cents,customer_note,guest_name,guest_phone,guest_email,
    guest_access_token,delivery_area,delivery_instructions,delivery_pin_hash,delivery_pin
  ) VALUES (
    v_user_id,v_store_id,v_address_id,'placed','ZAR',v_subtotal,v_delivery_fee,0,
    v_subtotal+v_delivery_fee,nullif(trim(coalesce(p_customer_note,'')),''),
    v_name,v_phone,v_email,v_token,trim(p_delivery_area),
    nullif(trim(coalesce(p_delivery_instructions,'')),''),v_pin_hash,v_pin
  ) RETURNING id,order_number INTO v_order_id,v_order_number;

  FOR v_item IN SELECT value FROM jsonb_array_elements(v_lines)
  LOOP
    INSERT INTO public.order_items(order_id,product_id,product_name_snapshot,unit_price_cents,quantity,line_total_cents)
    VALUES(v_order_id,(v_item->>'product_id')::uuid,v_item->>'name',
      (v_item->>'price_cents')::integer,(v_item->>'quantity')::integer,(v_item->>'line_total_cents')::integer);
    UPDATE public.products SET stock_quantity=stock_quantity-(v_item->>'quantity')::integer
    WHERE id=(v_item->>'product_id')::uuid AND stock_quantity IS NOT NULL;
  END LOOP;

  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  VALUES(v_order_id,v_user_id,NULL,'placed','Customer placed the order.');

  RETURN jsonb_build_object(
    'order_id',v_order_id,'order_number',v_order_number,'tracking_token',v_token,
    'delivery_pin',v_pin,'status','placed','subtotal_cents',v_subtotal,
    'delivery_fee_cents',v_delivery_fee,'total_cents',v_subtotal+v_delivery_fee
  );
END;
$$;

REVOKE ALL ON FUNCTION public.place_customer_order(text,text,text,text,text,text,numeric,numeric,jsonb,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.place_customer_order(text,text,text,text,text,text,numeric,numeric,jsonb,text) TO anon,authenticated;

-- Existing status RPC remains available for pickup and in-transit updates,
-- but can no longer mark an order delivered without PIN verification.
CREATE OR REPLACE FUNCTION public.driver_update_delivery_status(
  p_order_id uuid,
  p_new_status text,
  p_note text DEFAULT NULL
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_driver public.drivers%ROWTYPE;
  v_order public.orders%ROWTYPE;
  v_next_status public.order_status;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required.'; END IF;
  IF p_new_status='delivered' THEN
    RAISE EXCEPTION 'A valid customer delivery PIN is required to complete this order.';
  END IF;

  SELECT * INTO v_driver FROM public.drivers
  WHERE user_id=auth.uid() AND verification_status='approved';
  IF NOT FOUND THEN RAISE EXCEPTION 'Approved driver account required.'; END IF;

  SELECT o.* INTO v_order
  FROM public.orders o JOIN public.deliveries d ON d.order_id=o.id
  WHERE o.id=p_order_id AND d.driver_id=v_driver.id
  FOR UPDATE OF o;
  IF NOT FOUND THEN RAISE EXCEPTION 'This delivery is not assigned to your account.'; END IF;

  IF v_order.status='assigned' AND p_new_status='picked_up' THEN
    v_next_status := 'picked_up';
  ELSIF v_order.status='picked_up' AND p_new_status='in_transit' THEN
    v_next_status := 'in_transit';
  ELSE
    RAISE EXCEPTION 'This delivery cannot move to that status.';
  END IF;

  UPDATE public.orders SET status=v_next_status,updated_at=now() WHERE id=p_order_id;
  UPDATE public.deliveries
  SET picked_up_at=CASE WHEN v_next_status='picked_up' THEN now() ELSE picked_up_at END,
      delivery_notes=coalesce(nullif(trim(coalesce(p_note,'')),''),delivery_notes)
  WHERE order_id=p_order_id AND driver_id=v_driver.id;
  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  VALUES(p_order_id,auth.uid(),v_order.status,v_next_status,nullif(trim(coalesce(p_note,'')),''));
  RETURN true;
END;
$$;

CREATE OR REPLACE FUNCTION public.driver_verify_delivery_pin(p_order_id uuid,p_pin text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
DECLARE
  v_driver public.drivers%ROWTYPE;
  v_order public.orders%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required.'; END IF;
  IF coalesce(p_pin,'') !~ '^[0-9]{6}$' THEN RAISE EXCEPTION 'Enter the six-digit customer PIN.'; END IF;

  SELECT * INTO v_driver FROM public.drivers
  WHERE user_id=auth.uid() AND verification_status='approved';
  IF NOT FOUND THEN RAISE EXCEPTION 'Approved driver account required.'; END IF;

  SELECT o.* INTO v_order
  FROM public.orders o JOIN public.deliveries d ON d.order_id=o.id
  WHERE o.id=p_order_id AND d.driver_id=v_driver.id
  FOR UPDATE OF o;
  IF NOT FOUND THEN RAISE EXCEPTION 'This delivery is not assigned to your account.'; END IF;
  IF v_order.status <> 'in_transit' THEN RAISE EXCEPTION 'The order must be in transit before delivery can be confirmed.'; END IF;
  IF v_order.delivery_pin_verified_at IS NOT NULL THEN RAISE EXCEPTION 'This delivery has already been confirmed.'; END IF;
  IF v_order.delivery_pin_attempts >= 5 THEN RAISE EXCEPTION 'PIN verification is locked after five incorrect attempts. Contact support.'; END IF;
  IF v_order.delivery_pin IS NULL OR v_order.delivery_pin <> p_pin THEN
    UPDATE public.orders SET delivery_pin_attempts=delivery_pin_attempts+1 WHERE id=p_order_id;
    RETURN false;
  END IF;

  UPDATE public.orders
  SET status='delivered',delivery_pin_verified_at=now(),updated_at=now()
  WHERE id=p_order_id;
  UPDATE public.deliveries SET delivered_at=now()
  WHERE order_id=p_order_id AND driver_id=v_driver.id;
  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  VALUES(p_order_id,auth.uid(),'in_transit','delivered','Delivery confirmed using the customer PIN.');
  RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION public.driver_verify_delivery_pin(uuid,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.driver_verify_delivery_pin(uuid,text) TO authenticated;


-- Allow customers with the tracking code to see their delivery PIN.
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
    'delivery_pin',o.delivery_pin,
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

COMMENT ON COLUMN public.orders.delivery_pin IS 'Six-digit customer delivery PIN. Exposed through the tracking RPC to anyone holding the tracking token.';

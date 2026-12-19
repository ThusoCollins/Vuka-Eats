-- Dash Express customer checkout and merchant order management
-- Apply after database-schema.sql and the existing merchant/store migrations.

ALTER TABLE public.orders
  ALTER COLUMN customer_id DROP NOT NULL,
  ADD COLUMN IF NOT EXISTS guest_name text,
  ADD COLUMN IF NOT EXISTS guest_phone text,
  ADD COLUMN IF NOT EXISTS guest_email text,
  ADD COLUMN IF NOT EXISTS guest_access_token uuid NOT NULL DEFAULT gen_random_uuid(),
  ADD COLUMN IF NOT EXISTS delivery_area text,
  ADD COLUMN IF NOT EXISTS delivery_instructions text;

ALTER TABLE public.customer_addresses
  ALTER COLUMN user_id DROP NOT NULL;

ALTER TABLE public.stores
  ADD COLUMN IF NOT EXISTS delivery_fee_cents integer NOT NULL DEFAULT 0
    CHECK (delivery_fee_cents >= 0);

CREATE UNIQUE INDEX IF NOT EXISTS orders_guest_access_token_uidx
  ON public.orders(guest_access_token);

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
SET search_path = public, pg_temp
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
  v_name text := trim(coalesce(p_customer_name,''));
  v_phone text := trim(coalesce(p_customer_phone,''));
  v_email text := nullif(trim(coalesce(p_customer_email,'')),'');
BEGIN
  IF length(v_name) NOT BETWEEN 2 AND 120 THEN
    RAISE EXCEPTION 'Enter the recipient name.';
  END IF;
  IF length(v_phone) NOT BETWEEN 7 AND 30 THEN
    RAISE EXCEPTION 'Enter a valid mobile number.';
  END IF;
  IF length(trim(coalesce(p_address_line,''))) NOT BETWEEN 5 AND 300 THEN
    RAISE EXCEPTION 'Enter the delivery address.';
  END IF;
  IF length(trim(coalesce(p_delivery_area,''))) NOT BETWEEN 2 AND 120 THEN
    RAISE EXCEPTION 'Enter the delivery area.';
  END IF;
  IF coalesce(jsonb_typeof(p_items),'') <> 'array' OR jsonb_array_length(p_items) NOT BETWEEN 1 AND 30 THEN
    RAISE EXCEPTION 'Your basket is empty or contains too many items.';
  END IF;

  IF v_user_id IS NOT NULL THEN
    INSERT INTO public.users(id,email,phone,full_name,role)
    VALUES (
      v_user_id,
      coalesce(v_email,auth.jwt()->>'email'),
      v_phone,
      v_name,
      'customer'
    )
    ON CONFLICT (id) DO UPDATE
      SET email=coalesce(EXCLUDED.email,public.users.email),
          phone=coalesce(EXCLUDED.phone,public.users.phone),
          full_name=EXCLUDED.full_name;
  END IF;

  FOR v_item IN SELECT value FROM jsonb_array_elements(p_items)
  LOOP
    v_product_id := (v_item->>'product_id')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    IF v_qty NOT BETWEEN 1 AND 20 THEN
      RAISE EXCEPTION 'Each item quantity must be between 1 and 20.';
    END IF;

    SELECT p.* INTO v_product
    FROM public.products p
    WHERE p.id = v_product_id
    FOR UPDATE;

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

    v_subtotal := v_subtotal + (v_product.price_cents * v_qty);
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'product_id',v_product.id,
      'name',v_product.name,
      'price_cents',v_product.price_cents,
      'quantity',v_qty,
      'line_total_cents',v_product.price_cents*v_qty
    ));
  END LOOP;

  INSERT INTO public.customer_addresses(
    user_id,recipient_name,phone,address_line,city,delivery_instructions,latitude,longitude
  ) VALUES (
    v_user_id,v_name,v_phone,trim(p_address_line),trim(p_delivery_area),
    nullif(trim(coalesce(p_delivery_instructions,'')),''),
    p_latitude,p_longitude
  ) RETURNING id INTO v_address_id;

  v_token := gen_random_uuid();
  INSERT INTO public.orders(
    customer_id,store_id,address_id,status,currency,subtotal_cents,
    delivery_fee_cents,service_fee_cents,total_cents,customer_note,
    guest_name,guest_phone,guest_email,guest_access_token,delivery_area,delivery_instructions
  ) VALUES (
    v_user_id,v_store_id,v_address_id,'placed','ZAR',v_subtotal,
    v_delivery_fee,0,v_subtotal+v_delivery_fee,
    nullif(trim(coalesce(p_customer_note,'')),''),
    v_name,v_phone,v_email,v_token,trim(p_delivery_area),
    nullif(trim(coalesce(p_delivery_instructions,'')),'')
  ) RETURNING id,order_number INTO v_order_id,v_order_number;

  FOR v_item IN SELECT value FROM jsonb_array_elements(v_lines)
  LOOP
    INSERT INTO public.order_items(
      order_id,product_id,product_name_snapshot,unit_price_cents,quantity,line_total_cents
    ) VALUES (
      v_order_id,(v_item->>'product_id')::uuid,v_item->>'name',
      (v_item->>'price_cents')::integer,(v_item->>'quantity')::integer,
      (v_item->>'line_total_cents')::integer
    );

    UPDATE public.products
    SET stock_quantity=stock_quantity-(v_item->>'quantity')::integer
    WHERE id=(v_item->>'product_id')::uuid AND stock_quantity IS NOT NULL;
  END LOOP;

  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  VALUES(v_order_id,v_user_id,NULL,'placed','Customer placed the order.');

  RETURN jsonb_build_object(
    'order_id',v_order_id,
    'order_number',v_order_number,
    'tracking_token',v_token,
    'status','placed',
    'subtotal_cents',v_subtotal,
    'delivery_fee_cents',v_delivery_fee,
    'total_cents',v_subtotal+v_delivery_fee
  );
END;
$$;

REVOKE ALL ON FUNCTION public.place_customer_order(text,text,text,text,text,text,numeric,numeric,jsonb,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.place_customer_order(text,text,text,text,text,text,numeric,numeric,jsonb,text) TO anon,authenticated;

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

CREATE OR REPLACE FUNCTION public.merchant_get_orders()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE v_orders jsonb;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required.'; END IF;

  SELECT coalesce(jsonb_agg(order_row ORDER BY created_at DESC),'[]'::jsonb)
  INTO v_orders
  FROM (
    SELECT
      o.id,o.order_number,o.status,o.created_at,o.subtotal_cents,
      o.delivery_fee_cents,o.total_cents,o.customer_note,
      coalesce(o.guest_name,'Customer') AS customer_name,
      o.guest_phone AS customer_phone,
      a.address_line,a.city AS delivery_area,a.delivery_instructions,
      coalesce((
        SELECT jsonb_agg(jsonb_build_object(
          'name',oi.product_name_snapshot,
          'quantity',oi.quantity,
          'unit_price_cents',oi.unit_price_cents,
          'line_total_cents',oi.line_total_cents
        ) ORDER BY oi.id)
        FROM public.order_items oi WHERE oi.order_id=o.id
      ),'[]'::jsonb) AS items,
      o.created_at AS sort_created_at
    FROM public.orders o
    JOIN public.stores s ON s.id=o.store_id
    JOIN public.merchants m ON m.id=s.merchant_id
    LEFT JOIN public.customer_addresses a ON a.id=o.address_id
    WHERE m.owner_user_id=auth.uid()
      AND o.status IN ('placed','accepted','preparing','ready_for_pickup','cancelled','delivered')
  ) AS order_row;
  RETURN v_orders;
END;
$$;

REVOKE ALL ON FUNCTION public.merchant_get_orders() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.merchant_get_orders() TO authenticated;

CREATE OR REPLACE FUNCTION public.merchant_update_order_status(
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
  v_order public.orders%ROWTYPE;
  v_allowed boolean := false;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required.'; END IF;

  SELECT o.* INTO v_order
  FROM public.orders o
  JOIN public.stores s ON s.id=o.store_id
  JOIN public.merchants m ON m.id=s.merchant_id
  WHERE o.id=p_order_id AND m.owner_user_id=auth.uid()
  FOR UPDATE OF o;

  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found for this merchant.'; END IF;

  v_allowed := (v_order.status='placed' AND p_new_status IN ('accepted','cancelled'))
    OR (v_order.status='accepted' AND p_new_status IN ('preparing','cancelled'))
    OR (v_order.status='preparing' AND p_new_status='ready_for_pickup');

  IF NOT v_allowed THEN RAISE EXCEPTION 'This order cannot be moved to that status.'; END IF;

  UPDATE public.orders SET status=p_new_status::order_status,updated_at=now()
  WHERE id=p_order_id;

  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  VALUES(p_order_id,auth.uid(),v_order.status,p_new_status::order_status,
    nullif(trim(coalesce(p_note,'')), ''));

  RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION public.merchant_update_order_status(uuid,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.merchant_update_order_status(uuid,text,text) TO authenticated;

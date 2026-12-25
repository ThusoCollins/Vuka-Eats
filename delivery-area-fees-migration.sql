-- Dash Express: centrally managed delivery fees by service area.
-- Apply in Supabase SQL Editor after the existing checkout and delivery PIN migrations.

CREATE TABLE IF NOT EXISTS public.delivery_area_fees (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  area_name text NOT NULL,
  area_key text GENERATED ALWAYS AS (
    lower(regexp_replace(trim(area_name), '\\s+', ' ', 'g'))
  ) STORED,
  fee_cents integer NOT NULL CHECK (fee_cents >= 0),
  is_active boolean NOT NULL DEFAULT true,
  updated_at timestamptz NOT NULL DEFAULT now(),
  updated_by uuid REFERENCES auth.users(id),
  CONSTRAINT delivery_area_fees_area_key_unique UNIQUE (area_key)
);

ALTER TABLE public.delivery_area_fees ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.delivery_area_fees FROM anon, authenticated;

CREATE OR REPLACE FUNCTION public.get_delivery_fee_for_area(p_area text)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT jsonb_build_object(
    'area_name', area_name,
    'fee_cents', fee_cents
  )
  FROM public.delivery_area_fees
  WHERE area_key = lower(regexp_replace(trim(coalesce(p_area,'')), '\\s+', ' ', 'g'))
    AND is_active = true
  LIMIT 1;
$$;

REVOKE ALL ON FUNCTION public.get_delivery_fee_for_area(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_delivery_fee_for_area(text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION public.admin_list_delivery_area_fees()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE v_result jsonb;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'id',id,'area_name',area_name,'fee_cents',fee_cents,
    'is_active',is_active,'updated_at',updated_at
  ) ORDER BY area_name),'[]'::jsonb)
  INTO v_result
  FROM public.delivery_area_fees;
  RETURN v_result;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_save_delivery_area_fee(
  p_area_name text,
  p_fee_cents integer,
  p_is_active boolean DEFAULT true
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE v_id uuid;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;
  IF length(trim(coalesce(p_area_name,''))) NOT BETWEEN 2 AND 120 THEN
    RAISE EXCEPTION 'Enter a valid delivery area name.';
  END IF;
  IF p_fee_cents IS NULL OR p_fee_cents < 0 OR p_fee_cents > 1000000 THEN
    RAISE EXCEPTION 'Enter a delivery fee between R0.00 and R10,000.00.';
  END IF;

  INSERT INTO public.delivery_area_fees(area_name,fee_cents,is_active,updated_at,updated_by)
  VALUES(trim(p_area_name),p_fee_cents,coalesce(p_is_active,true),now(),auth.uid())
  ON CONFLICT (area_key) DO UPDATE
    SET area_name=EXCLUDED.area_name,
        fee_cents=EXCLUDED.fee_cents,
        is_active=EXCLUDED.is_active,
        updated_at=now(),
        updated_by=auth.uid()
  RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

REVOKE ALL ON FUNCTION public.admin_list_delivery_area_fees() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_save_delivery_area_fee(text,integer,boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.admin_list_delivery_area_fees() TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_save_delivery_area_fee(text,integer,boolean) TO authenticated;

-- Replace checkout RPC while preserving PIN generation, hashing, stock handling,
-- guest/account checkout, tracking token and order event creation.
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

      SELECT fee_cents INTO v_delivery_fee
      FROM public.delivery_area_fees
      WHERE area_key=lower(regexp_replace(trim(p_delivery_area), '\\s+', ' ', 'g'))
        AND is_active=true;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Delivery is not yet configured for this area. Please choose another area or contact support.';
      END IF;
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
    'status','placed','subtotal_cents',v_subtotal,
    'delivery_fee_cents',v_delivery_fee,'total_cents',v_subtotal+v_delivery_fee
  );
END;
$$;

REVOKE ALL ON FUNCTION public.place_customer_order(text,text,text,text,text,text,numeric,numeric,jsonb,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.place_customer_order(text,text,text,text,text,text,numeric,numeric,jsonb,text) TO anon,authenticated;

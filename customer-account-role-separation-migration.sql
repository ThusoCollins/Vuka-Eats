-- Dash Express customer-account role separation.
-- Staff accounts (merchant, driver, administrator) must not use customer
-- account features or place authenticated customer orders.
-- Apply in Supabase SQL Editor after the customer profile and EFT migrations.

CREATE OR REPLACE FUNCTION private.is_customer_account(p_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.users u
    WHERE u.id = p_user_id
      AND u.role = 'customer'
  );
$$;

REVOKE ALL ON FUNCTION private.is_customer_account(uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.is_customer_account()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
  SELECT auth.uid() IS NOT NULL
    AND private.is_customer_account(auth.uid());
$$;

REVOKE ALL ON FUNCTION public.is_customer_account() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_customer_account() TO authenticated;

CREATE OR REPLACE FUNCTION private.prevent_non_customer_order()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
BEGIN
  IF NEW.customer_id IS NOT NULL
     AND NOT private.is_customer_account(NEW.customer_id) THEN
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'DASH_CUSTOMER_ACCOUNT_REQUIRED';
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION private.prevent_non_customer_order() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS prevent_non_customer_order ON public.orders;
CREATE TRIGGER prevent_non_customer_order
BEFORE INSERT OR UPDATE OF customer_id ON public.orders
FOR EACH ROW
EXECUTE FUNCTION private.prevent_non_customer_order();

CREATE OR REPLACE FUNCTION private.prevent_non_customer_profile()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
BEGIN
  IF NOT private.is_customer_account(NEW.user_id) THEN
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'DASH_CUSTOMER_ACCOUNT_REQUIRED';
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION private.prevent_non_customer_profile() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS prevent_non_customer_profile ON public.customer_profiles;
CREATE TRIGGER prevent_non_customer_profile
BEFORE INSERT OR UPDATE OF user_id ON public.customer_profiles
FOR EACH ROW
EXECUTE FUNCTION private.prevent_non_customer_profile();

CREATE OR REPLACE FUNCTION public.get_my_customer_profile()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, private, pg_temp
AS $$
DECLARE
  v_profile public.customer_profiles%ROWTYPE;
  v_email text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sign in required.';
  END IF;
  IF NOT private.is_customer_account(auth.uid()) THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'DASH_CUSTOMER_ACCOUNT_REQUIRED';
  END IF;

  SELECT email INTO v_email FROM auth.users WHERE id=auth.uid();
  SELECT * INTO v_profile
  FROM public.customer_profiles
  WHERE user_id=auth.uid();

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'full_name',coalesce((SELECT full_name FROM public.users WHERE id=auth.uid()),''),
      'phone',coalesce((SELECT phone FROM public.users WHERE id=auth.uid()),''),
      'email',v_email,
      'address_line','','gate_number','','delivery_area',
      'latitude',NULL,'longitude',NULL
    );
  END IF;

  RETURN jsonb_build_object(
    'full_name',v_profile.full_name,
    'phone',v_profile.phone,
    'email',v_email,
    'address_line',coalesce(v_profile.address_line,''),
    'gate_number',coalesce(v_profile.gate_number,''),
    'delivery_area',coalesce(v_profile.delivery_area,''),
    'latitude',v_profile.latitude,
    'longitude',v_profile.longitude,
    'updated_at',v_profile.updated_at
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.save_my_customer_profile(
  p_full_name text,
  p_phone text,
  p_address_line text DEFAULT NULL,
  p_gate_number text DEFAULT NULL,
  p_delivery_area text DEFAULT NULL,
  p_latitude numeric DEFAULT NULL,
  p_longitude numeric DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, private, pg_temp
AS $$
DECLARE
  v_email text;
  v_name text := trim(coalesce(p_full_name,''));
  v_phone text := trim(coalesce(p_phone,''));
  v_address text := nullif(trim(coalesce(p_address_line,'')),'');
  v_gate text := nullif(trim(coalesce(p_gate_number,'')),'');
  v_area text := nullif(trim(coalesce(p_delivery_area,'')),'');
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sign in required.';
  END IF;
  IF NOT private.is_customer_account(auth.uid()) THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'DASH_CUSTOMER_ACCOUNT_REQUIRED';
  END IF;
  IF length(v_name) NOT BETWEEN 2 AND 120 THEN
    RAISE EXCEPTION 'Enter your full name.';
  END IF;
  IF length(v_phone) NOT BETWEEN 7 AND 30 THEN
    RAISE EXCEPTION 'Enter a valid mobile number.';
  END IF;
  IF v_address IS NOT NULL AND length(v_address) NOT BETWEEN 5 AND 300 THEN
    RAISE EXCEPTION 'Enter a valid street address or delivery location.';
  END IF;
  IF v_gate IS NOT NULL AND length(v_gate)>80 THEN
    RAISE EXCEPTION 'Gate or unit number must be 80 characters or fewer.';
  END IF;
  IF v_area IS NOT NULL AND length(v_area) NOT BETWEEN 2 AND 120 THEN
    RAISE EXCEPTION 'Enter a valid delivery area.';
  END IF;
  IF (v_address IS NULL) <> (v_area IS NULL) THEN
    RAISE EXCEPTION 'Enter both your delivery address and delivery area, or leave both blank.';
  END IF;

  SELECT email INTO v_email FROM auth.users WHERE id=auth.uid();

  INSERT INTO public.customer_profiles(
    user_id,full_name,phone,address_line,gate_number,delivery_area,
    latitude,longitude,updated_at
  ) VALUES (
    auth.uid(),v_name,v_phone,v_address,v_gate,v_area,
    p_latitude,p_longitude,now()
  )
  ON CONFLICT (user_id) DO UPDATE SET
    full_name=EXCLUDED.full_name,
    phone=EXCLUDED.phone,
    address_line=EXCLUDED.address_line,
    gate_number=EXCLUDED.gate_number,
    delivery_area=EXCLUDED.delivery_area,
    latitude=EXCLUDED.latitude,
    longitude=EXCLUDED.longitude,
    updated_at=now();

  RETURN jsonb_build_object(
    'full_name',v_name,'phone',v_phone,'email',v_email,
    'address_line',coalesce(v_address,''),'gate_number',coalesce(v_gate,''),
    'delivery_area',coalesce(v_area,''),'latitude',p_latitude,
    'longitude',p_longitude,'updated_at',now()
  );
END;
$$;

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

  RETURN v_orders;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_my_customer_notifications()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE
  v_notifications jsonb;
BEGIN
  IF auth.uid() IS NULL OR NOT private.is_customer_account(auth.uid()) THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'DASH_CUSTOMER_ACCOUNT_REQUIRED';
  END IF;

  SELECT coalesce(jsonb_agg(notification ORDER BY event_created_at DESC), '[]'::jsonb)
  INTO v_notifications
  FROM (
    SELECT
      jsonb_build_object(
        'event_id', oe.id,
        'order_number', o.order_number,
        'store_name', s.name,
        'status', oe.to_status::text,
        'note', oe.note,
        'created_at', oe.created_at
      ) AS notification,
      oe.created_at AS event_created_at
    FROM public.order_events oe
    JOIN public.orders o ON o.id = oe.order_id
    JOIN public.stores s ON s.id = o.store_id
    WHERE o.customer_id = auth.uid()
    ORDER BY oe.created_at DESC
    LIMIT 30
  ) customer_updates;

  RETURN v_notifications;
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_customer_profile() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.save_my_customer_profile(text,text,text,text,text,numeric,numeric) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_my_customer_orders() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_my_customer_notifications() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_my_customer_profile() TO authenticated;
GRANT EXECUTE ON FUNCTION public.save_my_customer_profile(text,text,text,text,text,numeric,numeric) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_my_customer_orders() TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_my_customer_notifications() TO authenticated;

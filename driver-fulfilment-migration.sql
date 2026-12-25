-- Dash Express driver fulfilment
-- Apply in Supabase SQL Editor after driver-onboarding-migration.sql and customer-orders-migration.sql.

-- Drivers are activated only by an administrator through the review RPC below.
ALTER TABLE public.drivers
  ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT now();

CREATE INDEX IF NOT EXISTS deliveries_driver_created_idx
  ON public.deliveries(driver_id, created_at DESC);

CREATE INDEX IF NOT EXISTS orders_dispatch_queue_idx
  ON public.orders(status, created_at)
  WHERE status = 'ready_for_pickup';

ALTER TABLE public.drivers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.deliveries ENABLE ROW LEVEL SECURITY;

-- Browser clients use the RPCs below. Do not allow direct driver or delivery writes.
REVOKE ALL ON public.drivers FROM anon, authenticated;
REVOKE ALL ON public.deliveries FROM anon, authenticated;

CREATE OR REPLACE FUNCTION public.admin_review_driver_application(
  p_application_id uuid,
  p_decision text,
  p_review_notes text DEFAULT NULL
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE
  v_application public.driver_applications%ROWTYPE;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;

  IF p_decision NOT IN ('approved','rejected','under_review') THEN
    RAISE EXCEPTION 'Choose approved, rejected or under review.';
  END IF;

  SELECT * INTO v_application
  FROM public.driver_applications
  WHERE id = p_application_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Driver application not found.';
  END IF;

  IF p_decision='approved' AND lower(v_application.vehicle_type) IN ('motorcycle','car','small van')
     AND NOT v_application.has_valid_drivers_licence THEN
    RAISE EXCEPTION 'A valid driving licence is required for this vehicle type.';
  END IF;

  IF p_decision='approved' AND EXISTS (
    SELECT 1 FROM public.users
    WHERE id=v_application.user_id AND role IN ('merchant_owner','merchant_staff','admin')
  ) THEN
    RAISE EXCEPTION 'This account is already assigned to another account type.';
  END IF;

  UPDATE public.driver_applications
  SET application_status = p_decision,
      review_notes = nullif(trim(coalesce(p_review_notes,'')),''),
      reviewed_by = auth.uid(),
      reviewed_at = now(),
      updated_at = now()
  WHERE id = p_application_id;

  IF p_decision = 'approved' THEN
    INSERT INTO public.drivers(user_id, verification_status, vehicle_type, registration_plate, is_available)
    VALUES (v_application.user_id, 'approved', v_application.vehicle_type, v_application.registration_plate, false)
    ON CONFLICT (user_id) DO UPDATE
      SET verification_status = 'approved',
          vehicle_type = EXCLUDED.vehicle_type,
          registration_plate = EXCLUDED.registration_plate,
          is_available = false,
          updated_at = now();

    UPDATE public.users SET role = 'driver', is_active = true
    WHERE id = v_application.user_id;
  ELSIF p_decision = 'rejected' THEN
    UPDATE public.drivers SET verification_status = 'rejected', is_available = false, updated_at = now()
    WHERE user_id = v_application.user_id;
  END IF;

  RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION public.admin_review_driver_application(uuid,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.admin_review_driver_application(uuid,text,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.driver_set_availability(p_is_available boolean)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required.'; END IF;

  UPDATE public.drivers d
  SET is_available = p_is_available, updated_at = now()
  FROM public.users u
  WHERE d.user_id = auth.uid()
    AND u.id = d.user_id
    AND u.role = 'driver'
    AND u.is_active = true
    AND d.verification_status = 'approved';

  IF NOT FOUND THEN
    RAISE EXCEPTION 'This account is not an approved driver.';
  END IF;

  IF NOT p_is_available AND EXISTS (
    SELECT 1 FROM public.deliveries d
    JOIN public.orders o ON o.id = d.order_id
    JOIN public.drivers dr ON dr.id = d.driver_id
    WHERE dr.user_id = auth.uid()
      AND o.status IN ('assigned','picked_up','in_transit')
  ) THEN
    RAISE EXCEPTION 'Complete your active delivery before going offline.';
  END IF;

  RETURN true;
END;
$$;

CREATE OR REPLACE FUNCTION public.driver_get_workspace()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_driver public.drivers%ROWTYPE;
  v_queue jsonb;
  v_active jsonb;
  v_history jsonb;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required.'; END IF;

  SELECT d.* INTO v_driver
  FROM public.drivers d
  JOIN public.users u ON u.id = d.user_id
  WHERE d.user_id = auth.uid()
    AND d.verification_status = 'approved'
    AND u.role = 'driver'
    AND u.is_active = true
  LIMIT 1;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'This account is not an approved driver.';
  END IF;

  SELECT coalesce(jsonb_agg(row_data ORDER BY created_at ASC),'[]'::jsonb)
  INTO v_queue
  FROM (
    SELECT
      o.created_at,
      jsonb_build_object(
        'id',o.id,'order_number',o.order_number,'status',o.status,
        'created_at',o.created_at,'delivery_fee_cents',o.delivery_fee_cents,
        'store_name',s.name,'store_address',s.address,
        'customer_name',coalesce(o.guest_name,a.recipient_name,'Customer'),
        'customer_phone',coalesce(o.guest_phone,a.phone),
        'delivery_address',a.address_line,'delivery_area',coalesce(o.delivery_area,a.city),
        'delivery_instructions',coalesce(o.delivery_instructions,a.delivery_instructions),
        'items',coalesce((SELECT jsonb_agg(jsonb_build_object('name',oi.product_name_snapshot,'quantity',oi.quantity) ORDER BY oi.id)
          FROM public.order_items oi WHERE oi.order_id=o.id),'[]'::jsonb)
      ) AS row_data
    FROM public.orders o
    JOIN public.stores s ON s.id=o.store_id
    LEFT JOIN public.customer_addresses a ON a.id=o.address_id
    WHERE o.status='ready_for_pickup'
      AND s.is_published=true
      AND EXISTS (
        SELECT 1 FROM public.driver_applications da
        WHERE da.user_id=v_driver.user_id
          AND da.application_status='approved'
          AND lower(regexp_replace(trim(da.residential_area), '[[:space:]]+', ' ', 'g')) =
              lower(regexp_replace(trim(coalesce(o.delivery_area,a.city,'')), '[[:space:]]+', ' ', 'g'))
      )
  ) q;

  SELECT coalesce(jsonb_agg(row_data ORDER BY created_at DESC),'[]'::jsonb)
  INTO v_active
  FROM (
    SELECT o.created_at,
      jsonb_build_object(
        'id',o.id,'order_number',o.order_number,'status',o.status,
        'created_at',o.created_at,'delivery_fee_cents',o.delivery_fee_cents,
        'store_name',s.name,'store_address',s.address,
        'customer_name',coalesce(o.guest_name,a.recipient_name,'Customer'),
        'customer_phone',coalesce(o.guest_phone,a.phone),
        'delivery_address',a.address_line,'delivery_area',coalesce(o.delivery_area,a.city),
        'delivery_instructions',coalesce(o.delivery_instructions,a.delivery_instructions),
        'items',coalesce((SELECT jsonb_agg(jsonb_build_object('name',oi.product_name_snapshot,'quantity',oi.quantity) ORDER BY oi.id)
          FROM public.order_items oi WHERE oi.order_id=o.id),'[]'::jsonb)
      ) AS row_data
    FROM public.deliveries d
    JOIN public.orders o ON o.id=d.order_id
    JOIN public.stores s ON s.id=o.store_id
    LEFT JOIN public.customer_addresses a ON a.id=o.address_id
    WHERE d.driver_id=v_driver.id AND o.status IN ('assigned','picked_up','in_transit')
  ) q;

  SELECT coalesce(jsonb_agg(row_data ORDER BY created_at DESC),'[]'::jsonb)
  INTO v_history
  FROM (
    SELECT o.created_at,
      jsonb_build_object(
        'id',o.id,'order_number',o.order_number,'status',o.status,
        'created_at',o.created_at,'delivered_at',d.delivered_at,
        'delivery_fee_cents',o.delivery_fee_cents,'store_name',s.name,
        'delivery_address',a.address_line,'delivery_area',coalesce(o.delivery_area,a.city)
      ) AS row_data
    FROM public.deliveries d
    JOIN public.orders o ON o.id=d.order_id
    JOIN public.stores s ON s.id=o.store_id
    LEFT JOIN public.customer_addresses a ON a.id=o.address_id
    WHERE d.driver_id=v_driver.id AND o.status='delivered'
    ORDER BY d.delivered_at DESC NULLS LAST
    LIMIT 30
  ) q;

  RETURN jsonb_build_object(
    'driver',jsonb_build_object('id',v_driver.id,'vehicle_type',v_driver.vehicle_type,
      'registration_plate',v_driver.registration_plate,'is_available',v_driver.is_available),
    'queue',v_queue,'active',v_active,'history',v_history
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.driver_accept_delivery(p_order_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_driver public.drivers%ROWTYPE;
  v_order public.orders%ROWTYPE;
  v_delivery_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required.'; END IF;

  SELECT d.* INTO v_driver
  FROM public.drivers d
  JOIN public.users u ON u.id=d.user_id
  WHERE d.user_id=auth.uid()
    AND d.verification_status='approved'
    AND d.is_available=true
    AND u.role='driver'
    AND u.is_active=true
  FOR UPDATE OF d;

  IF NOT FOUND THEN RAISE EXCEPTION 'Go online using an approved driver account before accepting a delivery.'; END IF;

  SELECT * INTO v_order FROM public.orders WHERE id=p_order_id FOR UPDATE;
  IF NOT FOUND OR v_order.status <> 'ready_for_pickup' THEN
    RAISE EXCEPTION 'This delivery is no longer available.';
  END IF;

  INSERT INTO public.deliveries(order_id,driver_id,assigned_at)
  VALUES(p_order_id,v_driver.id,now())
  ON CONFLICT (order_id) DO UPDATE
    SET driver_id=EXCLUDED.driver_id, assigned_at=now()
    WHERE public.deliveries.driver_id IS NULL
  RETURNING id INTO v_delivery_id;

  IF v_delivery_id IS NULL THEN
    RAISE EXCEPTION 'Another driver has already accepted this delivery.';
  END IF;

  UPDATE public.orders SET status='assigned',updated_at=now() WHERE id=p_order_id;
  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  VALUES(p_order_id,auth.uid(),'ready_for_pickup','assigned','A delivery driver accepted the order.');

  RETURN true;
END;
$$;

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
  v_delivery public.deliveries%ROWTYPE;
  v_next_status public.order_status;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required.'; END IF;

  SELECT * INTO v_driver FROM public.drivers
  WHERE user_id=auth.uid() AND verification_status='approved';
  IF NOT FOUND THEN RAISE EXCEPTION 'Approved driver account required.'; END IF;

  SELECT o.* INTO v_order
  FROM public.orders o
  JOIN public.deliveries d ON d.order_id=o.id
  WHERE o.id=p_order_id AND d.driver_id=v_driver.id
  FOR UPDATE OF o;

  IF NOT FOUND THEN RAISE EXCEPTION 'This delivery is not assigned to your account.'; END IF;

  IF (v_order.status='assigned' AND p_new_status='picked_up') THEN
    v_next_status := 'picked_up';
  ELSIF (v_order.status='picked_up' AND p_new_status='in_transit') THEN
    v_next_status := 'in_transit';
  ELSIF (v_order.status='in_transit' AND p_new_status='delivered') THEN
    v_next_status := 'delivered';
  ELSE
    RAISE EXCEPTION 'This delivery cannot move to that status.';
  END IF;

  UPDATE public.orders SET status=v_next_status,updated_at=now() WHERE id=p_order_id;
  UPDATE public.deliveries
  SET picked_up_at=CASE WHEN v_next_status='picked_up' THEN now() ELSE picked_up_at END,
      delivered_at=CASE WHEN v_next_status='delivered' THEN now() ELSE delivered_at END,
      delivery_notes=coalesce(nullif(trim(coalesce(p_note,'')),''),delivery_notes)
  WHERE order_id=p_order_id AND driver_id=v_driver.id;

  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  VALUES(p_order_id,auth.uid(),v_order.status,v_next_status,
    nullif(trim(coalesce(p_note,'')),''));

  RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION public.driver_set_availability(boolean) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.driver_get_workspace() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.driver_accept_delivery(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.driver_update_delivery_status(uuid,text,text) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.driver_set_availability(boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.driver_get_workspace() TO authenticated;
GRANT EXECUTE ON FUNCTION public.driver_accept_delivery(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.driver_update_delivery_status(uuid,text,text) TO authenticated;


-- Allow applicants to read their own application and submit one pending application.
-- Administrators can read all applications; decisions are made only through the RPC.
ALTER TABLE public.driver_applications ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS driver_applications_read_own ON public.driver_applications;
CREATE POLICY driver_applications_read_own
  ON public.driver_applications FOR SELECT TO authenticated
  USING (user_id=auth.uid());
DROP POLICY IF EXISTS driver_applications_insert_own ON public.driver_applications;
CREATE POLICY driver_applications_insert_own
  ON public.driver_applications FOR INSERT TO authenticated
  WITH CHECK (user_id=auth.uid() AND application_status='pending');
DROP POLICY IF EXISTS driver_applications_admin_read ON public.driver_applications;
CREATE POLICY driver_applications_admin_read
  ON public.driver_applications FOR SELECT TO authenticated
  USING (private.is_admin());

-- Keep merchant order history visible after a driver accepts and completes delivery.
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
      AND o.status IN ('placed','accepted','preparing','ready_for_pickup','assigned','picked_up','in_transit','cancelled','delivered')
  ) AS order_row;
  RETURN v_orders;
END;
$$;

REVOKE ALL ON FUNCTION public.merchant_get_orders() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.merchant_get_orders() TO authenticated;

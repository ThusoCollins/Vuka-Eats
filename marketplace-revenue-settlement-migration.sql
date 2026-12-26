-- Dash Express marketplace revenue and settlement foundation
-- This replaces the unused merchant commission proposal.
-- Service fee: 10% of food subtotal by default.
-- Driver earnings: R20.00 per completed delivery by default.
-- This migration records allocations; it does NOT integrate or collect payments.

CREATE TABLE IF NOT EXISTS public.platform_financial_settings (
  singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
  service_fee_basis_points integer NOT NULL DEFAULT 1000
    CHECK (service_fee_basis_points BETWEEN 0 AND 10000),
  driver_earning_cents integer NOT NULL DEFAULT 2000
    CHECK (driver_earning_cents BETWEEN 0 AND 100000),
  updated_at timestamptz NOT NULL DEFAULT now(),
  updated_by uuid REFERENCES auth.users(id)
);

INSERT INTO public.platform_financial_settings(singleton,service_fee_basis_points,driver_earning_cents)
VALUES(true,1000,2000)
ON CONFLICT(singleton) DO NOTHING;

ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS service_fee_rate_basis_points integer,
  ADD COLUMN IF NOT EXISTS driver_earning_cents_snapshot integer;

CREATE TABLE IF NOT EXISTS public.order_financial_ledger (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id uuid NOT NULL UNIQUE REFERENCES public.orders(id) ON DELETE RESTRICT,
  merchant_id uuid NOT NULL REFERENCES public.merchants(id),
  food_subtotal_cents integer NOT NULL CHECK(food_subtotal_cents >= 0),
  service_fee_cents integer NOT NULL CHECK(service_fee_cents >= 0),
  delivery_fee_cents integer NOT NULL CHECK(delivery_fee_cents >= 0),
  driver_earning_cents integer NOT NULL CHECK(driver_earning_cents >= 0),
  delivery_margin_cents integer NOT NULL,
  payment_provider text NOT NULL DEFAULT 'not_configured',
  provider_payment_reference text,
  payment_state text NOT NULL DEFAULT 'not_integrated'
    CHECK(payment_state IN ('not_integrated','pending','paid','failed','refunded','partially_refunded')),
  fulfilment_state text NOT NULL DEFAULT 'awaiting_fulfilment'
    CHECK(fulfilment_state IN ('awaiting_fulfilment','completed','cancelled','failed')),
  driver_payout_state text NOT NULL DEFAULT 'not_due'
    CHECK(driver_payout_state IN ('not_due','outstanding','paid','needs_review')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS order_financial_ledger_merchant_created_idx
  ON public.order_financial_ledger(merchant_id,created_at DESC);
CREATE INDEX IF NOT EXISTS order_financial_ledger_payment_state_idx
  ON public.order_financial_ledger(payment_state,created_at DESC);
CREATE INDEX IF NOT EXISTS order_financial_ledger_fulfilment_state_idx
  ON public.order_financial_ledger(fulfilment_state,created_at DESC);

CREATE TABLE IF NOT EXISTS public.driver_earnings (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id uuid NOT NULL UNIQUE REFERENCES public.orders(id) ON DELETE RESTRICT,
  driver_id uuid NOT NULL REFERENCES public.drivers(id),
  amount_cents integer NOT NULL CHECK(amount_cents >= 0),
  status text NOT NULL DEFAULT 'outstanding'
    CHECK(status IN ('outstanding','paid')),
  paid_at timestamptz,
  payout_reference text,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK ((status='paid' AND paid_at IS NOT NULL AND payout_reference IS NOT NULL)
      OR (status='outstanding' AND paid_at IS NULL AND payout_reference IS NULL))
);

CREATE INDEX IF NOT EXISTS driver_earnings_driver_status_created_idx
  ON public.driver_earnings(driver_id,status,created_at DESC);

ALTER TABLE public.order_financial_ledger ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.driver_earnings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.order_financial_ledger FROM anon,authenticated;
REVOKE ALL ON public.driver_earnings FROM anon,authenticated;

-- The server snapshots the fee rate and driver tariff for each new order.
CREATE OR REPLACE FUNCTION private.snapshot_order_financial_allocations()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE
  v_service_rate integer;
  v_driver_earning integer;
BEGIN
  SELECT service_fee_basis_points,driver_earning_cents
    INTO v_service_rate,v_driver_earning
  FROM public.platform_financial_settings
  WHERE singleton=true;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Dash Express financial settings have not been configured.';
  END IF;

  NEW.service_fee_rate_basis_points := v_service_rate;
  NEW.service_fee_cents := round(
    (NEW.subtotal_cents::numeric * v_service_rate) / 10000
  )::integer;
  NEW.driver_earning_cents_snapshot := v_driver_earning;
  NEW.total_cents := NEW.subtotal_cents + NEW.service_fee_cents + NEW.delivery_fee_cents;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS orders_snapshot_financial_allocations ON public.orders;
CREATE TRIGGER orders_snapshot_financial_allocations
BEFORE INSERT ON public.orders
FOR EACH ROW
EXECUTE FUNCTION private.snapshot_order_financial_allocations();

-- Store the expected allocation for every new order. No funds move here.
CREATE OR REPLACE FUNCTION private.create_order_financial_ledger()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE
  v_merchant_id uuid;
BEGIN
  SELECT merchant_id INTO v_merchant_id
  FROM public.stores WHERE id=NEW.store_id;

  IF v_merchant_id IS NULL THEN
    RAISE EXCEPTION 'The merchant linked to this order could not be found.';
  END IF;

  INSERT INTO public.order_financial_ledger(
    order_id,merchant_id,food_subtotal_cents,service_fee_cents,
    delivery_fee_cents,driver_earning_cents,delivery_margin_cents
  ) VALUES (
    NEW.id,v_merchant_id,NEW.subtotal_cents,NEW.service_fee_cents,
    NEW.delivery_fee_cents,coalesce(NEW.driver_earning_cents_snapshot,0),
    NEW.delivery_fee_cents-coalesce(NEW.driver_earning_cents_snapshot,0)
  )
  ON CONFLICT(order_id) DO NOTHING;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS orders_create_financial_ledger ON public.orders;
CREATE TRIGGER orders_create_financial_ledger
AFTER INSERT ON public.orders
FOR EACH ROW
EXECUTE FUNCTION private.create_order_financial_ledger();

-- Create a driver earning only when delivery is confirmed as completed.
-- Cancelled and failed orders do not create driver earnings.
CREATE OR REPLACE FUNCTION private.update_financial_ledger_on_order_status()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE
  v_merchant_id uuid;
  v_driver_id uuid;
  v_driver_amount integer;
BEGIN
  IF NEW.status IS NOT DISTINCT FROM OLD.status THEN
    RETURN NEW;
  END IF;

  IF NEW.status='delivered' THEN
    SELECT merchant_id INTO v_merchant_id
    FROM public.stores WHERE id=NEW.store_id;

    INSERT INTO public.order_financial_ledger(
      order_id,merchant_id,food_subtotal_cents,service_fee_cents,
      delivery_fee_cents,driver_earning_cents,delivery_margin_cents,
      fulfilment_state,driver_payout_state
    ) VALUES (
      NEW.id,v_merchant_id,NEW.subtotal_cents,NEW.service_fee_cents,
      NEW.delivery_fee_cents,coalesce(NEW.driver_earning_cents_snapshot,2000),
      NEW.delivery_fee_cents-coalesce(NEW.driver_earning_cents_snapshot,2000),
      'completed','needs_review'
    )
    ON CONFLICT(order_id) DO NOTHING;

    SELECT d.driver_id INTO v_driver_id
    FROM public.deliveries d
    WHERE d.order_id=NEW.id;

    v_driver_amount := coalesce(NEW.driver_earning_cents_snapshot,2000);

    IF v_driver_id IS NOT NULL THEN
      INSERT INTO public.driver_earnings(order_id,driver_id,amount_cents)
      VALUES(NEW.id,v_driver_id,v_driver_amount)
      ON CONFLICT(order_id) DO NOTHING;

      UPDATE public.order_financial_ledger
      SET fulfilment_state='completed',
          driver_payout_state='outstanding',
          updated_at=now()
      WHERE order_id=NEW.id;
    ELSE
      UPDATE public.order_financial_ledger
      SET fulfilment_state='completed',
          driver_payout_state='needs_review',
          updated_at=now()
      WHERE order_id=NEW.id;
    END IF;

  ELSIF NEW.status='cancelled' THEN
    UPDATE public.order_financial_ledger
    SET fulfilment_state='cancelled',driver_payout_state='not_due',updated_at=now()
    WHERE order_id=NEW.id;

  ELSIF NEW.status='failed' THEN
    UPDATE public.order_financial_ledger
    SET fulfilment_state='failed',driver_payout_state='not_due',updated_at=now()
    WHERE order_id=NEW.id;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS orders_update_financial_ledger_on_status ON public.orders;
CREATE TRIGGER orders_update_financial_ledger_on_status
AFTER UPDATE OF status ON public.orders
FOR EACH ROW
EXECUTE FUNCTION private.update_financial_ledger_on_order_status();

-- Public checkout quote. The final amounts are recalculated server-side on order creation.
CREATE OR REPLACE FUNCTION public.get_checkout_fee_quote(
  p_area text,
  p_subtotal_cents integer
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_delivery_fee integer;
  v_service_rate integer;
  v_service_fee integer;
BEGIN
  IF p_subtotal_cents IS NULL OR p_subtotal_cents < 0 THEN
    RAISE EXCEPTION 'Invalid food subtotal.';
  END IF;

  SELECT fee_cents INTO v_delivery_fee
  FROM public.delivery_area_fees
  WHERE area_key=lower(regexp_replace(trim(coalesce(p_area,'')), '[[:space:]]+', ' ', 'g'))
    AND is_active=true
  LIMIT 1;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Delivery has not been configured for this area yet.';
  END IF;

  SELECT service_fee_basis_points INTO v_service_rate
  FROM public.platform_financial_settings
  WHERE singleton=true;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Dash Express financial settings have not been configured.';
  END IF;

  v_service_fee := round((p_subtotal_cents::numeric*v_service_rate)/10000)::integer;

  RETURN jsonb_build_object(
    'food_subtotal_cents',p_subtotal_cents,
    'service_fee_basis_points',v_service_rate,
    'service_fee_cents',v_service_fee,
    'delivery_fee_cents',v_delivery_fee,
    'total_cents',p_subtotal_cents+v_service_fee+v_delivery_fee
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_checkout_fee_quote(text,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_checkout_fee_quote(text,integer) TO anon,authenticated;

-- Administrator controls for the default service fee and driver delivery tariff.
CREATE OR REPLACE FUNCTION public.admin_update_financial_settings(
  p_service_fee_basis_points integer,
  p_driver_earning_cents integer
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;
  IF p_service_fee_basis_points IS NULL OR p_service_fee_basis_points NOT BETWEEN 0 AND 10000 THEN
    RAISE EXCEPTION 'The service fee must be between 0 and 100 percent.';
  END IF;
  IF p_driver_earning_cents IS NULL OR p_driver_earning_cents NOT BETWEEN 0 AND 100000 THEN
    RAISE EXCEPTION 'Driver earnings must be between R0.00 and R1,000.00 per delivery.';
  END IF;

  UPDATE public.platform_financial_settings
  SET service_fee_basis_points=p_service_fee_basis_points,
      driver_earning_cents=p_driver_earning_cents,
      updated_at=now(),
      updated_by=auth.uid()
  WHERE singleton=true;

  RETURN true;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_list_order_financial_ledger(
  p_fulfilment_state text DEFAULT 'all'
)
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
  IF p_fulfilment_state NOT IN ('all','awaiting_fulfilment','completed','cancelled','failed') THEN
    RAISE EXCEPTION 'Invalid fulfilment filter.';
  END IF;

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'order_id',l.order_id,'order_number',o.order_number,
    'merchant_id',l.merchant_id,'merchant_name',m.trading_name,
    'food_subtotal_cents',l.food_subtotal_cents,
    'service_fee_cents',l.service_fee_cents,
    'delivery_fee_cents',l.delivery_fee_cents,
    'driver_earning_cents',l.driver_earning_cents,
    'delivery_margin_cents',l.delivery_margin_cents,
    'payment_provider',l.payment_provider,
    'provider_payment_reference',l.provider_payment_reference,
    'payment_state',l.payment_state,
    'fulfilment_state',l.fulfilment_state,
    'driver_payout_state',l.driver_payout_state,
    'created_at',l.created_at
  ) ORDER BY l.created_at DESC),'[]'::jsonb)
  INTO v_result
  FROM public.order_financial_ledger l
  JOIN public.orders o ON o.id=l.order_id
  JOIN public.merchants m ON m.id=l.merchant_id
  WHERE p_fulfilment_state='all' OR l.fulfilment_state=p_fulfilment_state;

  RETURN v_result;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_list_driver_earnings(
  p_status text DEFAULT 'all'
)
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
  IF p_status NOT IN ('all','outstanding','paid') THEN
    RAISE EXCEPTION 'Invalid driver payout status.';
  END IF;

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'id',e.id,'order_id',e.order_id,'order_number',o.order_number,
    'driver_id',e.driver_id,'driver_name',u.full_name,
    'amount_cents',e.amount_cents,'status',e.status,
    'created_at',e.created_at,'paid_at',e.paid_at,
    'payout_reference',e.payout_reference
  ) ORDER BY e.created_at DESC),'[]'::jsonb)
  INTO v_result
  FROM public.driver_earnings e
  JOIN public.orders o ON o.id=e.order_id
  JOIN public.drivers d ON d.id=e.driver_id
  JOIN public.users u ON u.id=d.user_id
  WHERE p_status='all' OR e.status=p_status;

  RETURN v_result;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_mark_driver_earning_paid(
  p_earning_id uuid,
  p_payout_reference text
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;
  IF length(trim(coalesce(p_payout_reference,''))) < 2 THEN
    RAISE EXCEPTION 'Enter the bank transfer or payout reference.';
  END IF;

  UPDATE public.driver_earnings
  SET status='paid',paid_at=now(),payout_reference=trim(p_payout_reference)
  WHERE id=p_earning_id AND status='outstanding';

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Outstanding driver earning not found.';
  END IF;

  UPDATE public.order_financial_ledger l
  SET driver_payout_state='paid',updated_at=now()
  FROM public.driver_earnings e
  WHERE e.id=p_earning_id AND l.order_id=e.order_id;

  RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION public.admin_update_financial_settings(integer,integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_list_order_financial_ledger(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_list_driver_earnings(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_mark_driver_earning_paid(uuid,text) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.admin_update_financial_settings(integer,integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_list_order_financial_ledger(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_list_driver_earnings(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_mark_driver_earning_paid(uuid,text) TO authenticated;

COMMENT ON TABLE public.order_financial_ledger IS
  'Per-order expected marketplace allocations. This ledger does not move or confirm money.';
COMMENT ON COLUMN public.orders.service_fee_rate_basis_points IS
  'Service fee rate snapshotted when the order is created. Default 1000 basis points = 10%.';
COMMENT ON COLUMN public.orders.driver_earning_cents_snapshot IS
  'Driver payment tariff snapshotted when the order is created. Default R20.00.';


-- Drivers see their agreed per-delivery earnings, not the full customer delivery fee.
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
        'created_at',o.created_at,'delivery_fee_cents',o.delivery_fee_cents,'driver_earning_cents',coalesce(o.driver_earning_cents_snapshot,2000),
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
        'created_at',o.created_at,'delivery_fee_cents',o.delivery_fee_cents,'driver_earning_cents',coalesce(o.driver_earning_cents_snapshot,2000),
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
        'delivery_fee_cents',o.delivery_fee_cents,'driver_earning_cents',coalesce(o.driver_earning_cents_snapshot,2000),'store_name',s.name,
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

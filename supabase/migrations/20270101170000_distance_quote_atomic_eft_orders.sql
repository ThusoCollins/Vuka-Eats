-- Distance-priced EFT order persistence.
-- Local development migration only until the production migration history is reconciled.
-- Never apply this migration to the active production project without a reviewed cutover plan.

BEGIN;

CREATE TABLE private.delivery_pricing_policies (
  version text PRIMARY KEY CHECK (length(btrim(version)) BETWEEN 1 AND 80),
  base_fee_cents integer NOT NULL CHECK (base_fee_cents >= 0),
  per_km_rate_cents integer NOT NULL CHECK (per_km_rate_cents >= 0),
  minimum_fee_cents integer NOT NULL DEFAULT 0 CHECK (minimum_fee_cents >= 0),
  maximum_fee_cents integer CHECK (maximum_fee_cents IS NULL OR maximum_fee_cents >= minimum_fee_cents),
  billing_increment_meters integer NOT NULL DEFAULT 1000 CHECK (billing_increment_meters BETWEEN 1 AND 100000),
  service_fee_cents integer NOT NULL DEFAULT 1000 CHECK (service_fee_cents = 1000),
  is_active boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  activated_at timestamptz,
  CHECK (NOT is_active OR activated_at IS NOT NULL)
);

CREATE UNIQUE INDEX delivery_pricing_policies_one_active
  ON private.delivery_pricing_policies ((is_active))
  WHERE is_active;

CREATE TABLE private.verified_store_locations (
  store_id uuid PRIMARY KEY REFERENCES public.stores(id) ON DELETE RESTRICT,
  latitude numeric(10,7) NOT NULL CHECK (latitude BETWEEN -90 AND 90),
  longitude numeric(10,7) NOT NULL CHECK (longitude BETWEEN -180 AND 180),
  address_snapshot text NOT NULL CHECK (length(btrim(address_snapshot)) BETWEEN 5 AND 500),
  verification_reference text NOT NULL CHECK (length(btrim(verification_reference)) BETWEEN 1 AND 200),
  verified_by uuid NOT NULL,
  verified_at timestamptz NOT NULL,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE private.guest_checkout_sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  token_hash text NOT NULL UNIQUE CHECK (token_hash ~ '^[0-9a-f]{64},
  expires_at timestamptz NOT NULL,
  revoked_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (expires_at > created_at)
);

CREATE TABLE private.delivery_quotes (
  id uuid PRIMARY KEY,
  owner_user_id uuid REFERENCES auth.users(id) ON DELETE RESTRICT,
  guest_checkout_session_id uuid REFERENCES private.guest_checkout_sessions(id) ON DELETE RESTRICT,
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  delivery_area text NOT NULL,
  destination_snapshot jsonb NOT NULL CHECK (jsonb_typeof(destination_snapshot) = 'object'),
  pickup_snapshot jsonb NOT NULL CHECK (jsonb_typeof(pickup_snapshot) = 'object'),
  basket_snapshot jsonb NOT NULL CHECK (jsonb_typeof(basket_snapshot) = 'array'),
  destination_fingerprint text NOT NULL CHECK (length(destination_fingerprint) = 64),
  basket_fingerprint text NOT NULL CHECK (length(basket_fingerprint) = 64),
  pricing_policy_version text NOT NULL REFERENCES private.delivery_pricing_policies(version) ON DELETE RESTRICT,
  route_provider text NOT NULL CHECK (length(btrim(route_provider)) BETWEEN 1 AND 100),
  route_distance_meters integer NOT NULL CHECK (route_distance_meters > 0),
  route_duration_seconds integer NOT NULL CHECK (route_duration_seconds > 0),
  base_fee_cents integer NOT NULL CHECK (base_fee_cents >= 0),
  per_km_rate_cents integer NOT NULL CHECK (per_km_rate_cents >= 0),
  billing_increment_meters integer NOT NULL CHECK (billing_increment_meters > 0),
  subtotal_cents integer NOT NULL CHECK (subtotal_cents >= 0),
  delivery_fee_cents integer NOT NULL CHECK (delivery_fee_cents >= 0),
  service_fee_cents integer NOT NULL CHECK (service_fee_cents = 1000),
  total_cents integer NOT NULL CHECK (total_cents = subtotal_cents + delivery_fee_cents + service_fee_cents),
  issued_at timestamptz NOT NULL,
  expires_at timestamptz NOT NULL,
  consumed_at timestamptz,
  order_id uuid UNIQUE REFERENCES public.orders(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK ((owner_user_id IS NOT NULL)::integer + (guest_checkout_session_id IS NOT NULL)::integer = 1),
  CHECK (expires_at > issued_at AND expires_at <= issued_at + interval '15 minutes'),
  CHECK ((consumed_at IS NULL AND order_id IS NULL) OR (consumed_at IS NOT NULL AND order_id IS NOT NULL))
);

CREATE INDEX delivery_quotes_owner_expiry_idx
  ON private.delivery_quotes(owner_user_id, expires_at)
  WHERE owner_user_id IS NOT NULL AND consumed_at IS NULL;

CREATE INDEX delivery_quotes_guest_expiry_idx
  ON private.delivery_quotes(guest_checkout_session_id, expires_at)
  WHERE guest_checkout_session_id IS NOT NULL AND consumed_at IS NULL;

CREATE TABLE private.order_delivery_snapshots (
  order_id uuid PRIMARY KEY REFERENCES public.orders(id) ON DELETE RESTRICT,
  quote_id uuid NOT NULL UNIQUE REFERENCES private.delivery_quotes(id) ON DELETE RESTRICT,
  destination_snapshot jsonb NOT NULL,
  pickup_snapshot jsonb NOT NULL,
  route_provider text NOT NULL,
  route_distance_meters integer NOT NULL CHECK (route_distance_meters > 0),
  route_duration_seconds integer NOT NULL CHECK (route_duration_seconds > 0),
  pricing_policy_version text NOT NULL,
  quote_issued_at timestamptz NOT NULL,
  quote_expires_at timestamptz NOT NULL,
  subtotal_cents integer NOT NULL,
  delivery_fee_cents integer NOT NULL,
  service_fee_cents integer NOT NULL CHECK (service_fee_cents = 1000),
  total_cents integer NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.orders
  ADD COLUMN delivery_quote_id uuid
  REFERENCES private.delivery_quotes(id) ON DELETE RESTRICT;

CREATE INDEX orders_delivery_quote_id_idx
  ON public.orders(delivery_quote_id)
  WHERE delivery_quote_id IS NOT NULL;

ALTER TABLE private.delivery_pricing_policies ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.verified_store_locations ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.guest_checkout_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.delivery_quotes ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.order_delivery_snapshots ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON private.delivery_pricing_policies FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON private.verified_store_locations FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON private.guest_checkout_sessions FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON private.delivery_quotes FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON private.order_delivery_snapshots FROM PUBLIC, anon, authenticated, service_role;

COMMENT ON TABLE private.delivery_pricing_policies IS
  'Server-owned distance pricing policies. No active policy is seeded until commercial rates are approved.';
COMMENT ON TABLE private.verified_store_locations IS
  'Administrator-verified pickup coordinates. Legacy stores.latitude/longitude are not trusted for distance quotes.';
COMMENT ON TABLE private.guest_checkout_sessions IS
  'Short-lived guest checkout capabilities. Only SHA-256 token hashes are stored.';
COMMENT ON TABLE private.delivery_quotes IS
  'Private server-calculated delivery quotes. Browser roles have no direct access.';
COMMENT ON TABLE private.order_delivery_snapshots IS
  'Immutable delivery, routing and pricing provenance for each distance-priced order.';

CREATE OR REPLACE FUNCTION public.create_guest_checkout_session(p_token_hash text)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, private, pg_temp
AS $function$
DECLARE
  v_id uuid;
BEGIN
  IF p_token_hash IS NULL OR p_token_hash !~ '^[0-9a-f]{64}
    RAISE EXCEPTION 'A SHA-256 guest checkout token hash is required.';
  END IF;

  INSERT INTO private.guest_checkout_sessions(token_hash, expires_at)
  VALUES (p_token_hash, now() + interval '2 hours')
  RETURNING id INTO v_id;

  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.resolve_guest_checkout_session(p_token_hash text)
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, private, pg_temp
AS $function$
  SELECT id
  FROM private.guest_checkout_sessions
  WHERE token_hash = p_token_hash
    AND revoked_at IS NULL
    AND expires_at > now()
  LIMIT 1;
$function$;

CREATE OR REPLACE FUNCTION public.persist_distance_delivery_quote(p_record jsonb)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, private, extensions, pg_temp
AS $function$
DECLARE
  v_quote_id uuid;
  v_user_id uuid;
  v_guest_session_id uuid;
  v_store_id uuid;
  v_policy private.delivery_pricing_policies%ROWTYPE;
  v_store public.stores%ROWTYPE;
  v_location private.verified_store_locations%ROWTYPE;
  v_area_id uuid;
  v_destination jsonb;
  v_pickup jsonb;
  v_basket jsonb;
  v_distance integer;
  v_duration integer;
  v_billable_meters bigint;
  v_distance_fee bigint;
  v_delivery_fee bigint;
  v_subtotal bigint;
  v_service_fee integer;
  v_total bigint;
  v_issued_at timestamptz;
  v_expires_at timestamptz;
BEGIN
  IF p_record IS NULL OR jsonb_typeof(p_record) <> 'object' THEN
    RAISE EXCEPTION 'A server-generated delivery quote record is required.';
  END IF;

  v_quote_id := (p_record->>'quoteId')::uuid;
  v_user_id := nullif(p_record->>'ownerUserId', '')::uuid;
  v_guest_session_id := nullif(p_record->>'guestCheckoutSessionId', '')::uuid;
  v_store_id := (p_record->>'storeId')::uuid;
  v_destination := p_record->'destinationSnapshot';
  v_pickup := p_record->'pickupSnapshot';
  v_basket := p_record->'basketSnapshot';
  v_distance := (p_record->>'routeDistanceMeters')::integer;
  v_duration := (p_record->>'routeDurationSeconds')::integer;
  v_subtotal := (p_record->>'subtotalCents')::bigint;
  v_service_fee := (p_record->>'serviceFeeCents')::integer;
  v_issued_at := (p_record->>'issuedAt')::timestamptz;
  v_expires_at := (p_record->>'expiresAt')::timestamptz;

  IF ((v_user_id IS NOT NULL)::integer + (v_guest_session_id IS NOT NULL)::integer) <> 1 THEN
    RAISE EXCEPTION 'Exactly one verified customer or guest checkout owner is required.';
  END IF;
  IF v_user_id IS NOT NULL AND NOT private.is_customer_account(v_user_id) THEN
    RAISE EXCEPTION USING ERRCODE='P0001', MESSAGE='DASH_CUSTOMER_ACCOUNT_REQUIRED';
  END IF;
  IF v_guest_session_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM private.guest_checkout_sessions
    WHERE id=v_guest_session_id AND revoked_at IS NULL AND expires_at > now()
  ) THEN
    RAISE EXCEPTION 'The guest checkout session is invalid or expired.';
  END IF;
  IF v_destination IS NULL OR jsonb_typeof(v_destination) IS DISTINCT FROM 'object'
     OR v_pickup IS NULL OR jsonb_typeof(v_pickup) IS DISTINCT FROM 'object'
     OR v_basket IS NULL OR jsonb_typeof(v_basket) IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'The quote destination, pickup or basket snapshot is invalid.';
  END IF;
  IF jsonb_array_length(v_basket) NOT BETWEEN 1 AND 30 THEN
    RAISE EXCEPTION 'The quote basket must contain between 1 and 30 items.';
  END IF;
  IF v_distance IS NULL OR v_distance <= 0 OR v_duration IS NULL OR v_duration <= 0
     OR v_subtotal IS NULL OR v_subtotal < 0 OR v_service_fee IS DISTINCT FROM 1000
     OR v_issued_at IS NULL OR v_expires_at IS NULL
     OR v_expires_at <= v_issued_at
     OR v_expires_at > v_issued_at + interval '15 minutes'
     OR v_issued_at > now() + interval '30 seconds'
     OR v_expires_at <= now() THEN
    RAISE EXCEPTION 'The quote values or timestamps are invalid.';
  END IF;

  SELECT * INTO v_policy
  FROM private.delivery_pricing_policies
  WHERE version=p_record->>'pricingPolicyVersion' AND is_active=true
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The delivery pricing policy is not active. Request a new quote later.';
  END IF;

  v_billable_meters :=
    ((v_distance::bigint + v_policy.billing_increment_meters - 1)
      / v_policy.billing_increment_meters) * v_policy.billing_increment_meters;
  v_distance_fee := (v_billable_meters * v_policy.per_km_rate_cents + 999) / 1000;
  v_delivery_fee := greatest(v_policy.minimum_fee_cents::bigint,
    v_policy.base_fee_cents::bigint + v_distance_fee);
  IF v_policy.maximum_fee_cents IS NOT NULL THEN
    v_delivery_fee := least(v_delivery_fee, v_policy.maximum_fee_cents::bigint);
  END IF;
  v_total := v_subtotal + v_delivery_fee + 1000;

  IF v_delivery_fee > 2147483647 OR v_total > 2147483647
     OR v_total IS DISTINCT FROM (p_record->>'totalCents')::bigint
     OR v_delivery_fee IS DISTINCT FROM (p_record->>'deliveryFeeCents')::bigint THEN
    RAISE EXCEPTION 'The submitted quote does not match the active pricing policy.';
  END IF;

  SELECT * INTO v_store FROM public.stores WHERE id=v_store_id FOR SHARE;
  IF NOT FOUND OR NOT v_store.is_published OR NOT v_store.is_open THEN
    RAISE EXCEPTION 'This food business is not currently accepting orders.';
  END IF;

  SELECT * INTO v_location
  FROM private.verified_store_locations
  WHERE store_id=v_store_id AND is_active=true
  FOR SHARE;
  IF NOT FOUND
     OR (v_pickup->>'latitude')::numeric <> v_location.latitude
     OR (v_pickup->>'longitude')::numeric <> v_location.longitude
     OR nullif(v_pickup->>'verifiedAt','')::timestamptz IS DISTINCT FROM v_location.verified_at THEN
    RAISE EXCEPTION 'The verified store pickup location has changed. Request a new quote.';
  END IF;

  v_area_id := public.resolve_delivery_area_fee_id(p_record->>'deliveryArea');
  IF v_area_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.delivery_area_fees WHERE id=v_area_id AND is_active=true
  ) OR NOT EXISTS (
    SELECT 1 FROM public.store_service_areas
    WHERE store_id=v_store_id AND delivery_area_fee_id=v_area_id AND status='active'
  ) OR EXISTS (
    SELECT 1 FROM public.store_delivery_area_exclusions
    WHERE store_id=v_store_id AND delivery_area_fee_id=v_area_id
  ) THEN
    RAISE EXCEPTION 'This food business is not approved to deliver to the selected area.';
  END IF;

  INSERT INTO private.delivery_quotes(
    id,owner_user_id,guest_checkout_session_id,store_id,delivery_area,
    destination_snapshot,pickup_snapshot,basket_snapshot,
    destination_fingerprint,basket_fingerprint,pricing_policy_version,
    route_provider,route_distance_meters,route_duration_seconds,
    base_fee_cents,per_km_rate_cents,billing_increment_meters,
    subtotal_cents,delivery_fee_cents,service_fee_cents,total_cents,
    issued_at,expires_at
  ) VALUES (
    v_quote_id,v_user_id,v_guest_session_id,v_store_id,p_record->>'deliveryArea',
    v_destination,v_pickup,v_basket,
    p_record->>'destinationFingerprint',p_record->>'basketFingerprint',
    v_policy.version,p_record->>'routeProvider',v_distance,v_duration,
    v_policy.base_fee_cents,v_policy.per_km_rate_cents,v_policy.billing_increment_meters,
    v_subtotal::integer,v_delivery_fee::integer,1000,v_total::integer,
    v_issued_at,v_expires_at
  );

  RETURN v_quote_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.place_distance_priced_eft_order(
  p_quote_id uuid,
  p_actor_user_id uuid,
  p_guest_checkout_session_id uuid,
  p_customer_name text,
  p_customer_phone text,
  p_customer_email text,
  p_delivery_instructions text DEFAULT NULL,
  p_customer_note text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, private, extensions, pg_temp
AS $function$
DECLARE
  v_quote private.delivery_quotes%ROWTYPE;
  v_policy private.delivery_pricing_policies%ROWTYPE;
  v_store public.stores%ROWTYPE;
  v_location private.verified_store_locations%ROWTYPE;
  v_product public.products%ROWTYPE;
  v_item jsonb;
  v_area_id uuid;
  v_address_id uuid;
  v_order_id uuid;
  v_order_number bigint;
  v_tracking_token uuid;
  v_customer_name text := btrim(coalesce(p_customer_name,''));
  v_customer_phone text := btrim(coalesce(p_customer_phone,''));
  v_customer_email text := nullif(btrim(coalesce(p_customer_email,'')),'');
  v_address_line text;
  v_area text;
  v_latitude numeric;
  v_longitude numeric;
  v_subtotal bigint := 0;
  v_line_total bigint;
  v_qty integer;
  v_product_id uuid;
  v_pin text;
  v_pin_hash text;
  v_random bytea := extensions.gen_random_bytes(4);
  v_existing_order public.orders%ROWTYPE;
  v_payment_reference text;
  v_route_snapshot jsonb;
BEGIN
  IF p_quote_id IS NULL
     OR ((p_actor_user_id IS NOT NULL)::integer + (p_guest_checkout_session_id IS NOT NULL)::integer) <> 1 THEN
    RAISE EXCEPTION 'A quote and exactly one verified checkout owner are required.';
  END IF;
  IF length(v_customer_name) NOT BETWEEN 2 AND 120
     OR length(v_customer_phone) NOT BETWEEN 7 AND 30 THEN
    RAISE EXCEPTION 'Enter a valid recipient name and mobile number.';
  END IF;
  IF p_actor_user_id IS NOT NULL AND NOT private.is_customer_account(p_actor_user_id) THEN
    RAISE EXCEPTION USING ERRCODE='P0001', MESSAGE='DASH_CUSTOMER_ACCOUNT_REQUIRED';
  END IF;
  IF p_guest_checkout_session_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM private.guest_checkout_sessions
    WHERE id=p_guest_checkout_session_id AND revoked_at IS NULL AND expires_at > now()
  ) THEN
    RAISE EXCEPTION 'The guest checkout session is invalid or expired.';
  END IF;

  SELECT * INTO v_quote
  FROM private.delivery_quotes
  WHERE id=p_quote_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The delivery quote could not be found.';
  END IF;
  IF v_quote.owner_user_id IS DISTINCT FROM p_actor_user_id
     OR v_quote.guest_checkout_session_id IS DISTINCT FROM p_guest_checkout_session_id THEN
    RAISE EXCEPTION 'The delivery quote belongs to a different checkout session.';
  END IF;

  IF v_quote.order_id IS NOT NULL THEN
    SELECT * INTO v_existing_order FROM public.orders WHERE id=v_quote.order_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'The quote has already been consumed.'; END IF;
    RETURN jsonb_build_object(
      'order_id',v_existing_order.id,
      'order_number',v_existing_order.order_number,
      'tracking_token',v_existing_order.guest_access_token,
      'delivery_pin',v_existing_order.delivery_pin,
      'status',v_existing_order.status,
      'subtotal_cents',v_existing_order.subtotal_cents,
      'delivery_fee_cents',v_existing_order.delivery_fee_cents,
      'service_fee_cents',v_existing_order.service_fee_cents,
      'total_cents',v_existing_order.total_cents,
      'payment_method','eft_manual',
      'payment_reference','DASH-'||v_existing_order.order_number
    );
  END IF;

  IF v_quote.consumed_at IS NOT NULL OR v_quote.expires_at <= now()
     OR v_quote.issued_at > now() THEN
    RAISE EXCEPTION 'The delivery quote has expired or is no longer usable. Request a new quote.';
  END IF;

  SELECT * INTO v_policy
  FROM private.delivery_pricing_policies
  WHERE version=v_quote.pricing_policy_version AND is_active=true
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The delivery pricing policy changed. Request a new quote.';
  END IF;

  IF public.get_public_eft_bank_details() IS NULL THEN
    RAISE EXCEPTION 'EFT bank details have not been configured yet. Please try again later or contact Dash Express.';
  END IF;

  SELECT * INTO v_store FROM public.stores WHERE id=v_quote.store_id FOR UPDATE;
  IF NOT FOUND OR NOT v_store.is_published OR NOT v_store.is_open THEN
    RAISE EXCEPTION 'This food business is not currently accepting orders.';
  END IF;

  SELECT * INTO v_location
  FROM private.verified_store_locations
  WHERE store_id=v_quote.store_id AND is_active=true
  FOR SHARE;
  IF NOT FOUND
     OR (v_quote.pickup_snapshot->>'latitude')::numeric <> v_location.latitude
     OR (v_quote.pickup_snapshot->>'longitude')::numeric <> v_location.longitude
     OR nullif(v_quote.pickup_snapshot->>'verifiedAt','')::timestamptz IS DISTINCT FROM v_location.verified_at THEN
    RAISE EXCEPTION 'The verified store pickup location changed. Request a new quote.';
  END IF;

  v_area := v_quote.delivery_area;
  v_area_id := public.resolve_delivery_area_fee_id(v_area);
  IF v_area_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.delivery_area_fees WHERE id=v_area_id AND is_active=true
  ) OR NOT EXISTS (
    SELECT 1 FROM public.store_service_areas
    WHERE store_id=v_quote.store_id AND delivery_area_fee_id=v_area_id AND status='active'
  ) OR EXISTS (
    SELECT 1 FROM public.store_delivery_area_exclusions
    WHERE store_id=v_quote.store_id AND delivery_area_fee_id=v_area_id
  ) THEN
    RAISE EXCEPTION 'This food business is no longer approved to deliver to the selected area.';
  END IF;

  v_latitude := (v_quote.destination_snapshot->>'latitude')::numeric;
  v_longitude := (v_quote.destination_snapshot->>'longitude')::numeric;
  v_address_line := btrim(coalesce(v_quote.destination_snapshot->>'addressLine',''));
  IF length(v_address_line) NOT BETWEEN 5 AND 300
     OR v_latitude IS NULL OR v_latitude NOT BETWEEN -90 AND 90
     OR v_longitude IS NULL OR v_longitude NOT BETWEEN -180 AND 180
     OR coalesce(v_quote.destination_snapshot->>'confirmedAt','') = '' THEN
    RAISE EXCEPTION 'The confirmed delivery destination is incomplete.';
  END IF;
  IF public.delivery_area_distance_km(
    v_location.latitude,v_location.longitude,v_latitude,v_longitude
  ) > v_store.delivery_radius_km THEN
    RAISE EXCEPTION 'The confirmed delivery destination is outside this store''s approved service radius.';
  END IF;

  IF v_quote.service_fee_cents <> 1000
     OR v_quote.total_cents <> v_quote.subtotal_cents + v_quote.delivery_fee_cents + 1000 THEN
    RAISE EXCEPTION 'The stored quote total is invalid.';
  END IF;

  IF jsonb_array_length(v_quote.basket_snapshot) NOT BETWEEN 1 AND 30 THEN
    RAISE EXCEPTION 'The stored basket is invalid.';
  END IF;

  -- Lock products in deterministic ID order, re-check current price/availability/stock,
  -- and recompute the subtotal before any order or payment rows are created.
  FOR v_item IN
    SELECT value FROM jsonb_array_elements(v_quote.basket_snapshot)
    ORDER BY value->>'productId'
  LOOP
    v_product_id := (v_item->>'productId')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    IF v_qty NOT BETWEEN 1 AND 20 THEN
      RAISE EXCEPTION 'The stored basket contains an invalid quantity.';
    END IF;

    SELECT * INTO v_product
    FROM public.products
    WHERE id=v_product_id
    FOR UPDATE;
    IF NOT FOUND OR v_product.store_id <> v_quote.store_id
       OR NOT v_product.is_available
       OR v_product.price_cents <> (v_item->>'unitPriceCents')::integer
       OR v_product.name <> (v_item->>'productName') THEN
      RAISE EXCEPTION 'A menu item price or availability changed. Request a new quote.';
    END IF;
    IF v_product.stock_quantity IS NOT NULL AND v_product.stock_quantity < v_qty THEN
      RAISE EXCEPTION 'There is not enough stock for %.',v_product.name;
    END IF;
    v_line_total := v_product.price_cents::bigint * v_qty;
    IF v_line_total > 2147483647 THEN
      RAISE EXCEPTION 'A basket line exceeds the supported order amount.';
    END IF;
    v_subtotal := v_subtotal + v_line_total;
    IF v_subtotal > 2147483647 THEN
      RAISE EXCEPTION 'The basket subtotal exceeds the supported order amount.';
    END IF;
  END LOOP;

  IF v_subtotal <> v_quote.subtotal_cents THEN
    RAISE EXCEPTION 'The basket subtotal changed. Request a new quote.';
  END IF;

  INSERT INTO public.customer_addresses(
    user_id,recipient_name,phone,address_line,suburb,city,province,postal_code,
    latitude,longitude,delivery_instructions
  ) VALUES (
    p_actor_user_id,v_customer_name,v_customer_phone,v_address_line,
    nullif(v_quote.destination_snapshot->>'suburb',''),
    coalesce(nullif(v_quote.destination_snapshot->>'city',''),v_area),
    nullif(v_quote.destination_snapshot->>'province',''),
    nullif(v_quote.destination_snapshot->>'postalCode',''),
    v_latitude,v_longitude,
    nullif(btrim(coalesce(p_delivery_instructions,'')),'')
  ) RETURNING id INTO v_address_id;

  v_pin := lpad(mod(
    get_byte(v_random,0)::bigint*16777216
    + get_byte(v_random,1)::bigint*65536
    + get_byte(v_random,2)::bigint*256
    + get_byte(v_random,3)::bigint,1000000
  )::text,6,'0');
  v_pin_hash := extensions.crypt(v_pin,extensions.gen_salt('bf',10));

  INSERT INTO public.orders(
    customer_id,store_id,address_id,status,currency,subtotal_cents,
    delivery_fee_cents,service_fee_cents,total_cents,customer_note,
    guest_name,guest_phone,guest_email,delivery_area,delivery_instructions,
    delivery_pin_hash,delivery_pin,delivery_quote_id,payment_method
  ) VALUES (
    p_actor_user_id,v_quote.store_id,v_address_id,'pending_payment','ZAR',
    v_quote.subtotal_cents,v_quote.delivery_fee_cents,1000,v_quote.total_cents,
    nullif(btrim(coalesce(p_customer_note,'')),''),
    v_customer_name,v_customer_phone,v_customer_email,v_area,
    nullif(btrim(coalesce(p_delivery_instructions,'')),''),
    v_pin_hash,v_pin,v_quote.id,'eft_manual'
  ) RETURNING id,order_number,guest_access_token INTO v_order_id,v_order_number,v_tracking_token;

  -- Recreate the exact server-priced basket from the locked, revalidated rows.
  FOR v_item IN
    SELECT value FROM jsonb_array_elements(v_quote.basket_snapshot)
    ORDER BY value->>'productId'
  LOOP
    v_product_id := (v_item->>'productId')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    SELECT * INTO v_product FROM public.products WHERE id=v_product_id;
    v_line_total := v_product.price_cents::bigint * v_qty;

    INSERT INTO public.order_items(
      order_id,product_id,product_name_snapshot,unit_price_cents,quantity,
      selected_options,line_total_cents
    ) VALUES (
      v_order_id,v_product.id,v_product.name,v_product.price_cents,v_qty,
      coalesce(v_item->'selectedOptions','[]'::jsonb),v_line_total::integer
    );

    UPDATE public.products
    SET stock_quantity=stock_quantity-v_qty
    WHERE id=v_product_id AND stock_quantity IS NOT NULL;
  END LOOP;

  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  VALUES (
    v_order_id,p_actor_user_id,NULL,'pending_payment',
    'Order submitted. Awaiting EFT payment and administrator verification.'
  );

  v_payment_reference := 'DASH-'||v_order_number;
  INSERT INTO public.payments(order_id,provider,provider_reference,status,amount_cents,currency)
  VALUES(v_order_id,'manual_eft',v_payment_reference,'pending',v_quote.total_cents,'ZAR');

  UPDATE public.order_financial_ledger
  SET payment_provider='manual_eft',
      provider_payment_reference=v_payment_reference,
      payment_state='pending',
      updated_at=now()
  WHERE order_id=v_order_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The order financial ledger could not be initialised.';
  END IF;

  INSERT INTO private.order_delivery_snapshots(
    order_id,quote_id,destination_snapshot,pickup_snapshot,
    route_provider,route_distance_meters,route_duration_seconds,
    pricing_policy_version,quote_issued_at,quote_expires_at,
    subtotal_cents,delivery_fee_cents,service_fee_cents,total_cents
  ) VALUES (
    v_order_id,v_quote.id,v_quote.destination_snapshot,v_quote.pickup_snapshot,
    v_quote.route_provider,v_quote.route_distance_meters,v_quote.route_duration_seconds,
    v_quote.pricing_policy_version,v_quote.issued_at,v_quote.expires_at,
    v_quote.subtotal_cents,v_quote.delivery_fee_cents,v_quote.service_fee_cents,v_quote.total_cents
  );

  UPDATE private.delivery_quotes
  SET consumed_at=now(),order_id=v_order_id
  WHERE id=v_quote.id AND consumed_at IS NULL AND order_id IS NULL;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The delivery quote could not be consumed.';
  END IF;

  RETURN jsonb_build_object(
    'order_id',v_order_id,
    'order_number',v_order_number,
    'tracking_token',v_tracking_token,
    'delivery_pin',v_pin,
    'status','pending_payment',
    'subtotal_cents',v_quote.subtotal_cents,
    'delivery_fee_cents',v_quote.delivery_fee_cents,
    'service_fee_cents',1000,
    'total_cents',v_quote.total_cents,
    'payment_method','eft_manual',
    'payment_reference',v_payment_reference
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.enforce_order_delivery_radius()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $function$
DECLARE
  v_store public.stores%ROWTYPE;
  v_address public.customer_addresses%ROWTYPE;
  v_area_id uuid;
  v_area public.delivery_area_fees%ROWTYPE;
  v_elig record;
  v_customer_distance numeric;
  v_quote private.delivery_quotes%ROWTYPE;
BEGIN
  IF NEW.delivery_quote_id IS NOT NULL THEN
    SELECT * INTO v_quote
    FROM private.delivery_quotes
    WHERE id=NEW.delivery_quote_id;
    IF NOT FOUND
       OR v_quote.store_id <> NEW.store_id
       OR v_quote.consumed_at IS NOT NULL
       OR v_quote.order_id IS NOT NULL
       OR v_quote.expires_at <= now()
       OR v_quote.delivery_fee_cents <> NEW.delivery_fee_cents
       OR v_quote.subtotal_cents <> NEW.subtotal_cents THEN
      RAISE EXCEPTION 'The distance delivery quote is invalid or already consumed.';
    END IF;
    RETURN NEW;
  END IF;

  SELECT * INTO v_store FROM public.stores WHERE id=NEW.store_id;
  SELECT * INTO v_address FROM public.customer_addresses WHERE id=NEW.address_id;
  v_area_id:=public.resolve_delivery_area_fee_id(NEW.delivery_area);
  IF v_area_id IS NULL THEN
    RAISE EXCEPTION 'The selected delivery area could not be resolved.';
  END IF;
  SELECT * INTO v_area FROM public.delivery_area_fees WHERE id=v_area_id;
  IF NOT FOUND OR NOT v_area.is_active THEN
    RAISE EXCEPTION 'The selected delivery area is not active.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.store_delivery_area_exclusions x
    WHERE x.store_id=NEW.store_id AND x.delivery_area_fee_id=v_area_id
  ) THEN
    RAISE EXCEPTION 'This restaurant cannot deliver to the selected area.';
  END IF;

  SELECT * INTO v_elig
  FROM public.store_delivery_area_eligibility(NEW.store_id,v_area_id);
  IF coalesce(v_elig.coordinates_configured,false) AND NOT coalesce(v_elig.is_eligible,false) THEN
    RAISE EXCEPTION 'The selected delivery area is outside this restaurant''s approved delivery radius.';
  END IF;

  IF v_store.latitude IS NOT NULL AND v_store.longitude IS NOT NULL
     AND (v_address.latitude IS NULL OR v_address.longitude IS NULL) THEN
    RAISE EXCEPTION 'Add a delivery GPS pin or resolve your written address on the map before placing this order.';
  END IF;

  IF v_store.latitude IS NOT NULL AND v_store.longitude IS NOT NULL
     AND v_address.latitude IS NOT NULL AND v_address.longitude IS NOT NULL THEN
    v_customer_distance:=public.delivery_area_distance_km(
      v_store.latitude,v_store.longitude,v_address.latitude,v_address.longitude
    );
    IF v_customer_distance>v_store.delivery_radius_km THEN
      RAISE EXCEPTION 'The delivery address is % km away, outside this restaurant''s % km delivery radius.',
        round(v_customer_distance,1),v_store.delivery_radius_km;
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.create_guest_checkout_session(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_guest_checkout_session(bytea) TO service_role;
REVOKE ALL ON FUNCTION public.resolve_guest_checkout_session(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.resolve_guest_checkout_session(bytea) TO service_role;
REVOKE ALL ON FUNCTION public.persist_distance_delivery_quote(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.persist_distance_delivery_quote(jsonb) TO service_role;
REVOKE ALL ON FUNCTION public.place_distance_priced_eft_order(uuid,uuid,uuid,text,text,text,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.place_distance_priced_eft_order(uuid,uuid,uuid,text,text,text,text,text) TO service_role;

COMMIT;
),
  expires_at timestamptz NOT NULL,
  revoked_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (expires_at > created_at)
);

CREATE TABLE private.delivery_quotes (
  id uuid PRIMARY KEY,
  owner_user_id uuid REFERENCES auth.users(id) ON DELETE RESTRICT,
  guest_checkout_session_id uuid REFERENCES private.guest_checkout_sessions(id) ON DELETE RESTRICT,
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  delivery_area text NOT NULL,
  destination_snapshot jsonb NOT NULL CHECK (jsonb_typeof(destination_snapshot) = 'object'),
  pickup_snapshot jsonb NOT NULL CHECK (jsonb_typeof(pickup_snapshot) = 'object'),
  basket_snapshot jsonb NOT NULL CHECK (jsonb_typeof(basket_snapshot) = 'array'),
  destination_fingerprint text NOT NULL CHECK (length(destination_fingerprint) = 64),
  basket_fingerprint text NOT NULL CHECK (length(basket_fingerprint) = 64),
  pricing_policy_version text NOT NULL REFERENCES private.delivery_pricing_policies(version) ON DELETE RESTRICT,
  route_provider text NOT NULL CHECK (length(btrim(route_provider)) BETWEEN 1 AND 100),
  route_distance_meters integer NOT NULL CHECK (route_distance_meters > 0),
  route_duration_seconds integer NOT NULL CHECK (route_duration_seconds > 0),
  base_fee_cents integer NOT NULL CHECK (base_fee_cents >= 0),
  per_km_rate_cents integer NOT NULL CHECK (per_km_rate_cents >= 0),
  billing_increment_meters integer NOT NULL CHECK (billing_increment_meters > 0),
  subtotal_cents integer NOT NULL CHECK (subtotal_cents >= 0),
  delivery_fee_cents integer NOT NULL CHECK (delivery_fee_cents >= 0),
  service_fee_cents integer NOT NULL CHECK (service_fee_cents = 1000),
  total_cents integer NOT NULL CHECK (total_cents = subtotal_cents + delivery_fee_cents + service_fee_cents),
  issued_at timestamptz NOT NULL,
  expires_at timestamptz NOT NULL,
  consumed_at timestamptz,
  order_id uuid UNIQUE REFERENCES public.orders(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK ((owner_user_id IS NOT NULL)::integer + (guest_checkout_session_id IS NOT NULL)::integer = 1),
  CHECK (expires_at > issued_at AND expires_at <= issued_at + interval '15 minutes'),
  CHECK ((consumed_at IS NULL AND order_id IS NULL) OR (consumed_at IS NOT NULL AND order_id IS NOT NULL))
);

CREATE INDEX delivery_quotes_owner_expiry_idx
  ON private.delivery_quotes(owner_user_id, expires_at)
  WHERE owner_user_id IS NOT NULL AND consumed_at IS NULL;

CREATE INDEX delivery_quotes_guest_expiry_idx
  ON private.delivery_quotes(guest_checkout_session_id, expires_at)
  WHERE guest_checkout_session_id IS NOT NULL AND consumed_at IS NULL;

CREATE TABLE private.order_delivery_snapshots (
  order_id uuid PRIMARY KEY REFERENCES public.orders(id) ON DELETE RESTRICT,
  quote_id uuid NOT NULL UNIQUE REFERENCES private.delivery_quotes(id) ON DELETE RESTRICT,
  destination_snapshot jsonb NOT NULL,
  pickup_snapshot jsonb NOT NULL,
  route_provider text NOT NULL,
  route_distance_meters integer NOT NULL CHECK (route_distance_meters > 0),
  route_duration_seconds integer NOT NULL CHECK (route_duration_seconds > 0),
  pricing_policy_version text NOT NULL,
  quote_issued_at timestamptz NOT NULL,
  quote_expires_at timestamptz NOT NULL,
  subtotal_cents integer NOT NULL,
  delivery_fee_cents integer NOT NULL,
  service_fee_cents integer NOT NULL CHECK (service_fee_cents = 1000),
  total_cents integer NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.orders
  ADD COLUMN delivery_quote_id uuid
  REFERENCES private.delivery_quotes(id) ON DELETE RESTRICT;

CREATE INDEX orders_delivery_quote_id_idx
  ON public.orders(delivery_quote_id)
  WHERE delivery_quote_id IS NOT NULL;

ALTER TABLE private.delivery_pricing_policies ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.verified_store_locations ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.guest_checkout_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.delivery_quotes ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.order_delivery_snapshots ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON private.delivery_pricing_policies FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON private.verified_store_locations FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON private.guest_checkout_sessions FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON private.delivery_quotes FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON private.order_delivery_snapshots FROM PUBLIC, anon, authenticated, service_role;

COMMENT ON TABLE private.delivery_pricing_policies IS
  'Server-owned distance pricing policies. No active policy is seeded until commercial rates are approved.';
COMMENT ON TABLE private.verified_store_locations IS
  'Administrator-verified pickup coordinates. Legacy stores.latitude/longitude are not trusted for distance quotes.';
COMMENT ON TABLE private.guest_checkout_sessions IS
  'Short-lived guest checkout capabilities. Only SHA-256 token hashes are stored.';
COMMENT ON TABLE private.delivery_quotes IS
  'Private server-calculated delivery quotes. Browser roles have no direct access.';
COMMENT ON TABLE private.order_delivery_snapshots IS
  'Immutable delivery, routing and pricing provenance for each distance-priced order.';

CREATE OR REPLACE FUNCTION public.create_guest_checkout_session(p_token_hash bytea)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, private, pg_temp
AS $function$
DECLARE
  v_id uuid;
BEGIN
  IF p_token_hash IS NULL OR octet_length(p_token_hash) <> 32 THEN
    RAISE EXCEPTION 'A SHA-256 guest checkout token hash is required.';
  END IF;

  INSERT INTO private.guest_checkout_sessions(token_hash, expires_at)
  VALUES (p_token_hash, now() + interval '2 hours')
  RETURNING id INTO v_id;

  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.resolve_guest_checkout_session(p_token_hash bytea)
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, private, pg_temp
AS $function$
  SELECT id
  FROM private.guest_checkout_sessions
  WHERE token_hash = p_token_hash
    AND revoked_at IS NULL
    AND expires_at > now()
  LIMIT 1;
$function$;

CREATE OR REPLACE FUNCTION public.persist_distance_delivery_quote(p_record jsonb)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, private, extensions, pg_temp
AS $function$
DECLARE
  v_quote_id uuid;
  v_user_id uuid;
  v_guest_session_id uuid;
  v_store_id uuid;
  v_policy private.delivery_pricing_policies%ROWTYPE;
  v_store public.stores%ROWTYPE;
  v_location private.verified_store_locations%ROWTYPE;
  v_area_id uuid;
  v_destination jsonb;
  v_pickup jsonb;
  v_basket jsonb;
  v_distance integer;
  v_duration integer;
  v_billable_meters bigint;
  v_distance_fee bigint;
  v_delivery_fee bigint;
  v_subtotal bigint;
  v_service_fee integer;
  v_total bigint;
  v_issued_at timestamptz;
  v_expires_at timestamptz;
BEGIN
  IF p_record IS NULL OR jsonb_typeof(p_record) <> 'object' THEN
    RAISE EXCEPTION 'A server-generated delivery quote record is required.';
  END IF;

  v_quote_id := (p_record->>'quoteId')::uuid;
  v_user_id := nullif(p_record->>'ownerUserId', '')::uuid;
  v_guest_session_id := nullif(p_record->>'guestCheckoutSessionId', '')::uuid;
  v_store_id := (p_record->>'storeId')::uuid;
  v_destination := p_record->'destinationSnapshot';
  v_pickup := p_record->'pickupSnapshot';
  v_basket := p_record->'basketSnapshot';
  v_distance := (p_record->>'routeDistanceMeters')::integer;
  v_duration := (p_record->>'routeDurationSeconds')::integer;
  v_subtotal := (p_record->>'subtotalCents')::bigint;
  v_service_fee := (p_record->>'serviceFeeCents')::integer;
  v_issued_at := (p_record->>'issuedAt')::timestamptz;
  v_expires_at := (p_record->>'expiresAt')::timestamptz;

  IF ((v_user_id IS NOT NULL)::integer + (v_guest_session_id IS NOT NULL)::integer) <> 1 THEN
    RAISE EXCEPTION 'Exactly one verified customer or guest checkout owner is required.';
  END IF;
  IF v_user_id IS NOT NULL AND NOT private.is_customer_account(v_user_id) THEN
    RAISE EXCEPTION USING ERRCODE='P0001', MESSAGE='DASH_CUSTOMER_ACCOUNT_REQUIRED';
  END IF;
  IF v_guest_session_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM private.guest_checkout_sessions
    WHERE id=v_guest_session_id AND revoked_at IS NULL AND expires_at > now()
  ) THEN
    RAISE EXCEPTION 'The guest checkout session is invalid or expired.';
  END IF;
  IF jsonb_typeof(v_destination) <> 'object'
     OR jsonb_typeof(v_pickup) <> 'object'
     OR jsonb_typeof(v_basket) <> 'array'
     OR jsonb_array_length(v_basket) NOT BETWEEN 1 AND 30 THEN
    RAISE EXCEPTION 'The quote destination, pickup or basket snapshot is invalid.';
  END IF;
  IF v_distance IS NULL OR v_distance <= 0 OR v_duration IS NULL OR v_duration <= 0
     OR v_subtotal IS NULL OR v_subtotal < 0 OR v_service_fee IS DISTINCT FROM 1000
     OR v_issued_at IS NULL OR v_expires_at IS NULL
     OR v_expires_at <= v_issued_at
     OR v_expires_at > v_issued_at + interval '15 minutes'
     OR v_issued_at > now() + interval '30 seconds'
     OR v_expires_at <= now() THEN
    RAISE EXCEPTION 'The quote values or timestamps are invalid.';
  END IF;

  SELECT * INTO v_policy
  FROM private.delivery_pricing_policies
  WHERE version=p_record->>'pricingPolicyVersion' AND is_active=true
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The delivery pricing policy is not active. Request a new quote later.';
  END IF;

  v_billable_meters :=
    ((v_distance::bigint + v_policy.billing_increment_meters - 1)
      / v_policy.billing_increment_meters) * v_policy.billing_increment_meters;
  v_distance_fee := (v_billable_meters * v_policy.per_km_rate_cents + 999) / 1000;
  v_delivery_fee := greatest(v_policy.minimum_fee_cents::bigint,
    v_policy.base_fee_cents::bigint + v_distance_fee);
  IF v_policy.maximum_fee_cents IS NOT NULL THEN
    v_delivery_fee := least(v_delivery_fee, v_policy.maximum_fee_cents::bigint);
  END IF;
  v_total := v_subtotal + v_delivery_fee + 1000;

  IF v_delivery_fee > 2147483647 OR v_total > 2147483647
     OR v_total IS DISTINCT FROM (p_record->>'totalCents')::bigint
     OR v_delivery_fee IS DISTINCT FROM (p_record->>'deliveryFeeCents')::bigint THEN
    RAISE EXCEPTION 'The submitted quote does not match the active pricing policy.';
  END IF;

  SELECT * INTO v_store FROM public.stores WHERE id=v_store_id FOR SHARE;
  IF NOT FOUND OR NOT v_store.is_published OR NOT v_store.is_open THEN
    RAISE EXCEPTION 'This food business is not currently accepting orders.';
  END IF;

  SELECT * INTO v_location
  FROM private.verified_store_locations
  WHERE store_id=v_store_id AND is_active=true
  FOR SHARE;
  IF NOT FOUND
     OR (v_pickup->>'latitude')::numeric <> v_location.latitude
     OR (v_pickup->>'longitude')::numeric <> v_location.longitude
     OR nullif(v_pickup->>'verifiedAt','')::timestamptz IS DISTINCT FROM v_location.verified_at THEN
    RAISE EXCEPTION 'The verified store pickup location has changed. Request a new quote.';
  END IF;

  v_area_id := public.resolve_delivery_area_fee_id(p_record->>'deliveryArea');
  IF v_area_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.delivery_area_fees WHERE id=v_area_id AND is_active=true
  ) OR NOT EXISTS (
    SELECT 1 FROM public.store_service_areas
    WHERE store_id=v_store_id AND delivery_area_fee_id=v_area_id AND status='active'
  ) OR EXISTS (
    SELECT 1 FROM public.store_delivery_area_exclusions
    WHERE store_id=v_store_id AND delivery_area_fee_id=v_area_id
  ) THEN
    RAISE EXCEPTION 'This food business is not approved to deliver to the selected area.';
  END IF;

  INSERT INTO private.delivery_quotes(
    id,owner_user_id,guest_checkout_session_id,store_id,delivery_area,
    destination_snapshot,pickup_snapshot,basket_snapshot,
    destination_fingerprint,basket_fingerprint,pricing_policy_version,
    route_provider,route_distance_meters,route_duration_seconds,
    base_fee_cents,per_km_rate_cents,billing_increment_meters,
    subtotal_cents,delivery_fee_cents,service_fee_cents,total_cents,
    issued_at,expires_at
  ) VALUES (
    v_quote_id,v_user_id,v_guest_session_id,v_store_id,p_record->>'deliveryArea',
    v_destination,v_pickup,v_basket,
    p_record->>'destinationFingerprint',p_record->>'basketFingerprint',
    v_policy.version,p_record->>'routeProvider',v_distance,v_duration,
    v_policy.base_fee_cents,v_policy.per_km_rate_cents,v_policy.billing_increment_meters,
    v_subtotal::integer,v_delivery_fee::integer,1000,v_total::integer,
    v_issued_at,v_expires_at
  );

  RETURN v_quote_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.place_distance_priced_eft_order(
  p_quote_id uuid,
  p_actor_user_id uuid,
  p_guest_checkout_session_id uuid,
  p_customer_name text,
  p_customer_phone text,
  p_customer_email text,
  p_delivery_instructions text DEFAULT NULL,
  p_customer_note text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, private, extensions, pg_temp
AS $function$
DECLARE
  v_quote private.delivery_quotes%ROWTYPE;
  v_policy private.delivery_pricing_policies%ROWTYPE;
  v_store public.stores%ROWTYPE;
  v_location private.verified_store_locations%ROWTYPE;
  v_product public.products%ROWTYPE;
  v_item jsonb;
  v_area_id uuid;
  v_address_id uuid;
  v_order_id uuid;
  v_order_number bigint;
  v_tracking_token uuid;
  v_customer_name text := btrim(coalesce(p_customer_name,''));
  v_customer_phone text := btrim(coalesce(p_customer_phone,''));
  v_customer_email text := nullif(btrim(coalesce(p_customer_email,'')),'');
  v_address_line text;
  v_area text;
  v_latitude numeric;
  v_longitude numeric;
  v_subtotal bigint := 0;
  v_line_total bigint;
  v_qty integer;
  v_product_id uuid;
  v_pin text;
  v_pin_hash text;
  v_random bytea := extensions.gen_random_bytes(4);
  v_existing_order public.orders%ROWTYPE;
  v_payment_reference text;
  v_route_snapshot jsonb;
BEGIN
  IF p_quote_id IS NULL
     OR ((p_actor_user_id IS NOT NULL)::integer + (p_guest_checkout_session_id IS NOT NULL)::integer) <> 1 THEN
    RAISE EXCEPTION 'A quote and exactly one verified checkout owner are required.';
  END IF;
  IF length(v_customer_name) NOT BETWEEN 2 AND 120
     OR length(v_customer_phone) NOT BETWEEN 7 AND 30 THEN
    RAISE EXCEPTION 'Enter a valid recipient name and mobile number.';
  END IF;
  IF p_actor_user_id IS NOT NULL AND NOT private.is_customer_account(p_actor_user_id) THEN
    RAISE EXCEPTION USING ERRCODE='P0001', MESSAGE='DASH_CUSTOMER_ACCOUNT_REQUIRED';
  END IF;
  IF p_guest_checkout_session_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM private.guest_checkout_sessions
    WHERE id=p_guest_checkout_session_id AND revoked_at IS NULL AND expires_at > now()
  ) THEN
    RAISE EXCEPTION 'The guest checkout session is invalid or expired.';
  END IF;

  SELECT * INTO v_quote
  FROM private.delivery_quotes
  WHERE id=p_quote_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The delivery quote could not be found.';
  END IF;
  IF v_quote.owner_user_id IS DISTINCT FROM p_actor_user_id
     OR v_quote.guest_checkout_session_id IS DISTINCT FROM p_guest_checkout_session_id THEN
    RAISE EXCEPTION 'The delivery quote belongs to a different checkout session.';
  END IF;

  IF v_quote.order_id IS NOT NULL THEN
    SELECT * INTO v_existing_order FROM public.orders WHERE id=v_quote.order_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'The quote has already been consumed.'; END IF;
    RETURN jsonb_build_object(
      'order_id',v_existing_order.id,
      'order_number',v_existing_order.order_number,
      'tracking_token',v_existing_order.guest_access_token,
      'delivery_pin',v_existing_order.delivery_pin,
      'status',v_existing_order.status,
      'subtotal_cents',v_existing_order.subtotal_cents,
      'delivery_fee_cents',v_existing_order.delivery_fee_cents,
      'service_fee_cents',v_existing_order.service_fee_cents,
      'total_cents',v_existing_order.total_cents,
      'payment_method','eft_manual',
      'payment_reference','DASH-'||v_existing_order.order_number
    );
  END IF;

  IF v_quote.consumed_at IS NOT NULL OR v_quote.expires_at <= now()
     OR v_quote.issued_at > now() THEN
    RAISE EXCEPTION 'The delivery quote has expired or is no longer usable. Request a new quote.';
  END IF;

  SELECT * INTO v_policy
  FROM private.delivery_pricing_policies
  WHERE version=v_quote.pricing_policy_version AND is_active=true
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The delivery pricing policy changed. Request a new quote.';
  END IF;

  IF public.get_public_eft_bank_details() IS NULL THEN
    RAISE EXCEPTION 'EFT bank details have not been configured yet. Please try again later or contact Dash Express.';
  END IF;

  SELECT * INTO v_store FROM public.stores WHERE id=v_quote.store_id FOR UPDATE;
  IF NOT FOUND OR NOT v_store.is_published OR NOT v_store.is_open THEN
    RAISE EXCEPTION 'This food business is not currently accepting orders.';
  END IF;

  SELECT * INTO v_location
  FROM private.verified_store_locations
  WHERE store_id=v_quote.store_id AND is_active=true
  FOR SHARE;
  IF NOT FOUND
     OR (v_quote.pickup_snapshot->>'latitude')::numeric <> v_location.latitude
     OR (v_quote.pickup_snapshot->>'longitude')::numeric <> v_location.longitude
     OR nullif(v_quote.pickup_snapshot->>'verifiedAt','')::timestamptz IS DISTINCT FROM v_location.verified_at THEN
    RAISE EXCEPTION 'The verified store pickup location changed. Request a new quote.';
  END IF;

  v_area := v_quote.delivery_area;
  v_area_id := public.resolve_delivery_area_fee_id(v_area);
  IF v_area_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.delivery_area_fees WHERE id=v_area_id AND is_active=true
  ) OR NOT EXISTS (
    SELECT 1 FROM public.store_service_areas
    WHERE store_id=v_quote.store_id AND delivery_area_fee_id=v_area_id AND status='active'
  ) OR EXISTS (
    SELECT 1 FROM public.store_delivery_area_exclusions
    WHERE store_id=v_quote.store_id AND delivery_area_fee_id=v_area_id
  ) THEN
    RAISE EXCEPTION 'This food business is no longer approved to deliver to the selected area.';
  END IF;

  v_latitude := (v_quote.destination_snapshot->>'latitude')::numeric;
  v_longitude := (v_quote.destination_snapshot->>'longitude')::numeric;
  v_address_line := btrim(coalesce(v_quote.destination_snapshot->>'addressLine',''));
  IF length(v_address_line) NOT BETWEEN 5 AND 300
     OR v_latitude NOT BETWEEN -90 AND 90
     OR v_longitude NOT BETWEEN -180 AND 180
     OR coalesce(v_quote.destination_snapshot->>'confirmedAt','') = '' THEN
    RAISE EXCEPTION 'The confirmed delivery destination is incomplete.';
  END IF;
  IF public.delivery_area_distance_km(
    v_location.latitude,v_location.longitude,v_latitude,v_longitude
  ) > v_store.delivery_radius_km THEN
    RAISE EXCEPTION 'The confirmed delivery destination is outside this store''s approved service radius.';
  END IF;

  IF v_quote.service_fee_cents <> 1000
     OR v_quote.total_cents <> v_quote.subtotal_cents + v_quote.delivery_fee_cents + 1000 THEN
    RAISE EXCEPTION 'The stored quote total is invalid.';
  END IF;

  IF jsonb_array_length(v_quote.basket_snapshot) NOT BETWEEN 1 AND 30 THEN
    RAISE EXCEPTION 'The stored basket is invalid.';
  END IF;

  -- Lock products in deterministic ID order, re-check current price/availability/stock,
  -- and recompute the subtotal before any order or payment rows are created.
  FOR v_item IN
    SELECT value FROM jsonb_array_elements(v_quote.basket_snapshot)
    ORDER BY value->>'productId'
  LOOP
    v_product_id := (v_item->>'productId')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    IF v_qty NOT BETWEEN 1 AND 20 THEN
      RAISE EXCEPTION 'The stored basket contains an invalid quantity.';
    END IF;

    SELECT * INTO v_product
    FROM public.products
    WHERE id=v_product_id
    FOR UPDATE;
    IF NOT FOUND OR v_product.store_id <> v_quote.store_id
       OR NOT v_product.is_available
       OR v_product.price_cents <> (v_item->>'unitPriceCents')::integer
       OR v_product.name <> (v_item->>'productName') THEN
      RAISE EXCEPTION 'A menu item price or availability changed. Request a new quote.';
    END IF;
    IF v_product.stock_quantity IS NOT NULL AND v_product.stock_quantity < v_qty THEN
      RAISE EXCEPTION 'There is not enough stock for %.',v_product.name;
    END IF;
    v_line_total := v_product.price_cents::bigint * v_qty;
    IF v_line_total > 2147483647 THEN
      RAISE EXCEPTION 'A basket line exceeds the supported order amount.';
    END IF;
    v_subtotal := v_subtotal + v_line_total;
    IF v_subtotal > 2147483647 THEN
      RAISE EXCEPTION 'The basket subtotal exceeds the supported order amount.';
    END IF;
  END LOOP;

  IF v_subtotal <> v_quote.subtotal_cents THEN
    RAISE EXCEPTION 'The basket subtotal changed. Request a new quote.';
  END IF;

  INSERT INTO public.customer_addresses(
    user_id,recipient_name,phone,address_line,suburb,city,province,postal_code,
    latitude,longitude,delivery_instructions
  ) VALUES (
    p_actor_user_id,v_customer_name,v_customer_phone,v_address_line,
    nullif(v_quote.destination_snapshot->>'suburb',''),
    coalesce(nullif(v_quote.destination_snapshot->>'city',''),v_area),
    nullif(v_quote.destination_snapshot->>'province',''),
    nullif(v_quote.destination_snapshot->>'postalCode',''),
    v_latitude,v_longitude,
    nullif(btrim(coalesce(p_delivery_instructions,'')),'')
  ) RETURNING id INTO v_address_id;

  v_pin := lpad(mod(
    get_byte(v_random,0)::bigint*16777216
    + get_byte(v_random,1)::bigint*65536
    + get_byte(v_random,2)::bigint*256
    + get_byte(v_random,3)::bigint,1000000
  )::text,6,'0');
  v_pin_hash := extensions.crypt(v_pin,extensions.gen_salt('bf',10));

  INSERT INTO public.orders(
    customer_id,store_id,address_id,status,currency,subtotal_cents,
    delivery_fee_cents,service_fee_cents,total_cents,customer_note,
    guest_name,guest_phone,guest_email,delivery_area,delivery_instructions,
    delivery_pin_hash,delivery_pin,delivery_quote_id,payment_method
  ) VALUES (
    p_actor_user_id,v_quote.store_id,v_address_id,'pending_payment','ZAR',
    v_quote.subtotal_cents,v_quote.delivery_fee_cents,1000,v_quote.total_cents,
    nullif(btrim(coalesce(p_customer_note,'')),''),
    v_customer_name,v_customer_phone,v_customer_email,v_area,
    nullif(btrim(coalesce(p_delivery_instructions,'')),''),
    v_pin_hash,v_pin,v_quote.id,'eft_manual'
  ) RETURNING id,order_number,guest_access_token INTO v_order_id,v_order_number,v_tracking_token;

  -- Recreate the exact server-priced basket from the locked, revalidated rows.
  FOR v_item IN
    SELECT value FROM jsonb_array_elements(v_quote.basket_snapshot)
    ORDER BY value->>'productId'
  LOOP
    v_product_id := (v_item->>'productId')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    SELECT * INTO v_product FROM public.products WHERE id=v_product_id;
    v_line_total := v_product.price_cents::bigint * v_qty;

    INSERT INTO public.order_items(
      order_id,product_id,product_name_snapshot,unit_price_cents,quantity,
      selected_options,line_total_cents
    ) VALUES (
      v_order_id,v_product.id,v_product.name,v_product.price_cents,v_qty,
      coalesce(v_item->'selectedOptions','[]'::jsonb),v_line_total::integer
    );

    UPDATE public.products
    SET stock_quantity=stock_quantity-v_qty
    WHERE id=v_product_id AND stock_quantity IS NOT NULL;
  END LOOP;

  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  VALUES (
    v_order_id,p_actor_user_id,NULL,'pending_payment',
    'Order submitted. Awaiting EFT payment and administrator verification.'
  );

  v_payment_reference := 'DASH-'||v_order_number;
  INSERT INTO public.payments(order_id,provider,provider_reference,status,amount_cents,currency)
  VALUES(v_order_id,'manual_eft',v_payment_reference,'pending',v_quote.total_cents,'ZAR');

  UPDATE public.order_financial_ledger
  SET payment_provider='manual_eft',
      provider_payment_reference=v_payment_reference,
      payment_state='pending',
      updated_at=now()
  WHERE order_id=v_order_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The order financial ledger could not be initialised.';
  END IF;

  INSERT INTO private.order_delivery_snapshots(
    order_id,quote_id,destination_snapshot,pickup_snapshot,
    route_provider,route_distance_meters,route_duration_seconds,
    pricing_policy_version,quote_issued_at,quote_expires_at,
    subtotal_cents,delivery_fee_cents,service_fee_cents,total_cents
  ) VALUES (
    v_order_id,v_quote.id,v_quote.destination_snapshot,v_quote.pickup_snapshot,
    v_quote.route_provider,v_quote.route_distance_meters,v_quote.route_duration_seconds,
    v_quote.pricing_policy_version,v_quote.issued_at,v_quote.expires_at,
    v_quote.subtotal_cents,v_quote.delivery_fee_cents,v_quote.service_fee_cents,v_quote.total_cents
  );

  UPDATE private.delivery_quotes
  SET consumed_at=now(),order_id=v_order_id
  WHERE id=v_quote.id AND consumed_at IS NULL AND order_id IS NULL;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The delivery quote could not be consumed.';
  END IF;

  RETURN jsonb_build_object(
    'order_id',v_order_id,
    'order_number',v_order_number,
    'tracking_token',v_tracking_token,
    'delivery_pin',v_pin,
    'status','pending_payment',
    'subtotal_cents',v_quote.subtotal_cents,
    'delivery_fee_cents',v_quote.delivery_fee_cents,
    'service_fee_cents',1000,
    'total_cents',v_quote.total_cents,
    'payment_method','eft_manual',
    'payment_reference',v_payment_reference
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.enforce_order_delivery_radius()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $function$
DECLARE
  v_store public.stores%ROWTYPE;
  v_address public.customer_addresses%ROWTYPE;
  v_area_id uuid;
  v_area public.delivery_area_fees%ROWTYPE;
  v_elig record;
  v_customer_distance numeric;
  v_quote private.delivery_quotes%ROWTYPE;
BEGIN
  IF NEW.delivery_quote_id IS NOT NULL THEN
    SELECT * INTO v_quote
    FROM private.delivery_quotes
    WHERE id=NEW.delivery_quote_id;
    IF NOT FOUND
       OR v_quote.store_id <> NEW.store_id
       OR v_quote.consumed_at IS NOT NULL
       OR v_quote.order_id IS NOT NULL
       OR v_quote.expires_at <= now()
       OR v_quote.delivery_fee_cents <> NEW.delivery_fee_cents
       OR v_quote.subtotal_cents <> NEW.subtotal_cents THEN
      RAISE EXCEPTION 'The distance delivery quote is invalid or already consumed.';
    END IF;
    RETURN NEW;
  END IF;

  SELECT * INTO v_store FROM public.stores WHERE id=NEW.store_id;
  SELECT * INTO v_address FROM public.customer_addresses WHERE id=NEW.address_id;
  v_area_id:=public.resolve_delivery_area_fee_id(NEW.delivery_area);
  IF v_area_id IS NULL THEN
    RAISE EXCEPTION 'The selected delivery area could not be resolved.';
  END IF;
  SELECT * INTO v_area FROM public.delivery_area_fees WHERE id=v_area_id;
  IF NOT FOUND OR NOT v_area.is_active THEN
    RAISE EXCEPTION 'The selected delivery area is not active.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.store_delivery_area_exclusions x
    WHERE x.store_id=NEW.store_id AND x.delivery_area_fee_id=v_area_id
  ) THEN
    RAISE EXCEPTION 'This restaurant cannot deliver to the selected area.';
  END IF;

  SELECT * INTO v_elig
  FROM public.store_delivery_area_eligibility(NEW.store_id,v_area_id);
  IF coalesce(v_elig.coordinates_configured,false) AND NOT coalesce(v_elig.is_eligible,false) THEN
    RAISE EXCEPTION 'The selected delivery area is outside this restaurant''s approved delivery radius.';
  END IF;

  IF v_store.latitude IS NOT NULL AND v_store.longitude IS NOT NULL
     AND (v_address.latitude IS NULL OR v_address.longitude IS NULL) THEN
    RAISE EXCEPTION 'Add a delivery GPS pin or resolve your written address on the map before placing this order.';
  END IF;

  IF v_store.latitude IS NOT NULL AND v_store.longitude IS NOT NULL
     AND v_address.latitude IS NOT NULL AND v_address.longitude IS NOT NULL THEN
    v_customer_distance:=public.delivery_area_distance_km(
      v_store.latitude,v_store.longitude,v_address.latitude,v_address.longitude
    );
    IF v_customer_distance>v_store.delivery_radius_km THEN
      RAISE EXCEPTION 'The delivery address is % km away, outside this restaurant''s % km delivery radius.',
        round(v_customer_distance,1),v_store.delivery_radius_km;
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.create_guest_checkout_session(bytea) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_guest_checkout_session(bytea) TO service_role;
REVOKE ALL ON FUNCTION public.resolve_guest_checkout_session(bytea) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.resolve_guest_checkout_session(bytea) TO service_role;
REVOKE ALL ON FUNCTION public.persist_distance_delivery_quote(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.persist_distance_delivery_quote(jsonb) TO service_role;
REVOKE ALL ON FUNCTION public.place_distance_priced_eft_order(uuid,uuid,uuid,text,text,text,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.place_distance_priced_eft_order(uuid,uuid,uuid,text,text,text,text,text) TO service_role;

COMMIT;
 THEN
    RAISE EXCEPTION 'A SHA-256 guest checkout token hash is required.';
  END IF;

  INSERT INTO private.guest_checkout_sessions(token_hash, expires_at)
  VALUES (p_token_hash, now() + interval '2 hours')
  RETURNING id INTO v_id;

  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.resolve_guest_checkout_session(p_token_hash text)
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, private, pg_temp
AS $function$
  SELECT id
  FROM private.guest_checkout_sessions
  WHERE token_hash = p_token_hash
    AND revoked_at IS NULL
    AND expires_at > now()
  LIMIT 1;
$function$;

CREATE OR REPLACE FUNCTION public.persist_distance_delivery_quote(p_record jsonb)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, private, extensions, pg_temp
AS $function$
DECLARE
  v_quote_id uuid;
  v_user_id uuid;
  v_guest_session_id uuid;
  v_store_id uuid;
  v_policy private.delivery_pricing_policies%ROWTYPE;
  v_store public.stores%ROWTYPE;
  v_location private.verified_store_locations%ROWTYPE;
  v_area_id uuid;
  v_destination jsonb;
  v_pickup jsonb;
  v_basket jsonb;
  v_distance integer;
  v_duration integer;
  v_billable_meters bigint;
  v_distance_fee bigint;
  v_delivery_fee bigint;
  v_subtotal bigint;
  v_service_fee integer;
  v_total bigint;
  v_issued_at timestamptz;
  v_expires_at timestamptz;
BEGIN
  IF p_record IS NULL OR jsonb_typeof(p_record) <> 'object' THEN
    RAISE EXCEPTION 'A server-generated delivery quote record is required.';
  END IF;

  v_quote_id := (p_record->>'quoteId')::uuid;
  v_user_id := nullif(p_record->>'ownerUserId', '')::uuid;
  v_guest_session_id := nullif(p_record->>'guestCheckoutSessionId', '')::uuid;
  v_store_id := (p_record->>'storeId')::uuid;
  v_destination := p_record->'destinationSnapshot';
  v_pickup := p_record->'pickupSnapshot';
  v_basket := p_record->'basketSnapshot';
  v_distance := (p_record->>'routeDistanceMeters')::integer;
  v_duration := (p_record->>'routeDurationSeconds')::integer;
  v_subtotal := (p_record->>'subtotalCents')::bigint;
  v_service_fee := (p_record->>'serviceFeeCents')::integer;
  v_issued_at := (p_record->>'issuedAt')::timestamptz;
  v_expires_at := (p_record->>'expiresAt')::timestamptz;

  IF ((v_user_id IS NOT NULL)::integer + (v_guest_session_id IS NOT NULL)::integer) <> 1 THEN
    RAISE EXCEPTION 'Exactly one verified customer or guest checkout owner is required.';
  END IF;
  IF v_user_id IS NOT NULL AND NOT private.is_customer_account(v_user_id) THEN
    RAISE EXCEPTION USING ERRCODE='P0001', MESSAGE='DASH_CUSTOMER_ACCOUNT_REQUIRED';
  END IF;
  IF v_guest_session_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM private.guest_checkout_sessions
    WHERE id=v_guest_session_id AND revoked_at IS NULL AND expires_at > now()
  ) THEN
    RAISE EXCEPTION 'The guest checkout session is invalid or expired.';
  END IF;
  IF jsonb_typeof(v_destination) <> 'object'
     OR jsonb_typeof(v_pickup) <> 'object'
     OR jsonb_typeof(v_basket) <> 'array'
     OR jsonb_array_length(v_basket) NOT BETWEEN 1 AND 30 THEN
    RAISE EXCEPTION 'The quote destination, pickup or basket snapshot is invalid.';
  END IF;
  IF v_distance IS NULL OR v_distance <= 0 OR v_duration IS NULL OR v_duration <= 0
     OR v_subtotal IS NULL OR v_subtotal < 0 OR v_service_fee IS DISTINCT FROM 1000
     OR v_issued_at IS NULL OR v_expires_at IS NULL
     OR v_expires_at <= v_issued_at
     OR v_expires_at > v_issued_at + interval '15 minutes'
     OR v_issued_at > now() + interval '30 seconds'
     OR v_expires_at <= now() THEN
    RAISE EXCEPTION 'The quote values or timestamps are invalid.';
  END IF;

  SELECT * INTO v_policy
  FROM private.delivery_pricing_policies
  WHERE version=p_record->>'pricingPolicyVersion' AND is_active=true
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The delivery pricing policy is not active. Request a new quote later.';
  END IF;

  v_billable_meters :=
    ((v_distance::bigint + v_policy.billing_increment_meters - 1)
      / v_policy.billing_increment_meters) * v_policy.billing_increment_meters;
  v_distance_fee := (v_billable_meters * v_policy.per_km_rate_cents + 999) / 1000;
  v_delivery_fee := greatest(v_policy.minimum_fee_cents::bigint,
    v_policy.base_fee_cents::bigint + v_distance_fee);
  IF v_policy.maximum_fee_cents IS NOT NULL THEN
    v_delivery_fee := least(v_delivery_fee, v_policy.maximum_fee_cents::bigint);
  END IF;
  v_total := v_subtotal + v_delivery_fee + 1000;

  IF v_delivery_fee > 2147483647 OR v_total > 2147483647
     OR v_total IS DISTINCT FROM (p_record->>'totalCents')::bigint
     OR v_delivery_fee IS DISTINCT FROM (p_record->>'deliveryFeeCents')::bigint THEN
    RAISE EXCEPTION 'The submitted quote does not match the active pricing policy.';
  END IF;

  SELECT * INTO v_store FROM public.stores WHERE id=v_store_id FOR SHARE;
  IF NOT FOUND OR NOT v_store.is_published OR NOT v_store.is_open THEN
    RAISE EXCEPTION 'This food business is not currently accepting orders.';
  END IF;

  SELECT * INTO v_location
  FROM private.verified_store_locations
  WHERE store_id=v_store_id AND is_active=true
  FOR SHARE;
  IF NOT FOUND
     OR (v_pickup->>'latitude')::numeric <> v_location.latitude
     OR (v_pickup->>'longitude')::numeric <> v_location.longitude
     OR nullif(v_pickup->>'verifiedAt','')::timestamptz IS DISTINCT FROM v_location.verified_at THEN
    RAISE EXCEPTION 'The verified store pickup location has changed. Request a new quote.';
  END IF;

  v_area_id := public.resolve_delivery_area_fee_id(p_record->>'deliveryArea');
  IF v_area_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.delivery_area_fees WHERE id=v_area_id AND is_active=true
  ) OR NOT EXISTS (
    SELECT 1 FROM public.store_service_areas
    WHERE store_id=v_store_id AND delivery_area_fee_id=v_area_id AND status='active'
  ) OR EXISTS (
    SELECT 1 FROM public.store_delivery_area_exclusions
    WHERE store_id=v_store_id AND delivery_area_fee_id=v_area_id
  ) THEN
    RAISE EXCEPTION 'This food business is not approved to deliver to the selected area.';
  END IF;

  INSERT INTO private.delivery_quotes(
    id,owner_user_id,guest_checkout_session_id,store_id,delivery_area,
    destination_snapshot,pickup_snapshot,basket_snapshot,
    destination_fingerprint,basket_fingerprint,pricing_policy_version,
    route_provider,route_distance_meters,route_duration_seconds,
    base_fee_cents,per_km_rate_cents,billing_increment_meters,
    subtotal_cents,delivery_fee_cents,service_fee_cents,total_cents,
    issued_at,expires_at
  ) VALUES (
    v_quote_id,v_user_id,v_guest_session_id,v_store_id,p_record->>'deliveryArea',
    v_destination,v_pickup,v_basket,
    p_record->>'destinationFingerprint',p_record->>'basketFingerprint',
    v_policy.version,p_record->>'routeProvider',v_distance,v_duration,
    v_policy.base_fee_cents,v_policy.per_km_rate_cents,v_policy.billing_increment_meters,
    v_subtotal::integer,v_delivery_fee::integer,1000,v_total::integer,
    v_issued_at,v_expires_at
  );

  RETURN v_quote_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.place_distance_priced_eft_order(
  p_quote_id uuid,
  p_actor_user_id uuid,
  p_guest_checkout_session_id uuid,
  p_customer_name text,
  p_customer_phone text,
  p_customer_email text,
  p_delivery_instructions text DEFAULT NULL,
  p_customer_note text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, private, extensions, pg_temp
AS $function$
DECLARE
  v_quote private.delivery_quotes%ROWTYPE;
  v_policy private.delivery_pricing_policies%ROWTYPE;
  v_store public.stores%ROWTYPE;
  v_location private.verified_store_locations%ROWTYPE;
  v_product public.products%ROWTYPE;
  v_item jsonb;
  v_area_id uuid;
  v_address_id uuid;
  v_order_id uuid;
  v_order_number bigint;
  v_tracking_token uuid;
  v_customer_name text := btrim(coalesce(p_customer_name,''));
  v_customer_phone text := btrim(coalesce(p_customer_phone,''));
  v_customer_email text := nullif(btrim(coalesce(p_customer_email,'')),'');
  v_address_line text;
  v_area text;
  v_latitude numeric;
  v_longitude numeric;
  v_subtotal bigint := 0;
  v_line_total bigint;
  v_qty integer;
  v_product_id uuid;
  v_pin text;
  v_pin_hash text;
  v_random bytea := extensions.gen_random_bytes(4);
  v_existing_order public.orders%ROWTYPE;
  v_payment_reference text;
  v_route_snapshot jsonb;
BEGIN
  IF p_quote_id IS NULL
     OR ((p_actor_user_id IS NOT NULL)::integer + (p_guest_checkout_session_id IS NOT NULL)::integer) <> 1 THEN
    RAISE EXCEPTION 'A quote and exactly one verified checkout owner are required.';
  END IF;
  IF length(v_customer_name) NOT BETWEEN 2 AND 120
     OR length(v_customer_phone) NOT BETWEEN 7 AND 30 THEN
    RAISE EXCEPTION 'Enter a valid recipient name and mobile number.';
  END IF;
  IF p_actor_user_id IS NOT NULL AND NOT private.is_customer_account(p_actor_user_id) THEN
    RAISE EXCEPTION USING ERRCODE='P0001', MESSAGE='DASH_CUSTOMER_ACCOUNT_REQUIRED';
  END IF;
  IF p_guest_checkout_session_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM private.guest_checkout_sessions
    WHERE id=p_guest_checkout_session_id AND revoked_at IS NULL AND expires_at > now()
  ) THEN
    RAISE EXCEPTION 'The guest checkout session is invalid or expired.';
  END IF;

  SELECT * INTO v_quote
  FROM private.delivery_quotes
  WHERE id=p_quote_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The delivery quote could not be found.';
  END IF;
  IF v_quote.owner_user_id IS DISTINCT FROM p_actor_user_id
     OR v_quote.guest_checkout_session_id IS DISTINCT FROM p_guest_checkout_session_id THEN
    RAISE EXCEPTION 'The delivery quote belongs to a different checkout session.';
  END IF;

  IF v_quote.order_id IS NOT NULL THEN
    SELECT * INTO v_existing_order FROM public.orders WHERE id=v_quote.order_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'The quote has already been consumed.'; END IF;
    RETURN jsonb_build_object(
      'order_id',v_existing_order.id,
      'order_number',v_existing_order.order_number,
      'tracking_token',v_existing_order.guest_access_token,
      'delivery_pin',v_existing_order.delivery_pin,
      'status',v_existing_order.status,
      'subtotal_cents',v_existing_order.subtotal_cents,
      'delivery_fee_cents',v_existing_order.delivery_fee_cents,
      'service_fee_cents',v_existing_order.service_fee_cents,
      'total_cents',v_existing_order.total_cents,
      'payment_method','eft_manual',
      'payment_reference','DASH-'||v_existing_order.order_number
    );
  END IF;

  IF v_quote.consumed_at IS NOT NULL OR v_quote.expires_at <= now()
     OR v_quote.issued_at > now() THEN
    RAISE EXCEPTION 'The delivery quote has expired or is no longer usable. Request a new quote.';
  END IF;

  SELECT * INTO v_policy
  FROM private.delivery_pricing_policies
  WHERE version=v_quote.pricing_policy_version AND is_active=true
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The delivery pricing policy changed. Request a new quote.';
  END IF;

  IF public.get_public_eft_bank_details() IS NULL THEN
    RAISE EXCEPTION 'EFT bank details have not been configured yet. Please try again later or contact Dash Express.';
  END IF;

  SELECT * INTO v_store FROM public.stores WHERE id=v_quote.store_id FOR UPDATE;
  IF NOT FOUND OR NOT v_store.is_published OR NOT v_store.is_open THEN
    RAISE EXCEPTION 'This food business is not currently accepting orders.';
  END IF;

  SELECT * INTO v_location
  FROM private.verified_store_locations
  WHERE store_id=v_quote.store_id AND is_active=true
  FOR SHARE;
  IF NOT FOUND
     OR (v_quote.pickup_snapshot->>'latitude')::numeric <> v_location.latitude
     OR (v_quote.pickup_snapshot->>'longitude')::numeric <> v_location.longitude
     OR nullif(v_quote.pickup_snapshot->>'verifiedAt','')::timestamptz IS DISTINCT FROM v_location.verified_at THEN
    RAISE EXCEPTION 'The verified store pickup location changed. Request a new quote.';
  END IF;

  v_area := v_quote.delivery_area;
  v_area_id := public.resolve_delivery_area_fee_id(v_area);
  IF v_area_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.delivery_area_fees WHERE id=v_area_id AND is_active=true
  ) OR NOT EXISTS (
    SELECT 1 FROM public.store_service_areas
    WHERE store_id=v_quote.store_id AND delivery_area_fee_id=v_area_id AND status='active'
  ) OR EXISTS (
    SELECT 1 FROM public.store_delivery_area_exclusions
    WHERE store_id=v_quote.store_id AND delivery_area_fee_id=v_area_id
  ) THEN
    RAISE EXCEPTION 'This food business is no longer approved to deliver to the selected area.';
  END IF;

  v_latitude := (v_quote.destination_snapshot->>'latitude')::numeric;
  v_longitude := (v_quote.destination_snapshot->>'longitude')::numeric;
  v_address_line := btrim(coalesce(v_quote.destination_snapshot->>'addressLine',''));
  IF length(v_address_line) NOT BETWEEN 5 AND 300
     OR v_latitude NOT BETWEEN -90 AND 90
     OR v_longitude NOT BETWEEN -180 AND 180
     OR coalesce(v_quote.destination_snapshot->>'confirmedAt','') = '' THEN
    RAISE EXCEPTION 'The confirmed delivery destination is incomplete.';
  END IF;
  IF public.delivery_area_distance_km(
    v_location.latitude,v_location.longitude,v_latitude,v_longitude
  ) > v_store.delivery_radius_km THEN
    RAISE EXCEPTION 'The confirmed delivery destination is outside this store''s approved service radius.';
  END IF;

  IF v_quote.service_fee_cents <> 1000
     OR v_quote.total_cents <> v_quote.subtotal_cents + v_quote.delivery_fee_cents + 1000 THEN
    RAISE EXCEPTION 'The stored quote total is invalid.';
  END IF;

  IF jsonb_array_length(v_quote.basket_snapshot) NOT BETWEEN 1 AND 30 THEN
    RAISE EXCEPTION 'The stored basket is invalid.';
  END IF;

  -- Lock products in deterministic ID order, re-check current price/availability/stock,
  -- and recompute the subtotal before any order or payment rows are created.
  FOR v_item IN
    SELECT value FROM jsonb_array_elements(v_quote.basket_snapshot)
    ORDER BY value->>'productId'
  LOOP
    v_product_id := (v_item->>'productId')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    IF v_qty NOT BETWEEN 1 AND 20 THEN
      RAISE EXCEPTION 'The stored basket contains an invalid quantity.';
    END IF;

    SELECT * INTO v_product
    FROM public.products
    WHERE id=v_product_id
    FOR UPDATE;
    IF NOT FOUND OR v_product.store_id <> v_quote.store_id
       OR NOT v_product.is_available
       OR v_product.price_cents <> (v_item->>'unitPriceCents')::integer
       OR v_product.name <> (v_item->>'productName') THEN
      RAISE EXCEPTION 'A menu item price or availability changed. Request a new quote.';
    END IF;
    IF v_product.stock_quantity IS NOT NULL AND v_product.stock_quantity < v_qty THEN
      RAISE EXCEPTION 'There is not enough stock for %.',v_product.name;
    END IF;
    v_line_total := v_product.price_cents::bigint * v_qty;
    IF v_line_total > 2147483647 THEN
      RAISE EXCEPTION 'A basket line exceeds the supported order amount.';
    END IF;
    v_subtotal := v_subtotal + v_line_total;
    IF v_subtotal > 2147483647 THEN
      RAISE EXCEPTION 'The basket subtotal exceeds the supported order amount.';
    END IF;
  END LOOP;

  IF v_subtotal <> v_quote.subtotal_cents THEN
    RAISE EXCEPTION 'The basket subtotal changed. Request a new quote.';
  END IF;

  INSERT INTO public.customer_addresses(
    user_id,recipient_name,phone,address_line,suburb,city,province,postal_code,
    latitude,longitude,delivery_instructions
  ) VALUES (
    p_actor_user_id,v_customer_name,v_customer_phone,v_address_line,
    nullif(v_quote.destination_snapshot->>'suburb',''),
    coalesce(nullif(v_quote.destination_snapshot->>'city',''),v_area),
    nullif(v_quote.destination_snapshot->>'province',''),
    nullif(v_quote.destination_snapshot->>'postalCode',''),
    v_latitude,v_longitude,
    nullif(btrim(coalesce(p_delivery_instructions,'')),'')
  ) RETURNING id INTO v_address_id;

  v_pin := lpad(mod(
    get_byte(v_random,0)::bigint*16777216
    + get_byte(v_random,1)::bigint*65536
    + get_byte(v_random,2)::bigint*256
    + get_byte(v_random,3)::bigint,1000000
  )::text,6,'0');
  v_pin_hash := extensions.crypt(v_pin,extensions.gen_salt('bf',10));

  INSERT INTO public.orders(
    customer_id,store_id,address_id,status,currency,subtotal_cents,
    delivery_fee_cents,service_fee_cents,total_cents,customer_note,
    guest_name,guest_phone,guest_email,delivery_area,delivery_instructions,
    delivery_pin_hash,delivery_pin,delivery_quote_id,payment_method
  ) VALUES (
    p_actor_user_id,v_quote.store_id,v_address_id,'pending_payment','ZAR',
    v_quote.subtotal_cents,v_quote.delivery_fee_cents,1000,v_quote.total_cents,
    nullif(btrim(coalesce(p_customer_note,'')),''),
    v_customer_name,v_customer_phone,v_customer_email,v_area,
    nullif(btrim(coalesce(p_delivery_instructions,'')),''),
    v_pin_hash,v_pin,v_quote.id,'eft_manual'
  ) RETURNING id,order_number,guest_access_token INTO v_order_id,v_order_number,v_tracking_token;

  -- Recreate the exact server-priced basket from the locked, revalidated rows.
  FOR v_item IN
    SELECT value FROM jsonb_array_elements(v_quote.basket_snapshot)
    ORDER BY value->>'productId'
  LOOP
    v_product_id := (v_item->>'productId')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    SELECT * INTO v_product FROM public.products WHERE id=v_product_id;
    v_line_total := v_product.price_cents::bigint * v_qty;

    INSERT INTO public.order_items(
      order_id,product_id,product_name_snapshot,unit_price_cents,quantity,
      selected_options,line_total_cents
    ) VALUES (
      v_order_id,v_product.id,v_product.name,v_product.price_cents,v_qty,
      coalesce(v_item->'selectedOptions','[]'::jsonb),v_line_total::integer
    );

    UPDATE public.products
    SET stock_quantity=stock_quantity-v_qty
    WHERE id=v_product_id AND stock_quantity IS NOT NULL;
  END LOOP;

  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  VALUES (
    v_order_id,p_actor_user_id,NULL,'pending_payment',
    'Order submitted. Awaiting EFT payment and administrator verification.'
  );

  v_payment_reference := 'DASH-'||v_order_number;
  INSERT INTO public.payments(order_id,provider,provider_reference,status,amount_cents,currency)
  VALUES(v_order_id,'manual_eft',v_payment_reference,'pending',v_quote.total_cents,'ZAR');

  UPDATE public.order_financial_ledger
  SET payment_provider='manual_eft',
      provider_payment_reference=v_payment_reference,
      payment_state='pending',
      updated_at=now()
  WHERE order_id=v_order_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The order financial ledger could not be initialised.';
  END IF;

  INSERT INTO private.order_delivery_snapshots(
    order_id,quote_id,destination_snapshot,pickup_snapshot,
    route_provider,route_distance_meters,route_duration_seconds,
    pricing_policy_version,quote_issued_at,quote_expires_at,
    subtotal_cents,delivery_fee_cents,service_fee_cents,total_cents
  ) VALUES (
    v_order_id,v_quote.id,v_quote.destination_snapshot,v_quote.pickup_snapshot,
    v_quote.route_provider,v_quote.route_distance_meters,v_quote.route_duration_seconds,
    v_quote.pricing_policy_version,v_quote.issued_at,v_quote.expires_at,
    v_quote.subtotal_cents,v_quote.delivery_fee_cents,v_quote.service_fee_cents,v_quote.total_cents
  );

  UPDATE private.delivery_quotes
  SET consumed_at=now(),order_id=v_order_id
  WHERE id=v_quote.id AND consumed_at IS NULL AND order_id IS NULL;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The delivery quote could not be consumed.';
  END IF;

  RETURN jsonb_build_object(
    'order_id',v_order_id,
    'order_number',v_order_number,
    'tracking_token',v_tracking_token,
    'delivery_pin',v_pin,
    'status','pending_payment',
    'subtotal_cents',v_quote.subtotal_cents,
    'delivery_fee_cents',v_quote.delivery_fee_cents,
    'service_fee_cents',1000,
    'total_cents',v_quote.total_cents,
    'payment_method','eft_manual',
    'payment_reference',v_payment_reference
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.enforce_order_delivery_radius()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $function$
DECLARE
  v_store public.stores%ROWTYPE;
  v_address public.customer_addresses%ROWTYPE;
  v_area_id uuid;
  v_area public.delivery_area_fees%ROWTYPE;
  v_elig record;
  v_customer_distance numeric;
  v_quote private.delivery_quotes%ROWTYPE;
BEGIN
  IF NEW.delivery_quote_id IS NOT NULL THEN
    SELECT * INTO v_quote
    FROM private.delivery_quotes
    WHERE id=NEW.delivery_quote_id;
    IF NOT FOUND
       OR v_quote.store_id <> NEW.store_id
       OR v_quote.consumed_at IS NOT NULL
       OR v_quote.order_id IS NOT NULL
       OR v_quote.expires_at <= now()
       OR v_quote.delivery_fee_cents <> NEW.delivery_fee_cents
       OR v_quote.subtotal_cents <> NEW.subtotal_cents THEN
      RAISE EXCEPTION 'The distance delivery quote is invalid or already consumed.';
    END IF;
    RETURN NEW;
  END IF;

  SELECT * INTO v_store FROM public.stores WHERE id=NEW.store_id;
  SELECT * INTO v_address FROM public.customer_addresses WHERE id=NEW.address_id;
  v_area_id:=public.resolve_delivery_area_fee_id(NEW.delivery_area);
  IF v_area_id IS NULL THEN
    RAISE EXCEPTION 'The selected delivery area could not be resolved.';
  END IF;
  SELECT * INTO v_area FROM public.delivery_area_fees WHERE id=v_area_id;
  IF NOT FOUND OR NOT v_area.is_active THEN
    RAISE EXCEPTION 'The selected delivery area is not active.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.store_delivery_area_exclusions x
    WHERE x.store_id=NEW.store_id AND x.delivery_area_fee_id=v_area_id
  ) THEN
    RAISE EXCEPTION 'This restaurant cannot deliver to the selected area.';
  END IF;

  SELECT * INTO v_elig
  FROM public.store_delivery_area_eligibility(NEW.store_id,v_area_id);
  IF coalesce(v_elig.coordinates_configured,false) AND NOT coalesce(v_elig.is_eligible,false) THEN
    RAISE EXCEPTION 'The selected delivery area is outside this restaurant''s approved delivery radius.';
  END IF;

  IF v_store.latitude IS NOT NULL AND v_store.longitude IS NOT NULL
     AND (v_address.latitude IS NULL OR v_address.longitude IS NULL) THEN
    RAISE EXCEPTION 'Add a delivery GPS pin or resolve your written address on the map before placing this order.';
  END IF;

  IF v_store.latitude IS NOT NULL AND v_store.longitude IS NOT NULL
     AND v_address.latitude IS NOT NULL AND v_address.longitude IS NOT NULL THEN
    v_customer_distance:=public.delivery_area_distance_km(
      v_store.latitude,v_store.longitude,v_address.latitude,v_address.longitude
    );
    IF v_customer_distance>v_store.delivery_radius_km THEN
      RAISE EXCEPTION 'The delivery address is % km away, outside this restaurant''s % km delivery radius.',
        round(v_customer_distance,1),v_store.delivery_radius_km;
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.create_guest_checkout_session(bytea) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_guest_checkout_session(bytea) TO service_role;
REVOKE ALL ON FUNCTION public.resolve_guest_checkout_session(bytea) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.resolve_guest_checkout_session(bytea) TO service_role;
REVOKE ALL ON FUNCTION public.persist_distance_delivery_quote(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.persist_distance_delivery_quote(jsonb) TO service_role;
REVOKE ALL ON FUNCTION public.place_distance_priced_eft_order(uuid,uuid,uuid,text,text,text,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.place_distance_priced_eft_order(uuid,uuid,uuid,text,text,text,text,text) TO service_role;

COMMIT;
),
  expires_at timestamptz NOT NULL,
  revoked_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (expires_at > created_at)
);

CREATE TABLE private.delivery_quotes (
  id uuid PRIMARY KEY,
  owner_user_id uuid REFERENCES auth.users(id) ON DELETE RESTRICT,
  guest_checkout_session_id uuid REFERENCES private.guest_checkout_sessions(id) ON DELETE RESTRICT,
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  delivery_area text NOT NULL,
  destination_snapshot jsonb NOT NULL CHECK (jsonb_typeof(destination_snapshot) = 'object'),
  pickup_snapshot jsonb NOT NULL CHECK (jsonb_typeof(pickup_snapshot) = 'object'),
  basket_snapshot jsonb NOT NULL CHECK (jsonb_typeof(basket_snapshot) = 'array'),
  destination_fingerprint text NOT NULL CHECK (length(destination_fingerprint) = 64),
  basket_fingerprint text NOT NULL CHECK (length(basket_fingerprint) = 64),
  pricing_policy_version text NOT NULL REFERENCES private.delivery_pricing_policies(version) ON DELETE RESTRICT,
  route_provider text NOT NULL CHECK (length(btrim(route_provider)) BETWEEN 1 AND 100),
  route_distance_meters integer NOT NULL CHECK (route_distance_meters > 0),
  route_duration_seconds integer NOT NULL CHECK (route_duration_seconds > 0),
  base_fee_cents integer NOT NULL CHECK (base_fee_cents >= 0),
  per_km_rate_cents integer NOT NULL CHECK (per_km_rate_cents >= 0),
  billing_increment_meters integer NOT NULL CHECK (billing_increment_meters > 0),
  subtotal_cents integer NOT NULL CHECK (subtotal_cents >= 0),
  delivery_fee_cents integer NOT NULL CHECK (delivery_fee_cents >= 0),
  service_fee_cents integer NOT NULL CHECK (service_fee_cents = 1000),
  total_cents integer NOT NULL CHECK (total_cents = subtotal_cents + delivery_fee_cents + service_fee_cents),
  issued_at timestamptz NOT NULL,
  expires_at timestamptz NOT NULL,
  consumed_at timestamptz,
  order_id uuid UNIQUE REFERENCES public.orders(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK ((owner_user_id IS NOT NULL)::integer + (guest_checkout_session_id IS NOT NULL)::integer = 1),
  CHECK (expires_at > issued_at AND expires_at <= issued_at + interval '15 minutes'),
  CHECK ((consumed_at IS NULL AND order_id IS NULL) OR (consumed_at IS NOT NULL AND order_id IS NOT NULL))
);

CREATE INDEX delivery_quotes_owner_expiry_idx
  ON private.delivery_quotes(owner_user_id, expires_at)
  WHERE owner_user_id IS NOT NULL AND consumed_at IS NULL;

CREATE INDEX delivery_quotes_guest_expiry_idx
  ON private.delivery_quotes(guest_checkout_session_id, expires_at)
  WHERE guest_checkout_session_id IS NOT NULL AND consumed_at IS NULL;

CREATE TABLE private.order_delivery_snapshots (
  order_id uuid PRIMARY KEY REFERENCES public.orders(id) ON DELETE RESTRICT,
  quote_id uuid NOT NULL UNIQUE REFERENCES private.delivery_quotes(id) ON DELETE RESTRICT,
  destination_snapshot jsonb NOT NULL,
  pickup_snapshot jsonb NOT NULL,
  route_provider text NOT NULL,
  route_distance_meters integer NOT NULL CHECK (route_distance_meters > 0),
  route_duration_seconds integer NOT NULL CHECK (route_duration_seconds > 0),
  pricing_policy_version text NOT NULL,
  quote_issued_at timestamptz NOT NULL,
  quote_expires_at timestamptz NOT NULL,
  subtotal_cents integer NOT NULL,
  delivery_fee_cents integer NOT NULL,
  service_fee_cents integer NOT NULL CHECK (service_fee_cents = 1000),
  total_cents integer NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.orders
  ADD COLUMN delivery_quote_id uuid
  REFERENCES private.delivery_quotes(id) ON DELETE RESTRICT;

CREATE INDEX orders_delivery_quote_id_idx
  ON public.orders(delivery_quote_id)
  WHERE delivery_quote_id IS NOT NULL;

ALTER TABLE private.delivery_pricing_policies ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.verified_store_locations ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.guest_checkout_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.delivery_quotes ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.order_delivery_snapshots ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON private.delivery_pricing_policies FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON private.verified_store_locations FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON private.guest_checkout_sessions FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON private.delivery_quotes FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON private.order_delivery_snapshots FROM PUBLIC, anon, authenticated, service_role;

COMMENT ON TABLE private.delivery_pricing_policies IS
  'Server-owned distance pricing policies. No active policy is seeded until commercial rates are approved.';
COMMENT ON TABLE private.verified_store_locations IS
  'Administrator-verified pickup coordinates. Legacy stores.latitude/longitude are not trusted for distance quotes.';
COMMENT ON TABLE private.guest_checkout_sessions IS
  'Short-lived guest checkout capabilities. Only SHA-256 token hashes are stored.';
COMMENT ON TABLE private.delivery_quotes IS
  'Private server-calculated delivery quotes. Browser roles have no direct access.';
COMMENT ON TABLE private.order_delivery_snapshots IS
  'Immutable delivery, routing and pricing provenance for each distance-priced order.';

CREATE OR REPLACE FUNCTION public.create_guest_checkout_session(p_token_hash bytea)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, private, pg_temp
AS $function$
DECLARE
  v_id uuid;
BEGIN
  IF p_token_hash IS NULL OR octet_length(p_token_hash) <> 32 THEN
    RAISE EXCEPTION 'A SHA-256 guest checkout token hash is required.';
  END IF;

  INSERT INTO private.guest_checkout_sessions(token_hash, expires_at)
  VALUES (p_token_hash, now() + interval '2 hours')
  RETURNING id INTO v_id;

  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.resolve_guest_checkout_session(p_token_hash bytea)
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, private, pg_temp
AS $function$
  SELECT id
  FROM private.guest_checkout_sessions
  WHERE token_hash = p_token_hash
    AND revoked_at IS NULL
    AND expires_at > now()
  LIMIT 1;
$function$;

CREATE OR REPLACE FUNCTION public.persist_distance_delivery_quote(p_record jsonb)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, private, extensions, pg_temp
AS $function$
DECLARE
  v_quote_id uuid;
  v_user_id uuid;
  v_guest_session_id uuid;
  v_store_id uuid;
  v_policy private.delivery_pricing_policies%ROWTYPE;
  v_store public.stores%ROWTYPE;
  v_location private.verified_store_locations%ROWTYPE;
  v_area_id uuid;
  v_destination jsonb;
  v_pickup jsonb;
  v_basket jsonb;
  v_distance integer;
  v_duration integer;
  v_billable_meters bigint;
  v_distance_fee bigint;
  v_delivery_fee bigint;
  v_subtotal bigint;
  v_service_fee integer;
  v_total bigint;
  v_issued_at timestamptz;
  v_expires_at timestamptz;
BEGIN
  IF p_record IS NULL OR jsonb_typeof(p_record) <> 'object' THEN
    RAISE EXCEPTION 'A server-generated delivery quote record is required.';
  END IF;

  v_quote_id := (p_record->>'quoteId')::uuid;
  v_user_id := nullif(p_record->>'ownerUserId', '')::uuid;
  v_guest_session_id := nullif(p_record->>'guestCheckoutSessionId', '')::uuid;
  v_store_id := (p_record->>'storeId')::uuid;
  v_destination := p_record->'destinationSnapshot';
  v_pickup := p_record->'pickupSnapshot';
  v_basket := p_record->'basketSnapshot';
  v_distance := (p_record->>'routeDistanceMeters')::integer;
  v_duration := (p_record->>'routeDurationSeconds')::integer;
  v_subtotal := (p_record->>'subtotalCents')::bigint;
  v_service_fee := (p_record->>'serviceFeeCents')::integer;
  v_issued_at := (p_record->>'issuedAt')::timestamptz;
  v_expires_at := (p_record->>'expiresAt')::timestamptz;

  IF ((v_user_id IS NOT NULL)::integer + (v_guest_session_id IS NOT NULL)::integer) <> 1 THEN
    RAISE EXCEPTION 'Exactly one verified customer or guest checkout owner is required.';
  END IF;
  IF v_user_id IS NOT NULL AND NOT private.is_customer_account(v_user_id) THEN
    RAISE EXCEPTION USING ERRCODE='P0001', MESSAGE='DASH_CUSTOMER_ACCOUNT_REQUIRED';
  END IF;
  IF v_guest_session_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM private.guest_checkout_sessions
    WHERE id=v_guest_session_id AND revoked_at IS NULL AND expires_at > now()
  ) THEN
    RAISE EXCEPTION 'The guest checkout session is invalid or expired.';
  END IF;
  IF jsonb_typeof(v_destination) <> 'object'
     OR jsonb_typeof(v_pickup) <> 'object'
     OR jsonb_typeof(v_basket) <> 'array'
     OR jsonb_array_length(v_basket) NOT BETWEEN 1 AND 30 THEN
    RAISE EXCEPTION 'The quote destination, pickup or basket snapshot is invalid.';
  END IF;
  IF v_distance IS NULL OR v_distance <= 0 OR v_duration IS NULL OR v_duration <= 0
     OR v_subtotal IS NULL OR v_subtotal < 0 OR v_service_fee IS DISTINCT FROM 1000
     OR v_issued_at IS NULL OR v_expires_at IS NULL
     OR v_expires_at <= v_issued_at
     OR v_expires_at > v_issued_at + interval '15 minutes'
     OR v_issued_at > now() + interval '30 seconds'
     OR v_expires_at <= now() THEN
    RAISE EXCEPTION 'The quote values or timestamps are invalid.';
  END IF;

  SELECT * INTO v_policy
  FROM private.delivery_pricing_policies
  WHERE version=p_record->>'pricingPolicyVersion' AND is_active=true
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The delivery pricing policy is not active. Request a new quote later.';
  END IF;

  v_billable_meters :=
    ((v_distance::bigint + v_policy.billing_increment_meters - 1)
      / v_policy.billing_increment_meters) * v_policy.billing_increment_meters;
  v_distance_fee := (v_billable_meters * v_policy.per_km_rate_cents + 999) / 1000;
  v_delivery_fee := greatest(v_policy.minimum_fee_cents::bigint,
    v_policy.base_fee_cents::bigint + v_distance_fee);
  IF v_policy.maximum_fee_cents IS NOT NULL THEN
    v_delivery_fee := least(v_delivery_fee, v_policy.maximum_fee_cents::bigint);
  END IF;
  v_total := v_subtotal + v_delivery_fee + 1000;

  IF v_delivery_fee > 2147483647 OR v_total > 2147483647
     OR v_total IS DISTINCT FROM (p_record->>'totalCents')::bigint
     OR v_delivery_fee IS DISTINCT FROM (p_record->>'deliveryFeeCents')::bigint THEN
    RAISE EXCEPTION 'The submitted quote does not match the active pricing policy.';
  END IF;

  SELECT * INTO v_store FROM public.stores WHERE id=v_store_id FOR SHARE;
  IF NOT FOUND OR NOT v_store.is_published OR NOT v_store.is_open THEN
    RAISE EXCEPTION 'This food business is not currently accepting orders.';
  END IF;

  SELECT * INTO v_location
  FROM private.verified_store_locations
  WHERE store_id=v_store_id AND is_active=true
  FOR SHARE;
  IF NOT FOUND
     OR (v_pickup->>'latitude')::numeric <> v_location.latitude
     OR (v_pickup->>'longitude')::numeric <> v_location.longitude
     OR nullif(v_pickup->>'verifiedAt','')::timestamptz IS DISTINCT FROM v_location.verified_at THEN
    RAISE EXCEPTION 'The verified store pickup location has changed. Request a new quote.';
  END IF;

  v_area_id := public.resolve_delivery_area_fee_id(p_record->>'deliveryArea');
  IF v_area_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.delivery_area_fees WHERE id=v_area_id AND is_active=true
  ) OR NOT EXISTS (
    SELECT 1 FROM public.store_service_areas
    WHERE store_id=v_store_id AND delivery_area_fee_id=v_area_id AND status='active'
  ) OR EXISTS (
    SELECT 1 FROM public.store_delivery_area_exclusions
    WHERE store_id=v_store_id AND delivery_area_fee_id=v_area_id
  ) THEN
    RAISE EXCEPTION 'This food business is not approved to deliver to the selected area.';
  END IF;

  INSERT INTO private.delivery_quotes(
    id,owner_user_id,guest_checkout_session_id,store_id,delivery_area,
    destination_snapshot,pickup_snapshot,basket_snapshot,
    destination_fingerprint,basket_fingerprint,pricing_policy_version,
    route_provider,route_distance_meters,route_duration_seconds,
    base_fee_cents,per_km_rate_cents,billing_increment_meters,
    subtotal_cents,delivery_fee_cents,service_fee_cents,total_cents,
    issued_at,expires_at
  ) VALUES (
    v_quote_id,v_user_id,v_guest_session_id,v_store_id,p_record->>'deliveryArea',
    v_destination,v_pickup,v_basket,
    p_record->>'destinationFingerprint',p_record->>'basketFingerprint',
    v_policy.version,p_record->>'routeProvider',v_distance,v_duration,
    v_policy.base_fee_cents,v_policy.per_km_rate_cents,v_policy.billing_increment_meters,
    v_subtotal::integer,v_delivery_fee::integer,1000,v_total::integer,
    v_issued_at,v_expires_at
  );

  RETURN v_quote_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.place_distance_priced_eft_order(
  p_quote_id uuid,
  p_actor_user_id uuid,
  p_guest_checkout_session_id uuid,
  p_customer_name text,
  p_customer_phone text,
  p_customer_email text,
  p_delivery_instructions text DEFAULT NULL,
  p_customer_note text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, private, extensions, pg_temp
AS $function$
DECLARE
  v_quote private.delivery_quotes%ROWTYPE;
  v_policy private.delivery_pricing_policies%ROWTYPE;
  v_store public.stores%ROWTYPE;
  v_location private.verified_store_locations%ROWTYPE;
  v_product public.products%ROWTYPE;
  v_item jsonb;
  v_area_id uuid;
  v_address_id uuid;
  v_order_id uuid;
  v_order_number bigint;
  v_tracking_token uuid;
  v_customer_name text := btrim(coalesce(p_customer_name,''));
  v_customer_phone text := btrim(coalesce(p_customer_phone,''));
  v_customer_email text := nullif(btrim(coalesce(p_customer_email,'')),'');
  v_address_line text;
  v_area text;
  v_latitude numeric;
  v_longitude numeric;
  v_subtotal bigint := 0;
  v_line_total bigint;
  v_qty integer;
  v_product_id uuid;
  v_pin text;
  v_pin_hash text;
  v_random bytea := extensions.gen_random_bytes(4);
  v_existing_order public.orders%ROWTYPE;
  v_payment_reference text;
  v_route_snapshot jsonb;
BEGIN
  IF p_quote_id IS NULL
     OR ((p_actor_user_id IS NOT NULL)::integer + (p_guest_checkout_session_id IS NOT NULL)::integer) <> 1 THEN
    RAISE EXCEPTION 'A quote and exactly one verified checkout owner are required.';
  END IF;
  IF length(v_customer_name) NOT BETWEEN 2 AND 120
     OR length(v_customer_phone) NOT BETWEEN 7 AND 30 THEN
    RAISE EXCEPTION 'Enter a valid recipient name and mobile number.';
  END IF;
  IF p_actor_user_id IS NOT NULL AND NOT private.is_customer_account(p_actor_user_id) THEN
    RAISE EXCEPTION USING ERRCODE='P0001', MESSAGE='DASH_CUSTOMER_ACCOUNT_REQUIRED';
  END IF;
  IF p_guest_checkout_session_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM private.guest_checkout_sessions
    WHERE id=p_guest_checkout_session_id AND revoked_at IS NULL AND expires_at > now()
  ) THEN
    RAISE EXCEPTION 'The guest checkout session is invalid or expired.';
  END IF;

  SELECT * INTO v_quote
  FROM private.delivery_quotes
  WHERE id=p_quote_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The delivery quote could not be found.';
  END IF;
  IF v_quote.owner_user_id IS DISTINCT FROM p_actor_user_id
     OR v_quote.guest_checkout_session_id IS DISTINCT FROM p_guest_checkout_session_id THEN
    RAISE EXCEPTION 'The delivery quote belongs to a different checkout session.';
  END IF;

  IF v_quote.order_id IS NOT NULL THEN
    SELECT * INTO v_existing_order FROM public.orders WHERE id=v_quote.order_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'The quote has already been consumed.'; END IF;
    RETURN jsonb_build_object(
      'order_id',v_existing_order.id,
      'order_number',v_existing_order.order_number,
      'tracking_token',v_existing_order.guest_access_token,
      'delivery_pin',v_existing_order.delivery_pin,
      'status',v_existing_order.status,
      'subtotal_cents',v_existing_order.subtotal_cents,
      'delivery_fee_cents',v_existing_order.delivery_fee_cents,
      'service_fee_cents',v_existing_order.service_fee_cents,
      'total_cents',v_existing_order.total_cents,
      'payment_method','eft_manual',
      'payment_reference','DASH-'||v_existing_order.order_number
    );
  END IF;

  IF v_quote.consumed_at IS NOT NULL OR v_quote.expires_at <= now()
     OR v_quote.issued_at > now() THEN
    RAISE EXCEPTION 'The delivery quote has expired or is no longer usable. Request a new quote.';
  END IF;

  SELECT * INTO v_policy
  FROM private.delivery_pricing_policies
  WHERE version=v_quote.pricing_policy_version AND is_active=true
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The delivery pricing policy changed. Request a new quote.';
  END IF;

  IF public.get_public_eft_bank_details() IS NULL THEN
    RAISE EXCEPTION 'EFT bank details have not been configured yet. Please try again later or contact Dash Express.';
  END IF;

  SELECT * INTO v_store FROM public.stores WHERE id=v_quote.store_id FOR UPDATE;
  IF NOT FOUND OR NOT v_store.is_published OR NOT v_store.is_open THEN
    RAISE EXCEPTION 'This food business is not currently accepting orders.';
  END IF;

  SELECT * INTO v_location
  FROM private.verified_store_locations
  WHERE store_id=v_quote.store_id AND is_active=true
  FOR SHARE;
  IF NOT FOUND
     OR (v_quote.pickup_snapshot->>'latitude')::numeric <> v_location.latitude
     OR (v_quote.pickup_snapshot->>'longitude')::numeric <> v_location.longitude
     OR nullif(v_quote.pickup_snapshot->>'verifiedAt','')::timestamptz IS DISTINCT FROM v_location.verified_at THEN
    RAISE EXCEPTION 'The verified store pickup location changed. Request a new quote.';
  END IF;

  v_area := v_quote.delivery_area;
  v_area_id := public.resolve_delivery_area_fee_id(v_area);
  IF v_area_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.delivery_area_fees WHERE id=v_area_id AND is_active=true
  ) OR NOT EXISTS (
    SELECT 1 FROM public.store_service_areas
    WHERE store_id=v_quote.store_id AND delivery_area_fee_id=v_area_id AND status='active'
  ) OR EXISTS (
    SELECT 1 FROM public.store_delivery_area_exclusions
    WHERE store_id=v_quote.store_id AND delivery_area_fee_id=v_area_id
  ) THEN
    RAISE EXCEPTION 'This food business is no longer approved to deliver to the selected area.';
  END IF;

  v_latitude := (v_quote.destination_snapshot->>'latitude')::numeric;
  v_longitude := (v_quote.destination_snapshot->>'longitude')::numeric;
  v_address_line := btrim(coalesce(v_quote.destination_snapshot->>'addressLine',''));
  IF length(v_address_line) NOT BETWEEN 5 AND 300
     OR v_latitude NOT BETWEEN -90 AND 90
     OR v_longitude NOT BETWEEN -180 AND 180
     OR coalesce(v_quote.destination_snapshot->>'confirmedAt','') = '' THEN
    RAISE EXCEPTION 'The confirmed delivery destination is incomplete.';
  END IF;
  IF public.delivery_area_distance_km(
    v_location.latitude,v_location.longitude,v_latitude,v_longitude
  ) > v_store.delivery_radius_km THEN
    RAISE EXCEPTION 'The confirmed delivery destination is outside this store''s approved service radius.';
  END IF;

  IF v_quote.service_fee_cents <> 1000
     OR v_quote.total_cents <> v_quote.subtotal_cents + v_quote.delivery_fee_cents + 1000 THEN
    RAISE EXCEPTION 'The stored quote total is invalid.';
  END IF;

  IF jsonb_array_length(v_quote.basket_snapshot) NOT BETWEEN 1 AND 30 THEN
    RAISE EXCEPTION 'The stored basket is invalid.';
  END IF;

  -- Lock products in deterministic ID order, re-check current price/availability/stock,
  -- and recompute the subtotal before any order or payment rows are created.
  FOR v_item IN
    SELECT value FROM jsonb_array_elements(v_quote.basket_snapshot)
    ORDER BY value->>'productId'
  LOOP
    v_product_id := (v_item->>'productId')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    IF v_qty NOT BETWEEN 1 AND 20 THEN
      RAISE EXCEPTION 'The stored basket contains an invalid quantity.';
    END IF;

    SELECT * INTO v_product
    FROM public.products
    WHERE id=v_product_id
    FOR UPDATE;
    IF NOT FOUND OR v_product.store_id <> v_quote.store_id
       OR NOT v_product.is_available
       OR v_product.price_cents <> (v_item->>'unitPriceCents')::integer
       OR v_product.name <> (v_item->>'productName') THEN
      RAISE EXCEPTION 'A menu item price or availability changed. Request a new quote.';
    END IF;
    IF v_product.stock_quantity IS NOT NULL AND v_product.stock_quantity < v_qty THEN
      RAISE EXCEPTION 'There is not enough stock for %.',v_product.name;
    END IF;
    v_line_total := v_product.price_cents::bigint * v_qty;
    IF v_line_total > 2147483647 THEN
      RAISE EXCEPTION 'A basket line exceeds the supported order amount.';
    END IF;
    v_subtotal := v_subtotal + v_line_total;
    IF v_subtotal > 2147483647 THEN
      RAISE EXCEPTION 'The basket subtotal exceeds the supported order amount.';
    END IF;
  END LOOP;

  IF v_subtotal <> v_quote.subtotal_cents THEN
    RAISE EXCEPTION 'The basket subtotal changed. Request a new quote.';
  END IF;

  INSERT INTO public.customer_addresses(
    user_id,recipient_name,phone,address_line,suburb,city,province,postal_code,
    latitude,longitude,delivery_instructions
  ) VALUES (
    p_actor_user_id,v_customer_name,v_customer_phone,v_address_line,
    nullif(v_quote.destination_snapshot->>'suburb',''),
    coalesce(nullif(v_quote.destination_snapshot->>'city',''),v_area),
    nullif(v_quote.destination_snapshot->>'province',''),
    nullif(v_quote.destination_snapshot->>'postalCode',''),
    v_latitude,v_longitude,
    nullif(btrim(coalesce(p_delivery_instructions,'')),'')
  ) RETURNING id INTO v_address_id;

  v_pin := lpad(mod(
    get_byte(v_random,0)::bigint*16777216
    + get_byte(v_random,1)::bigint*65536
    + get_byte(v_random,2)::bigint*256
    + get_byte(v_random,3)::bigint,1000000
  )::text,6,'0');
  v_pin_hash := extensions.crypt(v_pin,extensions.gen_salt('bf',10));

  INSERT INTO public.orders(
    customer_id,store_id,address_id,status,currency,subtotal_cents,
    delivery_fee_cents,service_fee_cents,total_cents,customer_note,
    guest_name,guest_phone,guest_email,delivery_area,delivery_instructions,
    delivery_pin_hash,delivery_pin,delivery_quote_id,payment_method
  ) VALUES (
    p_actor_user_id,v_quote.store_id,v_address_id,'pending_payment','ZAR',
    v_quote.subtotal_cents,v_quote.delivery_fee_cents,1000,v_quote.total_cents,
    nullif(btrim(coalesce(p_customer_note,'')),''),
    v_customer_name,v_customer_phone,v_customer_email,v_area,
    nullif(btrim(coalesce(p_delivery_instructions,'')),''),
    v_pin_hash,v_pin,v_quote.id,'eft_manual'
  ) RETURNING id,order_number,guest_access_token INTO v_order_id,v_order_number,v_tracking_token;

  -- Recreate the exact server-priced basket from the locked, revalidated rows.
  FOR v_item IN
    SELECT value FROM jsonb_array_elements(v_quote.basket_snapshot)
    ORDER BY value->>'productId'
  LOOP
    v_product_id := (v_item->>'productId')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    SELECT * INTO v_product FROM public.products WHERE id=v_product_id;
    v_line_total := v_product.price_cents::bigint * v_qty;

    INSERT INTO public.order_items(
      order_id,product_id,product_name_snapshot,unit_price_cents,quantity,
      selected_options,line_total_cents
    ) VALUES (
      v_order_id,v_product.id,v_product.name,v_product.price_cents,v_qty,
      coalesce(v_item->'selectedOptions','[]'::jsonb),v_line_total::integer
    );

    UPDATE public.products
    SET stock_quantity=stock_quantity-v_qty
    WHERE id=v_product_id AND stock_quantity IS NOT NULL;
  END LOOP;

  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  VALUES (
    v_order_id,p_actor_user_id,NULL,'pending_payment',
    'Order submitted. Awaiting EFT payment and administrator verification.'
  );

  v_payment_reference := 'DASH-'||v_order_number;
  INSERT INTO public.payments(order_id,provider,provider_reference,status,amount_cents,currency)
  VALUES(v_order_id,'manual_eft',v_payment_reference,'pending',v_quote.total_cents,'ZAR');

  UPDATE public.order_financial_ledger
  SET payment_provider='manual_eft',
      provider_payment_reference=v_payment_reference,
      payment_state='pending',
      updated_at=now()
  WHERE order_id=v_order_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The order financial ledger could not be initialised.';
  END IF;

  INSERT INTO private.order_delivery_snapshots(
    order_id,quote_id,destination_snapshot,pickup_snapshot,
    route_provider,route_distance_meters,route_duration_seconds,
    pricing_policy_version,quote_issued_at,quote_expires_at,
    subtotal_cents,delivery_fee_cents,service_fee_cents,total_cents
  ) VALUES (
    v_order_id,v_quote.id,v_quote.destination_snapshot,v_quote.pickup_snapshot,
    v_quote.route_provider,v_quote.route_distance_meters,v_quote.route_duration_seconds,
    v_quote.pricing_policy_version,v_quote.issued_at,v_quote.expires_at,
    v_quote.subtotal_cents,v_quote.delivery_fee_cents,v_quote.service_fee_cents,v_quote.total_cents
  );

  UPDATE private.delivery_quotes
  SET consumed_at=now(),order_id=v_order_id
  WHERE id=v_quote.id AND consumed_at IS NULL AND order_id IS NULL;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The delivery quote could not be consumed.';
  END IF;

  RETURN jsonb_build_object(
    'order_id',v_order_id,
    'order_number',v_order_number,
    'tracking_token',v_tracking_token,
    'delivery_pin',v_pin,
    'status','pending_payment',
    'subtotal_cents',v_quote.subtotal_cents,
    'delivery_fee_cents',v_quote.delivery_fee_cents,
    'service_fee_cents',1000,
    'total_cents',v_quote.total_cents,
    'payment_method','eft_manual',
    'payment_reference',v_payment_reference
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.enforce_order_delivery_radius()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $function$
DECLARE
  v_store public.stores%ROWTYPE;
  v_address public.customer_addresses%ROWTYPE;
  v_area_id uuid;
  v_area public.delivery_area_fees%ROWTYPE;
  v_elig record;
  v_customer_distance numeric;
  v_quote private.delivery_quotes%ROWTYPE;
BEGIN
  IF NEW.delivery_quote_id IS NOT NULL THEN
    SELECT * INTO v_quote
    FROM private.delivery_quotes
    WHERE id=NEW.delivery_quote_id;
    IF NOT FOUND
       OR v_quote.store_id <> NEW.store_id
       OR v_quote.consumed_at IS NOT NULL
       OR v_quote.order_id IS NOT NULL
       OR v_quote.expires_at <= now()
       OR v_quote.delivery_fee_cents <> NEW.delivery_fee_cents
       OR v_quote.subtotal_cents <> NEW.subtotal_cents THEN
      RAISE EXCEPTION 'The distance delivery quote is invalid or already consumed.';
    END IF;
    RETURN NEW;
  END IF;

  SELECT * INTO v_store FROM public.stores WHERE id=NEW.store_id;
  SELECT * INTO v_address FROM public.customer_addresses WHERE id=NEW.address_id;
  v_area_id:=public.resolve_delivery_area_fee_id(NEW.delivery_area);
  IF v_area_id IS NULL THEN
    RAISE EXCEPTION 'The selected delivery area could not be resolved.';
  END IF;
  SELECT * INTO v_area FROM public.delivery_area_fees WHERE id=v_area_id;
  IF NOT FOUND OR NOT v_area.is_active THEN
    RAISE EXCEPTION 'The selected delivery area is not active.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.store_delivery_area_exclusions x
    WHERE x.store_id=NEW.store_id AND x.delivery_area_fee_id=v_area_id
  ) THEN
    RAISE EXCEPTION 'This restaurant cannot deliver to the selected area.';
  END IF;

  SELECT * INTO v_elig
  FROM public.store_delivery_area_eligibility(NEW.store_id,v_area_id);
  IF coalesce(v_elig.coordinates_configured,false) AND NOT coalesce(v_elig.is_eligible,false) THEN
    RAISE EXCEPTION 'The selected delivery area is outside this restaurant''s approved delivery radius.';
  END IF;

  IF v_store.latitude IS NOT NULL AND v_store.longitude IS NOT NULL
     AND (v_address.latitude IS NULL OR v_address.longitude IS NULL) THEN
    RAISE EXCEPTION 'Add a delivery GPS pin or resolve your written address on the map before placing this order.';
  END IF;

  IF v_store.latitude IS NOT NULL AND v_store.longitude IS NOT NULL
     AND v_address.latitude IS NOT NULL AND v_address.longitude IS NOT NULL THEN
    v_customer_distance:=public.delivery_area_distance_km(
      v_store.latitude,v_store.longitude,v_address.latitude,v_address.longitude
    );
    IF v_customer_distance>v_store.delivery_radius_km THEN
      RAISE EXCEPTION 'The delivery address is % km away, outside this restaurant''s % km delivery radius.',
        round(v_customer_distance,1),v_store.delivery_radius_km;
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.create_guest_checkout_session(bytea) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_guest_checkout_session(bytea) TO service_role;
REVOKE ALL ON FUNCTION public.resolve_guest_checkout_session(bytea) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.resolve_guest_checkout_session(bytea) TO service_role;
REVOKE ALL ON FUNCTION public.persist_distance_delivery_quote(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.persist_distance_delivery_quote(jsonb) TO service_role;
REVOKE ALL ON FUNCTION public.place_distance_priced_eft_order(uuid,uuid,uuid,text,text,text,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.place_distance_priced_eft_order(uuid,uuid,uuid,text,text,text,text,text) TO service_role;

COMMIT;

-- Atomic road-distance quote persistence and EFT order placement.
-- Local-first migration. Do not deploy to production until the Edge Function,
-- commercial policy and full customer/merchant/driver regression gates pass.

BEGIN;

ALTER TABLE public.stores
  ADD COLUMN pickup_location_verified_at timestamptz,
  ADD COLUMN pickup_location_verified_by uuid REFERENCES public.users(id),
  ADD COLUMN pickup_location_verification_source text,
  ADD COLUMN pickup_location_accuracy_meters numeric(8,2),
  ADD COLUMN pickup_location_version integer NOT NULL DEFAULT 1,
  ADD CONSTRAINT stores_pickup_location_version_positive
    CHECK (pickup_location_version > 0),
  ADD CONSTRAINT stores_pickup_location_verification_source_check
    CHECK (pickup_location_verification_source IS NULL OR
      pickup_location_verification_source IN ('admin_gps','site_visit','documented')),
  ADD CONSTRAINT stores_pickup_location_accuracy_nonnegative
    CHECK (pickup_location_accuracy_meters IS NULL OR pickup_location_accuracy_meters >= 0),
  ADD CONSTRAINT stores_pickup_location_verification_complete
    CHECK (pickup_location_verified_at IS NULL OR
      (pickup_location_verified_by IS NOT NULL
       AND pickup_location_verification_source IS NOT NULL
       AND latitude IS NOT NULL AND longitude IS NOT NULL));

CREATE TABLE private.delivery_pricing_policies (
  version text PRIMARY KEY,
  base_delivery_fee_cents integer NOT NULL CHECK (base_delivery_fee_cents >= 0),
  per_km_rate_cents integer NOT NULL CHECK (per_km_rate_cents >= 0),
  minimum_delivery_fee_cents integer NOT NULL DEFAULT 0 CHECK (minimum_delivery_fee_cents >= 0),
  maximum_delivery_fee_cents integer,
  billing_increment_meters integer NOT NULL DEFAULT 1000
    CHECK (billing_increment_meters BETWEEN 1 AND 10000),
  service_fee_cents integer NOT NULL DEFAULT 1000 CHECK (service_fee_cents = 1000),
  is_active boolean NOT NULL DEFAULT false,
  created_by uuid REFERENCES public.users(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT delivery_pricing_policy_version_format
    CHECK (version ~ '^[A-Za-z0-9._-]{1,48}$'),
  CONSTRAINT delivery_pricing_policy_maximum_valid
    CHECK (maximum_delivery_fee_cents IS NULL
      OR maximum_delivery_fee_cents >= minimum_delivery_fee_cents)
);

CREATE UNIQUE INDEX delivery_pricing_policies_one_active_idx
  ON private.delivery_pricing_policies ((is_active))
  WHERE is_active = true;

CREATE TABLE private.delivery_quotes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_user_id uuid REFERENCES auth.users(id) ON DELETE CASCADE,
  guest_session_id uuid,
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  delivery_area_fee_id uuid NOT NULL REFERENCES public.delivery_area_fees(id) ON DELETE RESTRICT,
  pickup_location_version integer NOT NULL CHECK (pickup_location_version > 0),
  pickup_snapshot jsonb NOT NULL CHECK (jsonb_typeof(pickup_snapshot) = 'object'),
  destination_snapshot jsonb NOT NULL CHECK (jsonb_typeof(destination_snapshot) = 'object'),
  basket_snapshot jsonb NOT NULL CHECK (jsonb_typeof(basket_snapshot) = 'array'),
  basket_fingerprint text NOT NULL CHECK (basket_fingerprint ~ '^[0-9a-f]{64}$'),
  destination_fingerprint text NOT NULL CHECK (destination_fingerprint ~ '^[0-9a-f]{64}$'),
  pricing_policy_version text NOT NULL
    REFERENCES private.delivery_pricing_policies(version) ON DELETE RESTRICT,
  route_provider text NOT NULL CHECK (length(route_provider) BETWEEN 1 AND 64),
  route_distance_meters integer NOT NULL CHECK (route_distance_meters > 0),
  route_duration_seconds integer NOT NULL CHECK (route_duration_seconds > 0),
  subtotal_cents integer NOT NULL CHECK (subtotal_cents >= 0),
  delivery_fee_cents integer NOT NULL CHECK (delivery_fee_cents >= 0),
  service_fee_cents integer NOT NULL CHECK (service_fee_cents = 1000),
  total_cents integer NOT NULL CHECK (
    total_cents = subtotal_cents + delivery_fee_cents + service_fee_cents
  ),
  issued_at timestamptz NOT NULL,
  expires_at timestamptz NOT NULL,
  consumed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT delivery_quotes_exactly_one_actor
    CHECK ((actor_user_id IS NOT NULL) <> (guest_session_id IS NOT NULL)),
  CONSTRAINT delivery_quotes_expiry_window
    CHECK (expires_at > issued_at AND expires_at <= issued_at + interval '15 minutes')
);

CREATE INDEX delivery_quotes_user_issued_idx
  ON private.delivery_quotes(actor_user_id, issued_at DESC)
  WHERE actor_user_id IS NOT NULL;
CREATE INDEX delivery_quotes_guest_issued_idx
  ON private.delivery_quotes(guest_session_id, issued_at DESC)
  WHERE guest_session_id IS NOT NULL;
CREATE INDEX delivery_quotes_expiry_idx
  ON private.delivery_quotes(expires_at)
  WHERE consumed_at IS NULL;

ALTER TABLE private.delivery_pricing_policies ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.delivery_quotes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.delivery_pricing_policies FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE private.delivery_quotes FROM PUBLIC, anon, authenticated, service_role;

ALTER TABLE public.orders
  ADD COLUMN delivery_quote_id uuid UNIQUE
    REFERENCES private.delivery_quotes(id) ON DELETE RESTRICT,
  ADD COLUMN delivery_area_fee_id uuid
    REFERENCES public.delivery_area_fees(id) ON DELETE RESTRICT,
  ADD COLUMN delivery_distance_meters integer,
  ADD COLUMN delivery_duration_seconds integer,
  ADD COLUMN delivery_route_provider text,
  ADD COLUMN delivery_pricing_policy_version text,
  ADD COLUMN pickup_location_version integer,
  ADD COLUMN pickup_location_snapshot jsonb,
  ADD COLUMN delivery_address_snapshot jsonb,
  ADD COLUMN delivery_quote_snapshot jsonb,
  ADD CONSTRAINT orders_delivery_quote_snapshot_complete
    CHECK (delivery_quote_id IS NULL OR (
      delivery_area_fee_id IS NOT NULL
      AND delivery_distance_meters > 0
      AND delivery_duration_seconds > 0
      AND delivery_route_provider IS NOT NULL
      AND delivery_pricing_policy_version IS NOT NULL
      AND pickup_location_version > 0
      AND pickup_location_snapshot IS NOT NULL
      AND delivery_address_snapshot IS NOT NULL
      AND delivery_quote_snapshot IS NOT NULL
    ));

CREATE TABLE private.store_pickup_location_verification_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE CASCADE,
  actor_user_id uuid REFERENCES public.users(id),
  event_type text NOT NULL CHECK (event_type IN ('verified','invalidated')),
  location_version integer NOT NULL,
  latitude numeric(10,7),
  longitude numeric(10,7),
  verification_source text,
  accuracy_meters numeric(8,2),
  reason text,
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE private.store_pickup_location_verification_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.store_pickup_location_verification_events
  FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION private.enforce_store_pickup_verification()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE
  v_is_admin boolean := private.is_admin();
BEGIN
  IF TG_OP = 'INSERT' THEN
    NEW.pickup_location_version := 1;
    IF NEW.pickup_location_verified_at IS NOT NULL
       OR NEW.pickup_location_verified_by IS NOT NULL
       OR NEW.pickup_location_verification_source IS NOT NULL
       OR NEW.pickup_location_accuracy_meters IS NOT NULL THEN
      IF NOT v_is_admin THEN
        RAISE EXCEPTION USING ERRCODE='42501',
          MESSAGE='Only an administrator can verify a store pickup location.';
      END IF;
      IF NEW.latitude IS NULL OR NEW.longitude IS NULL
         OR NEW.pickup_location_verified_at IS NULL
         OR NEW.pickup_location_verified_by IS DISTINCT FROM auth.uid()
         OR NEW.pickup_location_verification_source IS NULL THEN
        RAISE EXCEPTION 'A verified pickup location requires coordinates and the verifying administrator.';
      END IF;
      INSERT INTO private.store_pickup_location_verification_events(
        store_id,actor_user_id,event_type,location_version,latitude,longitude,
        verification_source,accuracy_meters,reason
      ) VALUES (
        NEW.id,auth.uid(),'verified',NEW.pickup_location_version,NEW.latitude,NEW.longitude,
        NEW.pickup_location_verification_source,NEW.pickup_location_accuracy_meters,'Initial pickup location verification.'
      );
    END IF;
    RETURN NEW;
  END IF;

  IF NEW.latitude IS DISTINCT FROM OLD.latitude
     OR NEW.longitude IS DISTINCT FROM OLD.longitude THEN
    NEW.pickup_location_version := OLD.pickup_location_version + 1;
    NEW.pickup_location_verified_at := NULL;
    NEW.pickup_location_verified_by := NULL;
    NEW.pickup_location_verification_source := NULL;
    NEW.pickup_location_accuracy_meters := NULL;

    IF OLD.pickup_location_verified_at IS NOT NULL THEN
      INSERT INTO private.store_pickup_location_verification_events(
        store_id,actor_user_id,event_type,location_version,latitude,longitude,
        reason
      ) VALUES (
        OLD.id,auth.uid(),'invalidated',NEW.pickup_location_version,NEW.latitude,NEW.longitude,
        'Pickup coordinates changed; administrator verification is required again.'
      );
    END IF;
    RETURN NEW;
  END IF;

  IF NEW.pickup_location_version IS DISTINCT FROM OLD.pickup_location_version THEN
    RAISE EXCEPTION USING ERRCODE='42501',
      MESSAGE='Pickup location version is managed by the database.';
  END IF;

  IF NEW.pickup_location_verified_at IS DISTINCT FROM OLD.pickup_location_verified_at
     OR NEW.pickup_location_verified_by IS DISTINCT FROM OLD.pickup_location_verified_by
     OR NEW.pickup_location_verification_source IS DISTINCT FROM OLD.pickup_location_verification_source
     OR NEW.pickup_location_accuracy_meters IS DISTINCT FROM OLD.pickup_location_accuracy_meters THEN
    IF NOT v_is_admin THEN
      RAISE EXCEPTION USING ERRCODE='42501',
        MESSAGE='Only an administrator can verify a store pickup location.';
    END IF;
    IF NEW.pickup_location_verified_at IS NULL
       OR NEW.pickup_location_verified_by IS DISTINCT FROM auth.uid()
       OR NEW.pickup_location_verification_source IS NULL
       OR NEW.latitude IS NULL OR NEW.longitude IS NULL THEN
      RAISE EXCEPTION 'A verified pickup location requires coordinates and the verifying administrator.';
    END IF;
    INSERT INTO private.store_pickup_location_verification_events(
      store_id,actor_user_id,event_type,location_version,latitude,longitude,
      verification_source,accuracy_meters,reason
    ) VALUES (
      NEW.id,auth.uid(),'verified',NEW.pickup_location_version,NEW.latitude,NEW.longitude,
      NEW.pickup_location_verification_source,NEW.pickup_location_accuracy_meters,'Pickup location verified by administrator.'
    );
  END IF;

  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION private.enforce_store_pickup_verification() FROM PUBLIC, anon, authenticated, service_role;

CREATE TRIGGER trg_enforce_store_pickup_verification
BEFORE INSERT OR UPDATE ON public.stores
FOR EACH ROW EXECUTE FUNCTION private.enforce_store_pickup_verification();

CREATE OR REPLACE FUNCTION public.get_active_delivery_pricing_policy()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE
  v_policy private.delivery_pricing_policies%ROWTYPE;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='Service role required.';
  END IF;
  SELECT * INTO v_policy
  FROM private.delivery_pricing_policies
  WHERE is_active = true
  LIMIT 1;
  IF NOT FOUND THEN
    RETURN NULL;
  END IF;
  RETURN jsonb_build_object(
    'version',v_policy.version,
    'baseFeeCents',v_policy.base_delivery_fee_cents,
    'perKmRateCents',v_policy.per_km_rate_cents,
    'minimumFeeCents',v_policy.minimum_delivery_fee_cents,
    'maximumFeeCents',v_policy.maximum_delivery_fee_cents,
    'billingIncrementMeters',v_policy.billing_increment_meters,
    'serviceFeeCents',v_policy.service_fee_cents
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_set_delivery_pricing_policy(
  p_version text,
  p_base_delivery_fee_cents integer,
  p_per_km_rate_cents integer,
  p_minimum_delivery_fee_cents integer,
  p_maximum_delivery_fee_cents integer,
  p_billing_increment_meters integer
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE
  v_policy private.delivery_pricing_policies%ROWTYPE;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='Administrator access required.';
  END IF;
  IF p_version IS NULL OR p_version !~ '^[A-Za-z0-9._-]{1,48}$'
     OR p_base_delivery_fee_cents IS NULL OR p_base_delivery_fee_cents < 0
     OR p_per_km_rate_cents IS NULL OR p_per_km_rate_cents < 0
     OR p_minimum_delivery_fee_cents IS NULL OR p_minimum_delivery_fee_cents < 0
     OR p_billing_increment_meters IS NULL
     OR p_billing_increment_meters NOT BETWEEN 1 AND 10000
     OR (p_maximum_delivery_fee_cents IS NOT NULL
       AND p_maximum_delivery_fee_cents < p_minimum_delivery_fee_cents) THEN
    RAISE EXCEPTION 'Delivery pricing policy values are invalid.';
  END IF;

  UPDATE private.delivery_pricing_policies SET is_active=false WHERE is_active=true;

  INSERT INTO private.delivery_pricing_policies(
    version,base_delivery_fee_cents,per_km_rate_cents,
    minimum_delivery_fee_cents,maximum_delivery_fee_cents,
    billing_increment_meters,service_fee_cents,is_active,created_by
  ) VALUES (
    p_version,p_base_delivery_fee_cents,p_per_km_rate_cents,
    p_minimum_delivery_fee_cents,p_maximum_delivery_fee_cents,
    p_billing_increment_meters,1000,true,auth.uid()
  )
  RETURNING * INTO v_policy;

  RETURN jsonb_build_object(
    'version',v_policy.version,
    'baseFeeCents',v_policy.base_delivery_fee_cents,
    'perKmRateCents',v_policy.per_km_rate_cents,
    'minimumFeeCents',v_policy.minimum_delivery_fee_cents,
    'maximumFeeCents',v_policy.maximum_delivery_fee_cents,
    'billingIncrementMeters',v_policy.billing_increment_meters,
    'serviceFeeCents',v_policy.service_fee_cents,
    'active',v_policy.is_active
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_verify_store_pickup_location(
  p_store_id uuid,
  p_source text,
  p_accuracy_meters numeric DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE
  v_store public.stores%ROWTYPE;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='Administrator access required.';
  END IF;
  IF p_source IS NULL OR p_source NOT IN ('admin_gps','site_visit','documented')
     OR (p_accuracy_meters IS NOT NULL AND p_accuracy_meters < 0) THEN
    RAISE EXCEPTION 'Pickup verification source or accuracy is invalid.';
  END IF;

  UPDATE public.stores
  SET pickup_location_verified_at=clock_timestamp(),
      pickup_location_verified_by=auth.uid(),
      pickup_location_verification_source=p_source,
      pickup_location_accuracy_meters=p_accuracy_meters
  WHERE id=p_store_id AND latitude IS NOT NULL AND longitude IS NOT NULL
  RETURNING * INTO v_store;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Store not found or pickup coordinates are missing.';
  END IF;

  RETURN jsonb_build_object(
    'storeId',v_store.id,
    'latitude',v_store.latitude,
    'longitude',v_store.longitude,
    'verifiedAt',v_store.pickup_location_verified_at,
    'verifiedBy',v_store.pickup_location_verified_by,
    'source',v_store.pickup_location_verification_source,
    'accuracyMeters',v_store.pickup_location_accuracy_meters,
    'locationVersion',v_store.pickup_location_version
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.create_delivery_quote(p_quote jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'private', 'extensions', 'pg_temp'
AS $function$
DECLARE
  v_quote_id uuid := coalesce(nullif(p_quote->>'quote_id','')::uuid,gen_random_uuid());
  v_actor_user_id uuid := nullif(p_quote->>'actor_user_id','')::uuid;
  v_guest_session_id uuid := nullif(p_quote->>'guest_session_id','')::uuid;
  v_store_id uuid := (p_quote->>'store_id')::uuid;
  v_area_id uuid := (p_quote->>'delivery_area_fee_id')::uuid;
  v_policy_version text := p_quote->>'pricing_policy_version';
  v_route_provider text := p_quote->>'route_provider';
  v_route_distance integer := (p_quote->>'route_distance_meters')::integer;
  v_route_duration integer := (p_quote->>'route_duration_seconds')::integer;
  v_issued_at timestamptz := coalesce(nullif(p_quote->>'issued_at','')::timestamptz,clock_timestamp());
  v_expires_at timestamptz := coalesce(nullif(p_quote->>'expires_at','')::timestamptz,clock_timestamp()+interval '5 minutes');
  v_basket jsonb := p_quote->'basket_snapshot';
  v_destination jsonb := p_quote->'destination_snapshot';
  v_basket_fingerprint text := p_quote->>'basket_fingerprint';
  v_destination_fingerprint text := p_quote->>'destination_fingerprint';
  v_store public.stores%ROWTYPE;
  v_area public.delivery_area_fees%ROWTYPE;
  v_policy private.delivery_pricing_policies%ROWTYPE;
  v_product public.products%ROWTYPE;
  v_item jsonb;
  v_product_id uuid;
  v_product_ids uuid[] := ARRAY[]::uuid[];
  v_qty integer;
  v_unit_price integer;
  v_subtotal bigint := 0;
  v_billable_distance bigint;
  v_distance_fee bigint;
  v_delivery_fee bigint;
  v_total bigint;
  v_service_fee integer;
  v_latitude numeric;
  v_longitude numeric;
  v_pickup_snapshot jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='Service role required.';
  END IF;
  IF (v_actor_user_id IS NOT NULL) = (v_guest_session_id IS NOT NULL) THEN
    RAISE EXCEPTION 'A delivery quote must belong to exactly one customer or guest session.';
  END IF;
  IF v_actor_user_id IS NOT NULL AND
     (NOT private.is_customer_account(v_actor_user_id)
      OR NOT EXISTS (SELECT 1 FROM public.users u WHERE u.id=v_actor_user_id AND u.is_active=true)) THEN
    RAISE EXCEPTION 'An active customer account is required.';
  END IF;
  IF jsonb_typeof(v_basket) IS DISTINCT FROM 'array'
     OR jsonb_typeof(v_destination) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'Delivery quote basket or destination is invalid.';
  END IF;
  IF jsonb_array_length(v_basket) NOT BETWEEN 1 AND 30 THEN
    RAISE EXCEPTION 'Delivery quote basket must contain between one and thirty items.';
  END IF;
  IF v_basket_fingerprint IS NULL OR v_destination_fingerprint IS NULL
     OR v_basket_fingerprint !~ '^[0-9a-f]{64}
    RAISE EXCEPTION 'Delivery quote fingerprints are invalid.';
  END IF;
  IF v_route_provider IS NULL OR length(v_route_provider) NOT BETWEEN 1 AND 64
     OR v_route_distance IS NULL OR v_route_distance NOT BETWEEN 1 AND 1000000
     OR v_route_duration IS NULL OR v_route_duration NOT BETWEEN 1 AND 86400 THEN
    RAISE EXCEPTION 'A valid road route is required to create a delivery quote.';
  END IF;
  IF v_issued_at < clock_timestamp()-interval '2 minutes'
     OR v_issued_at > clock_timestamp()+interval '1 minute'
     OR v_expires_at <= clock_timestamp()
     OR v_expires_at > v_issued_at+interval '15 minutes' THEN
    RAISE EXCEPTION 'The delivery quote issue or expiry time is invalid.';
  END IF;
  IF coalesce((v_destination->>'confirmed')::boolean,false) IS NOT TRUE
     OR nullif(v_destination->>'confirmed_at','') IS NULL
     OR (v_destination->>'confirmed_at')::timestamptz > clock_timestamp()
     OR (v_destination->>'confirmed_at')::timestamptz < clock_timestamp()-interval '30 minutes' THEN
    RAISE EXCEPTION 'The customer must confirm the delivery address and map pin before quoting.';
  END IF;

  v_latitude := (v_destination->>'latitude')::numeric;
  v_longitude := (v_destination->>'longitude')::numeric;
  IF v_latitude IS NULL OR v_longitude IS NULL
     OR v_latitude NOT BETWEEN -90 AND 90 OR v_longitude NOT BETWEEN -180 AND 180
     OR length(trim(coalesce(v_destination->>'recipient_name',''))) NOT BETWEEN 2 AND 120
     OR length(trim(coalesce(v_destination->>'phone',''))) NOT BETWEEN 7 AND 30
     OR length(trim(coalesce(v_destination->>'address_line',''))) NOT BETWEEN 5 AND 300 THEN
    RAISE EXCEPTION 'The confirmed delivery address is incomplete or invalid.';
  END IF;
  IF nullif(v_destination->>'delivery_area_fee_id','') IS NOT NULL
     AND (v_destination->>'delivery_area_fee_id')::uuid IS DISTINCT FROM v_area_id THEN
    RAISE EXCEPTION 'The selected delivery area does not match the destination.';
  END IF;

  SELECT * INTO v_store
  FROM public.stores s
  JOIN public.merchants m ON m.id=s.merchant_id AND m.verification_status='approved'
  WHERE s.id=v_store_id
  FOR SHARE OF s;
  IF NOT FOUND OR NOT v_store.is_published OR NOT v_store.is_open
     OR v_store.publication_review_status <> 'approved' THEN
    RAISE EXCEPTION 'This food business is not currently accepting orders.';
  END IF;
  IF v_store.latitude IS NULL OR v_store.longitude IS NULL
     OR v_store.pickup_location_verified_at IS NULL
     OR v_store.pickup_location_verified_by IS NULL THEN
    RAISE EXCEPTION 'This food business pickup location has not been verified by Dash Express.';
  END IF;

  SELECT * INTO v_area
  FROM public.delivery_area_fees
  WHERE id=v_area_id AND is_active=true;
  IF NOT FOUND OR NOT public.store_can_deliver_to_area(v_store_id,v_area.area_name) THEN
    RAISE EXCEPTION 'This food business cannot deliver to the selected area.';
  END IF;
  IF public.delivery_area_distance_km(
       v_store.latitude,v_store.longitude,v_latitude,v_longitude
     ) > v_store.delivery_radius_km THEN
    RAISE EXCEPTION 'The confirmed delivery address is outside this food business delivery radius.';
  END IF;

  SELECT * INTO v_policy
  FROM private.delivery_pricing_policies
  WHERE version=v_policy_version AND is_active=true
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The delivery pricing policy has changed. Request a new quote.';
  END IF;

  FOR v_item IN SELECT value FROM jsonb_array_elements(v_basket)
  LOOP
    v_product_id := (v_item->>'product_id')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    v_unit_price := (v_item->>'unit_price_cents')::integer;
    IF v_product_id = ANY(v_product_ids) THEN
      RAISE EXCEPTION 'The basket contains a duplicated menu item.';
    END IF;
    v_product_ids := array_append(v_product_ids,v_product_id);
    IF v_qty NOT BETWEEN 1 AND 20 THEN
      RAISE EXCEPTION 'Each item quantity must be between 1 and 20.';
    END IF;
    SELECT * INTO v_product FROM public.products WHERE id=v_product_id;
    IF NOT FOUND OR v_product.store_id <> v_store_id OR NOT v_product.is_available
       OR v_product.price_cents <> v_unit_price
       OR (v_product.stock_quantity IS NOT NULL AND v_product.stock_quantity < v_qty) THEN
      RAISE EXCEPTION 'A menu item price, availability or stock has changed. Refresh the basket.';
    END IF;
    v_subtotal := v_subtotal + (v_product.price_cents::bigint*v_qty);
  END LOOP;

  v_billable_distance :=
    ((v_route_distance::bigint + v_policy.billing_increment_meters - 1)
      / v_policy.billing_increment_meters) * v_policy.billing_increment_meters;
  v_distance_fee := ceil(
    (v_billable_distance::numeric * v_policy.per_km_rate_cents::numeric) / 1000
  )::bigint;
  v_delivery_fee := greatest(
    v_policy.minimum_delivery_fee_cents::bigint,
    v_policy.base_delivery_fee_cents::bigint + v_distance_fee
  );
  IF v_policy.maximum_delivery_fee_cents IS NOT NULL THEN
    v_delivery_fee := least(v_delivery_fee,v_policy.maximum_delivery_fee_cents::bigint);
  END IF;
  v_service_fee := 1000;
  v_total := v_subtotal + v_delivery_fee + v_service_fee;

  IF v_subtotal > 2147483647 OR v_delivery_fee > 2147483647 OR v_total > 2147483647
     OR (p_quote->>'subtotal_cents')::bigint IS DISTINCT FROM v_subtotal
     OR (p_quote->>'delivery_fee_cents')::bigint IS DISTINCT FROM v_delivery_fee
     OR (p_quote->>'service_fee_cents')::integer IS DISTINCT FROM v_service_fee
     OR (p_quote->>'total_cents')::bigint IS DISTINCT FROM v_total THEN
    RAISE EXCEPTION 'The submitted quote does not match the active server-side pricing policy.';
  END IF;

  v_pickup_snapshot := jsonb_build_object(
    'latitude',v_store.latitude,
    'longitude',v_store.longitude,
    'verifiedAt',v_store.pickup_location_verified_at,
    'verifiedBy',v_store.pickup_location_verified_by,
    'verificationSource',v_store.pickup_location_verification_source,
    'accuracyMeters',v_store.pickup_location_accuracy_meters,
    'locationVersion',v_store.pickup_location_version
  );

  INSERT INTO private.delivery_quotes(
    id,actor_user_id,guest_session_id,store_id,delivery_area_fee_id,
    pickup_location_version,pickup_snapshot,destination_snapshot,basket_snapshot,
    basket_fingerprint,destination_fingerprint,pricing_policy_version,route_provider,
    route_distance_meters,route_duration_seconds,subtotal_cents,delivery_fee_cents,
    service_fee_cents,total_cents,issued_at,expires_at
  ) VALUES (
    v_quote_id,v_actor_user_id,v_guest_session_id,v_store_id,v_area_id,
    v_store.pickup_location_version,v_pickup_snapshot,v_destination,v_basket,
    v_basket_fingerprint,v_destination_fingerprint,v_policy.version,v_route_provider,
    v_route_distance,v_route_duration,v_subtotal::integer,v_delivery_fee::integer,
    v_service_fee,v_total::integer,v_issued_at,v_expires_at
  );

  RETURN jsonb_build_object(
    'quoteId',v_quote_id,
    'storeId',v_store_id,
    'deliveryAreaFeeId',v_area_id,
    'pricingPolicyVersion',v_policy.version,
    'issuedAt',v_issued_at,
    'expiresAt',v_expires_at,
    'routeProvider',v_route_provider,
    'routeDistanceMeters',v_route_distance,
    'routeDurationSeconds',v_route_duration,
    'subtotalCents',v_subtotal,
    'deliveryFeeCents',v_delivery_fee,
    'serviceFeeCents',v_service_fee,
    'totalCents',v_total,
    'pickupSnapshot',v_pickup_snapshot,
    'destinationSnapshot',v_destination
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_delivery_quote_for_checkout(
  p_quote_id uuid,
  p_actor_user_id uuid,
  p_guest_session_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE
  v_quote private.delivery_quotes%ROWTYPE;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='Service role required.';
  END IF;
  IF (p_actor_user_id IS NOT NULL) = (p_guest_session_id IS NOT NULL) THEN
    RAISE EXCEPTION 'A quote lookup requires exactly one customer or guest session.';
  END IF;

  SELECT * INTO v_quote
  FROM private.delivery_quotes
  WHERE id=p_quote_id
    AND actor_user_id IS NOT DISTINCT FROM p_actor_user_id
    AND guest_session_id IS NOT DISTINCT FROM p_guest_session_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Delivery quote not found for this checkout session.';
  END IF;
  IF v_quote.consumed_at IS NOT NULL THEN
    RAISE EXCEPTION 'Delivery quote has already been used.';
  END IF;
  IF v_quote.expires_at <= clock_timestamp() THEN
    RAISE EXCEPTION 'Delivery quote has expired. Request a new quote.';
  END IF;

  RETURN jsonb_build_object(
    'quoteId',v_quote.id,
    'storeId',v_quote.store_id,
    'deliveryAreaFeeId',v_quote.delivery_area_fee_id,
    'actorUserId',v_quote.actor_user_id,
    'guestSessionId',v_quote.guest_session_id,
    'basketFingerprint',v_quote.basket_fingerprint,
    'destinationFingerprint',v_quote.destination_fingerprint,
    'pricingPolicyVersion',v_quote.pricing_policy_version,
    'issuedAt',v_quote.issued_at,
    'expiresAt',v_quote.expires_at,
    'consumedAt',v_quote.consumed_at,
    'basketSnapshot',v_quote.basket_snapshot,
    'destinationSnapshot',v_quote.destination_snapshot,
    'pickupSnapshot',v_quote.pickup_snapshot,
    'quote',jsonb_build_object(
      'routeProvider',v_quote.route_provider,
      'routeDistanceMeters',v_quote.route_distance_meters,
      'routeDurationSeconds',v_quote.route_duration_seconds,
      'subtotalCents',v_quote.subtotal_cents,
      'deliveryFeeCents',v_quote.delivery_fee_cents,
      'serviceFeeCents',v_quote.service_fee_cents,
      'totalCents',v_quote.total_cents
    )
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.place_customer_order_eft_from_quote(
  p_quote_id uuid,
  p_actor_user_id uuid,
  p_guest_session_id uuid,
  p_customer_note text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'private', 'extensions', 'pg_temp'
AS $function$
DECLARE
  v_quote private.delivery_quotes%ROWTYPE;
  v_store public.stores%ROWTYPE;
  v_area public.delivery_area_fees%ROWTYPE;
  v_policy private.delivery_pricing_policies%ROWTYPE;
  v_product public.products%ROWTYPE;
  v_item jsonb;
  v_line jsonb;
  v_lines jsonb := '[]'::jsonb;
  v_destination jsonb;
  v_quote_snapshot jsonb;
  v_qty integer;
  v_product_id uuid;
  v_unit_price integer;
  v_subtotal bigint := 0;
  v_delivery_fee integer;
  v_service_fee integer;
  v_total integer;
  v_billable_distance bigint;
  v_distance_fee bigint;
  v_expected_delivery_fee bigint;
  v_address_id uuid;
  v_order_id uuid;
  v_order_number bigint;
  v_token uuid := gen_random_uuid();
  v_random bytea := extensions.gen_random_bytes(4);
  v_pin text := lpad(mod(
    get_byte(v_random,0)::bigint*16777216 + get_byte(v_random,1)::bigint*65536 +
    get_byte(v_random,2)::bigint*256 + get_byte(v_random,3)::bigint,1000000
  )::text,6,'0');
  v_pin_hash text;
  v_store_service_area_id uuid;
  v_name text;
  v_phone text;
  v_email text;
  v_address_line text;
  v_area_name text;
  v_latitude numeric;
  v_longitude numeric;
  v_instructions text;
  v_total_from_order integer;
  v_payment_reference text;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='Service role required.';
  END IF;
  IF (p_actor_user_id IS NOT NULL) = (p_guest_session_id IS NOT NULL) THEN
    RAISE EXCEPTION 'A checkout requires exactly one customer or guest session.';
  END IF;

  SELECT * INTO v_quote
  FROM private.delivery_quotes
  WHERE id=p_quote_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Delivery quote was not found.';
  END IF;
  IF v_quote.consumed_at IS NOT NULL THEN
    RAISE EXCEPTION 'Delivery quote has already been consumed.';
  END IF;
  IF v_quote.expires_at <= clock_timestamp() THEN
    RAISE EXCEPTION 'Delivery quote has expired. Request a new quote.';
  END IF;
  IF v_quote.actor_user_id IS DISTINCT FROM p_actor_user_id
     OR v_quote.guest_session_id IS DISTINCT FROM p_guest_session_id THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='Delivery quote does not belong to this checkout session.';
  END IF;
  IF p_actor_user_id IS NOT NULL AND
     (NOT private.is_customer_account(p_actor_user_id)
      OR NOT EXISTS (SELECT 1 FROM public.users u WHERE u.id=p_actor_user_id AND u.is_active=true)) THEN
    RAISE EXCEPTION 'An active customer account is required to place this order.';
  END IF;
  IF public.get_public_eft_bank_details() IS NULL THEN
    RAISE EXCEPTION 'EFT bank details have not been configured yet. Please try again later or contact Dash Express.';
  END IF;

  SELECT * INTO v_policy
  FROM private.delivery_pricing_policies
  WHERE version=v_quote.pricing_policy_version AND is_active=true
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The delivery pricing policy changed. Request a new quote.';
  END IF;

  SELECT s.* INTO v_store
  FROM public.stores s
  JOIN public.merchants m ON m.id=s.merchant_id AND m.verification_status='approved'
  WHERE s.id=v_quote.store_id
  FOR UPDATE OF s;
  IF NOT FOUND OR NOT v_store.is_published OR NOT v_store.is_open
     OR v_store.publication_review_status <> 'approved' THEN
    RAISE EXCEPTION 'This food business is no longer accepting orders.';
  END IF;
  IF v_store.pickup_location_verified_at IS NULL
     OR v_store.pickup_location_verified_by IS NULL
     OR v_store.latitude IS NULL OR v_store.longitude IS NULL
     OR v_store.pickup_location_version <> v_quote.pickup_location_version
     OR (v_quote.pickup_snapshot->>'latitude')::numeric IS DISTINCT FROM v_store.latitude
     OR (v_quote.pickup_snapshot->>'longitude')::numeric IS DISTINCT FROM v_store.longitude THEN
    RAISE EXCEPTION 'The store pickup location changed or is no longer verified. Request a new quote.';
  END IF;

  SELECT * INTO v_area
  FROM public.delivery_area_fees
  WHERE id=v_quote.delivery_area_fee_id AND is_active=true;
  IF NOT FOUND OR NOT public.store_can_deliver_to_area(v_store.id,v_area.area_name) THEN
    RAISE EXCEPTION 'This food business can no longer deliver to the selected area.';
  END IF;
  SELECT ssa.id INTO v_store_service_area_id
  FROM public.store_service_areas ssa
  WHERE ssa.store_id=v_store.id
    AND ssa.delivery_area_fee_id=v_area.id
    AND ssa.status='active'
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'This food business does not deliver to the selected area.';
  END IF;

  v_destination := v_quote.destination_snapshot;
  v_name := trim(coalesce(v_destination->>'recipient_name',''));
  v_phone := trim(coalesce(v_destination->>'phone',''));
  v_email := nullif(trim(coalesce(v_destination->>'email','')),'');
  v_address_line := trim(coalesce(v_destination->>'address_line',''));
  v_area_name := v_area.area_name;
  v_latitude := (v_destination->>'latitude')::numeric;
  v_longitude := (v_destination->>'longitude')::numeric;
  v_instructions := nullif(trim(coalesce(v_destination->>'delivery_instructions','')),'');
  IF coalesce((v_destination->>'confirmed')::boolean,false) IS NOT TRUE
     OR length(v_name) NOT BETWEEN 2 AND 120
     OR length(v_phone) NOT BETWEEN 7 AND 30
     OR length(v_address_line) NOT BETWEEN 5 AND 300
     OR v_latitude NOT BETWEEN -90 AND 90
     OR v_longitude NOT BETWEEN -180 AND 180 THEN
    RAISE EXCEPTION 'The confirmed delivery address is incomplete or invalid.';
  END IF;
  IF public.delivery_area_distance_km(
       v_store.latitude,v_store.longitude,v_latitude,v_longitude
     ) > v_store.delivery_radius_km THEN
    RAISE EXCEPTION 'The delivery address is outside this food business delivery radius.';
  END IF;

  v_billable_distance :=
    ((v_quote.route_distance_meters::bigint + v_policy.billing_increment_meters - 1)
      / v_policy.billing_increment_meters) * v_policy.billing_increment_meters;
  v_distance_fee := ceil(
    (v_billable_distance::numeric * v_policy.per_km_rate_cents::numeric) / 1000
  )::bigint;
  v_expected_delivery_fee := greatest(
    v_policy.minimum_delivery_fee_cents::bigint,
    v_policy.base_delivery_fee_cents::bigint + v_distance_fee
  );
  IF v_policy.maximum_delivery_fee_cents IS NOT NULL THEN
    v_expected_delivery_fee := least(v_expected_delivery_fee,v_policy.maximum_delivery_fee_cents::bigint);
  END IF;
  IF v_expected_delivery_fee <> v_quote.delivery_fee_cents
     OR v_quote.service_fee_cents <> 1000
     OR v_quote.total_cents <> v_quote.subtotal_cents+v_quote.delivery_fee_cents+1000 THEN
    RAISE EXCEPTION 'The stored delivery quote no longer matches its pricing policy.';
  END IF;

  FOR v_item IN SELECT value FROM jsonb_array_elements(v_quote.basket_snapshot)
  LOOP
    v_product_id := (v_item->>'product_id')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    v_unit_price := (v_item->>'unit_price_cents')::integer;
    IF v_product_id IS NULL OR v_qty IS NULL OR v_qty NOT BETWEEN 1 AND 20
       OR v_unit_price IS NULL OR v_unit_price < 0 THEN
      RAISE EXCEPTION 'A basket item identifier, quantity or price is invalid.';
    END IF;
    SELECT * INTO v_product
    FROM public.products p
    WHERE p.id=v_product_id
    FOR UPDATE;
    IF NOT FOUND OR v_product.store_id <> v_store.id OR NOT v_product.is_available
       OR v_product.price_cents <> v_unit_price THEN
      RAISE EXCEPTION 'A menu item price or availability has changed. Request a new quote.';
    END IF;
    IF v_product.stock_quantity IS NOT NULL AND v_product.stock_quantity < v_qty THEN
      RAISE EXCEPTION 'There is not enough stock for %.',v_product.name;
    END IF;
    v_subtotal := v_subtotal + (v_product.price_cents::bigint*v_qty);
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'product_id',v_product.id,
      'name',v_product.name,
      'price_cents',v_product.price_cents,
      'quantity',v_qty,
      'line_total_cents',v_product.price_cents*v_qty,
      'selected_options',coalesce(v_item->'selected_options','[]'::jsonb)
    ));
  END LOOP;
  IF v_subtotal <> v_quote.subtotal_cents OR v_subtotal > 2147483647 THEN
    RAISE EXCEPTION 'The basket subtotal changed. Request a new quote.';
  END IF;

  v_pin_hash := extensions.crypt(v_pin,extensions.gen_salt('bf',10));
  INSERT INTO public.customer_addresses(
    user_id,label,recipient_name,phone,address_line,suburb,city,province,postal_code,
    delivery_instructions,latitude,longitude
  ) VALUES (
    p_actor_user_id,
    coalesce(nullif(v_destination->>'label',''),'Delivery'),
    v_name,v_phone,v_address_line,
    nullif(v_destination->>'suburb',''),
    nullif(v_destination->>'city',''),
    nullif(v_destination->>'province',''),
    nullif(v_destination->>'postal_code',''),
    v_instructions,v_latitude,v_longitude
  ) RETURNING id INTO v_address_id;

  v_quote_snapshot := jsonb_build_object(
    'quoteId',v_quote.id,
    'issuedAt',v_quote.issued_at,
    'expiresAt',v_quote.expires_at,
    'pricingPolicyVersion',v_quote.pricing_policy_version,
    'routeProvider',v_quote.route_provider,
    'routeDistanceMeters',v_quote.route_distance_meters,
    'routeDurationSeconds',v_quote.route_duration_seconds,
    'subtotalCents',v_quote.subtotal_cents,
    'deliveryFeeCents',v_quote.delivery_fee_cents,
    'serviceFeeCents',v_quote.service_fee_cents,
    'totalCents',v_quote.total_cents,
    'basketFingerprint',v_quote.basket_fingerprint,
    'destinationFingerprint',v_quote.destination_fingerprint
  );

  INSERT INTO public.orders(
    customer_id,store_id,address_id,status,currency,subtotal_cents,delivery_fee_cents,
    service_fee_cents,total_cents,customer_note,guest_name,guest_phone,guest_email,
    guest_access_token,delivery_area,delivery_instructions,delivery_pin_hash,delivery_pin,
    delivery_quote_id,delivery_area_fee_id,delivery_distance_meters,delivery_duration_seconds,
    delivery_route_provider,delivery_pricing_policy_version,pickup_location_version,
    pickup_location_snapshot,delivery_address_snapshot,delivery_quote_snapshot
  ) VALUES (
    p_actor_user_id,v_store.id,v_address_id,'placed','ZAR',v_subtotal::integer,
    v_quote.delivery_fee_cents,0,v_subtotal::integer+v_quote.delivery_fee_cents,
    nullif(trim(coalesce(p_customer_note,'')),''),
    v_name,v_phone,v_email,v_token,v_area_name,v_instructions,v_pin_hash,v_pin,
    v_quote.id,v_quote.delivery_area_fee_id,v_quote.route_distance_meters,
    v_quote.route_duration_seconds,v_quote.route_provider,v_quote.pricing_policy_version,
    v_quote.pickup_location_version,v_quote.pickup_snapshot,v_quote.destination_snapshot,
    v_quote_snapshot
  ) RETURNING id,order_number INTO v_order_id,v_order_number;

  SELECT total_cents INTO v_total_from_order
  FROM public.orders WHERE id=v_order_id;
  IF v_total_from_order IS DISTINCT FROM v_quote.total_cents THEN
    RAISE EXCEPTION 'The final order total does not match the confirmed delivery quote.';
  END IF;

  FOR v_line IN SELECT value FROM jsonb_array_elements(v_lines)
  LOOP
    INSERT INTO public.order_items(
      order_id,product_id,product_name_snapshot,unit_price_cents,quantity,
      selected_options,line_total_cents
    ) VALUES (
      v_order_id,(v_line->>'product_id')::uuid,v_line->>'name',
      (v_line->>'price_cents')::integer,(v_line->>'quantity')::integer,
      coalesce(v_line->'selected_options','[]'::jsonb),
      (v_line->>'line_total_cents')::integer
    );
    UPDATE public.products
    SET stock_quantity=stock_quantity-(v_line->>'quantity')::integer
    WHERE id=(v_line->>'product_id')::uuid AND stock_quantity IS NOT NULL;
  END LOOP;

  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  VALUES(v_order_id,p_actor_user_id,NULL,'placed','Customer placed the order using a confirmed road-distance quote.');

  UPDATE public.orders
  SET payment_method='eft_manual',status='pending_payment',updated_at=now()
  WHERE id=v_order_id AND status='placed';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Could not place the order into EFT payment review.';
  END IF;

  UPDATE public.order_events
  SET to_status='pending_payment',
      note='Order submitted. Awaiting EFT payment and administrator verification.'
  WHERE order_id=v_order_id AND from_status IS NULL AND to_status='placed';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Could not update the initial order timeline event.';
  END IF;

  v_payment_reference := 'DASH-'||v_order_number::text;
  INSERT INTO public.payments(
    order_id,provider,provider_reference,status,amount_cents,currency
  ) VALUES (
    v_order_id,'manual_eft',v_payment_reference,'pending',v_total_from_order,'ZAR'
  );

  UPDATE public.order_financial_ledger
  SET payment_provider='manual_eft',
      provider_payment_reference=v_payment_reference,
      payment_state='pending',
      updated_at=now()
  WHERE order_id=v_order_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The order financial ledger could not be updated for EFT payment.';
  END IF;

  UPDATE private.delivery_quotes
  SET consumed_at=clock_timestamp()
  WHERE id=v_quote.id AND consumed_at IS NULL;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Delivery quote has already been consumed.';
  END IF;

  RETURN jsonb_build_object(
    'order_id',v_order_id,
    'order_number',v_order_number,
    'tracking_token',v_token,
    'delivery_pin',v_pin,
    'status','pending_payment',
    'payment_method','eft_manual',
    'payment_reference',v_payment_reference,
    'quote_id',v_quote.id,
    'subtotal_cents',v_subtotal,
    'delivery_fee_cents',v_quote.delivery_fee_cents,
    'service_fee_cents',v_quote.service_fee_cents,
    'total_cents',v_total_from_order,
    'route_distance_meters',v_quote.route_distance_meters,
    'route_duration_seconds',v_quote.route_duration_seconds,
    'route_provider',v_quote.route_provider
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.get_active_delivery_pricing_policy() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.create_delivery_quote(jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_delivery_quote_for_checkout(uuid,uuid,uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.place_customer_order_eft_from_quote(uuid,uuid,uuid,text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.admin_set_delivery_pricing_policy(text,integer,integer,integer,integer,integer) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.admin_verify_store_pickup_location(uuid,text,numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_active_delivery_pricing_policy() TO service_role;
GRANT EXECUTE ON FUNCTION public.create_delivery_quote(jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.get_delivery_quote_for_checkout(uuid,uuid,uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.place_customer_order_eft_from_quote(uuid,uuid,uuid,text) TO service_role;
GRANT EXECUTE ON FUNCTION public.admin_set_delivery_pricing_policy(text,integer,integer,integer,integer,integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_verify_store_pickup_location(uuid,text,numeric) TO authenticated;

COMMENT ON TABLE private.delivery_pricing_policies IS
  'Versioned server-side delivery pricing policies. No active policy is seeded until commercial rates are approved.';
COMMENT ON TABLE private.delivery_quotes IS
  'Short-lived, single-use, server-issued road-distance delivery quotes. Private to trusted database functions.';
COMMENT ON COLUMN public.orders.delivery_quote_id IS
  'The single-use delivery quote consumed atomically when this EFT order was created.';
COMMENT ON COLUMN public.stores.pickup_location_verified_at IS
  'Only an administrator-verified pickup coordinate can be used to generate road-distance delivery quotes.';

COMMIT;

     OR v_destination_fingerprint !~ '^[0-9a-f]{64}
    RAISE EXCEPTION 'Delivery quote fingerprints are invalid.';
  END IF;
  IF v_route_provider IS NULL OR length(v_route_provider) NOT BETWEEN 1 AND 64
     OR v_route_distance NOT BETWEEN 1 AND 1000000
     OR v_route_duration NOT BETWEEN 1 AND 86400 THEN
    RAISE EXCEPTION 'A valid road route is required to create a delivery quote.';
  END IF;
  IF v_issued_at < clock_timestamp()-interval '2 minutes'
     OR v_issued_at > clock_timestamp()+interval '1 minute'
     OR v_expires_at <= clock_timestamp()
     OR v_expires_at > v_issued_at+interval '15 minutes' THEN
    RAISE EXCEPTION 'The delivery quote issue or expiry time is invalid.';
  END IF;
  IF coalesce((v_destination->>'confirmed')::boolean,false) IS NOT TRUE
     OR nullif(v_destination->>'confirmed_at','') IS NULL
     OR (v_destination->>'confirmed_at')::timestamptz > clock_timestamp()
     OR (v_destination->>'confirmed_at')::timestamptz < clock_timestamp()-interval '30 minutes' THEN
    RAISE EXCEPTION 'The customer must confirm the delivery address and map pin before quoting.';
  END IF;

  v_latitude := (v_destination->>'latitude')::numeric;
  v_longitude := (v_destination->>'longitude')::numeric;
  IF v_latitude NOT BETWEEN -90 AND 90 OR v_longitude NOT BETWEEN -180 AND 180
     OR length(trim(coalesce(v_destination->>'recipient_name',''))) NOT BETWEEN 2 AND 120
     OR length(trim(coalesce(v_destination->>'phone',''))) NOT BETWEEN 7 AND 30
     OR length(trim(coalesce(v_destination->>'address_line',''))) NOT BETWEEN 5 AND 300 THEN
    RAISE EXCEPTION 'The confirmed delivery address is incomplete or invalid.';
  END IF;
  IF nullif(v_destination->>'delivery_area_fee_id','') IS NOT NULL
     AND (v_destination->>'delivery_area_fee_id')::uuid IS DISTINCT FROM v_area_id THEN
    RAISE EXCEPTION 'The selected delivery area does not match the destination.';
  END IF;

  SELECT * INTO v_store
  FROM public.stores s
  JOIN public.merchants m ON m.id=s.merchant_id AND m.verification_status='approved'
  WHERE s.id=v_store_id
  FOR SHARE OF s;
  IF NOT FOUND OR NOT v_store.is_published OR NOT v_store.is_open
     OR v_store.publication_review_status <> 'approved' THEN
    RAISE EXCEPTION 'This food business is not currently accepting orders.';
  END IF;
  IF v_store.latitude IS NULL OR v_store.longitude IS NULL
     OR v_store.pickup_location_verified_at IS NULL
     OR v_store.pickup_location_verified_by IS NULL THEN
    RAISE EXCEPTION 'This food business pickup location has not been verified by Dash Express.';
  END IF;

  SELECT * INTO v_area
  FROM public.delivery_area_fees
  WHERE id=v_area_id AND is_active=true;
  IF NOT FOUND OR NOT public.store_can_deliver_to_area(v_store_id,v_area.area_name) THEN
    RAISE EXCEPTION 'This food business cannot deliver to the selected area.';
  END IF;
  IF public.delivery_area_distance_km(
       v_store.latitude,v_store.longitude,v_latitude,v_longitude
     ) > v_store.delivery_radius_km THEN
    RAISE EXCEPTION 'The confirmed delivery address is outside this food business delivery radius.';
  END IF;

  SELECT * INTO v_policy
  FROM private.delivery_pricing_policies
  WHERE version=v_policy_version AND is_active=true
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The delivery pricing policy has changed. Request a new quote.';
  END IF;

  FOR v_item IN SELECT value FROM jsonb_array_elements(v_basket)
  LOOP
    v_product_id := (v_item->>'product_id')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    v_unit_price := (v_item->>'unit_price_cents')::integer;
    IF v_product_id = ANY(v_product_ids) THEN
      RAISE EXCEPTION 'The basket contains a duplicated menu item.';
    END IF;
    v_product_ids := array_append(v_product_ids,v_product_id);
    IF v_qty NOT BETWEEN 1 AND 20 THEN
      RAISE EXCEPTION 'Each item quantity must be between 1 and 20.';
    END IF;
    SELECT * INTO v_product FROM public.products WHERE id=v_product_id;
    IF NOT FOUND OR v_product.store_id <> v_store_id OR NOT v_product.is_available
       OR v_product.price_cents <> v_unit_price
       OR (v_product.stock_quantity IS NOT NULL AND v_product.stock_quantity < v_qty) THEN
      RAISE EXCEPTION 'A menu item price, availability or stock has changed. Refresh the basket.';
    END IF;
    v_subtotal := v_subtotal + (v_product.price_cents::bigint*v_qty);
  END LOOP;

  v_billable_distance :=
    ((v_route_distance::bigint + v_policy.billing_increment_meters - 1)
      / v_policy.billing_increment_meters) * v_policy.billing_increment_meters;
  v_distance_fee := ceil(
    (v_billable_distance::numeric * v_policy.per_km_rate_cents::numeric) / 1000
  )::bigint;
  v_delivery_fee := greatest(
    v_policy.minimum_delivery_fee_cents::bigint,
    v_policy.base_delivery_fee_cents::bigint + v_distance_fee
  );
  IF v_policy.maximum_delivery_fee_cents IS NOT NULL THEN
    v_delivery_fee := least(v_delivery_fee,v_policy.maximum_delivery_fee_cents::bigint);
  END IF;
  v_service_fee := 1000;
  v_total := v_subtotal + v_delivery_fee + v_service_fee;

  IF v_subtotal > 2147483647 OR v_delivery_fee > 2147483647 OR v_total > 2147483647
     OR (p_quote->>'subtotal_cents')::bigint IS DISTINCT FROM v_subtotal
     OR (p_quote->>'delivery_fee_cents')::bigint IS DISTINCT FROM v_delivery_fee
     OR (p_quote->>'service_fee_cents')::integer IS DISTINCT FROM v_service_fee
     OR (p_quote->>'total_cents')::bigint IS DISTINCT FROM v_total THEN
    RAISE EXCEPTION 'The submitted quote does not match the active server-side pricing policy.';
  END IF;

  v_pickup_snapshot := jsonb_build_object(
    'latitude',v_store.latitude,
    'longitude',v_store.longitude,
    'verifiedAt',v_store.pickup_location_verified_at,
    'verifiedBy',v_store.pickup_location_verified_by,
    'verificationSource',v_store.pickup_location_verification_source,
    'accuracyMeters',v_store.pickup_location_accuracy_meters,
    'locationVersion',v_store.pickup_location_version
  );

  INSERT INTO private.delivery_quotes(
    id,actor_user_id,guest_session_id,store_id,delivery_area_fee_id,
    pickup_location_version,pickup_snapshot,destination_snapshot,basket_snapshot,
    basket_fingerprint,destination_fingerprint,pricing_policy_version,route_provider,
    route_distance_meters,route_duration_seconds,subtotal_cents,delivery_fee_cents,
    service_fee_cents,total_cents,issued_at,expires_at
  ) VALUES (
    v_quote_id,v_actor_user_id,v_guest_session_id,v_store_id,v_area_id,
    v_store.pickup_location_version,v_pickup_snapshot,v_destination,v_basket,
    v_basket_fingerprint,v_destination_fingerprint,v_policy.version,v_route_provider,
    v_route_distance,v_route_duration,v_subtotal::integer,v_delivery_fee::integer,
    v_service_fee,v_total::integer,v_issued_at,v_expires_at
  );

  RETURN jsonb_build_object(
    'quoteId',v_quote_id,
    'storeId',v_store_id,
    'deliveryAreaFeeId',v_area_id,
    'pricingPolicyVersion',v_policy.version,
    'issuedAt',v_issued_at,
    'expiresAt',v_expires_at,
    'routeProvider',v_route_provider,
    'routeDistanceMeters',v_route_distance,
    'routeDurationSeconds',v_route_duration,
    'subtotalCents',v_subtotal,
    'deliveryFeeCents',v_delivery_fee,
    'serviceFeeCents',v_service_fee,
    'totalCents',v_total,
    'pickupSnapshot',v_pickup_snapshot,
    'destinationSnapshot',v_destination
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_delivery_quote_for_checkout(
  p_quote_id uuid,
  p_actor_user_id uuid,
  p_guest_session_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE
  v_quote private.delivery_quotes%ROWTYPE;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='Service role required.';
  END IF;
  IF (p_actor_user_id IS NOT NULL) = (p_guest_session_id IS NOT NULL) THEN
    RAISE EXCEPTION 'A quote lookup requires exactly one customer or guest session.';
  END IF;

  SELECT * INTO v_quote
  FROM private.delivery_quotes
  WHERE id=p_quote_id
    AND actor_user_id IS NOT DISTINCT FROM p_actor_user_id
    AND guest_session_id IS NOT DISTINCT FROM p_guest_session_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Delivery quote not found for this checkout session.';
  END IF;
  IF v_quote.consumed_at IS NOT NULL THEN
    RAISE EXCEPTION 'Delivery quote has already been used.';
  END IF;
  IF v_quote.expires_at <= clock_timestamp() THEN
    RAISE EXCEPTION 'Delivery quote has expired. Request a new quote.';
  END IF;

  RETURN jsonb_build_object(
    'quoteId',v_quote.id,
    'storeId',v_quote.store_id,
    'deliveryAreaFeeId',v_quote.delivery_area_fee_id,
    'actorUserId',v_quote.actor_user_id,
    'guestSessionId',v_quote.guest_session_id,
    'basketFingerprint',v_quote.basket_fingerprint,
    'destinationFingerprint',v_quote.destination_fingerprint,
    'pricingPolicyVersion',v_quote.pricing_policy_version,
    'issuedAt',v_quote.issued_at,
    'expiresAt',v_quote.expires_at,
    'consumedAt',v_quote.consumed_at,
    'basketSnapshot',v_quote.basket_snapshot,
    'destinationSnapshot',v_quote.destination_snapshot,
    'pickupSnapshot',v_quote.pickup_snapshot,
    'quote',jsonb_build_object(
      'routeProvider',v_quote.route_provider,
      'routeDistanceMeters',v_quote.route_distance_meters,
      'routeDurationSeconds',v_quote.route_duration_seconds,
      'subtotalCents',v_quote.subtotal_cents,
      'deliveryFeeCents',v_quote.delivery_fee_cents,
      'serviceFeeCents',v_quote.service_fee_cents,
      'totalCents',v_quote.total_cents
    )
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.place_customer_order_eft_from_quote(
  p_quote_id uuid,
  p_actor_user_id uuid,
  p_guest_session_id uuid,
  p_customer_note text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'private', 'extensions', 'pg_temp'
AS $function$
DECLARE
  v_quote private.delivery_quotes%ROWTYPE;
  v_store public.stores%ROWTYPE;
  v_area public.delivery_area_fees%ROWTYPE;
  v_policy private.delivery_pricing_policies%ROWTYPE;
  v_product public.products%ROWTYPE;
  v_item jsonb;
  v_line jsonb;
  v_lines jsonb := '[]'::jsonb;
  v_destination jsonb;
  v_quote_snapshot jsonb;
  v_qty integer;
  v_product_id uuid;
  v_unit_price integer;
  v_subtotal bigint := 0;
  v_delivery_fee integer;
  v_service_fee integer;
  v_total integer;
  v_billable_distance bigint;
  v_distance_fee bigint;
  v_expected_delivery_fee bigint;
  v_address_id uuid;
  v_order_id uuid;
  v_order_number bigint;
  v_token uuid := gen_random_uuid();
  v_random bytea := extensions.gen_random_bytes(4);
  v_pin text := lpad(mod(
    get_byte(v_random,0)::bigint*16777216 + get_byte(v_random,1)::bigint*65536 +
    get_byte(v_random,2)::bigint*256 + get_byte(v_random,3)::bigint,1000000
  )::text,6,'0');
  v_pin_hash text;
  v_store_service_area_id uuid;
  v_name text;
  v_phone text;
  v_email text;
  v_address_line text;
  v_area_name text;
  v_latitude numeric;
  v_longitude numeric;
  v_instructions text;
  v_total_from_order integer;
  v_payment_reference text;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='Service role required.';
  END IF;
  IF (p_actor_user_id IS NOT NULL) = (p_guest_session_id IS NOT NULL) THEN
    RAISE EXCEPTION 'A checkout requires exactly one customer or guest session.';
  END IF;

  SELECT * INTO v_quote
  FROM private.delivery_quotes
  WHERE id=p_quote_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Delivery quote was not found.';
  END IF;
  IF v_quote.consumed_at IS NOT NULL THEN
    RAISE EXCEPTION 'Delivery quote has already been consumed.';
  END IF;
  IF v_quote.expires_at <= clock_timestamp() THEN
    RAISE EXCEPTION 'Delivery quote has expired. Request a new quote.';
  END IF;
  IF v_quote.actor_user_id IS DISTINCT FROM p_actor_user_id
     OR v_quote.guest_session_id IS DISTINCT FROM p_guest_session_id THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='Delivery quote does not belong to this checkout session.';
  END IF;
  IF p_actor_user_id IS NOT NULL AND
     (NOT private.is_customer_account(p_actor_user_id)
      OR NOT EXISTS (SELECT 1 FROM public.users u WHERE u.id=p_actor_user_id AND u.is_active=true)) THEN
    RAISE EXCEPTION 'An active customer account is required to place this order.';
  END IF;
  IF public.get_public_eft_bank_details() IS NULL THEN
    RAISE EXCEPTION 'EFT bank details have not been configured yet. Please try again later or contact Dash Express.';
  END IF;

  SELECT * INTO v_policy
  FROM private.delivery_pricing_policies
  WHERE version=v_quote.pricing_policy_version AND is_active=true
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The delivery pricing policy changed. Request a new quote.';
  END IF;

  SELECT s.* INTO v_store
  FROM public.stores s
  JOIN public.merchants m ON m.id=s.merchant_id AND m.verification_status='approved'
  WHERE s.id=v_quote.store_id
  FOR UPDATE OF s;
  IF NOT FOUND OR NOT v_store.is_published OR NOT v_store.is_open
     OR v_store.publication_review_status <> 'approved' THEN
    RAISE EXCEPTION 'This food business is no longer accepting orders.';
  END IF;
  IF v_store.pickup_location_verified_at IS NULL
     OR v_store.pickup_location_verified_by IS NULL
     OR v_store.latitude IS NULL OR v_store.longitude IS NULL
     OR v_store.pickup_location_version <> v_quote.pickup_location_version
     OR (v_quote.pickup_snapshot->>'latitude')::numeric IS DISTINCT FROM v_store.latitude
     OR (v_quote.pickup_snapshot->>'longitude')::numeric IS DISTINCT FROM v_store.longitude THEN
    RAISE EXCEPTION 'The store pickup location changed or is no longer verified. Request a new quote.';
  END IF;

  SELECT * INTO v_area
  FROM public.delivery_area_fees
  WHERE id=v_quote.delivery_area_fee_id AND is_active=true;
  IF NOT FOUND OR NOT public.store_can_deliver_to_area(v_store.id,v_area.area_name) THEN
    RAISE EXCEPTION 'This food business can no longer deliver to the selected area.';
  END IF;
  SELECT ssa.id INTO v_store_service_area_id
  FROM public.store_service_areas ssa
  WHERE ssa.store_id=v_store.id
    AND ssa.delivery_area_fee_id=v_area.id
    AND ssa.status='active'
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'This food business does not deliver to the selected area.';
  END IF;

  v_destination := v_quote.destination_snapshot;
  v_name := trim(coalesce(v_destination->>'recipient_name',''));
  v_phone := trim(coalesce(v_destination->>'phone',''));
  v_email := nullif(trim(coalesce(v_destination->>'email','')),'');
  v_address_line := trim(coalesce(v_destination->>'address_line',''));
  v_area_name := v_area.area_name;
  v_latitude := (v_destination->>'latitude')::numeric;
  v_longitude := (v_destination->>'longitude')::numeric;
  v_instructions := nullif(trim(coalesce(v_destination->>'delivery_instructions','')),'');
  IF coalesce((v_destination->>'confirmed')::boolean,false) IS NOT TRUE
     OR length(v_name) NOT BETWEEN 2 AND 120
     OR length(v_phone) NOT BETWEEN 7 AND 30
     OR length(v_address_line) NOT BETWEEN 5 AND 300
     OR v_latitude NOT BETWEEN -90 AND 90
     OR v_longitude NOT BETWEEN -180 AND 180 THEN
    RAISE EXCEPTION 'The confirmed delivery address is incomplete or invalid.';
  END IF;
  IF public.delivery_area_distance_km(
       v_store.latitude,v_store.longitude,v_latitude,v_longitude
     ) > v_store.delivery_radius_km THEN
    RAISE EXCEPTION 'The delivery address is outside this food business delivery radius.';
  END IF;

  v_billable_distance :=
    ((v_quote.route_distance_meters::bigint + v_policy.billing_increment_meters - 1)
      / v_policy.billing_increment_meters) * v_policy.billing_increment_meters;
  v_distance_fee := ceil(
    (v_billable_distance::numeric * v_policy.per_km_rate_cents::numeric) / 1000
  )::bigint;
  v_expected_delivery_fee := greatest(
    v_policy.minimum_delivery_fee_cents::bigint,
    v_policy.base_delivery_fee_cents::bigint + v_distance_fee
  );
  IF v_policy.maximum_delivery_fee_cents IS NOT NULL THEN
    v_expected_delivery_fee := least(v_expected_delivery_fee,v_policy.maximum_delivery_fee_cents::bigint);
  END IF;
  IF v_expected_delivery_fee <> v_quote.delivery_fee_cents
     OR v_quote.service_fee_cents <> 1000
     OR v_quote.total_cents <> v_quote.subtotal_cents+v_quote.delivery_fee_cents+1000 THEN
    RAISE EXCEPTION 'The stored delivery quote no longer matches its pricing policy.';
  END IF;

  FOR v_item IN SELECT value FROM jsonb_array_elements(v_quote.basket_snapshot)
  LOOP
    v_product_id := (v_item->>'product_id')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    v_unit_price := (v_item->>'unit_price_cents')::integer;
    IF v_qty NOT BETWEEN 1 AND 20 THEN
      RAISE EXCEPTION 'Each item quantity must be between 1 and 20.';
    END IF;
    SELECT * INTO v_product
    FROM public.products p
    WHERE p.id=v_product_id
    FOR UPDATE;
    IF NOT FOUND OR v_product.store_id <> v_store.id OR NOT v_product.is_available
       OR v_product.price_cents <> v_unit_price THEN
      RAISE EXCEPTION 'A menu item price or availability has changed. Request a new quote.';
    END IF;
    IF v_product.stock_quantity IS NOT NULL AND v_product.stock_quantity < v_qty THEN
      RAISE EXCEPTION 'There is not enough stock for %.',v_product.name;
    END IF;
    v_subtotal := v_subtotal + (v_product.price_cents::bigint*v_qty);
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'product_id',v_product.id,
      'name',v_product.name,
      'price_cents',v_product.price_cents,
      'quantity',v_qty,
      'line_total_cents',v_product.price_cents*v_qty,
      'selected_options',coalesce(v_item->'selected_options','[]'::jsonb)
    ));
  END LOOP;
  IF v_subtotal <> v_quote.subtotal_cents OR v_subtotal > 2147483647 THEN
    RAISE EXCEPTION 'The basket subtotal changed. Request a new quote.';
  END IF;

  v_pin_hash := extensions.crypt(v_pin,extensions.gen_salt('bf',10));
  INSERT INTO public.customer_addresses(
    user_id,label,recipient_name,phone,address_line,suburb,city,province,postal_code,
    delivery_instructions,latitude,longitude
  ) VALUES (
    p_actor_user_id,
    coalesce(nullif(v_destination->>'label',''),'Delivery'),
    v_name,v_phone,v_address_line,
    nullif(v_destination->>'suburb',''),
    nullif(v_destination->>'city',''),
    nullif(v_destination->>'province',''),
    nullif(v_destination->>'postal_code',''),
    v_instructions,v_latitude,v_longitude
  ) RETURNING id INTO v_address_id;

  v_quote_snapshot := jsonb_build_object(
    'quoteId',v_quote.id,
    'issuedAt',v_quote.issued_at,
    'expiresAt',v_quote.expires_at,
    'pricingPolicyVersion',v_quote.pricing_policy_version,
    'routeProvider',v_quote.route_provider,
    'routeDistanceMeters',v_quote.route_distance_meters,
    'routeDurationSeconds',v_quote.route_duration_seconds,
    'subtotalCents',v_quote.subtotal_cents,
    'deliveryFeeCents',v_quote.delivery_fee_cents,
    'serviceFeeCents',v_quote.service_fee_cents,
    'totalCents',v_quote.total_cents,
    'basketFingerprint',v_quote.basket_fingerprint,
    'destinationFingerprint',v_quote.destination_fingerprint
  );

  INSERT INTO public.orders(
    customer_id,store_id,address_id,status,currency,subtotal_cents,delivery_fee_cents,
    service_fee_cents,total_cents,customer_note,guest_name,guest_phone,guest_email,
    guest_access_token,delivery_area,delivery_instructions,delivery_pin_hash,delivery_pin,
    delivery_quote_id,delivery_area_fee_id,delivery_distance_meters,delivery_duration_seconds,
    delivery_route_provider,delivery_pricing_policy_version,pickup_location_version,
    pickup_location_snapshot,delivery_address_snapshot,delivery_quote_snapshot
  ) VALUES (
    p_actor_user_id,v_store.id,v_address_id,'placed','ZAR',v_subtotal::integer,
    v_quote.delivery_fee_cents,0,v_subtotal::integer+v_quote.delivery_fee_cents,
    nullif(trim(coalesce(p_customer_note,'')),''),
    v_name,v_phone,v_email,v_token,v_area_name,v_instructions,v_pin_hash,v_pin,
    v_quote.id,v_quote.delivery_area_fee_id,v_quote.route_distance_meters,
    v_quote.route_duration_seconds,v_quote.route_provider,v_quote.pricing_policy_version,
    v_quote.pickup_location_version,v_quote.pickup_snapshot,v_quote.destination_snapshot,
    v_quote_snapshot
  ) RETURNING id,order_number INTO v_order_id,v_order_number;

  SELECT total_cents INTO v_total_from_order
  FROM public.orders WHERE id=v_order_id;
  IF v_total_from_order IS DISTINCT FROM v_quote.total_cents THEN
    RAISE EXCEPTION 'The final order total does not match the confirmed delivery quote.';
  END IF;

  FOR v_line IN SELECT value FROM jsonb_array_elements(v_lines)
  LOOP
    INSERT INTO public.order_items(
      order_id,product_id,product_name_snapshot,unit_price_cents,quantity,
      selected_options,line_total_cents
    ) VALUES (
      v_order_id,(v_line->>'product_id')::uuid,v_line->>'name',
      (v_line->>'price_cents')::integer,(v_line->>'quantity')::integer,
      coalesce(v_line->'selected_options','[]'::jsonb),
      (v_line->>'line_total_cents')::integer
    );
    UPDATE public.products
    SET stock_quantity=stock_quantity-(v_line->>'quantity')::integer
    WHERE id=(v_line->>'product_id')::uuid AND stock_quantity IS NOT NULL;
  END LOOP;

  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  VALUES(v_order_id,p_actor_user_id,NULL,'placed','Customer placed the order using a confirmed road-distance quote.');

  UPDATE public.orders
  SET payment_method='eft_manual',status='pending_payment',updated_at=now()
  WHERE id=v_order_id AND status='placed';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Could not place the order into EFT payment review.';
  END IF;

  UPDATE public.order_events
  SET to_status='pending_payment',
      note='Order submitted. Awaiting EFT payment and administrator verification.'
  WHERE order_id=v_order_id AND from_status IS NULL AND to_status='placed';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Could not update the initial order timeline event.';
  END IF;

  v_payment_reference := 'DASH-'||v_order_number::text;
  INSERT INTO public.payments(
    order_id,provider,provider_reference,status,amount_cents,currency
  ) VALUES (
    v_order_id,'manual_eft',v_payment_reference,'pending',v_total_from_order,'ZAR'
  );

  UPDATE public.order_financial_ledger
  SET payment_provider='manual_eft',
      provider_payment_reference=v_payment_reference,
      payment_state='pending',
      updated_at=now()
  WHERE order_id=v_order_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The order financial ledger could not be updated for EFT payment.';
  END IF;

  UPDATE private.delivery_quotes
  SET consumed_at=clock_timestamp()
  WHERE id=v_quote.id AND consumed_at IS NULL;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Delivery quote has already been consumed.';
  END IF;

  RETURN jsonb_build_object(
    'order_id',v_order_id,
    'order_number',v_order_number,
    'tracking_token',v_token,
    'delivery_pin',v_pin,
    'status','pending_payment',
    'payment_method','eft_manual',
    'payment_reference',v_payment_reference,
    'quote_id',v_quote.id,
    'subtotal_cents',v_subtotal,
    'delivery_fee_cents',v_quote.delivery_fee_cents,
    'service_fee_cents',v_quote.service_fee_cents,
    'total_cents',v_total_from_order,
    'route_distance_meters',v_quote.route_distance_meters,
    'route_duration_seconds',v_quote.route_duration_seconds,
    'route_provider',v_quote.route_provider
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.get_active_delivery_pricing_policy() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.create_delivery_quote(jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_delivery_quote_for_checkout(uuid,uuid,uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.place_customer_order_eft_from_quote(uuid,uuid,uuid,text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.admin_set_delivery_pricing_policy(text,integer,integer,integer,integer,integer) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.admin_verify_store_pickup_location(uuid,text,numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_active_delivery_pricing_policy() TO service_role;
GRANT EXECUTE ON FUNCTION public.create_delivery_quote(jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.get_delivery_quote_for_checkout(uuid,uuid,uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.place_customer_order_eft_from_quote(uuid,uuid,uuid,text) TO service_role;
GRANT EXECUTE ON FUNCTION public.admin_set_delivery_pricing_policy(text,integer,integer,integer,integer,integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_verify_store_pickup_location(uuid,text,numeric) TO authenticated;

COMMENT ON TABLE private.delivery_pricing_policies IS
  'Versioned server-side delivery pricing policies. No active policy is seeded until commercial rates are approved.';
COMMENT ON TABLE private.delivery_quotes IS
  'Short-lived, single-use, server-issued road-distance delivery quotes. Private to trusted database functions.';
COMMENT ON COLUMN public.orders.delivery_quote_id IS
  'The single-use delivery quote consumed atomically when this EFT order was created.';
COMMENT ON COLUMN public.stores.pickup_location_verified_at IS
  'Only an administrator-verified pickup coordinate can be used to generate road-distance delivery quotes.';

COMMIT;
 THEN
    RAISE EXCEPTION 'Delivery quote fingerprints are invalid.';
  END IF;
  IF v_route_provider IS NULL OR length(v_route_provider) NOT BETWEEN 1 AND 64
     OR v_route_distance NOT BETWEEN 1 AND 1000000
     OR v_route_duration NOT BETWEEN 1 AND 86400 THEN
    RAISE EXCEPTION 'A valid road route is required to create a delivery quote.';
  END IF;
  IF v_issued_at < clock_timestamp()-interval '2 minutes'
     OR v_issued_at > clock_timestamp()+interval '1 minute'
     OR v_expires_at <= clock_timestamp()
     OR v_expires_at > v_issued_at+interval '15 minutes' THEN
    RAISE EXCEPTION 'The delivery quote issue or expiry time is invalid.';
  END IF;
  IF coalesce((v_destination->>'confirmed')::boolean,false) IS NOT TRUE
     OR nullif(v_destination->>'confirmed_at','') IS NULL
     OR (v_destination->>'confirmed_at')::timestamptz > clock_timestamp()
     OR (v_destination->>'confirmed_at')::timestamptz < clock_timestamp()-interval '30 minutes' THEN
    RAISE EXCEPTION 'The customer must confirm the delivery address and map pin before quoting.';
  END IF;

  v_latitude := (v_destination->>'latitude')::numeric;
  v_longitude := (v_destination->>'longitude')::numeric;
  IF v_latitude NOT BETWEEN -90 AND 90 OR v_longitude NOT BETWEEN -180 AND 180
     OR length(trim(coalesce(v_destination->>'recipient_name',''))) NOT BETWEEN 2 AND 120
     OR length(trim(coalesce(v_destination->>'phone',''))) NOT BETWEEN 7 AND 30
     OR length(trim(coalesce(v_destination->>'address_line',''))) NOT BETWEEN 5 AND 300 THEN
    RAISE EXCEPTION 'The confirmed delivery address is incomplete or invalid.';
  END IF;
  IF nullif(v_destination->>'delivery_area_fee_id','') IS NOT NULL
     AND (v_destination->>'delivery_area_fee_id')::uuid IS DISTINCT FROM v_area_id THEN
    RAISE EXCEPTION 'The selected delivery area does not match the destination.';
  END IF;

  SELECT * INTO v_store
  FROM public.stores s
  JOIN public.merchants m ON m.id=s.merchant_id AND m.verification_status='approved'
  WHERE s.id=v_store_id
  FOR SHARE OF s;
  IF NOT FOUND OR NOT v_store.is_published OR NOT v_store.is_open
     OR v_store.publication_review_status <> 'approved' THEN
    RAISE EXCEPTION 'This food business is not currently accepting orders.';
  END IF;
  IF v_store.latitude IS NULL OR v_store.longitude IS NULL
     OR v_store.pickup_location_verified_at IS NULL
     OR v_store.pickup_location_verified_by IS NULL THEN
    RAISE EXCEPTION 'This food business pickup location has not been verified by Dash Express.';
  END IF;

  SELECT * INTO v_area
  FROM public.delivery_area_fees
  WHERE id=v_area_id AND is_active=true;
  IF NOT FOUND OR NOT public.store_can_deliver_to_area(v_store_id,v_area.area_name) THEN
    RAISE EXCEPTION 'This food business cannot deliver to the selected area.';
  END IF;
  IF public.delivery_area_distance_km(
       v_store.latitude,v_store.longitude,v_latitude,v_longitude
     ) > v_store.delivery_radius_km THEN
    RAISE EXCEPTION 'The confirmed delivery address is outside this food business delivery radius.';
  END IF;

  SELECT * INTO v_policy
  FROM private.delivery_pricing_policies
  WHERE version=v_policy_version AND is_active=true
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The delivery pricing policy has changed. Request a new quote.';
  END IF;

  FOR v_item IN SELECT value FROM jsonb_array_elements(v_basket)
  LOOP
    v_product_id := (v_item->>'product_id')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    v_unit_price := (v_item->>'unit_price_cents')::integer;
    IF v_product_id = ANY(v_product_ids) THEN
      RAISE EXCEPTION 'The basket contains a duplicated menu item.';
    END IF;
    v_product_ids := array_append(v_product_ids,v_product_id);
    IF v_qty NOT BETWEEN 1 AND 20 THEN
      RAISE EXCEPTION 'Each item quantity must be between 1 and 20.';
    END IF;
    SELECT * INTO v_product FROM public.products WHERE id=v_product_id;
    IF NOT FOUND OR v_product.store_id <> v_store_id OR NOT v_product.is_available
       OR v_product.price_cents <> v_unit_price
       OR (v_product.stock_quantity IS NOT NULL AND v_product.stock_quantity < v_qty) THEN
      RAISE EXCEPTION 'A menu item price, availability or stock has changed. Refresh the basket.';
    END IF;
    v_subtotal := v_subtotal + (v_product.price_cents::bigint*v_qty);
  END LOOP;

  v_billable_distance :=
    ((v_route_distance::bigint + v_policy.billing_increment_meters - 1)
      / v_policy.billing_increment_meters) * v_policy.billing_increment_meters;
  v_distance_fee := ceil(
    (v_billable_distance::numeric * v_policy.per_km_rate_cents::numeric) / 1000
  )::bigint;
  v_delivery_fee := greatest(
    v_policy.minimum_delivery_fee_cents::bigint,
    v_policy.base_delivery_fee_cents::bigint + v_distance_fee
  );
  IF v_policy.maximum_delivery_fee_cents IS NOT NULL THEN
    v_delivery_fee := least(v_delivery_fee,v_policy.maximum_delivery_fee_cents::bigint);
  END IF;
  v_service_fee := 1000;
  v_total := v_subtotal + v_delivery_fee + v_service_fee;

  IF v_subtotal > 2147483647 OR v_delivery_fee > 2147483647 OR v_total > 2147483647
     OR (p_quote->>'subtotal_cents')::bigint IS DISTINCT FROM v_subtotal
     OR (p_quote->>'delivery_fee_cents')::bigint IS DISTINCT FROM v_delivery_fee
     OR (p_quote->>'service_fee_cents')::integer IS DISTINCT FROM v_service_fee
     OR (p_quote->>'total_cents')::bigint IS DISTINCT FROM v_total THEN
    RAISE EXCEPTION 'The submitted quote does not match the active server-side pricing policy.';
  END IF;

  v_pickup_snapshot := jsonb_build_object(
    'latitude',v_store.latitude,
    'longitude',v_store.longitude,
    'verifiedAt',v_store.pickup_location_verified_at,
    'verifiedBy',v_store.pickup_location_verified_by,
    'verificationSource',v_store.pickup_location_verification_source,
    'accuracyMeters',v_store.pickup_location_accuracy_meters,
    'locationVersion',v_store.pickup_location_version
  );

  INSERT INTO private.delivery_quotes(
    id,actor_user_id,guest_session_id,store_id,delivery_area_fee_id,
    pickup_location_version,pickup_snapshot,destination_snapshot,basket_snapshot,
    basket_fingerprint,destination_fingerprint,pricing_policy_version,route_provider,
    route_distance_meters,route_duration_seconds,subtotal_cents,delivery_fee_cents,
    service_fee_cents,total_cents,issued_at,expires_at
  ) VALUES (
    v_quote_id,v_actor_user_id,v_guest_session_id,v_store_id,v_area_id,
    v_store.pickup_location_version,v_pickup_snapshot,v_destination,v_basket,
    v_basket_fingerprint,v_destination_fingerprint,v_policy.version,v_route_provider,
    v_route_distance,v_route_duration,v_subtotal::integer,v_delivery_fee::integer,
    v_service_fee,v_total::integer,v_issued_at,v_expires_at
  );

  RETURN jsonb_build_object(
    'quoteId',v_quote_id,
    'storeId',v_store_id,
    'deliveryAreaFeeId',v_area_id,
    'pricingPolicyVersion',v_policy.version,
    'issuedAt',v_issued_at,
    'expiresAt',v_expires_at,
    'routeProvider',v_route_provider,
    'routeDistanceMeters',v_route_distance,
    'routeDurationSeconds',v_route_duration,
    'subtotalCents',v_subtotal,
    'deliveryFeeCents',v_delivery_fee,
    'serviceFeeCents',v_service_fee,
    'totalCents',v_total,
    'pickupSnapshot',v_pickup_snapshot,
    'destinationSnapshot',v_destination
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_delivery_quote_for_checkout(
  p_quote_id uuid,
  p_actor_user_id uuid,
  p_guest_session_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE
  v_quote private.delivery_quotes%ROWTYPE;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='Service role required.';
  END IF;
  IF (p_actor_user_id IS NOT NULL) = (p_guest_session_id IS NOT NULL) THEN
    RAISE EXCEPTION 'A quote lookup requires exactly one customer or guest session.';
  END IF;

  SELECT * INTO v_quote
  FROM private.delivery_quotes
  WHERE id=p_quote_id
    AND actor_user_id IS NOT DISTINCT FROM p_actor_user_id
    AND guest_session_id IS NOT DISTINCT FROM p_guest_session_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Delivery quote not found for this checkout session.';
  END IF;
  IF v_quote.consumed_at IS NOT NULL THEN
    RAISE EXCEPTION 'Delivery quote has already been used.';
  END IF;
  IF v_quote.expires_at <= clock_timestamp() THEN
    RAISE EXCEPTION 'Delivery quote has expired. Request a new quote.';
  END IF;

  RETURN jsonb_build_object(
    'quoteId',v_quote.id,
    'storeId',v_quote.store_id,
    'deliveryAreaFeeId',v_quote.delivery_area_fee_id,
    'actorUserId',v_quote.actor_user_id,
    'guestSessionId',v_quote.guest_session_id,
    'basketFingerprint',v_quote.basket_fingerprint,
    'destinationFingerprint',v_quote.destination_fingerprint,
    'pricingPolicyVersion',v_quote.pricing_policy_version,
    'issuedAt',v_quote.issued_at,
    'expiresAt',v_quote.expires_at,
    'consumedAt',v_quote.consumed_at,
    'basketSnapshot',v_quote.basket_snapshot,
    'destinationSnapshot',v_quote.destination_snapshot,
    'pickupSnapshot',v_quote.pickup_snapshot,
    'quote',jsonb_build_object(
      'routeProvider',v_quote.route_provider,
      'routeDistanceMeters',v_quote.route_distance_meters,
      'routeDurationSeconds',v_quote.route_duration_seconds,
      'subtotalCents',v_quote.subtotal_cents,
      'deliveryFeeCents',v_quote.delivery_fee_cents,
      'serviceFeeCents',v_quote.service_fee_cents,
      'totalCents',v_quote.total_cents
    )
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.place_customer_order_eft_from_quote(
  p_quote_id uuid,
  p_actor_user_id uuid,
  p_guest_session_id uuid,
  p_customer_note text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'private', 'extensions', 'pg_temp'
AS $function$
DECLARE
  v_quote private.delivery_quotes%ROWTYPE;
  v_store public.stores%ROWTYPE;
  v_area public.delivery_area_fees%ROWTYPE;
  v_policy private.delivery_pricing_policies%ROWTYPE;
  v_product public.products%ROWTYPE;
  v_item jsonb;
  v_line jsonb;
  v_lines jsonb := '[]'::jsonb;
  v_destination jsonb;
  v_quote_snapshot jsonb;
  v_qty integer;
  v_product_id uuid;
  v_unit_price integer;
  v_subtotal bigint := 0;
  v_delivery_fee integer;
  v_service_fee integer;
  v_total integer;
  v_billable_distance bigint;
  v_distance_fee bigint;
  v_expected_delivery_fee bigint;
  v_address_id uuid;
  v_order_id uuid;
  v_order_number bigint;
  v_token uuid := gen_random_uuid();
  v_random bytea := extensions.gen_random_bytes(4);
  v_pin text := lpad(mod(
    get_byte(v_random,0)::bigint*16777216 + get_byte(v_random,1)::bigint*65536 +
    get_byte(v_random,2)::bigint*256 + get_byte(v_random,3)::bigint,1000000
  )::text,6,'0');
  v_pin_hash text;
  v_store_service_area_id uuid;
  v_name text;
  v_phone text;
  v_email text;
  v_address_line text;
  v_area_name text;
  v_latitude numeric;
  v_longitude numeric;
  v_instructions text;
  v_total_from_order integer;
  v_payment_reference text;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='Service role required.';
  END IF;
  IF (p_actor_user_id IS NOT NULL) = (p_guest_session_id IS NOT NULL) THEN
    RAISE EXCEPTION 'A checkout requires exactly one customer or guest session.';
  END IF;

  SELECT * INTO v_quote
  FROM private.delivery_quotes
  WHERE id=p_quote_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Delivery quote was not found.';
  END IF;
  IF v_quote.consumed_at IS NOT NULL THEN
    RAISE EXCEPTION 'Delivery quote has already been consumed.';
  END IF;
  IF v_quote.expires_at <= clock_timestamp() THEN
    RAISE EXCEPTION 'Delivery quote has expired. Request a new quote.';
  END IF;
  IF v_quote.actor_user_id IS DISTINCT FROM p_actor_user_id
     OR v_quote.guest_session_id IS DISTINCT FROM p_guest_session_id THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='Delivery quote does not belong to this checkout session.';
  END IF;
  IF p_actor_user_id IS NOT NULL AND
     (NOT private.is_customer_account(p_actor_user_id)
      OR NOT EXISTS (SELECT 1 FROM public.users u WHERE u.id=p_actor_user_id AND u.is_active=true)) THEN
    RAISE EXCEPTION 'An active customer account is required to place this order.';
  END IF;
  IF public.get_public_eft_bank_details() IS NULL THEN
    RAISE EXCEPTION 'EFT bank details have not been configured yet. Please try again later or contact Dash Express.';
  END IF;

  SELECT * INTO v_policy
  FROM private.delivery_pricing_policies
  WHERE version=v_quote.pricing_policy_version AND is_active=true
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The delivery pricing policy changed. Request a new quote.';
  END IF;

  SELECT s.* INTO v_store
  FROM public.stores s
  JOIN public.merchants m ON m.id=s.merchant_id AND m.verification_status='approved'
  WHERE s.id=v_quote.store_id
  FOR UPDATE OF s;
  IF NOT FOUND OR NOT v_store.is_published OR NOT v_store.is_open
     OR v_store.publication_review_status <> 'approved' THEN
    RAISE EXCEPTION 'This food business is no longer accepting orders.';
  END IF;
  IF v_store.pickup_location_verified_at IS NULL
     OR v_store.pickup_location_verified_by IS NULL
     OR v_store.latitude IS NULL OR v_store.longitude IS NULL
     OR v_store.pickup_location_version <> v_quote.pickup_location_version
     OR (v_quote.pickup_snapshot->>'latitude')::numeric IS DISTINCT FROM v_store.latitude
     OR (v_quote.pickup_snapshot->>'longitude')::numeric IS DISTINCT FROM v_store.longitude THEN
    RAISE EXCEPTION 'The store pickup location changed or is no longer verified. Request a new quote.';
  END IF;

  SELECT * INTO v_area
  FROM public.delivery_area_fees
  WHERE id=v_quote.delivery_area_fee_id AND is_active=true;
  IF NOT FOUND OR NOT public.store_can_deliver_to_area(v_store.id,v_area.area_name) THEN
    RAISE EXCEPTION 'This food business can no longer deliver to the selected area.';
  END IF;
  SELECT ssa.id INTO v_store_service_area_id
  FROM public.store_service_areas ssa
  WHERE ssa.store_id=v_store.id
    AND ssa.delivery_area_fee_id=v_area.id
    AND ssa.status='active'
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'This food business does not deliver to the selected area.';
  END IF;

  v_destination := v_quote.destination_snapshot;
  v_name := trim(coalesce(v_destination->>'recipient_name',''));
  v_phone := trim(coalesce(v_destination->>'phone',''));
  v_email := nullif(trim(coalesce(v_destination->>'email','')),'');
  v_address_line := trim(coalesce(v_destination->>'address_line',''));
  v_area_name := v_area.area_name;
  v_latitude := (v_destination->>'latitude')::numeric;
  v_longitude := (v_destination->>'longitude')::numeric;
  v_instructions := nullif(trim(coalesce(v_destination->>'delivery_instructions','')),'');
  IF coalesce((v_destination->>'confirmed')::boolean,false) IS NOT TRUE
     OR length(v_name) NOT BETWEEN 2 AND 120
     OR length(v_phone) NOT BETWEEN 7 AND 30
     OR length(v_address_line) NOT BETWEEN 5 AND 300
     OR v_latitude NOT BETWEEN -90 AND 90
     OR v_longitude NOT BETWEEN -180 AND 180 THEN
    RAISE EXCEPTION 'The confirmed delivery address is incomplete or invalid.';
  END IF;
  IF public.delivery_area_distance_km(
       v_store.latitude,v_store.longitude,v_latitude,v_longitude
     ) > v_store.delivery_radius_km THEN
    RAISE EXCEPTION 'The delivery address is outside this food business delivery radius.';
  END IF;

  v_billable_distance :=
    ((v_quote.route_distance_meters::bigint + v_policy.billing_increment_meters - 1)
      / v_policy.billing_increment_meters) * v_policy.billing_increment_meters;
  v_distance_fee := ceil(
    (v_billable_distance::numeric * v_policy.per_km_rate_cents::numeric) / 1000
  )::bigint;
  v_expected_delivery_fee := greatest(
    v_policy.minimum_delivery_fee_cents::bigint,
    v_policy.base_delivery_fee_cents::bigint + v_distance_fee
  );
  IF v_policy.maximum_delivery_fee_cents IS NOT NULL THEN
    v_expected_delivery_fee := least(v_expected_delivery_fee,v_policy.maximum_delivery_fee_cents::bigint);
  END IF;
  IF v_expected_delivery_fee <> v_quote.delivery_fee_cents
     OR v_quote.service_fee_cents <> 1000
     OR v_quote.total_cents <> v_quote.subtotal_cents+v_quote.delivery_fee_cents+1000 THEN
    RAISE EXCEPTION 'The stored delivery quote no longer matches its pricing policy.';
  END IF;

  FOR v_item IN SELECT value FROM jsonb_array_elements(v_quote.basket_snapshot)
  LOOP
    v_product_id := (v_item->>'product_id')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    v_unit_price := (v_item->>'unit_price_cents')::integer;
    IF v_qty NOT BETWEEN 1 AND 20 THEN
      RAISE EXCEPTION 'Each item quantity must be between 1 and 20.';
    END IF;
    SELECT * INTO v_product
    FROM public.products p
    WHERE p.id=v_product_id
    FOR UPDATE;
    IF NOT FOUND OR v_product.store_id <> v_store.id OR NOT v_product.is_available
       OR v_product.price_cents <> v_unit_price THEN
      RAISE EXCEPTION 'A menu item price or availability has changed. Request a new quote.';
    END IF;
    IF v_product.stock_quantity IS NOT NULL AND v_product.stock_quantity < v_qty THEN
      RAISE EXCEPTION 'There is not enough stock for %.',v_product.name;
    END IF;
    v_subtotal := v_subtotal + (v_product.price_cents::bigint*v_qty);
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'product_id',v_product.id,
      'name',v_product.name,
      'price_cents',v_product.price_cents,
      'quantity',v_qty,
      'line_total_cents',v_product.price_cents*v_qty,
      'selected_options',coalesce(v_item->'selected_options','[]'::jsonb)
    ));
  END LOOP;
  IF v_subtotal <> v_quote.subtotal_cents OR v_subtotal > 2147483647 THEN
    RAISE EXCEPTION 'The basket subtotal changed. Request a new quote.';
  END IF;

  v_pin_hash := extensions.crypt(v_pin,extensions.gen_salt('bf',10));
  INSERT INTO public.customer_addresses(
    user_id,label,recipient_name,phone,address_line,suburb,city,province,postal_code,
    delivery_instructions,latitude,longitude
  ) VALUES (
    p_actor_user_id,
    coalesce(nullif(v_destination->>'label',''),'Delivery'),
    v_name,v_phone,v_address_line,
    nullif(v_destination->>'suburb',''),
    nullif(v_destination->>'city',''),
    nullif(v_destination->>'province',''),
    nullif(v_destination->>'postal_code',''),
    v_instructions,v_latitude,v_longitude
  ) RETURNING id INTO v_address_id;

  v_quote_snapshot := jsonb_build_object(
    'quoteId',v_quote.id,
    'issuedAt',v_quote.issued_at,
    'expiresAt',v_quote.expires_at,
    'pricingPolicyVersion',v_quote.pricing_policy_version,
    'routeProvider',v_quote.route_provider,
    'routeDistanceMeters',v_quote.route_distance_meters,
    'routeDurationSeconds',v_quote.route_duration_seconds,
    'subtotalCents',v_quote.subtotal_cents,
    'deliveryFeeCents',v_quote.delivery_fee_cents,
    'serviceFeeCents',v_quote.service_fee_cents,
    'totalCents',v_quote.total_cents,
    'basketFingerprint',v_quote.basket_fingerprint,
    'destinationFingerprint',v_quote.destination_fingerprint
  );

  INSERT INTO public.orders(
    customer_id,store_id,address_id,status,currency,subtotal_cents,delivery_fee_cents,
    service_fee_cents,total_cents,customer_note,guest_name,guest_phone,guest_email,
    guest_access_token,delivery_area,delivery_instructions,delivery_pin_hash,delivery_pin,
    delivery_quote_id,delivery_area_fee_id,delivery_distance_meters,delivery_duration_seconds,
    delivery_route_provider,delivery_pricing_policy_version,pickup_location_version,
    pickup_location_snapshot,delivery_address_snapshot,delivery_quote_snapshot
  ) VALUES (
    p_actor_user_id,v_store.id,v_address_id,'placed','ZAR',v_subtotal::integer,
    v_quote.delivery_fee_cents,0,v_subtotal::integer+v_quote.delivery_fee_cents,
    nullif(trim(coalesce(p_customer_note,'')),''),
    v_name,v_phone,v_email,v_token,v_area_name,v_instructions,v_pin_hash,v_pin,
    v_quote.id,v_quote.delivery_area_fee_id,v_quote.route_distance_meters,
    v_quote.route_duration_seconds,v_quote.route_provider,v_quote.pricing_policy_version,
    v_quote.pickup_location_version,v_quote.pickup_snapshot,v_quote.destination_snapshot,
    v_quote_snapshot
  ) RETURNING id,order_number INTO v_order_id,v_order_number;

  SELECT total_cents INTO v_total_from_order
  FROM public.orders WHERE id=v_order_id;
  IF v_total_from_order IS DISTINCT FROM v_quote.total_cents THEN
    RAISE EXCEPTION 'The final order total does not match the confirmed delivery quote.';
  END IF;

  FOR v_line IN SELECT value FROM jsonb_array_elements(v_lines)
  LOOP
    INSERT INTO public.order_items(
      order_id,product_id,product_name_snapshot,unit_price_cents,quantity,
      selected_options,line_total_cents
    ) VALUES (
      v_order_id,(v_line->>'product_id')::uuid,v_line->>'name',
      (v_line->>'price_cents')::integer,(v_line->>'quantity')::integer,
      coalesce(v_line->'selected_options','[]'::jsonb),
      (v_line->>'line_total_cents')::integer
    );
    UPDATE public.products
    SET stock_quantity=stock_quantity-(v_line->>'quantity')::integer
    WHERE id=(v_line->>'product_id')::uuid AND stock_quantity IS NOT NULL;
  END LOOP;

  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  VALUES(v_order_id,p_actor_user_id,NULL,'placed','Customer placed the order using a confirmed road-distance quote.');

  UPDATE public.orders
  SET payment_method='eft_manual',status='pending_payment',updated_at=now()
  WHERE id=v_order_id AND status='placed';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Could not place the order into EFT payment review.';
  END IF;

  UPDATE public.order_events
  SET to_status='pending_payment',
      note='Order submitted. Awaiting EFT payment and administrator verification.'
  WHERE order_id=v_order_id AND from_status IS NULL AND to_status='placed';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Could not update the initial order timeline event.';
  END IF;

  v_payment_reference := 'DASH-'||v_order_number::text;
  INSERT INTO public.payments(
    order_id,provider,provider_reference,status,amount_cents,currency
  ) VALUES (
    v_order_id,'manual_eft',v_payment_reference,'pending',v_total_from_order,'ZAR'
  );

  UPDATE public.order_financial_ledger
  SET payment_provider='manual_eft',
      provider_payment_reference=v_payment_reference,
      payment_state='pending',
      updated_at=now()
  WHERE order_id=v_order_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The order financial ledger could not be updated for EFT payment.';
  END IF;

  UPDATE private.delivery_quotes
  SET consumed_at=clock_timestamp()
  WHERE id=v_quote.id AND consumed_at IS NULL;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Delivery quote has already been consumed.';
  END IF;

  RETURN jsonb_build_object(
    'order_id',v_order_id,
    'order_number',v_order_number,
    'tracking_token',v_token,
    'delivery_pin',v_pin,
    'status','pending_payment',
    'payment_method','eft_manual',
    'payment_reference',v_payment_reference,
    'quote_id',v_quote.id,
    'subtotal_cents',v_subtotal,
    'delivery_fee_cents',v_quote.delivery_fee_cents,
    'service_fee_cents',v_quote.service_fee_cents,
    'total_cents',v_total_from_order,
    'route_distance_meters',v_quote.route_distance_meters,
    'route_duration_seconds',v_quote.route_duration_seconds,
    'route_provider',v_quote.route_provider
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.get_active_delivery_pricing_policy() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.create_delivery_quote(jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_delivery_quote_for_checkout(uuid,uuid,uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.place_customer_order_eft_from_quote(uuid,uuid,uuid,text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.admin_set_delivery_pricing_policy(text,integer,integer,integer,integer,integer) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.admin_verify_store_pickup_location(uuid,text,numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_active_delivery_pricing_policy() TO service_role;
GRANT EXECUTE ON FUNCTION public.create_delivery_quote(jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.get_delivery_quote_for_checkout(uuid,uuid,uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.place_customer_order_eft_from_quote(uuid,uuid,uuid,text) TO service_role;
GRANT EXECUTE ON FUNCTION public.admin_set_delivery_pricing_policy(text,integer,integer,integer,integer,integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_verify_store_pickup_location(uuid,text,numeric) TO authenticated;

COMMENT ON TABLE private.delivery_pricing_policies IS
  'Versioned server-side delivery pricing policies. No active policy is seeded until commercial rates are approved.';
COMMENT ON TABLE private.delivery_quotes IS
  'Short-lived, single-use, server-issued road-distance delivery quotes. Private to trusted database functions.';
COMMENT ON COLUMN public.orders.delivery_quote_id IS
  'The single-use delivery quote consumed atomically when this EFT order was created.';
COMMENT ON COLUMN public.stores.pickup_location_verified_at IS
  'Only an administrator-verified pickup coordinate can be used to generate road-distance delivery quotes.';

COMMIT;

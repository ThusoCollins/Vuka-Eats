-- Trusted server read APIs for distance delivery quotes.
-- This migration is local-first and is not approved for production deployment yet.

BEGIN;

CREATE OR REPLACE FUNCTION private.enforce_delivery_quote_pickup_version()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, private, pg_temp
AS $function$
DECLARE
  v_location_version integer;
BEGIN
  SELECT location_version
  INTO v_location_version
  FROM private.verified_store_locations
  WHERE store_id=NEW.store_id
    AND is_active=true
  FOR SHARE;

  IF NOT FOUND
     OR nullif(NEW.pickup_snapshot->>'locationVersion','') IS NULL
     OR (NEW.pickup_snapshot->>'locationVersion')::integer IS DISTINCT FROM v_location_version THEN
    RAISE EXCEPTION 'The verified pickup location changed. Request a new delivery quote.';
  END IF;

  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION private.enforce_delivery_quote_pickup_version()
  FROM PUBLIC, anon, authenticated, service_role;

CREATE TRIGGER trg_enforce_delivery_quote_pickup_version
BEFORE INSERT OR UPDATE OF consumed_at, order_id
ON private.delivery_quotes
FOR EACH ROW
EXECUTE FUNCTION private.enforce_delivery_quote_pickup_version();

CREATE OR REPLACE FUNCTION public.get_active_delivery_pricing_policy()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, private, pg_temp
AS $function$
DECLARE
  v_policy private.delivery_pricing_policies%ROWTYPE;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='Service role required.';
  END IF;

  SELECT * INTO v_policy
  FROM private.delivery_pricing_policies
  WHERE is_active=true
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  RETURN jsonb_build_object(
    'version',v_policy.version,
    'baseFeeCents',v_policy.base_fee_cents,
    'perKmRateCents',v_policy.per_km_rate_cents,
    'minimumFeeCents',v_policy.minimum_fee_cents,
    'maximumFeeCents',v_policy.maximum_fee_cents,
    'billingIncrementMeters',v_policy.billing_increment_meters,
    'serviceFeeCents',v_policy.service_fee_cents,
    'activatedAt',v_policy.activated_at
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_verified_store_location(p_store_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, private, pg_temp
AS $function$
DECLARE
  v_location private.verified_store_locations%ROWTYPE;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='Service role required.';
  END IF;
  IF p_store_id IS NULL THEN
    RAISE EXCEPTION 'A store identifier is required.';
  END IF;

  SELECT * INTO v_location
  FROM private.verified_store_locations
  WHERE store_id=p_store_id AND is_active=true;

  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  RETURN jsonb_build_object(
    'storeId',v_location.store_id,
    'latitude',v_location.latitude,
    'longitude',v_location.longitude,
    'addressSnapshot',v_location.address_snapshot,
    'verificationReference',v_location.verification_reference,
    'verifiedBy',v_location.verified_by,
    'verifiedAt',v_location.verified_at,
    'locationVersion',v_location.location_version,
    'verificationSource',v_location.verification_source,
    'accuracyMeters',v_location.accuracy_meters
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_distance_delivery_quote(
  p_quote_id uuid,
  p_owner_user_id uuid,
  p_guest_checkout_session_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, private, pg_temp
AS $function$
DECLARE
  v_quote private.delivery_quotes%ROWTYPE;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='Service role required.';
  END IF;
  IF p_quote_id IS NULL
     OR ((p_owner_user_id IS NOT NULL)::integer + (p_guest_checkout_session_id IS NOT NULL)::integer) <> 1 THEN
    RAISE EXCEPTION 'A quote identifier and exactly one checkout owner are required.';
  END IF;

  SELECT * INTO v_quote
  FROM private.delivery_quotes
  WHERE id=p_quote_id
    AND owner_user_id IS NOT DISTINCT FROM p_owner_user_id
    AND guest_checkout_session_id IS NOT DISTINCT FROM p_guest_checkout_session_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='DASH_DELIVERY_QUOTE_NOT_FOUND';
  END IF;

  RETURN jsonb_build_object(
    'quoteId',v_quote.id,
    'storeId',v_quote.store_id,
    'deliveryArea',v_quote.delivery_area,
    'ownerUserId',v_quote.owner_user_id,
    'guestCheckoutSessionId',v_quote.guest_checkout_session_id,
    'destinationFingerprint',v_quote.destination_fingerprint,
    'basketFingerprint',v_quote.basket_fingerprint,
    'pricingPolicyVersion',v_quote.pricing_policy_version,
    'issuedAt',v_quote.issued_at,
    'expiresAt',v_quote.expires_at,
    'consumedAt',v_quote.consumed_at,
    'orderId',v_quote.order_id,
    'destinationSnapshot',v_quote.destination_snapshot,
    'pickupSnapshot',v_quote.pickup_snapshot,
    'basketSnapshot',v_quote.basket_snapshot,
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

REVOKE ALL ON FUNCTION public.get_active_delivery_pricing_policy()
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_verified_store_location(uuid)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_distance_delivery_quote(uuid,uuid,uuid)
  FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.get_active_delivery_pricing_policy() TO service_role;
GRANT EXECUTE ON FUNCTION public.get_verified_store_location(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.get_distance_delivery_quote(uuid,uuid,uuid) TO service_role;

COMMENT ON FUNCTION public.get_active_delivery_pricing_policy() IS
  'Server-only read API for the active versioned road-distance pricing policy.';
COMMENT ON FUNCTION public.get_verified_store_location(uuid) IS
  'Server-only read API for an administrator-verified store pickup location.';
COMMENT ON FUNCTION public.get_distance_delivery_quote(uuid,uuid,uuid) IS
  'Server-only read API for a quote owned by exactly one customer or guest checkout session.';

COMMIT;

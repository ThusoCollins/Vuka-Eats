-- Administrator-only read API for distance checkout configuration.
BEGIN;

CREATE OR REPLACE FUNCTION public.admin_get_distance_checkout_configuration()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, private, pg_temp
AS $function$
DECLARE
  v_result jsonb;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='Administrator access required.';
  END IF;

  SELECT jsonb_build_object(
    'pricingPolicy', (
      SELECT jsonb_build_object(
        'version', p.version,
        'baseFeeCents', p.base_fee_cents,
        'perKmRateCents', p.per_km_rate_cents,
        'minimumFeeCents', p.minimum_fee_cents,
        'maximumFeeCents', p.maximum_fee_cents,
        'billingIncrementMeters', p.billing_increment_meters,
        'serviceFeeCents', p.service_fee_cents,
        'activatedAt', p.activated_at
      )
      FROM private.delivery_pricing_policies p
      WHERE p.is_active = true
      LIMIT 1
    ),
    'stores', COALESCE((
      SELECT jsonb_agg(
        jsonb_build_object(
          'id', s.id,
          'name', s.name,
          'legacyLatitude', s.latitude,
          'legacyLongitude', s.longitude,
          'deliveryRadiusKm', s.delivery_radius_km,
          'isPublished', s.is_published,
          'isOpen', s.is_open,
          'publicationReviewStatus', s.publication_review_status,
          'merchantVerificationStatus', m.verification_status,
          'verifiedLocation', CASE
            WHEN v.store_id IS NULL THEN NULL
            ELSE jsonb_build_object(
              'latitude', v.latitude,
              'longitude', v.longitude,
              'address', v.address_snapshot,
              'verificationReference', v.verification_reference,
              'verifiedAt', v.verified_at,
              'locationVersion', v.location_version,
              'isActive', v.is_active
            )
          END
        )
        ORDER BY s.name
      )
      FROM public.stores s
      JOIN public.merchants m ON m.id = s.merchant_id
      LEFT JOIN private.verified_store_locations v ON v.store_id = s.id
    ), '[]'::jsonb)
  ) INTO v_result;

  RETURN v_result;
END;
$function$;

REVOKE ALL ON FUNCTION public.admin_get_distance_checkout_configuration()
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_get_distance_checkout_configuration()
  TO authenticated;

COMMENT ON FUNCTION public.admin_get_distance_checkout_configuration() IS
  'Returns distance-checkout pricing and pickup verification state to authenticated administrators only.';

COMMIT;

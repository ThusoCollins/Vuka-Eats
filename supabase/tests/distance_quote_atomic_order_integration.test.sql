BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SELECT plan(31);

CREATE TEMP TABLE quote_test_state (
  admin_user_id uuid NOT NULL,
  merchant_owner_user_id uuid NOT NULL,
  merchant_id uuid NOT NULL,
  store_id uuid NOT NULL,
  area_id uuid NOT NULL,
  product_id uuid NOT NULL,
  guest_session_id uuid,
  wrong_session_id uuid,
  quote_id uuid,
  stale_quote_id uuid,
  expired_quote_id uuid,
  policy_change_quote_id uuid,
  order_result jsonb,
  retry_result jsonb
) ON COMMIT DROP;

INSERT INTO pg_temp.quote_test_state(
  admin_user_id,merchant_owner_user_id,merchant_id,store_id,area_id,product_id
) VALUES (
  gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),
  gen_random_uuid(),gen_random_uuid()
);

INSERT INTO auth.users(
  id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at
)
SELECT admin_user_id,'authenticated','authenticated','quote-test-admin@invalid.test',
  now(),'{"provider":"email","providers":["email"]}'::jsonb,
  '{"full_name":"Quote Test Administrator"}'::jsonb,now(),now()
FROM pg_temp.quote_test_state;

INSERT INTO auth.users(
  id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at
)
SELECT merchant_owner_user_id,'authenticated','authenticated','quote-test-merchant@invalid.test',
  now(),'{"provider":"email","providers":["email"]}'::jsonb,
  '{"full_name":"Quote Test Merchant"}'::jsonb,now(),now()
FROM pg_temp.quote_test_state;

UPDATE public.users SET role='admin',is_active=true
WHERE id=(SELECT admin_user_id FROM pg_temp.quote_test_state);
UPDATE public.users SET role='merchant_owner',is_active=true
WHERE id=(SELECT merchant_owner_user_id FROM pg_temp.quote_test_state);

INSERT INTO public.merchants(id,owner_user_id,legal_name,trading_name,verification_status,merchant_type)
SELECT merchant_id,merchant_owner_user_id,'Quote Test Foods (Pty) Ltd','Quote Test Foods','approved','restaurant'
FROM pg_temp.quote_test_state;

INSERT INTO public.stores(
  id,merchant_id,name,slug,category,address,latitude,longitude,
  is_open,is_published,publication_review_status,publication_reviewed_by,
  publication_reviewed_at,delivery_radius_km
)
SELECT store_id,merchant_id,'Quote Test Store','quote-test-store','restaurant',
  'Test pickup address, Tshino',-23.0000000,30.0000000,true,true,'approved',admin_user_id,now(),10
FROM pg_temp.quote_test_state;

INSERT INTO public.delivery_area_fees(
  id,area_name,fee_cents,is_active,centre_latitude,centre_longitude,updated_by
)
SELECT area_id,'Quote Test Area',2500,true,-23.0000000,30.0000000,admin_user_id
FROM pg_temp.quote_test_state;

SELECT set_config('request.jwt.claim.sub',(SELECT admin_user_id::text FROM pg_temp.quote_test_state),true);
SELECT set_config('request.jwt.claim.role','authenticated',true);

INSERT INTO public.store_service_areas(
  store_id,delivery_area_fee_id,status,is_primary,requested_by,reviewed_by,reviewed_at
)
SELECT store_id,area_id,'active',true,merchant_owner_user_id,admin_user_id,now()
FROM pg_temp.quote_test_state;

INSERT INTO public.products(id,store_id,name,price_cents,is_available,stock_quantity)
SELECT product_id,store_id,'Quote Test Meal',2500,true,5
FROM pg_temp.quote_test_state;

INSERT INTO public.platform_financial_settings(singleton,service_fee_basis_points,driver_earning_cents,updated_by)
SELECT true,0,2000,admin_user_id FROM pg_temp.quote_test_state
ON CONFLICT (singleton) DO UPDATE SET
  service_fee_basis_points=EXCLUDED.service_fee_basis_points,
  driver_earning_cents=EXCLUDED.driver_earning_cents,
  updated_by=EXCLUDED.updated_by;

INSERT INTO public.eft_bank_settings(
  singleton,account_holder,bank_name,account_number,account_type,branch_code,
  payment_instructions,is_configured,updated_by
)
SELECT true,'Dash Express Test','Test Bank','0000000000','Cheque','000000',
  'Use the order number as reference.',true,admin_user_id
FROM pg_temp.quote_test_state
ON CONFLICT (singleton) DO UPDATE SET
  account_holder=EXCLUDED.account_holder,
  bank_name=EXCLUDED.bank_name,
  account_number=EXCLUDED.account_number,
  account_type=EXCLUDED.account_type,
  branch_code=EXCLUDED.branch_code,
  payment_instructions=EXCLUDED.payment_instructions,
  is_configured=EXCLUDED.is_configured,
  updated_by=EXCLUDED.updated_by;

SELECT set_config('request.jwt.claim.sub',(SELECT admin_user_id::text FROM pg_temp.quote_test_state),true);
SELECT set_config('request.jwt.claim.role','authenticated',true);

SELECT lives_ok(
  format(
    'SELECT public.admin_set_verified_store_location(%L::uuid,-23.0000000,30.0000000,%L,%L)',
    (SELECT store_id::text FROM pg_temp.quote_test_state),
    'Verified test pickup address, Tshino',
    'synthetic-test-site-verification'
  ),
  'an administrator can register a verified pickup location'
);

SELECT is(
  (SELECT location_version FROM private.verified_store_locations
   WHERE store_id=(SELECT store_id FROM pg_temp.quote_test_state)),
  1,
  'the first verified pickup location receives version one'
);

SELECT lives_ok(
  $$SELECT public.admin_set_delivery_pricing_policy('quote-test-v1',2500,100,0,NULL,1000)$$,
  'an administrator can activate a versioned test delivery pricing policy'
);

SELECT is(
  (SELECT count(*)::int FROM private.delivery_pricing_policies WHERE is_active),
  1,
  'exactly one delivery pricing policy is active'
);

SELECT set_config('request.jwt.claim.role','service_role',true);

SELECT is(
  public.get_verified_store_location(
    (SELECT store_id FROM pg_temp.quote_test_state)
  )->>'locationVersion',
  '1',
  'the server-only pickup location API returns fields present in the persisted schema'
);

UPDATE pg_temp.quote_test_state
SET guest_session_id=public.create_guest_checkout_session(
  encode(extensions.digest('quote-test-guest-capability','sha256'),'hex')
);

CREATE FUNCTION pg_temp.persist_test_quote(
  p_quantity integer,
  p_subtotal_cents integer,
  p_basket_fingerprint text
)
RETURNS uuid
LANGUAGE plpgsql
AS $function$
DECLARE
  v_state pg_temp.quote_test_state%ROWTYPE;
  v_pickup jsonb;
  v_destination jsonb;
  v_basket jsonb;
  v_quote_id uuid := gen_random_uuid();
BEGIN
  SELECT * INTO v_state FROM pg_temp.quote_test_state LIMIT 1;
  SELECT jsonb_build_object(
    'latitude',latitude,
    'longitude',longitude,
    'verifiedAt',verified_at,
    'locationVersion',location_version
  ) INTO v_pickup
  FROM private.verified_store_locations
  WHERE store_id=v_state.store_id AND is_active=true;

  v_destination := jsonb_build_object(
    'addressLine','12 Test Street',
    'latitude',-23.0100000,
    'longitude',30.0100000,
    'confirmedAt',clock_timestamp(),
    'suburb','Tshino',
    'city','Thohoyandou',
    'province','Limpopo',
    'postalCode','0950'
  );
  v_basket := jsonb_build_array(jsonb_build_object(
    'productId',v_state.product_id,
    'productName','Quote Test Meal',
    'unitPriceCents',2500,
    'quantity',p_quantity,
    'selectedOptions','[]'::jsonb
  ));

  PERFORM public.persist_distance_delivery_quote(jsonb_build_object(
    'quoteId',v_quote_id,
    'ownerUserId',NULL,
    'guestCheckoutSessionId',v_state.guest_session_id,
    'storeId',v_state.store_id,
    'deliveryArea','Quote Test Area',
    'destinationSnapshot',v_destination,
    'pickupSnapshot',v_pickup,
    'basketSnapshot',v_basket,
    'destinationFingerprint',repeat('a',64),
    'basketFingerprint',p_basket_fingerprint,
    'pricingPolicyVersion','quote-test-v1',
    'routeProvider','osrm-compatible',
    'routeDistanceMeters',2300,
    'routeDurationSeconds',420,
    'subtotalCents',p_subtotal_cents,
    'deliveryFeeCents',2800,
    'serviceFeeCents',1000,
    'totalCents',p_subtotal_cents+3800,
    'issuedAt',now(),
    'expiresAt',now()+interval '5 minutes'
  ));
  RETURN v_quote_id;
END;
$function$;

SELECT lives_ok(
  $$UPDATE pg_temp.quote_test_state SET quote_id=pg_temp.persist_test_quote(2,5000,repeat('b',64))$$,
  'the trusted server can persist a short-lived road-distance quote'
);

SELECT is(
  (SELECT count(*)::int FROM private.delivery_quotes
   WHERE id=(SELECT quote_id FROM pg_temp.quote_test_state)),
  1,
  'the server quote is stored privately'
);

SELECT lives_ok(
  $$UPDATE pg_temp.quote_test_state
    SET order_result=public.place_distance_priced_eft_order(
      quote_id,NULL,guest_session_id,'Quote Test Recipient','0712345678',
      'guest.quote.test@invalid.test','Leave at the gate','Atomic quote integration test'
    )$$,
  'the trusted transaction places an EFT order from the persisted quote'
);

SELECT is(
  (SELECT order_result->>'status' FROM pg_temp.quote_test_state),
  'pending_payment',
  'distance-priced EFT order enters the existing pending-payment state'
);

SELECT is(
  (SELECT (order_result->>'total_cents')::integer FROM pg_temp.quote_test_state),
  8800,
  'order total includes R50 food, R28 road-distance delivery and the fixed R10 service fee'
);

SELECT is(
  (SELECT count(*)::int FROM public.payments
   WHERE order_id=(SELECT (order_result->>'order_id')::uuid FROM pg_temp.quote_test_state)
     AND provider='manual_eft' AND status='pending' AND amount_cents=8800),
  1,
  'one pending EFT payment is created for the exact order total'
);

SELECT is(
  (SELECT count(*)::int
   FROM private.payment_attempts a
   JOIN public.payments p ON p.id=a.payment_id
   WHERE p.order_id=(SELECT (order_result->>'order_id')::uuid FROM pg_temp.quote_test_state)
     AND a.payment_method='manual_eft'
     AND a.provider='manual_eft'
     AND a.status='pending'
     AND a.amount_cents=8800
     AND a.currency='ZAR'),
  1,
  'the existing manual EFT payment is bridged into one provider-neutral payment attempt'
);

SELECT is(
  (SELECT delivery_margin_cents FROM public.order_financial_ledger
   WHERE order_id=(SELECT (order_result->>'order_id')::uuid FROM pg_temp.quote_test_state)),
  800,
  'financial ledger snapshots the R28 delivery fee less R20 driver earnings'
);

SELECT is(
  (SELECT total_cents FROM public.orders
   WHERE id=(SELECT (order_result->>'order_id')::uuid FROM pg_temp.quote_test_state)),
  8800,
  'the persisted order total remains R88 after financial triggers run'
);

SELECT is(
  (SELECT line_total_cents FROM public.order_items
   WHERE order_id=(SELECT (order_result->>'order_id')::uuid FROM pg_temp.quote_test_state)),
  5000,
  'the order stores the exact server-priced basket line total'
);

SELECT is(
  (SELECT stock_quantity FROM public.products
   WHERE id=(SELECT product_id FROM pg_temp.quote_test_state)),
  3,
  'stock is decremented once after the order is created'
);

SELECT is(
  (SELECT route_distance_meters FROM private.order_delivery_snapshots
   WHERE order_id=(SELECT (order_result->>'order_id')::uuid FROM pg_temp.quote_test_state)),
  2300,
  'the immutable order snapshot preserves routed distance'
);

SELECT is(
  (SELECT route_duration_seconds FROM private.order_delivery_snapshots
   WHERE order_id=(SELECT (order_result->>'order_id')::uuid FROM pg_temp.quote_test_state)),
  420,
  'the immutable order snapshot preserves routed duration'
);

SELECT is(
  (SELECT count(*)::int FROM public.order_events
   WHERE order_id=(SELECT (order_result->>'order_id')::uuid FROM pg_temp.quote_test_state)
     AND to_status='pending_payment'),
  1,
  'the existing customer order timeline records pending EFT payment'
);

SELECT is(
  (SELECT count(*)::int FROM private.delivery_quotes
   WHERE id=(SELECT quote_id FROM pg_temp.quote_test_state)
     AND consumed_at IS NOT NULL
     AND order_id=(SELECT (order_result->>'order_id')::uuid FROM pg_temp.quote_test_state)),
  1,
  'the quote is consumed and linked to the order in the same transaction'
);

SELECT lives_ok(
  $$UPDATE pg_temp.quote_test_state
    SET retry_result=public.place_distance_priced_eft_order(
      quote_id,NULL,guest_session_id,'Quote Test Recipient','0712345678',
      'guest.quote.test@invalid.test','Leave at the gate','Retry after network timeout'
    )$$,
  'retrying a consumed quote returns the original order idempotently'
);

SELECT is(
  (SELECT retry_result->>'order_id' FROM pg_temp.quote_test_state),
  (SELECT order_result->>'order_id' FROM pg_temp.quote_test_state),
  'an idempotent retry cannot create a second order'
);

SELECT is(
  (SELECT stock_quantity FROM public.products
   WHERE id=(SELECT product_id FROM pg_temp.quote_test_state)),
  3,
  'an idempotent retry does not decrement stock twice'
);

UPDATE pg_temp.quote_test_state
SET stale_quote_id=pg_temp.persist_test_quote(1,2500,repeat('c',64));

UPDATE public.products SET price_cents=2600
WHERE id=(SELECT product_id FROM pg_temp.quote_test_state);

SELECT throws_ok(
  format(
    'SELECT public.place_distance_priced_eft_order(%L::uuid,NULL,%L::uuid,%L,%L,%L,%L,%L)',
    (SELECT stale_quote_id::text FROM pg_temp.quote_test_state),
    (SELECT guest_session_id::text FROM pg_temp.quote_test_state),
    'Quote Test Recipient','0712345678','guest.quote.test@invalid.test',
    'Leave at the gate','Stale-price test'
  ),
  'P0001',
  'A menu item price or availability changed. Request a new quote.',
  'a changed menu price aborts order placement'
);

SELECT is(
  (SELECT count(*)::int FROM public.orders),
  1,
  'a stale-price failure creates no additional order'
);

SELECT is(
  (SELECT stock_quantity FROM public.products
   WHERE id=(SELECT product_id FROM pg_temp.quote_test_state)),
  3,
  'a stale-price failure does not reserve or decrement stock'
);

UPDATE public.products SET price_cents=2500
WHERE id=(SELECT product_id FROM pg_temp.quote_test_state);

UPDATE pg_temp.quote_test_state
SET wrong_session_id=public.create_guest_checkout_session(
  encode(extensions.digest('quote-test-wrong-capability','sha256'),'hex')
);

SELECT throws_ok(
  format(
    'SELECT public.place_distance_priced_eft_order(%L::uuid,NULL,%L::uuid,%L,%L,%L,%L,%L)',
    (SELECT stale_quote_id::text FROM pg_temp.quote_test_state),
    (SELECT wrong_session_id::text FROM pg_temp.quote_test_state),
    'Quote Test Recipient','0712345678','guest.quote.test@invalid.test',
    'Leave at the gate','Wrong-session test'
  ),
  'P0001',
  'The delivery quote belongs to a different checkout session.',
  'a quote cannot be consumed by a different guest checkout capability'
);

UPDATE pg_temp.quote_test_state
SET expired_quote_id=pg_temp.persist_test_quote(1,2500,repeat('d',64));

UPDATE private.delivery_quotes
SET issued_at=clock_timestamp()-interval '10 minutes',
    expires_at=clock_timestamp()-interval '1 minute'
WHERE id=(SELECT expired_quote_id FROM pg_temp.quote_test_state);

SELECT throws_ok(
  format(
    'SELECT public.place_distance_priced_eft_order(%L::uuid,NULL,%L::uuid,%L,%L,%L,%L,%L)',
    (SELECT expired_quote_id::text FROM pg_temp.quote_test_state),
    (SELECT guest_session_id::text FROM pg_temp.quote_test_state),
    'Quote Test Recipient','0712345678','guest.quote.test@invalid.test',
    'Leave at the gate','Expired-quote test'
  ),
  'P0001',
  'The delivery quote has expired or is no longer usable. Request a new quote.',
  'an expired quote cannot be used to create an order'
);

UPDATE pg_temp.quote_test_state
SET policy_change_quote_id=pg_temp.persist_test_quote(1,2500,repeat('e',64));

SELECT set_config('request.jwt.claim.sub',(SELECT admin_user_id::text FROM pg_temp.quote_test_state),true);
SELECT set_config('request.jwt.claim.role','authenticated',true);

SELECT lives_ok(
  $$SELECT public.admin_set_delivery_pricing_policy('quote-test-v2',2600,100,0,NULL,1000)$$,
  'an administrator can publish a new pricing policy version'
);

SELECT set_config('request.jwt.claim.role','service_role',true);

SELECT throws_ok(
  format(
    'SELECT public.place_distance_priced_eft_order(%L::uuid,NULL,%L::uuid,%L,%L,%L,%L,%L)',
    (SELECT policy_change_quote_id::text FROM pg_temp.quote_test_state),
    (SELECT guest_session_id::text FROM pg_temp.quote_test_state),
    'Quote Test Recipient','0712345678','guest.quote.test@invalid.test',
    'Leave at the gate','Stale-policy test'
  ),
  'P0001',
  'The delivery pricing policy changed. Request a new quote.',
  'a quote issued under an inactive pricing policy cannot be consumed'
);

SELECT is(
  (SELECT count(*)::int FROM public.orders),
  1,
  'stale-session, expired and stale-policy attempts create no additional orders'
);

SELECT * FROM finish();
ROLLBACK;

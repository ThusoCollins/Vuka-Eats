-- Synthetic local-only marketplace fixtures. Never use production customer or merchant data.
BEGIN;

INSERT INTO auth.users(
  id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at
) VALUES
(
  '10000000-0000-4000-8000-000000000001','authenticated','authenticated',
  'local-admin@dash-express.invalid',now(),
  '{"provider":"email","providers":["email"]}'::jsonb,
  '{"full_name":"Local Test Administrator"}'::jsonb,now(),now()
),
(
  '10000000-0000-4000-8000-000000000002','authenticated','authenticated',
  'local-merchant@dash-express.invalid',now(),
  '{"provider":"email","providers":["email"]}'::jsonb,
  '{"full_name":"Local Test Merchant"}'::jsonb,now(),now()
)
ON CONFLICT (id) DO NOTHING;

UPDATE public.users
SET role='admin',is_active=true
WHERE id='10000000-0000-4000-8000-000000000001';

UPDATE public.users
SET role='merchant_owner',is_active=true
WHERE id='10000000-0000-4000-8000-000000000002';

INSERT INTO public.merchants(
  id,owner_user_id,legal_name,trading_name,verification_status,merchant_type
) VALUES (
  '20000000-0000-4000-8000-000000000001',
  '10000000-0000-4000-8000-000000000002',
  'Dash Express Local Test Foods (Pty) Ltd',
  'Dash Express Test Kitchen',
  'approved',
  'restaurant'
)
ON CONFLICT (id) DO UPDATE SET
  owner_user_id=EXCLUDED.owner_user_id,
  legal_name=EXCLUDED.legal_name,
  trading_name=EXCLUDED.trading_name,
  verification_status=EXCLUDED.verification_status,
  merchant_type=EXCLUDED.merchant_type;

INSERT INTO public.stores(
  id,merchant_id,name,slug,category,address,latitude,longitude,
  is_open,is_published,publication_review_status,publication_reviewed_by,
  publication_reviewed_at,delivery_radius_km
) VALUES (
  '30000000-0000-4000-8000-000000000001',
  '20000000-0000-4000-8000-000000000001',
  'Dash Express Test Kitchen',
  'dash-express-test-kitchen',
  'restaurant',
  'Synthetic local pickup point, Tshino test area',
  -23.0000000,30.0000000,
  true,true,'approved',
  '10000000-0000-4000-8000-000000000001',
  now(),10
)
ON CONFLICT (id) DO UPDATE SET
  merchant_id=EXCLUDED.merchant_id,
  name=EXCLUDED.name,
  slug=EXCLUDED.slug,
  category=EXCLUDED.category,
  address=EXCLUDED.address,
  latitude=EXCLUDED.latitude,
  longitude=EXCLUDED.longitude,
  is_open=EXCLUDED.is_open,
  is_published=EXCLUDED.is_published,
  publication_review_status=EXCLUDED.publication_review_status,
  publication_reviewed_by=EXCLUDED.publication_reviewed_by,
  publication_reviewed_at=EXCLUDED.publication_reviewed_at,
  delivery_radius_km=EXCLUDED.delivery_radius_km;

INSERT INTO public.delivery_area_fees(
  id,area_name,fee_cents,is_active,centre_latitude,centre_longitude,updated_by
) VALUES (
  '40000000-0000-4000-8000-000000000001',
  'Local Test Area',2500,true,-23.0000000,30.0000000,
  '10000000-0000-4000-8000-000000000001'
)
ON CONFLICT (id) DO UPDATE SET
  area_name=EXCLUDED.area_name,
  fee_cents=EXCLUDED.fee_cents,
  is_active=EXCLUDED.is_active,
  centre_latitude=EXCLUDED.centre_latitude,
  centre_longitude=EXCLUDED.centre_longitude,
  updated_by=EXCLUDED.updated_by;

SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',true);
SELECT set_config('request.jwt.claim.role','authenticated',true);

DELETE FROM public.store_service_areas
WHERE store_id='30000000-0000-4000-8000-000000000001'
  AND delivery_area_fee_id='40000000-0000-4000-8000-000000000001';

INSERT INTO public.store_service_areas(
  store_id,delivery_area_fee_id,status,is_primary,requested_by,reviewed_by,reviewed_at
) VALUES (
  '30000000-0000-4000-8000-000000000001',
  '40000000-0000-4000-8000-000000000001',
  'active',true,
  '10000000-0000-4000-8000-000000000002',
  '10000000-0000-4000-8000-000000000001',
  now()
);

INSERT INTO public.products(
  id,store_id,name,price_cents,is_available,stock_quantity
) VALUES (
  '50000000-0000-4000-8000-000000000001',
  '30000000-0000-4000-8000-000000000001',
  'Local Test Meal',2500,true,100
)
ON CONFLICT (id) DO UPDATE SET
  store_id=EXCLUDED.store_id,
  name=EXCLUDED.name,
  price_cents=EXCLUDED.price_cents,
  is_available=EXCLUDED.is_available,
  stock_quantity=EXCLUDED.stock_quantity;

INSERT INTO public.platform_financial_settings(
  singleton,service_fee_basis_points,driver_earning_cents,updated_by
) VALUES (
  true,0,2000,'10000000-0000-4000-8000-000000000001'
)
ON CONFLICT (singleton) DO UPDATE SET
  service_fee_basis_points=EXCLUDED.service_fee_basis_points,
  driver_earning_cents=EXCLUDED.driver_earning_cents,
  updated_by=EXCLUDED.updated_by;

INSERT INTO public.eft_bank_settings(
  singleton,account_holder,bank_name,account_number,account_type,branch_code,
  payment_instructions,is_configured,updated_by
) VALUES (
  true,'Dash Express Local Test','Local Test Bank','0000000000','Cheque','000000',
  'Local-only synthetic bank details. Do not transfer money.',
  true,'10000000-0000-4000-8000-000000000001'
)
ON CONFLICT (singleton) DO UPDATE SET
  account_holder=EXCLUDED.account_holder,
  bank_name=EXCLUDED.bank_name,
  account_number=EXCLUDED.account_number,
  account_type=EXCLUDED.account_type,
  branch_code=EXCLUDED.branch_code,
  payment_instructions=EXCLUDED.payment_instructions,
  is_configured=EXCLUDED.is_configured,
  updated_by=EXCLUDED.updated_by;

SELECT public.admin_set_verified_store_location(
  '30000000-0000-4000-8000-000000000001',
  -23.0000000,
  30.0000000,
  'Synthetic local test kitchen pickup location',
  'local-only-synthetic-seed'
);

DO $seed$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM private.delivery_pricing_policies WHERE version='local-test-v1'
  ) THEN
    PERFORM public.admin_set_delivery_pricing_policy(
      'local-test-v1',2500,100,0,NULL,1000
    );
  ELSE
    UPDATE private.delivery_pricing_policies SET is_active=false WHERE is_active=true;
    UPDATE private.delivery_pricing_policies
    SET is_active=true,activated_at=now()
    WHERE version='local-test-v1';
  END IF;
END;
$seed$;

COMMIT;

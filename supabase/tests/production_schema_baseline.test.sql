BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SELECT plan(40);

SELECT is((SELECT count(*)::int FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='public' AND c.relkind='r'), 38, 'production baseline creates all 38 public tables');
SELECT ok((SELECT count(*)::int FROM pg_constraint c JOIN pg_class r ON r.oid=c.conrelid JOIN pg_namespace n ON n.oid=r.relnamespace WHERE n.nspname IN ('public','private')) >= 204, 'production baseline restores at least 204 application constraints');
SELECT ok((SELECT count(*)::int FROM pg_index i JOIN pg_class r ON r.oid=i.indrelid JOIN pg_namespace n ON n.oid=r.relnamespace WHERE n.nspname IN ('public','private')) >= 91, 'production baseline restores at least 91 application indexes');
SELECT ok((SELECT count(*)::int FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN ('public','private') AND p.prokind IN ('f','p')) >= 94, 'production baseline restores at least 94 application functions');
SELECT ok((SELECT count(*)::int FROM pg_trigger t JOIN pg_class r ON r.oid=t.tgrelid JOIN pg_namespace n ON n.oid=r.relnamespace WHERE n.nspname IN ('public','private') AND NOT t.tgisinternal) >= 14, 'production baseline restores at least 14 application triggers');
SELECT is((SELECT count(*)::int FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='public' AND c.relkind IN ('r','p') AND c.relrowsecurity), 38, 'row-level security is enabled on all application tables');
SELECT is((SELECT count(*)::int FROM pg_policy p JOIN pg_class c ON c.oid=p.polrelid JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='public'), 67, 'all 67 public RLS policies are restored');
SELECT is((SELECT count(*)::int FROM pg_policy p JOIN pg_class c ON c.oid=p.polrelid JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='storage'), 6, 'all 6 Storage object policies are restored');
SELECT is((SELECT count(*)::int FROM pg_type t JOIN pg_namespace n ON n.oid=t.typnamespace WHERE n.nspname='public' AND t.typtype='e'), 3, 'all three application enums are restored');
SELECT is((SELECT count(*)::int FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='public' AND c.relkind='S'), 1, 'the order number sequence is restored');
SELECT is((SELECT count(*)::int FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='auth' AND c.relname='users' AND t.tgname='on_auth_user_created' AND NOT t.tgisinternal), 1, 'the custom Auth user-creation trigger is restored');
SELECT is((SELECT count(*)::int FROM storage.buckets WHERE id IN ('driver-documents','merchant-product-images')), 2, 'both application Storage buckets are configured');
SELECT is((SELECT count(*)::int FROM storage.buckets WHERE id='driver-documents' AND public=false AND file_size_limit=10485760 AND allowed_mime_types=ARRAY['application/pdf','image/jpeg','image/png']::text[]), 1, 'driver documents bucket retains private access and its production limits');
SELECT is((SELECT count(*)::int FROM storage.buckets WHERE id='merchant-product-images' AND public=true AND file_size_limit=5242880 AND allowed_mime_types=ARRAY['image/jpeg','image/png','image/webp']::text[]), 1, 'merchant product images bucket retains public-read and its production limits');

SELECT is((SELECT count(*)::int FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN ('public','private') AND p.prokind IN ('f','p') AND p.proacl IS NOT NULL AND NOT EXISTS (SELECT 1 FROM aclexplode(p.proacl) a WHERE a.grantee=0 AND a.privilege_type='EXECUTE')), 86, 'production function ACL revocations from PUBLIC are preserved');
SELECT ok(NOT has_function_privilege('anon', 'private.is_admin()', 'EXECUTE'), 'private authorization helpers are not executable by anon');

SELECT ok(has_function_privilege('anon', 'public.get_customer_order_status(uuid)', 'EXECUTE'), 'guest order tracking RPC remains callable by anon');
SELECT ok(NOT EXISTS (
  SELECT 1
  FROM pg_proc p
  CROSS JOIN LATERAL aclexplode(p.proacl) a
  LEFT JOIN pg_roles r ON r.oid=a.grantee
  WHERE p.oid='public.admin_list_staff_accounts()'::regprocedure
    AND a.privilege_type='EXECUTE'
    AND (a.grantee=0 OR r.rolname='anon')
), 'administrator RPC has no direct anon or PUBLIC EXECUTE grant');
SELECT ok(NOT has_function_privilege('anon', 'public.admin_list_staff_accounts()', 'EXECUTE'), 'administrator RPC is not executable by anon');

SELECT ok(has_function_privilege('anon', 'public.enforce_order_delivery_radius()', 'EXECUTE'), 'legacy trigger-only function retains its observed PUBLIC execute ACL');

CREATE TABLE public.__baseline_acl_probe(id integer);
CREATE FUNCTION public.__baseline_function_acl_probe() RETURNS integer LANGUAGE sql AS 'SELECT 1';
SELECT ok(NOT has_table_privilege('anon', 'public.__baseline_acl_probe', 'SELECT'), 'new public tables do not inherit broad local SELECT grants');
SELECT ok(has_table_privilege('anon', 'public.__baseline_acl_probe', 'TRUNCATE'), 'new public tables retain the production TRUNCATE default ACL');
SELECT ok(NOT has_function_privilege('anon', 'public.__baseline_function_acl_probe()', 'EXECUTE'), 'new public functions default to owner-only execution');
SELECT ok(NOT pg_has_role('anon', 'authenticated', 'MEMBER'), 'anon is not a member of authenticated');
SELECT ok(NOT pg_has_role('anon', 'service_role', 'MEMBER'), 'anon is not a member of service_role');
DROP FUNCTION public.__baseline_function_acl_probe();
DROP TABLE public.__baseline_acl_probe;

SELECT ok((SELECT relrowsecurity FROM pg_class WHERE oid='private.delivery_pricing_policies'::regclass), 'delivery pricing policy table has RLS enabled');
SELECT ok((SELECT relrowsecurity FROM pg_class WHERE oid='private.delivery_quotes'::regclass), 'delivery quotes table has RLS enabled');
SELECT ok((SELECT relrowsecurity FROM pg_class WHERE oid='private.store_pickup_location_verification_events'::regclass), 'pickup verification audit table has RLS enabled');
SELECT ok(EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='orders' AND column_name='delivery_quote_id'), 'orders persist the consumed quote identifier');
SELECT ok(EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='orders' AND column_name='delivery_distance_meters'), 'orders persist routed distance');
SELECT ok(EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='orders' AND column_name='delivery_address_snapshot'), 'orders persist an immutable delivery address snapshot');
SELECT ok(EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='stores' AND column_name='pickup_location_verified_at'), 'store pickup locations require explicit verification metadata');
SELECT ok(has_function_privilege('service_role','public.get_active_delivery_pricing_policy()','EXECUTE'), 'service role can read the active delivery pricing policy');
SELECT ok(NOT has_function_privilege('anon','public.get_active_delivery_pricing_policy()','EXECUTE'), 'anonymous clients cannot read private delivery pricing policy');
SELECT ok(has_function_privilege('service_role','public.create_delivery_quote(jsonb)','EXECUTE'), 'service role can create server-validated delivery quotes');
SELECT ok(NOT has_function_privilege('anon','public.create_delivery_quote(jsonb)','EXECUTE'), 'anonymous clients cannot create delivery quotes directly');
SELECT ok(has_function_privilege('service_role','public.place_customer_order_eft_from_quote(uuid,uuid,uuid,text)','EXECUTE'), 'service role can consume a delivery quote and place an EFT order');
SELECT ok(NOT has_function_privilege('anon','public.place_customer_order_eft_from_quote(uuid,uuid,uuid,text)','EXECUTE'), 'anonymous clients cannot bypass the trusted checkout function');
SELECT ok(NOT has_function_privilege('authenticated','public.place_customer_order_eft_from_quote(uuid,uuid,uuid,text)','EXECUTE'), 'authenticated clients must use the trusted checkout function');
SELECT ok(has_function_privilege('authenticated','public.admin_set_delivery_pricing_policy(text,integer,integer,integer,integer,integer)','EXECUTE'), 'authenticated role can reach the administrator pricing policy RPC');
SELECT ok(NOT has_function_privilege('anon','public.admin_set_delivery_pricing_policy(text,integer,integer,integer,integer,integer)','EXECUTE'), 'anonymous clients cannot configure delivery pricing');
SELECT ok(has_function_privilege('authenticated','public.admin_verify_store_pickup_location(uuid,text,numeric)','EXECUTE'), 'authenticated role can reach the administrator pickup verification RPC');
SELECT ok(NOT has_function_privilege('anon','public.admin_verify_store_pickup_location(uuid,text,numeric)','EXECUTE'), 'anonymous clients cannot verify store pickup locations');
SELECT is((SELECT count(*)::int FROM private.delivery_pricing_policies WHERE is_active), 0, 'no unapproved commercial delivery pricing policy is activated');
SELECT is((SELECT count(*)::int FROM private.delivery_quotes), 0, 'no production delivery quote data is copied into local development');
SELECT is((SELECT count(*)::int FROM public.stores WHERE pickup_location_verified_at IS NOT NULL), 0, 'existing unverified store coordinates are not silently trusted');
SELECT ok(NOT has_table_privilege('anon','private.delivery_quotes','SELECT'), 'anonymous clients cannot read private delivery quote records');
SELECT ok(NOT has_table_privilege('authenticated','private.delivery_quotes','SELECT'), 'authenticated clients cannot read private delivery quote records');
SELECT ok(NOT has_table_privilege('service_role','private.delivery_quotes','SELECT'), 'Edge Functions use controlled RPCs rather than direct quote table access');
SELECT ok(NOT has_table_privilege('anon','private.delivery_pricing_policies','SELECT'), 'anonymous clients cannot read internal pricing policy records');

SELECT * FROM finish();
ROLLBACK;

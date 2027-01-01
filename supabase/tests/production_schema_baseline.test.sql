BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SELECT plan(25);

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

SELECT is((SELECT count(*)::int FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN ('public','private') AND p.prokind IN ('f','p') AND p.proacl IS NOT NULL AND NOT EXISTS (SELECT 1 FROM aclexplode(p.proacl) a WHERE a.grantee=0 AND a.privilege_type='EXECUTE')), 93, 'production function ACL revocations and seven new server/admin RPC ACLs are preserved');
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

SELECT * FROM finish();
ROLLBACK;

BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SELECT plan(16);

SELECT ok(to_regclass('private.delivery_pricing_policies') IS NOT NULL, 'server-owned pricing policy table exists');
SELECT ok(to_regclass('private.verified_store_locations') IS NOT NULL, 'verified pickup locations are stored separately from legacy store coordinates');
SELECT ok(to_regclass('private.guest_checkout_sessions') IS NOT NULL, 'guest checkout capabilities have a dedicated persistence table');
SELECT ok(to_regclass('private.delivery_quotes') IS NOT NULL, 'delivery quotes are persisted in the private schema');
SELECT ok(to_regclass('private.order_delivery_snapshots') IS NOT NULL, 'orders retain immutable delivery and pricing snapshots');
SELECT ok((SELECT relrowsecurity FROM pg_class WHERE oid='private.delivery_quotes'::regclass), 'delivery quote row-level security is enabled');
SELECT ok((SELECT relrowsecurity FROM pg_class WHERE oid='private.guest_checkout_sessions'::regclass), 'guest checkout row-level security is enabled');
SELECT ok(NOT has_table_privilege('anon','private.delivery_quotes','SELECT'), 'anon cannot read private delivery quotes');
SELECT ok(NOT has_table_privilege('authenticated','private.delivery_quotes','SELECT'), 'authenticated users cannot read private delivery quotes directly');
SELECT ok(NOT has_table_privilege('service_role','private.delivery_quotes','SELECT'), 'service role uses narrowly scoped RPCs rather than direct quote-table access');
SELECT ok(NOT has_function_privilege('anon','public.persist_distance_delivery_quote(jsonb)','EXECUTE'), 'anon cannot persist delivery quotes');
SELECT ok(NOT has_function_privilege('authenticated','public.persist_distance_delivery_quote(jsonb)','EXECUTE'), 'authenticated clients cannot persist delivery quotes');
SELECT ok(has_function_privilege('service_role','public.persist_distance_delivery_quote(jsonb)','EXECUTE'), 'trusted server can persist delivery quotes');
SELECT ok(NOT has_function_privilege('anon','public.place_distance_priced_eft_order(uuid,uuid,uuid,text,text,text,text,text)','EXECUTE'), 'anon cannot place distance-priced orders');
SELECT ok(has_function_privilege('service_role','public.place_distance_priced_eft_order(uuid,uuid,uuid,text,text,text,text,text)','EXECUTE'), 'trusted server can place distance-priced orders');
SELECT ok((SELECT count(*)=0 FROM private.delivery_pricing_policies WHERE is_active), 'no commercial distance pricing policy is activated without approved rates');

SELECT * FROM finish();
ROLLBACK;

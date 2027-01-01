BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SELECT plan(37);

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
SELECT ok((
  SELECT count(*)=0 OR (
    count(*)=1
    AND bool_and(
      version='local-test-v1'
      AND base_fee_cents=2500
      AND per_km_rate_cents=100
      AND service_fee_cents=1000
    )
  )
  FROM private.delivery_pricing_policies
  WHERE is_active
), 'only the explicitly configured synthetic local pricing policy may be active in isolated tests');

SELECT ok((SELECT relrowsecurity FROM pg_class WHERE oid='private.store_pickup_location_verification_events'::regclass), 'pickup verification audit records are protected by RLS');
SELECT ok(EXISTS (SELECT 1 FROM pg_index WHERE indexrelid='public.orders_delivery_quote_id_key'::regclass AND indisunique), 'an order can consume a delivery quote only once');
SELECT ok(position('NEW.delivery_quote_id IS NOT NULL' in pg_get_functiondef('public.enforce_order_delivery_radius()'::regprocedure)) > 0, 'distance-priced orders use the quote-aware trigger path instead of the legacy area-centre check');
SELECT ok(position('v_product_id=ANY(v_product_ids)' in pg_get_functiondef('public.place_distance_priced_eft_order(uuid,uuid,uuid,text,text,text,text,text)'::regprocedure)) > 0, 'atomic order placement rejects duplicate product IDs before stock reservation');
SELECT ok(position('v_quote.order_id IS NOT NULL' in pg_get_functiondef('public.place_distance_priced_eft_order(uuid,uuid,uuid,text,text,text,text,text)'::regprocedure)) > 0, 'retries of a consumed quote return the original order');
SELECT ok(has_function_privilege('authenticated','public.admin_set_verified_store_location(uuid,numeric,numeric,text,text)','EXECUTE'), 'authenticated administrators can use the verified pickup location RPC');
SELECT ok(NOT has_function_privilege('anon','public.admin_set_verified_store_location(uuid,numeric,numeric,text,text)','EXECUTE'), 'anonymous users cannot verify store pickup locations');
SELECT ok(has_function_privilege('authenticated','public.admin_revoke_verified_store_location(uuid,text)','EXECUTE'), 'authenticated administrators can revoke pickup verification');
SELECT ok(has_function_privilege('authenticated','public.admin_set_delivery_pricing_policy(text,integer,integer,integer,integer,integer)','EXECUTE'), 'authenticated administrators can configure a versioned pricing policy');
SELECT ok(NOT has_function_privilege('anon','public.admin_set_delivery_pricing_policy(text,integer,integer,integer,integer,integer)','EXECUTE'), 'anonymous users cannot configure delivery pricing');
SELECT ok(NOT EXISTS (
  SELECT 1
  FROM private.verified_store_locations v
  WHERE v.is_active
    AND NOT EXISTS (
      SELECT 1
      FROM private.store_pickup_location_verification_events e
      WHERE e.store_id=v.store_id
        AND e.event_type='verified'
        AND e.latitude=v.latitude
        AND e.longitude=v.longitude
        AND e.verification_reference=v.verification_reference
        AND e.location_version=v.location_version
    )
), 'every active pickup location has a matching administrator verification audit event; legacy store coordinates are not silently promoted');

SELECT ok((SELECT relrowsecurity FROM pg_class WHERE oid='private.delivery_pricing_policies'::regclass), 'pricing policy row-level security is enabled');
SELECT ok((SELECT relrowsecurity FROM pg_class WHERE oid='private.verified_store_locations'::regclass), 'verified pickup location row-level security is enabled');
SELECT ok(has_function_privilege('service_role','public.get_active_delivery_pricing_policy()','EXECUTE'), 'trusted server can read the active delivery pricing policy');
SELECT ok(NOT has_function_privilege('anon','public.get_active_delivery_pricing_policy()','EXECUTE'), 'anonymous clients cannot read the internal pricing policy');
SELECT ok(has_function_privilege('service_role','public.get_verified_store_location(uuid)','EXECUTE'), 'trusted server can read verified pickup coordinates');
SELECT ok(NOT has_function_privilege('anon','public.get_verified_store_location(uuid)','EXECUTE'), 'anonymous clients cannot read verified pickup coordinates');
SELECT ok(has_function_privilege('service_role','public.get_distance_delivery_quote(uuid,uuid,uuid)','EXECUTE'), 'trusted server can retrieve a quote for its checkout owner');
SELECT ok(NOT has_function_privilege('authenticated','public.get_distance_delivery_quote(uuid,uuid,uuid)','EXECUTE'), 'authenticated clients cannot retrieve private quote snapshots directly');
SELECT ok(EXISTS (
  SELECT 1 FROM pg_trigger
  WHERE tgrelid='private.delivery_quotes'::regclass
    AND tgname='trg_enforce_delivery_quote_pickup_version'
    AND NOT tgisinternal
), 'quote insertion and consumption enforce the verified pickup location version');
SELECT ok(NOT has_table_privilege('anon','private.verified_store_locations','SELECT'), 'anonymous clients cannot read verified pickup location records');

SELECT * FROM finish();
ROLLBACK;

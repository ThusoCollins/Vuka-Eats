BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SELECT plan(12);

SELECT ok(to_regclass('private.checkout_rate_limits') IS NOT NULL, 'checkout rate-limit counters are stored privately');
SELECT ok((SELECT relrowsecurity FROM pg_class WHERE oid='private.checkout_rate_limits'::regclass), 'checkout rate-limit row-level security is enabled');
SELECT ok(NOT has_table_privilege('anon','private.checkout_rate_limits','SELECT'), 'anonymous clients cannot read rate-limit counters');
SELECT ok(NOT has_table_privilege('authenticated','private.checkout_rate_limits','SELECT'), 'authenticated clients cannot read rate-limit counters');
SELECT ok(NOT has_table_privilege('service_role','private.checkout_rate_limits','SELECT'), 'service role uses the scoped rate-limit RPC rather than direct table access');
SELECT ok(has_function_privilege('service_role','public.consume_checkout_rate_limit(text,integer,integer)','EXECUTE'), 'trusted checkout server can consume a rate limit');
SELECT ok(NOT has_function_privilege('anon','public.consume_checkout_rate_limit(text,integer,integer)','EXECUTE'), 'anonymous clients cannot consume or manipulate rate limits');
SELECT ok(NOT has_function_privilege('authenticated','public.consume_checkout_rate_limit(text,integer,integer)','EXECUTE'), 'authenticated clients cannot consume or manipulate rate limits');

SELECT set_config('request.jwt.claim.role','service_role',true);
SELECT is(
  public.consume_checkout_rate_limit(repeat('a',64),2,60),
  true,
  'first request is allowed within the configured window'
);
SELECT is(
  public.consume_checkout_rate_limit(repeat('a',64),2,60),
  true,
  'request up to the configured limit is allowed'
);
SELECT is(
  public.consume_checkout_rate_limit(repeat('a',64),2,60),
  false,
  'request beyond the configured limit is rejected'
);

SELECT ok(lives_ok(
  $$SELECT public.consume_checkout_rate_limit(repeat('b',64),1,1)$$,
  'one-second rate-limit window can be consumed'
), 'rate-limit window accepts the initial request');

UPDATE private.checkout_rate_limits
SET window_started_at=clock_timestamp()-interval '2 seconds'
WHERE key_hash=repeat('b',64);

SELECT is(
  public.consume_checkout_rate_limit(repeat('b',64),1,1),
  true,
  'expired rate-limit window resets atomically'
);

SELECT * FROM finish();
ROLLBACK;

BEGIN;
SELECT plan(19);

SELECT has_table('private','payment_attempts','provider-neutral payment attempts are stored in the private schema');
SELECT has_table('private','payment_provider_events','provider webhook events have a dedicated inbox');
SELECT has_table('private','payment_refund_attempts','refund attempts are independently auditable');

SELECT has_column('private','payment_attempts','payment_method','attempt records distinguish customer payment methods');
SELECT has_column('private','payment_attempts','provider','attempt records identify the processing provider');
SELECT has_column('private','payment_attempts','idempotency_key','payment creation has an idempotency key');
SELECT has_column('private','payment_attempts','amount_cents','payment amount is persisted in integer cents');
SELECT has_column('private','payment_attempts','currency','payment currency is explicit');
SELECT has_column('private','payment_provider_events','provider_event_id','provider events have a stable deduplication key');
SELECT has_column('private','payment_provider_events','payload_sha256','webhook payloads are represented by a hash rather than retained raw');
SELECT has_column('private','payment_refund_attempts','payment_attempt_id','refund attempts reference the original payment attempt');

SELECT ok((SELECT relrowsecurity FROM pg_class WHERE oid='private.payment_attempts'::regclass), 'payment attempts have RLS enabled');
SELECT ok((SELECT relrowsecurity FROM pg_class WHERE oid='private.payment_provider_events'::regclass), 'provider event inbox has RLS enabled');
SELECT ok((SELECT relrowsecurity FROM pg_class WHERE oid='private.payment_refund_attempts'::regclass), 'refund attempts have RLS enabled');

SELECT ok(NOT has_table_privilege('anon','private.payment_attempts','SELECT'), 'anon cannot read payment attempts');
SELECT ok(NOT has_table_privilege('authenticated','private.payment_attempts','SELECT'), 'authenticated users cannot read payment attempts');
SELECT ok(NOT has_table_privilege('anon','private.payment_provider_events','INSERT'), 'anon cannot insert provider events');
SELECT ok(NOT has_table_privilege('authenticated','private.payment_refund_attempts','INSERT'), 'authenticated users cannot create refund attempts');
SELECT ok(has_table_privilege('service_role','private.payment_attempts','SELECT,INSERT,UPDATE'), 'trusted server role can manage payment attempts');

SELECT * FROM finish();
ROLLBACK;

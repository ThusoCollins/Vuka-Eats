-- Provider-independent payment attempt and webhook persistence.
-- Local development migration only until the production migration history is reconciled.
-- Never apply this migration to the active production project without a reviewed cutover plan.

BEGIN;

CREATE TABLE private.payment_attempts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id uuid NOT NULL REFERENCES public.orders(id) ON DELETE RESTRICT,
  payment_id uuid NOT NULL UNIQUE REFERENCES public.payments(id) ON DELETE RESTRICT,
  payment_method text NOT NULL CHECK (
    payment_method IN ('card','capitec_pay','instant_eft','manual_eft')
  ),
  provider text NOT NULL CHECK (length(btrim(provider)) BETWEEN 2 AND 80),
  provider_reference text,
  idempotency_key text NOT NULL UNIQUE CHECK (length(btrim(idempotency_key)) BETWEEN 16 AND 200),
  amount_cents integer NOT NULL CHECK (amount_cents > 0),
  currency character(3) NOT NULL DEFAULT 'ZAR' CHECK (currency ~ '^[A-Z]{3}$'),
  status text NOT NULL DEFAULT 'initiated' CHECK (
    status IN (
      'initiated','pending','authorized','captured','failed','cancelled',
      'expired','voided','partially_refunded','refunded','disputed'
    )
  ),
  provider_checkout_url text,
  provider_metadata jsonb NOT NULL DEFAULT '{}'::jsonb
    CHECK (jsonb_typeof(provider_metadata) = 'object'),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  completed_at timestamptz,
  CHECK (provider_checkout_url IS NULL OR provider_checkout_url ~ '^https://'),
  CHECK (
    (status IN ('captured','failed','cancelled','expired','voided','refunded')
      AND completed_at IS NOT NULL)
    OR status NOT IN ('captured','failed','cancelled','expired','voided','refunded')
  )
);

CREATE UNIQUE INDEX payment_attempts_provider_reference_unique
  ON private.payment_attempts(provider, provider_reference)
  WHERE provider_reference IS NOT NULL;

CREATE INDEX payment_attempts_order_created_idx
  ON private.payment_attempts(order_id, created_at DESC);

CREATE INDEX payment_attempts_status_created_idx
  ON private.payment_attempts(status, created_at)
  WHERE status IN ('initiated','pending','authorized','disputed');

CREATE TABLE private.payment_provider_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  payment_attempt_id uuid NOT NULL REFERENCES private.payment_attempts(id) ON DELETE RESTRICT,
  provider text NOT NULL CHECK (length(btrim(provider)) BETWEEN 2 AND 80),
  provider_event_id text NOT NULL CHECK (length(btrim(provider_event_id)) BETWEEN 1 AND 200),
  event_type text NOT NULL CHECK (length(btrim(event_type)) BETWEEN 1 AND 120),
  payload_sha256 text NOT NULL CHECK (payload_sha256 ~ '^[0-9a-f]{64}$'),
  normalized_event jsonb NOT NULL CHECK (jsonb_typeof(normalized_event) = 'object'),
  processing_status text NOT NULL DEFAULT 'received'
    CHECK (processing_status IN ('received','processed','ignored','failed')),
  failure_code text,
  received_at timestamptz NOT NULL DEFAULT now(),
  processed_at timestamptz,
  UNIQUE(provider, provider_event_id),
  CHECK (
    (processing_status = 'processed' AND processed_at IS NOT NULL)
    OR processing_status <> 'processed'
  )
);

CREATE INDEX payment_provider_events_attempt_received_idx
  ON private.payment_provider_events(payment_attempt_id, received_at DESC);

CREATE INDEX payment_provider_events_unprocessed_idx
  ON private.payment_provider_events(received_at)
  WHERE processing_status = 'received';

CREATE TABLE private.payment_refund_attempts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  payment_attempt_id uuid NOT NULL REFERENCES private.payment_attempts(id) ON DELETE RESTRICT,
  order_id uuid NOT NULL REFERENCES public.orders(id) ON DELETE RESTRICT,
  provider text NOT NULL CHECK (length(btrim(provider)) BETWEEN 2 AND 80),
  provider_reference text,
  idempotency_key text NOT NULL UNIQUE CHECK (length(btrim(idempotency_key)) BETWEEN 16 AND 200),
  amount_cents integer NOT NULL CHECK (amount_cents > 0),
  currency character(3) NOT NULL DEFAULT 'ZAR' CHECK (currency ~ '^[A-Z]{3}$'),
  status text NOT NULL DEFAULT 'initiated'
    CHECK (status IN ('initiated','pending','succeeded','failed','cancelled')),
  reason text NOT NULL CHECK (length(btrim(reason)) BETWEEN 3 AND 500),
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  completed_at timestamptz
);

CREATE UNIQUE INDEX payment_refund_attempts_provider_reference_unique
  ON private.payment_refund_attempts(provider, provider_reference)
  WHERE provider_reference IS NOT NULL;

CREATE INDEX payment_refund_attempts_payment_created_idx
  ON private.payment_refund_attempts(payment_attempt_id, created_at DESC);

GRANT USAGE ON SCHEMA private TO service_role;

ALTER TABLE private.payment_attempts ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.payment_provider_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.payment_refund_attempts ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE
  private.payment_attempts,
  private.payment_provider_events,
  private.payment_refund_attempts
FROM PUBLIC, anon, authenticated;

GRANT SELECT, INSERT, UPDATE ON TABLE
  private.payment_attempts,
  private.payment_provider_events,
  private.payment_refund_attempts
TO service_role;

COMMENT ON TABLE private.payment_attempts IS
  'Provider-neutral payment attempts. A single order can have multiple attempts; amount and currency are server-derived.';
COMMENT ON TABLE private.payment_provider_events IS
  'Deduplicated payment-provider webhook inbox. Stores only normalized fields and a payload hash, never raw webhook payloads or secrets.';
COMMENT ON TABLE private.payment_refund_attempts IS
  'Auditable refund requests linked to the original provider payment attempt.';

COMMIT;

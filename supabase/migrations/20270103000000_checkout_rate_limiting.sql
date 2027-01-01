-- Atomic database-backed throttling for the guest-capable checkout Edge Function.
BEGIN;

CREATE TABLE private.checkout_rate_limits (
  key_hash text PRIMARY KEY
    CHECK (key_hash ~ '^[0-9a-f]{64}$'),
  window_started_at timestamptz NOT NULL,
  request_count integer NOT NULL
    CHECK (request_count >= 1),
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE private.checkout_rate_limits ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.checkout_rate_limits FROM PUBLIC, anon, authenticated, service_role;

CREATE INDEX checkout_rate_limits_updated_at_idx
  ON private.checkout_rate_limits(updated_at);

CREATE OR REPLACE FUNCTION public.consume_checkout_rate_limit(
  p_key_hash text,
  p_limit integer,
  p_window_seconds integer
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, private, pg_temp
AS $function$
DECLARE
  v_request_count integer;
  v_now timestamptz := clock_timestamp();
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='Service role required.';
  END IF;
  IF p_key_hash IS NULL OR p_key_hash !~ '^[0-9a-f]{64}$'
     OR p_limit IS NULL OR p_limit < 1 OR p_limit > 1000
     OR p_window_seconds IS NULL OR p_window_seconds < 1 OR p_window_seconds > 3600 THEN
    RAISE EXCEPTION 'Invalid checkout rate-limit parameters.';
  END IF;

  INSERT INTO private.checkout_rate_limits(
    key_hash,window_started_at,request_count,updated_at
  ) VALUES (
    p_key_hash,v_now,1,v_now
  )
  ON CONFLICT (key_hash) DO UPDATE SET
    window_started_at = CASE
      WHEN private.checkout_rate_limits.window_started_at
        + (p_window_seconds * interval '1 second') <= v_now
      THEN v_now
      ELSE private.checkout_rate_limits.window_started_at
    END,
    request_count = CASE
      WHEN private.checkout_rate_limits.window_started_at
        + (p_window_seconds * interval '1 second') <= v_now
      THEN 1
      ELSE private.checkout_rate_limits.request_count + 1
    END,
    updated_at = v_now
  RETURNING request_count INTO v_request_count;

  RETURN v_request_count <= p_limit;
END;
$function$;

REVOKE ALL ON FUNCTION public.consume_checkout_rate_limit(text,integer,integer)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.consume_checkout_rate_limit(text,integer,integer)
  TO service_role;

COMMENT ON TABLE private.checkout_rate_limits IS
  'HMAC-keyed request counters for the guest-capable checkout Edge Function; raw IP addresses and tokens are not stored.';
COMMENT ON FUNCTION public.consume_checkout_rate_limit(text,integer,integer) IS
  'Atomically consumes one request from a server-only fixed-window checkout rate limit.';

COMMIT;

-- Keep the provider-neutral attempt ledger in sync with the existing payment record.
-- Local development migration only until production migration history is reconciled.

BEGIN;

CREATE OR REPLACE FUNCTION private.sync_payment_attempt_from_payment()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, private, pg_temp
AS $function$
DECLARE
  v_order_method text;
  v_method text;
  v_status text;
  v_completed_at timestamptz;
BEGIN
  SELECT payment_method
  INTO v_order_method
  FROM public.orders
  WHERE id = NEW.order_id;

  v_method := CASE
    WHEN lower(coalesce(v_order_method,'')) IN ('eft_manual','manual_eft')
      OR lower(NEW.provider) IN ('manual_eft','eft','bank_transfer')
      THEN 'manual_eft'
    WHEN lower(coalesce(v_order_method,'')) IN ('card','capitec_pay','instant_eft')
      THEN lower(v_order_method)
    ELSE NULL
  END;

  -- Legacy/unknown payment methods remain untouched until explicitly migrated.
  IF v_method IS NULL THEN
    RETURN NEW;
  END IF;

  v_status := CASE NEW.status::text
    WHEN 'pending' THEN 'pending'
    WHEN 'authorized' THEN 'authorized'
    WHEN 'paid' THEN 'captured'
    WHEN 'failed' THEN 'failed'
    WHEN 'partially_refunded' THEN 'partially_refunded'
    WHEN 'refunded' THEN 'refunded'
    ELSE NULL
  END;

  IF v_status IS NULL THEN
    RAISE EXCEPTION 'Unsupported legacy payment status: %', NEW.status;
  END IF;

  v_completed_at := CASE
    WHEN v_status IN ('captured','failed','refunded')
      THEN coalesce(NEW.verified_at, NEW.created_at, clock_timestamp())
    ELSE NULL
  END;

  INSERT INTO private.payment_attempts(
    order_id,payment_id,payment_method,provider,provider_reference,
    idempotency_key,amount_cents,currency,status,provider_metadata,
    created_at,updated_at,completed_at
  ) VALUES (
    NEW.order_id,NEW.id,v_method,lower(btrim(NEW.provider)),
    NEW.provider_reference,'payment-row:'||NEW.id::text,
    NEW.amount_cents,upper(NEW.currency::text),v_status,
    jsonb_build_object('source','public.payments','syncVersion',1),
    NEW.created_at,clock_timestamp(),v_completed_at
  )
  ON CONFLICT (payment_id) DO UPDATE SET
    payment_method=EXCLUDED.payment_method,
    provider=EXCLUDED.provider,
    provider_reference=EXCLUDED.provider_reference,
    amount_cents=EXCLUDED.amount_cents,
    currency=EXCLUDED.currency,
    status=EXCLUDED.status,
    updated_at=clock_timestamp(),
    completed_at=EXCLUDED.completed_at;

  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION private.sync_payment_attempt_from_payment()
  FROM PUBLIC, anon, authenticated, service_role;

CREATE TRIGGER sync_payment_attempt_from_payment
AFTER INSERT OR UPDATE OF provider,provider_reference,status,amount_cents,currency
ON public.payments
FOR EACH ROW
EXECUTE FUNCTION private.sync_payment_attempt_from_payment();

COMMENT ON FUNCTION private.sync_payment_attempt_from_payment() IS
  'Synchronizes supported existing order payment records into the private payment-attempt ledger.';

COMMIT;

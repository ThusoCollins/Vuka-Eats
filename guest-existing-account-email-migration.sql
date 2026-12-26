-- Prevent guest checkout from creating orders with an email already registered
-- to a Dash Express account. The check runs inside the database transaction,
-- so it cannot be bypassed by calling the order RPC directly.

CREATE OR REPLACE FUNCTION private.prevent_guest_order_with_registered_email()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, auth, pg_temp
AS $$
BEGIN
  IF NEW.customer_id IS NULL
     AND NULLIF(btrim(NEW.guest_email), '') IS NOT NULL
     AND EXISTS (
       SELECT 1
       FROM auth.users au
       WHERE lower(au.email) = lower(btrim(NEW.guest_email))
     )
  THEN
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'DASH_ACCOUNT_EMAIL_EXISTS';
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION private.prevent_guest_order_with_registered_email() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS prevent_guest_order_with_registered_email ON public.orders;

CREATE TRIGGER prevent_guest_order_with_registered_email
BEFORE INSERT OR UPDATE OF customer_id, guest_email
ON public.orders
FOR EACH ROW
EXECUTE FUNCTION private.prevent_guest_order_with_registered_email();

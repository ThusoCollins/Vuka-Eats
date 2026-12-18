-- Dash Express account-type exclusivity
-- Apply once in the Supabase SQL Editor after both onboarding migrations.
-- A user account may apply as a merchant OR a driver, never both.
-- Rejected and pending applications still reserve the account type.

CREATE OR REPLACE FUNCTION public.enforce_account_type_exclusivity()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user_id uuid;
  v_role text;
  v_conflict boolean := false;
BEGIN
  IF TG_TABLE_NAME = 'users' THEN
    IF NEW.role IS NOT DISTINCT FROM OLD.role THEN
      RETURN NEW;
    END IF;
    v_user_id := NEW.id;
    PERFORM pg_advisory_xact_lock(hashtextextended(v_user_id::text, 0));

    IF NEW.role = 'merchant_owner' THEN
      SELECT EXISTS (
        SELECT 1 FROM public.driver_applications WHERE user_id = v_user_id
      ) INTO v_conflict;
      IF v_conflict THEN
        RAISE EXCEPTION 'This account is registered for driver applications and cannot be changed to a merchant account.';
      END IF;
    ELSIF NEW.role = 'driver' THEN
      SELECT EXISTS (
        SELECT 1 FROM public.merchant_applications WHERE user_id = v_user_id
      ) INTO v_conflict;
      IF v_conflict THEN
        RAISE EXCEPTION 'This account is registered for merchant applications and cannot be changed to a driver account.';
      END IF;
    END IF;
    RETURN NEW;
  END IF;

  v_user_id := NEW.user_id;
  PERFORM pg_advisory_xact_lock(hashtextextended(v_user_id::text, 0));

  SELECT role INTO v_role
  FROM public.users
  WHERE id = v_user_id;

  IF TG_TABLE_NAME = 'merchant_applications' THEN
    IF v_role = 'driver' OR EXISTS (
      SELECT 1 FROM public.driver_applications WHERE user_id = v_user_id
    ) THEN
      RAISE EXCEPTION 'This account is reserved for driver registration. A separate account is required for merchant registration.';
    END IF;
  ELSIF TG_TABLE_NAME = 'driver_applications' THEN
    IF v_role = 'merchant_owner' OR EXISTS (
      SELECT 1 FROM public.merchant_applications WHERE user_id = v_user_id
    ) THEN
      RAISE EXCEPTION 'This account is reserved for merchant registration. A separate account is required for driver registration.';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS enforce_merchant_driver_exclusivity
  ON public.merchant_applications;
CREATE TRIGGER enforce_merchant_driver_exclusivity
  BEFORE INSERT OR UPDATE OF user_id ON public.merchant_applications
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_account_type_exclusivity();

DROP TRIGGER IF EXISTS enforce_driver_merchant_exclusivity
  ON public.driver_applications;
CREATE TRIGGER enforce_driver_merchant_exclusivity
  BEFORE INSERT OR UPDATE OF user_id ON public.driver_applications
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_account_type_exclusivity();

DROP TRIGGER IF EXISTS enforce_user_role_exclusivity
  ON public.users;
CREATE TRIGGER enforce_user_role_exclusivity
  BEFORE UPDATE OF role ON public.users
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_account_type_exclusivity();

REVOKE ALL ON FUNCTION public.enforce_account_type_exclusivity() FROM PUBLIC;

COMMENT ON FUNCTION public.enforce_account_type_exclusivity() IS
  'Prevents a user account from applying for or holding both merchant and driver account types.';


-- Portal pre-check. SECURITY DEFINER allows this check to work without
-- exposing another applicant's private application row through RLS.
CREATE OR REPLACE FUNCTION public.account_type_available(p_requested_type text)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_role text;
BEGIN
  IF v_user_id IS NULL OR p_requested_type NOT IN ('merchant','driver') THEN
    RETURN false;
  END IF;

  SELECT role INTO v_role
  FROM public.users
  WHERE id = v_user_id;

  IF p_requested_type = 'merchant' THEN
    RETURN coalesce(v_role,'') <> 'driver'
      AND NOT EXISTS (
        SELECT 1 FROM public.driver_applications WHERE user_id = v_user_id
      );
  END IF;

  RETURN coalesce(v_role,'') <> 'merchant_owner'
    AND NOT EXISTS (
      SELECT 1 FROM public.merchant_applications WHERE user_id = v_user_id
    );
END;
$$;

REVOKE ALL ON FUNCTION public.account_type_available(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.account_type_available(text) TO authenticated;

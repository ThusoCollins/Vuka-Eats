-- Dash Express staff account suspension and reactivation.
-- Apply in Supabase SQL Editor after the existing merchant, driver and admin migrations.
-- This preserves authentication identities and all historical business records.
-- Suspended staff can still authenticate with Supabase, but Dash Express denies portal
-- access and staff operations while public.users.is_active is false.

ALTER TABLE public.users
  ADD COLUMN IF NOT EXISTS suspended_at timestamptz,
  ADD COLUMN IF NOT EXISTS suspension_reason text;

CREATE TABLE IF NOT EXISTS public.staff_account_status_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  staff_user_id uuid NOT NULL REFERENCES public.users(id),
  changed_by uuid NOT NULL REFERENCES public.users(id),
  old_is_active boolean NOT NULL,
  new_is_active boolean NOT NULL,
  reason text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS staff_account_status_events_user_date_idx
  ON public.staff_account_status_events(staff_user_id, created_at DESC);

ALTER TABLE public.staff_account_status_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.staff_account_status_events FROM anon, authenticated;

CREATE OR REPLACE FUNCTION public.admin_list_staff_accounts()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, private, auth, pg_temp
AS $$
DECLARE v_result jsonb;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;

  SELECT coalesce(jsonb_agg(row_data ORDER BY created_at DESC), '[]'::jsonb)
  INTO v_result
  FROM (
    SELECT
      u.created_at,
      jsonb_build_object(
        'user_id',u.id,
        'email',a.email,
        'full_name',u.full_name,
        'role',u.role::text,
        'is_active',u.is_active,
        'created_at',u.created_at,
        'suspended_at',u.suspended_at,
        'suspension_reason',u.suspension_reason,
        'business_name',m.trading_name,
        'store_name',s.name,
        'driver_status',d.verification_status,
        'driver_available',coalesce(d.is_available,false)
      ) AS row_data
    FROM public.users u
    JOIN auth.users a ON a.id=u.id
    LEFT JOIN public.merchants m ON m.owner_user_id=u.id
    LEFT JOIN public.stores s ON s.merchant_id=m.id
    LEFT JOIN public.drivers d ON d.user_id=u.id
    WHERE u.role::text IN ('merchant_owner','merchant_staff','driver')
  ) staff_rows;

  RETURN v_result;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_set_staff_account_status(
  p_user_id uuid,
  p_is_active boolean,
  p_reason text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE
  v_user public.users%ROWTYPE;
  v_reason text := trim(coalesce(p_reason,''));
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;
  IF p_user_id IS NULL OR p_is_active IS NULL THEN
    RAISE EXCEPTION 'Select a staff account and an account action.';
  END IF;
  IF length(v_reason) NOT BETWEEN 3 AND 500 THEN
    RAISE EXCEPTION 'Enter a reason between 3 and 500 characters.';
  END IF;

  SELECT * INTO v_user
  FROM public.users
  WHERE id=p_user_id
  FOR UPDATE;

  IF NOT FOUND OR v_user.role::text NOT IN ('merchant_owner','merchant_staff','driver') THEN
    RAISE EXCEPTION 'The selected account is not an eligible merchant or driver account.';
  END IF;

  IF v_user.is_active=p_is_active THEN
    RAISE EXCEPTION 'This account already has the requested status.';
  END IF;

  IF NOT p_is_active AND v_user.role::text='driver' AND EXISTS (
    SELECT 1
    FROM public.deliveries d
    JOIN public.orders o ON o.id=d.order_id
    JOIN public.drivers dr ON dr.id=d.driver_id
    WHERE dr.user_id=p_user_id
      AND o.status IN ('assigned','picked_up','in_transit')
  ) THEN
    RAISE EXCEPTION 'This driver has an active delivery. Reassign or resolve it before suspending the account.';
  END IF;

  IF NOT p_is_active AND v_user.role::text IN ('merchant_owner','merchant_staff') AND EXISTS (
    SELECT 1
    FROM public.merchants m
    JOIN public.stores s ON s.merchant_id=m.id
    JOIN public.orders o ON o.store_id=s.id
    WHERE m.owner_user_id=p_user_id
      AND o.status IN ('placed','accepted','preparing','ready_for_pickup')
  ) THEN
    RAISE EXCEPTION 'This merchant has orders still being prepared or awaiting pickup. Resolve those orders before suspending the account.';
  END IF;

  UPDATE public.users
  SET is_active=p_is_active,
      suspended_at=CASE WHEN p_is_active THEN NULL ELSE now() END,
      suspension_reason=CASE WHEN p_is_active THEN NULL ELSE v_reason END
  WHERE id=p_user_id;

  IF v_user.role::text='driver' AND NOT p_is_active THEN
    UPDATE public.drivers SET is_available=false, updated_at=now()
    WHERE user_id=p_user_id;
  ELSIF v_user.role::text IN ('merchant_owner','merchant_staff') AND NOT p_is_active THEN
    UPDATE public.stores s
    SET is_open=false, is_published=false
    FROM public.merchants m
    WHERE m.id=s.merchant_id AND m.owner_user_id=p_user_id;
  END IF;

  INSERT INTO public.staff_account_status_events(
    staff_user_id,changed_by,old_is_active,new_is_active,reason
  ) VALUES (
    p_user_id,auth.uid(),v_user.is_active,p_is_active,v_reason
  );

  RETURN jsonb_build_object(
    'user_id',p_user_id,
    'is_active',p_is_active,
    'role',v_user.role::text,
    'message',CASE WHEN p_is_active
      THEN 'Account reactivated. Merchant stores remain unpublished and closed until reviewed.'
      ELSE 'Account suspended. Dash Express portal access has been disabled.'
    END
  );
END;
$$;

REVOKE ALL ON FUNCTION public.admin_list_staff_accounts() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.admin_set_staff_account_status(uuid,boolean,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_list_staff_accounts() TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_set_staff_account_status(uuid,boolean,text) TO authenticated;

-- A merchant is considered an active store owner only while their staff account is active.
CREATE OR REPLACE FUNCTION public.merchant_owns_store(p_store_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.stores s
    JOIN public.merchants m ON m.id=s.merchant_id
    JOIN public.users u ON u.id=m.owner_user_id
    WHERE s.id=p_store_id
      AND m.owner_user_id=auth.uid()
      AND m.verification_status='approved'
      AND u.role::text IN ('merchant_owner','merchant_staff')
      AND u.is_active=true
  );
$$;

REVOKE ALL ON FUNCTION public.merchant_owns_store(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.merchant_owns_store(uuid) TO authenticated;

-- Protect merchant order-status changes even when the RPC is called directly.
CREATE OR REPLACE FUNCTION private.prevent_suspended_merchant_order_updates()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NOT NULL
     AND NEW.status IS DISTINCT FROM OLD.status
     AND EXISTS (
       SELECT 1
       FROM public.stores s
       JOIN public.merchants m ON m.id=s.merchant_id
       JOIN public.users u ON u.id=m.owner_user_id
       WHERE s.id=NEW.store_id
         AND m.owner_user_id=auth.uid()
         AND u.is_active=false
     ) THEN
    RAISE EXCEPTION 'This Dash Express staff account is suspended. Contact platform administration.';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS prevent_suspended_merchant_order_updates ON public.orders;
CREATE TRIGGER prevent_suspended_merchant_order_updates
BEFORE UPDATE OF status ON public.orders
FOR EACH ROW
EXECUTE FUNCTION private.prevent_suspended_merchant_order_updates();

REVOKE ALL ON FUNCTION private.prevent_suspended_merchant_order_updates() FROM PUBLIC, anon, authenticated;

-- Also prevent suspended merchants from reading the merchant order workspace.
CREATE OR REPLACE FUNCTION public.merchant_get_orders()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE v_orders jsonb;
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.users
    WHERE id=auth.uid()
      AND role::text IN ('merchant_owner','merchant_staff')
      AND is_active=true
  ) THEN
    RAISE EXCEPTION 'This Dash Express merchant account is inactive or unavailable.';
  END IF;

  SELECT coalesce(jsonb_agg(order_row ORDER BY created_at DESC),'[]'::jsonb)
  INTO v_orders
  FROM (
    SELECT
      o.id,o.order_number,o.status,o.created_at,o.subtotal_cents,
      o.delivery_fee_cents,o.total_cents,o.customer_note,
      coalesce(o.guest_name,'Customer') AS customer_name,
      o.guest_phone AS customer_phone,
      a.address_line,a.city AS delivery_area,a.delivery_instructions,
      coalesce((
        SELECT jsonb_agg(jsonb_build_object(
          'name',oi.product_name_snapshot,
          'quantity',oi.quantity,
          'unit_price_cents',oi.unit_price_cents,
          'line_total_cents',oi.line_total_cents
        ) ORDER BY oi.id)
        FROM public.order_items oi WHERE oi.order_id=o.id
      ),'[]'::jsonb) AS items,
      o.created_at AS sort_created_at
    FROM public.orders o
    JOIN public.stores s ON s.id=o.store_id
    JOIN public.merchants m ON m.id=s.merchant_id
    LEFT JOIN public.customer_addresses a ON a.id=o.address_id
    WHERE m.owner_user_id=auth.uid()
      AND o.status IN ('placed','accepted','preparing','ready_for_pickup','assigned','picked_up','in_transit','cancelled','delivered')
  ) AS order_row;

  RETURN v_orders;
END;
$$;

REVOKE ALL ON FUNCTION public.merchant_get_orders() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.merchant_get_orders() TO authenticated;

COMMENT ON TABLE public.staff_account_status_events IS
  'Audit history of administrator suspension and reactivation decisions for merchant and driver accounts.';

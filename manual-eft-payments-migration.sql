-- Dash Express manual EFT checkout and verification
-- Apply after customer-orders-migration.sql and marketplace-revenue-settlement-migration.sql.

ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS payment_method text NOT NULL DEFAULT 'legacy';

ALTER TABLE public.orders
  DROP CONSTRAINT IF EXISTS orders_payment_method_check;
ALTER TABLE public.orders
  ADD CONSTRAINT orders_payment_method_check
  CHECK (payment_method IN ('legacy','eft_manual'));

ALTER TABLE public.payments
  ADD COLUMN IF NOT EXISTS bank_statement_reference text,
  ADD COLUMN IF NOT EXISTS verified_by uuid REFERENCES public.users(id),
  ADD COLUMN IF NOT EXISTS verified_at timestamptz;

CREATE INDEX IF NOT EXISTS payments_status_created_idx
  ON public.payments(status,created_at DESC);

CREATE TABLE IF NOT EXISTS public.eft_bank_settings (
  singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
  account_holder text NOT NULL DEFAULT '',
  bank_name text NOT NULL DEFAULT '',
  account_number text NOT NULL DEFAULT '',
  account_type text NOT NULL DEFAULT '',
  branch_code text NOT NULL DEFAULT '',
  payment_instructions text NOT NULL DEFAULT 'Use your Dash Express order number as the EFT payment reference.',
  is_configured boolean NOT NULL DEFAULT false,
  updated_at timestamptz NOT NULL DEFAULT now(),
  updated_by uuid REFERENCES public.users(id)
);

INSERT INTO public.eft_bank_settings(singleton)
VALUES(true)
ON CONFLICT(singleton) DO NOTHING;

ALTER TABLE public.eft_bank_settings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.eft_bank_settings FROM anon,authenticated;

-- Public checkout and tracking can read only the bank details intended for customers.
CREATE OR REPLACE FUNCTION public.get_public_eft_bank_details()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT CASE WHEN is_configured THEN jsonb_build_object(
    'account_holder',account_holder,
    'bank_name',bank_name,
    'account_number',account_number,
    'account_type',account_type,
    'branch_code',branch_code,
    'payment_instructions',payment_instructions
  ) ELSE NULL END
  FROM public.eft_bank_settings
  WHERE singleton=true;
$$;

CREATE OR REPLACE FUNCTION public.admin_get_eft_bank_settings()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE v_result jsonb;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;
  SELECT jsonb_build_object(
    'account_holder',account_holder,
    'bank_name',bank_name,
    'account_number',account_number,
    'account_type',account_type,
    'branch_code',branch_code,
    'payment_instructions',payment_instructions,
    'is_configured',is_configured,
    'updated_at',updated_at
  ) INTO v_result
  FROM public.eft_bank_settings WHERE singleton=true;
  RETURN v_result;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_update_eft_bank_settings(
  p_account_holder text,
  p_bank_name text,
  p_account_number text,
  p_account_type text,
  p_branch_code text,
  p_payment_instructions text
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;
  IF length(trim(coalesce(p_account_holder,''))) NOT BETWEEN 2 AND 120
    OR length(trim(coalesce(p_bank_name,''))) NOT BETWEEN 2 AND 100
    OR length(trim(coalesce(p_account_number,''))) NOT BETWEEN 4 AND 40
    OR length(trim(coalesce(p_account_type,''))) NOT BETWEEN 2 AND 60
    OR length(trim(coalesce(p_branch_code,''))) NOT BETWEEN 2 AND 20
    OR length(trim(coalesce(p_payment_instructions,''))) NOT BETWEEN 5 AND 500 THEN
    RAISE EXCEPTION 'Complete all EFT bank details and payment instructions.';
  END IF;

  UPDATE public.eft_bank_settings
  SET account_holder=trim(p_account_holder),
      bank_name=trim(p_bank_name),
      account_number=trim(p_account_number),
      account_type=trim(p_account_type),
      branch_code=trim(p_branch_code),
      payment_instructions=trim(p_payment_instructions),
      is_configured=true,
      updated_at=now(),
      updated_by=auth.uid()
  WHERE singleton=true;
  RETURN true;
END;
$$;

-- This wrapper calls the existing, validated checkout RPC and changes the order to
-- pending_payment before the transaction commits, so merchants never see an unpaid order.
CREATE OR REPLACE FUNCTION public.place_customer_order_eft(
  p_customer_name text,
  p_customer_phone text,
  p_customer_email text,
  p_address_line text,
  p_delivery_area text,
  p_delivery_instructions text,
  p_latitude numeric,
  p_longitude numeric,
  p_items jsonb,
  p_customer_note text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_result jsonb;
  v_order_id uuid;
  v_order_number bigint;
  v_total integer;
BEGIN
  IF public.get_public_eft_bank_details() IS NULL THEN
    RAISE EXCEPTION 'EFT bank details have not been configured yet. Please try again later or contact Dash Express.';
  END IF;

  v_result := public.place_customer_order(
    p_customer_name,p_customer_phone,p_customer_email,p_address_line,
    p_delivery_area,p_delivery_instructions,p_latitude,p_longitude,
    p_items,p_customer_note
  );

  v_order_id := (v_result->>'order_id')::uuid;
  v_order_number := (v_result->>'order_number')::bigint;
  v_total := (v_result->>'total_cents')::integer;

  UPDATE public.orders
  SET payment_method='eft_manual',
      status='pending_payment',
      updated_at=now()
  WHERE id=v_order_id AND status='placed';

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Could not place the order into EFT payment review.';
  END IF;

  INSERT INTO public.payments(
    order_id,provider,provider_reference,status,amount_cents,currency
  ) VALUES (
    v_order_id,'manual_eft','DASH-'||v_order_number,'pending',v_total,'ZAR'
  );

  UPDATE public.order_financial_ledger
  SET payment_provider='manual_eft',
      provider_payment_reference='DASH-'||v_order_number,
      payment_state='pending',
      updated_at=now()
  WHERE order_id=v_order_id;

  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  VALUES(v_order_id,auth.uid(),'placed','pending_payment',
    'Order submitted. Awaiting administrator verification of EFT funds.');

  RETURN v_result || jsonb_build_object(
    'status','pending_payment',
    'payment_method','eft_manual',
    'payment_reference','DASH-'||v_order_number
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_list_pending_eft_payments()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE v_result jsonb;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'payment_id',p.id,
    'order_id',o.id,
    'order_number',o.order_number,
    'customer_name',coalesce(o.guest_name,'Customer'),
    'customer_phone',o.guest_phone,
    'amount_cents',p.amount_cents,
    'payment_reference',p.provider_reference,
    'created_at',p.created_at,
    'store_name',s.name
  ) ORDER BY p.created_at ASC),'[]'::jsonb)
  INTO v_result
  FROM public.payments p
  JOIN public.orders o ON o.id=p.order_id
  JOIN public.stores s ON s.id=o.store_id
  WHERE p.provider='manual_eft'
    AND p.status='pending'
    AND o.status='pending_payment';
  RETURN v_result;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_mark_eft_payment_received(
  p_payment_id uuid,
  p_bank_statement_reference text
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE
  v_payment public.payments%ROWTYPE;
  v_order public.orders%ROWTYPE;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;
  IF length(trim(coalesce(p_bank_statement_reference,''))) NOT BETWEEN 2 AND 120 THEN
    RAISE EXCEPTION 'Enter the bank statement or transaction reference.';
  END IF;

  SELECT * INTO v_payment
  FROM public.payments
  WHERE id=p_payment_id AND provider='manual_eft'
  FOR UPDATE;
  IF NOT FOUND OR v_payment.status<>'pending' THEN
    RAISE EXCEPTION 'Pending EFT payment not found. Refresh the list.';
  END IF;

  SELECT * INTO v_order
  FROM public.orders
  WHERE id=v_payment.order_id
  FOR UPDATE;
  IF NOT FOUND OR v_order.status<>'pending_payment' THEN
    RAISE EXCEPTION 'This order is no longer awaiting EFT payment.';
  END IF;

  UPDATE public.payments
  SET status='paid',
      bank_statement_reference=trim(p_bank_statement_reference),
      verified_by=auth.uid(),
      verified_at=now()
  WHERE id=p_payment_id;

  UPDATE public.orders
  SET status='placed',updated_at=now()
  WHERE id=v_order.id;

  UPDATE public.order_financial_ledger
  SET payment_state='paid',updated_at=now()
  WHERE order_id=v_order.id;

  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  VALUES(v_order.id,auth.uid(),'pending_payment','placed',
    'EFT funds verified in the Dash Express bank account. Bank reference: '||trim(p_bank_statement_reference));

  RETURN true;
END;
$$;

-- Tracking exposes the EFT reference and customer-facing bank details only to a
-- holder of the unguessable tracking token. Delivery PIN visibility is preserved.
CREATE OR REPLACE FUNCTION public.get_customer_order_status(p_tracking_token uuid)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT jsonb_build_object(
    'order_number',o.order_number,
    'status',o.status,
    'updated_at',o.updated_at,
    'created_at',o.created_at,
    'store_name',s.name,
    'total_cents',o.total_cents,
    'payment_method',o.payment_method,
    'payment_status',pay.status,
    'payment_reference',pay.provider_reference,
    'bank_statement_reference',pay.bank_statement_reference,
    'eft_bank_details',CASE WHEN pay.status='pending' THEN public.get_public_eft_bank_details() ELSE NULL END,
    'delivery_pin',CASE
      WHEN o.status IN ('assigned','picked_up','in_transit') THEN o.delivery_pin
      ELSE NULL
    END,
    'items',coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'name',oi.product_name_snapshot,
        'quantity',oi.quantity
      ) ORDER BY oi.id)
      FROM public.order_items oi WHERE oi.order_id=o.id
    ),'[]'::jsonb),
    'events',coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'from_status',oe.from_status,
        'to_status',oe.to_status,
        'created_at',oe.created_at
      ) ORDER BY oe.created_at,oe.id)
      FROM public.order_events oe
      WHERE oe.order_id=o.id
    ),'[]'::jsonb)
  )
  FROM public.orders o
  JOIN public.stores s ON s.id=o.store_id
  LEFT JOIN public.payments pay ON pay.order_id=o.id AND pay.provider='manual_eft'
  WHERE o.guest_access_token=p_tracking_token
  LIMIT 1;
$$;

REVOKE ALL ON FUNCTION public.get_public_eft_bank_details() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_get_eft_bank_settings() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_update_eft_bank_settings(text,text,text,text,text,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.place_customer_order_eft(text,text,text,text,text,text,numeric,numeric,jsonb,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_list_pending_eft_payments() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_mark_eft_payment_received(uuid,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_customer_order_status(uuid) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.get_public_eft_bank_details() TO anon,authenticated;
GRANT EXECUTE ON FUNCTION public.admin_get_eft_bank_settings() TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_update_eft_bank_settings(text,text,text,text,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.place_customer_order_eft(text,text,text,text,text,text,numeric,numeric,jsonb,text) TO anon,authenticated;
GRANT EXECUTE ON FUNCTION public.admin_list_pending_eft_payments() TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_mark_eft_payment_received(uuid,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_customer_order_status(uuid) TO anon,authenticated;

COMMENT ON TABLE public.eft_bank_settings IS
  'Administrator-managed EFT beneficiary details displayed to customers for manual bank transfers.';
COMMENT ON COLUMN public.payments.bank_statement_reference IS
  'Reference entered by an administrator after independently verifying cleared funds in the bank account.';

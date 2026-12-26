-- Dash Express: merchant commission management
-- Initial commission rate: 10% (1000 basis points).
-- Apply in Supabase SQL Editor after the existing order, merchant and delivery migrations.

ALTER TABLE public.merchants
  ADD COLUMN IF NOT EXISTS commission_rate_basis_points integer NOT NULL DEFAULT 1000
    CHECK (commission_rate_basis_points BETWEEN 0 AND 10000);

ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS commission_rate_basis_points integer,
  ADD COLUMN IF NOT EXISTS commission_amount_cents integer;

ALTER TABLE public.commissions
  ADD COLUMN IF NOT EXISTS status text NOT NULL DEFAULT 'outstanding',
  ADD COLUMN IF NOT EXISTS settled_at timestamptz,
  ADD COLUMN IF NOT EXISTS settlement_reference text;

ALTER TABLE public.commissions
  DROP CONSTRAINT IF EXISTS commissions_status_check;
ALTER TABLE public.commissions
  ADD CONSTRAINT commissions_status_check
  CHECK (status IN ('outstanding','paid','waived'));

CREATE UNIQUE INDEX IF NOT EXISTS commissions_one_record_per_order
  ON public.commissions(order_id);

CREATE INDEX IF NOT EXISTS commissions_merchant_status_created
  ON public.commissions(merchant_id,status,created_at DESC);

CREATE OR REPLACE FUNCTION private.snapshot_order_commission()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE
  v_rate integer;
BEGIN
  SELECT m.commission_rate_basis_points
    INTO v_rate
  FROM public.stores s
  JOIN public.merchants m ON m.id = s.merchant_id
  WHERE s.id = NEW.store_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'The food business commission settings could not be found.';
  END IF;

  NEW.commission_rate_basis_points := v_rate;
  NEW.commission_amount_cents := round(
    (NEW.subtotal_cents::numeric * v_rate) / 10000
  )::integer;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS orders_snapshot_commission_before_insert ON public.orders;
CREATE TRIGGER orders_snapshot_commission_before_insert
BEFORE INSERT ON public.orders
FOR EACH ROW
EXECUTE FUNCTION private.snapshot_order_commission();

CREATE OR REPLACE FUNCTION private.create_commission_when_order_delivered()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
BEGIN
  IF NEW.status = 'delivered'
     AND OLD.status IS DISTINCT FROM NEW.status
     AND NEW.commission_amount_cents IS NOT NULL THEN
    INSERT INTO public.commissions(
      merchant_id, order_id, rate_basis_points, amount_cents, status
    )
    SELECT s.merchant_id, NEW.id, NEW.commission_rate_basis_points,
           NEW.commission_amount_cents, 'outstanding'
    FROM public.stores s
    WHERE s.id = NEW.store_id
    ON CONFLICT (order_id) DO NOTHING;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS orders_create_commission_after_delivery ON public.orders;
CREATE TRIGGER orders_create_commission_after_delivery
AFTER UPDATE OF status ON public.orders
FOR EACH ROW
EXECUTE FUNCTION private.create_commission_when_order_delivered();

CREATE OR REPLACE FUNCTION public.admin_list_commission_merchants()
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
    'merchant_id',m.id,
    'merchant_name',m.trading_name,
    'commission_rate_basis_points',m.commission_rate_basis_points,
    'outstanding_cents',coalesce(x.outstanding_cents,0),
    'paid_cents',coalesce(x.paid_cents,0)
  ) ORDER BY m.trading_name),'[]'::jsonb)
  INTO v_result
  FROM public.merchants m
  LEFT JOIN (
    SELECT merchant_id,
      sum(amount_cents) FILTER (WHERE status='outstanding')::bigint AS outstanding_cents,
      sum(amount_cents) FILTER (WHERE status='paid')::bigint AS paid_cents
    FROM public.commissions
    GROUP BY merchant_id
  ) x ON x.merchant_id=m.id
  WHERE m.verification_status='approved';

  RETURN v_result;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_set_merchant_commission_rate(
  p_merchant_id uuid,
  p_rate_basis_points integer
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
  IF p_rate_basis_points IS NULL OR p_rate_basis_points NOT BETWEEN 0 AND 10000 THEN
    RAISE EXCEPTION 'Commission must be between 0% and 100%.';
  END IF;

  UPDATE public.merchants
  SET commission_rate_basis_points=p_rate_basis_points
  WHERE id=p_merchant_id AND verification_status='approved';

  IF NOT FOUND THEN RAISE EXCEPTION 'Approved merchant not found.'; END IF;
  RETURN true;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_list_commissions(
  p_status text DEFAULT 'all'
)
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
  IF p_status NOT IN ('all','outstanding','paid','waived') THEN
    RAISE EXCEPTION 'Invalid commission status.';
  END IF;

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'id',c.id,
    'order_id',c.order_id,
    'order_number',o.order_number,
    'merchant_id',c.merchant_id,
    'merchant_name',m.trading_name,
    'rate_basis_points',c.rate_basis_points,
    'amount_cents',c.amount_cents,
    'status',c.status,
    'created_at',c.created_at,
    'settled_at',c.settled_at,
    'settlement_reference',c.settlement_reference
  ) ORDER BY c.created_at DESC),'[]'::jsonb)
  INTO v_result
  FROM public.commissions c
  JOIN public.orders o ON o.id=c.order_id
  JOIN public.merchants m ON m.id=c.merchant_id
  WHERE p_status='all' OR c.status=p_status;

  RETURN v_result;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_update_commission_status(
  p_commission_id uuid,
  p_status text,
  p_settlement_reference text DEFAULT NULL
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
  IF p_status NOT IN ('outstanding','paid','waived') THEN
    RAISE EXCEPTION 'Invalid commission status.';
  END IF;
  IF p_status='paid' AND length(trim(coalesce(p_settlement_reference,''))) < 2 THEN
    RAISE EXCEPTION 'Enter the payment reference before marking a commission as paid.';
  END IF;

  UPDATE public.commissions
  SET status=p_status,
      settled_at=CASE WHEN p_status IN ('paid','waived') THEN now() ELSE NULL END,
      settlement_reference=CASE WHEN p_status='paid'
        THEN trim(p_settlement_reference) ELSE NULL END
  WHERE id=p_commission_id;

  IF NOT FOUND THEN RAISE EXCEPTION 'Commission record not found.'; END IF;
  RETURN true;
END;
$$;

CREATE OR REPLACE FUNCTION public.merchant_get_commission_statement()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_merchant_id uuid;
  v_result jsonb;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required.'; END IF;

  SELECT id INTO v_merchant_id
  FROM public.merchants
  WHERE owner_user_id=auth.uid()
    AND verification_status='approved'
  LIMIT 1;

  IF NOT FOUND THEN RAISE EXCEPTION 'Approved merchant account required.'; END IF;

  SELECT jsonb_build_object(
    'outstanding_cents',coalesce(sum(amount_cents) FILTER (WHERE status='outstanding'),0),
    'paid_cents',coalesce(sum(amount_cents) FILTER (WHERE status='paid'),0),
    'commissions',coalesce(jsonb_agg(jsonb_build_object(
      'order_number',o.order_number,
      'rate_basis_points',c.rate_basis_points,
      'amount_cents',c.amount_cents,
      'status',c.status,
      'created_at',c.created_at,
      'settled_at',c.settled_at
    ) ORDER BY c.created_at DESC),'[]'::jsonb)
  )
  INTO v_result
  FROM public.commissions c
  JOIN public.orders o ON o.id=c.order_id
  WHERE c.merchant_id=v_merchant_id;

  RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.admin_list_commission_merchants() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_set_merchant_commission_rate(uuid,integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_list_commissions(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_update_commission_status(uuid,text,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.merchant_get_commission_statement() FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.admin_list_commission_merchants() TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_set_merchant_commission_rate(uuid,integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_list_commissions(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_update_commission_status(uuid,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.merchant_get_commission_statement() TO authenticated;

COMMENT ON COLUMN public.merchants.commission_rate_basis_points IS
  'Current merchant commission rate in basis points. Default 1000 = 10%.';
COMMENT ON COLUMN public.orders.commission_rate_basis_points IS
  'Commission rate captured when the order is created, in basis points.';
COMMENT ON COLUMN public.orders.commission_amount_cents IS
  'Commission amount calculated from food subtotal only, excluding delivery and service fees.';

-- Dash Express: merchant settlement tracking
-- Records manual merchant bank transfers against completed order food subtotals.
-- This does not collect customer payments or move money.

CREATE TABLE IF NOT EXISTS public.merchant_payouts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  merchant_id uuid NOT NULL REFERENCES public.merchants(id),
  amount_cents integer NOT NULL DEFAULT 0 CHECK (amount_cents >= 0),
  order_count integer NOT NULL DEFAULT 0 CHECK (order_count >= 0),
  payout_reference text NOT NULL,
  paid_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid REFERENCES auth.users(id),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.merchant_payout_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  payout_id uuid NOT NULL REFERENCES public.merchant_payouts(id) ON DELETE RESTRICT,
  order_id uuid NOT NULL UNIQUE REFERENCES public.order_financial_ledger(order_id) ON DELETE RESTRICT,
  amount_cents integer NOT NULL CHECK (amount_cents >= 0),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS merchant_payouts_merchant_paid_idx
  ON public.merchant_payouts(merchant_id, paid_at DESC);
CREATE INDEX IF NOT EXISTS merchant_payout_items_payout_idx
  ON public.merchant_payout_items(payout_id);

ALTER TABLE public.merchant_payouts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.merchant_payout_items ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.merchant_payouts FROM anon, authenticated;
REVOKE ALL ON public.merchant_payout_items FROM anon, authenticated;

CREATE OR REPLACE FUNCTION public.admin_list_merchant_settlements()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE
  v_outstanding jsonb;
  v_history jsonb;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;

  SELECT coalesce(jsonb_agg(to_jsonb(s) ORDER BY s.total_cents DESC),'[]'::jsonb)
  INTO v_outstanding
  FROM (
    SELECT l.merchant_id,
           m.trading_name AS merchant_name,
           count(*)::integer AS orders_count,
           sum(l.food_subtotal_cents)::integer AS total_cents,
           min(l.created_at) AS first_order_at,
           max(l.created_at) AS last_order_at
    FROM public.order_financial_ledger l
    JOIN public.merchants m ON m.id=l.merchant_id
    WHERE l.fulfilment_state='completed'
      AND NOT EXISTS (
        SELECT 1 FROM public.merchant_payout_items i
        WHERE i.order_id=l.order_id
      )
    GROUP BY l.merchant_id,m.trading_name
  ) s;

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'merchant_name',m.trading_name,
    'order_number',o.order_number,
    'amount_cents',i.amount_cents,
    'payout_reference',p.payout_reference,
    'paid_at',p.paid_at,
    'payout_id',p.id
  ) ORDER BY p.paid_at DESC,o.order_number DESC),'[]'::jsonb)
  INTO v_history
  FROM public.merchant_payout_items i
  JOIN public.merchant_payouts p ON p.id=i.payout_id
  JOIN public.merchants m ON m.id=p.merchant_id
  JOIN public.orders o ON o.id=i.order_id;

  RETURN jsonb_build_object(
    'outstanding',v_outstanding,
    'history',v_history
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_mark_merchant_payout_paid(
  p_merchant_id uuid,
  p_payout_reference text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE
  v_payout_id uuid;
  v_count integer;
  v_total integer;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;
  IF p_merchant_id IS NULL THEN
    RAISE EXCEPTION 'Select a merchant.';
  END IF;
  IF length(trim(coalesce(p_payout_reference,''))) < 2 THEN
    RAISE EXCEPTION 'Enter the bank transfer or payout reference.';
  END IF;

  -- Serialize settlements for this merchant to prevent duplicate order allocation.
  PERFORM 1 FROM public.merchants WHERE id=p_merchant_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Merchant not found.';
  END IF;

  INSERT INTO public.merchant_payouts(
    merchant_id,amount_cents,order_count,payout_reference,created_by
  ) VALUES (
    p_merchant_id,0,0,trim(p_payout_reference),auth.uid()
  )
  RETURNING id INTO v_payout_id;

  INSERT INTO public.merchant_payout_items(payout_id,order_id,amount_cents)
  SELECT v_payout_id,l.order_id,l.food_subtotal_cents
  FROM public.order_financial_ledger l
  WHERE l.merchant_id=p_merchant_id
    AND l.fulfilment_state='completed'
    AND NOT EXISTS (
      SELECT 1 FROM public.merchant_payout_items i
      WHERE i.order_id=l.order_id
    )
  ORDER BY l.created_at
  ON CONFLICT(order_id) DO NOTHING;

  SELECT count(*)::integer,coalesce(sum(amount_cents),0)::integer
  INTO v_count,v_total
  FROM public.merchant_payout_items
  WHERE payout_id=v_payout_id;

  IF v_count=0 THEN
    RAISE EXCEPTION 'This merchant has no outstanding completed orders to settle.';
  END IF;

  UPDATE public.merchant_payouts
  SET amount_cents=v_total,order_count=v_count
  WHERE id=v_payout_id;

  RETURN jsonb_build_object(
    'payout_id',v_payout_id,
    'merchant_id',p_merchant_id,
    'orders_paid',v_count,
    'total_paid_cents',v_total,
    'payout_reference',trim(p_payout_reference)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.admin_list_merchant_settlements() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_mark_merchant_payout_paid(uuid,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.admin_list_merchant_settlements() TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_mark_merchant_payout_paid(uuid,text) TO authenticated;

COMMENT ON TABLE public.merchant_payouts IS
  'Manual merchant transfer records. A record means an administrator marked a transfer as made; it does not verify bank settlement.';
COMMENT ON TABLE public.merchant_payout_items IS
  'Completed order food-subtotal allocations included in each merchant payout.';

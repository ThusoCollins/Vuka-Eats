-- Correct the manual EFT amount to use the final persisted order total.
-- The order trigger adds the fixed R10 service fee after place_customer_order
-- constructs its JSON response. Read the saved total so payment records and
-- customer instructions include food, service and delivery fees.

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

  SELECT total_cents INTO v_total
  FROM public.orders
  WHERE id=v_order_id;

  IF v_total IS NULL THEN
    RAISE EXCEPTION 'Could not retrieve the final order total for EFT payment.';
  END IF;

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
    'total_cents',v_total,
    'status','pending_payment',
    'payment_method','eft_manual',
    'payment_reference','DASH-'||v_order_number
  );
END;
$$;

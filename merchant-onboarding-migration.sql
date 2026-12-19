-- Dash Express merchant onboarding
-- Apply this migration in the Supabase SQL Editor after database-schema.sql
-- and the existing user/auth and private.is_admin() setup.

ALTER TABLE public.merchants
  ADD COLUMN IF NOT EXISTS merchant_type text NOT NULL DEFAULT 'restaurant'
    CHECK (merchant_type IN ('restaurant','takeaway','home_based')),
  ADD COLUMN IF NOT EXISTS contact_person text,
  ADD COLUMN IF NOT EXISTS contact_email text;

CREATE TABLE IF NOT EXISTS public.merchant_applications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
  business_name text NOT NULL CHECK (length(trim(business_name)) BETWEEN 2 AND 120),
  merchant_type text NOT NULL CHECK (merchant_type IN ('restaurant','takeaway','home_based')),
  food_category text NOT NULL CHECK (food_category IN ('burgers_fast_food','pizza','chicken','traditional_meals','kota_local','drinks_desserts','bakery','other')),
  contact_person text NOT NULL CHECK (length(trim(contact_person)) BETWEEN 2 AND 120),
  contact_phone text NOT NULL CHECK (length(trim(contact_phone)) BETWEEN 7 AND 30),
  contact_email text NOT NULL,
  street_address text NOT NULL CHECK (length(trim(street_address)) BETWEEN 5 AND 300),
  area text NOT NULL CHECK (length(trim(area)) BETWEEN 2 AND 120),
  city text NOT NULL,
  business_description text,
  registration_status text NOT NULL DEFAULT 'not_registered'
    CHECK (registration_status IN ('registered','sole_proprietor','not_registered','in_process')),
  registration_number text,
  operating_days text[] NOT NULL DEFAULT '{}',
  opening_time time,
  closing_time time,
  application_status text NOT NULL DEFAULT 'pending'
    CHECK (application_status IN ('pending','under_review','approved','rejected')),
  review_notes text,
  reviewed_by uuid REFERENCES public.users(id),
  reviewed_at timestamptz,
  merchant_id uuid REFERENCES public.merchants(id),
  store_id uuid REFERENCES public.stores(id),
  submitted_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (
    (registration_status = 'registered' AND nullif(trim(registration_number),'') IS NOT NULL)
    OR registration_status <> 'registered'
  )
);

CREATE UNIQUE INDEX IF NOT EXISTS merchant_applications_one_open_per_user
  ON public.merchant_applications(user_id)
  WHERE application_status IN ('pending','under_review');

CREATE INDEX IF NOT EXISTS merchant_applications_status_date
  ON public.merchant_applications(application_status, submitted_at DESC);

ALTER TABLE public.merchant_applications ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Applicants can submit own merchant application" ON public.merchant_applications;
CREATE POLICY "Applicants can submit own merchant application"
  ON public.merchant_applications FOR INSERT TO authenticated
  WITH CHECK (user_id = auth.uid() AND application_status = 'pending'
    AND reviewed_by IS NULL AND reviewed_at IS NULL
    AND merchant_id IS NULL AND store_id IS NULL);

DROP POLICY IF EXISTS "Applicants and admins can view merchant applications" ON public.merchant_applications;
CREATE POLICY "Applicants and admins can view merchant applications"
  ON public.merchant_applications FOR SELECT TO authenticated
  USING (user_id = auth.uid() OR private.is_admin());

GRANT SELECT, INSERT ON public.merchant_applications TO authenticated;

-- Only an administrator can change an application decision. Approval creates
-- the merchant and unpublished store in the same database transaction.
CREATE OR REPLACE FUNCTION public.review_merchant_application(
  p_application_id uuid,
  p_decision text,
  p_review_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private
AS $$
DECLARE
  v_app public.merchant_applications%ROWTYPE;
  v_merchant_id uuid;
  v_store_id uuid;
  v_slug text;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required';
  END IF;

  IF p_decision NOT IN ('approved','rejected','under_review') THEN
    RAISE EXCEPTION 'Invalid application decision';
  END IF;

  SELECT * INTO v_app
  FROM public.merchant_applications
  WHERE id = p_application_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Merchant application not found';
  END IF;

  IF v_app.application_status = 'approved' OR v_app.merchant_id IS NOT NULL THEN
    RAISE EXCEPTION 'This application has already been approved';
  END IF;

  IF p_decision = 'approved' THEN
    INSERT INTO public.merchants (
      owner_user_id, legal_name, trading_name, registration_number,
      verification_status, merchant_type, contact_person, contact_email
    ) VALUES (
      v_app.user_id,
      v_app.business_name,
      v_app.business_name,
      CASE WHEN v_app.registration_status = 'registered' THEN v_app.registration_number ELSE NULL END,
      'approved',
      v_app.merchant_type,
      v_app.contact_person,
      v_app.contact_email
    )
    RETURNING id INTO v_merchant_id;

    v_slug := trim(both '-' from regexp_replace(lower(v_app.business_name), '[^a-z0-9]+', '-', 'g'));
    IF v_slug = '' THEN v_slug := 'dash-store'; END IF;
    v_slug := left(v_slug, 70) || '-' || left(replace(v_merchant_id::text, '-', ''), 8);

    INSERT INTO public.stores (
      merchant_id, name, slug, description, category, address, phone,
      is_open, is_published
    ) VALUES (
      v_merchant_id,
      v_app.business_name,
      v_slug,
      v_app.business_description,
      v_app.food_category,
      concat_ws(', ', v_app.street_address, v_app.area, v_app.city),
      v_app.contact_phone,
      false,
      false
    )
    RETURNING id INTO v_store_id;

    IF v_app.opening_time IS NOT NULL AND v_app.closing_time IS NOT NULL THEN
      INSERT INTO public.store_hours (store_id, weekday, opens_at, closes_at, is_closed)
      SELECT v_store_id,
        CASE day_name
          WHEN 'Sunday' THEN 0 WHEN 'Monday' THEN 1 WHEN 'Tuesday' THEN 2
          WHEN 'Wednesday' THEN 3 WHEN 'Thursday' THEN 4 WHEN 'Friday' THEN 5
          WHEN 'Saturday' THEN 6
        END,
        v_app.opening_time, v_app.closing_time, false
      FROM unnest(v_app.operating_days) AS day_name;
    END IF;

    UPDATE public.users SET role = 'merchant_owner'
    WHERE id = v_app.user_id;
  END IF;

  UPDATE public.merchant_applications
  SET application_status = p_decision,
      review_notes = nullif(trim(coalesce(p_review_notes,'')), ''),
      reviewed_by = auth.uid(),
      reviewed_at = now(),
      merchant_id = v_merchant_id,
      store_id = v_store_id,
      updated_at = now()
  WHERE id = p_application_id;

  RETURN p_application_id;
END;
$$;

REVOKE ALL ON FUNCTION public.review_merchant_application(uuid,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.review_merchant_application(uuid,text,text) TO authenticated;

COMMENT ON TABLE public.merchant_applications IS
  'Private merchant applications. Approved stores remain unpublished until separately checked and published by an administrator.';

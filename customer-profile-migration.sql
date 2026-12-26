-- Dash Express saved customer profile and default delivery address
-- Apply in Supabase SQL Editor after customer-account-migration.sql.

CREATE TABLE IF NOT EXISTS public.customer_profiles (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  full_name text NOT NULL,
  phone text NOT NULL,
  address_line text,
  gate_number text,
  delivery_area text,
  latitude numeric(10,7),
  longitude numeric(10,7),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT customer_profiles_full_name_length CHECK (length(trim(full_name)) BETWEEN 2 AND 120),
  CONSTRAINT customer_profiles_phone_length CHECK (length(trim(phone)) BETWEEN 7 AND 30),
  CONSTRAINT customer_profiles_address_length CHECK (address_line IS NULL OR length(trim(address_line)) BETWEEN 5 AND 300),
  CONSTRAINT customer_profiles_gate_length CHECK (gate_number IS NULL OR length(trim(gate_number)) <= 80),
  CONSTRAINT customer_profiles_area_length CHECK (delivery_area IS NULL OR length(trim(delivery_area)) BETWEEN 2 AND 120)
);

-- Preserve the latest known customer address when upgrading existing accounts.
WITH latest_address AS (
  SELECT DISTINCT ON (ca.user_id)
    ca.user_id,ca.recipient_name,ca.phone,ca.address_line,ca.city,
    ca.latitude,ca.longitude
  FROM public.customer_addresses ca
  WHERE ca.user_id IS NOT NULL
  ORDER BY ca.user_id,ca.created_at DESC
)
INSERT INTO public.customer_profiles(
  user_id,full_name,phone,address_line,delivery_area,latitude,longitude
)
SELECT
  u.id,
  left(coalesce(nullif(trim(la.recipient_name),''),nullif(trim(u.full_name),'')),120),
  left(coalesce(nullif(trim(la.phone),''),nullif(trim(u.phone),'')),30),
  CASE WHEN la.address_line IS NOT NULL AND la.city IS NOT NULL
    THEN left(la.address_line,300) ELSE NULL END,
  CASE WHEN la.address_line IS NOT NULL AND la.city IS NOT NULL
    THEN left(la.city,120) ELSE NULL END,
  la.latitude,la.longitude
FROM public.users u
LEFT JOIN latest_address la ON la.user_id=u.id
WHERE u.role='customer'
  AND length(coalesce(nullif(trim(la.recipient_name),''),nullif(trim(u.full_name),''),'')) BETWEEN 2 AND 120
  AND length(coalesce(nullif(trim(la.phone),''),nullif(trim(u.phone),''),'')) BETWEEN 7 AND 30
ON CONFLICT (user_id) DO NOTHING;

ALTER TABLE public.customer_profiles ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.customer_profiles FROM anon, authenticated;

CREATE OR REPLACE FUNCTION public.get_my_customer_profile()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_profile public.customer_profiles%ROWTYPE;
  v_email text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sign in required.';
  END IF;

  SELECT email INTO v_email FROM auth.users WHERE id=auth.uid();
  SELECT * INTO v_profile
  FROM public.customer_profiles
  WHERE user_id=auth.uid();

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'full_name',coalesce((SELECT full_name FROM public.users WHERE id=auth.uid()),''),
      'phone',coalesce((SELECT phone FROM public.users WHERE id=auth.uid()),''),
      'email',v_email,
      'address_line','','gate_number','','delivery_area',
      'latitude',NULL,'longitude',NULL
    );
  END IF;

  RETURN jsonb_build_object(
    'full_name',v_profile.full_name,
    'phone',v_profile.phone,
    'email',v_email,
    'address_line',coalesce(v_profile.address_line,''),
    'gate_number',coalesce(v_profile.gate_number,''),
    'delivery_area',coalesce(v_profile.delivery_area,''),
    'latitude',v_profile.latitude,
    'longitude',v_profile.longitude,
    'updated_at',v_profile.updated_at
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.save_my_customer_profile(
  p_full_name text,
  p_phone text,
  p_address_line text DEFAULT NULL,
  p_gate_number text DEFAULT NULL,
  p_delivery_area text DEFAULT NULL,
  p_latitude numeric DEFAULT NULL,
  p_longitude numeric DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_email text;
  v_name text := trim(coalesce(p_full_name,''));
  v_phone text := trim(coalesce(p_phone,''));
  v_address text := nullif(trim(coalesce(p_address_line,'')),'');
  v_gate text := nullif(trim(coalesce(p_gate_number,'')),'');
  v_area text := nullif(trim(coalesce(p_delivery_area,'')),'');
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sign in required.';
  END IF;
  IF length(v_name) NOT BETWEEN 2 AND 120 THEN
    RAISE EXCEPTION 'Enter your full name.';
  END IF;
  IF length(v_phone) NOT BETWEEN 7 AND 30 THEN
    RAISE EXCEPTION 'Enter a valid mobile number.';
  END IF;
  IF v_address IS NOT NULL AND length(v_address) NOT BETWEEN 5 AND 300 THEN
    RAISE EXCEPTION 'Enter a valid street address or delivery location.';
  END IF;
  IF v_gate IS NOT NULL AND length(v_gate)>80 THEN
    RAISE EXCEPTION 'Gate or unit number must be 80 characters or fewer.';
  END IF;
  IF v_area IS NOT NULL AND length(v_area) NOT BETWEEN 2 AND 120 THEN
    RAISE EXCEPTION 'Enter a valid delivery area.';
  END IF;
  IF (v_address IS NULL) <> (v_area IS NULL) THEN
    RAISE EXCEPTION 'Enter both your delivery address and delivery area, or leave both blank.';
  END IF;

  SELECT email INTO v_email FROM auth.users WHERE id=auth.uid();

  INSERT INTO public.customer_profiles(
    user_id,full_name,phone,address_line,gate_number,delivery_area,
    latitude,longitude,updated_at
  ) VALUES (
    auth.uid(),v_name,v_phone,v_address,v_gate,v_area,
    p_latitude,p_longitude,now()
  )
  ON CONFLICT (user_id) DO UPDATE SET
    full_name=EXCLUDED.full_name,
    phone=EXCLUDED.phone,
    address_line=EXCLUDED.address_line,
    gate_number=EXCLUDED.gate_number,
    delivery_area=EXCLUDED.delivery_area,
    latitude=EXCLUDED.latitude,
    longitude=EXCLUDED.longitude,
    updated_at=now();

  RETURN jsonb_build_object(
    'full_name',v_name,'phone',v_phone,'email',v_email,
    'address_line',coalesce(v_address,''),'gate_number',coalesce(v_gate,''),
    'delivery_area',coalesce(v_area,''),'latitude',p_latitude,
    'longitude',p_longitude,'updated_at',now()
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_customer_profile() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.save_my_customer_profile(text,text,text,text,text,numeric,numeric) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_my_customer_profile() TO authenticated;
GRANT EXECUTE ON FUNCTION public.save_my_customer_profile(text,text,text,text,text,numeric,numeric) TO authenticated;

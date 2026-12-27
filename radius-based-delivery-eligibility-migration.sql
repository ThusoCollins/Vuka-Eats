-- Dash Express radius-based delivery eligibility and map coordinates.
-- Adds geographic screening without replacing the canonical delivery-area fee catalogue.
BEGIN;

-- stores.latitude/longitude already exist in the original schema.
ALTER TABLE public.stores
  ADD COLUMN IF NOT EXISTS delivery_radius_km integer NOT NULL DEFAULT 10;

ALTER TABLE public.stores
  DROP CONSTRAINT IF EXISTS stores_delivery_radius_km_range;
ALTER TABLE public.stores
  ADD CONSTRAINT stores_delivery_radius_km_range
  CHECK (delivery_radius_km BETWEEN 1 AND 100);

ALTER TABLE public.delivery_area_fees
  ADD COLUMN IF NOT EXISTS centre_latitude numeric(10,7),
  ADD COLUMN IF NOT EXISTS centre_longitude numeric(10,7);

ALTER TABLE public.delivery_area_fees
  DROP CONSTRAINT IF EXISTS delivery_area_fees_centre_coordinates_pair;
ALTER TABLE public.delivery_area_fees
  ADD CONSTRAINT delivery_area_fees_centre_coordinates_pair
  CHECK (
    (centre_latitude IS NULL AND centre_longitude IS NULL)
    OR (
      centre_latitude IS NOT NULL
      AND centre_longitude IS NOT NULL
      AND centre_latitude BETWEEN -90 AND 90
      AND centre_longitude BETWEEN -180 AND 180
    )
  );

CREATE TABLE IF NOT EXISTS public.store_delivery_area_exclusions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE CASCADE,
  delivery_area_fee_id uuid NOT NULL REFERENCES public.delivery_area_fees(id) ON DELETE CASCADE,
  reason text NOT NULL CHECK (length(trim(reason)) BETWEEN 3 AND 500),
  created_by uuid NOT NULL REFERENCES auth.users(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(store_id,delivery_area_fee_id)
);

CREATE TABLE IF NOT EXISTS public.store_delivery_area_configuration_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id uuid REFERENCES public.stores(id) ON DELETE SET NULL,
  delivery_area_fee_id uuid REFERENCES public.delivery_area_fees(id) ON DELETE SET NULL,
  event_type text NOT NULL CHECK (event_type IN (
    'store_location_updated','radius_updated','area_centre_updated',
    'area_excluded','area_exclusion_removed'
  )),
  actor_user_id uuid REFERENCES auth.users(id),
  actor_role text NOT NULL CHECK (actor_role IN ('merchant','admin','system')),
  reason text,
  details jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS store_delivery_area_exclusions_store_idx
  ON public.store_delivery_area_exclusions(store_id);
CREATE INDEX IF NOT EXISTS store_delivery_area_configuration_events_store_idx
  ON public.store_delivery_area_configuration_events(store_id,created_at DESC);

ALTER TABLE public.store_delivery_area_exclusions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.store_delivery_area_configuration_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.store_delivery_area_exclusions FROM anon,authenticated;
REVOKE ALL ON public.store_delivery_area_configuration_events FROM anon,authenticated;

CREATE OR REPLACE FUNCTION public.delivery_area_distance_km(
  p_latitude_a numeric,p_longitude_a numeric,
  p_latitude_b numeric,p_longitude_b numeric
)
RETURNS numeric
LANGUAGE sql
IMMUTABLE
STRICT
PARALLEL SAFE
AS $$
  SELECT round((
    6371.0088 * 2 * asin(least(1::numeric,sqrt(
      power(sin(radians((p_latitude_b-p_latitude_a)::double precision)/2),2)
      + cos(radians(p_latitude_a::double precision))
      * cos(radians(p_latitude_b::double precision))
      * power(sin(radians((p_longitude_b-p_longitude_a)::double precision)/2),2)
    )))
  )::numeric,3);
$$;

CREATE OR REPLACE FUNCTION public.store_delivery_area_eligibility(
  p_store_id uuid,p_delivery_area_fee_id uuid
)
RETURNS TABLE(
  distance_km numeric,
  is_excluded boolean,
  is_eligible boolean,
  coordinates_configured boolean
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public,pg_temp
AS $$
  SELECT
    CASE WHEN s.latitude IS NOT NULL AND s.longitude IS NOT NULL
          AND daf.centre_latitude IS NOT NULL AND daf.centre_longitude IS NOT NULL
      THEN public.delivery_area_distance_km(
        s.latitude,s.longitude,daf.centre_latitude,daf.centre_longitude
      ) ELSE NULL END,
    EXISTS (
      SELECT 1 FROM public.store_delivery_area_exclusions x
      WHERE x.store_id=s.id AND x.delivery_area_fee_id=daf.id
    ),
    (
      s.latitude IS NOT NULL AND s.longitude IS NOT NULL
      AND daf.centre_latitude IS NOT NULL AND daf.centre_longitude IS NOT NULL
      AND daf.is_active=true
      AND public.delivery_area_distance_km(
        s.latitude,s.longitude,daf.centre_latitude,daf.centre_longitude
      ) <= s.delivery_radius_km
      AND NOT EXISTS (
        SELECT 1 FROM public.store_delivery_area_exclusions x
        WHERE x.store_id=s.id AND x.delivery_area_fee_id=daf.id
      )
    ),
    (
      s.latitude IS NOT NULL AND s.longitude IS NOT NULL
      AND daf.centre_latitude IS NOT NULL AND daf.centre_longitude IS NOT NULL
    )
  FROM public.stores s
  CROSS JOIN public.delivery_area_fees daf
  WHERE s.id=p_store_id AND daf.id=p_delivery_area_fee_id;
$$;

-- Merchants may set their restaurant pin, but cannot change the radius.
CREATE OR REPLACE FUNCTION public.merchant_update_store_location(
  p_store_id uuid,p_latitude numeric,p_longitude numeric
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public,private,pg_temp
AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.stores s
    JOIN public.merchants m ON m.id=s.merchant_id
    WHERE s.id=p_store_id AND m.owner_user_id=auth.uid()
      AND m.verification_status='approved'
  ) THEN
    RAISE EXCEPTION 'Approved store-owner access required.';
  END IF;
  IF p_latitude IS NULL OR p_longitude IS NULL
     OR p_latitude NOT BETWEEN -90 AND 90
     OR p_longitude NOT BETWEEN -180 AND 180 THEN
    RAISE EXCEPTION 'Choose a valid restaurant location on the map.';
  END IF;
  UPDATE public.stores
  SET latitude=p_latitude,longitude=p_longitude
  WHERE id=p_store_id;
  INSERT INTO public.store_delivery_area_configuration_events(
    store_id,event_type,actor_user_id,actor_role,details
  ) VALUES(
    p_store_id,'store_location_updated',auth.uid(),'merchant',
    jsonb_build_object('latitude',p_latitude,'longitude',p_longitude)
  );
  RETURN true;
END;
$$;


CREATE OR REPLACE FUNCTION public.admin_update_store_location(
  p_store_id uuid,p_latitude numeric,p_longitude numeric,p_reason text DEFAULT NULL
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public,private,pg_temp
AS $$
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;
  IF p_latitude IS NULL OR p_longitude IS NULL
     OR p_latitude NOT BETWEEN -90 AND 90
     OR p_longitude NOT BETWEEN -180 AND 180 THEN
    RAISE EXCEPTION 'Enter valid restaurant coordinates.';
  END IF;
  UPDATE public.stores SET latitude=p_latitude,longitude=p_longitude WHERE id=p_store_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Restaurant not found.'; END IF;
  INSERT INTO public.store_delivery_area_configuration_events(
    store_id,event_type,actor_user_id,actor_role,reason,details
  ) VALUES(p_store_id,'store_location_updated',auth.uid(),'admin',
    nullif(trim(coalesce(p_reason,'')),''),
    jsonb_build_object('latitude',p_latitude,'longitude',p_longitude));
  RETURN true;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_update_store_delivery_radius(
  p_store_id uuid,p_radius_km integer
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public,private,pg_temp
AS $$
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;
  IF p_radius_km NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'Delivery radius must be between 1 km and 100 km.';
  END IF;
  UPDATE public.stores SET delivery_radius_km=p_radius_km WHERE id=p_store_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Restaurant not found.'; END IF;
  INSERT INTO public.store_delivery_area_configuration_events(
    store_id,event_type,actor_user_id,actor_role,details
  ) VALUES(p_store_id,'radius_updated',auth.uid(),'admin',
    jsonb_build_object('radius_km',p_radius_km));
  RETURN true;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_update_delivery_area_centre(
  p_delivery_area_fee_id uuid,p_latitude numeric,p_longitude numeric
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public,private,pg_temp
AS $$
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;
  IF p_latitude IS NULL OR p_longitude IS NULL
     OR p_latitude NOT BETWEEN -90 AND 90
     OR p_longitude NOT BETWEEN -180 AND 180 THEN
    RAISE EXCEPTION 'Enter valid delivery-area centre coordinates.';
  END IF;
  UPDATE public.delivery_area_fees
  SET centre_latitude=p_latitude,centre_longitude=p_longitude
  WHERE id=p_delivery_area_fee_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Delivery area not found.'; END IF;
  INSERT INTO public.store_delivery_area_configuration_events(
    delivery_area_fee_id,event_type,actor_user_id,actor_role,details
  ) VALUES(p_delivery_area_fee_id,'area_centre_updated',auth.uid(),'admin',
    jsonb_build_object('latitude',p_latitude,'longitude',p_longitude));
  RETURN true;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_set_store_delivery_area_exclusion(
  p_store_id uuid,p_delivery_area_fee_id uuid,p_excluded boolean,p_reason text DEFAULT NULL
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public,private,pg_temp
AS $$
DECLARE v_reason text;
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;
  v_reason:=nullif(trim(coalesce(p_reason,'')),'');
  IF p_excluded AND (v_reason IS NULL OR length(v_reason)<3 OR length(v_reason)>500) THEN
    RAISE EXCEPTION 'Provide a reason of 3 to 500 characters for excluding an area.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.stores WHERE id=p_store_id) THEN
    RAISE EXCEPTION 'Restaurant not found.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.delivery_area_fees WHERE id=p_delivery_area_fee_id) THEN
    RAISE EXCEPTION 'Delivery area not found.';
  END IF;
  IF p_excluded THEN
    INSERT INTO public.store_delivery_area_exclusions(
      store_id,delivery_area_fee_id,reason,created_by
    ) VALUES(p_store_id,p_delivery_area_fee_id,v_reason,auth.uid())
    ON CONFLICT(store_id,delivery_area_fee_id) DO UPDATE
      SET reason=EXCLUDED.reason,created_by=EXCLUDED.created_by,updated_at=now();
    INSERT INTO public.store_delivery_area_configuration_events(
      store_id,delivery_area_fee_id,event_type,actor_user_id,actor_role,reason
    ) VALUES(p_store_id,p_delivery_area_fee_id,'area_excluded',auth.uid(),'admin',v_reason);
  ELSE
    DELETE FROM public.store_delivery_area_exclusions
    WHERE store_id=p_store_id AND delivery_area_fee_id=p_delivery_area_fee_id;
    INSERT INTO public.store_delivery_area_configuration_events(
      store_id,delivery_area_fee_id,event_type,actor_user_id,actor_role,reason
    ) VALUES(p_store_id,p_delivery_area_fee_id,'area_exclusion_removed',auth.uid(),'admin',
      coalesce(v_reason,'Administrator removed the delivery-area exclusion.'));
  END IF;
  RETURN true;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_list_store_delivery_radius_settings()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public,private,pg_temp
AS $$
DECLARE v_result jsonb;
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'store_id',s.id,'store_name',s.name,'store_address',s.address,
    'latitude',s.latitude,'longitude',s.longitude,
    'radius_km',s.delivery_radius_km,
    'areas',coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'area_id',daf.id,'area_name',daf.area_name,
        'latitude',daf.centre_latitude,'longitude',daf.centre_longitude,
        'distance_km',elig.distance_km,'eligible',elig.is_eligible,
        'excluded',elig.is_excluded,'coordinates_configured',elig.coordinates_configured,
        'status',ssa.status,'exclusion_reason',ex.reason
      ) ORDER BY daf.area_name)
      FROM public.delivery_area_fees daf
      CROSS JOIN LATERAL public.store_delivery_area_eligibility(s.id,daf.id) elig
      LEFT JOIN public.store_service_areas ssa
        ON ssa.store_id=s.id AND ssa.delivery_area_fee_id=daf.id
      LEFT JOIN public.store_delivery_area_exclusions ex
        ON ex.store_id=s.id AND ex.delivery_area_fee_id=daf.id
      WHERE daf.is_active=true OR ssa.id IS NOT NULL OR ex.id IS NOT NULL
    ),'[]'::jsonb)
  ) ORDER BY s.name),'[]'::jsonb)
  INTO v_result
  FROM public.stores s
  JOIN public.merchants m ON m.id=s.merchant_id
  WHERE m.verification_status='approved';
  RETURN v_result;
END;
$$;

-- Return only radius-eligible request choices, plus existing relationships so
-- merchants can still see and manage their already-approved or suspended areas.
CREATE OR REPLACE FUNCTION public.admin_list_store_delivery_area_configuration_events(
  p_store_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public,private,pg_temp
AS $$
DECLARE v_result jsonb;
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;
  SELECT coalesce(jsonb_agg(row_data ORDER BY created_at DESC),'[]'::jsonb)
  INTO v_result
  FROM (
    SELECT jsonb_build_object(
      'id',e.id,'store_id',e.store_id,'store_name',s.name,
      'area_id',e.delivery_area_fee_id,'area_name',daf.area_name,
      'event_type',e.event_type,'actor_user_id',e.actor_user_id,
      'actor_role',e.actor_role,'reason',e.reason,'details',e.details,
      'created_at',e.created_at
    ) AS row_data,e.created_at
    FROM public.store_delivery_area_configuration_events e
    LEFT JOIN public.stores s ON s.id=e.store_id
    LEFT JOIN public.delivery_area_fees daf ON daf.id=e.delivery_area_fee_id
    WHERE p_store_id IS NULL OR e.store_id=p_store_id OR e.store_id IS NULL
    ORDER BY e.created_at DESC
    LIMIT 100
  ) events;
  RETURN v_result;
END;
$$;

CREATE OR REPLACE FUNCTION public.merchant_get_store_service_areas(p_store_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public,private,pg_temp
AS $$
DECLARE v_result jsonb;
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.stores s
    JOIN public.merchants m ON m.id=s.merchant_id
    WHERE s.id=p_store_id AND m.owner_user_id=auth.uid()
      AND m.verification_status='approved'
  ) THEN
    RAISE EXCEPTION 'Approved store-owner access required.';
  END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'area_id',daf.id,'area_name',daf.area_name,
    'delivery_fee_cents',daf.fee_cents,'area_enabled',daf.is_active,
    'status',ssa.status,'is_primary',coalesce(ssa.is_primary,false),
    'requested_at',ssa.requested_at,'reviewed_at',ssa.reviewed_at,
    'review_note',ssa.review_note,'distance_km',elig.distance_km,
    'is_excluded',elig.is_excluded,'is_eligible',elig.is_eligible,
    'coordinates_configured',elig.coordinates_configured
  ) ORDER BY daf.area_name),'[]'::jsonb)
  INTO v_result
  FROM public.delivery_area_fees daf
  CROSS JOIN LATERAL public.store_delivery_area_eligibility(p_store_id,daf.id) elig
  LEFT JOIN public.store_service_areas ssa
    ON ssa.store_id=p_store_id AND ssa.delivery_area_fee_id=daf.id
  WHERE daf.is_active=true
    AND (elig.is_eligible OR ssa.id IS NOT NULL);
  RETURN v_result;
END;
$$;

-- Enforce the geographic rule at the database boundary, including administrator approvals.
CREATE OR REPLACE FUNCTION public.enforce_store_service_area_radius()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public,pg_temp
AS $$
DECLARE v_elig record;
BEGIN
  IF NEW.status IN ('pending_approval','active')
     AND (TG_OP='INSERT' OR OLD.status IS DISTINCT FROM NEW.status) THEN
    SELECT * INTO v_elig
    FROM public.store_delivery_area_eligibility(NEW.store_id,NEW.delivery_area_fee_id);
    IF NOT FOUND OR NOT coalesce(v_elig.coordinates_configured,false) THEN
      RAISE EXCEPTION 'Restaurant and delivery-area map coordinates must be configured before this area can be requested or activated.';
    END IF;
    IF NOT coalesce(v_elig.is_eligible,false) THEN
      RAISE EXCEPTION 'This delivery area is outside the restaurant radius or excluded by an administrator.';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_enforce_store_service_area_radius ON public.store_service_areas;
CREATE TRIGGER trg_enforce_store_service_area_radius
BEFORE INSERT OR UPDATE OF status ON public.store_service_areas
FOR EACH ROW EXECUTE FUNCTION public.enforce_store_service_area_radius();

-- Recheck both the area's representative centre and the customer's actual pin
-- immediately before an order is inserted. Missing customer pins fall back to
-- the configured area-centre screening calculation.
CREATE OR REPLACE FUNCTION public.enforce_order_delivery_radius()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public,pg_temp
AS $$
DECLARE
  v_store public.stores%ROWTYPE;
  v_address public.customer_addresses%ROWTYPE;
  v_area_id uuid;
  v_area public.delivery_area_fees%ROWTYPE;
  v_elig record;
  v_customer_distance numeric;
BEGIN
  SELECT * INTO v_store FROM public.stores WHERE id=NEW.store_id;
  SELECT * INTO v_address FROM public.customer_addresses WHERE id=NEW.address_id;
  v_area_id:=public.resolve_delivery_area_fee_id(NEW.delivery_area);
  IF v_area_id IS NULL THEN
    RAISE EXCEPTION 'The selected delivery area could not be resolved.';
  END IF;
  SELECT * INTO v_area FROM public.delivery_area_fees WHERE id=v_area_id;
  IF NOT FOUND OR NOT v_area.is_active THEN
    RAISE EXCEPTION 'The selected delivery area is not active.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.store_delivery_area_exclusions x
    WHERE x.store_id=NEW.store_id AND x.delivery_area_fee_id=v_area_id
  ) THEN
    RAISE EXCEPTION 'This restaurant cannot deliver to the selected area.';
  END IF;

  SELECT * INTO v_elig
  FROM public.store_delivery_area_eligibility(NEW.store_id,v_area_id);
  IF coalesce(v_elig.coordinates_configured,false) AND NOT coalesce(v_elig.is_eligible,false) THEN
    RAISE EXCEPTION 'The selected delivery area is outside this restaurant''s approved delivery radius.';
  END IF;

  IF v_store.latitude IS NOT NULL AND v_store.longitude IS NOT NULL
     AND (v_address.latitude IS NULL OR v_address.longitude IS NULL) THEN
    RAISE EXCEPTION 'Add a delivery GPS pin or resolve your written address on the map before placing this order.';
  END IF;

  IF v_store.latitude IS NOT NULL AND v_store.longitude IS NOT NULL
     AND v_address.latitude IS NOT NULL AND v_address.longitude IS NOT NULL THEN
    v_customer_distance:=public.delivery_area_distance_km(
      v_store.latitude,v_store.longitude,v_address.latitude,v_address.longitude
    );
    IF v_customer_distance>v_store.delivery_radius_km THEN
      RAISE EXCEPTION 'The delivery address is % km away, outside this restaurant''s % km delivery radius.',
        round(v_customer_distance,1),v_store.delivery_radius_km;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_enforce_order_delivery_radius ON public.orders;
CREATE TRIGGER trg_enforce_order_delivery_radius
BEFORE INSERT ON public.orders
FOR EACH ROW EXECUTE FUNCTION public.enforce_order_delivery_radius();

-- Keep public storefront and checkout availability aligned with approved coverage
-- and the configured radius. Legacy coverage remains usable until both map
-- coordinates are configured; new requests cannot be made without coordinates.
CREATE OR REPLACE FUNCTION public.store_can_deliver_to_area(p_store_id uuid,p_area text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public,pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.store_service_areas ssa
    JOIN public.delivery_area_fees daf ON daf.id=ssa.delivery_area_fee_id
    JOIN public.stores s ON s.id=ssa.store_id
    JOIN public.merchants m ON m.id=s.merchant_id AND m.verification_status='approved'
    CROSS JOIN LATERAL public.store_delivery_area_eligibility(s.id,daf.id) elig
    WHERE ssa.store_id=p_store_id
      AND daf.id=public.resolve_delivery_area_fee_id(p_area)
      AND daf.is_active=true AND ssa.status='active' AND s.is_published=true
      AND NOT elig.is_excluded
      AND (
        NOT elig.coordinates_configured
        OR elig.is_eligible
      )
  );
$$;

CREATE OR REPLACE FUNCTION public.get_store_service_area_availability(p_area text)
RETURNS TABLE(store_id uuid,is_available boolean)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public,pg_temp
AS $$
  SELECT s.id,(
    coalesce(daf.is_active,false)
    AND EXISTS (
      SELECT 1
      FROM public.store_service_areas ssa
      CROSS JOIN LATERAL public.store_delivery_area_eligibility(s.id,daf.id) elig
      WHERE ssa.store_id=s.id AND ssa.delivery_area_fee_id=daf.id
        AND ssa.status='active'
        AND NOT elig.is_excluded
        AND (
          NOT elig.coordinates_configured
          OR elig.is_eligible
        )
    )
  ) AS is_available
  FROM public.stores s
  JOIN public.merchants m ON m.id=s.merchant_id AND m.verification_status='approved'
  LEFT JOIN public.delivery_area_fees daf
    ON daf.id=public.resolve_delivery_area_fee_id(p_area)
  WHERE s.is_published=true;
$$;

REVOKE ALL ON FUNCTION public.delivery_area_distance_km(numeric,numeric,numeric,numeric) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.store_delivery_area_eligibility(uuid,uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.merchant_update_store_location(uuid,numeric,numeric) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_update_store_location(uuid,numeric,numeric,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_update_store_delivery_radius(uuid,integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_update_delivery_area_centre(uuid,numeric,numeric) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_set_store_delivery_area_exclusion(uuid,uuid,boolean,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_list_store_delivery_radius_settings() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_list_store_delivery_area_configuration_events(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.merchant_get_store_service_areas(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.store_can_deliver_to_area(uuid,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_store_service_area_availability(text) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.merchant_update_store_location(uuid,numeric,numeric) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_update_store_location(uuid,numeric,numeric,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_update_store_delivery_radius(uuid,integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_update_delivery_area_centre(uuid,numeric,numeric) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_set_store_delivery_area_exclusion(uuid,uuid,boolean,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_list_store_delivery_radius_settings() TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_list_store_delivery_area_configuration_events(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.merchant_get_store_service_areas(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.store_can_deliver_to_area(uuid,text) TO anon,authenticated;
GRANT EXECUTE ON FUNCTION public.get_store_service_area_availability(text) TO anon,authenticated;

COMMIT;

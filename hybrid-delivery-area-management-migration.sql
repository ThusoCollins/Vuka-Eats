-- Dash Express hybrid restaurant delivery-area management.
-- Backend migration only. It preserves the existing storefront and dashboard presentation.
-- Apply only after the accompanying implementation has been reviewed and tested.

BEGIN;

-- Existing delivery_area_fees is the canonical area catalogue and fee source.
-- Aliases normalise alternate customer-entered names to those canonical records.
CREATE TABLE IF NOT EXISTS public.delivery_area_aliases (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  delivery_area_fee_id uuid NOT NULL REFERENCES public.delivery_area_fees(id) ON DELETE CASCADE,
  alias_name text NOT NULL CHECK (length(trim(alias_name)) BETWEEN 2 AND 120),
  alias_key text GENERATED ALWAYS AS (
    lower(regexp_replace(trim(alias_name), '[[:space:]]+', ' ', 'g'))
  ) STORED,
  created_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid REFERENCES auth.users(id),
  CONSTRAINT delivery_area_aliases_alias_key_unique UNIQUE (alias_key)
);

CREATE INDEX IF NOT EXISTS delivery_area_aliases_area_idx
  ON public.delivery_area_aliases(delivery_area_fee_id);

CREATE TABLE IF NOT EXISTS public.store_service_areas (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE CASCADE,
  delivery_area_fee_id uuid NOT NULL REFERENCES public.delivery_area_fees(id) ON DELETE RESTRICT,
  status text NOT NULL DEFAULT 'pending_approval'
    CHECK (status IN (
      'pending_approval','active','suspended_pending_review',
      'rejected','removed','restricted_by_admin'
    )),
  is_primary boolean NOT NULL DEFAULT false,
  requested_by uuid REFERENCES auth.users(id),
  requested_at timestamptz NOT NULL DEFAULT now(),
  reviewed_by uuid REFERENCES auth.users(id),
  reviewed_at timestamptz,
  review_note text,
  suspended_by uuid REFERENCES auth.users(id),
  suspended_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT store_service_areas_store_area_unique UNIQUE (store_id, delivery_area_fee_id)
);

CREATE INDEX IF NOT EXISTS store_service_areas_area_status_idx
  ON public.store_service_areas(delivery_area_fee_id,status);
CREATE INDEX IF NOT EXISTS store_service_areas_store_status_idx
  ON public.store_service_areas(store_id,status);

CREATE UNIQUE INDEX IF NOT EXISTS store_service_areas_one_primary_idx
  ON public.store_service_areas(store_id) WHERE is_primary = true AND status = 'active';

CREATE TABLE IF NOT EXISTS public.store_service_area_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_service_area_id uuid NOT NULL REFERENCES public.store_service_areas(id) ON DELETE RESTRICT,
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  delivery_area_fee_id uuid NOT NULL REFERENCES public.delivery_area_fees(id) ON DELETE RESTRICT,
  event_type text NOT NULL CHECK (event_type IN (
    'requested','approved','rejected','owner_suspended',
    'removal_confirmed','restored_by_admin','restricted_by_admin',
    're_requested'
  )),
  previous_status text,
  new_status text NOT NULL,
  actor_user_id uuid REFERENCES auth.users(id),
  actor_role text NOT NULL CHECK (actor_role IN ('merchant','admin','system')),
  reason text,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS store_service_area_events_store_created_idx
  ON public.store_service_area_events(store_id,created_at DESC);

-- Durable merchant notifications. Read state is per recipient.
CREATE TABLE IF NOT EXISTS public.merchant_notifications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  recipient_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE CASCADE,
  notification_type text NOT NULL,
  title text NOT NULL,
  message text NOT NULL,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now(),
  read_at timestamptz
);

CREATE INDEX IF NOT EXISTS merchant_notifications_recipient_created_idx
  ON public.merchant_notifications(recipient_user_id,created_at DESC);

-- Administrator notifications are broadcast records; each administrator has
-- an independent read marker so one administrator cannot clear another's alert.
CREATE TABLE IF NOT EXISTS public.delivery_area_admin_notifications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE CASCADE,
  notification_type text NOT NULL,
  title text NOT NULL,
  message text NOT NULL,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.delivery_area_admin_notification_reads (
  notification_id uuid NOT NULL REFERENCES public.delivery_area_admin_notifications(id) ON DELETE CASCADE,
  admin_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  read_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (notification_id,admin_user_id)
);

CREATE INDEX IF NOT EXISTS delivery_area_admin_notifications_created_idx
  ON public.delivery_area_admin_notifications(created_at DESC);

ALTER TABLE public.delivery_area_aliases ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.store_service_areas ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.store_service_area_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.merchant_notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.delivery_area_admin_notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.delivery_area_admin_notification_reads ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.delivery_area_aliases FROM anon,authenticated;
REVOKE ALL ON public.store_service_areas FROM anon,authenticated;
REVOKE ALL ON public.store_service_area_events FROM anon,authenticated;
REVOKE ALL ON public.merchant_notifications FROM anon,authenticated;
REVOKE ALL ON public.delivery_area_admin_notifications FROM anon,authenticated;
REVOKE ALL ON public.delivery_area_admin_notification_reads FROM anon,authenticated;

-- Stop safely if the legacy fee catalogue contains names that collapse to
-- the same canonical spelling after whitespace/case normalisation.
DO $$
BEGIN
  IF EXISTS (
    SELECT lower(regexp_replace(trim(area_name),'[[:space:]]+',' ','g'))
    FROM public.delivery_area_fees
    GROUP BY lower(regexp_replace(trim(area_name),'[[:space:]]+',' ','g'))
    HAVING count(*)>1
  ) THEN
    RAISE EXCEPTION 'Duplicate delivery-area names exist after normalisation. Resolve them in Delivery fees before applying this migration.';
  END IF;
END;
$$;

-- Grandfather each existing primary store area as active, but only where that
-- area already exists in the central delivery-fee catalogue.
INSERT INTO public.store_service_areas(
  store_id,delivery_area_fee_id,status,is_primary,requested_by,requested_at,review_note
)
SELECT s.id,daf.id,'active',true,NULL,now(),'Existing primary delivery area migrated as active.'
FROM public.stores s
JOIN public.delivery_area_fees daf
  ON lower(regexp_replace(trim(daf.area_name), '[[:space:]]+', ' ', 'g'))=lower(regexp_replace(trim(coalesce(s.delivery_area,'')), '[[:space:]]+', ' ', 'g'))
WHERE nullif(trim(coalesce(s.delivery_area,'')),'') IS NOT NULL
ON CONFLICT (store_id,delivery_area_fee_id) DO NOTHING;

-- Resolve a customer-entered area name to the canonical delivery fee record.
CREATE OR REPLACE FUNCTION public.resolve_delivery_area_fee_id(p_area text)
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT coalesce(
    (
      SELECT daf.id
      FROM public.delivery_area_fees daf
      WHERE lower(regexp_replace(trim(daf.area_name), '[[:space:]]+', ' ', 'g'))=lower(regexp_replace(trim(coalesce(p_area,'')), '[[:space:]]+', ' ', 'g'))
      LIMIT 1
    ),
    (
      SELECT a.delivery_area_fee_id
      FROM public.delivery_area_aliases a
      WHERE a.alias_key=lower(regexp_replace(trim(coalesce(p_area,'')), '[[:space:]]+', ' ', 'g'))
      LIMIT 1
    )
  );
$$;

REVOKE ALL ON FUNCTION public.resolve_delivery_area_fee_id(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.resolve_delivery_area_fee_id(text) TO anon,authenticated;

-- Public, read-only availability check used by the existing storefront and checkout.
CREATE OR REPLACE FUNCTION public.get_store_service_area_availability(p_area text)
RETURNS TABLE(store_id uuid,is_available boolean)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT s.id,
    (
      coalesce(daf.is_active,false)=true
      AND EXISTS (
        SELECT 1 FROM public.store_service_areas ssa
        WHERE ssa.store_id=s.id
          AND ssa.delivery_area_fee_id=daf.id
          AND ssa.status='active'
      )
    ) AS is_available
  FROM public.stores s
  JOIN public.merchants m ON m.id=s.merchant_id AND m.verification_status='approved'
  LEFT JOIN public.delivery_area_fees daf
    ON daf.id=public.resolve_delivery_area_fee_id(p_area)
  WHERE s.is_published=true;
$$;

CREATE OR REPLACE FUNCTION public.store_can_deliver_to_area(p_store_id uuid,p_area text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.store_service_areas ssa
    JOIN public.delivery_area_fees daf ON daf.id=ssa.delivery_area_fee_id
    JOIN public.stores s ON s.id=ssa.store_id
    JOIN public.merchants m ON m.id=s.merchant_id AND m.verification_status='approved'
    WHERE ssa.store_id=p_store_id
      AND daf.id=public.resolve_delivery_area_fee_id(p_area)
      AND daf.is_active=true
      AND ssa.status='active'
      AND s.is_published=true
  );
$$;

REVOKE ALL ON FUNCTION public.get_store_service_area_availability(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.store_can_deliver_to_area(uuid,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_store_service_area_availability(text) TO anon,authenticated;
GRANT EXECUTE ON FUNCTION public.store_can_deliver_to_area(uuid,text) TO anon,authenticated;

-- Administrators maintain aliases so customer spelling variants resolve to one area.
CREATE OR REPLACE FUNCTION public.admin_save_delivery_area_alias(
  p_delivery_area_fee_id uuid,p_alias_name text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE v_id uuid; v_key text;
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;
  IF length(trim(coalesce(p_alias_name,''))) NOT BETWEEN 2 AND 120 THEN
    RAISE EXCEPTION 'Enter a valid delivery-area alias.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.delivery_area_fees WHERE id=p_delivery_area_fee_id) THEN
    RAISE EXCEPTION 'Canonical delivery area not found.';
  END IF;
  v_key:=lower(regexp_replace(trim(p_alias_name),'[[:space:]]+',' ','g'));
  IF EXISTS (SELECT 1 FROM public.delivery_area_fees WHERE lower(regexp_replace(trim(area_name), '[[:space:]]+', ' ', 'g'))=v_key AND id<>p_delivery_area_fee_id) THEN
    RAISE EXCEPTION 'This name is already the canonical name of another delivery area.';
  END IF;
  INSERT INTO public.delivery_area_aliases(delivery_area_fee_id,alias_name,created_by)
  VALUES(p_delivery_area_fee_id,trim(p_alias_name),auth.uid())
  ON CONFLICT(alias_key) DO UPDATE
    SET delivery_area_fee_id=EXCLUDED.delivery_area_fee_id,
        alias_name=EXCLUDED.alias_name
  RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_list_store_service_area_requests()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE v_result jsonb;
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;
  SELECT coalesce(jsonb_agg(row_data ORDER BY requested_at DESC),'[]'::jsonb)
  INTO v_result
  FROM (
    SELECT jsonb_build_object(
      'relationship_id',ssa.id,'store_id',s.id,'store_name',s.name,
      'merchant_id',m.id,'merchant_name',m.trading_name,
      'owner_user_id',m.owner_user_id,'area_id',daf.id,'area_name',daf.area_name,
      'status',ssa.status,'is_primary',ssa.is_primary,
      'requested_at',ssa.requested_at,'suspended_at',ssa.suspended_at,
      'review_note',ssa.review_note,'updated_at',ssa.updated_at
    ) AS row_data,ssa.requested_at
    FROM public.store_service_areas ssa
    JOIN public.stores s ON s.id=ssa.store_id
    JOIN public.merchants m ON m.id=s.merchant_id
    JOIN public.delivery_area_fees daf ON daf.id=ssa.delivery_area_fee_id
    WHERE ssa.status IN ('pending_approval','suspended_pending_review','restricted_by_admin')
  ) requests;
  RETURN v_result;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_list_store_service_area_events(p_store_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE v_result jsonb;
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'id',e.id,'area_name',daf.area_name,'event_type',e.event_type,
    'previous_status',e.previous_status,'new_status',e.new_status,
    'actor_user_id',e.actor_user_id,'actor_role',e.actor_role,
    'reason',e.reason,'created_at',e.created_at
  ) ORDER BY e.created_at DESC),'[]'::jsonb)
  INTO v_result
  FROM public.store_service_area_events e
  JOIN public.delivery_area_fees daf ON daf.id=e.delivery_area_fee_id
  WHERE e.store_id=p_store_id;
  RETURN v_result;
END;
$$;

-- Merchant dashboard data endpoint. It returns the configured area catalogue
-- together with this store's relationship and review status.
CREATE OR REPLACE FUNCTION public.merchant_get_store_service_areas(p_store_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, private, pg_temp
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
    'area_id',daf.id,
    'area_name',daf.area_name,
    'delivery_fee_cents',daf.fee_cents,
    'area_enabled',daf.is_active,
    'status',ssa.status,
    'is_primary',coalesce(ssa.is_primary,false),
    'requested_at',ssa.requested_at,
    'reviewed_at',ssa.reviewed_at,
    'review_note',ssa.review_note
  ) ORDER BY daf.area_name),'[]'::jsonb)
  INTO v_result
  FROM public.delivery_area_fees daf
  LEFT JOIN public.store_service_areas ssa
    ON ssa.delivery_area_fee_id=daf.id AND ssa.store_id=p_store_id;

  RETURN v_result;
END;
$$;

-- Merchant requests an additional area. New coverage is never live until an admin approves it.
CREATE OR REPLACE FUNCTION public.merchant_request_service_area(
  p_store_id uuid,p_delivery_area_fee_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE
  v_area public.delivery_area_fees%ROWTYPE;
  v_relation public.store_service_areas%ROWTYPE;
  v_id uuid;
  v_store_name text;
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.stores s
    JOIN public.merchants m ON m.id=s.merchant_id
    WHERE s.id=p_store_id AND m.owner_user_id=auth.uid()
      AND m.verification_status='approved'
  ) THEN
    RAISE EXCEPTION 'Approved store-owner access required.';
  END IF;

  SELECT * INTO v_area FROM public.delivery_area_fees
  WHERE id=p_delivery_area_fee_id AND is_active=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'Choose an active delivery area.'; END IF;

  SELECT * INTO v_relation FROM public.store_service_areas
  WHERE store_id=p_store_id AND delivery_area_fee_id=p_delivery_area_fee_id
  FOR UPDATE;

  IF FOUND THEN
    IF v_relation.status IN ('active','pending_approval','suspended_pending_review','restricted_by_admin') THEN
      RAISE EXCEPTION 'This delivery area already has a request or an active restriction.';
    END IF;
    UPDATE public.store_service_areas
    SET status='pending_approval',requested_by=auth.uid(),requested_at=now(),
        reviewed_by=NULL,reviewed_at=NULL,review_note=NULL,
        suspended_by=NULL,suspended_at=NULL,updated_at=now()
    WHERE id=v_relation.id RETURNING id INTO v_id;
    INSERT INTO public.store_service_area_events(
      store_service_area_id,store_id,delivery_area_fee_id,event_type,
      previous_status,new_status,actor_user_id,actor_role
    ) VALUES(v_relation.id,p_store_id,p_delivery_area_fee_id,'re_requested',
      v_relation.status,'pending_approval',auth.uid(),'merchant');
  ELSE
    INSERT INTO public.store_service_areas(
      store_id,delivery_area_fee_id,status,requested_by,requested_at
    ) VALUES(p_store_id,p_delivery_area_fee_id,'pending_approval',auth.uid(),now())
    RETURNING id INTO v_id;
    INSERT INTO public.store_service_area_events(
      store_service_area_id,store_id,delivery_area_fee_id,event_type,
      previous_status,new_status,actor_user_id,actor_role
    ) VALUES(v_id,p_store_id,p_delivery_area_fee_id,'requested',
      NULL,'pending_approval',auth.uid(),'merchant');
  END IF;

  SELECT name INTO v_store_name FROM public.stores WHERE id=p_store_id;
  INSERT INTO public.delivery_area_admin_notifications(
    store_id,notification_type,title,message,metadata
  ) VALUES(
    p_store_id,'service_area_request','New delivery-area request',
    coalesce(v_store_name,'A restaurant')||' requested permission to serve '||v_area.area_name||'.',
    jsonb_build_object('store_id',p_store_id,'area_id',p_delivery_area_fee_id,'area_name',v_area.area_name,'status','pending_approval')
  );
  RETURN v_id;
END;
$$;

-- Owner suspension is immediate. Existing orders are unaffected.
CREATE OR REPLACE FUNCTION public.merchant_suspend_service_area(
  p_store_id uuid,p_delivery_area_fee_id uuid,p_reason text DEFAULT NULL
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE
  v_relation public.store_service_areas%ROWTYPE;
  v_area_name text;
  v_store_name text;
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.stores s
    JOIN public.merchants m ON m.id=s.merchant_id
    WHERE s.id=p_store_id AND m.owner_user_id=auth.uid()
      AND m.verification_status='approved'
  ) THEN
    RAISE EXCEPTION 'Approved store-owner access required.';
  END IF;

  SELECT * INTO v_relation FROM public.store_service_areas
  WHERE store_id=p_store_id AND delivery_area_fee_id=p_delivery_area_fee_id
    AND status='active'
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Only an active delivery area can be suspended.'; END IF;

  UPDATE public.store_service_areas
  SET status='suspended_pending_review',suspended_by=auth.uid(),
      suspended_at=now(),updated_at=now()
  WHERE id=v_relation.id;

  SELECT area_name INTO v_area_name FROM public.delivery_area_fees WHERE id=p_delivery_area_fee_id;
  SELECT name INTO v_store_name FROM public.stores WHERE id=p_store_id;

  INSERT INTO public.store_service_area_events(
    store_service_area_id,store_id,delivery_area_fee_id,event_type,
    previous_status,new_status,actor_user_id,actor_role,reason
  ) VALUES(v_relation.id,p_store_id,p_delivery_area_fee_id,'owner_suspended',
    'active','suspended_pending_review',auth.uid(),'merchant',nullif(trim(coalesce(p_reason,'')), ''));

  INSERT INTO public.delivery_area_admin_notifications(
    store_id,notification_type,title,message,metadata
  ) VALUES(
    p_store_id,'service_area_suspended','Restaurant suspended a delivery area',
    coalesce(v_store_name,'A restaurant')||' immediately stopped serving '||coalesce(v_area_name,'a delivery area')||'. Administrator review is required.',
    jsonb_build_object('store_id',p_store_id,'area_id',p_delivery_area_fee_id,'area_name',v_area_name,'reason',nullif(trim(coalesce(p_reason,'')),''),'status','suspended_pending_review')
  );
  RETURN true;
END;
$$;

-- Administrator decisions. Restoration is an administrator authority and does
-- not require renewed owner consent. Every decision is auditable.
CREATE OR REPLACE FUNCTION public.admin_review_store_service_area(
  p_store_id uuid,
  p_delivery_area_fee_id uuid,
  p_decision text,
  p_reason text DEFAULT NULL
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE
  v_relation public.store_service_areas%ROWTYPE;
  v_area_name text;
  v_store_name text;
  v_owner_user_id uuid;
  v_new_status text;
  v_event_type text;
  v_notification_type text;
  v_title text;
  v_message text;
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;
  IF p_decision NOT IN ('approve','reject','confirm_removal','restore','restrict') THEN
    RAISE EXCEPTION 'Invalid delivery-area review decision.';
  END IF;
  IF length(trim(coalesce(p_reason,'')))>500 THEN
    RAISE EXCEPTION 'Review reason must be 500 characters or fewer.';
  END IF;

  SELECT * INTO v_relation
  FROM public.store_service_areas
  WHERE store_id=p_store_id AND delivery_area_fee_id=p_delivery_area_fee_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Restaurant delivery-area request not found.'; END IF;

  SELECT area_name INTO v_area_name FROM public.delivery_area_fees WHERE id=p_delivery_area_fee_id;
  SELECT s.name,m.owner_user_id INTO v_store_name,v_owner_user_id
  FROM public.stores s JOIN public.merchants m ON m.id=s.merchant_id
  WHERE s.id=p_store_id;

  IF p_decision='approve' THEN
    IF v_relation.status<>'pending_approval' THEN RAISE EXCEPTION 'Only pending additions can be approved.'; END IF;
    IF NOT EXISTS (SELECT 1 FROM public.delivery_area_fees WHERE id=p_delivery_area_fee_id AND is_active=true) THEN
      RAISE EXCEPTION 'The delivery area itself is disabled. Enable the area before approving restaurant coverage.';
    END IF;
    v_new_status:='active';v_event_type:='approved';
    v_notification_type:='service_area_approved';v_title:='Delivery area approved';
    v_message:='Dash Express approved delivery coverage for '||v_area_name||'.';
  ELSIF p_decision='reject' THEN
    IF v_relation.status<>'pending_approval' THEN RAISE EXCEPTION 'Only pending additions can be rejected.'; END IF;
    v_new_status:='rejected';v_event_type:='rejected';
    v_notification_type:='service_area_rejected';v_title:='Delivery area request declined';
    v_message:='Dash Express did not approve delivery coverage for '||v_area_name||'.';
  ELSIF p_decision='confirm_removal' THEN
    IF v_relation.status<>'suspended_pending_review' THEN RAISE EXCEPTION 'Only suspended areas can have their removal confirmed.'; END IF;
    v_new_status:='removed';v_event_type:='removal_confirmed';
    v_notification_type:='service_area_removal_confirmed';v_title:='Delivery area removal confirmed';
    v_message:='Dash Express confirmed that your restaurant no longer serves '||v_area_name||'.';
  ELSIF p_decision='restore' THEN
    IF v_relation.status NOT IN ('suspended_pending_review','restricted_by_admin') THEN
      RAISE EXCEPTION 'Only suspended or restricted areas can be restored.';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.delivery_area_fees WHERE id=p_delivery_area_fee_id AND is_active=true) THEN
      RAISE EXCEPTION 'The delivery area itself is disabled. Activate the area before restoring restaurant coverage.';
    END IF;
    v_new_status:='active';v_event_type:='restored_by_admin';
    v_notification_type:='service_area_restored';v_title:='Delivery area restored';
    v_message:='Dash Express restored delivery coverage for '||v_area_name||'. Your restaurant can receive new orders from this area.';
  ELSE
    IF v_relation.status='removed' THEN RAISE EXCEPTION 'A removed area cannot be restricted.'; END IF;
    v_new_status:='restricted_by_admin';v_event_type:='restricted_by_admin';
    v_notification_type:='service_area_restricted';v_title:='Delivery area restricted';
    v_message:='Dash Express has restricted delivery coverage for '||v_area_name||'.';
  END IF;

  UPDATE public.store_service_areas
  SET status=v_new_status,reviewed_by=auth.uid(),reviewed_at=now(),
      review_note=nullif(trim(coalesce(p_reason,'')),''),updated_at=now()
  WHERE id=v_relation.id;

  INSERT INTO public.store_service_area_events(
    store_service_area_id,store_id,delivery_area_fee_id,event_type,
    previous_status,new_status,actor_user_id,actor_role,reason
  ) VALUES(v_relation.id,p_store_id,p_delivery_area_fee_id,v_event_type,
    v_relation.status,v_new_status,auth.uid(),'admin',nullif(trim(coalesce(p_reason,'')),''));

  INSERT INTO public.merchant_notifications(
    recipient_user_id,store_id,notification_type,title,message,metadata
  ) VALUES(
    v_owner_user_id,p_store_id,v_notification_type,v_title,v_message,
    jsonb_build_object('store_id',p_store_id,'area_id',p_delivery_area_fee_id,'area_name',v_area_name,'status',v_new_status,'administrator_id',auth.uid(),'reason',nullif(trim(coalesce(p_reason,'')),''))
  );

  RETURN true;
END;
$$;

CREATE OR REPLACE FUNCTION public.merchant_get_notifications()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE v_result jsonb;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required.'; END IF;
  SELECT coalesce(jsonb_agg(row_data ORDER BY created_at DESC),'[]'::jsonb)
  INTO v_result
  FROM (
    SELECT jsonb_build_object(
      'id',id,'type',notification_type,'title',title,'message',message,
      'metadata',metadata,'created_at',created_at,'read_at',read_at
    ) AS row_data,created_at
    FROM public.merchant_notifications
    WHERE recipient_user_id=auth.uid()
    ORDER BY created_at DESC LIMIT 50
  ) n;
  RETURN v_result;
END;
$$;

CREATE OR REPLACE FUNCTION public.merchant_mark_notification_read(p_notification_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required.'; END IF;
  UPDATE public.merchant_notifications SET read_at=coalesce(read_at,now())
  WHERE id=p_notification_id AND recipient_user_id=auth.uid();
  RETURN FOUND;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_get_delivery_area_notifications()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
DECLARE v_result jsonb;
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;
  SELECT coalesce(jsonb_agg(row_data ORDER BY created_at DESC),'[]'::jsonb)
  INTO v_result
  FROM (
    SELECT jsonb_build_object(
      'id',n.id,'store_id',n.store_id,'type',n.notification_type,
      'title',n.title,'message',n.message,'metadata',n.metadata,
      'created_at',n.created_at,'read_at',r.read_at
    ) AS row_data,n.created_at
    FROM public.delivery_area_admin_notifications n
    LEFT JOIN public.delivery_area_admin_notification_reads r
      ON r.notification_id=n.id AND r.admin_user_id=auth.uid()
    ORDER BY n.created_at DESC LIMIT 100
  ) rows;
  RETURN v_result;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_mark_delivery_area_notification_read(p_notification_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;
  INSERT INTO public.delivery_area_admin_notification_reads(notification_id,admin_user_id)
  SELECT p_notification_id,auth.uid()
  WHERE EXISTS (SELECT 1 FROM public.delivery_area_admin_notifications WHERE id=p_notification_id)
  ON CONFLICT(notification_id,admin_user_id) DO NOTHING;
  RETURN FOUND;
END;
$$;

-- Keep the existing central per-area fee model, while allowing canonical aliases.
CREATE OR REPLACE FUNCTION public.get_checkout_fee_quote(
  p_area text,p_subtotal_cents integer
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_delivery_fee integer;
  v_service_fee integer := 1000;
BEGIN
  IF p_subtotal_cents IS NULL OR p_subtotal_cents < 0 THEN
    RAISE EXCEPTION 'Invalid food subtotal.';
  END IF;
  SELECT fee_cents INTO v_delivery_fee
  FROM public.delivery_area_fees
  WHERE id=public.resolve_delivery_area_fee_id(p_area) AND is_active=true
  LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'Delivery has not been configured for this area yet.'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.platform_financial_settings WHERE singleton=true) THEN
    RAISE EXCEPTION 'Dash Express financial settings have not been configured.';
  END IF;
  RETURN jsonb_build_object(
    'food_subtotal_cents',p_subtotal_cents,
    'service_fee_basis_points',0,
    'service_fee_cents',v_service_fee,
    'delivery_fee_cents',v_delivery_fee,
    'total_cents',p_subtotal_cents+v_service_fee+v_delivery_fee
  );
END;
$$;

-- Preserve the latest production checkout implementation (including hashed
-- delivery PIN, tracking token, stock locking and order-event creation), changing
-- only the service-area eligibility and canonical delivery-fee lookup.
CREATE OR REPLACE FUNCTION public.place_customer_order(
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
SET search_path = public, extensions, pg_temp
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_store_id uuid;
  v_store public.stores%ROWTYPE;
  v_product public.products%ROWTYPE;
  v_item jsonb;
  v_lines jsonb := '[]'::jsonb;
  v_qty integer;
  v_product_id uuid;
  v_subtotal integer := 0;
  v_delivery_fee integer := 0;
  v_address_id uuid;
  v_order_id uuid;
  v_order_number bigint;
  v_token uuid;
  v_random bytea := gen_random_bytes(4);
  v_pin text := lpad(mod(
    get_byte(v_random,0)::bigint*16777216 + get_byte(v_random,1)::bigint*65536 +
    get_byte(v_random,2)::bigint*256 + get_byte(v_random,3)::bigint,1000000
  )::text,6,'0');
  v_pin_hash text;
  v_area_fee_id uuid;
  v_store_service_area_id uuid;
  v_name text := trim(coalesce(p_customer_name,''));
  v_phone text := trim(coalesce(p_customer_phone,''));
  v_email text := nullif(trim(coalesce(p_customer_email,'')),'');
BEGIN
  IF length(v_name) NOT BETWEEN 2 AND 120 THEN RAISE EXCEPTION 'Enter the recipient name.'; END IF;
  IF length(v_phone) NOT BETWEEN 7 AND 30 THEN RAISE EXCEPTION 'Enter a valid mobile number.'; END IF;
  IF length(trim(coalesce(p_address_line,''))) NOT BETWEEN 5 AND 300 THEN RAISE EXCEPTION 'Enter the delivery address.'; END IF;
  IF length(trim(coalesce(p_delivery_area,''))) NOT BETWEEN 2 AND 120 THEN RAISE EXCEPTION 'Enter the delivery area.'; END IF;
  IF coalesce(jsonb_typeof(p_items),'') <> 'array' OR jsonb_array_length(p_items) NOT BETWEEN 1 AND 30 THEN
    RAISE EXCEPTION 'Your basket is empty or contains too many items.';
  END IF;

  v_area_fee_id := public.resolve_delivery_area_fee_id(p_delivery_area);
  IF v_area_fee_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.delivery_area_fees
    WHERE id=v_area_fee_id AND is_active=true
  ) THEN
    RAISE EXCEPTION 'Delivery is not configured for the selected area.';
  END IF;

  IF v_user_id IS NOT NULL THEN
    INSERT INTO public.users(id,email,phone,full_name,role)
    VALUES(v_user_id,coalesce(v_email,auth.jwt()->>'email'),v_phone,v_name,'customer')
    ON CONFLICT (id) DO UPDATE
      SET email=coalesce(EXCLUDED.email,public.users.email),
          phone=coalesce(EXCLUDED.phone,public.users.phone),
          full_name=EXCLUDED.full_name;
  END IF;

  FOR v_item IN SELECT value FROM jsonb_array_elements(p_items)
  LOOP
    v_product_id := (v_item->>'product_id')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    IF v_qty NOT BETWEEN 1 AND 20 THEN RAISE EXCEPTION 'Each item quantity must be between 1 and 20.'; END IF;

    SELECT p.* INTO v_product FROM public.products p WHERE p.id=v_product_id FOR UPDATE;
    IF NOT FOUND OR NOT v_product.is_available THEN
      RAISE EXCEPTION 'One of the selected menu items is no longer available. Refresh your basket.';
    END IF;
    IF v_product.stock_quantity IS NOT NULL AND v_product.stock_quantity < v_qty THEN
      RAISE EXCEPTION 'There is not enough stock for %.',v_product.name;
    END IF;

    IF v_store_id IS NULL THEN
      v_store_id := v_product.store_id;
      SELECT * INTO v_store FROM public.stores WHERE id=v_store_id FOR UPDATE;
      IF NOT FOUND OR NOT v_store.is_published OR NOT v_store.is_open THEN
        RAISE EXCEPTION 'This food business is not currently accepting orders.';
      END IF;
      SELECT ssa.id INTO v_store_service_area_id
      FROM public.store_service_areas ssa
      WHERE ssa.store_id=v_store_id
        AND ssa.delivery_area_fee_id=v_area_fee_id
        AND ssa.status='active'
      FOR UPDATE;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'This food business does not deliver to the selected area.';
      END IF;
      SELECT fee_cents INTO v_delivery_fee
      FROM public.delivery_area_fees
      WHERE id=v_area_fee_id AND is_active=true;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Delivery is not configured for the selected area.';
      END IF;
    ELSIF v_product.store_id <> v_store_id THEN
      RAISE EXCEPTION 'An order can only contain items from one food business.';
    END IF;

    v_subtotal := v_subtotal + (v_product.price_cents*v_qty);
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'product_id',v_product.id,'name',v_product.name,'price_cents',v_product.price_cents,
      'quantity',v_qty,'line_total_cents',v_product.price_cents*v_qty
    ));
  END LOOP;

  v_pin_hash := crypt(v_pin,gen_salt('bf',10));
  INSERT INTO public.customer_addresses(user_id,recipient_name,phone,address_line,city,delivery_instructions,latitude,longitude)
  VALUES(v_user_id,v_name,v_phone,trim(p_address_line),trim(p_delivery_area),
    nullif(trim(coalesce(p_delivery_instructions,'')),''),p_latitude,p_longitude)
  RETURNING id INTO v_address_id;

  v_token := gen_random_uuid();
  INSERT INTO public.orders(
    customer_id,store_id,address_id,status,currency,subtotal_cents,delivery_fee_cents,
    service_fee_cents,total_cents,customer_note,guest_name,guest_phone,guest_email,
    guest_access_token,delivery_area,delivery_instructions,delivery_pin_hash,delivery_pin
  ) VALUES (
    v_user_id,v_store_id,v_address_id,'placed','ZAR',v_subtotal,v_delivery_fee,0,
    v_subtotal+v_delivery_fee,nullif(trim(coalesce(p_customer_note,'')),''),
    v_name,v_phone,v_email,v_token,trim(p_delivery_area),
    nullif(trim(coalesce(p_delivery_instructions,'')),''),v_pin_hash,v_pin
  ) RETURNING id,order_number INTO v_order_id,v_order_number;

  FOR v_item IN SELECT value FROM jsonb_array_elements(v_lines)
  LOOP
    INSERT INTO public.order_items(order_id,product_id,product_name_snapshot,unit_price_cents,quantity,line_total_cents)
    VALUES(v_order_id,(v_item->>'product_id')::uuid,v_item->>'name',
      (v_item->>'price_cents')::integer,(v_item->>'quantity')::integer,(v_item->>'line_total_cents')::integer);
    UPDATE public.products SET stock_quantity=stock_quantity-(v_item->>'quantity')::integer
    WHERE id=(v_item->>'product_id')::uuid AND stock_quantity IS NOT NULL;
  END LOOP;

  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  VALUES(v_order_id,v_user_id,NULL,'placed','Customer placed the order.');

  RETURN jsonb_build_object(
    'order_id',v_order_id,'order_number',v_order_number,'tracking_token',v_token,
    'delivery_pin',v_pin,'status','placed','subtotal_cents',v_subtotal,
    'delivery_fee_cents',v_delivery_fee,'total_cents',v_subtotal+v_delivery_fee
  );
END;
$$;

REVOKE ALL ON FUNCTION public.place_customer_order(text,text,text,text,text,text,numeric,numeric,jsonb,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.place_customer_order(text,text,text,text,text,text,numeric,numeric,jsonb,text) TO anon,authenticated;

REVOKE ALL ON FUNCTION public.get_checkout_fee_quote(text,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_checkout_fee_quote(text,integer) TO anon,authenticated;

REVOKE ALL ON FUNCTION public.merchant_get_store_service_areas(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.merchant_request_service_area(uuid,uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.merchant_suspend_service_area(uuid,uuid,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_review_store_service_area(uuid,uuid,text,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_save_delivery_area_alias(uuid,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_list_store_service_area_requests() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_list_store_service_area_events(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.merchant_get_notifications() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.merchant_mark_notification_read(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_get_delivery_area_notifications() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_mark_delivery_area_notification_read(uuid) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.merchant_get_store_service_areas(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.merchant_request_service_area(uuid,uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.merchant_suspend_service_area(uuid,uuid,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_review_store_service_area(uuid,uuid,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_save_delivery_area_alias(uuid,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_list_store_service_area_requests() TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_list_store_service_area_events(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.merchant_get_notifications() TO authenticated;
GRANT EXECUTE ON FUNCTION public.merchant_mark_notification_read(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_get_delivery_area_notifications() TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_mark_delivery_area_notification_read(uuid) TO authenticated;

COMMIT;

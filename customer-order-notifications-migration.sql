-- Dash Express customer in-app order updates
-- Apply in Supabase SQL Editor after order-timeline-restoration-migration.sql.

CREATE OR REPLACE FUNCTION public.get_my_customer_notifications()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_notifications jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sign in required.';
  END IF;

  SELECT coalesce(jsonb_agg(notification ORDER BY event_created_at DESC), '[]'::jsonb)
  INTO v_notifications
  FROM (
    SELECT
      jsonb_build_object(
        'event_id', oe.id,
        'order_number', o.order_number,
        'store_name', s.name,
        'status', oe.to_status::text,
        'note', oe.note,
        'created_at', oe.created_at
      ) AS notification,
      oe.created_at AS event_created_at
    FROM public.order_events oe
    JOIN public.orders o ON o.id = oe.order_id
    JOIN public.stores s ON s.id = o.store_id
    WHERE o.customer_id = auth.uid()
    ORDER BY oe.created_at DESC
    LIMIT 30
  ) customer_updates;

  RETURN v_notifications;
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_customer_notifications() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_customer_notifications() TO authenticated;

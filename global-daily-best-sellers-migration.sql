-- Dash Express: make daily best sellers global across all delivery areas.
-- Passing NULL for p_delivery_area_key returns today's best sellers across every published, open store.
CREATE OR REPLACE FUNCTION public.get_daily_best_sellers(
  p_delivery_area_key text DEFAULT NULL,
  p_limit integer DEFAULT 8
)
RETURNS TABLE(product_id uuid, units_sold bigint)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  WITH local_day AS (
    SELECT date_trunc('day', now() AT TIME ZONE 'Africa/Johannesburg')
      AT TIME ZONE 'Africa/Johannesburg' AS starts_at
  )
  SELECT oi.product_id, sum(oi.quantity)::bigint AS units_sold
  FROM public.orders AS o
  JOIN public.order_items AS oi ON oi.order_id = o.id
  JOIN public.products AS p ON p.id = oi.product_id
  JOIN public.stores AS s ON s.id = o.store_id
  JOIN public.merchants AS m ON m.id = s.merchant_id AND m.verification_status = 'approved'
  CROSS JOIN local_day AS d
  WHERE (p_delivery_area_key IS NULL OR s.delivery_area_key = lower(regexp_replace(trim(p_delivery_area_key), '\\s+', ' ', 'g')))
    AND s.is_published = true AND s.is_open = true AND p.is_available = true
    AND o.created_at >= d.starts_at AND o.created_at < d.starts_at + interval '1 day'
    AND o.status::text NOT IN ('cancelled', 'failed')
  GROUP BY oi.product_id ORDER BY units_sold DESC, oi.product_id
  LIMIT greatest(1, least(coalesce(p_limit, 8), 20));
$$;
REVOKE ALL ON FUNCTION public.get_daily_best_sellers(text, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_daily_best_sellers(text, integer) TO anon, authenticated;
COMMENT ON FUNCTION public.get_daily_best_sellers(text, integer) IS
  'Returns aggregate units ordered today in Africa/Johannesburg across all areas when the area argument is NULL; excludes cancelled and failed orders.';

-- Dash Express: initial Vhembe delivery-area catalogue.
-- Adds the requested area names without inventing delivery fees or map centres.
-- New entries are inactive until an administrator sets the fee, places the centre pin,
-- and deliberately activates each area in Delivery-area management.
BEGIN;

INSERT INTO public.delivery_area_fees (area_name, fee_cents, is_active)
SELECT seed.area_name, 0, false
FROM (VALUES
  ('Thohoyandou'),
  ('Vuwani'),
  ('Vyeboom'),
  ('Maungani'),
  ('Ngovhela'),
  ('Golgotha'),
  ('Muledane'),
  ('Maniini'),
  ('Ramukhuba'),
  ('Tshivhazwaulu'),
  ('Tshivhulana')
) AS seed(area_name)
WHERE NOT EXISTS (
  SELECT 1
  FROM public.delivery_area_fees existing
  WHERE lower(trim(existing.area_name)) = lower(trim(seed.area_name))
);

COMMIT;

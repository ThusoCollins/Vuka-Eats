-- Dash Express merchant dashboard and menu management
-- Apply after the existing database, merchant onboarding, and public listings migrations.

CREATE OR REPLACE FUNCTION public.merchant_owns_store(p_store_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.stores s
    JOIN public.merchants m ON m.id = s.merchant_id
    WHERE s.id = p_store_id
      AND m.owner_user_id = auth.uid()
      AND m.verification_status = 'approved'
  );
$$;

REVOKE ALL ON FUNCTION public.merchant_owns_store(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.merchant_owns_store(uuid) TO authenticated;

ALTER TABLE public.merchants ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Merchant owners can view their merchant record" ON public.merchants;
CREATE POLICY "Merchant owners can view their merchant record"
ON public.merchants FOR SELECT TO authenticated
USING (owner_user_id = auth.uid());

GRANT SELECT ON public.merchants TO authenticated;

ALTER TABLE public.stores ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Merchant owners can view their stores" ON public.stores;
CREATE POLICY "Merchant owners can view their stores"
ON public.stores FOR SELECT TO authenticated
USING (public.merchant_owns_store(id));

DROP POLICY IF EXISTS "Merchant owners can update their store details" ON public.stores;
CREATE POLICY "Merchant owners can update their store details"
ON public.stores FOR UPDATE TO authenticated
USING (public.merchant_owns_store(id))
WITH CHECK (public.merchant_owns_store(id));

-- Merchants may edit operational details, but cannot publish or change ownership.
REVOKE UPDATE ON public.stores FROM authenticated;
GRANT UPDATE (name, description, category, address, phone, is_open)
ON public.stores TO authenticated;

ALTER TABLE public.products ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Merchant owners can view their products" ON public.products;
CREATE POLICY "Merchant owners can view their products"
ON public.products FOR SELECT TO authenticated
USING (public.merchant_owns_store(store_id));

DROP POLICY IF EXISTS "Merchant owners can add products to their stores" ON public.products;
CREATE POLICY "Merchant owners can add products to their stores"
ON public.products FOR INSERT TO authenticated
WITH CHECK (public.merchant_owns_store(store_id));

DROP POLICY IF EXISTS "Merchant owners can update their products" ON public.products;
CREATE POLICY "Merchant owners can update their products"
ON public.products FOR UPDATE TO authenticated
USING (public.merchant_owns_store(store_id))
WITH CHECK (public.merchant_owns_store(store_id));

DROP POLICY IF EXISTS "Merchant owners can delete their products" ON public.products;
CREATE POLICY "Merchant owners can delete their products"
ON public.products FOR DELETE TO authenticated
USING (public.merchant_owns_store(store_id));

GRANT SELECT, INSERT, UPDATE, DELETE ON public.products TO authenticated;
GRANT SELECT ON public.product_categories TO authenticated;

-- Ensure the menu editor has standard Dash Express food categories.
INSERT INTO public.product_categories (name, slug)
VALUES
  ('Burgers and fast food', 'burgers-fast-food'),
  ('Pizza', 'pizza'),
  ('Chicken', 'chicken'),
  ('Traditional meals', 'traditional-meals'),
  ('Kota and local takeaways', 'kota-local'),
  ('Drinks and desserts', 'drinks-desserts'),
  ('Bakery', 'bakery'),
  ('Other prepared food', 'other-prepared-food')
ON CONFLICT (slug) DO NOTHING;

-- Publicly readable product photos; uploads and mutations are restricted to
-- the authenticated owner and the store ID encoded in the object path:
-- <auth-user-id>/<store-id>/<filename>
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'merchant-product-images',
  'merchant-product-images',
  true,
  5242880,
  ARRAY['image/jpeg','image/png','image/webp']
)
ON CONFLICT (id) DO UPDATE SET
  public = true,
  file_size_limit = 5242880,
  allowed_mime_types = ARRAY['image/jpeg','image/png','image/webp'];

DROP POLICY IF EXISTS "Public can view merchant product images" ON storage.objects;
CREATE POLICY "Public can view merchant product images"
ON storage.objects FOR SELECT TO anon, authenticated
USING (bucket_id = 'merchant-product-images');

DROP POLICY IF EXISTS "Merchant owners can upload product images" ON storage.objects;
CREATE POLICY "Merchant owners can upload product images"
ON storage.objects FOR INSERT TO authenticated
WITH CHECK (
  bucket_id = 'merchant-product-images'
  AND (storage.foldername(name))[1] = auth.uid()::text
  AND public.merchant_owns_store(((storage.foldername(name))[2])::uuid)
);

DROP POLICY IF EXISTS "Merchant owners can update product images" ON storage.objects;
CREATE POLICY "Merchant owners can update product images"
ON storage.objects FOR UPDATE TO authenticated
USING (
  bucket_id = 'merchant-product-images'
  AND (storage.foldername(name))[1] = auth.uid()::text
  AND public.merchant_owns_store(((storage.foldername(name))[2])::uuid)
)
WITH CHECK (
  bucket_id = 'merchant-product-images'
  AND (storage.foldername(name))[1] = auth.uid()::text
  AND public.merchant_owns_store(((storage.foldername(name))[2])::uuid)
);

DROP POLICY IF EXISTS "Merchant owners can delete product images" ON storage.objects;
CREATE POLICY "Merchant owners can delete product images"
ON storage.objects FOR DELETE TO authenticated
USING (
  bucket_id = 'merchant-product-images'
  AND (storage.foldername(name))[1] = auth.uid()::text
  AND public.merchant_owns_store(((storage.foldername(name))[2])::uuid)
);

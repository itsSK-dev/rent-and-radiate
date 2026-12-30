DROP POLICY IF EXISTS "Anyone can view active categories" ON public.product_categories;
DROP POLICY IF EXISTS "Anyone can view categories" ON public.product_categories;
CREATE POLICY "Anyone can view categories" ON public.product_categories
  FOR SELECT TO public
  USING (true);
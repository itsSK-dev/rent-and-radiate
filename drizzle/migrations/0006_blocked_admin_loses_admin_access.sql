CREATE OR REPLACE FUNCTION public.has_role(_user_id uuid, _role public.app_role)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT COALESCE(
    (
      _user_id IS NOT DISTINCT FROM auth.uid()
      OR (auth.uid() IS NULL AND COALESCE(auth.role(), '') NOT IN ('anon', 'authenticated'))
    )
    AND _user_id IS NOT NULL
    AND EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = _user_id AND role = _role)
    AND NOT (
      _role = 'admin'::public.app_role
      AND EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = _user_id AND p.blocked IS TRUE)
    ),
    false)
$function$;
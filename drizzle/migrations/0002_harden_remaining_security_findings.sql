-- ===== has_role: only your own role, or trusted backend =====
CREATE OR REPLACE FUNCTION public.has_role(_user_id uuid, _role public.app_role)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT (
      _user_id = auth.uid()
      OR (auth.uid() IS NULL AND COALESCE(auth.role(), '') NOT IN ('anon', 'authenticated'))
    )
    AND EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = _user_id AND role = _role)
$function$;

-- ===== commission lookup: backend only =====
REVOKE EXECUTE ON FUNCTION public.get_effective_commission(uuid) FROM PUBLIC, anon, authenticated;

-- ===== delivery partner visibility requires an approved partner + live assignment =====
CREATE OR REPLACE FUNCTION public.is_delivery_partner_for_rental(_rental_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.delivery_assignments da
    JOIN public.delivery_partners dp ON dp.id = da.partner_id
    WHERE da.rental_id = _rental_id
      AND dp.user_id = auth.uid()
      AND dp.status = 'approved'
      AND da.status NOT IN ('cancelled'::public.delivery_assignment_status, 'rejected'::public.delivery_assignment_status)
  );
$function$;

CREATE OR REPLACE FUNCTION public.can_view_customer_profile(_profile_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.rentals r
    JOIN public.stores s ON s.id = r.store_id
    WHERE r.customer_id = _profile_id AND s.owner_id = auth.uid()
  ) OR EXISTS (
    SELECT 1 FROM public.rentals r
    JOIN public.delivery_assignments da ON da.rental_id = r.id
    JOIN public.delivery_partners dp ON dp.id = da.partner_id
    WHERE r.customer_id = _profile_id AND dp.user_id = auth.uid()
      AND dp.status = 'approved'
      AND da.status NOT IN ('cancelled'::public.delivery_assignment_status, 'rejected'::public.delivery_assignment_status)
  );
$function$;

DROP POLICY IF EXISTS "earnings read own or admin" ON public.delivery_earnings;
CREATE POLICY "earnings read own or admin" ON public.delivery_earnings
  FOR SELECT TO authenticated
  USING (
    (select public.has_role((select auth.uid()), 'admin'::public.app_role))
    OR partner_id IN (
      SELECT dp.id FROM public.delivery_partners dp
      WHERE dp.user_id = (select auth.uid()) AND dp.status = 'approved'
    )
  );

-- ===== delivery assignments: partners move their own delivery forward only =====
CREATE OR REPLACE FUNCTION public.guard_assignment_partner_updates()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_caller uuid := auth.uid();
  v_partner_status public.delivery_partner_status;
  v_ok boolean;
BEGIN
  IF v_caller IS NULL OR COALESCE(public.has_role(v_caller, 'admin'::public.app_role), false) THEN
    RETURN NEW;
  END IF;

  SELECT dp.status INTO v_partner_status
    FROM public.delivery_partners dp
   WHERE dp.id = OLD.partner_id AND dp.user_id = v_caller;
  -- Not the partner acting on their own assignment (e.g. system cascades): leave alone.
  IF NOT FOUND THEN RETURN NEW; END IF;

  IF v_partner_status <> 'approved'::public.delivery_partner_status THEN
    RAISE EXCEPTION 'Your delivery partner account is not approved.' USING ERRCODE = '42501';
  END IF;

  IF NEW.rental_id IS DISTINCT FROM OLD.rental_id OR NEW.partner_id IS DISTINCT FROM OLD.partner_id THEN
    RAISE EXCEPTION 'A delivery cannot be moved to another order or partner.' USING ERRCODE = '42501';
  END IF;

  IF NEW.status IS DISTINCT FROM OLD.status THEN
    v_ok := CASE OLD.status::text
      WHEN 'broadcast'        THEN NEW.status::text IN ('accepted','rejected')
      WHEN 'accepted'         THEN NEW.status::text IN ('picked_up')
      WHEN 'picked_up'        THEN NEW.status::text IN ('out_for_delivery','delivered')
      WHEN 'out_for_delivery' THEN NEW.status::text IN ('delivered')
      WHEN 'delivered'        THEN NEW.status::text IN ('return_picked_up')
      WHEN 'return_scheduled' THEN NEW.status::text IN ('return_picked_up')
      WHEN 'return_picked_up' THEN NEW.status::text IN ('returned_to_store')
      ELSE false END;
    IF NOT v_ok THEN
      RAISE EXCEPTION 'This delivery cannot move from % to %.', OLD.status, NEW.status USING ERRCODE = '42501';
    END IF;
  ELSE
    -- No status change: partners may not rewrite recorded timestamps.
    NEW.accepted_at := OLD.accepted_at; NEW.picked_up_at := OLD.picked_up_at;
    NEW.delivered_at := OLD.delivered_at; NEW.return_picked_up_at := OLD.return_picked_up_at;
    NEW.returned_to_store_at := OLD.returned_to_store_at; NEW.cancelled_at := OLD.cancelled_at;
  END IF;
  RETURN NEW;
END $$;
REVOKE EXECUTE ON FUNCTION public.guard_assignment_partner_updates() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS a_guard_assignment_partner_updates ON public.delivery_assignments;
CREATE TRIGGER a_guard_assignment_partner_updates
  BEFORE UPDATE ON public.delivery_assignments
  FOR EACH ROW EXECUTE FUNCTION public.guard_assignment_partner_updates();

-- ===== delivery proofs: review fields are admin-only =====
CREATE OR REPLACE FUNCTION public.guard_delivery_proof_review_fields()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF auth.uid() IS NULL OR COALESCE(public.has_role(auth.uid(), 'admin'::public.app_role), false) THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'INSERT' THEN
    NEW.review_status := 'pending'::public.delivery_proof_review;
    NEW.review_notes := NULL; NEW.reviewed_by := NULL; NEW.reviewed_at := NULL;
  ELSE
    NEW.review_status := OLD.review_status; NEW.review_notes := OLD.review_notes;
    NEW.reviewed_by := OLD.reviewed_by; NEW.reviewed_at := OLD.reviewed_at;
    NEW.partner_id := OLD.partner_id; NEW.rental_id := OLD.rental_id; NEW.assignment_id := OLD.assignment_id;
  END IF;
  RETURN NEW;
END $$;
REVOKE EXECUTE ON FUNCTION public.guard_delivery_proof_review_fields() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS a_guard_delivery_proof_review_fields ON public.delivery_proofs;
CREATE TRIGGER a_guard_delivery_proof_review_fields
  BEFORE INSERT OR UPDATE ON public.delivery_proofs
  FOR EACH ROW EXECUTE FUNCTION public.guard_delivery_proof_review_fields();

-- ===== store verifications: owners cannot write review facts =====
CREATE OR REPLACE FUNCTION public.guard_store_verification_updates()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  is_admin boolean := COALESCE(public.has_role(auth.uid(),'admin'::public.app_role), false);
  is_service boolean := (COALESCE(auth.role(), '') = 'service_role')
                     OR session_user IN ('postgres','supabase_admin');
BEGIN
  IF is_service OR is_admin THEN RETURN NEW; END IF;

  IF TG_OP = 'INSERT' THEN
    IF NEW.status NOT IN ('draft'::public.store_verification_status, 'submitted'::public.store_verification_status) THEN
      NEW.status := 'draft'::public.store_verification_status;
    END IF;
    NEW.reviewed_at := NULL;
    NEW.reviewed_by := NULL;
    NEW.rejection_reason := NULL;
    NEW.submitted_at := CASE WHEN NEW.status = 'submitted' THEN now() ELSE NULL END;
    RETURN NEW;
  END IF;

  IF NEW.status IN ('approved','rejected') AND OLD.status IS DISTINCT FROM NEW.status THEN
    RAISE EXCEPTION 'Only admins can approve or reject verification submissions';
  END IF;
  NEW.reviewed_at := OLD.reviewed_at;
  NEW.reviewed_by := OLD.reviewed_by;
  NEW.rejection_reason := OLD.rejection_reason;
  NEW.owner_id := OLD.owner_id;
  NEW.store_id := OLD.store_id;
  IF NEW.status = 'submitted' AND OLD.status IS DISTINCT FROM 'submitted' THEN
    NEW.submitted_at := now();
  END IF;
  RETURN NEW;
END $function$;

DROP TRIGGER IF EXISTS tg_guard_store_verification_updates ON public.store_verifications;
-- Named to run before the review trigger
CREATE TRIGGER a_guard_store_verification_updates
  BEFORE INSERT OR UPDATE ON public.store_verifications
  FOR EACH ROW EXECUTE FUNCTION public.guard_store_verification_updates();

-- ===== disputes: evidence must be the caller's own upload for that order =====
CREATE OR REPLACE FUNCTION public.guard_dispute_evidence()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_caller uuid := auth.uid();
  v_item text; v_path text; v_pos int;
BEGIN
  IF v_caller IS NULL OR COALESCE(public.has_role(v_caller, 'admin'::public.app_role), false) THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'UPDATE' AND NEW.evidence_images IS NOT DISTINCT FROM OLD.evidence_images THEN
    RETURN NEW;
  END IF;
  IF COALESCE(array_length(NEW.evidence_images, 1), 0) > 10 THEN
    RAISE EXCEPTION 'A dispute can include at most 10 photos.';
  END IF;
  FOREACH v_item IN ARRAY COALESCE(NEW.evidence_images, '{}'::text[]) LOOP
    v_path := split_part(v_item, '?', 1);
    v_pos := position('/rental-proofs/' in v_path);
    IF v_pos > 0 THEN v_path := substr(v_path, v_pos + length('/rental-proofs/')); END IF;
    v_path := ltrim(v_path, '/');
    IF v_path LIKE '%..%'
       OR NOT (v_path LIKE 'disputes/' || NEW.rental_id::text || '/%' OR v_path LIKE NEW.rental_id::text || '/%')
       OR NOT EXISTS (
         SELECT 1 FROM storage.objects o
          WHERE o.bucket_id = 'rental-proofs' AND o.name = v_path
            AND (o.owner = v_caller OR o.owner_id = v_caller::text)
       ) THEN
      RAISE EXCEPTION 'Dispute photos must be photos you uploaded for this order.' USING ERRCODE = '42501';
    END IF;
  END LOOP;
  RETURN NEW;
END $$;
REVOKE EXECUTE ON FUNCTION public.guard_dispute_evidence() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS a_guard_dispute_evidence ON public.disputes;
CREATE TRIGGER a_guard_dispute_evidence
  BEFORE INSERT OR UPDATE ON public.disputes
  FOR EACH ROW EXECUTE FUNCTION public.guard_dispute_evidence();

-- ===== rental extensions: decided once, details fixed =====
CREATE OR REPLACE FUNCTION public.apply_extension_approval()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF auth.uid() IS NOT NULL THEN
    NEW.rental_id := OLD.rental_id; NEW.customer_id := OLD.customer_id; NEW.store_id := OLD.store_id;
    NEW.current_end_date := OLD.current_end_date; NEW.requested_end_date := OLD.requested_end_date;
    NEW.additional_days := OLD.additional_days;
  END IF;

  IF NEW.status IS DISTINCT FROM OLD.status THEN
    IF OLD.status <> 'pending'::public.extension_status THEN
      RAISE EXCEPTION 'This extension request has already been decided.' USING ERRCODE = '42501';
    END IF;
    IF NEW.status = 'approved' THEN
      UPDATE public.rentals
         SET end_date = NEW.requested_end_date,
             days = COALESCE(days,0) + NEW.additional_days,
             updated_at = now()
       WHERE id = NEW.rental_id;
    END IF;
    NEW.reviewed_at := now();
    NEW.reviewed_by := auth.uid();
  ELSE
    NEW.reviewed_at := OLD.reviewed_at;
    NEW.reviewed_by := OLD.reviewed_by;
  END IF;
  RETURN NEW;
END $function$;

-- ===== manual payments: always recorded against the order's own shop =====
CREATE OR REPLACE FUNCTION public.guard_manual_payment_insert()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  rental_total numeric;
  rental_customer uuid;
  rental_store uuid;
  is_service boolean := (current_setting('request.jwt.claim.role', true) = 'service_role')
                     OR (current_setting('role', true) = 'service_role');
BEGIN
  SELECT grand_total, customer_id, store_id INTO rental_total, rental_customer, rental_store
    FROM public.rentals WHERE id = NEW.rental_id;

  IF is_service THEN RETURN NEW; END IF;

  IF rental_total IS NULL THEN
    RAISE EXCEPTION 'Unknown rental';
  END IF;
  NEW.store_id := rental_store;

  IF COALESCE(public.has_role(auth.uid(), 'admin'::public.app_role), false)
     AND NEW.user_id IS DISTINCT FROM auth.uid()
     AND rental_customer IS DISTINCT FROM auth.uid() THEN
    RETURN NEW;
  END IF;

  NEW.status := 'pending_verification'::public.manual_payment_status;
  NEW.payout_status := 'unpaid'::public.payout_status;
  NEW.verified_by := NULL;
  NEW.verified_at := NULL;
  NEW.payout_amount := NULL;
  NEW.payout_paid_at := NULL;
  NEW.payout_notes := NULL;
  NEW.admin_notes := NULL;
  NEW.commission_amount := 0;
  NEW.amount := rental_total;

  RETURN NEW;
END;
$function$;

-- ===== audit log: written only by the system =====
DROP POLICY IF EXISTS "Admins insert audit log" ON public.admin_audit_log;

-- ===== location interest: attribution always comes from the session =====
CREATE OR REPLACE FUNCTION public.validate_location_interest()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  recent_count integer;
BEGIN
  -- Attribution is never caller-chosen: signed-in user or nobody.
  NEW.user_id := auth.uid();

  IF NEW.email IS NOT NULL AND NEW.email <> '' THEN
    IF NEW.email !~* '^[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}$' THEN
      RAISE EXCEPTION 'Invalid email format';
    END IF;
  END IF;

  IF NEW.phone IS NOT NULL AND NEW.phone <> '' THEN
    IF NEW.phone !~ '^[0-9+\-\s()]{6,32}$' THEN
      RAISE EXCEPTION 'Invalid phone format';
    END IF;
  END IF;

  IF NEW.email IS NULL AND NEW.phone IS NULL AND NEW.user_id IS NULL THEN
    RAISE EXCEPTION 'Provide email or phone';
  END IF;

  IF NEW.email IS NOT NULL AND NEW.email <> '' THEN
    SELECT count(*) INTO recent_count
    FROM public.location_interest
    WHERE email = NEW.email
      AND created_at > now() - interval '1 hour';
    IF recent_count >= 5 THEN
      RAISE EXCEPTION 'Too many submissions. Please try again later.';
    END IF;
  END IF;

  IF NEW.phone IS NOT NULL AND NEW.phone <> '' THEN
    SELECT count(*) INTO recent_count
    FROM public.location_interest
    WHERE phone = NEW.phone
      AND created_at > now() - interval '1 hour';
    IF recent_count >= 5 THEN
      RAISE EXCEPTION 'Too many submissions. Please try again later.';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

-- ===== categories: visitors see only active ones (admins see all via their own policy) =====
DROP POLICY IF EXISTS "Anyone can view categories" ON public.product_categories;
CREATE POLICY "Anyone can view active categories" ON public.product_categories
  FOR SELECT TO anon, authenticated
  USING (is_active);
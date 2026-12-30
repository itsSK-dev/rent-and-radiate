-- 1. Dispute admin notes: admin-only table
CREATE TABLE IF NOT EXISTS public.dispute_admin_notes (
  dispute_id uuid PRIMARY KEY REFERENCES public.disputes(id) ON DELETE CASCADE,
  notes text,
  updated_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.dispute_admin_notes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.dispute_admin_notes FROM PUBLIC, anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.dispute_admin_notes TO authenticated;
GRANT ALL ON public.dispute_admin_notes TO service_role;

CREATE POLICY "Admins manage dispute notes" ON public.dispute_admin_notes
  FOR ALL TO authenticated
  USING ((select public.has_role((select auth.uid()), 'admin'::public.app_role)))
  WITH CHECK ((select public.has_role((select auth.uid()), 'admin'::public.app_role)));

CREATE TRIGGER set_updated_at_dispute_admin_notes
  BEFORE UPDATE ON public.dispute_admin_notes
  FOR EACH ROW EXECUTE FUNCTION public.tg_set_updated_at();

INSERT INTO public.dispute_admin_notes (dispute_id, notes)
SELECT id, admin_notes FROM public.disputes WHERE admin_notes IS NOT NULL
ON CONFLICT (dispute_id) DO NOTHING;

UPDATE public.disputes SET admin_notes = NULL WHERE admin_notes IS NOT NULL;

COMMENT ON COLUMN public.disputes.admin_notes IS 'DEPRECATED: replaced by dispute_admin_notes.notes (admin-only). Always NULL.';

CREATE OR REPLACE FUNCTION public.tg_disputes_strip_admin_notes()
RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
BEGIN
  NEW.admin_notes := NULL;
  RETURN NEW;
END $$;
REVOKE EXECUTE ON FUNCTION public.tg_disputes_strip_admin_notes() FROM PUBLIC, anon, authenticated;

CREATE TRIGGER a_strip_dispute_admin_notes
  BEFORE INSERT OR UPDATE ON public.disputes
  FOR EACH ROW EXECUTE FUNCTION public.tg_disputes_strip_admin_notes();

-- 2. assign_delivery_partner: signed-in owner/admin only
CREATE OR REPLACE FUNCTION public.assign_delivery_partner(_rental_id uuid, _partner_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_caller uuid := auth.uid();
  v_owner uuid;
  v_partner_user uuid;
  v_assignment uuid;
BEGIN
  IF v_caller IS NULL THEN
    RAISE EXCEPTION 'Sign in required' USING ERRCODE = '42501';
  END IF;

  SELECT s.owner_id INTO v_owner
    FROM public.rentals r JOIN public.stores s ON s.id = r.store_id
   WHERE r.id = _rental_id;

  IF v_owner IS NULL THEN
    RAISE EXCEPTION 'Order not found';
  END IF;
  IF v_owner IS DISTINCT FROM v_caller
     AND NOT COALESCE(public.has_role(v_caller, 'admin'::public.app_role), false) THEN
    RAISE EXCEPTION 'Not allowed to assign a partner to this order' USING ERRCODE = '42501';
  END IF;

  SELECT dp.user_id INTO v_partner_user
    FROM public.delivery_partners dp
   WHERE dp.id = _partner_id AND dp.status = 'approved';
  IF v_partner_user IS NULL THEN
    RAISE EXCEPTION 'Delivery partner is not approved';
  END IF;

  UPDATE public.delivery_assignments
     SET status = 'cancelled', cancelled_at = now()
   WHERE rental_id = _rental_id AND partner_id <> _partner_id AND status = 'broadcast';

  INSERT INTO public.delivery_assignments(rental_id, partner_id, status)
  VALUES (_rental_id, _partner_id, 'broadcast')
  ON CONFLICT (rental_id, partner_id) DO UPDATE
    SET status = CASE WHEN public.delivery_assignments.status IN ('rejected','cancelled')
                      THEN 'broadcast'::public.delivery_assignment_status
                      ELSE public.delivery_assignments.status END,
        updated_at = now()
  RETURNING id INTO v_assignment;

  PERFORM public.create_notification(
    v_partner_user,
    'delivery_update'::public.notification_type,
    'New delivery assigned',
    'A shop has assigned you an order. Open your delivery dashboard to accept it.',
    '/delivery', NULL,
    jsonb_build_object('rental_id', _rental_id, 'assignment_id', v_assignment)
  );

  RETURN v_assignment;
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.assign_delivery_partner(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.assign_delivery_partner(uuid, uuid) TO authenticated, service_role;

-- 3. Delivery partners: applicants cannot set or change their own approval
CREATE OR REPLACE FUNCTION public.guard_delivery_partner_updates()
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
    NEW.status := 'pending'::public.delivery_partner_status;
    NEW.rejection_reason := NULL;
    NEW.approved_at := NULL;
    NEW.approved_by := NULL;
    NEW.is_online := false;
    RETURN NEW;
  END IF;

  NEW.status := OLD.status; NEW.rejection_reason := OLD.rejection_reason;
  NEW.approved_at := OLD.approved_at; NEW.approved_by := OLD.approved_by;
  NEW.user_id := OLD.user_id;
  IF NEW.status <> 'approved'::public.delivery_partner_status THEN
    NEW.is_online := false;
  END IF;
  RETURN NEW;
END $function$;
REVOKE EXECUTE ON FUNCTION public.guard_delivery_partner_updates() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_guard_delivery_partner_updates ON public.delivery_partners;
-- Named to run before the approval/role trigger
CREATE TRIGGER a_guard_delivery_partner_updates
  BEFORE INSERT OR UPDATE ON public.delivery_partners
  FOR EACH ROW EXECUTE FUNCTION public.guard_delivery_partner_updates();

-- 4. Manual payments: nobody approves their own payment
CREATE OR REPLACE FUNCTION public.guard_manual_payment_insert()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  rental_total numeric;
  rental_customer uuid;
  is_service boolean := (current_setting('request.jwt.claim.role', true) = 'service_role')
                     OR (current_setting('role', true) = 'service_role');
BEGIN
  SELECT grand_total, customer_id INTO rental_total, rental_customer
    FROM public.rentals WHERE id = NEW.rental_id;

  IF is_service
     OR (COALESCE(public.has_role(auth.uid(), 'admin'::public.app_role), false)
         AND NEW.user_id IS DISTINCT FROM auth.uid()
         AND rental_customer IS DISTINCT FROM auth.uid()) THEN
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

  IF rental_total IS NULL THEN
    RAISE EXCEPTION 'Unknown rental';
  END IF;
  NEW.amount := rental_total;

  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.on_manual_payment_review()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_caller uuid := auth.uid();
  v_customer uuid;
BEGIN
  IF NEW.status = OLD.status THEN
    RETURN NEW;
  END IF;

  IF NEW.status = 'verified' THEN
    SELECT customer_id INTO v_customer FROM public.rentals WHERE id = NEW.rental_id;
    IF v_caller IS NOT NULL
       AND (v_caller = OLD.user_id OR v_caller = NEW.user_id OR v_caller = v_customer) THEN
      RAISE EXCEPTION 'You cannot approve a payment for your own order. Another administrator must review it.'
        USING ERRCODE = '42501';
    END IF;

    NEW.verified_at := COALESCE(NEW.verified_at, now());
    NEW.verified_by := COALESCE(v_caller, NEW.verified_by);
    UPDATE public.rentals
      SET payment_status = 'paid'::payment_status,
          status = CASE WHEN status = 'pending'::rental_status THEN 'confirmed'::rental_status ELSE status END,
          updated_at = now()
      WHERE id = NEW.rental_id;
  ELSIF NEW.status = 'failed' THEN
    UPDATE public.rentals
      SET payment_status = 'verification_failed'::payment_status,
          updated_at = now()
      WHERE id = NEW.rental_id;
  END IF;

  RETURN NEW;
END $function$;
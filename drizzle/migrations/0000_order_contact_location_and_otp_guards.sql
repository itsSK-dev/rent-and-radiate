ALTER TABLE public.rentals
  ADD COLUMN IF NOT EXISTS ship_lat double precision,
  ADD COLUMN IF NOT EXISTS ship_lng double precision;

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS addr_lat double precision,
  ADD COLUMN IF NOT EXISTS addr_lng double precision;

-- Returns the 10-digit Indian mobile number, or NULL when the input is not one.
CREATE OR REPLACE FUNCTION public.normalize_in_mobile(_raw text)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path TO 'public'
AS $$
  SELECT CASE
    WHEN d ~ '^[6-9][0-9]{9}$' THEN d
    WHEN d ~ '^91[6-9][0-9]{9}$' THEN substr(d, 3)
    WHEN d ~ '^0[6-9][0-9]{9}$' THEN substr(d, 2)
    ELSE NULL
  END
  FROM (SELECT regexp_replace(coalesce(_raw, ''), '\D', '', 'g') AS d) x
$$;

-- New orders: contact details, delivery address + location, duplicate protection.
CREATE OR REPLACE FUNCTION public.validate_new_rental_order()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_mobile text;
BEGIN
  -- Trusted backend jobs (no signed-in user) copy already-validated orders.
  IF auth.uid() IS NULL THEN RETURN NEW; END IF;

  IF coalesce(btrim(NEW.ship_full_name), '') = '' THEN
    RAISE EXCEPTION 'Your full name is required to place an order.';
  END IF;

  v_mobile := public.normalize_in_mobile(NEW.ship_mobile);
  IF v_mobile IS NULL THEN
    RAISE EXCEPTION 'A valid 10-digit mobile number is required to place an order.';
  END IF;
  NEW.ship_mobile := v_mobile;

  IF NEW.delivery_method = 'delivery'::public.delivery_method THEN
    IF coalesce(btrim(NEW.ship_house), '') = ''
       OR coalesce(btrim(NEW.ship_street), '') = ''
       OR coalesce(btrim(NEW.ship_city), '') = ''
       OR coalesce(btrim(NEW.ship_state), '') = '' THEN
      RAISE EXCEPTION 'A complete delivery address is required to place a delivery order.';
    END IF;
    IF coalesce(btrim(NEW.ship_pin), '') !~ '^[0-9]{6}$' THEN
      RAISE EXCEPTION 'A valid 6-digit PIN code is required to place a delivery order.';
    END IF;
    IF NEW.ship_lat IS NULL OR NEW.ship_lng IS NULL
       OR NEW.ship_lat NOT BETWEEN 6 AND 38
       OR NEW.ship_lng NOT BETWEEN 68 AND 98 THEN
      RAISE EXCEPTION 'Please pin your delivery location on the map before placing a delivery order.';
    END IF;
  END IF;

  -- Duplicate protection against repeated checkout requests.
  PERFORM pg_advisory_xact_lock(hashtextextended(NEW.customer_id::text || ':' || NEW.product_id::text, 0));
  IF EXISTS (
    SELECT 1 FROM public.rentals r
    WHERE r.customer_id = NEW.customer_id
      AND r.product_id = NEW.product_id
      AND r.kind = NEW.kind
      AND r.quantity = NEW.quantity
      AND r.start_date IS NOT DISTINCT FROM NEW.start_date
      AND r.end_date IS NOT DISTINCT FROM NEW.end_date
      AND r.status = 'pending'::public.rental_status
      AND r.created_at > now() - interval '60 seconds'
  ) THEN
    RAISE EXCEPTION 'This order was already placed a moment ago. Please check My Orders instead of ordering again.';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_validate_new_rental_order ON public.rentals;
CREATE TRIGGER trg_validate_new_rental_order
  BEFORE INSERT ON public.rentals
  FOR EACH ROW EXECUTE FUNCTION public.validate_new_rental_order();

-- Updates by signed-in users: keep contact details valid and OTP stamps untouchable.
-- Named to run before the other rentals BEFORE UPDATE triggers.
CREATE OR REPLACE FUNCTION public.guard_rental_contact_and_verification()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_mobile text;
  v_admin boolean;
BEGIN
  IF auth.uid() IS NULL THEN RETURN NEW; END IF;
  v_admin := public.has_role(auth.uid(), 'admin'::public.app_role);

  IF NOT v_admin THEN
    NEW.delivery_verified_at := OLD.delivery_verified_at;
    NEW.delivery_verified_by := OLD.delivery_verified_by;
    NEW.return_verified_at   := OLD.return_verified_at;
    NEW.return_verified_by   := OLD.return_verified_by;
  END IF;

  IF NEW.ship_mobile IS DISTINCT FROM OLD.ship_mobile THEN
    v_mobile := public.normalize_in_mobile(NEW.ship_mobile);
    IF v_mobile IS NULL THEN
      RAISE EXCEPTION 'A valid 10-digit mobile number is required on this order.';
    END IF;
    NEW.ship_mobile := v_mobile;
  END IF;

  IF NEW.delivery_method = 'delivery'::public.delivery_method
     AND (NEW.ship_lat IS DISTINCT FROM OLD.ship_lat OR NEW.ship_lng IS DISTINCT FROM OLD.ship_lng)
     AND (NEW.ship_lat IS NULL OR NEW.ship_lng IS NULL
          OR NEW.ship_lat NOT BETWEEN 6 AND 38 OR NEW.ship_lng NOT BETWEEN 68 AND 98) THEN
    RAISE EXCEPTION 'Please pin a valid delivery location on the map.';
  END IF;

  -- A partner-handled order can only become delivered after the customer OTP.
  IF NEW.status = 'delivered'::public.rental_status
     AND OLD.status IS DISTINCT FROM NEW.status
     AND NEW.assigned_partner_id IS NOT NULL
     AND NEW.delivery_verified_at IS NULL
     AND NOT v_admin THEN
    RAISE EXCEPTION 'This order can only be marked delivered after the customer OTP is verified.';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS a_guard_rental_contact_and_verification ON public.rentals;
CREATE TRIGGER a_guard_rental_contact_and_verification
  BEFORE UPDATE ON public.rentals
  FOR EACH ROW EXECUTE FUNCTION public.guard_rental_contact_and_verification();

-- Delivery partners cannot complete a delivery without the verified customer OTP.
CREATE OR REPLACE FUNCTION public.guard_assignment_delivered_requires_otp()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  IF NEW.status = 'delivered'::public.delivery_assignment_status
     AND OLD.status IS DISTINCT FROM NEW.status
     AND auth.uid() IS NOT NULL
     AND NOT public.has_role(auth.uid(), 'admin'::public.app_role)
     AND NOT EXISTS (
       SELECT 1 FROM public.rentals r
       WHERE r.id = NEW.rental_id AND r.delivery_verified_at IS NOT NULL
     ) THEN
    RAISE EXCEPTION 'Delivery can only be completed after the customer OTP is verified.';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS a_guard_assignment_delivered_requires_otp ON public.delivery_assignments;
CREATE TRIGGER a_guard_assignment_delivered_requires_otp
  BEFORE UPDATE ON public.delivery_assignments
  FOR EACH ROW EXECUTE FUNCTION public.guard_assignment_delivered_requires_otp();

REVOKE EXECUTE ON FUNCTION public.validate_new_rental_order() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.guard_rental_contact_and_verification() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.guard_assignment_delivered_requires_otp() FROM PUBLIC, anon, authenticated;
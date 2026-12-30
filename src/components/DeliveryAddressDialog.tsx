import { useEffect, useState } from "react";
import { Button } from "@/components/ui/button";
import {
  Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle, DialogTrigger,
} from "@/components/ui/dialog";
import { AddressFields } from "@/components/AddressFields";
import { supabase } from "@/integrations/supabase/client";
import { useAuth } from "@/hooks/useAuth";
import { toast } from "sonner";
import {
  type DeliveryAddress, EMPTY_ADDRESS, addressFromProfile, profileAddressPayload, profileContactPayload,
  validateAddress, validateContact,
} from "@/lib/address";

/** Loads the signed-in customer's saved delivery address (profiles.addr_*). */
export function useSavedAddress() {
  const { user } = useAuth();
  const [address, setAddress] = useState<DeliveryAddress>({ ...EMPTY_ADDRESS });
  const [loaded, setLoaded] = useState(false);

  useEffect(() => {
    let active = true;
    if (!user) { setLoaded(true); return; }
    (async () => {
      const { data } = await supabase
        .from("profiles")
        .select("full_name, phone, addr_full_name, addr_mobile, addr_house, addr_street, addr_landmark, addr_city, addr_state, addr_pin, addr_instructions, addr_lat, addr_lng")
        .eq("id", user.id)
        .maybeSingle();
      if (!active) return;
      setAddress(addressFromProfile(data));
      setLoaded(true);
    })();
    return () => { active = false; };
  }, [user?.id]);

  return { address, setAddress, loaded };
}

/**
 * Dialog for entering / editing the delivery address. Saves to the customer's
 * profile so it is reused next time, and hands the address back to the caller
 * so it can be snapshotted onto the order.
 */
export function DeliveryAddressDialog({
  value,
  onSaved,
  trigger,
  open: controlledOpen,
  onOpenChange,
  contactOnly,
}: {
  /** Pickup orders: only collect the name and mobile number. */
  contactOnly?: boolean;
  value: DeliveryAddress;
  onSaved: (a: DeliveryAddress) => void;
  trigger?: React.ReactNode;
  open?: boolean;
  onOpenChange?: (v: boolean) => void;
}) {
  const { user } = useAuth();
  const [internalOpen, setInternalOpen] = useState(false);
  const open = controlledOpen ?? internalOpen;
  const setOpen = onOpenChange ?? setInternalOpen;
  const [draft, setDraft] = useState<DeliveryAddress>(value);
  const [saving, setSaving] = useState(false);

  useEffect(() => { if (open) setDraft(value); }, [open, value]);

  async function save() {
    const problem = contactOnly ? validateContact(draft) : validateAddress(draft);
    if (problem) return toast.error(problem);
    if (!user) return toast.error("Please sign in first.");
    setSaving(true);
    const { error } = await supabase
      .from("profiles")
      .update((contactOnly ? profileContactPayload(draft) : profileAddressPayload(draft)) as any)
      .eq("id", user.id);
    setSaving(false);
    if (error) return toast.error(error.message);
    toast.success(contactOnly ? "Contact details saved" : "Delivery address saved");
    onSaved(draft);
    setOpen(false);
  }

  return (
    <Dialog open={open} onOpenChange={setOpen}>
      {trigger && <DialogTrigger asChild>{trigger}</DialogTrigger>}
      <DialogContent className="max-w-2xl max-h-[90vh] overflow-y-auto">
        <DialogHeader>
          <DialogTitle>{contactOnly ? "Contact details" : "Delivery address"}</DialogTitle>
          <DialogDescription>
            {contactOnly
              ? "We need your name and mobile number before your order can be placed, so the store can reach you."
              : "We need your mobile number, complete address and pinned location before your order can be placed and paid for."}
          </DialogDescription>
        </DialogHeader>
        <AddressFields value={draft} onChange={setDraft} disabled={saving} contactOnly={contactOnly} />
        <DialogFooter>
          <Button variant="hero" onClick={save} disabled={saving}>
            {saving ? "Saving…" : contactOnly ? "Save contact details" : "Save address"}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}

import { useEffect, useState } from "react";
import { Button } from "@/components/ui/button";
import { supabase } from "@/integrations/supabase/client";
import { toast } from "sonner";
import { Loader2 } from "lucide-react";
import { LocationPicker } from "@/components/LocationPicker";
import { isValidLocation } from "@/lib/address";

/**
 * Lets the shop owner pin the store on the map. Customers and delivery
 * partners get directions from these saved coordinates.
 */
export function StoreLocationCard({ storeId }: { storeId: string }) {
  const [loading, setLoading] = useState(true);
  const [saved, setSaved] = useState<{ lat: number | null; lng: number | null }>({ lat: null, lng: null });
  const [draft, setDraft] = useState<{ lat: number | null; lng: number | null }>({ lat: null, lng: null });
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    let active = true;
    (async () => {
      setLoading(true);
      const { data, error } = await supabase.from("stores").select("lat,lng").eq("id", storeId).maybeSingle();
      if (!active) return;
      if (error) setError(error.message);
      const next = { lat: (data as any)?.lat ?? null, lng: (data as any)?.lng ?? null };
      setSaved(next); setDraft(next); setLoading(false);
    })();
    return () => { active = false; };
  }, [storeId]);

  const dirty = draft.lat !== saved.lat || draft.lng !== saved.lng;
  const hasSaved = isValidLocation(saved.lat, saved.lng);

  async function save() {
    if (!isValidLocation(draft.lat, draft.lng)) return toast.error("Pin your store's location on the map first.");
    setSaving(true);
    const { error } = await supabase.from("stores").update({ lat: draft.lat, lng: draft.lng }).eq("id", storeId);
    setSaving(false);
    if (error) return toast.error(error.message);
    setSaved(draft);
    toast.success("Store location saved");
  }

  return (
    <div className="rounded-3xl border border-border bg-card p-6 shadow-card mb-6">
      <h2 className="font-display text-xl">Store location</h2>
      <p className="text-sm text-muted-foreground mt-1 mb-4">
        {hasSaved
          ? "Customers and delivery partners get directions to this pin."
          : "Your store has no map location yet, so customers cannot get directions. Pin it below."}
      </p>
      {loading ? (
        <p className="text-sm text-muted-foreground flex items-center gap-2"><Loader2 className="h-4 w-4 animate-spin" /> Loading…</p>
      ) : (
        <>
          {error && <p className="text-sm text-destructive mb-2">{error}</p>}
          <LocationPicker
            label="Store location"
            lat={draft.lat}
            lng={draft.lng}
            disabled={saving}
            onChange={(c) => setDraft(c)}
          />
          <Button variant="hero" size="sm" className="mt-3" onClick={save} disabled={saving || !dirty}>
            {saving ? "Saving…" : "Save store location"}
          </Button>
        </>
      )}
    </div>
  );
}

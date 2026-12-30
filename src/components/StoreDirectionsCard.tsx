import { Button } from "@/components/ui/button";
import { MapPin, Navigation } from "lucide-react";
import { toast } from "sonner";
import { isValidLocation } from "@/lib/address";
import { directionsUrl } from "@/lib/geo";

export const STORE_LOCATION_MISSING_MESSAGE =
  "This store has not pinned its location yet, so directions are unavailable. Please contact the store for directions.";

/**
 * Customer-facing store location with a "Navigate to Store" button. Directions
 * are only offered from the store's saved map coordinates — never from a guess.
 */
export function StoreDirectionsCard({
  name, address, city, lat, lng,
}: {
  name: string;
  address: string | null;
  city: string | null;
  lat: number | null;
  lng: number | null;
}) {
  const hasLocation = isValidLocation(lat, lng);

  function navigateToStore() {
    if (!hasLocation) {
      toast.error(STORE_LOCATION_MISSING_MESSAGE);
      return;
    }
    // Universal Google Maps link: opens the app when installed, the browser otherwise.
    // Google Maps asks for the customer's location itself, only at this point.
    window.open(directionsUrl({ lat: lat as number, lng: lng as number }), "_blank", "noopener,noreferrer");
  }

  return (
    <div className="rounded-2xl border border-border bg-card p-5 shadow-card mb-6">
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div className="min-w-0">
          <h3 className="font-display text-xl flex items-center gap-2">
            <MapPin className="h-5 w-5 text-rose-deep" /> Store location
          </h3>
          <p className="text-sm font-medium mt-1">{name}</p>
          <p className="text-sm text-muted-foreground">
            {[address, city].filter((x) => String(x ?? "").trim()).join(", ") || "Address not provided"}
          </p>
        </div>
        <Button variant="hero" onClick={navigateToStore}>
          <Navigation className="h-4 w-4" /> Navigate to Store
        </Button>
      </div>
      {!hasLocation && (
        <p role="alert" className="mt-3 text-sm text-destructive">{STORE_LOCATION_MISSING_MESSAGE}</p>
      )}
    </div>
  );
}

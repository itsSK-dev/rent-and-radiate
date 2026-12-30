import { useEffect, useRef, useState } from "react";
import L from "leaflet";
import "leaflet/dist/leaflet.css";
import { Button } from "@/components/ui/button";
import { LocateFixed, MapPin } from "lucide-react";
import { isValidLocation } from "@/lib/address";
import { readSavedCoords } from "@/lib/geo";

/** Taps only place the pin once the map is zoomed in this far — a tap on a country-level view is a guess. */
const MIN_PIN_ZOOM = 14;

const INDIA_CENTER: [number, number] = [22.6, 79.0];

const pinIcon = L.divIcon({
  className: "",
  html: '<div style="width:22px;height:22px;border-radius:50% 50% 50% 0;background:hsl(var(--primary));border:2px solid #fff;box-shadow:0 2px 6px rgba(0,0,0,.4);transform:rotate(-45deg)"></div>',
  iconSize: [22, 22],
  iconAnchor: [11, 22],
});

/**
 * Map-based location picker. Tap the map or drag the pin to set the spot, or
 * use the device location. Location permission is only requested when the
 * "Use my current location" button is pressed.
 */
export function LocationPicker({
  lat,
  lng,
  onChange,
  disabled,
  label = "Delivery location",
}: {
  lat: number | null;
  lng: number | null;
  onChange: (coords: { lat: number; lng: number }) => void;
  disabled?: boolean;
  label?: string;
}) {
  const holder = useRef<HTMLDivElement>(null);
  const mapRef = useRef<L.Map | null>(null);
  const markerRef = useRef<L.Marker | null>(null);
  const onChangeRef = useRef(onChange);
  onChangeRef.current = onChange;
  const [locating, setLocating] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const hasPin = isValidLocation(lat, lng);

  // Create the map once.
  useEffect(() => {
    if (!holder.current || mapRef.current) return;
    const known = readSavedCoords();
    const map = L.map(holder.current, { attributionControl: true, zoomControl: true });
    if (known && isValidLocation(known.lat, known.lng)) map.setView([known.lat, known.lng], 13);
    else map.setView(INDIA_CENTER, 4);
    L.tileLayer("https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png", {
      maxZoom: 19,
      attribution: "&copy; OpenStreetMap contributors",
    }).addTo(map);
    map.on("click", (e: L.LeafletMouseEvent) => {
      if (map.getZoom() < MIN_PIN_ZOOM) {
        map.setView(e.latlng, Math.min(map.getZoom() + 4, MIN_PIN_ZOOM));
        setError("Zoom in closer to your street, then tap the exact spot to place the pin.");
        return;
      }
      setError(null);
      onChangeRef.current({ lat: e.latlng.lat, lng: e.latlng.lng });
    });
    mapRef.current = map;
    // Dialogs animate in, so the container size is only final a moment later.
    const t = setTimeout(() => map.invalidateSize(), 250);
    return () => {
      clearTimeout(t);
      map.remove();
      mapRef.current = null;
      markerRef.current = null;
    };
  }, []);

  // Keep the pin in sync with the value.
  useEffect(() => {
    const map = mapRef.current;
    if (!map) return;
    if (!hasPin) {
      markerRef.current?.remove();
      markerRef.current = null;
      return;
    }
    const pos: [number, number] = [lat as number, lng as number];
    if (!markerRef.current) {
      const m = L.marker(pos, { icon: pinIcon, draggable: true }).addTo(map);
      m.on("dragend", () => {
        const p = m.getLatLng();
        onChangeRef.current({ lat: p.lat, lng: p.lng });
      });
      markerRef.current = m;
      map.setView(pos, Math.max(map.getZoom(), 16));
    } else {
      markerRef.current.setLatLng(pos);
      if (!map.getBounds().contains(pos)) map.setView(pos, Math.max(map.getZoom(), 16));
    }
  }, [lat, lng, hasPin]);

  function useCurrentLocation() {
    setError(null);
    if (!("geolocation" in navigator)) {
      setError("This device cannot share its location. Tap the map to place the pin instead.");
      return;
    }
    setLocating(true);
    navigator.geolocation.getCurrentPosition(
      (pos) => {
        setLocating(false);
        const next = { lat: pos.coords.latitude, lng: pos.coords.longitude };
        if (!isValidLocation(next.lat, next.lng)) {
          setError("Your current location is outside our service area. Tap the map to place the pin instead.");
          return;
        }
        onChange(next);
        mapRef.current?.setView([next.lat, next.lng], 17);
      },
      () => {
        setLocating(false);
        setError("We couldn't read your location. Allow location access, or tap the map to place the pin.");
      },
      { enableHighAccuracy: true, timeout: 15000 },
    );
  }

  return (
    <div>
      <div className="flex flex-wrap items-center justify-between gap-2">
        <p className="text-sm font-medium flex items-center gap-1.5">
          <MapPin className="h-4 w-4 text-primary" /> {label} *
        </p>
        <Button type="button" variant="soft" size="sm" onClick={useCurrentLocation} disabled={disabled || locating}>
          <LocateFixed className="h-4 w-4" /> {locating ? "Locating…" : "Use my current location"}
        </Button>
      </div>
      <div
        ref={holder}
        data-testid="location-map"
        className="mt-2 h-56 w-full rounded-xl border border-border overflow-hidden z-0"
        aria-label={`${label} map`}
      />
      <p className="mt-1.5 text-xs text-muted-foreground" data-testid="location-status">
        {hasPin
          ? `Location pinned (${(lat as number).toFixed(5)}, ${(lng as number).toFixed(5)}). Drag the pin to adjust.`
          : "Zoom in and tap the map to drop a pin on the exact spot, or use your current location."}
      </p>
      {error && <p className="mt-1 text-xs text-destructive">{error}</p>}
    </div>
  );
}

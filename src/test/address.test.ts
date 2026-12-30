import { describe, it, expect } from "vitest";
import {
  EMPTY_ADDRESS, normalizeMobile, validateAddress, validateContact, rentalAddressPayload, rentalContactPayload,
} from "@/lib/address";
import { directionsUrl } from "@/lib/geo";

const full = {
  ...EMPTY_ADDRESS,
  full_name: "Asha Rao", mobile: "9876543210", house: "12A", street: "MG Road",
  city: "Bengaluru", state: "Karnataka", pin: "560001", lat: 12.9716, lng: 77.5946,
};

describe("customer phone number", () => {
  it("accepts a 10-digit Indian mobile, with or without +91 / 0 / spaces", () => {
    expect(normalizeMobile("9876543210")).toBe("9876543210");
    expect(normalizeMobile("+91 98765 43210")).toBe("9876543210");
    expect(normalizeMobile("098765-43210")).toBe("9876543210");
  });
  it("rejects invalid numbers", () => {
    for (const bad of ["", "12345", "1234567890", "98765432101", "abcdefghij", null]) {
      expect(normalizeMobile(bad as any)).toBeNull();
    }
  });
});

describe("order requirements", () => {
  it("pickup orders need a name and a valid mobile number", () => {
    expect(validateContact({ ...EMPTY_ADDRESS })).toMatch(/name/i);
    expect(validateContact({ ...EMPTY_ADDRESS, full_name: "Asha" })).toMatch(/mobile number is required/i);
    expect(validateContact({ ...EMPTY_ADDRESS, full_name: "Asha", mobile: "12345" })).toMatch(/valid 10-digit/i);
    expect(validateContact({ ...EMPTY_ADDRESS, full_name: "Asha", mobile: "9876543210" })).toBeNull();
  });
  it("delivery orders need phone, complete address and a pinned location", () => {
    expect(validateAddress(full)).toBeNull();
    expect(validateAddress({ ...full, mobile: "" })).toMatch(/mobile/i);
    expect(validateAddress({ ...full, mobile: "55555" })).toMatch(/valid 10-digit/i);
    expect(validateAddress({ ...full, street: " " })).toMatch(/street/i);
    expect(validateAddress({ ...full, pin: "5600" })).toMatch(/PIN/);
    expect(validateAddress({ ...full, lat: null, lng: null })).toMatch(/location/i);
    expect(validateAddress({ ...full, lat: 0, lng: 0 })).toMatch(/location/i);
  });
  it("saves the address and coordinates with the order", () => {
    expect(rentalAddressPayload({ ...full, mobile: "+91 9876543210" })).toMatchObject({
      ship_mobile: "9876543210", ship_lat: 12.9716, ship_lng: 77.5946, ship_pin: "560001",
    });
    expect(rentalContactPayload(full)).toEqual({ ship_full_name: "Asha Rao", ship_mobile: "9876543210", address: null });
  });
});

describe("navigate to store", () => {
  it("builds a Google Maps directions link to the store coordinates", () => {
    expect(directionsUrl({ lat: 12.9716, lng: 77.5946 }))
      .toBe("https://www.google.com/maps/dir/?api=1&destination=12.9716,77.5946");
  });
});

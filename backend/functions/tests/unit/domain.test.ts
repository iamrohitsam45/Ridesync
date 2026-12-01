import { ALL_ACTORS, ALL_STATUSES, assertTransition, canTransition, TERMINAL, TRANSITIONS, TransitionError } from "../../src/rides/stateMachine";
import { DriverLocation, radiusForAttempt, rankDrivers, etaSeconds } from "../../src/matching/matcher";
import { generateOtp, verifyOtp, OTP_VALIDITY_MS } from "../../src/utils/otp";
import { evaluateRateLimit } from "../../src/middleware/rateLimit";
import { driverShare, istDayKey, summarize } from "../../src/earnings/calculator";
import { applyWalletTransaction, WalletError } from "../../src/payments/ledger";
import { coarsen, distanceMeters, isValidPoint } from "../../src/utils/geo";
import { redact } from "../../src/utils/redact";
import { createRideSchema, initializeUserProfileSchema, registerVehicleSchema, verifyOtpSchema } from "../../src/validation/schemas";

describe("state machine", () => {
  it("matches the Swift transition table exactly (32 allowed triples)", () => {
    let allowed = 0;
    for (const from of ALL_STATUSES) for (const to of ALL_STATUSES) for (const actor of ALL_ACTORS) {
      const expected = TRANSITIONS[from]?.[to]?.includes(actor) ?? false;
      let ok = true;
      try { assertTransition(from, to, actor); } catch { ok = false; }
      expect(ok).toBe(expected);
      if (ok) allowed++;
    }
    expect(allowed).toBe(32);
  });

  it("terminal states reject everything", () => {
    for (const t of TERMINAL) expect(() => assertTransition(t, "MATCHING", "admin")).toThrow(TransitionError);
  });

  it("only the driver can drive driver-controlled states", () => {
    expect(canTransition("DRIVER_EN_ROUTE", "DRIVER_ARRIVED", "passenger")).toBe(false);
    expect(canTransition("DRIVER_ARRIVED", "IN_PROGRESS", "system")).toBe(false);
    expect(canTransition("IN_PROGRESS", "COMPLETED", "driver")).toBe(true);
    expect(canTransition("IN_PROGRESS", "CANCELLED", "passenger")).toBe(false);
  });
});

describe("driver matcher", () => {
  const pickup = { lat: 12.9756, lng: 77.605 };
  const now = 1_800_000_000_000;
  const base = (id: string, dLat: number, extra: Partial<DriverLocation> = {}): DriverLocation => ({
    driverId: id, lat: pickup.lat + dLat, lng: pickup.lng, geohash: "tdr1", heading: 0, speed: 0, accuracy: 10,
    category: "MINI", available: true, online: true, verified: true, rating: 4.8, updatedAt: now - 5000, ...extra,
  });

  it("filters ineligible drivers", () => {
    const ranked = rankDrivers([
      base("ok", 0.004), base("offline", 0.001, { online: false }), base("unverified", 0.001, { verified: false }),
      base("busy", 0.001, { available: false }), base("auto", 0.001, { category: "AUTO" }), base("stale", 0.001, { updatedAt: now - 600_000 }),
      base("inaccurate", 0.001, { accuracy: 500 }), base("far", 0.09), base("excluded", 0.0005),
    ], { pickup, category: "MINI", nowMs: now, excludedDriverIds: ["excluded"] });
    expect(ranked.map((r) => r.driver.driverId)).toEqual(["ok"]);
  });

  it("ranks by distance bucket, then rating, then distance (same as Swift)", () => {
    const m = 1 / 111_195; // degrees latitude per meter
    const ranked = rankDrivers([
      base("near-low", 100 * m, { rating: 4.2 }), base("near-high", 200 * m, { rating: 4.9 }),
      base("mid", 900 * m, { rating: 5 }), base("near-tie", 150 * m, { rating: 4.9 }),
    ], { pickup, category: "MINI", nowMs: now });
    expect(ranked.map((r) => r.driver.driverId)).toEqual(["near-tie", "near-high", "near-low", "mid"]);
  });

  it("expands radius and computes ETA", () => {
    expect(radiusForAttempt(0)).toBe(3000);
    expect(radiusForAttempt(1)).toBe(4500);
    expect(radiusForAttempt(9)).toBe(8000);
    expect(etaSeconds(0, "BIKE")).toBe(60);
  });
});

describe("ride OTP", () => {
  it("generates 4-digit codes and verifies once", () => {
    const rec = generateOtp(0, () => 427);
    expect(rec.code).toBe("0427");
    const r1 = verifyOtp(rec, " 0427 ", 1000);
    expect(r1.result).toEqual({ status: "verified" });
    expect(verifyOtp(r1.next, "0427", 2000).result).toEqual({ status: "alreadyUsed" });
  });

  it("locks after 3 wrong attempts even if the next is correct", () => {
    let rec = generateOtp(0, () => 1111);
    for (const [guess, expected] of [["0000", "incorrect"], ["0001", "incorrect"], ["0002", "locked"]] as const) {
      const r = verifyOtp(rec, guess, 0);
      expect(r.result.status).toBe(expected);
      rec = r.next;
    }
    expect(verifyOtp(rec, "1111", 0).result.status).toBe("locked");
  });

  it("expires", () => {
    expect(verifyOtp(generateOtp(0, () => 1234), "1234", OTP_VALIDITY_MS + 1).result.status).toBe("expired");
  });
});

describe("rate limiter", () => {
  it("allows up to the limit per window", () => {
    let w = evaluateRateLimit(undefined, 0, 2, 1000);
    expect(w.allowed).toBe(true);
    w = evaluateRateLimit(w.next, 10, 2, 1000);
    expect(w.allowed).toBe(true);
    const blocked = evaluateRateLimit(w.next, 20, 2, 1000);
    expect(blocked.allowed).toBe(false);
    expect(blocked.retryAfterMs).toBe(980);
    expect(evaluateRateLimit(w.next, 1000, 2, 1000).allowed).toBe(true);
  });
});

describe("earnings & wallet", () => {
  it("summarizes per-trip commission (matches Swift test)", () => {
    const s = summarize([
      { rideId: "1", fare: 17000, distanceMeters: 5000, completedAtMs: 100 },
      { rideId: "2", fare: 24100, distanceMeters: 7300, completedAtMs: 200 },
      { rideId: "3", fare: 10000, distanceMeters: 2000, completedAtMs: 999_999 },
    ], 0, 1000);
    expect(s).toEqual({ gross: 41100, commission: 3400 + 4820, net: 41100 - 8220, trips: 2, distanceMeters: 12300 });
    expect(driverShare(17000)).toEqual({ commission: 3400, net: 13600 });
  });

  it("uses IST day keys", () => {
    expect(istDayKey(Date.UTC(2026, 11, 1, 19, 0))).toBe("2026-12-02"); // 00:30 IST next day
  });

  it("never overdraws and validates signs", () => {
    expect(applyWalletTransaction(0, "TOP_UP", 50000)).toBe(50000);
    expect(applyWalletTransaction(50000, "RIDE_PAYMENT", -17000)).toBe(33000);
    expect(() => applyWalletTransaction(100, "RIDE_PAYMENT", -101)).toThrow(WalletError);
    expect(() => applyWalletTransaction(0, "TOP_UP", -1)).toThrow(WalletError);
    expect(() => applyWalletTransaction(0, "TOP_UP", 2_000_000)).toThrow(WalletError);
    expect(() => applyWalletTransaction(0, "REFUND", 0)).toThrow(WalletError);
  });
});

describe("geo & privacy helpers", () => {
  it("haversine and coarsening", () => {
    expect(distanceMeters({ lat: 12.9756, lng: 77.605 }, { lat: 12.9352, lng: 77.6245 })).toBeCloseTo(4970, -2);
    expect(coarsen({ lat: 12.975612, lng: 77.605049 })).toEqual({ lat: 12.976, lng: 77.605 });
    expect(isValidPoint({ lat: 0, lng: 0 })).toBe(false);
  });

  it("redacts sensitive fields in logs", () => {
    expect(redact({ uid: "u1", phone: "+91", nested: { lat: 1, otp: "1234", ok: true }, list: [{ email: "a@b.c" }] }))
      .toEqual({ uid: "u1", phone: "[redacted]", nested: { lat: "[redacted]", otp: "[redacted]", ok: true }, list: [{ email: "[redacted]" }] });
  });
});

describe("validation schemas", () => {
  const place = { name: "MG Road", address: "Bengaluru", lat: 12.97, lng: 77.6 };
  it("blocks self-assigned admin role", () => {
    expect(initializeUserProfileSchema.safeParse({ fullName: "Rohit", role: "admin", acceptedTerms: true }).success).toBe(false);
    expect(initializeUserProfileSchema.safeParse({ fullName: "Rohit", role: "passenger", acceptedTerms: true }).success).toBe(true);
    expect(initializeUserProfileSchema.safeParse({ fullName: "Rohit", role: "passenger", acceptedTerms: false }).success).toBe(false);
  });
  it("validates ride creation input strictly", () => {
    const ok = { pickup: place, destination: place, distanceMeters: 5000, durationSeconds: 900, category: "MINI", paymentMethod: "UPI", idempotencyKey: "6f1c2f1e-7a51-4d7e-9d3a-0b8f6a2b9c11" };
    expect(createRideSchema.safeParse(ok).success).toBe(true);
    expect(createRideSchema.safeParse({ ...ok, idempotencyKey: "nope" }).success).toBe(false);
    expect(createRideSchema.safeParse({ ...ok, fare: 1 }).success).toBe(false); // client cannot send a fare
    expect(createRideSchema.safeParse({ ...ok, pickup: { ...place, lat: 99 } }).success).toBe(false);
  });
  it("validates vehicles and OTP format", () => {
    expect(registerVehicleSchema.safeParse({ make: "Maruti", model: "Swift", color: "White", registrationNumber: "ka01ab1234", category: "MINI", year: 2022 }).success).toBe(true);
    expect(registerVehicleSchema.safeParse({ make: "M", model: "S", color: "W", registrationNumber: "HELLO", category: "MINI", year: 2022 }).success).toBe(false);
    expect(verifyOtpSchema.safeParse({ rideId: "r1", code: "12a4" }).success).toBe(false);
  });
});

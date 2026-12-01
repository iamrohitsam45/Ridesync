/**
 * Server-authoritative fare engine. Must stay byte-for-byte equivalent to
 * Packages/RideSyncKit/Sources/RideSyncKit/FareEngine.swift — both are tested
 * against shared/fare-test-vectors.json. All money is integer paise.
 */
export type RideCategory = "BIKE" | "AUTO" | "MINI" | "PREMIUM" | "XL";
export const RIDE_CATEGORIES: RideCategory[] = ["BIKE", "AUTO", "MINI", "PREMIUM", "XL"];

export interface FarePolicy {
  baseFare: number;
  perKilometer: number;
  perMinute: number;
  minimumFare: number;
  bookingFee: number;
  cancellationFee: number;
}

/** Fictional, configurable demo rates (paise). */
export const DEFAULT_POLICIES: Record<RideCategory, FarePolicy> = {
  BIKE: { baseFare: 2500, perKilometer: 800, perMinute: 100, minimumFare: 3000, bookingFee: 200, cancellationFee: 1500 },
  AUTO: { baseFare: 4000, perKilometer: 1200, perMinute: 150, minimumFare: 5000, bookingFee: 300, cancellationFee: 2500 },
  MINI: { baseFare: 6000, perKilometer: 1500, perMinute: 200, minimumFare: 8000, bookingFee: 500, cancellationFee: 4000 },
  PREMIUM: { baseFare: 10000, perKilometer: 2200, perMinute: 300, minimumFare: 13000, bookingFee: 800, cancellationFee: 6000 },
  XL: { baseFare: 15000, perKilometer: 2800, perMinute: 400, minimumFare: 19000, bookingFee: 1000, cancellationFee: 7500 },
};

export type Promotion =
  | { type: "percentage"; code: string; basisPoints: number; maxDiscount: number }
  | { type: "flat"; code: string; amount: number };

export interface FareBreakdown {
  category: RideCategory;
  baseFare: number;
  distanceCharge: number;
  timeCharge: number;
  surgeCharge: number;
  bookingFee: number;
  discount: number;
  minimumFareAdjustment: number;
  total: number;
  surgeBasisPoints: number;
  distanceMeters: number;
  durationSeconds: number;
  promoCode: string | null;
  currency: "INR";
}

export class FareError extends Error {}

export const MIN_SURGE_BPS = 10_000;
export const MAX_SURGE_BPS = 30_000;
export const MAX_DISTANCE_METERS = 300_000;
export const MAX_DURATION_SECONDS = 36_000;

/** Half-up integer division (half away from zero for negatives) — matches Money.roundedDivide. */
export function roundedDivide(numerator: number, denominator: number): number {
  if (!Number.isSafeInteger(numerator) || denominator <= 0) throw new FareError("Invalid division");
  if (numerator >= 0) return Math.floor((numerator + Math.floor(denominator / 2)) / denominator);
  return -Math.floor((-numerator + Math.floor(denominator / 2)) / denominator);
}

const multiplyBps = (amount: number, bps: number) => roundedDivide(amount * bps, 10_000);

export function estimateFare(
  category: RideCategory,
  distanceMeters: number,
  durationSeconds: number,
  surgeBasisPoints = 10_000,
  promotion: Promotion | null = null,
  policies: Record<RideCategory, FarePolicy> = DEFAULT_POLICIES,
): FareBreakdown {
  if (!Number.isInteger(distanceMeters) || distanceMeters < 0 || distanceMeters > MAX_DISTANCE_METERS) throw new FareError("Invalid distance");
  if (!Number.isInteger(durationSeconds) || durationSeconds < 0 || durationSeconds > MAX_DURATION_SECONDS) throw new FareError("Invalid duration");
  if (!Number.isInteger(surgeBasisPoints) || surgeBasisPoints < MIN_SURGE_BPS || surgeBasisPoints > MAX_SURGE_BPS) throw new FareError("Invalid surge");
  const p = policies[category];
  if (!p) throw new FareError("Unknown category");

  const distanceCharge = roundedDivide(p.perKilometer * distanceMeters, 1000);
  const timeCharge = roundedDivide(p.perMinute * durationSeconds, 60);
  const subtotal = p.baseFare + distanceCharge + timeCharge;
  const surgeCharge = multiplyBps(subtotal, surgeBasisPoints - 10_000);
  const gross = subtotal + surgeCharge + p.bookingFee;
  const discount = computeDiscount(promotion, gross);
  const afterDiscount = gross - discount;
  const floored = Math.max(afterDiscount, p.minimumFare);
  const total = roundedDivide(floored, 100) * 100;

  return {
    category,
    baseFare: p.baseFare,
    distanceCharge,
    timeCharge,
    surgeCharge,
    bookingFee: p.bookingFee,
    discount,
    minimumFareAdjustment: floored - afterDiscount,
    total,
    surgeBasisPoints,
    distanceMeters,
    durationSeconds,
    promoCode: promotion?.code ?? null,
    currency: "INR",
  };
}

export function computeDiscount(promotion: Promotion | null, gross: number): number {
  if (!promotion) return 0;
  if (promotion.type === "percentage") {
    if (promotion.basisPoints <= 0 || promotion.basisPoints > 10_000 || promotion.maxDiscount < 0) throw new FareError("Invalid promotion");
    return Math.min(multiplyBps(gross, promotion.basisPoints), promotion.maxDiscount, gross);
  }
  if (promotion.amount < 0) throw new FareError("Invalid promotion");
  return Math.min(promotion.amount, gross);
}

/** Mirrors FareEngine.cancellationFee in Swift. */
export function cancellationFee(
  category: RideCategory,
  status: string,
  secondsSinceAssignment: number,
  cancelledBy: "passenger" | "driver" | "system" | "admin",
  graceSeconds = 120,
  policies: Record<RideCategory, FarePolicy> = DEFAULT_POLICIES,
): number {
  if (cancelledBy !== "passenger") return 0;
  if (status === "DRIVER_ARRIVED") return policies[category].cancellationFee;
  if (status === "DRIVER_ASSIGNED" || status === "DRIVER_EN_ROUTE") {
    return secondsSinceAssignment > graceSeconds ? policies[category].cancellationFee : 0;
  }
  return 0;
}

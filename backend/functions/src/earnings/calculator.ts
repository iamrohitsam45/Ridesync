export const DEFAULT_COMMISSION_BPS = 2000; // 20%

export interface EarningTrip { rideId: string; fare: number; distanceMeters: number; completedAtMs: number }
export interface EarningsSummary { gross: number; commission: number; net: number; trips: number; distanceMeters: number }

const commissionFor = (fare: number, bps: number) => Math.floor((fare * bps + 5000) / 10_000);

/** Per-trip commission (half-up), matching EarningsCalculator.swift. */
export function summarize(trips: EarningTrip[], fromMs: number, toMs: number, bps = DEFAULT_COMMISSION_BPS): EarningsSummary {
  const inRange = trips.filter((t) => t.completedAtMs >= fromMs && t.completedAtMs < toMs);
  const gross = inRange.reduce((s, t) => s + t.fare, 0);
  const commission = inRange.reduce((s, t) => s + commissionFor(t.fare, bps), 0);
  return { gross, commission, net: gross - commission, trips: inRange.length, distanceMeters: inRange.reduce((s, t) => s + t.distanceMeters, 0) };
}

/** Day key in Asia/Kolkata (IST, UTC+5:30, no DST). */
export function istDayKey(ms: number): string {
  return new Date(ms + 330 * 60_000).toISOString().slice(0, 10);
}

export function driverShare(fare: number, bps = DEFAULT_COMMISSION_BPS): { commission: number; net: number } {
  const commission = commissionFor(fare, bps);
  return { commission, net: fare - commission };
}

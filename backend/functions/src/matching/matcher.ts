import { RideCategory } from "../rides/fareEngine";
import { distanceMeters, GeoPoint, isValidPoint } from "../utils/geo";

/** Shape stored at RTDB driverLocations/{driverId}. */
export interface DriverLocation {
  driverId: string;
  lat: number;
  lng: number;
  geohash: string;
  heading: number;
  speed: number;
  accuracy: number;
  category: RideCategory;
  available: boolean;
  online: boolean;
  verified: boolean;
  rating: number;
  updatedAt: number; // ms epoch (server timestamp)
}

export interface MatchRequest {
  pickup: GeoPoint;
  category: RideCategory;
  nowMs: number;
  radiusMeters?: number;
  maxLocationAgeMs?: number;
  maxAccuracyMeters?: number;
  excludedDriverIds?: string[];
  limit?: number;
}

export interface RankedDriver { driver: DriverLocation; distanceMeters: number; etaSeconds: number }

export const DISTANCE_BUCKET_METERS = 250;
const SPEED_KMH: Record<RideCategory, number> = { BIKE: 26, AUTO: 20, MINI: 22, PREMIUM: 22, XL: 20 };

export function etaSeconds(meters: number, category: RideCategory): number {
  const mps = (SPEED_KMH[category] * 1000) / 3600;
  return Math.max(60, Math.round((meters * 1.3) / mps));
}

export function radiusForAttempt(attempt: number, initial = 3000, maximum = 8000): number {
  return Math.min(maximum, initial * 1.5 ** Math.max(0, attempt));
}

export function isEligible(d: DriverLocation, r: MatchRequest): boolean {
  const excluded = new Set(r.excludedDriverIds ?? []);
  return d.online && d.verified && d.available && d.category === r.category && !excluded.has(d.driverId)
    && r.nowMs - d.updatedAt <= (r.maxLocationAgeMs ?? 60_000)
    && d.accuracy <= (r.maxAccuracyMeters ?? 100)
    && isValidPoint({ lat: d.lat, lng: d.lng });
}

/** Eligibility → 250 m distance bucket → rating desc → exact distance → id. Mirrors DriverMatcher.swift. */
export function rankDrivers(drivers: DriverLocation[], r: MatchRequest): RankedDriver[] {
  const radius = r.radiusMeters ?? 3000;
  return drivers
    .filter((d) => isEligible(d, r))
    .map((d) => {
      const m = distanceMeters({ lat: d.lat, lng: d.lng }, r.pickup);
      return { driver: d, distanceMeters: m, etaSeconds: etaSeconds(m, d.category) };
    })
    .filter((x) => x.distanceMeters <= radius)
    .sort((a, b) => {
      const ba = Math.floor(a.distanceMeters / DISTANCE_BUCKET_METERS);
      const bb = Math.floor(b.distanceMeters / DISTANCE_BUCKET_METERS);
      if (ba !== bb) return ba - bb;
      if (a.driver.rating !== b.driver.rating) return b.driver.rating - a.driver.rating;
      if (a.distanceMeters !== b.distanceMeters) return a.distanceMeters - b.distanceMeters;
      return a.driver.driverId < b.driver.driverId ? -1 : 1;
    })
    .slice(0, Math.max(0, r.limit ?? 5));
}

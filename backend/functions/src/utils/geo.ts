export interface GeoPoint { lat: number; lng: number }

const R = 6_371_008.8;
const rad = (d: number) => (d * Math.PI) / 180;

/** Haversine distance in meters (mirrors Geo.distanceMeters in Swift). */
export function distanceMeters(a: GeoPoint, b: GeoPoint): number {
  const dLat = rad(b.lat - a.lat);
  const dLon = rad(b.lng - a.lng);
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(rad(a.lat)) * Math.cos(rad(b.lat)) * Math.sin(dLon / 2) ** 2;
  return 2 * R * Math.asin(Math.min(1, Math.sqrt(h)));
}

export function isValidPoint(p: GeoPoint): boolean {
  return Number.isFinite(p.lat) && Number.isFinite(p.lng) && Math.abs(p.lat) <= 90 && Math.abs(p.lng) <= 180 && !(p.lat === 0 && p.lng === 0);
}

/** Reduces precision to ~110 m so unassigned drivers' exact positions are never exposed to passengers. */
export function coarsen(p: GeoPoint, decimals = 3): GeoPoint {
  const f = 10 ** decimals;
  return { lat: Math.round(p.lat * f) / f, lng: Math.round(p.lng * f) / f };
}

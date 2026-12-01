import { FieldValue } from "firebase-admin/firestore";
import * as logger from "firebase-functions/logger";
import { geohashQueryBounds } from "geofire-common";
import { db, rtdb } from "../utils/firebase";
import { RideCategory } from "../rides/fareEngine";
import { applyTransition, RideDoc, rideRef } from "../rides/rideStore";
import { DriverLocation, radiusForAttempt, rankDrivers } from "./matcher";
import { coarsen, GeoPoint } from "../utils/geo";

export const OFFER_TTL_MS = 20_000;
export const MAX_OFFER_ATTEMPTS = 6;
export const MAX_MATCHING_MS = 3 * 60_000;

/** Loads only drivers in geohash cells covering the radius — never the whole fleet. */
export async function loadNearbyDriverLocations(center: GeoPoint, radiusMeters: number): Promise<DriverLocation[]> {
  const bounds = geohashQueryBounds([center.lat, center.lng], radiusMeters);
  const snaps = await Promise.all(bounds.map(([start, end]) =>
    rtdb().ref("driverLocations").orderByChild("geohash").startAt(start).endAt(end).limitToFirst(100).get()));
  const byId = new Map<string, DriverLocation>();
  for (const snap of snaps) {
    snap.forEach((child) => {
      const v = child.val() as Partial<DriverLocation>;
      if (child.key && typeof v.lat === "number" && typeof v.lng === "number") byId.set(child.key, { ...(v as DriverLocation), driverId: child.key });
      return false;
    });
  }
  return [...byId.values()];
}

/**
 * Offers the ride to the next best driver. Each offer is time-limited; acceptRideRequest is the only path
 * to DRIVER_ASSIGNED and runs transactionally, so two drivers can never both win.
 */
export async function dispatchNext(rideId: string, nowMs = Date.now()): Promise<"offered" | "waiting" | "failed" | "noop"> {
  const pre = await rideRef(rideId).get();
  if (!pre.exists) return "noop";
  const ride0 = pre.data() as RideDoc;
  if (ride0.status !== "MATCHING") return "noop";

  const radius = radiusForAttempt(ride0.offerAttempts);
  const pickup = { lat: ride0.pickup.lat, lng: ride0.pickup.lng };
  const ranked = rankDrivers(await loadNearbyDriverLocations(pickup, radius), {
    pickup, category: ride0.category as RideCategory, nowMs, radiusMeters: radius, excludedDriverIds: ride0.rejectedDriverIds, limit: 5,
  });

  return db().runTransaction(async (tx) => {
    const snap = await tx.get(rideRef(rideId));
    const ride = snap.data() as RideDoc;
    if (ride.status !== "MATCHING") return "noop";
    if (ride.currentOffer && ride.currentOffer.expiresAtMs > nowMs) return "noop"; // an offer is still live

    // Pick the first ranked driver who is not busy (checked transactionally).
    const driverSnaps = await Promise.all(ranked.map((r) => tx.get(db().collection("drivers").doc(r.driver.driverId))));
    const choice = ranked.find((r, i) => driverSnaps[i].exists && !driverSnaps[i].get("activeRideId") && driverSnaps[i].get("verificationStatus") === "VERIFIED");

    const timedOut = nowMs - ride.matchingStartedAtMs > MAX_MATCHING_MS || ride.offerAttempts >= MAX_OFFER_ATTEMPTS;
    if (!choice) {
      if (timedOut) {
        applyTransition(tx, rideId, ride, "MATCH_FAILED", "system", "system", { currentOffer: null });
        tx.update(db().collection("users").doc(ride.passengerId), { activeRideId: null });
        return "failed";
      }
      tx.update(rideRef(rideId), { currentOffer: null, offerAttempts: FieldValue.increment(1) });
      return "waiting";
    }
    if (timedOut) {
      applyTransition(tx, rideId, ride, "MATCH_FAILED", "system", "system", { currentOffer: null });
      tx.update(db().collection("users").doc(ride.passengerId), { activeRideId: null });
      return "failed";
    }

    const expiresAtMs = nowMs + OFFER_TTL_MS;
    tx.set(rideRef(rideId).collection("offers").doc(choice.driver.driverId), {
      rideId,
      driverId: choice.driver.driverId,
      status: "PENDING",
      category: ride.category,
      pickup: { name: ride.pickup.name, ...coarsen({ lat: ride.pickup.lat, lng: ride.pickup.lng }) },
      destinationName: ride.destination.name,
      distanceToPickupMeters: Math.round(choice.distanceMeters),
      etaSeconds: choice.etaSeconds,
      estimatedFare: ride.estimatedFare.total,
      tripDistanceMeters: ride.estimatedFare.distanceMeters,
      passengerFirstName: ride.passengerName.split(" ")[0],
      expiresAtMs,
      createdAt: FieldValue.serverTimestamp(),
    });
    tx.update(rideRef(rideId), { currentOffer: { driverId: choice.driver.driverId, expiresAtMs }, offerAttempts: FieldValue.increment(1) });
    logger.info("Offer sent", { rideId, attempt: ride.offerAttempts + 1, distance: Math.round(choice.distanceMeters) });
    return "offered";
  });
}

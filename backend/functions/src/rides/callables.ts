import { FieldValue } from "firebase-admin/firestore";
import { HttpsError } from "firebase-functions/v2/https";
import { secureCall } from "../middleware/auth";
import {
  cancelRideSchema, createRideSchema, estimateFareSchema, nearbyDriversSchema, rideIdSchema, verifyOtpSchema,
} from "../validation/schemas";
import { db, rtdb } from "../utils/firebase";
import { cancellationFee, estimateFare, Promotion, RIDE_CATEGORIES, RideCategory } from "./fareEngine";
import { ACTIVE } from "./stateMachine";
import { actorFor, applyTransition, getRideForParticipant, RideDoc, rideRef } from "./rideStore";
import { dispatchNext, loadNearbyDriverLocations } from "../matching/dispatch";
import { rankDrivers } from "../matching/matcher";
import { coarsen, distanceMeters, isValidPoint } from "../utils/geo";
import { generateOtp, OtpRecord, verifyOtp } from "../utils/otp";
import { loadPromotion } from "../payments/promo";

/** Server-side surge per category from config/pricing (defaults to 1.0x). */
async function surgeFor(category: RideCategory): Promise<number> {
  const snap = await db().collection("config").doc("pricing").get();
  const value = snap.get(`surgeBasisPoints.${category}`);
  return typeof value === "number" && value >= 10_000 && value <= 30_000 ? value : 10_000;
}

/** Client route metrics come from MapKit; reject values inconsistent with straight-line distance. */
function assertPlausibleRoute(input: { pickup: { lat: number; lng: number }; destination: { lat: number; lng: number }; distanceMeters: number; durationSeconds: number }) {
  if (!isValidPoint(input.pickup) || !isValidPoint(input.destination)) throw new HttpsError("invalid-argument", "Invalid coordinates");
  const straight = distanceMeters(input.pickup, input.destination);
  if (straight < 100) throw new HttpsError("invalid-argument", "Pickup and destination are too close");
  if (input.distanceMeters < straight * 0.9 || input.distanceMeters > straight * 3 + 2_000) {
    throw new HttpsError("invalid-argument", "Route distance is not plausible", { reason: "route_mismatch" });
  }
  const minSeconds = input.distanceMeters / 25; // 90 km/h ceiling
  if (input.durationSeconds < minSeconds) throw new HttpsError("invalid-argument", "Route duration is not plausible");
}

export const estimateRideFare = secureCall("estimateRideFare", { schema: estimateFareSchema, rateLimit: "default" }, async (input) => {
  assertPlausibleRoute({ ...input, pickup: input.pickup, destination: input.destination });
  const promotion: Promotion | null = input.promoCode ? await loadPromotion(input.promoCode) : null;
  const estimates = await Promise.all(RIDE_CATEGORIES.map(async (c) =>
    estimateFare(c, input.distanceMeters, input.durationSeconds, await surgeFor(c), promotion)));
  return { estimates, promoApplied: promotion?.code ?? null, quotedAtMs: Date.now() };
});

/**
 * Returns a small, coarsened (~110 m) set of nearby available vehicles for the passenger map.
 * No driver ids or exact positions of unassigned drivers are ever exposed.
 */
export const findNearbyDrivers = secureCall("findNearbyDrivers", { schema: nearbyDriversSchema, rateLimit: "default" }, async (input) => {
  const pickup = { lat: input.lat, lng: input.lng };
  const all = await loadNearbyDriverLocations(pickup, 3_000);
  const result = RIDE_CATEGORIES.filter((c) => !input.category || c === input.category).flatMap((category) =>
    rankDrivers(all, { pickup, category, nowMs: Date.now(), radiusMeters: 3_000, limit: 4 }));
  return {
    vehicles: result.slice(0, 12).map((r) => ({ ...coarsen({ lat: r.driver.lat, lng: r.driver.lng }), heading: Math.round(r.driver.heading / 15) * 15, category: r.driver.category, etaSeconds: r.etaSeconds })),
  };
});

/**
 * Creates a ride. Idempotent by (passenger, idempotencyKey); rejects a second concurrent active booking.
 * The fare is recomputed here — the client estimate is never trusted.
 */
export const createRideRequest = secureCall("createRideRequest", { schema: createRideSchema, roles: ["passenger"], rateLimit: "createRide" }, async (input, ctx) => {
  assertPlausibleRoute(input);
  const promotion = input.promoCode ? await loadPromotion(input.promoCode) : null;
  const fare = estimateFare(input.category, input.distanceMeters, input.durationSeconds, await surgeFor(input.category), promotion);
  const idemRef = db().collection("idempotency").doc(`${ctx.uid}_${input.idempotencyKey}`);
  const userRef = db().collection("users").doc(ctx.uid);
  const newRideRef = db().collection("rides").doc();

  const rideId = await db().runTransaction(async (tx) => {
    const [idem, user] = await Promise.all([tx.get(idemRef), tx.get(userRef)]);
    if (idem.exists) return idem.get("rideId") as string; // retry of the same booking
    if (!user.exists) throw new HttpsError("failed-precondition", "Complete your profile first");
    const activeId = user.get("activeRideId") as string | null;
    if (activeId) {
      const active = await tx.get(rideRef(activeId));
      if (active.exists && ACTIVE.has(active.get("status"))) {
        throw new HttpsError("already-exists", "You already have an active ride", { reason: "active_ride", rideId: activeId });
      }
    }
    const nowMs = Date.now();
    const ride: RideDoc = {
      passengerId: ctx.uid,
      passengerName: (user.get("fullName") as string) ?? "Passenger",
      driverId: null,
      driver: null,
      participants: [ctx.uid],
      category: input.category,
      pickup: input.pickup,
      destination: input.destination,
      status: "REQUESTED",
      estimatedFare: fare,
      finalFare: null,
      cancellationFee: null,
      paymentMethod: input.paymentMethod,
      paymentStatus: null,
      idempotencyKey: input.idempotencyKey,
      currentOffer: null,
      offerAttempts: 0,
      rejectedDriverIds: [],
      matchingStartedAtMs: nowMs,
      assignedAtMs: null,
      startedAtMs: null,
      completedAtMs: null,
      createdAt: FieldValue.serverTimestamp(),
      updatedAt: FieldValue.serverTimestamp(),
    };
    tx.create(newRideRef, ride);
    tx.set(newRideRef.collection("events").doc(), { from: null, status: "REQUESTED", actor: "passenger", actorUid: ctx.uid, at: FieldValue.serverTimestamp() });
    applyTransition(tx, newRideRef.id, ride, "MATCHING", "system", "system");
    tx.update(userRef, { activeRideId: newRideRef.id });
    tx.set(idemRef, { rideId: newRideRef.id, createdAt: FieldValue.serverTimestamp() });
    return newRideRef.id;
  });

  const dispatch = await dispatchNext(rideId);
  return { rideId, fare, dispatch };
});

/** Transactional accept: exactly one driver can win; drivers cannot hold two rides. */
export const acceptRideRequest = secureCall("acceptRideRequest", { schema: rideIdSchema, roles: ["driver"] }, async ({ rideId }, ctx) => {
  const offerRef = rideRef(rideId).collection("offers").doc(ctx.uid);
  const driverRef = db().collection("drivers").doc(ctx.uid);
  await db().runTransaction(async (tx) => {
    const [rideSnap, offer, driver] = await Promise.all([tx.get(rideRef(rideId)), tx.get(offerRef), tx.get(driverRef)]);
    if (!rideSnap.exists || !offer.exists) throw new HttpsError("not-found", "Offer not found");
    const ride = rideSnap.data() as RideDoc;
    const nowMs = Date.now();
    if (ride.status !== "MATCHING" || ride.currentOffer?.driverId !== ctx.uid) throw new HttpsError("failed-precondition", "This ride is no longer available", { reason: "offer_taken" });
    if (offer.get("status") !== "PENDING" || (offer.get("expiresAtMs") as number) < nowMs) throw new HttpsError("deadline-exceeded", "Offer expired", { reason: "offer_expired" });
    if (!driver.exists || driver.get("verificationStatus") !== "VERIFIED") throw new HttpsError("permission-denied", "Driver not verified");
    if (driver.get("activeRideId")) throw new HttpsError("failed-precondition", "Finish your current ride first", { reason: "driver_busy" });
    const vehicleSnap = await tx.get(db().collection("vehicles").doc(ctx.uid));
    const vehicle = vehicleSnap.data() ?? {};
    const phone = String(driver.get("phone") ?? "");
    applyTransition(tx, rideId, ride, "DRIVER_ASSIGNED", "driver", ctx.uid, {
      driverId: ctx.uid,
      participants: [ride.passengerId, ctx.uid],
      driver: {
        name: driver.get("fullName"),
        rating: driver.get("rating") ?? 5,
        vehicle: { make: vehicle.make ?? "", model: vehicle.model ?? "", color: vehicle.color ?? "", registrationNumber: vehicle.registrationNumber ?? "", category: vehicle.category ?? ride.category },
        phoneMasked: phone.length >= 10 ? `+91 ${phone.slice(-10, -8)}•••••${phone.slice(-3)}` : "•••",
      },
      assignedAtMs: nowMs,
      currentOffer: null,
    });
    tx.update(offerRef, { status: "ACCEPTED", respondedAt: FieldValue.serverTimestamp() });
    tx.update(driverRef, { activeRideId: rideId });
    tx.set(rideRef(rideId).collection("private").doc("otp"), { ...generateOtp(nowMs), passengerId: ride.passengerId });
  });
  await rtdb().ref(`driverLocations/${ctx.uid}`).update({ available: false });
  const passengerId = (await rideRef(rideId).get()).get("passengerId") as string;
  await rtdb().ref(`rideTracking/${rideId}`).set({ driverId: ctx.uid, passengerId, startedAt: Date.now() });
  return { ok: true };
});

export const rejectRideRequest = secureCall("rejectRideRequest", { schema: rideIdSchema, roles: ["driver"] }, async ({ rideId }, ctx) => {
  const offerRef = rideRef(rideId).collection("offers").doc(ctx.uid);
  await db().runTransaction(async (tx) => {
    const [rideSnap, offer] = await Promise.all([tx.get(rideRef(rideId)), tx.get(offerRef)]);
    if (!offer.exists || offer.get("status") !== "PENDING") return;
    tx.update(offerRef, { status: "REJECTED", respondedAt: FieldValue.serverTimestamp() });
    if (rideSnap.exists && rideSnap.get("currentOffer.driverId") === ctx.uid) {
      tx.update(rideRef(rideId), { currentOffer: null, rejectedDriverIds: FieldValue.arrayUnion(ctx.uid) });
    }
  });
  return { dispatch: await dispatchNext(rideId) };
});

/** Moves DRIVER_ASSIGNED → DRIVER_EN_ROUTE when the driver starts navigating to pickup. */
export const beginPickup = secureCall("beginPickup", { schema: rideIdSchema, roles: ["driver"] }, async ({ rideId }, ctx) => {
  await db().runTransaction(async (tx) => {
    const ride = await getRideForParticipant(tx, rideId, ctx.uid);
    applyTransition(tx, rideId, ride, "DRIVER_EN_ROUTE", actorFor(ride, ctx.uid), ctx.uid);
  });
  return { ok: true };
});

export const confirmDriverArrival = secureCall("confirmDriverArrival", { schema: rideIdSchema, roles: ["driver"] }, async ({ rideId }, ctx) => {
  await db().runTransaction(async (tx) => {
    const ride = await getRideForParticipant(tx, rideId, ctx.uid);
    // Geofence: driver's last reported location must be within 300 m of pickup.
    const loc = (await rtdb().ref(`driverLocations/${ctx.uid}`).get()).val() as { lat?: number; lng?: number } | null;
    if (!loc || typeof loc.lat !== "number" || typeof loc.lng !== "number" || distanceMeters({ lat: loc.lat, lng: loc.lng }, ride.pickup) > 300) {
      throw new HttpsError("failed-precondition", "You are not at the pickup point yet", { reason: "not_at_pickup" });
    }
    applyTransition(tx, rideId, ride, "DRIVER_ARRIVED", actorFor(ride, ctx.uid), ctx.uid, { arrivedAtMs: Date.now() } as never);
  });
  return { ok: true };
});

export const verifyRideOTP = secureCall("verifyRideOTP", { schema: verifyOtpSchema, roles: ["driver"], rateLimit: "verifyOtp" }, async ({ rideId, code }, ctx) => {
  const otpRef = rideRef(rideId).collection("private").doc("otp");
  return db().runTransaction(async (tx) => {
    const ride = await getRideForParticipant(tx, rideId, ctx.uid);
    if (actorFor(ride, ctx.uid) !== "driver" || ride.status !== "DRIVER_ARRIVED") throw new HttpsError("failed-precondition", "PIN can be verified only after arrival");
    const otpSnap = await tx.get(otpRef);
    if (!otpSnap.exists) throw new HttpsError("not-found", "PIN not issued");
    const { result, next } = verifyOtp(otpSnap.data() as OtpRecord, code, Date.now());
    tx.update(otpRef, { attempts: next.attempts, used: next.used });
    return result;
  });
});

export const startRide = secureCall("startRide", { schema: rideIdSchema, roles: ["driver"] }, async ({ rideId }, ctx) => {
  await db().runTransaction(async (tx) => {
    const ride = await getRideForParticipant(tx, rideId, ctx.uid);
    const otp = await tx.get(rideRef(rideId).collection("private").doc("otp"));
    if (otp.get("used") !== true) throw new HttpsError("failed-precondition", "Verify the ride PIN first", { reason: "otp_required" });
    applyTransition(tx, rideId, ride, "IN_PROGRESS", actorFor(ride, ctx.uid), ctx.uid, { startedAtMs: Date.now() });
  });
  return { ok: true };
});

/** Completes the trip; final fare uses actual elapsed time (capped at 2× estimate) and the quoted distance. */
export const completeRide = secureCall("completeRide", { schema: rideIdSchema, roles: ["driver"] }, async ({ rideId }, ctx) => {
  const finalFare = await db().runTransaction(async (tx) => {
    const ride = await getRideForParticipant(tx, rideId, ctx.uid);
    const nowMs = Date.now();
    const elapsed = Math.round((nowMs - (ride.startedAtMs ?? nowMs)) / 1000);
    const duration = Math.min(Math.max(elapsed, 0), ride.estimatedFare.durationSeconds * 2);
    const promotion = ride.estimatedFare.promoCode ? await loadPromotion(ride.estimatedFare.promoCode, tx).catch(() => null) : null;
    const fare = estimateFare(ride.category, ride.estimatedFare.distanceMeters, duration, ride.estimatedFare.surgeBasisPoints, promotion);
    applyTransition(tx, rideId, ride, "COMPLETED", actorFor(ride, ctx.uid), ctx.uid, { finalFare: fare, completedAtMs: nowMs });
    applyTransition(tx, rideId, ride, "PAYMENT_PENDING", "system", "system", { paymentStatus: "PENDING" });
    tx.update(db().collection("users").doc(ride.passengerId), { activeRideId: null });
    tx.update(db().collection("drivers").doc(ctx.uid), { activeRideId: null, completedTrips: FieldValue.increment(1) });
    return fare;
  });
  await rtdb().ref(`driverLocations/${ctx.uid}`).update({ available: true });
  await rtdb().ref(`rideTracking/${rideId}`).remove();
  return { finalFare };
});

export const cancelRide = secureCall("cancelRide", { schema: cancelRideSchema }, async ({ rideId, reason }, ctx) => {
  const result = await db().runTransaction(async (tx) => {
    const ride = await getRideForParticipant(tx, rideId, ctx.uid);
    const actor = ctx.role === "admin" ? "admin" : actorFor(ride, ctx.uid);
    const nowMs = Date.now();
    const fee = cancellationFee(ride.category, ride.status, Math.round((nowMs - (ride.assignedAtMs ?? nowMs)) / 1000), actor);
    applyTransition(tx, rideId, ride, "CANCELLED", actor, ctx.uid, {
      cancellationFee: fee, paymentStatus: fee > 0 ? "PENDING" : null, currentOffer: null, cancelledBy: actor, cancelReason: reason ?? null,
    } as never, reason);
    tx.update(db().collection("users").doc(ride.passengerId), { activeRideId: null });
    if (ride.driverId) tx.update(db().collection("drivers").doc(ride.driverId), { activeRideId: null });
    return { fee, driverId: ride.driverId };
  });
  if (result.driverId) {
    await rtdb().ref(`driverLocations/${result.driverId}`).update({ available: true });
    await rtdb().ref(`rideTracking/${rideId}`).remove();
  }
  return { cancellationFee: result.fee };
});

import { FieldValue } from "firebase-admin/firestore";
import { HttpsError } from "firebase-functions/v2/https";
import { secureCall } from "../middleware/auth";
import { earningsSchema, ratingSchema, supportTicketSchema } from "../validation/schemas";
import { db } from "../utils/firebase";
import { EarningTrip, summarize } from "./calculator";
import { getRideForParticipant, rideRef } from "../rides/rideStore";

/** Authoritative earnings for a date range, computed from the driver's paid rides. */
export const calculateDriverEarnings = secureCall("calculateDriverEarnings", { schema: earningsSchema, roles: ["driver"] }, async (input, ctx) => {
  const snap = await db().collection("rides")
    .where("driverId", "==", ctx.uid).where("status", "==", "PAID")
    .where("completedAtMs", ">=", input.fromMs).where("completedAtMs", "<", input.toMs)
    .orderBy("completedAtMs", "desc").limit(500).get();
  const trips: EarningTrip[] = snap.docs.map((d) => ({
    rideId: d.id, fare: d.get("finalFare.total") ?? 0, distanceMeters: d.get("finalFare.distanceMeters") ?? 0, completedAtMs: d.get("completedAtMs"),
  }));
  const driver = await db().collection("drivers").doc(ctx.uid).get();
  return { summary: summarize(trips, input.fromMs, input.toMs), rating: driver.get("rating") ?? 5, truncated: snap.size === 500 };
});

export const submitDriverRating = secureCall("submitDriverRating", { schema: ratingSchema, roles: ["passenger"] }, async (input, ctx) => {
  const ratingRef = db().collection("ratings").doc(input.rideId); // one rating per ride
  await db().runTransaction(async (tx) => {
    const ride = await getRideForParticipant(tx, input.rideId, ctx.uid);
    if (ride.passengerId !== ctx.uid || !ride.driverId) throw new HttpsError("permission-denied", "Only the passenger can rate this ride");
    if (!["COMPLETED", "PAYMENT_PENDING", "PAID"].includes(ride.status)) throw new HttpsError("failed-precondition", "Ride not completed");
    const [existing, driver] = await Promise.all([tx.get(ratingRef), tx.get(db().collection("drivers").doc(ride.driverId))]);
    if (existing.exists) throw new HttpsError("already-exists", "Already rated");
    const count = (driver.get("ratingCount") as number) ?? 0, avg = (driver.get("rating") as number) ?? 5;
    const nextAvg = Math.round(((avg * count + input.stars) / (count + 1)) * 100) / 100;
    tx.create(ratingRef, { ...input, passengerId: ctx.uid, driverId: ride.driverId, createdAt: FieldValue.serverTimestamp() });
    tx.update(driver.ref, { rating: nextAvg, ratingCount: count + 1 });
    tx.update(rideRef(input.rideId), { passengerRating: input.stars });
  });
  return { ok: true };
});

export const createSupportTicket = secureCall("createSupportTicket", { schema: supportTicketSchema, rateLimit: "support" }, async (input, ctx) => {
  if (input.rideId) await db().runTransaction((tx) => getRideForParticipant(tx, input.rideId as string, ctx.uid));
  const ref = await db().collection("supportTickets").add({
    ...input, rideId: input.rideId ?? null, userId: ctx.uid, status: "OPEN",
    priority: input.category === "SAFETY" ? "HIGH" : "NORMAL", createdAt: FieldValue.serverTimestamp(),
  });
  return { ticketId: ref.id };
});

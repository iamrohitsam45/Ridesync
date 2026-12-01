import { FieldValue } from "firebase-admin/firestore";
import { onSchedule } from "firebase-functions/v2/scheduler";
import * as logger from "firebase-functions/logger";
import { db, REGION, rtdb } from "../utils/firebase";
import { dispatchNext } from "./dispatch";

/** Every minute: expire stale offers and re-dispatch (radius expands with each attempt). */
export const expireRideOffers = onSchedule({ schedule: "every 1 minutes", region: REGION }, async () => {
  const nowMs = Date.now();
  const matching = await db().collection("rides").where("status", "==", "MATCHING").limit(200).get();
  let redispatched = 0;
  for (const doc of matching.docs) {
    const offer = doc.get("currentOffer") as { driverId: string; expiresAtMs: number } | null;
    if (offer && offer.expiresAtMs > nowMs) continue;
    if (offer) {
      await doc.ref.collection("offers").doc(offer.driverId).set({ status: "EXPIRED" }, { merge: true });
      await doc.ref.update({ currentOffer: null, rejectedDriverIds: FieldValue.arrayUnion(offer.driverId) });
    }
    await dispatchNext(doc.id, nowMs);
    redispatched++;
  }
  logger.info("expireRideOffers", { scanned: matching.size, redispatched });
});

/** Every 5 minutes: drop driver locations not refreshed for 10 minutes (crashed apps, lost network). */
export const cleanupStaleDriverLocations = onSchedule({ schedule: "every 5 minutes", region: REGION }, async () => {
  const cutoff = Date.now() - 10 * 60_000;
  const stale = await rtdb().ref("driverLocations").orderByChild("updatedAt").endAt(cutoff).limitToFirst(500).get();
  const updates: Record<string, null> = {};
  stale.forEach((child) => { updates[`driverLocations/${child.key}`] = null; updates[`driverPresence/${child.key}`] = null; return false; });
  if (Object.keys(updates).length) await rtdb().ref().update(updates);
  logger.info("cleanupStaleDriverLocations", { removed: Object.keys(updates).length / 2 });
});

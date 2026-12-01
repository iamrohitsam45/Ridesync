import { FieldValue } from "firebase-admin/firestore";
import { HttpsError } from "firebase-functions/v2/https";
import { z } from "zod";
import { secureCall } from "../middleware/auth";
import { initializeUserProfileSchema, registerDriverSchema, registerVehicleSchema, verifyDriverSchema } from "../validation/schemas";
import { adminAuth, db, rtdb } from "../utils/firebase";
import { writeAudit } from "../utils/audit";
import { ACTIVE, RideStatus } from "../rides/stateMachine";

/**
 * Creates users/{uid} and sets the role custom claim. Role can be set once; "admin" cannot be requested
 * (the schema rejects it) and is only granted via scripts/grant-admin.ts with service credentials.
 */
export const initializeUserProfile = secureCall("initializeUserProfile", { schema: initializeUserProfileSchema, enforceAppCheck: true }, async (input, ctx) => {
  const user = await adminAuth().getUser(ctx.uid);
  const ref = db().collection("users").doc(ctx.uid);
  const created = await db().runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (snap.exists) {
      if (snap.get("role") !== input.role) throw new HttpsError("failed-precondition", "Role already set for this account");
      return false;
    }
    tx.set(ref, {
      fullName: input.fullName,
      email: user.email ?? null,
      phone: input.phone ?? user.phoneNumber ?? null,
      role: input.role,
      rating: 5,
      ratingCount: 0,
      acceptedTermsAt: FieldValue.serverTimestamp(),
      createdAt: FieldValue.serverTimestamp(),
      activeRideId: null,
    });
    tx.set(db().collection("wallets").doc(ctx.uid), { balance: 0, currency: "INR", updatedAt: FieldValue.serverTimestamp() });
    return true;
  });
  if (created) await adminAuth().setCustomUserClaims(ctx.uid, { ...(user.customClaims ?? {}), role: input.role });
  return { created, role: input.role };
});

export const registerDriver = secureCall("registerDriver", { schema: registerDriverSchema, roles: ["driver"] }, async (input, ctx) => {
  await db().collection("drivers").doc(ctx.uid).set({
    fullName: input.fullName,
    phone: input.phone,
    licenseNumber: input.licenseNumber,
    verificationStatus: "PENDING",
    rating: 5,
    ratingCount: 0,
    completedTrips: 0,
    activeRideId: null,
    vehicleId: null,
    updatedAt: FieldValue.serverTimestamp(),
  }, { merge: true });
  return { verificationStatus: "PENDING" };
});

export const registerVehicle = secureCall("registerVehicle", { schema: registerVehicleSchema, roles: ["driver"] }, async (input, ctx) => {
  const vehicleRef = db().collection("vehicles").doc(ctx.uid);
  await db().runTransaction(async (tx) => {
    const driver = await tx.get(db().collection("drivers").doc(ctx.uid));
    if (!driver.exists) throw new HttpsError("failed-precondition", "Register as a driver first");
    // Registration numbers are unique platform-wide.
    const dup = await tx.get(db().collection("vehicles").where("registrationNumber", "==", input.registrationNumber).limit(1));
    if (!dup.empty && dup.docs[0].id !== ctx.uid) throw new HttpsError("already-exists", "Vehicle already registered");
    tx.set(vehicleRef, { ...input, ownerId: ctx.uid, updatedAt: FieldValue.serverTimestamp() });
    // A vehicle change requires re-verification.
    tx.update(driver.ref, { vehicleId: vehicleRef.id, category: input.category, verificationStatus: "PENDING" });
  });
  return { vehicleId: vehicleRef.id };
});

export const verifyDriver = secureCall("verifyDriver", { schema: verifyDriverSchema, roles: ["admin"] }, async (input, ctx) => {
  await db().runTransaction(async (tx) => {
    const ref = db().collection("drivers").doc(input.driverId);
    const snap = await tx.get(ref);
    if (!snap.exists) throw new HttpsError("not-found", "Driver not found");
    if (!snap.get("vehicleId")) throw new HttpsError("failed-precondition", "Driver has no vehicle");
    tx.update(ref, { verificationStatus: input.decision, verifiedBy: ctx.uid, verifiedAt: FieldValue.serverTimestamp() });
    writeAudit("verifyDriver", ctx.uid, { driverId: input.driverId }, tx, { decision: input.decision, note: input.note ?? null });
  });
  return { ok: true };
});

/**
 * Deletes the account. Refused during an active ride. Personal data is removed; financial records
 * (payments, ride receipts) are retained but anonymised for accounting/legal retention.
 */
export const deleteUserAccount = secureCall("deleteUserAccount", { schema: z.object({ confirm: z.literal(true) }).strict() }, async (_input, ctx) => {
  const userRef = db().collection("users").doc(ctx.uid);
  const user = await userRef.get();
  const activeRideId = user.get("activeRideId") as string | null;
  if (activeRideId) {
    const ride = await db().collection("rides").doc(activeRideId).get();
    if (ride.exists && ACTIVE.has(ride.get("status") as RideStatus)) {
      throw new HttpsError("failed-precondition", "Finish or cancel your active ride before deleting your account");
    }
  }
  await db().recursiveDelete(db().collection("savedPlaces").doc(ctx.uid));
  await db().recursiveDelete(db().collection("notifications").doc(ctx.uid));
  await db().collection("drivers").doc(ctx.uid).delete().catch(() => undefined);
  await db().collection("vehicles").doc(ctx.uid).delete().catch(() => undefined);
  await rtdb().ref(`driverLocations/${ctx.uid}`).remove();
  await rtdb().ref(`driverPresence/${ctx.uid}`).remove();
  await userRef.set({ deleted: true, fullName: "Deleted user", email: null, phone: null, deletedAt: FieldValue.serverTimestamp() });
  await writeAudit("deleteUserAccount", ctx.uid, { uid: ctx.uid });
  await adminAuth().deleteUser(ctx.uid);
  return { deleted: true };
});

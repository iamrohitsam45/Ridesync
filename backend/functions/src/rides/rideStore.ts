import { DocumentReference, FieldValue, Transaction } from "firebase-admin/firestore";
import { HttpsError } from "firebase-functions/v2/https";
import { db } from "../utils/firebase";
import { FareBreakdown, RideCategory } from "./fareEngine";
import { assertTransition, RideActor, RideStatus } from "./stateMachine";

export interface PlaceDoc { name: string; address: string; lat: number; lng: number }

export interface RideDoc {
  passengerId: string;
  passengerName: string;
  driverId: string | null;
  driver: { name: string; rating: number; vehicle: Record<string, unknown>; phoneMasked: string } | null;
  participants: string[];
  category: RideCategory;
  pickup: PlaceDoc;
  destination: PlaceDoc;
  status: RideStatus;
  estimatedFare: FareBreakdown;
  finalFare: FareBreakdown | null;
  cancellationFee: number | null;
  paymentMethod: "UPI" | "CARD" | "CASH" | "WALLET";
  paymentStatus: string | null;
  idempotencyKey: string;
  currentOffer: { driverId: string; expiresAtMs: number } | null;
  offerAttempts: number;
  rejectedDriverIds: string[];
  matchingStartedAtMs: number;
  assignedAtMs: number | null;
  startedAtMs: number | null;
  completedAtMs: number | null;
  createdAt: FirebaseFirestore.Timestamp | FieldValue;
  updatedAt: FirebaseFirestore.Timestamp | FieldValue;
}

export const rideRef = (rideId: string) => db().collection("rides").doc(rideId) as DocumentReference<RideDoc>;

export async function getRideForParticipant(tx: Transaction, rideId: string, uid: string): Promise<RideDoc> {
  const snap = await tx.get(rideRef(rideId));
  if (!snap.exists) throw new HttpsError("not-found", "Ride not found");
  const ride = snap.data() as RideDoc;
  if (!ride.participants.includes(uid)) throw new HttpsError("permission-denied", "Not your ride"); // never reveal existence details
  return ride;
}

export function actorFor(ride: RideDoc, uid: string): RideActor {
  if (ride.passengerId === uid) return "passenger";
  if (ride.driverId === uid) return "driver";
  throw new HttpsError("permission-denied", "Not your ride");
}

/** Validated transition + lifecycle event, inside a transaction. Reads must already be done by the caller. */
export function applyTransition(
  tx: Transaction, rideId: string, ride: RideDoc, to: RideStatus, actor: RideActor, actorUid: string,
  extra: Partial<Record<keyof RideDoc, unknown>> = {}, note?: string,
): void {
  assertTransition(ride.status, to, actor);
  tx.update(rideRef(rideId), { ...extra, status: to, updatedAt: FieldValue.serverTimestamp() });
  tx.set(rideRef(rideId).collection("events").doc(), {
    from: ride.status, status: to, actor, actorUid, note: note ?? null, at: FieldValue.serverTimestamp(),
  });
  ride.status = to; // keep the in-memory copy consistent for chained transitions
}

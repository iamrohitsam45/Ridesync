import { FieldValue } from "firebase-admin/firestore";
import { onDocumentCreated, onDocumentUpdated } from "firebase-functions/v2/firestore";
import * as logger from "firebase-functions/logger";
import { db, messaging, REGION } from "../utils/firebase";
import { RideStatus } from "../rides/stateMachine";

const COPY: Partial<Record<RideStatus, { to: "passenger" | "driver" | "both"; title: string; body: string }>> = {
  DRIVER_ASSIGNED: { to: "passenger", title: "Driver assigned", body: "Your driver is getting ready." },
  DRIVER_EN_ROUTE: { to: "passenger", title: "Driver on the way", body: "Track your driver live in the app." },
  DRIVER_ARRIVED: { to: "passenger", title: "Your driver has arrived", body: "Share your ride PIN to start the trip." },
  IN_PROGRESS: { to: "passenger", title: "Trip started", body: "Enjoy your ride." },
  PAYMENT_PENDING: { to: "passenger", title: "Trip completed", body: "Please complete your payment." },
  PAID: { to: "both", title: "Payment received", body: "Thanks for riding with RideSync." },
  CANCELLED: { to: "both", title: "Ride cancelled", body: "This ride was cancelled." },
  MATCH_FAILED: { to: "passenger", title: "No drivers available", body: "Please try again in a few minutes." },
};

/** Writes an in-app notification and sends FCM to the user's registered tokens (no PII/location in payloads). */
export async function notifyUser(uid: string, title: string, body: string, data: Record<string, string>) {
  await db().collection("notifications").doc(uid).collection("items").add({ title, body, data, read: false, createdAt: FieldValue.serverTimestamp() });
  const tokens = ((await db().collection("users").doc(uid).get()).get("fcmTokens") as string[] | undefined) ?? [];
  if (!tokens.length) return;
  const res = await messaging().sendEachForMulticast({ tokens: tokens.slice(0, 10), notification: { title, body }, data, apns: { payload: { aps: { sound: "default" } } } });
  const stale = res.responses.map((r, i) => (!r.success && /registration-token-not-registered|invalid-argument/.test(r.error?.code ?? "") ? tokens[i] : null)).filter(Boolean);
  if (stale.length) await db().collection("users").doc(uid).update({ fcmTokens: FieldValue.arrayRemove(...stale) });
}

export const sendRideNotification = onDocumentUpdated({ document: "rides/{rideId}", region: REGION }, async (event) => {
  const before = event.data?.before.data(), after = event.data?.after.data();
  if (!before || !after || before.status === after.status) return;
  const copy = COPY[after.status as RideStatus];
  if (!copy) return;
  const targets = copy.to === "both" ? [after.passengerId, after.driverId] : [copy.to === "passenger" ? after.passengerId : after.driverId];
  await Promise.all(targets.filter(Boolean).map((uid: string) => notifyUser(uid, copy.title, copy.body, { rideId: event.params.rideId, status: after.status })));
  logger.info("Ride notification", { rideId: event.params.rideId, status: after.status });
});

export const sendChatNotification = onDocumentCreated({ document: "rides/{rideId}/messages/{messageId}", region: REGION }, async (event) => {
  const msg = event.data?.data();
  if (!msg) return;
  const ride = (await db().collection("rides").doc(event.params.rideId).get()).data();
  if (!ride) return;
  const recipient = msg.senderId === ride.passengerId ? ride.driverId : ride.passengerId;
  if (!recipient) return;
  // Message text is deliberately not included in the push payload.
  await notifyUser(recipient, "New message", "You have a new message about your ride", { rideId: event.params.rideId, type: "chat" });
});

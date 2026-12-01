import { FieldValue } from "firebase-admin/firestore";
import { HttpsError } from "firebase-functions/v2/https";
import { secureCall } from "../middleware/auth";
import { confirmPaymentSchema, createPaymentSchema, refundSchema, rideIdSchema, topUpSchema } from "../validation/schemas";
import { db } from "../utils/firebase";
import { applyTransition, getRideForParticipant, RideDoc, rideRef } from "../rides/rideStore";
import { applyWalletTransaction } from "./ledger";
import { driverShare, istDayKey } from "../earnings/calculator";
import { writeAudit } from "../utils/audit";

/**
 * SANDBOX PAYMENT PROVIDER. No real money moves and no card/UPI data is ever collected.
 * The client never reports success: the outcome is decided here and written by the server.
 */
interface PaymentDoc {
  rideId: string; payerId: string; driverId: string | null; amount: number; currency: "INR";
  method: "UPI" | "CARD" | "CASH" | "WALLET"; status: "PENDING" | "PROCESSING" | "SUCCEEDED" | "FAILED" | "REFUNDED";
  provider: "sandbox"; idempotencyKey: string; failureReason: string | null; attempts: number;
}

export const createSandboxPayment = secureCall("createSandboxPayment", { schema: createPaymentSchema, roles: ["passenger"], rateLimit: "payment" }, async (input, ctx) => {
  const paymentRef = db().collection("payments").doc(`${input.rideId}_${input.idempotencyKey}`);
  return db().runTransaction(async (tx) => {
    const existing = await tx.get(paymentRef);
    if (existing.exists) return { paymentId: paymentRef.id, ...(existing.data() as PaymentDoc) };
    const ride = await getRideForParticipant(tx, input.rideId, ctx.uid);
    if (ride.passengerId !== ctx.uid) throw new HttpsError("permission-denied", "Only the passenger pays");
    const payable = ride.status === "PAYMENT_PENDING" ? ride.finalFare?.total ?? 0
      : ride.status === "CANCELLED" && ride.paymentStatus === "PENDING" ? ride.cancellationFee ?? 0 : 0;
    if (payable <= 0) throw new HttpsError("failed-precondition", "Nothing to pay for this ride");
    const doc: PaymentDoc = {
      rideId: input.rideId, payerId: ctx.uid, driverId: ride.driverId, amount: payable, currency: "INR", method: input.method,
      status: "PENDING", provider: "sandbox", idempotencyKey: input.idempotencyKey, failureReason: null, attempts: 0,
    };
    tx.create(paymentRef, { ...doc, createdAt: FieldValue.serverTimestamp() });
    return { paymentId: paymentRef.id, ...doc };
  });
});

export const confirmSandboxPayment = secureCall("confirmSandboxPayment", { schema: confirmPaymentSchema, rateLimit: "payment" }, async (input, ctx) => {
  const paymentRef = db().collection("payments").doc(input.paymentId);
  return db().runTransaction(async (tx) => {
    const snap = await tx.get(paymentRef);
    if (!snap.exists) throw new HttpsError("not-found", "Payment not found");
    const p = snap.data() as PaymentDoc;
    if (p.status === "SUCCEEDED") return { status: p.status }; // idempotent
    if (p.status !== "PENDING" && p.status !== "FAILED") throw new HttpsError("failed-precondition", `Payment is ${p.status}`);
    // Cash is confirmed by the driver who collected it; everything else by the payer.
    const confirmer = p.method === "CASH" ? p.driverId : p.payerId;
    if (confirmer !== ctx.uid) throw new HttpsError("permission-denied", "Not allowed to confirm this payment");

    const rideSnap = await tx.get(rideRef(p.rideId));
    const ride = rideSnap.data() as RideDoc;
    const walletRef = db().collection("wallets").doc(p.payerId);
    const wallet = p.method === "WALLET" ? await tx.get(walletRef) : null;

    let failureReason: string | null = null;
    let newBalance: number | null = null;
    if (p.method === "WALLET") {
      try { newBalance = applyWalletTransaction((wallet?.get("balance") as number) ?? 0, "RIDE_PAYMENT", -p.amount); } catch (e) { failureReason = (e as Error).message; }
    } else if ((p.method === "UPI" || p.method === "CARD") && input.simulateFailure) {
      failureReason = "Sandbox: payment declined (simulated)";
    }

    if (failureReason) {
      tx.update(paymentRef, { status: "FAILED", failureReason, attempts: FieldValue.increment(1), updatedAt: FieldValue.serverTimestamp() });
      tx.update(rideRef(p.rideId), { paymentStatus: "FAILED" });
      return { status: "FAILED", failureReason };
    }

    if (newBalance !== null) {
      tx.update(walletRef, { balance: newBalance, updatedAt: FieldValue.serverTimestamp() });
      tx.set(walletRef.collection("transactions").doc(`pay_${snap.id}`), { kind: "RIDE_PAYMENT", amount: -p.amount, reference: p.rideId, createdAt: FieldValue.serverTimestamp() });
    }
    tx.update(paymentRef, { status: "SUCCEEDED", failureReason: null, attempts: FieldValue.increment(1), succeededAt: FieldValue.serverTimestamp() });
    if (ride.status === "PAYMENT_PENDING") applyTransition(tx, p.rideId, ride, "PAID", "system", "system", { paymentStatus: "SUCCEEDED" });
    else tx.update(rideRef(p.rideId), { paymentStatus: "SUCCEEDED" });

    // Authoritative driver earnings, written in the same transaction as the payment.
    if (p.driverId) {
      const { commission, net } = driverShare(p.amount);
      const day = istDayKey(Date.now());
      tx.set(db().collection("driverEarnings").doc(p.driverId), {
        totalGross: FieldValue.increment(p.amount), totalCommission: FieldValue.increment(commission), totalNet: FieldValue.increment(net),
        totalTrips: FieldValue.increment(ride.status === "PAID" ? 1 : 0),
        totalDistanceMeters: FieldValue.increment(ride.finalFare?.distanceMeters ?? 0),
        daily: { [day]: { net: FieldValue.increment(net), gross: FieldValue.increment(p.amount), trips: FieldValue.increment(1) } },
        updatedAt: FieldValue.serverTimestamp(),
      }, { merge: true });
    }
    return { status: "SUCCEEDED" };
  });
});

export const processRefund = secureCall("processRefund", { schema: refundSchema, roles: ["admin"] }, async (input, ctx) => {
  const paymentRef = db().collection("payments").doc(input.paymentId);
  await db().runTransaction(async (tx) => {
    const snap = await tx.get(paymentRef);
    if (!snap.exists || snap.get("status") !== "SUCCEEDED") throw new HttpsError("failed-precondition", "Only successful payments can be refunded");
    const payerId = snap.get("payerId") as string, amount = snap.get("amount") as number;
    const walletRef = db().collection("wallets").doc(payerId);
    const wallet = await tx.get(walletRef);
    tx.update(paymentRef, { status: "REFUNDED", refundReason: input.reason, refundedAt: FieldValue.serverTimestamp() });
    tx.set(walletRef, { balance: applyWalletTransaction((wallet.get("balance") as number) ?? 0, "REFUND", amount) }, { merge: true });
    tx.set(walletRef.collection("transactions").doc(`refund_${snap.id}`), { kind: "REFUND", amount, reference: snap.get("rideId"), createdAt: FieldValue.serverTimestamp() });
    writeAudit("processRefund", ctx.uid, { paymentId: input.paymentId }, tx, { amount, reason: input.reason });
  });
  return { ok: true };
});

/** Demo wallet top-up (sandbox money only), idempotent per key. */
export const topUpWallet = secureCall("topUpWallet", { schema: topUpSchema, rateLimit: "payment" }, async (input, ctx) => {
  const walletRef = db().collection("wallets").doc(ctx.uid);
  const txRef = walletRef.collection("transactions").doc(`topup_${input.idempotencyKey}`);
  return db().runTransaction(async (tx) => {
    const [wallet, existing] = await Promise.all([tx.get(walletRef), tx.get(txRef)]);
    const balance = (wallet.get("balance") as number) ?? 0;
    if (existing.exists) return { balance };
    const next = applyWalletTransaction(balance, "TOP_UP", input.amount);
    tx.set(walletRef, { balance: next, currency: "INR", updatedAt: FieldValue.serverTimestamp() }, { merge: true });
    tx.set(txRef, { kind: "TOP_UP", amount: input.amount, reference: "sandbox", createdAt: FieldValue.serverTimestamp() });
    return { balance: next };
  });
});

/** Structured receipt; the iOS app renders it to PDF with PDFKit. */
export const generateRideReceipt = secureCall("generateRideReceipt", { schema: rideIdSchema }, async ({ rideId }, ctx) => {
  return db().runTransaction(async (tx) => {
    const ride = await getRideForParticipant(tx, rideId, ctx.uid);
    if (ride.status !== "PAID") throw new HttpsError("failed-precondition", "Receipt is available after payment");
    return {
      receiptNumber: `RS-${rideId.slice(0, 8).toUpperCase()}`,
      rideId, category: ride.category, pickup: ride.pickup.name, destination: ride.destination.name,
      passengerName: ride.passengerName, driverName: ride.driver?.name ?? null, vehicle: ride.driver?.vehicle ?? null,
      fare: ride.finalFare, paymentMethod: ride.paymentMethod, completedAtMs: ride.completedAtMs,
    };
  });
});

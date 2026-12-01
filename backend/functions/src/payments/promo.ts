import { Transaction } from "firebase-admin/firestore";
import { HttpsError } from "firebase-functions/v2/https";
import { secureCall } from "../middleware/auth";
import { promoSchema } from "../validation/schemas";
import { db } from "../utils/firebase";
import { Promotion } from "../rides/fareEngine";

/** promoCodes/{CODE}: { type, basisPoints?, maxDiscount?, amount?, active, expiresAtMs } — admin-managed. */
export async function loadPromotion(code: string, tx?: Transaction): Promise<Promotion> {
  const ref = db().collection("promoCodes").doc(code.toUpperCase());
  const snap = tx ? await tx.get(ref) : await ref.get();
  const d = snap.data();
  if (!snap.exists || !d || d.active !== true || (typeof d.expiresAtMs === "number" && d.expiresAtMs < Date.now())) {
    throw new HttpsError("not-found", "Promo code is invalid or expired", { reason: "promo_invalid" });
  }
  if (d.type === "percentage") return { type: "percentage", code: snap.id, basisPoints: d.basisPoints, maxDiscount: d.maxDiscount };
  return { type: "flat", code: snap.id, amount: d.amount };
}

export const validatePromoCode = secureCall("validatePromoCode", { schema: promoSchema, rateLimit: "promo" }, async ({ code }) => {
  const promo = await loadPromotion(code);
  return { valid: true, promo };
});

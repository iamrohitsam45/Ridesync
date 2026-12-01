import type { Firestore } from "firebase-admin/firestore";

export interface RateWindow { windowStart: number; count: number }
export interface RateDecision { allowed: boolean; next: RateWindow; retryAfterMs: number }

/** Fixed-window limiter (pure). */
export function evaluateRateLimit(current: RateWindow | undefined, nowMs: number, limit: number, windowMs: number): RateDecision {
  if (!current || nowMs - current.windowStart >= windowMs) {
    return { allowed: true, next: { windowStart: nowMs, count: 1 }, retryAfterMs: 0 };
  }
  if (current.count >= limit) {
    return { allowed: false, next: current, retryAfterMs: current.windowStart + windowMs - nowMs };
  }
  return { allowed: true, next: { ...current, count: current.count + 1 }, retryAfterMs: 0 };
}

export const LIMITS = {
  createRide: { limit: 5, windowMs: 60_000 },
  verifyOtp: { limit: 10, windowMs: 60_000 },
  payment: { limit: 10, windowMs: 60_000 },
  message: { limit: 30, windowMs: 60_000 },
  support: { limit: 5, windowMs: 3_600_000 },
  promo: { limit: 10, windowMs: 60_000 },
  default: { limit: 60, windowMs: 60_000 },
} as const;

export type LimitName = keyof typeof LIMITS;

/** Transactionally enforces a per-user limit stored in rateLimits/{uid_op}. */
export async function enforceRateLimit(db: Firestore, uid: string, op: LimitName, nowMs = Date.now()): Promise<RateDecision> {
  const { limit, windowMs } = LIMITS[op];
  const ref = db.collection("rateLimits").doc(`${uid}_${op}`);
  return db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const decision = evaluateRateLimit(snap.exists ? (snap.data() as RateWindow) : undefined, nowMs, limit, windowMs);
    if (decision.allowed) tx.set(ref, decision.next);
    return decision;
  });
}

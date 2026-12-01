import { randomInt, timingSafeEqual } from "crypto";

export const OTP_DIGITS = 4;
export const OTP_MAX_ATTEMPTS = 3;
export const OTP_VALIDITY_MS = 30 * 60 * 1000;

export interface OtpRecord { code: string; issuedAt: number; attempts: number; used: boolean }

export type OtpResult =
  | { status: "verified" }
  | { status: "incorrect"; remainingAttempts: number }
  | { status: "locked" | "expired" | "alreadyUsed" };

/** Cryptographically secure 4-digit PIN. */
export function generateOtp(nowMs: number, rand: (max: number) => number = (max) => randomInt(max)): OtpRecord {
  return { code: String(rand(10 ** OTP_DIGITS)).padStart(OTP_DIGITS, "0"), issuedAt: nowMs, attempts: 0, used: false };
}

function safeEqual(a: string, b: string): boolean {
  const x = Buffer.from(a), y = Buffer.from(b);
  return x.length === y.length && timingSafeEqual(x, y);
}

/** Pure verification: returns the result and the record to persist (attempts are always persisted). */
export function verifyOtp(record: OtpRecord, candidate: string, nowMs: number): { result: OtpResult; next: OtpRecord } {
  if (record.used) return { result: { status: "alreadyUsed" }, next: record };
  if (record.attempts >= OTP_MAX_ATTEMPTS) return { result: { status: "locked" }, next: record };
  if (nowMs - record.issuedAt > OTP_VALIDITY_MS) return { result: { status: "expired" }, next: record };
  if (safeEqual(candidate.trim(), record.code)) return { result: { status: "verified" }, next: { ...record, used: true } };
  const attempts = record.attempts + 1;
  const next = { ...record, attempts };
  return attempts >= OTP_MAX_ATTEMPTS
    ? { result: { status: "locked" }, next }
    : { result: { status: "incorrect", remainingAttempts: OTP_MAX_ATTEMPTS - attempts }, next };
}

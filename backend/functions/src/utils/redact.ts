/** Removes sensitive values before anything is written to logs. */
const SENSITIVE_KEYS = /^(password|otp|code|token|fcmtoken|phone|email|lat|lng|latitude|longitude|card|cardnumber|upi|vpa|text|message|authorization)$/i;

export function redact(value: unknown, depth = 0): unknown {
  if (depth > 6) return "[depth]";
  if (Array.isArray(value)) return value.map((v) => redact(v, depth + 1));
  if (value && typeof value === "object") {
    const out: Record<string, unknown> = {};
    for (const [k, v] of Object.entries(value as Record<string, unknown>)) {
      out[k] = SENSITIVE_KEYS.test(k) ? "[redacted]" : redact(v, depth + 1);
    }
    return out;
  }
  return value;
}

import { HttpsError } from "firebase-functions/v2/https";
import * as logger from "firebase-functions/logger";
import { ZodError } from "zod";
import { FareError } from "../rides/fareEngine";
import { TransitionError } from "../rides/stateMachine";
import { WalletError } from "../payments/ledger";
import { redact } from "./redact";

/** Maps internal errors to structured, client-safe HttpsErrors. */
export function toHttpsError(error: unknown, context: Record<string, unknown> = {}): HttpsError {
  if (error instanceof HttpsError) return error;
  if (error instanceof ZodError) {
    return new HttpsError("invalid-argument", "Invalid request", { issues: error.issues.map((i) => ({ path: i.path.join("."), message: i.message })) });
  }
  if (error instanceof TransitionError) return new HttpsError("failed-precondition", error.message, { reason: `transition_${error.code}` });
  if (error instanceof FareError) return new HttpsError("invalid-argument", error.message, { reason: "fare" });
  if (error instanceof WalletError) return new HttpsError("failed-precondition", error.message, { reason: error.code });
  logger.error("Unhandled function error", { error: String(error), ...(redact(context) as object) });
  return new HttpsError("internal", "Something went wrong. Please try again.");
}

export const fail = (code: ConstructorParameters<typeof HttpsError>[0], message: string, reason?: string) =>
  new HttpsError(code, message, reason ? { reason } : undefined);

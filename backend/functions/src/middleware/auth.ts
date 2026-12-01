import { CallableRequest, HttpsError, onCall } from "firebase-functions/v2/https";
import * as logger from "firebase-functions/logger";
import { ZodType, ZodTypeDef } from "zod";
import { db, REGION } from "../utils/firebase";
import { toHttpsError } from "../utils/errors";
import { enforceRateLimit, LimitName } from "./rateLimit";
import { redact } from "../utils/redact";

export type Role = "passenger" | "driver" | "admin";

export interface AuthedContext {
  uid: string;
  role: Role | undefined;
  emailVerified: boolean;
  raw: CallableRequest<unknown>;
}

interface Options<I> {
  schema: ZodType<I, ZodTypeDef, unknown>;
  roles?: Role[];
  rateLimit?: LimitName;
  /** App Check is enforced in production; disabled automatically in the emulator. */
  enforceAppCheck?: boolean;
}

const isEmulator = process.env.FUNCTIONS_EMULATOR === "true";

/**
 * Standard callable wrapper: authentication, role check (custom claims set only by the server),
 * App Check, zod validation, rate limiting, structured logging and error mapping.
 */
export function secureCall<I, O>(name: string, options: Options<I>, handler: (input: I, ctx: AuthedContext) => Promise<O>) {
  return onCall({ region: REGION, enforceAppCheck: !isEmulator && (options.enforceAppCheck ?? true), cors: false }, async (request) => {
    const started = Date.now();
    if (!request.auth) throw new HttpsError("unauthenticated", "Sign in required");
    const role = request.auth.token.role as Role | undefined;
    if (options.roles && (!role || !options.roles.includes(role))) {
      throw new HttpsError("permission-denied", "You are not allowed to perform this action");
    }
    try {
      const input = options.schema.parse(request.data);
      if (options.rateLimit) {
        const decision = await enforceRateLimit(db(), request.auth.uid, options.rateLimit);
        if (!decision.allowed) {
          throw new HttpsError("resource-exhausted", "Too many requests. Please slow down.", { retryAfterMs: decision.retryAfterMs });
        }
      }
      const result = await handler(input, { uid: request.auth.uid, role, emailVerified: request.auth.token.email_verified === true, raw: request });
      logger.info(`${name} ok`, { uid: request.auth.uid, ms: Date.now() - started });
      return result;
    } catch (error) {
      throw toHttpsError(error, { fn: name, uid: request.auth.uid, data: redact(request.data) });
    }
  });
}

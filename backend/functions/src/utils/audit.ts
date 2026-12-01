import { FieldValue, Transaction } from "firebase-admin/firestore";
import { db } from "./firebase";

/** Append-only audit trail for privileged actions (readable by admins only, writable only by functions). */
export function writeAudit(action: string, actorUid: string, target: Record<string, string>, tx?: Transaction, details: Record<string, unknown> = {}) {
  const ref = db().collection("auditLogs").doc();
  const entry = { action, actorUid, target, details, at: FieldValue.serverTimestamp() };
  if (tx) tx.set(ref, entry);
  else return ref.set(entry);
  return undefined;
}

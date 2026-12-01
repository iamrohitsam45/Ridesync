import { getApps, initializeApp } from "firebase-admin/app";
import { getAuth } from "firebase-admin/auth";
import { getDatabase } from "firebase-admin/database";
import { getFirestore } from "firebase-admin/firestore";
import { getMessaging } from "firebase-admin/messaging";

/** Lazily initialises the Admin SDK (credentials come from the runtime, never from source). */
function app() {
  return getApps()[0] ?? initializeApp();
}

export const db = () => getFirestore(app());
export const rtdb = () => getDatabase(app());
export const adminAuth = () => getAuth(app());
export const messaging = () => getMessaging(app());

export const REGION = "asia-south1";

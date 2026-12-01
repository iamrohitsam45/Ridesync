/**
 * Grants the admin role to an existing user. Must be run by an operator with service credentials
 * (GOOGLE_APPLICATION_CREDENTIALS) — there is deliberately no in-app or callable path to become admin.
 *
 *   GOOGLE_APPLICATION_CREDENTIALS=/secure/path/sa.json node scripts/grant-admin.js <uid>
 */
const { initializeApp } = require("firebase-admin/app");
const { getAuth } = require("firebase-admin/auth");
const { getFirestore, FieldValue } = require("firebase-admin/firestore");

const uid = process.argv[2];
if (!uid || !/^[A-Za-z0-9_-]{1,128}$/.test(uid)) {
  console.error("Usage: node scripts/grant-admin.js <uid>");
  process.exit(1);
}

initializeApp();
(async () => {
  const user = await getAuth().getUser(uid);
  await getAuth().setCustomUserClaims(uid, { ...(user.customClaims || {}), role: "admin" });
  await getFirestore().doc(`users/${uid}`).set({ role: "admin" }, { merge: true });
  await getFirestore().collection("auditLogs").add({
    action: "grantAdmin", actorUid: "operator-script", target: { uid }, details: {}, at: FieldValue.serverTimestamp(),
  });
  console.log(`Granted admin to ${uid}. The user must sign in again to refresh their token.`);
})().catch((e) => { console.error(e); process.exit(1); });

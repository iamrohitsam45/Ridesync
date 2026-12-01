/**
 * Seeds the Firebase Emulator Suite with a passenger, a verified driver (with vehicle + location),
 * promo codes and pricing config. Refuses to run against anything but the emulator.
 *
 *   make emulator   # in one terminal
 *   make seed       # in another
 */
const EMULATOR_ENV = {
  FIRESTORE_EMULATOR_HOST: "127.0.0.1:8080",
  FIREBASE_AUTH_EMULATOR_HOST: "127.0.0.1:9099",
  FIREBASE_DATABASE_EMULATOR_HOST: "127.0.0.1:9000",
};
for (const [k, v] of Object.entries(EMULATOR_ENV)) process.env[k] = process.env[k] || v;
if (!process.env.FIRESTORE_EMULATOR_HOST) throw new Error("Refusing to seed: emulator host not set");

const { initializeApp } = require("firebase-admin/app");
const { getAuth } = require("firebase-admin/auth");
const { getFirestore, FieldValue } = require("firebase-admin/firestore");
const { getDatabase } = require("firebase-admin/database");

const projectId = process.env.GCLOUD_PROJECT || "demo-ridesync";
initializeApp({ projectId, databaseURL: `http://127.0.0.1:9000?ns=${projectId}-default-rtdb` });

const PASSWORD = "Demo@1234";
const users = [
  { uid: "passenger-aarav", email: "aarav@ridesync.dev", name: "Aarav Sharma", role: "passenger", phone: "+919845012345" },
  { uid: "driver-priya", email: "priya@ridesync.dev", name: "Priya Nair", role: "driver", phone: "+919900112233" },
  { uid: "admin-ops", email: "admin@ridesync.dev", name: "Ops Admin", role: "admin", phone: "+919800000000" },
];

async function main() {
  const auth = getAuth(), db = getFirestore(), rtdb = getDatabase();
  for (const u of users) {
    await auth.deleteUser(u.uid).catch(() => undefined);
    await auth.createUser({ uid: u.uid, email: u.email, password: PASSWORD, displayName: u.name, emailVerified: true });
    await auth.setCustomUserClaims(u.uid, { role: u.role });
    await db.doc(`users/${u.uid}`).set({
      fullName: u.name, email: u.email, phone: u.phone, role: u.role, rating: 4.9, ratingCount: 12,
      acceptedTermsAt: FieldValue.serverTimestamp(), createdAt: FieldValue.serverTimestamp(), activeRideId: null,
    });
    await db.doc(`wallets/${u.uid}`).set({ balance: 50000, currency: "INR", updatedAt: FieldValue.serverTimestamp() });
  }

  await db.doc("drivers/driver-priya").set({
    fullName: "Priya Nair", phone: "+919900112233", licenseNumber: "KA0120190012345", verificationStatus: "VERIFIED",
    rating: 4.8, ratingCount: 120, completedTrips: 120, activeRideId: null, vehicleId: "driver-priya", category: "MINI",
  });
  await db.doc("vehicles/driver-priya").set({
    make: "Maruti Suzuki", model: "Dzire", color: "White", registrationNumber: "KA01AB4321", category: "MINI", year: 2022, ownerId: "driver-priya",
  });
  // MG Road, Bengaluru — geohash precomputed at precision 9.
  await rtdb.ref("driverLocations/driver-priya").set({
    lat: 12.9756, lng: 77.605, geohash: "tdr1vfnhr", heading: 90, speed: 0, accuracy: 8, category: "MINI",
    online: true, available: true, verified: true, rating: 4.8, updatedAt: Date.now(),
  });

  await db.doc("promoCodes/WELCOME50").set({ type: "flat", amount: 5000, active: true });
  await db.doc("promoCodes/SAVE20").set({ type: "percentage", basisPoints: 2000, maxDiscount: 6000, active: true });
  await db.doc("config/pricing").set({ surgeBasisPoints: { BIKE: 10000, AUTO: 10000, MINI: 10000, PREMIUM: 10000, XL: 10000 } });

  console.log(`Seeded ${users.length} users (password ${PASSWORD}), 1 verified driver, 2 promo codes.`);
}

main().then(() => process.exit(0)).catch((e) => { console.error(e); process.exit(1); });

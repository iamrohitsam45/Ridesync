/**
 * Security-rules tests against the Firebase Emulator Suite.
 * Run: `npm run test:rules` (from backend/functions) or `make test-rules`.
 */
import * as fs from "fs";
import * as path from "path";
import { assertFails, assertSucceeds, initializeTestEnvironment, RulesTestEnvironment } from "@firebase/rules-unit-testing";
import { doc, getDoc, setDoc, updateDoc, serverTimestamp, collection, addDoc, deleteDoc } from "firebase/firestore";
import { ref, get, set, serverTimestamp as rtdbNow } from "firebase/database";

let env: RulesTestEnvironment;
const root = path.join(__dirname, "../../../..");

beforeAll(async () => {
  env = await initializeTestEnvironment({
    projectId: "demo-ridesync",
    firestore: { rules: fs.readFileSync(path.join(root, "firebase/firestore.rules"), "utf8"), host: "127.0.0.1", port: 8080 },
    database: { rules: fs.readFileSync(path.join(root, "firebase/database.rules.json"), "utf8"), host: "127.0.0.1", port: 9000 },
  });
});

afterAll(async () => env?.cleanup());

beforeEach(async () => {
  await env.clearFirestore();
  await env.clearDatabase();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, "users/alice"), { fullName: "Alice", role: "passenger", activeRideId: null });
    await setDoc(doc(db, "rides/ride1"), { passengerId: "alice", driverId: "dan", participants: ["alice", "dan"], status: "IN_PROGRESS" });
    await setDoc(doc(db, "rides/ride2"), { passengerId: "alice", driverId: "dan", participants: ["alice", "dan"], status: "PAID" });
    await setDoc(doc(db, "rides/ride1/private/otp"), { code: "1234", passengerId: "alice", attempts: 0, used: false });
    await setDoc(doc(db, "rides/ride1/messages/m1"), { senderId: "dan", text: "Hi", sentAt: new Date() });
    await setDoc(doc(db, "rides/ride1/offers/dan"), { driverId: "dan", status: "PENDING" });
    await setDoc(doc(db, "payments/p1"), { payerId: "alice", driverId: "dan", amount: 17000, status: "SUCCEEDED" });
    await setDoc(doc(db, "wallets/alice"), { balance: 50000 });
    await setDoc(doc(db, "drivers/dan"), { fullName: "Dan", licenseNumber: "KA0120201234567", verificationStatus: "VERIFIED" });
    await ctx.database().ref("rideTracking/ride1").set({ driverId: "dan", passengerId: "alice", startedAt: 1 });
  });
});

const passenger = () => env.authenticatedContext("alice", { role: "passenger" });
const driver = () => env.authenticatedContext("dan", { role: "driver" });
const stranger = () => env.authenticatedContext("eve", { role: "passenger" });

describe("Firestore", () => {
  test("participants can read their ride; strangers and anonymous cannot", async () => {
    await assertSucceeds(getDoc(doc(passenger().firestore(), "rides/ride1")));
    await assertSucceeds(getDoc(doc(driver().firestore(), "rides/ride1")));
    await assertFails(getDoc(doc(stranger().firestore(), "rides/ride1")));
    await assertFails(getDoc(doc(env.unauthenticatedContext().firestore(), "rides/ride1")));
  });

  test("nobody can write ride state from the client", async () => {
    await assertFails(updateDoc(doc(driver().firestore(), "rides/ride1"), { status: "COMPLETED" }));
    await assertFails(setDoc(doc(passenger().firestore(), "rides/new"), { passengerId: "alice", participants: ["alice"], status: "PAID" }));
  });

  test("strangers cannot read messages, payments or wallets of others", async () => {
    await assertFails(getDoc(doc(stranger().firestore(), "rides/ride1/messages/m1")));
    await assertFails(getDoc(doc(stranger().firestore(), "payments/p1")));
    await assertFails(getDoc(doc(stranger().firestore(), "wallets/alice")));
    await assertSucceeds(getDoc(doc(passenger().firestore(), "payments/p1")));
    await assertSucceeds(getDoc(doc(driver().firestore(), "payments/p1")));
  });

  test("ride PIN is readable by the passenger only — never the driver", async () => {
    await assertSucceeds(getDoc(doc(passenger().firestore(), "rides/ride1/private/otp")));
    await assertFails(getDoc(doc(driver().firestore(), "rides/ride1/private/otp")));
  });

  test("private driver documents are not readable by passengers", async () => {
    await assertFails(getDoc(doc(passenger().firestore(), "drivers/dan")));
    await assertSucceeds(getDoc(doc(driver().firestore(), "drivers/dan")));
  });

  test("users cannot escalate their own role or touch server fields", async () => {
    await assertFails(updateDoc(doc(passenger().firestore(), "users/alice"), { role: "admin" }));
    await assertFails(updateDoc(doc(passenger().firestore(), "users/alice"), { activeRideId: "x" }));
    await assertSucceeds(updateDoc(doc(passenger().firestore(), "users/alice"), { fullName: "Alice B" }));
  });

  test("messages: participant can send as self during a live ride only", async () => {
    const db = passenger().firestore();
    await assertSucceeds(addDoc(collection(db, "rides/ride1/messages"), { senderId: "alice", text: "Coming", sentAt: serverTimestamp() }));
    await assertFails(addDoc(collection(db, "rides/ride1/messages"), { senderId: "dan", text: "spoof", sentAt: serverTimestamp() }));
    await assertFails(addDoc(collection(db, "rides/ride2/messages"), { senderId: "alice", text: "closed ride", sentAt: serverTimestamp() }));
    await assertFails(addDoc(collection(stranger().firestore(), "rides/ride1/messages"), { senderId: "eve", text: "hi", sentAt: serverTimestamp() }));
    await assertFails(addDoc(collection(db, "rides/ride1/messages"), { senderId: "alice", text: "x".repeat(501), sentAt: serverTimestamp() }));
    await assertFails(deleteDoc(doc(db, "rides/ride1/messages/m1")));
  });

  test("offers are visible only to the offered driver", async () => {
    await assertSucceeds(getDoc(doc(driver().firestore(), "rides/ride1/offers/dan")));
    await assertFails(getDoc(doc(passenger().firestore(), "rides/ride1/offers/dan")));
  });
});

describe("Realtime Database", () => {
  test("drivers write only their own location; nobody reads raw fleet locations", async () => {
    const loc = { lat: 12.97, lng: 77.6, geohash: "tdr1w", heading: 10, speed: 5, accuracy: 8, category: "MINI", online: true, updatedAt: rtdbNow() };
    await assertSucceeds(set(ref(driver().database(), "driverLocations/dan"), loc));
    await assertFails(set(ref(stranger().database(), "driverLocations/dan"), loc));
    await assertFails(set(ref(passenger().database(), "driverLocations/alice"), loc)); // passengers cannot pose as drivers
    await assertFails(get(ref(passenger().database(), "driverLocations/dan")));
  });

  test("ride tracking is readable by participants and writable by the assigned driver only", async () => {
    await assertSucceeds(get(ref(passenger().database(), "rideTracking/ride1")));
    await assertFails(get(ref(stranger().database(), "rideTracking/ride1")));
    const loc = { lat: 12.97, lng: 77.6, heading: 90, updatedAt: rtdbNow() };
    await assertSucceeds(set(ref(driver().database(), "rideTracking/ride1/location"), loc));
    await assertFails(set(ref(passenger().database(), "rideTracking/ride1/location"), loc));
    await assertFails(set(ref(driver().database(), "rideTracking/ride1/passengerId"), "eve"));
  });
});

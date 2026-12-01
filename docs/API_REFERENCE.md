# Cloud Functions API

Region `asia-south1`. All callables require Firebase Auth and App Check (except in the emulator), validate input with zod (`.strict()` — unknown keys are rejected) and return structured `HttpsError`s (`invalid-argument`, `permission-denied`, `failed-precondition` with `details.reason`, `resource-exhausted` with `retryAfterMs`, …).

## Auth & profile

| Function | Role | Input | Output |
| --- | --- | --- | --- |
| `initializeUserProfile` | any signed-in | `{fullName, role: "passenger"\|"driver", phone?, acceptedTerms: true}` | `{created, role}` — sets role claim once |
| `registerDriver` | driver | `{fullName, phone (+91…), licenseNumber}` | `{verificationStatus: "PENDING"}` |
| `registerVehicle` | driver | `{make, model, color, registrationNumber, category, year}` | `{vehicleId}` — resets verification to PENDING |
| `verifyDriver` | admin | `{driverId, decision: "VERIFIED"\|"REJECTED", note?}` | `{ok}` + audit log |
| `deleteUserAccount` | any | `{confirm: true}` | `{deleted}` |

## Rides

| Function | Role | Input | Output |
| --- | --- | --- | --- |
| `estimateRideFare` | any | `{pickup, destination, distanceMeters, durationSeconds, promoCode?}` | `{estimates: FareBreakdown[], promoApplied, quotedAtMs}` |
| `findNearbyDrivers` | any | `{lat, lng, category?}` | `{vehicles: [{lat, lng, heading, category, etaSeconds}]}` (coarsened, ≤12, no ids) |
| `createRideRequest` | passenger | estimate input + `{category, paymentMethod, idempotencyKey (uuid)}` | `{rideId, fare, dispatch}` |
| `acceptRideRequest` | driver | `{rideId}` | `{ok}` |
| `rejectRideRequest` | driver | `{rideId}` | `{dispatch}` |
| `beginPickup` | driver | `{rideId}` | `{ok}` (DRIVER_ASSIGNED → DRIVER_EN_ROUTE) |
| `confirmDriverArrival` | driver | `{rideId}` | `{ok}` (requires ≤300 m from pickup) |
| `verifyRideOTP` | driver | `{rideId, code: "dddd"}` | `{status: verified\|incorrect\|locked\|expired\|alreadyUsed, remainingAttempts?}` |
| `startRide` | driver | `{rideId}` | `{ok}` (requires verified PIN) |
| `completeRide` | driver | `{rideId}` | `{finalFare}` (→ COMPLETED → PAYMENT_PENDING) |
| `cancelRide` | participant / admin | `{rideId, reason?}` | `{cancellationFee}` |

## Payments

| Function | Role | Input | Output |
| --- | --- | --- | --- |
| `createSandboxPayment` | passenger | `{rideId, method, idempotencyKey}` | payment doc (idempotent) |
| `confirmSandboxPayment` | payer (driver for CASH) | `{paymentId, simulateFailure?}` | `{status, failureReason?}`; on success ride → PAID and driver earnings updated in the same transaction |
| `processRefund` | admin | `{paymentId, reason}` | `{ok}` (wallet refund + audit) |
| `topUpWallet` | any | `{amount (paise, 100…1,000,000), idempotencyKey}` | `{balance}` (sandbox) |
| `generateRideReceipt` | participant | `{rideId}` | receipt data (rendered to PDF on device) |
| `validatePromoCode` | any | `{code}` | `{valid, promo}` |

## Other

| Function | Type | Notes |
| --- | --- | --- |
| `submitDriverRating` | callable (passenger) | `{rideId, stars 1–5, tags[], comment?}` once per ride; updates running average |
| `calculateDriverEarnings` | callable (driver) | `{fromMs, toMs}` ≤366 days → `{summary, rating, truncated}` |
| `createSupportTicket` | callable | `{rideId?, category, message}`; SAFETY → HIGH priority |
| `aiSupportAssistant` | callable | `{question}` → `{available, answer}`; provider via secrets; returns `available:false` with no key |
| `sendRideNotification` | Firestore trigger `rides/{id}` | status change → in-app notification + FCM (no PII) |
| `sendChatNotification` | Firestore trigger `rides/{id}/messages/{id}` | push without message text |
| `expireRideOffers` | schedule, every 1 min | expire offers, redispatch, fail after limits |
| `cleanupStaleDriverLocations` | schedule, every 5 min | remove locations idle >10 min |

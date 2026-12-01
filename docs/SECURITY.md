# Security

## Principles

1. **The client is untrusted.** Every business-critical write (ride state, fares, payments, wallet, roles, ratings, earnings) happens in Cloud Functions with the Admin SDK. Rules allow clients to write only small, self-owned, schema-validated data (profile name, FCM tokens, trusted contacts, saved places, chat messages, read flags, their own location).
2. **Least privilege reads.** Rides, messages, events and payments are readable only by participants. Offers are visible only to the offered driver. The ride PIN is readable only by the passenger.
3. **Defence in depth.** Rules + server validation + transactions + idempotency + rate limits + App Check.

## Controls

| Area | Implementation |
| --- | --- |
| Roles | `role` custom claim set by `initializeUserProfile` (passenger/driver only — zod rejects `admin`) and by the operator-only `grant-admin.js`. Users cannot write `role` (rules `onlyChanges`). |
| App Check | `enforceAppCheck: true` on callables (disabled automatically in the emulator); App Attest in release, debug provider in debug builds. |
| Validation | zod `.strict()` schemas on every callable; coordinates, enums, lengths, UUID idempotency keys. Client fares are not accepted (schema rejects unknown keys). |
| Route plausibility | Distance must be within 0.9×–3× straight-line (+2 km); duration implies ≤90 km/h. |
| Transactions | Create, accept, reject, transitions, OTP verify, payment confirm, ratings, wallet updates. |
| State machine | `assertTransition(from, to, actor)` on the server; mirrored client-side for UX only. |
| Ride PIN | `crypto.randomInt`, 30 min validity, 3 attempts then lock, `timingSafeEqual`, attempts persisted even on failure; `startRide` requires `used == true`. |
| Arrival | Driver must be within 300 m of pickup (last RTDB location) to mark arrived. |
| Rate limiting | Fixed-window per user/operation in `rateLimits/{uid}_{op}` (booking 5/min, PIN 10/min, payments 10/min, support 5/h…). |
| Payments | Sandbox only; no card/UPI data collected. Success is decided server-side; client never reports success. |
| Location privacy | Unassigned drivers returned coarsened to ~110 m without ids; exact positions only via `rideTracking` to ride participants; background location only during trips. |
| Chat | Participants only, sender must be self, 1–500 chars, only while ride is live, no edits/deletes; push payloads exclude message text. |
| Logging | `redact()` strips phone, email, coordinates, OTP, tokens, message text before logging; OSLog uses private interpolation by default. |
| Analytics | Enumerated parameter keys only (`AnalyticsParam`) — no location, messages or identifiers. |
| Secrets | No service accounts or API keys in the app or repo. AI keys via `defineSecret`. `.gitignore` covers plist, `.firebaserc`, `.p8`, service-account files, `.env`. |
| Device | Face ID / passcode app lock; Keychain items `AfterFirstUnlockThisDeviceOnly`; Demo world file written with complete file protection. |
| Account deletion | Refused during an active ride; deletes profile data, saved places, notifications, driver docs and locations; anonymises the user doc; financial records retained; audit logged. |
| Audit | `auditLogs` written for driver verification, refunds, account deletion and admin grants; admin-read only. |

## Rules tests

`backend/functions/tests/rules/security.rules.test.ts` asserts (against the emulator) that strangers cannot read rides/messages/payments/wallets, drivers cannot read the PIN, passengers cannot read driver documents, users cannot escalate roles, chat is sender-bound and closed after the ride, offers are private to the driver, fleet locations are not readable, and only the assigned driver can write tracking.

## Known gaps

- No server-side anomaly detection on location spoofing beyond accuracy/age checks.
- Rate limits are per-user fixed windows (no IP/device-level limits).
- Number masking and SOS escalation are simulated.

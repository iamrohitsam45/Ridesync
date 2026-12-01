# System design

## Data stores

| Store | Used for | Why |
| --- | --- | --- |
| Cloud Firestore | Users, drivers, vehicles, rides (+events, messages, offers, private PIN), payments, wallets, ratings, notifications, saved places, tickets, promos, earnings, audit logs | Strong per-document transactions, rich queries, offline cache, granular rules |
| Realtime Database | `driverLocations`, `driverPresence`, `rideTracking`, `ridePresence`, `rideTyping` | High-frequency small writes are cheap, `onDisconnect` for presence, low-latency fan-out |
| Cloud Storage | Driver documents, profile photos | Binary blobs with per-path rules |

## Booking flow

1. Client computes a MapKit route (distance, duration) and asks `estimateRideFare` for quotes.
2. `createRideRequest` validates input (zod), checks route plausibility against straight-line distance, recomputes the fare server-side (surge from `config/pricing`, promo from `promoCodes`), and in one transaction: checks the idempotency doc, checks the passenger has no active ride, creates the ride, writes lifecycle events, sets `users.activeRideId`.
3. `dispatchNext` loads drivers from RTDB **only within the geohash cells covering the search radius** (`geohashQueryBounds`), filters (online, verified, available, category, fresh ≤60 s, accuracy ≤100 m), ranks, then transactionally re-checks Firestore (`drivers.activeRideId == null`, `VERIFIED`) and writes a 20 s offer.
4. Accept is a transaction that requires: ride still `MATCHING`, `currentOffer.driverId == caller`, offer pending and unexpired, driver verified and free. It assigns the ride, marks the driver busy and issues the PIN.
5. Reject/expiry excludes the driver and redispatches; radius grows 3 km → 4.5 km → … ≤ 8 km. After 6 offers or 3 minutes: `MATCH_FAILED`.

## Race conditions handled

| Race | Defence |
| --- | --- |
| Two drivers accept the same ride | Only the driver in `currentOffer` can accept, inside a transaction that re-reads ride + offer |
| Driver accepts two rides | `drivers.activeRideId` checked and set in the accept transaction; dispatcher skips busy drivers transactionally |
| Passenger double-taps Book / retries after timeout | `idempotency/{uid}_{key}` doc checked in the create transaction |
| Passenger books while a ride is active | `users.activeRideId` + status check in the same transaction |
| Late accept after expiry | `expiresAtMs` checked in the transaction; scheduler also expires offers |
| Payment retried | `payments/{rideId}_{key}` created idempotently; confirm is a no-op when already `SUCCEEDED` |
| Chat message retried | Client-generated message id is the document id; rules forbid updates, client treats "exists" as success |

## Location pipeline

- Driver app: CoreLocation → accuracy validation (≤100 m, ≤30 s old) → throttle (≥3 s or ≥25 m) → RTDB `driverLocations/{uid}` (geohash, heading, speed) and, during a trip, `rideTracking/{rideId}/location`.
- Background updates only while a trip is active and only after the user sees an explanation; tracking stops when going offline or the trip ends.
- Passenger app: listens to `rideTracking/{rideId}/location` (rules: participants only) and animates the marker with linear interpolation and shortest-arc heading rotation.
- Unassigned drivers are never exposed exactly: `findNearbyDrivers` returns at most 12 vehicles with coordinates rounded to 3 decimals (~110 m) and headings bucketed to 15°, without ids.
- `cleanupStaleDriverLocations` removes entries not updated for 10 minutes.

## Pricing

`Fare = base + perKm·distance + perMin·duration + surge + bookingFee − discount`, floored at the category minimum and rounded half-up to whole rupees. All maths in integer paise with half-up division. Surge is 1.0×–3.0× in basis points. Cancellation fees apply to passenger cancellations after a 2-minute grace from assignment, or once the driver has arrived.

## Scaling notes

- Geohash range queries keep matching O(drivers in nearby cells), not O(fleet).
- High-frequency location writes go to RTDB, not Firestore (cost and write-rate limits).
- Scheduled `expireRideOffers` scans only `MATCHING` rides (bounded `limit(200)`). At scale this would move to Cloud Tasks per offer for second-level precision.
- Earnings are written in the payment transaction as daily aggregates (`driverEarnings.daily.{date}`) so dashboards don't scan rides.

# Interview guide

Talking points for walking an interviewer through RideSync. Each answer points to the code.

## "Walk me through the architecture."

Feature-based Clean Architecture. Views → `@MainActor @Observable` view models → use cases/repository protocols in `Domain` → Demo or Firebase implementations in `Data`, chosen once in `DependencyContainer`. Business rules live in a pure-Swift package (`RideSyncKit`) that builds on Linux, so the rules are fast to test and impossible to couple to UIKit/Firebase. The backend mirrors those rules in TypeScript and parity is enforced by shared test vectors.

**Trade-off:** duplicating rules in two languages risks drift; I accepted it because the server must be authoritative and the client needs instant estimates. The shared JSON vectors + identical transition-matrix tests turn drift into a failing build.

## "How do you prevent two drivers accepting the same ride?"

`acceptRideRequest` runs a Firestore transaction that re-reads the ride and the driver's offer and requires: ride `MATCHING`, `currentOffer.driverId == caller`, offer `PENDING` and unexpired, driver verified and `activeRideId == null`. It writes the assignment, marks the offer accepted and sets the driver's `activeRideId` atomically. Only one driver ever holds `currentOffer`, and the transaction retries on contention, so a second writer always sees the updated state. The dispatcher also re-checks driver availability inside its own transaction.

## "What happens if the network drops while booking?"

The booking sheet generates one idempotency key per attempt (`PassengerHomeViewModel.bookingKey`). `RetryPolicy` retries only retryable errors with backoff. The server checks `idempotency/{uid}_{key}` inside the create transaction, so a retry returns the original ride. If the call ultimately fails, the UI returns to "choose ride" — it never shows a booking as confirmed — and the next tap reuses the same key. Payments, wallet top-ups and chat messages follow the same pattern. `ViewModelTests.testBookingFailureKeepsIdempotencyKeyForRetry` and `DemoBackendTests.testBookingIsIdempotent…` cover it.

## "Explain the geospatial matching."

Drivers write `lat/lng/geohash` to RTDB. For a pickup and radius, `geohashQueryBounds` yields a handful of geohash ranges; each becomes an `orderByChild('geohash').startAt().endAt()` query, so we read only nearby cells. Then: eligibility filter (online, verified, available, category, location ≤60 s old, accuracy ≤100 m), Haversine distance, rank by 250 m distance bucket → rating → exact distance → id (stable). Bucketing stops a 4.2★ driver 30 m closer always beating a 4.9★ one. Retries expand the radius ×1.5 up to 8 km. ETA uses a 1.3 detour factor at category speed.

## "Why both Firestore and Realtime Database?"

Firestore for business data: transactions, queries, offline cache, granular rules. RTDB for high-frequency, ephemeral data: driver locations every few seconds, typing indicators, presence with `onDisconnect`. Firestore charges per write and has per-document write-rate limits; RTDB is cheaper and lower latency for that pattern.

## "How is location handled responsibly?"

When-in-use by default; background ("Always") requested only when a driver starts a trip, after an in-app explanation. Updates are validated (accuracy, age) and throttled (3 s / 25 m). Tracking stops when the driver goes offline or the trip ends. Passengers never see exact positions of unassigned drivers (server coarsens to ~110 m and strips ids). Analytics never include location.

## "Swift Concurrency choices?"

UI state on `@MainActor`; the Demo backend is an `actor` because passenger and driver repositories share its world; listeners are `AsyncStream`s that remove Firebase observers in `onTermination`; MapKit routing races a timeout in a `TaskGroup`; `IdempotencyStore` coalesces concurrent identical calls (a test fires 20 concurrent bookings with one key and asserts the operation ran once). Delegates are `nonisolated` and hop to the main actor. I build with complete strict-concurrency checking in Swift 5 mode to surface data-race warnings without blocking on third-party SDK annotations.

## "Offline-first?"

SwiftData caches history, recents and profile; history renders from cache with an offline banner. `NWPathMonitor` drives a banner. Writes are idempotent so they can be retried. Firestore's own cache handles reads. The Demo world persists to disk so an in-flight ride resumes after relaunch; in Firebase mode the app queries the user's active ride on launch.

## "Performance?"

Location throttling, RTDB for hot data, bounded queries with indexes, OSSignposter intervals around route rendering and ride requests (visible in Instruments), markers animated by SwiftUI interpolation rather than per-frame updates, lazy stacks for chat, pagination of messages.

## "What would you do next?"

Real payment gateway via a provider adapter behind `PaymentRepository` with webhook verification; Cloud Tasks per offer for second-precision expiry; driver re-dispatch on driver cancellation; server-driven Live Activity pushes; snapshot tests; a web admin console.

## Resume bullets (based only on what is implemented and measured)

- Built **RideSync**, a native SwiftUI ride-hailing app (passenger + driver) with a Firebase backend, implementing a 12-state ride lifecycle enforced by a shared state machine on client (Swift) and server (TypeScript).
- Designed a server-authoritative, integer-paise **fare engine** whose Swift and TypeScript implementations are verified against a shared set of hand-computed test vectors.
- Implemented **geohash-based driver dispatch** with ranked, time-limited offers and **transactional acceptance** preventing double-assignment, plus idempotent booking and payment APIs.
- Built a deterministic **simulation engine** (Swift actor) that runs the full booking-to-payment lifecycle offline, enabling **48 domain tests at 97.6 % line coverage** and **27 end-to-end simulation tests** that run on Linux CI.
- Shipped Live Activities/Dynamic Island, realtime chat with optimistic UI, Swift Charts earnings dashboards, on-device PDF receipts, and least-privilege Firestore/RTDB/Storage security rules.

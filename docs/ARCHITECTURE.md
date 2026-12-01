# Architecture

## Layers

```
App/            Entry point, root navigation, App Intents, AppDelegate (APNs/FCM)
Core/           Design system, DI container, session/navigation, networking (reachability, retry),
                security (Keychain, Face ID lock), error taxonomy, logging, MapKit bridging
Domain/         App entities, repository protocols, use cases, UI flow state machines
Data/           Demo simulation backend + Demo repositories, Firebase repositories,
                Firestore mappers (Foundation-only), SwiftData cache
Features/       One folder per feature: Views + @Observable ViewModels
Services/       Location, Map/Route/Search, Live Activities, Notifications, Analytics, Receipt PDF, AI assistant
Shared/         Code compiled into both the app and the widget extension (ActivityAttributes, app-group store)
RideSyncWidgets/ Live Activity (Lock Screen + Dynamic Island) and Home Screen widget
Packages/RideSyncKit/  Pure-Swift business rules shared by everything
backend/functions/     Cloud Functions (TypeScript)
firebase/              Security rules and indexes
shared/                Cross-language test vectors
```

Dependency direction: `Features → Domain ← Data`, everything → `RideSyncKit`. `Domain` never imports Firebase, MapKit or SwiftUI.

## Composition root

`DependencyContainer` (`Core/DependencyInjection`) resolves the environment once at launch (`AppConfiguration.resolve()`) and wires either:

- **Demo**: `DemoBackend` actor + `Demo*Repository` adapters, offline FAQ assistant, simulated routes allowed.
- **Emulator / Production**: `Firebase*Repository` implementations, Cloud Functions assistant, simulated routes **not** allowed.

The container is injected through the SwiftUI environment. View models receive the container (or individual repositories) in `init`, which keeps them testable with the Demo implementations.

## State management

- View models are `@MainActor @Observable` final classes, one per screen flow (e.g. `PassengerHomeViewModel` owns booking → tracking → payment → rating).
- The passenger UI phase (`PassengerBookingPhase`) is **derived from the server ride status** via `PassengerBookingPhase.phase(for:)`; the UI never invents ride states. Same for drivers (`DriverPhase.phase(...)`).
- Long-lived listeners are `AsyncStream`s held in `Task`s that are cancelled on teardown; repositories remove Firestore/RTDB listeners in `onTermination`.

## Concurrency model

| Concern | Mechanism |
| --- | --- |
| UI state | `@MainActor` view models |
| Simulated backend shared by passenger & driver repos | `actor DemoBackend` |
| Retry-safe operations | `actor IdempotencyStore`, idempotency keys on every write |
| Parallel work | `withThrowingTaskGroup` (MapKit route vs timeout race) |
| CoreLocation / MapKit delegates | `nonisolated` delegate methods hopping to `@MainActor` |
| Driver session flags in Firebase repo | `actor DriverSessionState` |

The project builds in Swift 5 language mode with `SWIFT_STRICT_CONCURRENCY = complete` so data-race diagnostics are visible as warnings; moving to the Swift 6 language mode is a one-line change once remaining SDK warnings are resolved.

## Shared business rules

RideSyncKit contains `RideStateMachine`, `FareEngine` (+ `Money` in paise), `DriverMatcher`, `Geo`/`Geohash`/`RoutePath`, `RideOTP`, `WalletLedger`, `EarningsCalculator`, `Validator` and `IdempotencyStore`. The TypeScript backend mirrors the state machine, fare engine, matcher, OTP and ledger; parity is enforced by tests (32 allowed transition triples in both, shared fare vectors).

## Offline-first

- SwiftData (`LocalCache`) caches ride history, recent destinations and the profile; history renders from cache when offline with an explicit banner.
- `NetworkMonitor` (NWPathMonitor) drives the offline banner.
- `RetryPolicy` retries only retryable errors with exponential backoff + jitter; because every write carries an idempotency key, retries are safe.
- Bookings, cancellations and payments are only shown as successful after the backend confirms (the booking sheet returns to "choose ride" on failure, keeping the same key).
- Demo mode persists its world as JSON, so an in-progress ride survives an app relaunch; the passenger home calls `activeRide()` on start (Firebase: query by participant).

## Admin

Admin is intentionally thin in the app: a dashboard listing server-side operations. Privileged actions are role-checked callables (`verifyDriver`, `processRefund`) that write audit logs. The admin claim is granted only by `backend/functions/scripts/grant-admin.js` with service credentials.

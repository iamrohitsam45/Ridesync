# RideSync

**Your Ride. Your Way.** — a native iOS ride-hailing app (passenger + driver) built with SwiftUI, Swift Concurrency and a Firebase backend, with a fully offline, deterministic **Demo mode** that runs the complete booking lifecycle without any credentials.

> Portfolio project. Fares are fictional demo rates, payments use a sandbox provider, and emergency features are simulated and clearly labelled.

---

## Highlights

- **End-to-end ride lifecycle** enforced by a single state machine shared by client and server:
  `REQUESTED → MATCHING → DRIVER_ASSIGNED → DRIVER_EN_ROUTE → DRIVER_ARRIVED → IN_PROGRESS → COMPLETED → PAYMENT_PENDING → PAID` (+ `CANCELLED`, `EXPIRED`, `MATCH_FAILED`).
- **Server-authoritative fare engine** in integer paise. The Swift and TypeScript implementations are tested against the **same hand-computed vector file** (`shared/fare-test-vectors.json`), so client estimates can't drift from server charges.
- **Geospatial dispatch**: geohash-bounded RTDB queries → eligibility filter → Haversine distance → ranked offers with 20 s TTL → transactional accept (two drivers can never win the same ride) → radius expansion on retry.
- **Ride PIN** (4 digits, 30 min validity, 3 attempts, constant-time compare). The passenger can read it; the driver can only submit a guess through a callable.
- **Idempotency everywhere it matters**: bookings, payments, wallet top-ups and chat messages carry client-generated keys, so retries after network drops never duplicate.
- **Live tracking** with animated, rotating vehicle markers; **Live Activity + Dynamic Island**; Home Screen widget; App Intents shortcut.
- **Realtime chat** with optimistic UI, read receipts, typing indicators, quick replies, retry and pagination — locked to the passenger and assigned driver, and closed when the ride ends.
- **Sandbox payments** (UPI / card / cash / wallet) with an append-only wallet ledger, failure + retry, and on-device **PDF receipts** (UIGraphicsPDFRenderer + PDFKit preview).
- **Driver earnings dashboard** with Swift Charts (daily bars, day/week/month), commission and net payout.
- **Least-privilege security rules** for Firestore, RTDB and Storage, App Check, server-only role assignment, rate limiting, audit logs and log redaction.
- **Demo mode**: a deterministic simulation engine (12 vehicles roaming Bengaluru, matching, driver movement, PIN, trip, chat replies, payments, earnings history) with a developer panel to force match failures, network failures and payment declines.

## Screens

| Passenger | Driver |
| --- | --- |
| Onboarding → sign-in/registration → email verification → profile & consent | Registration → vehicle → document upload → verification status |
| Map home with nearby vehicles, saved places & recents | Online/offline toggle with location broadcasting |
| Destination search (MKLocalSearchCompleter) → route preview → categories & fares → promo → payment method | Incoming request sheet with countdown → accept/decline |
| Searching → driver assigned → approaching → arrived (PIN) → live trip | Navigate to pickup → arrived (300 m geofence) → verify PIN → start → complete |
| Chat, share trip, safety centre, cancel with fee preview | Cash collection confirmation, trip history |
| Payment → rating → PDF receipt → history | Earnings charts and stats |
| Wallet (sandbox top-up, transactions), profile, trusted contacts, settings, help (support assistant) | Profile, settings |

_Screenshots: run `make demo` and capture from the simulator (`xcrun simctl io booted screenshot`) — none are committed yet._

## Architecture

```mermaid
flowchart TB
  subgraph iOS["iOS app (SwiftUI, iOS 17+)"]
    V[Views] --> VM["@Observable @MainActor ViewModels"]
    VM --> UC[Use cases]
    UC --> RP[(Repository protocols)]
    VM --> RP
    RP --> DEMO[Demo repositories → DemoBackend actor]
    RP --> FB[Firebase repositories]
    VM --> SVC[Services: Location · Map/Route · LiveActivity · Notifications · Analytics · Receipt PDF]
    KIT[[RideSyncKit: state machine · fare engine · matcher · geo · OTP · ledger]]
    VM -.-> KIT
    DEMO -.-> KIT
  end
  subgraph Firebase
    CF[Cloud Functions TS + zod] --> FS[(Firestore)]
    CF --> RTDB[(Realtime DB: locations, tracking, typing)]
    CF --> FCM[FCM]
    RULES{{Security rules}} --- FS
    RULES --- RTDB
  end
  FB -->|callables| CF
  FB -->|listeners| FS
  FB -->|location stream| RTDB
  CF -. same algorithms + shared test vectors .- KIT
```

- **Clean Architecture, feature-based**: `Domain` (entities, repository protocols, use cases, flow state machines) knows nothing about Firebase. `Data` provides Demo and Firebase implementations selected once in `DependencyContainer`.
- **RideSyncKit** is a pure-Swift package (Foundation only). It builds and tests on Linux, which keeps the business rules honest and CI fast.
- **Concurrency**: UI state is `@MainActor @Observable`; the simulation backend is an `actor`; streams are `AsyncStream`/`AsyncThrowingStream` with cleanup in `onTermination`; idempotent operations use an actor-based `IdempotencyStore`.

More: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) · [docs/SYSTEM_DESIGN.md](docs/SYSTEM_DESIGN.md)

### Driver matching sequence

```mermaid
sequenceDiagram
  participant P as Passenger app
  participant F as Cloud Functions
  participant DB as Firestore
  participant R as RTDB driverLocations
  participant D as Driver app
  P->>F: createRideRequest(route, category, idempotencyKey)
  F->>DB: txn: idempotency check, active-ride check, server fare, ride=MATCHING
  F->>R: geohash range queries (radius r)
  F->>F: filter eligible, Haversine, rank (bucket → rating → distance)
  F->>DB: txn: offers/{driverId} (TTL 20 s), ride.currentOffer
  DB-->>D: collection-group listener: pending offer
  alt accepts in time
    D->>F: acceptRideRequest
    F->>DB: txn: still MATCHING & offer is mine & driver free → DRIVER_ASSIGNED, issue PIN
    DB-->>P: ride listener → driver assigned
  else rejects / expires
    D->>F: rejectRideRequest (or scheduler expires)
    F->>F: exclude driver, expand radius ×1.5, next offer
  end
```

### Ride lifecycle

```mermaid
stateDiagram-v2
  [*] --> REQUESTED
  REQUESTED --> MATCHING: system
  MATCHING --> DRIVER_ASSIGNED: driver accepts (txn)
  MATCHING --> MATCH_FAILED: no drivers / timeout
  MATCHING --> EXPIRED
  DRIVER_ASSIGNED --> DRIVER_EN_ROUTE: driver
  DRIVER_EN_ROUTE --> DRIVER_ARRIVED: driver (≤300 m)
  DRIVER_ARRIVED --> IN_PROGRESS: driver + verified PIN
  IN_PROGRESS --> COMPLETED: driver
  COMPLETED --> PAYMENT_PENDING: system
  PAYMENT_PENDING --> PAID: payment confirmed server-side
  REQUESTED --> CANCELLED
  MATCHING --> CANCELLED
  DRIVER_ASSIGNED --> CANCELLED
  DRIVER_EN_ROUTE --> CANCELLED
  DRIVER_ARRIVED --> CANCELLED
  IN_PROGRESS --> CANCELLED: admin only
  PAID --> [*]
```

## Tech stack

Swift 5 language mode with complete strict-concurrency checking · SwiftUI · Observation · MapKit · CoreLocation · ActivityKit · WidgetKit · App Intents · SwiftData · Swift Charts · PDFKit · PhotosUI · LocalAuthentication · Keychain · OSLog/OSSignposter · UserNotifications · Firebase (Auth, Firestore, Realtime Database, Functions, Storage, Messaging, App Check, Analytics, Crashlytics, Performance, Remote Config) · Cloud Functions in TypeScript (firebase-functions v2, zod, geofire-common) · Jest · XCTest / XCUITest · XcodeGen · SwiftLint · Fastlane · GitHub Actions.

## Getting started

Requirements: macOS with Xcode 16+, Homebrew, Node 20.

```bash
make setup     # installs xcodegen/swiftlint/firebase-tools, backend deps, generates RideSync.xcodeproj
make demo      # builds and launches Demo mode in the simulator
```

Or open `RideSync.xcodeproj`, choose the **RideSync** scheme (Demo configuration) and run. Use the **Passenger** / **Driver** demo buttons on the sign-in screen, or `aarav@ridesync.demo` / `Demo@1234`.

| Command | What it does |
| --- | --- |
| `make build` | Build the app (Demo config) |
| `make test` | RideSyncKit + backend + iOS unit tests |
| `make test-ui` | XCUITest passenger and driver end-to-end flows |
| `make lint` | SwiftLint + TypeScript type-check |
| `make emulator` / `make seed` | Firebase Emulator Suite + demo data |
| `make test-rules` | Security-rules tests on the emulator |
| `make verify-linux` | Compile + test the Foundation-only app layers without Xcode |

### Environments

| Environment | Selected by | Backend |
| --- | --- | --- |
| **Demo** | `Demo` build config or `-RSEnvironment demo` | In-process `DemoBackend` actor (no network, no credentials) |
| **Firebase Emulator** | `Debug` config / `RideSync-Emulator` scheme | Local emulators (`make emulator`) |
| **Production** | `Release` config | Your Firebase project |

If a Firebase environment is selected but `GoogleService-Info.plist` is missing, the app starts in Demo mode **and says so on the sign-in screen** — it never silently swaps a failing production call for simulated data.

### Firebase setup (optional)

1. Create a Firebase project (Blaze plan for Functions), enable Email/Password, Phone and Apple sign-in.
2. Download `GoogleService-Info.plist` to `Resources/` (git-ignored). See `firebase/GoogleService-Info.example.plist`.
3. `cp .firebaserc.example .firebaserc` and set your project id.
4. Optional AI assistant: `firebase functions:secrets:set AI_PROVIDER` and `AI_API_KEY`.
5. `make deploy-backend` (asks for confirmation; never runs automatically).

Full guide: [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md).

## Testing

| Suite | Where | Result (this repo, measured) |
| --- | --- | --- |
| RideSyncKit (domain) | `Packages/RideSyncKit` | 48 tests pass · **97.6 % line coverage** |
| App domain + Demo simulation engine + mappers | `RideSyncTests` via `scripts/verify-linux.sh` | 27 tests pass · 65.8 % line coverage of those files |
| Cloud Functions logic | `backend/functions/tests/unit` | 29 tests pass · 91.8 % statement coverage of business modules |
| Security rules | `backend/functions/tests/rules` | written; require the Firebase Emulator (run in CI / `make test-rules`) |
| ViewModels, SwiftData cache, UI flows | `RideSyncTests/ViewModelTests.swift`, `RideSyncUITests` | written; require Xcode (`make test`, `make test-ui`) |

See [docs/TESTING.md](docs/TESTING.md) and [BUILD_STATUS.md](BUILD_STATUS.md) for exactly what was and wasn't executed.

## Security

Server-only role claims (admin only via an operator script), App Check, zod-validated callables, rate limiting, transactional state changes with lifecycle events, idempotency keys, PIN attempt limits, participant-only reads, chat closed after the ride, coarsened (~110 m) positions for unassigned drivers, redacted logs, account deletion with anonymised financial retention, and no secrets in the client. Details: [docs/SECURITY.md](docs/SECURITY.md).

## Documentation

[Architecture](docs/ARCHITECTURE.md) · [System design](docs/SYSTEM_DESIGN.md) · [Database schema](docs/DATABASE_SCHEMA.md) · [Security](docs/SECURITY.md) · [API reference](docs/API_REFERENCE.md) · [Testing](docs/TESTING.md) · [Deployment](docs/DEPLOYMENT.md) · [Interview guide](docs/INTERVIEW_GUIDE.md)

## Known limitations

- Google Sign-In is not integrated (needs the GoogleSignIn SDK + OAuth client); email/password, phone OTP and Sign in with Apple are.
- Payments are sandbox-only; no real gateway (Razorpay/Stripe) adapter yet.
- Live Activities update locally; server-driven ActivityKit pushes need APNs auth keys.
- Masked calling and trusted-contact alerts are simulated.
- If a driver cancels after accepting, the ride is cancelled rather than re-dispatched.
- The admin experience is a minimal screen + role-checked callables, not a full console.

## License

MIT — for portfolio and learning purposes.
# Ridesync

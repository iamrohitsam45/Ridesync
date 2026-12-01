# Build status

_Last updated: 2026-12-01 — initial implementation._

## Environment used for this build

- Linux cloud workspace: Swift 5.10.1 (Linux toolchain), Node 22, npm, Java 21. **No Xcode / iOS SDK.**
- Firebase Emulator binaries could not be downloaded (network policy blocked `storage.googleapis.com`).

So: everything that can be compiled and run without Apple SDKs was compiled and run; everything that needs Xcode was written and syntax-checked but **not compiled**.

## Verified (actually executed)

| Check | Result |
| --- | --- |
| `Packages/RideSyncKit` — `swift build` + `swift test --enable-code-coverage` | ✅ 48/48 tests, 97.6 % line coverage |
| App Foundation layers (Domain, AppError, RetryPolicy, AppConfiguration, DemoBackend simulation engine, Demo repositories, Firestore mappers) compiled with the real source files via `scripts/verify-linux.sh` | ✅ compiles; 27/27 tests, 65.8 % line coverage |
| Backend `tsc --noEmit` (strict) | ✅ 0 errors |
| Backend Jest unit tests | ✅ 29/29, 91.8 % statements / 85.1 % branches of business modules |
| Backend build + `require('lib/index.js')` | ✅ 30 functions export |
| Rules test file type-check | ✅ |
| `swiftc -parse` on all 65 app/widget/test Swift files | ✅ no syntax errors |
| Seed/admin scripts `node --check` | ✅ |

## Not yet verified

| Item | Why | How to verify |
| --- | --- | --- |
| iOS app + widget extension compile (SwiftUI, MapKit, ActivityKit, Firebase SDK) | Needs Xcode | `make setup && make build` |
| `RideSyncTests/ViewModelTests.swift` | Needs iOS simulator | `make test` |
| XCUITest passenger + driver flows | Needs iOS simulator | `make test-ui` |
| Firestore/RTDB security-rules tests | Needs Firebase Emulator | `make test-rules` (or the Backend GitHub workflow) |
| Firebase repositories against the emulator | Needs Xcode + emulator | `make emulator`, `make seed`, run `RideSync-Emulator` scheme |
| Screenshots | Needs simulator | `make demo` |

Expect a small number of compile fixes on the first Xcode build (API signature details that can't be checked without the SDK). The Firebase-dependent files are wrapped in `#if canImport(...)`, so Demo mode builds even if the Firebase package is removed from `project.yml`.

## Feature status

### Done
- Domain: state machine, fare engine (paise), matcher, geo/geohash/route interpolation, OTP, wallet ledger, earnings, validation, idempotency store.
- Demo mode: deterministic simulation (12 vehicles, matching, approach, PIN, trip, payment, chat replies, offers for drivers, earnings history), relaunch recovery, developer simulation panel, visible Demo badge.
- Passenger: onboarding, role selection, sign-in/registration/verification/profile+consent, phone OTP (Firebase; demo code 123456), Sign in with Apple (Firebase), map home with nearby vehicles, saved places & recents, MKLocalSearchCompleter search, MapKit routes with labelled simulated fallback, category fares, promos, payment method, booking, searching, driver assigned/approaching/arrived, PIN, live tracking, chat, share trip, safety centre, cancellation with fee preview, payment (sandbox) with failure/retry, rating, PDF receipt, history + trip details, wallet + top-up, notifications, settings (Face ID lock), help with support assistant, trusted contacts, account deletion.
- Driver: registration, vehicle, document upload (PhotosPicker → Storage), verification status, online/offline with throttled location broadcasting, incoming request with countdown, accept/decline, navigate (Apple Maps), arrival geofence, PIN verification, start (background-location explainer), complete, cash confirmation, trips, earnings charts.
- Live Activity (Lock Screen + Dynamic Island compact/minimal/expanded), Home Screen widget, App Intent + App Shortcut, deep links.
- Firebase: 30 Cloud Functions, Firestore/RTDB/Storage rules, indexes, emulator config, seed + admin scripts.
- CI (GitHub Actions: Linux domain tests, Xcode build/tests, backend tests, rules tests), Fastlane, SwiftLint, Makefile, docs.

### Not done / partial
- Google Sign-In (needs GoogleSignIn SDK + OAuth config).
- Remote Config for pricing display (SDK is linked; fares come from the server instead).
- Crashlytics dSYM upload build phase; Performance Monitoring custom traces (OSSignposter is used locally).
- Server-driven Live Activity pushes (local updates only).
- Real payment gateway; masked calling; real trusted-contact alerts (simulated, labelled).
- Driver re-dispatch after a driver cancels; full admin console.
- AI features beyond the support assistant (destination NL search, feedback summaries, insights).

## Next steps
1. `make setup && make build` on a Mac, fix any compile errors, run `make test` and `make test-ui`.
2. `make emulator && make seed` → run the `RideSync-Emulator` scheme; run `make test-rules`.
3. Capture screenshots for the README.

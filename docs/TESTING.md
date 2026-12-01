# Testing

## Suites

| Suite | Location | Runs on | Command |
| --- | --- | --- | --- |
| Domain rules (fare engine incl. shared vectors, exhaustive state machine, matcher, geo/geohash, OTP, validation, wallet ledger, earnings, idempotency under concurrency, entities) | `Packages/RideSyncKit/Tests` | macOS or Linux | `make test-kit` |
| App domain + Demo simulation engine (full passenger ride, full driver trip, idempotent booking, active-ride conflict, match failure, cancellation fees, payment failure/retry, wallet debit, offer expiry, role checks, chat, relaunch recovery, stream delivery), Firestore mappers, use cases, retry policy | `RideSyncTests/DemoBackendTests.swift`, `FirestoreMapperTests.swift`, `UseCaseTests.swift` | Xcode, or Linux via `scripts/verify-linux.sh` | `make verify-linux` / `make test` |
| ViewModels (auth validation, booking flow, idempotency key reuse on failure, chat optimistic send), deep links, SwiftData cache | `RideSyncTests/ViewModelTests.swift` | Xcode (iOS simulator) | `make test` |
| UI end-to-end: passenger booking → tracking → payment → rating → history; driver online → accept → arrive → PIN → start → complete → earnings | `RideSyncUITests` | Xcode | `make test-ui` |
| Backend logic (shared fare vectors, transition matrix parity, matcher, OTP, rate limiter, earnings, wallet, geo, redaction, zod schemas) | `backend/functions/tests/unit` | Node | `make test-backend` |
| Security rules (Firestore + RTDB) | `backend/functions/tests/rules` | Node + Firebase Emulator (Java) | `make test-rules` |

## Measured results (from the build that produced this repo)

| Suite | Result | Coverage |
| --- | --- | --- |
| RideSyncKit | 48 / 48 passed (Swift 5.10, Linux) | 97.6 % lines (829/849) |
| App Foundation layers via harness | 27 / 27 passed (Swift 5.10, Linux) | 65.8 % lines (1147/1742) of AppConfiguration, AppError, RetryPolicy, Domain/*, Demo backend + repositories, mappers |
| Backend unit | 29 / 29 passed (Node 22, Jest) | 91.8 % statements, 85.1 % branches of business modules |
| Rules tests | **not executed** — emulator binaries could not be downloaded in the build environment; type-checked only | — |
| iOS ViewModel/UI tests | **not executed** — no Xcode in the build environment | — |

Re-measure on your machine with `make test` (Xcode prints coverage in the result bundle: `xcrun xccov view --report TestResults.xcresult`).

## Determinism

The Demo backend runs on a simulated clock advanced by `tick(dt:)`. Tests call `advance(seconds:)` so a full ride runs in milliseconds and always produces the same result (seeded `SplitMix64` RNG). UI tests launch with `-RSUITesting` (3× speed, in-memory persistence) and `-RSSkipOnboarding`.

## Cross-language parity

- `shared/fare-test-vectors.json` contains hand-computed fares (minimum fare, surge rounding, capped percentage promo, flat promo exceeding fare). Both Swift and TypeScript suites load it.
- Both suites assert the transition table has exactly 32 allowed (from, to, actor) triples.
- Matcher ranking order and the earnings commission example are asserted with identical inputs in both languages.

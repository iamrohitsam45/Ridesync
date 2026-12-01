# Database schema

All money is integer **paise**. Timestamps are Firestore server timestamps unless suffixed `Ms` (epoch ms, used where values are compared in queries/transactions).

## Firestore

| Path | Key fields | Written by | Readable by |
| --- | --- | --- | --- |
| `users/{uid}` | fullName, email, phone, role, rating, ratingCount, acceptedTermsAt, activeRideId, fcmTokens[], trustedContacts[] | Functions (+ owner: fullName, fcmTokens, trustedContacts, photoURL) | Owner, admin |
| `drivers/{uid}` | fullName, phone, licenseNumber, verificationStatus, vehicleId, category, rating, completedTrips, activeRideId | Functions | Owner, admin |
| `vehicles/{uid}` | make, model, color, registrationNumber (unique), category, year, ownerId | Functions | Owner, admin |
| `rides/{rideId}` | passengerId, passengerName, driverId, driver{name, rating, vehicle, phoneMasked}, participants[], category, pickup{name,address,lat,lng}, destination, status, estimatedFare{…}, finalFare, cancellationFee, paymentMethod, paymentStatus, idempotencyKey, currentOffer{driverId, expiresAtMs}, offerAttempts, rejectedDriverIds[], matchingStartedAtMs, assignedAtMs, startedAtMs, completedAtMs, passengerRating | Functions | Participants, admin |
| `rides/{id}/events/{eventId}` | from, status, actor, actorUid, note, at | Functions | Participants, admin |
| `rides/{id}/messages/{clientId}` | senderId, text (≤500), sentAt, clientId, readAt | Participants (create while live; recipient sets readAt) | Participants, admin |
| `rides/{id}/offers/{driverId}` | driverId, status (PENDING/ACCEPTED/REJECTED/EXPIRED), coarse pickup, destinationName, estimatedFare, expiresAtMs | Functions | That driver, admin |
| `rides/{id}/private/otp` | code, issuedAt, attempts, used, passengerId | Functions | Passenger only |
| `payments/{rideId}_{key}` | rideId, payerId, driverId, amount, method, status, provider=sandbox, attempts, failureReason | Functions | Payer, driver, admin |
| `wallets/{uid}` + `/transactions/{id}` | balance; kind, amount (±), reference | Functions | Owner, admin |
| `ratings/{rideId}` | stars, tags, comment, passengerId, driverId | Functions | Passenger, driver, admin |
| `notifications/{uid}/items/{id}` | title, body, data, read | Functions (+ owner: read) | Owner |
| `savedPlaces/{uid}/places/{id}` | kind (home/work/other), name, address, lat, lng | Owner (schema-validated) | Owner |
| `supportTickets/{id}` | userId, rideId, category, message, status, priority | Functions | Owner, admin |
| `promoCodes/{CODE}` | type, basisPoints / maxDiscount / amount, active, expiresAtMs | Admin tooling | Nobody (server only — not enumerable) |
| `driverEarnings/{driverId}` | totalGross, totalCommission, totalNet, totalTrips, totalDistanceMeters, daily.{YYYY-MM-DD}{net,gross,trips} | Functions | Owner, admin |
| `auditLogs/{id}` | action, actorUid, target, details, at | Functions / operator scripts | Admin |
| `config/pricing` | surgeBasisPoints.{CATEGORY} | Admin tooling | Signed-in users |
| `idempotency/{uid}_{key}`, `rateLimits/{uid}_{op}` | internal | Functions | Nobody |

### Indexes (`firebase/firestore.indexes.json`)

- `rides`: (passengerId, createdAt desc), (driverId, createdAt desc), (driverId, status, completedAtMs desc), (participants array-contains, createdAt desc)
- `offers` collection group: (driverId, status, expiresAtMs desc)
- `notifications/*/items`: (read, createdAt desc)

## Realtime Database

| Path | Fields | Write | Read |
| --- | --- | --- | --- |
| `driverLocations/{driverId}` | lat, lng, geohash, heading, speed, accuracy, category, online, available, verified, rating, updatedAt (server) | That driver (role=driver), validated | Server only (`.indexOn: geohash, updatedAt`) |
| `driverPresence/{driverId}` | online, lastSeen | That driver | Server only |
| `rideTracking/{rideId}` | driverId, passengerId, startedAt (server-written); `location`{lat,lng,heading,speed,etaSeconds,updatedAt} | `location` by the assigned driver only | Passenger + driver |
| `ridePresence/{rideId}/{uid}` | bool | Self, if participant | Participants |
| `rideTyping/{rideId}/{uid}` | bool | Self, if participant | Participants |

## On-device (SwiftData)

`CachedRide` (id, ownerId, JSON payload, createdAt), `CachedRecentDestination`, `CachedProfile`. Cleared on logout/account deletion.

# Deployment

Nothing in this repo provisions paid resources, creates credentials or submits to the App Store automatically. Each step below is manual and explicit.

## 1. Firebase project

1. Create a project; upgrade to Blaze (required for Cloud Functions and scheduled functions).
2. Enable **Authentication** providers: Email/Password, Phone, Apple.
3. Create **Firestore** (production mode), **Realtime Database** and **Storage**. Choose `asia-south1` (Mumbai) where available.
4. Register an iOS app with bundle id `com.ridesync.app`; download `GoogleService-Info.plist` into `Resources/` (git-ignored).
5. `cp .firebaserc.example .firebaserc` and set `default`.

## 2. Secrets

```bash
firebase functions:secrets:set AI_PROVIDER   # optional: anthropic | openai
firebase functions:secrets:set AI_API_KEY    # optional
```

Never commit service-account JSON. Operator scripts read `GOOGLE_APPLICATION_CREDENTIALS` from your shell.

## 3. Deploy backend

```bash
make deploy-backend   # lint + tests + build, then asks for confirmation before `firebase deploy`
```

Seed production config manually (Firestore console or a one-off admin script): `config/pricing`, `promoCodes/*`.

Grant the first admin:

```bash
cd backend/functions
GOOGLE_APPLICATION_CREDENTIALS=/secure/sa.json node scripts/grant-admin.js <uid>
```

## 4. App Check

- Register App Attest for the iOS app in Firebase console → App Check.
- Debug builds use the debug provider: run once, copy the debug token from the Xcode console into App Check → Manage debug tokens.

## 5. Push notifications & Live Activity pushes

1. Create an APNs auth key (.p8) in the Apple Developer portal and upload it in Firebase → Cloud Messaging.
2. Add the **Push Notifications** capability (adds `aps-environment`) — not enabled by default so the project signs with a free team.
3. For server-driven Live Activity updates, send the activity's `pushTokenUpdates` to the backend and post `liveactivity` APNs payloads from a function (not yet implemented; local updates are used).

## 6. Sign in with Apple

Add the capability to the target and enable the Apple provider in Firebase (Services ID + key).

## 7. iOS release

```bash
make setup
# set DEVELOPMENT_TEAM in project.yml (or Xcode), change the app group if needed
bundle exec fastlane beta   # requires ASC_KEY_ID / ASC_ISSUER_ID / ASC_KEY_CONTENT env vars
```

## Emulator workflow

```bash
make emulator      # terminal 1
make seed          # terminal 2: passenger/driver/admin (password Demo@1234), verified driver near MG Road, promos
# run the RideSync-Emulator scheme (Debug config). Simulator reaches 127.0.0.1 directly;
# for a device set RS_EMULATOR_HOST in the scheme environment to your Mac's LAN IP.
```

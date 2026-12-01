#!/usr/bin/env bash
# Deploys Firestore/RTDB/Storage rules, indexes and Cloud Functions to the project in .firebaserc.
# Requires: `firebase login`, a Blaze-plan project, and secrets set via `firebase functions:secrets:set`.
# This script never creates projects, credentials or paid resources on its own.
set -euo pipefail
cd "$(dirname "$0")/.."

if [ ! -f .firebaserc ]; then
  echo "Missing .firebaserc — copy .firebaserc.example and set your project id." >&2
  exit 1
fi

read -r -p "Deploy RideSync backend to '$(node -e "console.log(require('./.firebaserc').projects.default)")'? [y/N] " answer
[[ "$answer" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 0; }

(cd backend/functions && npm ci && npm run lint && npm test && npm run build)
firebase deploy --only firestore:rules,firestore:indexes,database,storage,functions

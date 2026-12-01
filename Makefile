# RideSync developer commands. Run `make help`.
SIMULATOR ?= iPhone 16 Pro
DESTINATION = platform=iOS Simulator,name=$(SIMULATOR)
SCHEME = RideSync

.PHONY: help setup project demo emulator build test test-ui test-kit test-backend test-rules lint seed deploy-backend verify-linux clean

help:
	@grep -E '^[a-z-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-16s\033[0m %s\n", $$1, $$2}'

setup: ## Install tools (xcodegen, swiftlint, firebase-tools), backend deps, generate the Xcode project
	@command -v xcodegen >/dev/null || brew install xcodegen
	@command -v swiftlint >/dev/null || brew install swiftlint
	@command -v firebase >/dev/null || npm install -g firebase-tools
	cd backend/functions && npm ci
	$(MAKE) project

project: ## Generate RideSync.xcodeproj from project.yml
	xcodegen generate

demo: project ## Build and launch the app in Demo mode on the simulator
	xcodebuild -scheme $(SCHEME) -configuration Demo -destination '$(DESTINATION)' -derivedDataPath build build
	xcrun simctl boot "$(SIMULATOR)" 2>/dev/null || true
	open -a Simulator
	xcrun simctl install booted build/Build/Products/Demo-iphonesimulator/RideSync.app
	xcrun simctl launch booted com.ridesync.app -RSEnvironment demo

emulator: ## Start the Firebase Emulator Suite (auth, firestore, database, functions, storage)
	cd backend/functions && npm run build
	firebase emulators:start --project demo-ridesync --import=./firebase/emulator-data --export-on-exit=./firebase/emulator-data

seed: ## Seed the running emulator with demo users, a verified driver and promo codes
	cd backend/functions && node scripts/seed-emulator.js

build: project ## Build the iOS app (Demo configuration)
	xcodebuild -scheme $(SCHEME) -configuration Demo -destination '$(DESTINATION)' build | xcbeautify || exit $${PIPESTATUS[0]}

test: test-kit test-backend ## Run all non-UI tests (Swift package + backend + iOS unit tests)
	xcodebuild -scheme $(SCHEME) -configuration Demo -destination '$(DESTINATION)' -only-testing:RideSyncTests -enableCodeCoverage YES test

test-ui: project ## Run XCUITest end-to-end passenger and driver flows
	xcodebuild -scheme $(SCHEME) -configuration Demo -destination '$(DESTINATION)' -only-testing:RideSyncUITests test

test-kit: ## Run RideSyncKit domain tests with coverage
	cd Packages/RideSyncKit && swift test --enable-code-coverage

test-backend: ## Type-check and unit-test Cloud Functions
	cd backend/functions && npm run lint && npm test

test-rules: ## Security-rules tests against the emulator
	cd backend/functions && npm run test:rules

lint: ## SwiftLint + TypeScript type-check
	swiftlint --strict
	cd backend/functions && npm run lint

deploy-backend: ## Deploy rules, indexes and functions (requires `firebase login` + a real project)
	./scripts/deploy-backend.sh

verify-linux: ## Compile + test the Foundation-only app layers on Linux (no Xcode needed)
	./scripts/verify-linux.sh

clean:
	rm -rf build DerivedData backend/functions/lib RideSync.xcodeproj

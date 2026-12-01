#!/usr/bin/env bash
# Compiles and tests the Foundation-only layers of the iOS app (domain models, use cases, the Demo
# simulation engine, demo repositories, Firestore mappers) on Linux or macOS without Xcode.
# Uses a throwaway SwiftPM package that symlinks the real source files.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/Sources/AppCore" "$WORK/Tests/AppCoreTests"
cat > "$WORK/Package.swift" <<EOF
// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "Harness",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "$ROOT/Packages/RideSyncKit")],
    targets: [
        .target(name: "AppCore", dependencies: ["RideSyncKit"]),
        .testTarget(name: "AppCoreTests", dependencies: ["AppCore", .product(name: "RideSyncKit", package: "RideSyncKit")])
    ]
)
EOF

for f in "$ROOT"/Core/Configuration/AppConfiguration.swift "$ROOT"/Core/ErrorHandling/AppError.swift "$ROOT"/Core/Networking/RetryPolicy.swift \
         "$ROOT"/Domain/*/*.swift "$ROOT"/Data/DataSources/Demo/*.swift "$ROOT"/Data/Repositories/Demo/*.swift "$ROOT"/Data/Mappers/*.swift; do
  ln -s "$f" "$WORK/Sources/AppCore/"
done
ln -s "$ROOT/RideSyncTests/DemoBackendTests.swift" "$WORK/Tests/AppCoreTests/"
ln -s "$ROOT/RideSyncTests/FirestoreMapperTests.swift" "$WORK/Tests/AppCoreTests/"
ln -s "$ROOT/RideSyncTests/UseCaseTests.swift" "$WORK/Tests/AppCoreTests/"

cd "$WORK"
swift test

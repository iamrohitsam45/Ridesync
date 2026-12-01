/** Unit tests: pure domain logic, no emulator required. */
module.exports = {
  preset: "ts-jest",
  testEnvironment: "node",
  roots: ["<rootDir>/tests/unit"],
  collectCoverageFrom: [
    "src/rides/fareEngine.ts",
    "src/rides/stateMachine.ts",
    "src/matching/matcher.ts",
    "src/utils/otp.ts",
    "src/utils/geo.ts",
    "src/utils/redact.ts",
    "src/middleware/rateLimit.ts",
    "src/earnings/calculator.ts",
    "src/validation/schemas.ts",
    "src/payments/ledger.ts"
  ],
  coverageReporters: ["text-summary", "text"]
};

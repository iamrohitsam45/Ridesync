/** Security-rules tests: run via `npm run test:rules` (starts the Firebase Emulator Suite). */
module.exports = {
  preset: "ts-jest",
  testEnvironment: "node",
  roots: ["<rootDir>/tests/rules"],
  testTimeout: 30000
};

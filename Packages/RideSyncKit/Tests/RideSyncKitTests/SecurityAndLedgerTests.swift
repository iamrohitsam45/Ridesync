import XCTest
@testable import RideSyncKit

final class OTPTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testGenerationIsFourDigitsAndDeterministicWithSeed() {
        var a = SeededGenerator(seed: 1), b = SeededGenerator(seed: 1)
        let x = RideOTP.generate(issuedAt: t0, using: &a), y = RideOTP.generate(issuedAt: t0, using: &b)
        XCTAssertEqual(x.code, y.code)
        XCTAssertEqual(x.code.count, 4)
        XCTAssertTrue(x.code.allSatisfy(\.isNumber))
    }

    func testCorrectCodeVerifiesOnce() {
        var otp = RideOTP(code: "0427", issuedAt: t0)
        XCTAssertEqual(otp.verify(" 0427 ", at: t0.addingTimeInterval(60)), .verified)
        XCTAssertEqual(otp.verify("0427", at: t0.addingTimeInterval(61)), .alreadyUsed)
    }

    func testAttemptLimitLocks() {
        var otp = RideOTP(code: "1111", issuedAt: t0)
        XCTAssertEqual(otp.verify("0000", at: t0), .incorrect(remainingAttempts: 2))
        XCTAssertEqual(otp.verify("0001", at: t0), .incorrect(remainingAttempts: 1))
        XCTAssertEqual(otp.verify("0002", at: t0), .locked)
        XCTAssertEqual(otp.verify("1111", at: t0), .locked, "correct code after lockout must still fail")
    }

    func testExpiry() {
        var otp = RideOTP(code: "1234", issuedAt: t0)
        XCTAssertEqual(otp.verify("1234", at: t0.addingTimeInterval(RideOTP.validity + 1)), .expired)
    }

    func testConstantTimeCompare() {
        XCTAssertTrue(RideOTP.constantTimeEquals("1234", "1234"))
        XCTAssertFalse(RideOTP.constantTimeEquals("1234", "1235"))
        XCTAssertFalse(RideOTP.constantTimeEquals("123", "1234"))
    }
}

final class ValidationTests: XCTestCase {
    func testEmail() {
        XCTAssertNoThrow(try Validator.email("rohit@ridesync.app"))
        for bad in ["", "a", "a@b", "@b.com", "a@.com", "a b@c.com", "a@b.com."] {
            XCTAssertThrowsError(try Validator.email(bad), bad)
        }
    }

    func testPassword() {
        XCTAssertNoThrow(try Validator.password("RideSync2026"))
        XCTAssertThrowsError(try Validator.password("short1"))
        XCTAssertThrowsError(try Validator.password("allletters"))
        XCTAssertThrowsError(try Validator.password("12345678"))
    }

    func testPhoneNormalisation() throws {
        XCTAssertEqual(try Validator.normalizedIndianPhone("98450 12345"), "+919845012345")
        XCTAssertEqual(try Validator.normalizedIndianPhone("+91-98450-12345"), "+919845012345")
        XCTAssertEqual(try Validator.normalizedIndianPhone("098450 12345"), "+919845012345")
        XCTAssertThrowsError(try Validator.normalizedIndianPhone("12345 67890"))
        XCTAssertThrowsError(try Validator.normalizedIndianPhone("98450"))
        XCTAssertEqual(Validator.maskedPhone("+919845012345"), "+91 98•••••345")
    }

    func testRegistrationNumbers() throws {
        XCTAssertEqual(try Validator.normalizedRegistration("ka 01 ab 1234"), "KA01AB1234")
        XCTAssertEqual(try Validator.normalizedRegistration("22BH1234AA"), "22BH1234AA")
        XCTAssertThrowsError(try Validator.normalizedRegistration("HELLO"))
    }

    func testChatMessage() throws {
        XCTAssertEqual(try Validator.chatMessage("  On my way  "), "On my way")
        XCTAssertThrowsError(try Validator.chatMessage("   "))
        XCTAssertThrowsError(try Validator.chatMessage(String(repeating: "a", count: 501)))
    }
}

final class LedgerTests: XCTestCase {
    let t = Date(timeIntervalSince1970: 1_800_000_000)

    func testTopUpDebitAndIdempotency() throws {
        var ledger = WalletLedger()
        XCTAssertTrue(try ledger.apply(WalletTransaction(id: "t1", kind: .topUp, amount: .rupees(500), createdAt: t)))
        XCTAssertFalse(try ledger.apply(WalletTransaction(id: "t1", kind: .topUp, amount: .rupees(500), createdAt: t)), "duplicate id ignored")
        XCTAssertEqual(ledger.balance, .rupees(500))
        try ledger.apply(WalletTransaction(id: "t2", kind: .ridePayment, amount: .rupees(-170), createdAt: t))
        XCTAssertEqual(ledger.balance, .rupees(330))
        XCTAssertEqual(ledger.transactions.count, 2)
    }

    func testCannotOverdraw() {
        var ledger = WalletLedger()
        XCTAssertThrowsError(try ledger.apply(WalletTransaction(id: "x", kind: .ridePayment, amount: .rupees(-1), createdAt: t))) {
            XCTAssertEqual($0 as? WalletError, .insufficientFunds(balance: .zero, required: .rupees(1)))
        }
        XCTAssertEqual(ledger.balance, .zero)
        XCTAssertTrue(ledger.transactions.isEmpty)
    }

    func testSignAndLimitValidation() {
        var ledger = WalletLedger()
        XCTAssertThrowsError(try ledger.apply(WalletTransaction(id: "a", kind: .topUp, amount: .rupees(-5), createdAt: t)))
        XCTAssertThrowsError(try ledger.apply(WalletTransaction(id: "b", kind: .ridePayment, amount: .rupees(5), createdAt: t)))
        XCTAssertThrowsError(try ledger.apply(WalletTransaction(id: "c", kind: .topUp, amount: .rupees(20_000), createdAt: t))) {
            XCTAssertEqual($0 as? WalletError, .topUpLimitExceeded)
        }
        XCTAssertThrowsError(try ledger.apply(WalletTransaction(id: "d", kind: .refund, amount: .zero, createdAt: t)))
    }

    func testEarningsSummaryAndDaily() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Kolkata") ?? .current
        let calc = EarningsCalculator(commissionBasisPoints: 2_000, calendar: cal)
        let day0 = cal.startOfDay(for: t)
        let trips = [
            EarningsCalculator.Trip(rideId: "1", fare: .rupees(170), distanceMeters: 5_000, completedAt: day0.addingTimeInterval(3_600)),
            EarningsCalculator.Trip(rideId: "2", fare: .rupees(241), distanceMeters: 7_300, completedAt: day0.addingTimeInterval(7_200)),
            EarningsCalculator.Trip(rideId: "3", fare: .rupees(100), distanceMeters: 2_000, completedAt: day0.addingTimeInterval(86_400 * 2 + 60))
        ]
        let s = calc.summary(trips, from: day0, to: day0.addingTimeInterval(86_400))
        XCTAssertEqual(s.gross, .rupees(411))
        XCTAssertEqual(s.commission, Money.paise(3_400 + 4_820))
        XCTAssertEqual(s.net, s.gross - s.commission)
        XCTAssertEqual(s.trips, 2)
        XCTAssertEqual(s.distanceMeters, 12_300)
        let daily = calc.daily(trips, from: day0, to: day0.addingTimeInterval(86_400 * 3))
        XCTAssertEqual(daily.map(\.trips), [2, 0, 1])
    }
}

final class IdempotencyTests: XCTestCase {
    actor Counter { var value = 0; func increment() -> Int { value += 1; return value } }

    func testConcurrentCallsWithSameKeyRunOnce() async throws {
        let store = IdempotencyStore<Int>()
        let counter = Counter()
        let results = try await withThrowingTaskGroup(of: Int.self) { group -> [Int] in
            for _ in 0..<20 {
                group.addTask {
                    try await store.run(key: "booking-1") {
                        try await Task.sleep(nanoseconds: 10_000_000)
                        return await counter.increment()
                    }
                }
            }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        XCTAssertEqual(Set(results), [1])
        let total = await counter.value
        XCTAssertEqual(total, 1)
    }

    struct Boom: Error {}

    func testFailureAllowsRetryWithSameKey() async throws {
        let store = IdempotencyStore<String>()
        do {
            _ = try await store.run(key: "pay-1") { throw Boom() }
            XCTFail("expected failure")
        } catch is Boom {}
        let value = try await store.run(key: "pay-1") { "ok" }
        XCTAssertEqual(value, "ok")
        let cached = await store.cachedValue(for: "pay-1")
        XCTAssertEqual(cached, "ok")
    }
}

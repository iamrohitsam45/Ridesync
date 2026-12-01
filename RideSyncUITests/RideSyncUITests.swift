import XCTest

/// End-to-end UI flows in Demo mode (simulation runs at 3x; onboarding skipped).
final class RideSyncUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-RSEnvironment", "demo", "-RSUITesting", "-RSSkipOnboarding"]
        addUIInterruptionMonitor(withDescription: "System alerts") { alert in
            for label in ["Allow While Using App", "Allow", "Allow Once", "OK"] where alert.buttons[label].exists {
                alert.buttons[label].tap()
                return true
            }
            return false
        }
    }

    /// Passenger: sign in → destination → book → driver assigned → live tracking → trip complete → pay → rate → history.
    func testPassengerEndToEndRide() {
        app.launch()
        tapWhenReady(app.buttons["demoPassengerButton"])

        tapWhenReady(app.buttons["whereToButton"])
        app.tap() // trigger interruption monitor if a permission alert is up
        tapWhenReady(app.buttons["place-blr-koramangala"])

        tapWhenReady(app.buttons["bookRideButton"], timeout: 20)

        XCTAssertTrue(app.staticTexts["rideStatusTitle"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["ridePIN"].waitForExistence(timeout: 30), "PIN appears after a driver is assigned")

        // The simulated trip completes and the payment panel appears.
        tapWhenReady(app.buttons["payButton"], timeout: 90)
        tapWhenReady(app.buttons["submitRatingButton"], timeout: 20)

        app.tabBars.buttons["Activity"].tap()
        XCTAssertTrue(app.cells.firstMatch.waitForExistence(timeout: 10), "completed ride is listed in history")
    }

    /// Driver: sign in → online → incoming request → accept → arrive → verify PIN → start → complete → earnings.
    func testDriverEndToEndTrip() {
        app.launch()
        tapWhenReady(app.buttons["demoDriverButton"])
        tapWhenReady(app.buttons["onlineToggle"])

        tapWhenReady(app.buttons["acceptOfferButton"], timeout: 30)
        tapWhenReady(app.buttons["beginPickupButton"], timeout: 10)
        tapWhenReady(app.buttons["arrivedButton"], timeout: 10)

        // Auto-drive needs a few simulated seconds to reach the pickup; retry until arrival is accepted.
        let pinField = app.textFields["pinField"]
        var attempts = 0
        while !pinField.exists && attempts < 12 {
            sleep(2)
            if app.buttons["arrivedButton"].exists { app.buttons["arrivedButton"].tap() }
            attempts += 1
        }
        XCTAssertTrue(pinField.waitForExistence(timeout: 5))

        let hint = app.staticTexts["demoPinHint"]
        XCTAssertTrue(hint.waitForExistence(timeout: 5))
        let pin = String(hint.label.suffix(4))
        pinField.tap()
        pinField.typeText(pin)
        tapWhenReady(app.buttons["verifyPinButton"])
        tapWhenReady(app.buttons["startTripButton"], timeout: 10)
        tapWhenReady(app.buttons["completeTripButton"], timeout: 15)

        if app.buttons["cashCollectedButton"].waitForExistence(timeout: 5) {
            app.buttons["cashCollectedButton"].tap()
        }

        app.tabBars.buttons["Earnings"].tap()
        XCTAssertTrue(app.staticTexts["netEarnings"].waitForExistence(timeout: 10))
    }

    private func tapWhenReady(_ element: XCUIElement, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "\(element) not found", file: file, line: line)
        element.tap()
    }
}

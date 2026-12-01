import AppIntents

/// Siri / Shortcuts / Spotlight: opens RideSync straight to the booking (Home) screen.
struct BookRideIntent: AppIntent {
    static let title: LocalizedStringResource = "Book a ride"
    static let description = IntentDescription("Open RideSync to book a ride.")
    static let openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        .result()
    }
}

struct RideSyncShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: BookRideIntent(),
                    phrases: ["Book a ride with \(.applicationName)", "Get a \(.applicationName) ride"],
                    shortTitle: "Book a ride",
                    systemImageName: "car.fill")
    }
}

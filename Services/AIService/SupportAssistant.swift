import Foundation
#if canImport(FirebaseFunctions)
import FirebaseFunctions
#endif

/// Optional AI support assistant behind a provider abstraction. The app is fully functional without it.
protocol SupportAssistant: Sendable {
    var isAIBacked: Bool { get }
    func answer(_ question: String) async throws -> String
}

/// Offline FAQ assistant used in Demo mode or when no AI key is configured. Clearly labelled in the UI.
struct OfflineFAQAssistant: SupportAssistant {
    var isAIBacked: Bool { false }

    func answer(_ question: String) async throws -> String {
        let q = question.lowercased()
        if q.contains("refund") || q.contains("charged") { return "Refunds for sandbox payments are issued to your RideSync Wallet. Open the trip in Activity → Report an issue → Payment issue." }
        if q.contains("cancel") { return "Cancelling is free while we look for a driver and for 2 minutes after a driver is assigned. After that, or once the driver has arrived, a small cancellation fee applies." }
        if q.contains("pin") || q.contains("otp") { return "Share your 4-digit ride PIN with the driver only when you're in the right vehicle. The trip can't start without it." }
        if q.contains("lost") { return "Go to Activity → select the trip → Report an issue → Lost item. We'll connect you with the driver." }
        if q.contains("safe") || q.contains("emergency") { return "In an emergency call 112 directly. In the app, use the shield icon during a trip to share your trip with trusted contacts." }
        if q.contains("wallet") || q.contains("top") { return "Add sandbox money from the Wallet tab. Demo top-ups never move real money." }
        return "I can help with cancellations, payments, refunds, ride PINs, lost items and safety. You can also raise a ticket from Help & Support."
    }
}

#if canImport(FirebaseFunctions)
/// Calls the `aiSupportAssistant` Cloud Function; falls back to the offline FAQ when the server has no AI key.
struct CloudSupportAssistant: SupportAssistant {
    var isAIBacked: Bool { true }
    let fallback = OfflineFAQAssistant()

    func answer(_ question: String) async throws -> String {
        let result = try await Functions.functions(region: "asia-south1").httpsCallable("aiSupportAssistant").call(["question": question])
        let data = result.data as? [String: Any]
        if data?["available"] as? Bool == true, let answer = data?["answer"] as? String, !answer.isEmpty { return answer }
        return try await fallback.answer(question)
    }
}
#endif

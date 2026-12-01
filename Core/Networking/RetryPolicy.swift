import Foundation

/// Exponential backoff with jitter for retryable operations.
struct RetryPolicy: Sendable {
    var maxAttempts = 3
    var baseDelay: TimeInterval = 0.5
    var maxDelay: TimeInterval = 8

    func delay(forAttempt attempt: Int) -> TimeInterval {
        let exponential = min(maxDelay, baseDelay * pow(2, Double(attempt)))
        return exponential * Double.random(in: 0.8...1.2)
    }

    /// Retries only errors classified as retryable. Idempotency keys make retried writes safe.
    func run<T: Sendable>(_ operation: @Sendable () async throws -> T) async throws -> T {
        var attempt = 0
        while true {
            do {
                return try await operation()
            } catch {
                let appError = AppError.from(error)
                attempt += 1
                guard appError.isRetryable, attempt < maxAttempts, !Task.isCancelled else { throw appError }
                try await Task.sleep(nanoseconds: UInt64(delay(forAttempt: attempt) * 1_000_000_000))
            }
        }
    }
}

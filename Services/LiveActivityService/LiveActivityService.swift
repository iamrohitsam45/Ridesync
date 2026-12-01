import ActivityKit
import Foundation
import RideSyncKit

/// Starts, updates and ends the ride Live Activity (Lock Screen + Dynamic Island).
/// Local updates are used everywhere; server-driven ActivityKit push updates can be enabled by sending
/// `pushTokenUpdates` to the backend once APNs is configured (see docs/DEPLOYMENT.md).
@MainActor
final class LiveActivityService {
    private var activity: Activity<RideActivityAttributes>?
    private var lastState: RideActivityAttributes.ContentState?

    var isSupported: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    func sync(ride: Ride, etaSeconds: Int?, pin: String?) {
        guard isSupported else { return }
        if ride.status.isTerminal || ride.status == .completed || ride.status == .paymentPending {
            end(ride: ride)
            return
        }
        guard ride.status.hasAssignedDriver || ride.status == .matching else { return }
        let state = RideActivityAttributes.ContentState(
            status: ride.status.rawValue,
            statusTitle: ride.status.displayTitle,
            etaMinutes: etaSeconds.map { max(1, Int((Double($0) / 60).rounded())) },
            progress: ride.status.progress,
            leg: ride.status == .inProgress ? "destination" : "pickup",
            pin: ride.status == .inProgress ? nil : pin
        )
        guard state != lastState else { return }
        lastState = state
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(300))

        if let activity {
            Task { await activity.update(content) }
            return
        }
        let attributes = RideActivityAttributes(
            rideId: ride.id,
            driverName: ride.driver?.name ?? "Finding driver",
            vehicleCategory: ride.category.displayName,
            vehicleDescription: ride.driver?.vehicle.displayName ?? "",
            registrationNumber: ride.driver?.vehicle.registrationNumber ?? "",
            destinationName: ride.destination.name
        )
        do {
            activity = try Activity.request(attributes: attributes, content: content, pushType: nil)
        } catch {
            Log.app.error("Live Activity failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func end(ride: Ride?) {
        guard let activity else { return }
        let final = RideActivityAttributes.ContentState(status: ride?.status.rawValue ?? "ENDED", statusTitle: ride?.status.displayTitle ?? "Ride ended",
                                                         etaMinutes: nil, progress: 1, leg: "destination", pin: nil)
        Task { await activity.end(ActivityContent(state: final, staleDate: nil), dismissalPolicy: .after(Date().addingTimeInterval(60))) }
        self.activity = nil
        lastState = nil
    }

    /// Ends activities left over from a previous launch.
    func endAllStale() {
        for activity in Activity<RideActivityAttributes>.activities {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }
}

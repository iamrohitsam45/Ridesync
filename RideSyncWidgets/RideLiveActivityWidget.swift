import ActivityKit
import SwiftUI
import WidgetKit

/// Ride Live Activity: Lock Screen banner + Dynamic Island (compact, minimal, expanded).
struct RideLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RideActivityAttributes.self) { context in
            LockScreenRideView(context: context)
                .activityBackgroundTint(WidgetColors.midnight)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.attributes.driverName).font(.headline)
                        Text(context.attributes.vehicleCategory).font(.caption).foregroundStyle(.secondary)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if let eta = context.state.etaMinutes {
                        VStack(alignment: .trailing) {
                            Text("\(eta) min").font(.title3.weight(.bold)).foregroundStyle(WidgetColors.cyan)
                            Text(context.state.leg == "pickup" ? "to pickup" : "to drop").font(.caption2)
                        }
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.state.statusTitle).font(.subheadline.weight(.semibold))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        ProgressView(value: context.state.progress).tint(WidgetColors.cyan)
                        HStack {
                            Text(context.attributes.registrationNumber).font(.caption.monospaced().weight(.bold))
                            Spacer()
                            if let pin = context.state.pin { Text("PIN \(pin)").font(.caption.monospaced().weight(.bold)) }
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: context.state.leg == "pickup" ? "car.fill" : "flag.checkered").foregroundStyle(WidgetColors.cyan)
            } compactTrailing: {
                Text(context.state.etaMinutes.map { "\($0)m" } ?? "•").font(.caption.weight(.bold))
            } minimal: {
                Image(systemName: "car.fill").foregroundStyle(WidgetColors.cyan)
            }
            .widgetURL(URL(string: "ridesync://ride/\(context.attributes.rideId)"))
            .keylineTint(WidgetColors.primary)
        }
    }
}

struct LockScreenRideView: View {
    let context: ActivityViewContext<RideActivityAttributes>

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "point.topleft.down.to.point.bottomright.curvepath.fill").foregroundStyle(WidgetColors.cyan)
                Text(context.state.statusTitle).font(.headline).foregroundStyle(.white)
                Spacer()
                if let eta = context.state.etaMinutes {
                    Text("\(eta) min").font(.title3.weight(.bold)).foregroundStyle(WidgetColors.cyan)
                }
            }
            ProgressView(value: context.state.progress).tint(WidgetColors.cyan)
            HStack {
                VStack(alignment: .leading) {
                    Text("\(context.attributes.driverName) · \(context.attributes.vehicleCategory)").font(.caption).foregroundStyle(.white)
                    Text(context.attributes.vehicleDescription).font(.caption2).foregroundStyle(.white.opacity(0.7))
                }
                Spacer()
                Text(context.attributes.registrationNumber)
                    .font(.caption.monospaced().weight(.bold))
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(.yellow.opacity(0.85), in: RoundedRectangle(cornerRadius: 4)).foregroundStyle(.black)
            }
            HStack {
                Label(context.attributes.destinationName, systemImage: "flag.checkered").font(.caption2).foregroundStyle(.white.opacity(0.8))
                Spacer()
                if let pin = context.state.pin { Text("PIN \(pin)").font(.caption.monospaced().weight(.bold)).foregroundStyle(.white) }
            }
        }
        .padding()
    }
}

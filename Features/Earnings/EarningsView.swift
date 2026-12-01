import Charts
import SwiftUI
import RideSyncKit

struct EarningsView: View {
    @Environment(DependencyContainer.self) private var container
    @State private var range: EarningsRange = .week
    @State private var report: EarningsReport?
    @State private var error: String?
    @State private var animate = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: RS.Spacing.md) {
                    Picker("Range", selection: $range) {
                        ForEach(EarningsRange.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("earningsRangePicker")

                    if let report {
                        hero(report)
                        chart(report)
                        statsGrid(report)
                    } else if let error {
                        EmptyStateView(systemImage: "exclamationmark.triangle", title: "Couldn't load earnings", message: error, actionTitle: "Retry") {
                            Task { await load() }
                        }
                    } else {
                        SkeletonView(height: 90, cornerRadius: RS.Radius.lg)
                        SkeletonView(height: 220, cornerRadius: RS.Radius.lg)
                    }
                }
                .padding()
            }
            .background(RS.Colors.background)
            .navigationTitle("Earnings")
            .refreshable { await load() }
        }
        .task(id: range) { await load() }
    }

    private func hero(_ report: EarningsReport) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Net earnings · \(range.rawValue)").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
            Text(report.net.formatted).font(RS.Typography.display).foregroundStyle(.white).contentTransition(.numericText())
                .accessibilityIdentifier("netEarnings")
            Text("Gross \(report.gross.formatted) · Commission \(report.commission.formatted)").font(.caption).foregroundStyle(.white.opacity(0.8))
        }
        .padding(RS.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [RS.Colors.success, RS.Palette.midnight], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: RS.Radius.lg))
        .accessibilityElement(children: .combine)
    }

    private func chart(_ report: EarningsReport) -> some View {
        VStack(alignment: .leading) {
            Text("Daily net earnings").font(RS.Typography.headline)
            Chart(report.daily) { point in
                BarMark(x: .value("Day", point.day, unit: .day),
                        y: .value("Net (₹)", animate ? Double(point.net.minorUnits) / 100 : 0))
                    .foregroundStyle(RS.Colors.primary.gradient)
                    .cornerRadius(4)
                    .accessibilityLabel(Formatters.dateTime.string(from: point.day))
                    .accessibilityValue("\(point.net.formatted), \(point.trips) trips")
            }
            .chartYAxis { AxisMarks(position: .leading) }
            .frame(height: 220)
            .onAppear { withAnimation(.easeOut(duration: 0.8)) { animate = true } }
        }
        .rsCardStyle()
    }

    private func statsGrid(_ report: EarningsReport) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: RS.Spacing.sm) {
            stat("Trips", "\(report.trips)", "car.fill")
            stat("Distance", Formatters.distance(Double(report.distanceMeters)), "road.lanes")
            stat("Online", Formatters.duration(report.onlineSeconds), "clock.fill")
            stat("Rating", String(format: "%.2f ★", report.rating), "star.fill")
        }
    }

    private func stat(_ title: String, _ value: String, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon).font(.caption).foregroundStyle(RS.Colors.textSecondary)
            Text(value).font(RS.Typography.headline)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .rsCardStyle()
        .accessibilityElement(children: .combine)
    }

    private func load() async {
        do {
            report = try await container.drivers.earnings(in: range)
            error = nil
        } catch {
            self.error = AppError.from(error).errorDescription
        }
    }
}

struct DriverTripsView: View {
    @Environment(DependencyContainer.self) private var container
    @State private var trips: [Ride] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Group {
                if loading && trips.isEmpty {
                    List(0..<5, id: \.self) { _ in SkeletonView(height: 40) }
                } else if trips.isEmpty {
                    EmptyStateView(systemImage: "car.2", title: "No trips yet", message: error ?? "Completed trips will show here.")
                } else {
                    List(trips) { ride in
                        NavigationLink { TripDetailView(ride: ride, viewerId: ride.driver?.driverId ?? "") } label: { RideRow(ride: ride) }
                    }
                }
            }
            .navigationTitle("Trips")
            .refreshable { await load() }
        }
        .task { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do { trips = try await container.drivers.tripHistory(); error = nil } catch { self.error = AppError.from(error).errorDescription }
    }
}

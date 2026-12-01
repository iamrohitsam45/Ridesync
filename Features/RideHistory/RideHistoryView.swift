import SwiftUI
import RideSyncKit

struct RideHistoryView: View {
    @Environment(DependencyContainer.self) private var container
    let userId: String
    @State private var rides: [Ride] = []
    @State private var isLoading = true
    @State private var error: String?
    @State private var showingCached = false

    var body: some View {
        NavigationStack {
            Group {
                if isLoading && rides.isEmpty {
                    List(0..<5, id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 8) { SkeletonView(height: 16); SkeletonView(height: 12).frame(width: 160) }
                    }
                } else if rides.isEmpty {
                    EmptyStateView(systemImage: "car.circle", title: "No trips yet", message: error ?? "Your completed rides will appear here.",
                                   actionTitle: error == nil ? nil : "Retry") { Task { await load() } }
                } else {
                    List {
                        if showingCached {
                            Label("Showing saved trips — you're offline.", systemImage: "icloud.slash").font(.caption).foregroundStyle(RS.Colors.warning)
                        }
                        ForEach(rides) { ride in
                            NavigationLink { TripDetailView(ride: ride, viewerId: userId) } label: { RideRow(ride: ride) }
                        }
                    }
                    .refreshable { await load() }
                }
            }
            .navigationTitle("Activity")
            .accessibilityIdentifier("rideHistoryList")
        }
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        let cached = container.cache.cachedRides(ownerId: userId)
        if rides.isEmpty && !cached.isEmpty { rides = cached }
        do {
            let fresh = try await container.rides.rideHistory()
            rides = fresh
            showingCached = false
            error = nil
            container.cache.cache(rides: fresh, ownerId: userId)
        } catch {
            self.error = AppError.from(error).errorDescription
            showingCached = !rides.isEmpty
        }
    }
}

struct RideRow: View {
    let ride: Ride

    var body: some View {
        HStack(spacing: RS.Spacing.sm) {
            Image(systemName: ride.category.symbolName).font(.title3).frame(width: 40, height: 40)
                .background(RS.Colors.primary.opacity(0.1), in: Circle()).foregroundStyle(RS.Colors.primary)
            VStack(alignment: .leading, spacing: 2) {
                Text(ride.destination.name).font(RS.Typography.headline).lineLimit(1)
                Text(Formatters.dateTime.string(from: ride.completedAt ?? ride.createdAt)).font(.caption).foregroundStyle(RS.Colors.textSecondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(ride.payableAmount.formatted).font(RS.Typography.headline)
                StatusPill(text: ride.status.displayTitle, color: ride.status == .paid ? RS.Colors.success : ride.status == .cancelled ? RS.Colors.error : RS.Colors.warning)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct TripDetailView: View {
    @Environment(DependencyContainer.self) private var container
    let ride: Ride
    let viewerId: String
    @State private var receiptURL: URL?
    @State private var showReceipt = false
    @State private var showReport = false
    @State private var error: String?

    var body: some View {
        List {
            Section {
                LabeledContent("From", value: ride.pickup.name)
                LabeledContent("To", value: ride.destination.name)
                LabeledContent("Category", value: ride.category.displayName)
                LabeledContent("Status", value: ride.status.displayTitle)
                if let completed = ride.completedAt { LabeledContent("Completed", value: Formatters.dateTime.string(from: completed)) }
                if ride.routeIsSimulated { Label("Simulated route (Demo)", systemImage: "flask").font(.caption).foregroundStyle(RS.Colors.secondary) }
            }
            if let driver = ride.driver, viewerId == ride.passengerId {
                Section("Driver") {
                    LabeledContent(driver.name, value: driver.vehicle.registrationNumber)
                    RatingStars(rating: driver.rating)
                }
            } else if viewerId != ride.passengerId {
                Section("Passenger") { Text(ride.passengerName) }
            }
            Section("Fare") {
                if ride.status == .cancelled {
                    LabeledContent("Cancellation fee", value: (ride.cancellationFee ?? .zero).formatted)
                } else {
                    FareBreakdownView(fare: ride.finalFare ?? ride.estimatedFare)
                }
                LabeledContent("Total", value: ride.payableAmount.formatted).font(RS.Typography.headline)
                LabeledContent("Paid with", value: ride.paymentMethod.displayName)
            }
            if !ride.events.isEmpty {
                Section("Timeline") {
                    ForEach(ride.events) { event in
                        HStack {
                            Text(event.status.displayTitle)
                            Spacer()
                            Text(Formatters.time.string(from: event.at)).foregroundStyle(RS.Colors.textSecondary)
                        }
                        .font(.callout)
                    }
                }
            }
            Section {
                if ride.status == .paid {
                    Button {
                        Task { await openReceipt() }
                    } label: { Label("Download PDF receipt", systemImage: "doc.richtext") }
                    .accessibilityIdentifier("downloadReceiptButton")
                }
                Button { showReport = true } label: { Label("Report an issue", systemImage: "questionmark.bubble") }
                if let error { Text(error).foregroundStyle(RS.Colors.error).font(.caption) }
            }
        }
        .navigationTitle("Trip details")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showReceipt) { if let receiptURL { ReceiptPreviewView(url: receiptURL) } }
        .sheet(isPresented: $showReport) { SupportTicketView(rideId: ride.id, initialCategory: .other) }
    }

    private func openReceipt() async {
        do {
            receiptURL = try ReceiptPDFRenderer.render(try await container.payments.receipt(rideId: ride.id))
            showReceipt = true
        } catch {
            self.error = AppError.from(error).errorDescription
        }
    }
}

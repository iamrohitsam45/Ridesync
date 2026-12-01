import MapKit
import SwiftUI
import RideSyncKit

// MARK: - Destination search

struct DestinationSearchView: View {
    @Environment(DependencyContainer.self) private var container
    let model: PassengerHomeViewModel
    let onDone: () -> Void
    @State private var query = ""
    @State private var search: PlaceSearchModel?
    @State private var resolving = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(RS.Colors.textSecondary)
                        TextField("Search destination", text: $query)
                            .focused($focused)
                            .submitLabel(.search)
                            .autocorrectionDisabled()
                            .accessibilityIdentifier("destinationSearchField")
                        if resolving || search?.isSearching == true { ProgressView() }
                    }
                }

                if let search, !search.completions.isEmpty {
                    Section("Results") {
                        ForEach(search.completions, id: \.self) { completion in
                            Button {
                                Task { await choose(completion) }
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(completion.title).foregroundStyle(RS.Colors.textPrimary)
                                    Text(completion.subtitle).font(.caption).foregroundStyle(RS.Colors.textSecondary)
                                }
                            }
                        }
                    }
                }

                if !model.recents.isEmpty && query.isEmpty {
                    Section("Recent") {
                        ForEach(model.recents) { place in row(place, icon: "clock.arrow.circlepath") }
                    }
                }

                Section("Popular in \(model.city.name)") {
                    ForEach(filteredPopular) { place in row(place, icon: "mappin.circle.fill") }
                }
            }
            .navigationTitle("Where to?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", action: onDone) } }
            .onChange(of: query) { _, newValue in search?.update(query: newValue) }
            .onAppear {
                if search == nil { search = PlaceSearchModel(city: container.configuration.city) }
                focused = true
            }
        }
    }

    private var filteredPopular: [Place] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return model.popularPlaces }
        return model.popularPlaces.filter { $0.name.lowercased().contains(q) || $0.address.lowercased().contains(q) }
    }

    private func row(_ place: Place, icon: String) -> some View {
        Button {
            onDone()
            Task { await model.selectDestination(place) }
        } label: {
            HStack(spacing: RS.Spacing.sm) {
                Image(systemName: icon).foregroundStyle(RS.Colors.primary)
                VStack(alignment: .leading) {
                    Text(place.name).foregroundStyle(RS.Colors.textPrimary)
                    Text(place.address).font(.caption).foregroundStyle(RS.Colors.textSecondary)
                }
            }
        }
        .accessibilityIdentifier("place-\(place.id)")
    }

    private func choose(_ completion: MKLocalSearchCompletion) async {
        guard let search else { return }
        resolving = true
        defer { resolving = false }
        do {
            let place = try await search.resolve(completion)
            onDone()
            await model.selectDestination(place)
        } catch {
            model.errorMessage = AppError.from(error).errorDescription
        }
    }
}

// MARK: - Live tracking

struct RideTrackingPanel: View {
    let model: PassengerHomeViewModel
    let ride: Ride
    let onChat: () -> Void
    let onSafety: () -> Void
    @State private var confirmCancel = false
    @State private var showCallInfo = false

    var body: some View {
        VStack(alignment: .leading, spacing: RS.Spacing.md) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(ride.status.displayTitle).font(RS.Typography.title).accessibilityIdentifier("rideStatusTitle")
                    Text(subtitle).font(RS.Typography.callout).foregroundStyle(RS.Colors.textSecondary)
                }
                Spacer()
                if let eta = model.driverLocation?.etaSeconds, ride.status == .driverEnRoute || ride.status == .inProgress {
                    VStack {
                        Text("\(max(1, eta / 60))").font(RS.Typography.title).contentTransition(.numericText())
                        Text("min").font(.caption)
                    }
                    .foregroundStyle(RS.Colors.primary)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Arriving in \(max(1, eta / 60)) minutes")
                }
            }

            ProgressView(value: ride.status.progress).tint(RS.Colors.primary)
                .animation(RS.Motion.gentle, value: ride.status.progress)

            if ride.status == .matching || ride.status == .requested {
                SearchingAnimation()
            } else if let driver = ride.driver {
                driverCard(driver)
                if let pin = model.otp, ride.status != .inProgress {
                    HStack {
                        VStack(alignment: .leading) {
                            Text("Ride PIN").font(.caption.weight(.semibold)).foregroundStyle(RS.Colors.textSecondary)
                            Text("Share only after checking the vehicle number").font(.caption2).foregroundStyle(RS.Colors.textSecondary)
                        }
                        Spacer()
                        Text(pin).font(RS.Typography.mono).kerning(6).accessibilityIdentifier("ridePIN")
                            .accessibilityLabel("Ride PIN \(pin.map(String.init).joined(separator: " "))")
                    }
                    .padding(RS.Spacing.sm)
                    .background(RS.Colors.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: RS.Radius.md))
                }
            }

            HStack(spacing: RS.Spacing.sm) {
                if ride.status.allowsMessaging {
                    actionButton("message.fill", "Chat", action: onChat).accessibilityIdentifier("chatButton")
                    actionButton("phone.fill", "Call") { showCallInfo = true }
                }
                ShareLink(item: model.shareTripText) {
                    VStack { Image(systemName: "square.and.arrow.up"); Text("Share").font(.caption) }.frame(maxWidth: .infinity)
                }
                actionButton("shield.lefthalf.filled", "Safety", action: onSafety)
                if ride.status != .inProgress {
                    actionButton("xmark.circle", "Cancel", tint: RS.Colors.error) { confirmCancel = true }
                        .accessibilityIdentifier("cancelRideButton")
                }
            }
        }
        .padding(RS.Spacing.md)
        .rsCardStyle(padding: 0)
        .confirmationDialog("Cancel this ride?", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("Cancel ride", role: .destructive) { Task { await model.cancelRide(reason: "Passenger cancelled") } }
            Button("Keep ride", role: .cancel) {}
        } message: {
            let fee = model.estimatedCancellationFee
            Text(fee > .zero ? "A cancellation fee of about \(fee.formatted) may apply." : "No cancellation fee applies right now.")
        }
        .alert("Call driver", isPresented: $showCallInfo) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Calls are routed through a masked number (\(ride.driver?.phoneMasked ?? "")). Number masking requires a telephony provider and is simulated in this build.")
        }
    }

    private var subtitle: String {
        switch ride.status {
        case .matching, .requested: return "Looking for a nearby \(ride.category.shortName)…"
        case .driverAssigned, .driverEnRoute: return "Meet at \(ride.pickup.name)"
        case .driverArrived: return "Your driver is waiting at the pickup point"
        case .inProgress: return "Heading to \(ride.destination.name)"
        default: return ""
        }
    }

    private func driverCard(_ driver: AssignedDriver) -> some View {
        HStack(spacing: RS.Spacing.sm) {
            Image(systemName: "person.crop.circle.fill").font(.system(size: 44)).foregroundStyle(RS.Colors.secondary)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(driver.name).font(RS.Typography.headline)
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(RS.Colors.primary).accessibilityLabel("Verified driver")
                }
                RatingStars(rating: driver.rating)
                Text(driver.vehicle.displayName).font(.caption).foregroundStyle(RS.Colors.textSecondary)
            }
            Spacer()
            Text(driver.vehicle.registrationNumber)
                .font(.system(.callout, design: .monospaced).weight(.bold))
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(RS.Colors.warning.opacity(0.2), in: RoundedRectangle(cornerRadius: 6))
                .accessibilityLabel("Vehicle number \(driver.vehicle.registrationNumber)")
        }
        .accessibilityElement(children: .contain)
    }

    private func actionButton(_ icon: String, _ title: String, tint: Color = RS.Colors.primary, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity)
            .foregroundStyle(tint)
        }
        .buttonStyle(.plain)
    }
}

struct SearchingAnimation: View {
    @State private var pulse = false
    var body: some View {
        HStack(spacing: RS.Spacing.md) {
            ZStack {
                Circle().stroke(RS.Colors.primary.opacity(0.3), lineWidth: 2).frame(width: 44, height: 44).scaleEffect(pulse ? 1.4 : 0.8).opacity(pulse ? 0 : 1)
                Image(systemName: "car.fill").foregroundStyle(RS.Colors.primary)
            }
            Text("Contacting nearby drivers").font(RS.Typography.callout)
            Spacer()
        }
        .onAppear { withAnimation(.easeOut(duration: 1.2).repeatForever(autoreverses: false)) { pulse = true } }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Payment

struct PaymentPanel: View {
    @Bindable var model: PassengerHomeViewModel
    let ride: Ride

    var body: some View {
        VStack(alignment: .leading, spacing: RS.Spacing.md) {
            Text(ride.status == .cancelled ? "Cancellation fee" : "Trip completed").font(RS.Typography.title)
            if ride.status != .cancelled, let fare = ride.finalFare ?? Optional(ride.estimatedFare) {
                FareBreakdownView(fare: fare)
            }
            HStack {
                Text("Total").font(RS.Typography.headline)
                Spacer()
                Text(ride.payableAmount.formatted).font(RS.Typography.title).accessibilityIdentifier("payableAmount")
            }
            Picker("Payment method", selection: $model.paymentMethod) {
                ForEach(PaymentMethod.allCases) { method in Label(method.displayName, systemImage: method.symbolName).tag(method) }
            }
            .pickerStyle(.menu)

            switch model.paymentOutcome {
            case .failed(let reason)?:
                Label(reason, systemImage: "xmark.octagon.fill").foregroundStyle(RS.Colors.error).font(.callout)
            case .awaitingCashConfirmation?:
                Label("Pay \(ride.payableAmount.formatted) in cash. Waiting for your driver to confirm…", systemImage: "banknote")
                    .foregroundStyle(RS.Colors.warning).font(.callout)
            default:
                EmptyView()
            }

            RSPrimaryButton(title: payTitle, systemImage: "lock.fill", isLoading: model.isBusy, tint: RS.Colors.success) {
                Task { await model.pay() }
            }
            .accessibilityIdentifier("payButton")
            Text("Sandbox payment — no real money is charged.").font(.caption2).foregroundStyle(RS.Colors.textSecondary)
        }
        .padding(RS.Spacing.md)
        .rsCardStyle(padding: 0)
    }

    private var payTitle: String {
        if case .failed? = model.paymentOutcome { return "Retry payment" }
        return model.paymentMethod == .cash ? "I'll pay cash" : "Pay \(ride.payableAmount.formatted)"
    }
}

struct FareBreakdownView: View {
    let fare: FareBreakdown

    var body: some View {
        VStack(spacing: 6) {
            line("Base fare", fare.baseFare)
            line("Distance (\(Formatters.distance(Double(fare.distanceMeters))))", fare.distanceCharge)
            line("Time (\(Formatters.duration(fare.durationSeconds)))", fare.timeCharge)
            if fare.surgeCharge > .zero { line("Demand pricing", fare.surgeCharge) }
            line("Booking fee", fare.bookingFee)
            if fare.discount > .zero { line("Promo \(fare.promoCode ?? "")", Money(minorUnits: -fare.discount.minorUnits), color: RS.Colors.success) }
            if fare.minimumFareAdjustment > .zero { line("Minimum fare adjustment", fare.minimumFareAdjustment) }
        }
        .font(RS.Typography.callout)
    }

    private func line(_ title: String, _ amount: Money, color: Color = RS.Colors.textPrimary) -> some View {
        HStack {
            Text(title).foregroundStyle(RS.Colors.textSecondary)
            Spacer()
            Text(amount.formatted).foregroundStyle(color)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Rating

struct RatingPanel: View {
    let model: PassengerHomeViewModel
    let ride: Ride
    @State private var stars = 5
    @State private var tags: Set<String> = []
    @State private var comment = ""
    @State private var receiptURL: URL?
    @State private var showReceipt = false

    private let tagOptions = ["Smooth driving", "Clean vehicle", "Polite", "On time", "Safe"]

    var body: some View {
        VStack(alignment: .leading, spacing: RS.Spacing.md) {
            HStack {
                Text("Rate \(ride.driver?.name ?? "your driver")").font(RS.Typography.title)
                Spacer()
                Button {
                    Task {
                        receiptURL = await model.receiptURL()
                        showReceipt = receiptURL != nil
                    }
                } label: { Label("Receipt", systemImage: "doc.text") }
                .accessibilityIdentifier("receiptButton")
            }
            HStack(spacing: RS.Spacing.sm) {
                ForEach(1...5, id: \.self) { value in
                    Button {
                        Haptics.selection()
                        stars = value
                    } label: {
                        Image(systemName: value <= stars ? "star.fill" : "star")
                            .font(.system(size: 32)).foregroundStyle(RS.Colors.warning)
                    }
                    .accessibilityLabel("\(value) star\(value == 1 ? "" : "s")")
                    .accessibilityIdentifier("star-\(value)")
                }
            }
            .frame(maxWidth: .infinity)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(tagOptions, id: \.self) { tag in
                        Button {
                            if tags.contains(tag) { tags.remove(tag) } else { tags.insert(tag) }
                        } label: {
                            Text(tag).font(.callout).padding(.horizontal, 12).padding(.vertical, 6)
                                .background(tags.contains(tag) ? RS.Colors.primary : RS.Colors.primary.opacity(0.1), in: Capsule())
                                .foregroundStyle(tags.contains(tag) ? .white : RS.Colors.primary)
                        }
                    }
                }
            }
            TextField("Add a comment (optional)", text: $comment, axis: .vertical).lineLimit(2...4)
                .padding(RS.Spacing.sm).background(RS.Colors.background, in: RoundedRectangle(cornerRadius: RS.Radius.sm))
            RSPrimaryButton(title: "Submit rating", isLoading: model.isBusy) {
                Task { await model.submitRating(stars: stars, tags: Array(tags), comment: String(comment.prefix(500))) }
            }
            .accessibilityIdentifier("submitRatingButton")
            Button("Skip") { model.skipRating() }.frame(maxWidth: .infinity).font(.callout)
        }
        .padding(RS.Spacing.md)
        .rsCardStyle(padding: 0)
        .sheet(isPresented: $showReceipt) {
            if let receiptURL { ReceiptPreviewView(url: receiptURL) }
        }
    }
}

struct ReceiptPreviewView: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PDFPreview(url: url)
                .navigationTitle("Receipt")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) { ShareLink(item: url) }
                }
        }
    }
}

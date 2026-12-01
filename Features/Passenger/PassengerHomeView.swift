import MapKit
import SwiftUI
import RideSyncKit

struct PassengerHomeView: View {
    @Environment(DependencyContainer.self) private var container
    @Bindable var model: PassengerHomeViewModel
    @State private var camera: MapCameraPosition = .region(.around(CityConfiguration.bengaluru.center, meters: 4_000))
    @State private var showSearch = false
    @State private var showChat = false
    @State private var showSafety = false
    @State private var showNotifications = false

    var body: some View {
        ZStack(alignment: .bottom) {
            RideMapView(camera: $camera,
                        vehicles: model.phase.isInRide ? [] : model.vehicles,
                        route: model.route?.path,
                        pickup: model.pickup,
                        destination: model.destination,
                        driver: driverAnnotation)
                .ignoresSafeArea(edges: .top)
                .animation(.linear(duration: 0.3), value: model.vehicles)
                .animation(.linear(duration: 0.3), value: model.driverLocation)

            VStack {
                topBar
                Spacer()
            }

            bottomPanel
                .padding(.horizontal, RS.Spacing.sm)
                .padding(.bottom, RS.Spacing.xs)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .animation(RS.Motion.standard, value: model.phase)
        }
        .toolbar(model.phase.isInRide ? .hidden : .visible, for: .tabBar)
        .overlay(alignment: .top) { messageBanner }
        .task { await model.start() }
        .onChange(of: model.route) { _, route in
            if let route { withAnimation(RS.Motion.gentle) { camera = .region(route.path.boundingRegion) } }
        }
        .onChange(of: model.pickup) { _, pickup in
            if let pickup, model.route == nil { withAnimation(RS.Motion.gentle) { camera = .region(.around(pickup.coordinate)) } }
        }
        .sheet(isPresented: $showSearch) {
            DestinationSearchView(model: model) { showSearch = false }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showChat) {
            if let ride = model.ride {
                ChatView(rideId: ride.id, currentUserId: model.user.id, counterpartName: ride.driver?.name ?? "Driver")
                    .presentationDetents([.medium, .large])
            }
        }
        .sheet(isPresented: $showSafety) {
            SafetyCenterView(shareText: model.shareTripText, rideId: model.ride?.id, trustedContacts: model.user.trustedContacts)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showNotifications) { NotificationsView() }
    }

    private var driverAnnotation: (location: GeoPoint, heading: Double, category: RideCategory)? {
        guard let ride = model.ride, ride.status.hasAssignedDriver, ride.status.isActive, let location = model.driverLocation else { return nil }
        return (location.coordinate, location.heading, ride.category)
    }

    private var topBar: some View {
        HStack(alignment: .top) {
            if container.isDemo { DemoModeBadge() }
            Spacer()
            VStack(spacing: RS.Spacing.xs) {
                GlassIconButton(systemImage: "bell.fill", accessibilityLabel: "Notifications") { showNotifications = true }
                GlassIconButton(systemImage: "location.fill", accessibilityLabel: "Recenter map") {
                    withAnimation(RS.Motion.gentle) {
                        camera = .region(.around(model.driverLocation?.coordinate ?? model.pickup?.coordinate ?? model.city.center))
                    }
                }
                if model.ride?.status.isActive == true {
                    GlassIconButton(systemImage: "shield.lefthalf.filled", accessibilityLabel: "Safety center") { showSafety = true }
                }
            }
        }
        .padding(.horizontal)
        .padding(.top, RS.Spacing.xs)
    }

    @ViewBuilder
    private var messageBanner: some View {
        if let error = model.errorMessage {
            ErrorBanner(message: error) { model.errorMessage = nil }
                .padding(.top, 60)
                .task { try? await Task.sleep(nanoseconds: 5_000_000_000); model.errorMessage = nil }
        } else if let info = model.infoMessage {
            Label(info, systemImage: "checkmark.circle.fill")
                .font(.callout.weight(.semibold)).padding(RS.Spacing.sm).rsFloatingGlass(cornerRadius: RS.Radius.pill)
                .padding(.top, 60)
                .task { try? await Task.sleep(nanoseconds: 3_000_000_000); model.infoMessage = nil }
        }
    }

    @ViewBuilder
    private var bottomPanel: some View {
        switch model.phase {
        case .idle:
            WhereToPanel(model: model) { showSearch = true }
        case .choosingRide:
            RideOptionsPanel(model: model)
        case .requesting:
            VStack(spacing: RS.Spacing.md) {
                ProgressView()
                Text("Confirming your booking…").font(RS.Typography.headline)
            }
            .frame(maxWidth: .infinity)
            .padding(RS.Spacing.lg)
            .rsCardStyle()
        case .active:
            if let ride = model.ride {
                RideTrackingPanel(model: model, ride: ride, onChat: { showChat = true }, onSafety: { showSafety = true })
            }
        case .payment:
            if let ride = model.ride { PaymentPanel(model: model, ride: ride) }
        case .rating:
            if let ride = model.ride { RatingPanel(model: model, ride: ride) }
        }
    }
}

// MARK: - Idle

struct WhereToPanel: View {
    let model: PassengerHomeViewModel
    let onSearch: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: RS.Spacing.md) {
            Text("Hi \(model.user.firstName) 👋").font(RS.Typography.title)
            Button(action: onSearch) {
                HStack {
                    Image(systemName: "magnifyingglass")
                    Text("Where to?").font(RS.Typography.headline)
                    Spacer()
                    Image(systemName: "clock").foregroundStyle(RS.Colors.textSecondary)
                }
                .foregroundStyle(RS.Colors.textPrimary)
                .padding(RS.Spacing.md)
                .background(RS.Colors.background, in: RoundedRectangle(cornerRadius: RS.Radius.md))
            }
            .accessibilityIdentifier("whereToButton")

            if let pickup = model.pickup {
                Label {
                    Text("Pickup: \(pickup.name)").lineLimit(1)
                } icon: {
                    Image(systemName: "circle.fill").foregroundStyle(RS.Colors.success).font(.caption2)
                }
                .font(RS.Typography.caption).foregroundStyle(RS.Colors.textSecondary)
            } else {
                SkeletonView(height: 14).frame(width: 200)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: RS.Spacing.xs) {
                    ForEach(model.savedPlaces) { saved in
                        quickChip(saved.kind == .home ? "house.fill" : saved.kind == .work ? "briefcase.fill" : "star.fill",
                                  saved.kind == .other ? saved.place.name : saved.kind.rawValue.capitalized, saved.place)
                    }
                    ForEach(model.recents.prefix(3)) { place in
                        quickChip("clock.arrow.circlepath", place.name, place)
                    }
                }
            }
        }
        .padding(RS.Spacing.md)
        .rsCardStyle(padding: 0)
    }

    private func quickChip(_ icon: String, _ title: String, _ place: Place) -> some View {
        Button {
            Haptics.selection()
            Task { await model.selectDestination(place) }
        } label: {
            Label(title, systemImage: icon).lineLimit(1).font(.callout.weight(.medium))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(RS.Colors.primary.opacity(0.1), in: Capsule())
        }
        .accessibilityLabel("Go to \(title)")
    }
}

// MARK: - Ride options

struct RideOptionsPanel: View {
    @Bindable var model: PassengerHomeViewModel
    @State private var showPromo = false

    var body: some View {
        VStack(alignment: .leading, spacing: RS.Spacing.sm) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.destination?.name ?? "").font(RS.Typography.headline).lineLimit(1)
                    if let route = model.route {
                        HStack(spacing: 6) {
                            Text("\(Formatters.distance(Double(route.distanceMeters))) · \(Formatters.duration(route.durationSeconds))")
                            if route.isSimulated { StatusPill(text: "Simulated route", color: RS.Colors.secondary) }
                        }
                        .font(RS.Typography.caption).foregroundStyle(RS.Colors.textSecondary)
                    }
                }
                Spacer()
                Button { model.clearDestination() } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
                    .foregroundStyle(RS.Colors.textSecondary).accessibilityLabel("Change destination")
            }

            if model.isLoadingQuote && model.quote == nil {
                ForEach(0..<3, id: \.self) { _ in SkeletonView(height: 56, cornerRadius: RS.Radius.md) }
            } else if let quote = model.quote {
                ScrollView {
                    VStack(spacing: RS.Spacing.xs) {
                        ForEach(quote.estimates, id: \.category) { fare in
                            categoryRow(fare)
                        }
                    }
                }
                .frame(maxHeight: 260)
            }

            HStack {
                Menu {
                    ForEach(PaymentMethod.allCases) { method in
                        Button { model.paymentMethod = method } label: { Label(method.displayName, systemImage: method.symbolName) }
                    }
                } label: {
                    Label(model.paymentMethod.displayName, systemImage: model.paymentMethod.symbolName).font(.callout.weight(.medium))
                }
                .accessibilityIdentifier("paymentMethodMenu")
                Spacer()
                Button(model.quote?.promoCode.map { "Promo: \($0)" } ?? "Add promo") { showPromo = true }.font(.callout.weight(.medium))
            }
            .padding(.vertical, 4)

            RSPrimaryButton(title: bookTitle, isLoading: model.isBusy, isEnabled: model.selectedFare != nil) {
                Task { await model.requestRide() }
            }
            .accessibilityIdentifier("bookRideButton")
        }
        .padding(RS.Spacing.md)
        .rsCardStyle(padding: 0)
        .alert("Promo code", isPresented: $showPromo) {
            TextField("e.g. WELCOME50", text: $model.promoInput).textInputAutocapitalization(.characters)
            Button("Apply") { Task { await model.applyPromo() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Demo codes: WELCOME50, SAVE20, RIDESYNC10")
        }
    }

    private var bookTitle: String {
        guard let fare = model.selectedFare else { return "Choose a ride" }
        return "Book \(fare.category.shortName) · \(fare.total.formatted)"
    }

    private func categoryRow(_ fare: FareBreakdown) -> some View {
        let selected = model.selectedCategory == fare.category
        return Button {
            Haptics.selection()
            model.selectedCategory = fare.category
        } label: {
            HStack(spacing: RS.Spacing.sm) {
                Image(systemName: fare.category.symbolName).font(.title2).frame(width: 44).foregroundStyle(selected ? RS.Colors.primary : RS.Colors.textPrimary)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(fare.category.displayName).font(RS.Typography.headline)
                        Image(systemName: "person.fill").font(.caption2)
                        Text("\(fare.category.seats)").font(.caption)
                    }
                    if fare.surgeBasisPoints > 10_000 {
                        Text(String(format: "%.1fx demand pricing", Double(fare.surgeBasisPoints) / 10_000)).font(.caption).foregroundStyle(RS.Colors.warning)
                    } else {
                        Text("\(nearbyCount(fare.category)) nearby").font(.caption).foregroundStyle(RS.Colors.textSecondary)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(fare.total.formatted).font(RS.Typography.headline)
                    if fare.discount > .zero {
                        Text("-\(fare.discount.roundedToMajorUnit().formatted)").font(.caption).foregroundStyle(RS.Colors.success)
                    }
                }
            }
            .foregroundStyle(RS.Colors.textPrimary)
            .padding(RS.Spacing.sm)
            .background(selected ? RS.Colors.primary.opacity(0.1) : Color.clear, in: RoundedRectangle(cornerRadius: RS.Radius.md))
            .overlay(RoundedRectangle(cornerRadius: RS.Radius.md).strokeBorder(selected ? RS.Colors.primary : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("category-\(fare.category.rawValue)")
        .accessibilityLabel("\(fare.category.displayName), \(fare.total.formatted)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func nearbyCount(_ category: RideCategory) -> Int {
        model.vehicles.filter { $0.category == category }.count
    }
}

import MapKit
import SwiftUI
import RideSyncKit

struct DriverTabView: View {
    @Environment(DependencyContainer.self) private var container
    let user: UserProfile
    @State private var model: DriverHomeViewModel?

    var body: some View {
        TabView {
            Group {
                if let model { DriverHomeView(model: model) } else { ProgressView() }
            }
            .tabItem { Label("Home", systemImage: "steeringwheel") }

            DriverTripsView()
                .tabItem { Label("Trips", systemImage: "list.bullet.rectangle") }

            EarningsView()
                .tabItem { Label("Earnings", systemImage: "chart.bar.fill") }

            ProfileView(user: user)
                .tabItem { Label("Profile", systemImage: "person.crop.circle") }
        }
        .onAppear { if model == nil { model = DriverHomeViewModel(user: user, container: container) } }
    }
}

struct DriverHomeView: View {
    @Environment(DependencyContainer.self) private var container
    @Bindable var model: DriverHomeViewModel
    @State private var camera: MapCameraPosition = .region(.around(CityConfiguration.bengaluru.center, meters: 3_000))
    @State private var showChat = false
    @State private var showOnboarding = false

    var body: some View {
        ZStack(alignment: .bottom) {
            RideMapView(camera: $camera,
                        route: model.displayRoute?.path,
                        pickup: model.activeRide?.pickup ?? model.offer.map { Place(name: $0.pickupName, address: "", coordinate: $0.pickupCoordinate) },
                        destination: model.activeRide?.destination,
                        driver: (model.mapLocation, model.ownLocation?.heading ?? 0, model.profile?.vehicle?.category ?? .mini),
                        showsUserLocation: !model.isDemo)
                .ignoresSafeArea(edges: .top)
                .animation(.linear(duration: 0.3), value: model.ownLocation)

            VStack {
                HStack {
                    if container.isDemo { DemoModeBadge() }
                    Spacer()
                    GlassIconButton(systemImage: "location.fill", accessibilityLabel: "Recenter") {
                        withAnimation { camera = .region(.around(model.mapLocation, meters: 2_000)) }
                    }
                }
                .padding(.horizontal)
                Spacer()
            }

            panel
                .padding(.horizontal, RS.Spacing.sm)
                .padding(.bottom, RS.Spacing.xs)
                .animation(RS.Motion.standard, value: model.phase)
        }
        .overlay(alignment: .top) {
            if let error = model.errorMessage {
                ErrorBanner(message: error) { model.errorMessage = nil }.padding(.top, 60)
                    .task { try? await Task.sleep(nanoseconds: 5_000_000_000); model.errorMessage = nil }
            }
        }
        .task { await model.start() }
        .onChange(of: model.displayRoute) { _, route in
            if let route { withAnimation(RS.Motion.gentle) { camera = .region(route.path.boundingRegion) } }
        }
        .fullScreenCover(isPresented: $showOnboarding) {
            NavigationStack { DriverOnboardingView(model: model) { showOnboarding = false } }
        }
        .sheet(isPresented: $showChat) {
            if let ride = model.activeRide {
                ChatView(rideId: ride.id, currentUserId: model.user.id, counterpartName: ride.passengerName).presentationDetents([.medium, .large])
            }
        }
        .alert("Allow background location?", isPresented: $model.showBackgroundLocationExplainer) {
            Button("Allow") { Task { await model.allowBackgroundAndStart() } }
            Button("Not now") { Task { await model.startTrip() } }
        } message: {
            Text("During the trip, RideSync shares your location in the background so your passenger can track the ride even if you switch to a navigation app. Tracking stops when the trip ends or you go offline.")
        }
    }

    @ViewBuilder
    private var panel: some View {
        switch model.phase {
        case .needsOnboarding:
            onboardingPrompt(title: "Finish driver registration", message: "Add your details, vehicle and documents to start driving.")
        case .awaitingVerification(let status):
            onboardingPrompt(title: status == .rejected ? "Verification rejected" : "Verification in progress",
                             message: status == .rejected ? "Please update your documents." : "We're reviewing your documents. You'll be notified once verified.")
        case .offline, .online:
            availabilityPanel
        case .offer(let offer):
            IncomingRequestSheet(offer: offer, isBusy: model.isBusy, onAccept: { Task { await model.accept() } }, onReject: { Task { await model.reject() } })
        case .trip(let ride):
            DriverTripPanel(model: model, ride: ride, onChat: { showChat = true })
        }
    }

    private func onboardingPrompt(title: String, message: String) -> some View {
        VStack(alignment: .leading, spacing: RS.Spacing.sm) {
            Text(title).font(RS.Typography.title)
            Text(message).foregroundStyle(RS.Colors.textSecondary)
            RSPrimaryButton(title: "Continue", systemImage: "arrow.right") { showOnboarding = true }
                .accessibilityIdentifier("driverOnboardingButton")
        }
        .padding(RS.Spacing.md)
        .rsCardStyle(padding: 0)
    }

    private var availabilityPanel: some View {
        VStack(spacing: RS.Spacing.md) {
            HStack {
                VStack(alignment: .leading) {
                    Text(model.isOnline ? "You're online" : "You're offline").font(RS.Typography.title)
                    Text(model.isOnline ? "Looking for nearby requests…" : "Go online to start receiving requests.")
                        .font(.callout).foregroundStyle(RS.Colors.textSecondary)
                }
                Spacer()
                Circle().fill(model.isOnline ? RS.Colors.success : RS.Colors.textSecondary).frame(width: 14, height: 14)
            }
            if let vehicle = model.profile?.vehicle {
                HStack {
                    Image(systemName: vehicle.category.symbolName)
                    Text("\(vehicle.displayName) · \(vehicle.registrationNumber)").font(.callout)
                    Spacer()
                    StatusPill(text: "Verified", color: RS.Colors.success, systemImage: "checkmark.seal.fill")
                }
            }
            RSPrimaryButton(title: model.isOnline ? "Go offline" : "Go online", systemImage: "power",
                            isLoading: model.isBusy, tint: model.isOnline ? RS.Colors.error : RS.Colors.success) {
                Task { await model.toggleOnline() }
            }
            .accessibilityIdentifier("onlineToggle")
        }
        .padding(RS.Spacing.md)
        .rsCardStyle(padding: 0)
    }
}

struct IncomingRequestSheet: View {
    let offer: RideOffer
    let isBusy: Bool
    let onAccept: () -> Void
    let onReject: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: RS.Spacing.md) {
            HStack {
                Text("New \(offer.category.shortName) request").font(RS.Typography.title)
                Spacer()
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let remaining = max(0, Int(offer.expiresAt.timeIntervalSince(context.date).rounded()))
                    ZStack {
                        Circle().stroke(RS.Colors.separator, lineWidth: 4)
                        Circle().trim(from: 0, to: CGFloat(min(remaining, 30)) / 30)
                            .stroke(remaining < 5 ? RS.Colors.error : RS.Colors.primary, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text("\(remaining)").font(.callout.monospacedDigit().weight(.bold))
                    }
                    .frame(width: 44, height: 44)
                    .accessibilityLabel("\(remaining) seconds to respond")
                }
            }
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Label(offer.pickupName, systemImage: "figure.wave").lineLimit(1)
                    Label(offer.destinationName, systemImage: "flag.checkered").lineLimit(1)
                }
                .font(.callout)
                Spacer()
                VStack(alignment: .trailing) {
                    Text(offer.estimatedFare.formatted).font(RS.Typography.title).foregroundStyle(RS.Colors.success)
                    Text("\(Formatters.distance(Double(offer.tripDistanceMeters))) trip").font(.caption).foregroundStyle(RS.Colors.textSecondary)
                }
            }
            Text("\(offer.passengerFirstName) · \(Formatters.distance(Double(offer.distanceToPickupMeters))) away · ~\(max(1, offer.etaSeconds / 60)) min to pickup")
                .font(.caption).foregroundStyle(RS.Colors.textSecondary)
            HStack(spacing: RS.Spacing.sm) {
                RSSecondaryButton(title: "Decline", tint: RS.Colors.error, action: onReject).accessibilityIdentifier("declineOfferButton")
                RSPrimaryButton(title: "Accept", isLoading: isBusy, tint: RS.Colors.success, action: onAccept).accessibilityIdentifier("acceptOfferButton")
            }
        }
        .padding(RS.Spacing.md)
        .rsCardStyle(padding: 0)
        .accessibilityElement(children: .contain)
    }
}

struct DriverTripPanel: View {
    @Bindable var model: DriverHomeViewModel
    let ride: Ride
    let onChat: () -> Void
    @State private var confirmCancel = false

    var body: some View {
        VStack(alignment: .leading, spacing: RS.Spacing.md) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(RS.Typography.title).accessibilityIdentifier("driverTripTitle")
                    Text(ride.passengerName).font(.callout).foregroundStyle(RS.Colors.textSecondary)
                }
                Spacer()
                if ride.status.allowsMessaging {
                    Button(action: onChat) { Image(systemName: "message.fill").font(.title3) }.accessibilityLabel("Chat with passenger")
                }
                if ride.status.isActive {
                    Button { model.openNavigation() } label: { Image(systemName: "arrow.triangle.turn.up.right.diamond.fill").font(.title3) }
                        .accessibilityLabel("Navigate in Maps")
                }
            }

            Label(ride.status == .inProgress ? ride.destination.name : ride.pickup.name,
                  systemImage: ride.status == .inProgress ? "flag.checkered" : "figure.wave")
                .font(.callout).lineLimit(2)

            switch ride.status {
            case .driverAssigned:
                RSPrimaryButton(title: "Start navigation to pickup", systemImage: "location.north.line.fill", isLoading: model.isBusy) {
                    Task { await model.beginPickup() }
                }
                .accessibilityIdentifier("beginPickupButton")
            case .driverEnRoute:
                RSPrimaryButton(title: "I've arrived", systemImage: "mappin.and.ellipse", isLoading: model.isBusy) { Task { await model.confirmArrival() } }
                    .accessibilityIdentifier("arrivedButton")
            case .driverArrived:
                pinEntry
            case .inProgress:
                RSPrimaryButton(title: "Complete trip", systemImage: "checkmark.circle.fill", isLoading: model.isBusy, tint: RS.Colors.success) {
                    Task { await model.completeTrip() }
                }
                .accessibilityIdentifier("completeTripButton")
            case .completed, .paymentPending:
                VStack(alignment: .leading, spacing: RS.Spacing.xs) {
                    Text("Collect \(ride.payableAmount.formatted)").font(RS.Typography.headline)
                    Text(ride.paymentMethod == .cash ? "Collect cash from the passenger." : "Waiting for \(ride.paymentMethod.displayName) payment…")
                        .font(.callout).foregroundStyle(RS.Colors.textSecondary)
                    if ride.paymentMethod == .cash {
                        RSPrimaryButton(title: "Cash collected", systemImage: "banknote", isLoading: model.isBusy, tint: RS.Colors.success) {
                            Task { await model.confirmCash() }
                        }
                        .accessibilityIdentifier("cashCollectedButton")
                    } else {
                        ProgressView()
                    }
                }
            case .paid:
                VStack(alignment: .leading) {
                    Label("Payment received", systemImage: "checkmark.seal.fill").foregroundStyle(RS.Colors.success).font(RS.Typography.headline)
                    RSSecondaryButton(title: "Done") { model.dismissFinishedRide() }
                }
            default:
                EmptyView()
            }

            if [.driverAssigned, .driverEnRoute, .driverArrived].contains(ride.status) {
                Button("Cancel trip", role: .destructive) { confirmCancel = true }.font(.callout)
            }
        }
        .padding(RS.Spacing.md)
        .rsCardStyle(padding: 0)
        .confirmationDialog("Cancel this trip?", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("Cancel trip", role: .destructive) { Task { await model.cancelTrip() } }
        } message: {
            Text("Frequent cancellations can affect your account standing.")
        }
    }

    private var title: String {
        switch ride.status {
        case .driverAssigned: return "Trip accepted"
        case .driverEnRoute: return "Heading to pickup"
        case .driverArrived: return "Verify ride PIN"
        case .inProgress: return "On trip"
        case .completed, .paymentPending: return "Trip completed"
        case .paid: return "All done"
        default: return ride.status.displayTitle
        }
    }

    private var pinEntry: some View {
        VStack(alignment: .leading, spacing: RS.Spacing.sm) {
            if model.pinVerified {
                Label("PIN verified", systemImage: "checkmark.shield.fill").foregroundStyle(RS.Colors.success)
                RSPrimaryButton(title: "Start trip", systemImage: "play.fill", isLoading: model.isBusy, tint: RS.Colors.success) {
                    Task { await model.requestStartTrip() }
                }
                .accessibilityIdentifier("startTripButton")
            } else {
                HStack {
                    TextField("4-digit PIN", text: $model.pinInput)
                        .keyboardType(.numberPad)
                        .font(RS.Typography.mono)
                        .multilineTextAlignment(.center)
                        .padding(RS.Spacing.sm)
                        .background(RS.Colors.background, in: RoundedRectangle(cornerRadius: RS.Radius.md))
                        .accessibilityIdentifier("pinField")
                        .onChange(of: model.pinInput) { _, value in model.pinInput = String(value.filter(\.isNumber).prefix(4)) }
                    RSPrimaryButton(title: "Verify", isLoading: model.isBusy) { Task { await model.verifyPIN() } }
                        .frame(width: 110)
                        .accessibilityIdentifier("verifyPinButton")
                }
                if model.isDemo {
                    DemoPINHint(rideId: ride.id)
                }
            }
            if let feedback = model.pinFeedback {
                Text(feedback).font(.caption).foregroundStyle(model.pinVerified ? RS.Colors.success : RS.Colors.error)
            }
        }
    }
}

/// Demo only: shows the simulated passenger's PIN so the flow can be completed on one device.
private struct DemoPINHint: View {
    @Environment(DependencyContainer.self) private var container
    let rideId: String
    @State private var pin: String?

    var body: some View {
        Text(pin.map { "Demo: the simulated passenger's PIN is \($0)" } ?? "")
            .font(.caption).foregroundStyle(RS.Colors.warning)
            .accessibilityIdentifier("demoPinHint")
            .task {
                pin = await container.demoBackend?.world.sim[rideId]?.otp.code
            }
    }
}

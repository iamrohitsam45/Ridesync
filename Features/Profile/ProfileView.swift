import SwiftUI
import RideSyncKit

struct ProfileView: View {
    @Environment(DependencyContainer.self) private var container
    @Environment(SessionStore.self) private var session
    let user: UserProfile
    @State private var confirmDelete = false
    @State private var deleteError: String?
    @State private var isDeleting = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: RS.Spacing.md) {
                        Text(String(user.fullName.prefix(1)))
                            .font(RS.Typography.title).foregroundStyle(.white)
                            .frame(width: 60, height: 60).background(RS.Colors.primary.gradient, in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(user.fullName).font(RS.Typography.headline)
                            Text(user.email).font(.caption).foregroundStyle(RS.Colors.textSecondary)
                            HStack {
                                RatingStars(rating: user.rating)
                                StatusPill(text: user.role.rawValue.capitalized)
                            }
                        }
                    }
                }

                if user.role == .passenger {
                    Section("Places") {
                        NavigationLink { SavedPlacesView() } label: { Label("Saved places", systemImage: "star.fill") }
                    }
                }

                Section("Safety") {
                    NavigationLink { TrustedContactsView(user: user) } label: { Label("Trusted contacts", systemImage: "person.2.fill") }
                }

                Section("Settings") {
                    NavigationLink { SettingsView() } label: { Label("App settings", systemImage: "gearshape.fill") }
                    NavigationLink { HelpSupportView() } label: { Label("Help & support", systemImage: "questionmark.circle.fill") }
                }

                if container.isDemo {
                    Section("Demo") {
                        NavigationLink { SimulationPanelView() } label: { Label("Developer simulation panel", systemImage: "slider.horizontal.3") }
                            .accessibilityIdentifier("simulationPanelLink")
                        Button {
                            Task { try? await container.auth.signInDemo(role: user.role == .passenger ? .driver : .passenger) }
                        } label: {
                            Label("Switch to \(user.role == .passenger ? "driver" : "passenger") demo account", systemImage: "arrow.left.arrow.right")
                        }
                        .accessibilityIdentifier("switchRoleButton")
                    }
                }

                Section("Account") {
                    Button { Task { await session.signOut() } } label: { Label("Log out", systemImage: "rectangle.portrait.and.arrow.right") }
                        .accessibilityIdentifier("logoutButton")
                    Button(role: .destructive) { confirmDelete = true } label: {
                        Label(isDeleting ? "Deleting…" : "Delete account", systemImage: "trash")
                    }
                    if let deleteError { Text(deleteError).font(.caption).foregroundStyle(RS.Colors.error) }
                }

                Section {
                    Text("RideSync \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") · \(container.configuration.environment.displayName)")
                        .font(.caption).foregroundStyle(RS.Colors.textSecondary)
                }
            }
            .navigationTitle("Profile")
            .confirmationDialog("Delete your account?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete permanently", role: .destructive) { Task { await deleteAccount() } }
            } message: {
                Text("Your profile, saved places and notifications are deleted. Ride and payment records are kept in anonymised form for legal retention.")
            }
        }
    }

    private func deleteAccount() async {
        isDeleting = true
        defer { isDeleting = false }
        do {
            try await container.auth.deleteAccount()
            container.cache.clearAll()
        } catch {
            deleteError = AppError.from(error).errorDescription
        }
    }
}

struct SavedPlacesView: View {
    @Environment(DependencyContainer.self) private var container
    @State private var places: [SavedPlace] = []
    @State private var error: String?

    var body: some View {
        List {
            ForEach(places) { saved in
                Label {
                    VStack(alignment: .leading) {
                        Text(saved.kind == .other ? saved.place.name : saved.kind.rawValue.capitalized).font(.callout.weight(.semibold))
                        Text(saved.place.name + " · " + saved.place.address).font(.caption).foregroundStyle(RS.Colors.textSecondary)
                    }
                } icon: {
                    Image(systemName: saved.kind == .home ? "house.fill" : saved.kind == .work ? "briefcase.fill" : "star.fill")
                }
            }
            .onDelete { offsets in
                let ids = offsets.map { places[$0].id }
                Task {
                    for id in ids { try? await container.accountData.removeSavedPlace(id: id) }
                    await load()
                }
            }
            Section("Set from popular places") {
                ForEach(container.configuration.city.popularPlaces.prefix(6)) { place in
                    Menu {
                        Button("Set as Home") { Task { await save(.home, place) } }
                        Button("Set as Work") { Task { await save(.work, place) } }
                        Button("Add to favourites") { Task { await save(.other, place) } }
                    } label: { Text(place.name) }
                }
            }
            if let error { Text(error).foregroundStyle(RS.Colors.error) }
        }
        .navigationTitle("Saved places")
        .task { await load() }
    }

    private func load() async {
        do { places = try await container.accountData.savedPlaces() } catch { self.error = AppError.from(error).errorDescription }
    }

    private func save(_ kind: SavedPlaceKind, _ place: Place) async {
        do {
            try await container.accountData.save(place: SavedPlace(kind: kind, place: place))
            await load()
        } catch { self.error = AppError.from(error).errorDescription }
    }
}

struct TrustedContactsView: View {
    @Environment(DependencyContainer.self) private var container
    let user: UserProfile
    @State private var contacts: [TrustedContact] = []
    @State private var name = ""
    @State private var phone = ""
    @State private var error: String?

    var body: some View {
        List {
            Section {
                ForEach(contacts) { contact in
                    VStack(alignment: .leading) {
                        Text(contact.name)
                        Text(Validator.maskedPhone(contact.phone)).font(.caption).foregroundStyle(RS.Colors.textSecondary)
                    }
                }
                .onDelete { contacts.remove(atOffsets: $0); Task { await persist() } }
            } footer: {
                Text("Trusted contacts can receive your trip details from the Safety center. Up to 5.")
            }
            Section("Add contact") {
                TextField("Name", text: $name)
                TextField("Mobile number", text: $phone).keyboardType(.phonePad)
                Button("Add") { Task { await add() } }.disabled(name.isEmpty || phone.isEmpty || contacts.count >= 5)
                if let error { Text(error).foregroundStyle(RS.Colors.error).font(.caption) }
            }
        }
        .navigationTitle("Trusted contacts")
        .onAppear { contacts = user.trustedContacts }
    }

    private func add() async {
        do {
            let normalized = try Validator.normalizedIndianPhone(phone)
            contacts.append(TrustedContact(name: name.trimmingCharacters(in: .whitespaces), phone: normalized))
            name = ""
            phone = ""
            await persist()
        } catch {
            self.error = AppError.from(error).errorDescription
        }
    }

    private func persist() async {
        do { try await container.auth.updateTrustedContacts(contacts); error = nil } catch { self.error = AppError.from(error).errorDescription }
    }
}

struct SettingsView: View {
    @Environment(DependencyContainer.self) private var container
    @State private var lockEnabled = false

    var body: some View {
        List {
            Section("Security") {
                Toggle("\(container.appLock.biometryName) app lock", isOn: Binding(
                    get: { container.appLock.isEnabled },
                    set: { newValue in
                        if newValue { Task { _ = await container.appLock.enable() } } else { container.appLock.isEnabled = false }
                    }))
                    .disabled(!container.appLock.isAvailable)
                if !container.appLock.isAvailable {
                    Text("Set up Face ID or a passcode on this device to use app lock.").font(.caption).foregroundStyle(RS.Colors.textSecondary)
                }
            }
            Section("Location") {
                LabeledContent("Permission", value: permissionText)
                LabeledContent("Precision", value: container.location.isPreciseLocation ? "Precise" : "Approximate")
                if container.location.isDenied {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
            }
            Section("Notifications") {
                Button("Enable ride notifications") { Task { await container.notifications.requestAuthorization() } }
            }
            Section("Privacy") {
                Text("Analytics never include precise location, messages or personal identifiers.").font(.caption)
                Button("Clear cached data on this device", role: .destructive) { container.cache.clearAll() }
            }
        }
        .navigationTitle("Settings")
    }

    private var permissionText: String {
        switch container.location.authorization {
        case .authorizedAlways: return "Always (driver trips)"
        case .authorizedWhenInUse: return "While using the app"
        case .denied, .restricted: return "Denied"
        default: return "Not determined"
        }
    }
}

struct HelpSupportView: View {
    @Environment(DependencyContainer.self) private var container
    @State private var question = ""
    @State private var answer: String?
    @State private var asking = false
    @State private var showTicket = false

    var body: some View {
        List {
            Section {
                TextField("Ask a question", text: $question, axis: .vertical)
                Button {
                    Task { await ask() }
                } label: {
                    HStack { Text("Ask assistant"); if asking { ProgressView() } }
                }
                .disabled(question.trimmingCharacters(in: .whitespaces).count < 3 || asking)
                if let answer { Text(answer).font(.callout) }
            } header: {
                Text("Support assistant")
            } footer: {
                Text(container.assistant.isAIBacked
                     ? "Answers may be AI-generated. Only your question is sent — never your location, messages or payment details."
                     : "Offline FAQ assistant (no AI provider configured).")
            }
            Section("Common topics") {
                ForEach(["How do cancellation fees work?", "What is the ride PIN?", "How do refunds work?", "I lost an item"], id: \.self) { topic in
                    Button(topic) { question = topic; Task { await ask() } }
                }
            }
            Section {
                Button { showTicket = true } label: { Label("Contact support", systemImage: "envelope") }
            }
        }
        .navigationTitle("Help & support")
        .sheet(isPresented: $showTicket) { SupportTicketView(rideId: nil, initialCategory: .other) }
    }

    private func ask() async {
        asking = true
        defer { asking = false }
        answer = (try? await container.assistant.answer(question)) ?? "The assistant is unavailable right now. Please raise a ticket."
    }
}

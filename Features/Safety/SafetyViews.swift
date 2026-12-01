import SwiftUI
import RideSyncKit

/// Safety center. Emergency features here are SIMULATED and clearly labelled — RideSync does not contact
/// emergency services. The 112 button simply opens the phone dialer for the user to place the call.
struct SafetyCenterView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let shareText: String
    let rideId: String?
    let trustedContacts: [TrustedContact]
    @State private var showReport = false
    @State private var alertSentSimulated = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        if let url = URL(string: "tel://112") { openURL(url) }
                    } label: {
                        Label("Call 112 (India emergency number)", systemImage: "phone.arrow.up.right.fill")
                            .font(RS.Typography.headline).foregroundStyle(RS.Colors.error)
                    }
                    .accessibilityHint("Opens the phone dialer. RideSync does not place the call for you.")
                } footer: {
                    Text("Opens your phone's dialer. RideSync itself does not contact emergency services.")
                }

                Section("Share your trip") {
                    ShareLink(item: shareText) { Label("Share trip details", systemImage: "square.and.arrow.up") }
                    if trustedContacts.isEmpty {
                        Text("Add trusted contacts in Profile → Safety to alert them quickly.").font(.caption).foregroundStyle(RS.Colors.textSecondary)
                    } else {
                        Button {
                            Haptics.notify(.warning)
                            alertSentSimulated = true
                        } label: {
                            Label("Alert \(trustedContacts.count) trusted contact\(trustedContacts.count == 1 ? "" : "s")", systemImage: "person.2.wave.2.fill")
                        }
                    }
                }

                Section("Verification") {
                    Label("Always match the vehicle number before sharing your PIN.", systemImage: "checkmark.shield")
                    Label("Drivers on RideSync are document-verified.", systemImage: "person.badge.shield.checkmark")
                    Label("Your exact location is only shared with your assigned driver during the trip.", systemImage: "location.slash")
                }
                .font(.callout)

                Section {
                    Button { showReport = true } label: { Label("Report unsafe behaviour", systemImage: "exclamationmark.bubble") }
                }
            }
            .navigationTitle("Safety")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .alert("Simulated alert", isPresented: $alertSentSimulated) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("In this build, alerts to trusted contacts are simulated. Use “Share trip details” to send a real message yourself.")
            }
            .sheet(isPresented: $showReport) { SupportTicketView(rideId: rideId, initialCategory: .safety) }
        }
    }
}

struct SupportTicketView: View {
    @Environment(DependencyContainer.self) private var container
    @Environment(\.dismiss) private var dismiss
    let rideId: String?
    @State var initialCategory: SupportTicketDraft.Category
    @State private var message = ""
    @State private var isSending = false
    @State private var result: String?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Picker("Category", selection: $initialCategory) {
                    ForEach(SupportTicketDraft.Category.allCases) { Text($0.title).tag($0) }
                }
                Section("Describe what happened") {
                    TextField("At least 10 characters", text: $message, axis: .vertical).lineLimit(4...10)
                }
                if let error { Text(error).foregroundStyle(RS.Colors.error) }
                if let result { Label("Ticket \(result) created. Our team will follow up.", systemImage: "checkmark.circle.fill").foregroundStyle(RS.Colors.success) }
            }
            .navigationTitle("Report an issue")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Submit") { Task { await submit() } }.disabled(isSending || result != nil)
                }
            }
        }
    }

    private func submit() async {
        isSending = true
        defer { isSending = false }
        do {
            result = try await container.accountData.createSupportTicket(SupportTicketDraft(rideId: rideId, category: initialCategory, message: message))
            error = nil
        } catch {
            self.error = AppError.from(error).errorDescription
        }
    }
}

struct NotificationsView: View {
    @Environment(DependencyContainer.self) private var container
    @Environment(\.dismiss) private var dismiss
    @State private var items: [AppNotification] = []
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Group {
                if !loaded {
                    List(0..<4, id: \.self) { _ in SkeletonView(height: 40) }
                } else if items.isEmpty {
                    EmptyStateView(systemImage: "bell.slash", title: "No notifications", message: "Ride updates will appear here.")
                } else {
                    List(items) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                if !item.isRead { Circle().fill(RS.Colors.primary).frame(width: 8, height: 8) }
                                Text(item.title).font(RS.Typography.headline)
                            }
                            Text(item.body).font(.callout).foregroundStyle(RS.Colors.textSecondary)
                            Text(Formatters.dateTime.string(from: item.createdAt)).font(.caption2).foregroundStyle(RS.Colors.textSecondary)
                        }
                        .onAppear { if !item.isRead { Task { try? await container.accountData.markNotificationRead(id: item.id) } } }
                    }
                }
            }
            .navigationTitle("Notifications")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .task {
            for await list in container.accountData.notifications() {
                items = list
                loaded = true
            }
        }
    }
}

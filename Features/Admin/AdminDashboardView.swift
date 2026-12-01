import SwiftUI
import RideSyncKit

/// Basic administrator dashboard. Privileged operations (driver verification, refunds) are executed by
/// role-checked Cloud Functions (`verifyDriver`, `processRefund`); the admin role can only be granted with
/// service credentials via scripts/grant-admin.ts — never from the app.
struct AdminDashboardView: View {
    @Environment(SessionStore.self) private var session
    let user: UserProfile

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label("Signed in as administrator", systemImage: "person.badge.key.fill")
                    Text(user.email).font(.caption).foregroundStyle(RS.Colors.textSecondary)
                }
                Section("Operations (server-side)") {
                    Label("Verify drivers — callable `verifyDriver`", systemImage: "checkmark.seal")
                    Label("Refund payments — callable `processRefund`", systemImage: "arrow.uturn.backward.circle")
                    Label("Review support tickets — Firestore `supportTickets`", systemImage: "tray.full")
                    Label("Audit trail — Firestore `auditLogs`", systemImage: "list.bullet.rectangle")
                }
                .font(.callout)
                Section {
                    Text("A full admin console is planned as a web dashboard; see docs/ARCHITECTURE.md.").font(.caption)
                }
                Section { Button("Log out") { Task { await session.signOut() } } }
            }
            .navigationTitle("Admin")
        }
    }
}

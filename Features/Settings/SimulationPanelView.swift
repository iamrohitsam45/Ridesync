import SwiftUI
import RideSyncKit

/// Developer simulation panel (Demo mode only): control matching, GPS, network and payment behaviour.
struct SimulationPanelView: View {
    @Environment(DependencyContainer.self) private var container
    @State private var settings = SimulationSettings()
    @State private var loaded = false
    @State private var confirmReset = false

    var body: some View {
        Form {
            Section {
                Label("Everything here only affects the local simulated backend.", systemImage: "flask.fill").foregroundStyle(RS.Colors.warning)
            }
            Section("Matching") {
                Toggle("Auto-accept passenger requests", isOn: $settings.autoAcceptRides)
                Toggle("Fail next match (no drivers)", isOn: $settings.forceMatchFailure)
                Button("Accept pending request now") { Task { await container.demoBackend?.forceAcceptPendingPassengerRide() } }
                Button("Skip active ride to next state") { Task { await container.demoBackend?.skipToNextState() } }
                    .accessibilityIdentifier("skipStateButton")
            }
            Section("Driver mode") {
                Toggle("Auto-drive along routes", isOn: $settings.autoDrive)
                Stepper("New request every \(Int(settings.offerIntervalSeconds)) s", value: $settings.offerIntervalSeconds, in: 3...60, step: 1)
                Button("Teleport driver to pickup") { Task { await container.demoBackend?.teleportDriverToPickup() } }
            }
            Section("Time") {
                VStack(alignment: .leading) {
                    Text("Simulation speed: \(String(format: "%.1fx", settings.speedMultiplier))")
                    Slider(value: $settings.speedMultiplier, in: 0.5...5, step: 0.5)
                }
            }
            Section("Failures") {
                Toggle("Simulate network failure", isOn: $settings.simulateNetworkFailure)
                Toggle("Offline banner", isOn: Binding(get: { container.network.simulatedOffline }, set: { container.network.simulatedOffline = $0 }))
                Toggle("Decline UPI/Card payments", isOn: $settings.simulatePaymentFailure)
            }
            Section {
                Button("Reset demo world", role: .destructive) { confirmReset = true }
            }
        }
        .navigationTitle("Simulation")
        .task {
            if let backend = container.demoBackend { settings = await backend.currentSettings() }
            loaded = true
        }
        .onChange(of: settings) { _, newValue in
            guard loaded else { return }
            Task { await container.demoBackend?.updateSettings(newValue) }
        }
        .confirmationDialog("Reset all demo data?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset", role: .destructive) { Task { await container.demoBackend?.resetWorld() } }
        }
    }
}

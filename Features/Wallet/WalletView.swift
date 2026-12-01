import SwiftUI
import RideSyncKit

struct WalletView: View {
    @Environment(DependencyContainer.self) private var container
    @State private var snapshot: WalletSnapshot?
    @State private var isLoading = false
    @State private var error: String?
    @State private var showTopUp = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: RS.Spacing.xs) {
                        Text("RideSync Wallet").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                        if let snapshot {
                            Text(snapshot.balance.formatted).font(RS.Typography.display).foregroundStyle(.white)
                                .contentTransition(.numericText()).accessibilityIdentifier("walletBalance")
                        } else {
                            SkeletonView(height: 34).frame(width: 140)
                        }
                        Text("Sandbox balance — not real money").font(.caption2).foregroundStyle(.white.opacity(0.7))
                        Button { showTopUp = true } label: {
                            Label("Add money", systemImage: "plus.circle.fill").font(RS.Typography.headline)
                                .padding(.horizontal, 14).padding(.vertical, 8).background(.white, in: Capsule())
                        }
                        .padding(.top, RS.Spacing.xs)
                        .accessibilityIdentifier("topUpButton")
                    }
                    .padding(RS.Spacing.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LinearGradient(colors: [RS.Colors.primary, RS.Palette.midnight], startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: RS.Radius.lg))
                    .listRowInsets(EdgeInsets())
                }

                Section("Payment methods") {
                    ForEach(PaymentMethod.allCases) { method in
                        Label(method.displayName, systemImage: method.symbolName)
                    }
                    Text("Card and UPI use a sandbox provider; RideSync never collects real card numbers.").font(.caption).foregroundStyle(RS.Colors.textSecondary)
                }

                Section("Transactions") {
                    if let error { Text(error).foregroundStyle(RS.Colors.error).font(.callout) }
                    if let snapshot, snapshot.transactions.isEmpty {
                        Text("No transactions yet").foregroundStyle(RS.Colors.textSecondary)
                    }
                    ForEach(snapshot?.transactions ?? []) { tx in
                        HStack {
                            Image(systemName: tx.amount.minorUnits >= 0 ? "arrow.down.left.circle.fill" : "arrow.up.right.circle.fill")
                                .foregroundStyle(tx.amount.minorUnits >= 0 ? RS.Colors.success : RS.Colors.error)
                            VStack(alignment: .leading) {
                                Text(title(for: tx.kind)).font(.callout.weight(.medium))
                                Text(Formatters.dateTime.string(from: tx.createdAt)).font(.caption).foregroundStyle(RS.Colors.textSecondary)
                            }
                            Spacer()
                            Text(tx.amount.formatted).foregroundStyle(tx.amount.minorUnits >= 0 ? RS.Colors.success : RS.Colors.textPrimary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .navigationTitle("Wallet")
            .refreshable { await load() }
            .sheet(isPresented: $showTopUp) {
                TopUpSheet { amount in
                    showTopUp = false
                    Task { await topUp(amount) }
                }
                .presentationDetents([.height(300)])
            }
        }
        .task { await load() }
    }

    private func title(for kind: WalletTransaction.Kind) -> String {
        switch kind {
        case .topUp: return "Top-up (sandbox)"
        case .ridePayment: return "Ride payment"
        case .refund: return "Refund"
        case .cashback: return "Cashback"
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do { snapshot = try await container.payments.wallet(); error = nil } catch { self.error = AppError.from(error).errorDescription }
    }

    private func topUp(_ amount: Money) async {
        do {
            snapshot = try await container.payments.topUp(amount: amount, idempotencyKey: UUID().uuidString)
            Haptics.notify(.success)
        } catch {
            self.error = AppError.from(error).errorDescription
        }
    }
}

struct TopUpSheet: View {
    let onTopUp: (Money) -> Void
    @State private var amount = 500

    var body: some View {
        VStack(spacing: RS.Spacing.md) {
            Text("Add sandbox money").font(RS.Typography.title).padding(.top)
            HStack {
                ForEach([200, 500, 1000, 2000], id: \.self) { value in
                    Button("₹\(value)") { amount = value }
                        .buttonStyle(.bordered)
                        .tint(amount == value ? RS.Colors.primary : .gray)
                }
            }
            Stepper("₹\(amount)", value: $amount, in: 100...10_000, step: 100).font(RS.Typography.headline)
            RSPrimaryButton(title: "Add ₹\(amount)") { onTopUp(.rupees(Int64(amount))) }
                .accessibilityIdentifier("confirmTopUpButton")
        }
        .padding()
    }
}

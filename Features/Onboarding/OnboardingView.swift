import SwiftUI
import RideSyncKit

struct OnboardingView: View {
    @Environment(SessionStore.self) private var session
    @State private var page = 0
    @State private var showRoleSelection = false

    private let pages: [(icon: String, title: String, message: String, color: Color)] = [
        ("map.fill", "Rides in minutes", "Bikes, autos and cabs across Bengaluru — see nearby vehicles and fares before you book.", RS.Colors.primary),
        ("location.north.line.fill", "Track every turn", "Follow your driver live, share your trip, and verify every ride with a 4-digit PIN.", RS.Colors.secondary),
        ("indianrupeesign.circle.fill", "Transparent fares", "Clear, server-verified pricing with UPI, card, cash or RideSync Wallet.", RS.Colors.success)
    ]

    var body: some View {
        VStack(spacing: RS.Spacing.lg) {
            HStack {
                Spacer()
                Button("Skip") { showRoleSelection = true }
                    .font(.callout.weight(.semibold))
                    .accessibilityIdentifier("onboardingSkip")
            }
            .padding(.horizontal)

            TabView(selection: $page) {
                ForEach(pages.indices, id: \.self) { index in
                    let item = pages[index]
                    VStack(spacing: RS.Spacing.lg) {
                        Spacer()
                        Image(systemName: item.icon)
                            .font(.system(size: 88, weight: .semibold))
                            .foregroundStyle(item.color.gradient)
                            .symbolEffect(.bounce, value: page == index)
                            .frame(height: 160)
                            .accessibilityHidden(true)
                        Text(item.title).font(RS.Typography.display).multilineTextAlignment(.center)
                        Text(item.message).font(RS.Typography.body).foregroundStyle(RS.Colors.textSecondary)
                            .multilineTextAlignment(.center).padding(.horizontal, RS.Spacing.lg)
                        Spacer()
                    }
                    .tag(index)
                    .accessibilityElement(children: .combine)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))

            RSPrimaryButton(title: page == pages.count - 1 ? "Get started" : "Next", systemImage: "arrow.right") {
                if page < pages.count - 1 {
                    withAnimation(RS.Motion.standard) { page += 1 }
                } else {
                    showRoleSelection = true
                }
            }
            .padding(.horizontal)
            .accessibilityIdentifier("onboardingNext")
        }
        .padding(.bottom, RS.Spacing.lg)
        .background(RS.Colors.background.ignoresSafeArea())
        .sheet(isPresented: $showRoleSelection) {
            RoleSelectionView { role in
                showRoleSelection = false
                session.completeOnboarding(role: role)
            }
            .presentationDetents([.medium])
        }
    }
}

struct RoleSelectionView: View {
    let onSelect: (UserRole) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: RS.Spacing.md) {
            Text("How will you use RideSync?").font(RS.Typography.title).padding(.top, RS.Spacing.lg)
            roleCard(.passenger, icon: "figure.wave", title: "I need rides", subtitle: "Book bikes, autos and cabs.")
            roleCard(.driver, icon: "steeringwheel", title: "I want to drive", subtitle: "Earn by accepting nearby trips.")
            Spacer()
        }
        .padding()
    }

    private func roleCard(_ role: UserRole, icon: String, title: String, subtitle: String) -> some View {
        Button {
            Haptics.selection()
            onSelect(role)
        } label: {
            HStack(spacing: RS.Spacing.md) {
                Image(systemName: icon).font(.title2).foregroundStyle(RS.Colors.primary)
                    .frame(width: 52, height: 52).background(RS.Colors.primary.opacity(0.12), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(RS.Typography.headline).foregroundStyle(RS.Colors.textPrimary)
                    Text(subtitle).font(RS.Typography.callout).foregroundStyle(RS.Colors.textSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(RS.Colors.textSecondary)
            }
            .rsCardStyle()
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityIdentifier("role-\(role.rawValue)")
    }
}

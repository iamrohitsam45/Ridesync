import SwiftUI
import RideSyncKit

/// Explicit state-driven root navigation: splash → onboarding → auth → verification → profile → role home.
struct RootView: View {
    @Environment(DependencyContainer.self) private var container
    @Environment(SessionStore.self) private var session
    @State private var showSplash = true

    var body: some View {
        ZStack {
            content
                .animation(RS.Motion.standard, value: stateKey)
            if showSplash {
                SplashView().transition(.opacity).zIndex(2)
            }
            if container.appLock.isLocked {
                AppLockView().transition(.opacity).zIndex(3)
            }
        }
        .overlay(alignment: .top) {
            if !container.network.isOnline {
                OfflineBanner().padding(.top, 6).transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(RS.Motion.standard, value: container.network.isOnline)
        .task {
            let delay: UInt64 = container.configuration.isUITesting ? 200_000_000 : 1_400_000_000
            try? await Task.sleep(nanoseconds: delay)
            withAnimation(RS.Motion.gentle) { showSplash = false }
        }
    }

    private var stateKey: String {
        switch session.state {
        case .unknown: return "unknown"
        case .signedOut: return session.hasSeenOnboarding ? "auth" : "onboarding"
        case .needsEmailVerification: return "verify"
        case .needsProfile: return "profile"
        case .signedIn(let user): return "home-\(user.role.rawValue)-\(user.id)"
        }
    }

    @ViewBuilder
    private var content: some View {
        switch session.state {
        case .unknown:
            RS.Colors.background.ignoresSafeArea()
        case .signedOut:
            if session.hasSeenOnboarding {
                AuthFlowView()
            } else {
                OnboardingView()
            }
        case .needsEmailVerification(let email):
            EmailVerificationView(email: email)
        case .needsProfile(_, let email, let suggestedName):
            ProfileCompletionView(email: email, suggestedName: suggestedName, preferredRole: session.preferredRole)
        case .signedIn(let user):
            switch user.role {
            case .passenger: PassengerTabView(user: user).id(user.id)
            case .driver: DriverTabView(user: user).id(user.id)
            case .admin: AdminDashboardView(user: user)
            }
        }
    }
}

struct SplashView: View {
    @State private var animate = false

    var body: some View {
        ZStack {
            RS.Palette.midnight.ignoresSafeArea()
            VStack(spacing: RS.Spacing.md) {
                ZStack {
                    Circle().fill(RS.Colors.primary.opacity(0.25)).frame(width: 140, height: 140).scaleEffect(animate ? 1.15 : 0.8)
                    Circle().fill(RS.Colors.primary).frame(width: 96, height: 96)
                    Image(systemName: "point.topleft.down.to.point.bottomright.curvepath.fill")
                        .font(.system(size: 42, weight: .semibold)).foregroundStyle(.white)
                        .rotationEffect(.degrees(animate ? 0 : -20))
                }
                Text("RideSync").font(RS.Typography.display).foregroundStyle(.white)
                Text("Your Ride. Your Way.").font(RS.Typography.callout).foregroundStyle(RS.Colors.secondary)
            }
            .opacity(animate ? 1 : 0)
        }
        .onAppear { withAnimation(.spring(response: 0.8, dampingFraction: 0.6)) { animate = true } }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("RideSync. Your Ride. Your Way.")
    }
}

struct AppLockView: View {
    @Environment(DependencyContainer.self) private var container

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
            VStack(spacing: RS.Spacing.lg) {
                Image(systemName: "lock.shield.fill").font(.system(size: 56)).foregroundStyle(RS.Colors.primary)
                Text("RideSync is locked").font(RS.Typography.title)
                if let error = container.appLock.lastError {
                    Text(error).font(RS.Typography.caption).foregroundStyle(RS.Colors.textSecondary)
                }
                RSPrimaryButton(title: "Unlock with \(container.appLock.biometryName)", systemImage: "faceid") {
                    Task { await container.appLock.unlock() }
                }
                .frame(maxWidth: 300)
            }
            .padding()
        }
        .task { await container.appLock.unlock() }
    }
}

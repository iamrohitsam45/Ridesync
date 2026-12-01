import AuthenticationServices
import CryptoKit
import SwiftUI
import RideSyncKit

struct AuthFlowView: View {
    @Environment(DependencyContainer.self) private var container
    @State private var model: AuthViewModel?

    var body: some View {
        NavigationStack {
            if let model {
                SignInView(model: model)
            } else {
                ProgressView()
            }
        }
        .onAppear { if model == nil { model = AuthViewModel(auth: container.auth) } }
    }
}

struct SignInView: View {
    @Environment(DependencyContainer.self) private var container
    @Bindable var model: AuthViewModel
    @State private var appleNonce = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RS.Spacing.lg) {
                header
                if let reason = container.configuration.fallbackReason {
                    Label(reason, systemImage: "info.circle.fill")
                        .font(RS.Typography.caption).foregroundStyle(RS.Colors.warning)
                        .padding(RS.Spacing.sm).background(RS.Colors.warning.opacity(0.1), in: RoundedRectangle(cornerRadius: RS.Radius.sm))
                }
                if container.isDemo { demoAccounts }

                VStack(spacing: RS.Spacing.sm) {
                    RSTextField(title: "Email", text: $model.email, systemImage: "envelope", keyboard: .emailAddress,
                                contentType: .username, errorMessage: model.fieldErrors[.email])
                        .accessibilityIdentifier("emailField")
                    RSTextField(title: "Password", text: $model.password, systemImage: "lock", isSecure: true,
                                contentType: .password, errorMessage: model.fieldErrors[.password])
                        .accessibilityIdentifier("passwordField")
                    HStack {
                        Spacer()
                        NavigationLink("Forgot password?") { ForgotPasswordView(model: model) }.font(.callout)
                    }
                }

                if let error = model.errorMessage {
                    Text(error).font(RS.Typography.callout).foregroundStyle(RS.Colors.error).accessibilityIdentifier("authError")
                }

                RSPrimaryButton(title: "Sign in", isLoading: model.isLoading) { Task { await model.signIn() } }
                    .accessibilityIdentifier("signInButton")

                divider

                NavigationLink { PhoneSignInView(model: model) } label: {
                    Label("Continue with phone", systemImage: "phone.fill").frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.bordered).controlSize(.large)

                SignInWithAppleButton(.continue) { request in
                    appleNonce = AppleNonce.random()
                    request.requestedScopes = [.fullName, .email]
                    request.nonce = AppleNonce.sha256(appleNonce)
                } onCompletion: { result in
                    handleApple(result)
                }
                .signInWithAppleButtonStyle(.black)
                .frame(height: 48)
                .clipShape(RoundedRectangle(cornerRadius: RS.Radius.md))

                HStack {
                    Text("New to RideSync?").foregroundStyle(RS.Colors.textSecondary)
                    NavigationLink("Create an account") { RegisterView(model: model) }
                        .accessibilityIdentifier("createAccountLink")
                }
                .font(.callout)
                .frame(maxWidth: .infinity)
            }
            .padding()
        }
        .background(RS.Colors.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: RS.Spacing.xs) {
            HStack {
                Text("Welcome back").font(RS.Typography.display)
                Spacer()
                if container.isDemo { DemoModeBadge() }
            }
            Text("Sign in to book or drive with RideSync.").foregroundStyle(RS.Colors.textSecondary)
        }
        .padding(.top, RS.Spacing.lg)
    }

    private var demoAccounts: some View {
        VStack(alignment: .leading, spacing: RS.Spacing.sm) {
            SectionHeader(title: "Demo accounts (simulated)")
            HStack(spacing: RS.Spacing.sm) {
                RSSecondaryButton(title: "Passenger", systemImage: "figure.wave") { Task { await model.signInDemo(role: .passenger) } }
                    .accessibilityIdentifier("demoPassengerButton")
                RSSecondaryButton(title: "Driver", systemImage: "steeringwheel", tint: RS.Colors.success) { Task { await model.signInDemo(role: .driver) } }
                    .accessibilityIdentifier("demoDriverButton")
            }
            Text("Or sign in with \(DemoFixtures.passengerEmail) / \(DemoFixtures.password)")
                .font(RS.Typography.caption).foregroundStyle(RS.Colors.textSecondary)
        }
        .rsCardStyle()
    }

    private var divider: some View {
        HStack {
            Rectangle().fill(RS.Colors.separator).frame(height: 1)
            Text("or").font(RS.Typography.caption).foregroundStyle(RS.Colors.textSecondary)
            Rectangle().fill(RS.Colors.separator).frame(height: 1)
        }
    }

    private func handleApple(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = credential.identityToken, let token = String(data: tokenData, encoding: .utf8) else {
                model.errorMessage = "Apple sign-in failed."
                return
            }
            Task { await model.signInWithApple(idToken: token, nonce: appleNonce, name: credential.fullName) }
        case .failure(let error):
            if (error as? ASAuthorizationError)?.code != .canceled { model.errorMessage = error.localizedDescription }
        }
    }
}

enum AppleNonce {
    static func random(length: Int = 32) -> String {
        let charset = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        var generator = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in charset[Int.random(in: 0..<charset.count, using: &generator)] })
    }

    static func sha256(_ input: String) -> String {
        SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

struct RegisterView: View {
    @Bindable var model: AuthViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RS.Spacing.md) {
                Text("Create account").font(RS.Typography.display)
                RSTextField(title: "Full name", text: $model.fullName, systemImage: "person", contentType: .name, errorMessage: model.fieldErrors[.name])
                    .accessibilityIdentifier("registerName")
                RSTextField(title: "Email", text: $model.email, systemImage: "envelope", keyboard: .emailAddress, contentType: .emailAddress, errorMessage: model.fieldErrors[.email])
                    .accessibilityIdentifier("registerEmail")
                RSTextField(title: "Password", text: $model.password, systemImage: "lock", isSecure: true, contentType: .newPassword, errorMessage: model.fieldErrors[.password])
                    .accessibilityIdentifier("registerPassword")
                RSTextField(title: "Confirm password", text: $model.confirmPassword, systemImage: "lock.rotation", isSecure: true, contentType: .newPassword,
                            errorMessage: model.fieldErrors[.confirmPassword])
                    .accessibilityIdentifier("registerConfirm")
                TermsToggle(accepted: $model.acceptedTerms, error: model.fieldErrors[.terms])
                if let error = model.errorMessage { Text(error).foregroundStyle(RS.Colors.error).font(.callout) }
                RSPrimaryButton(title: "Create account", isLoading: model.isLoading) { Task { await model.register() } }
                    .accessibilityIdentifier("registerButton")
            }
            .padding()
        }
        .background(RS.Colors.background.ignoresSafeArea())
    }
}

struct TermsToggle: View {
    @Binding var accepted: Bool
    var error: String?
    @State private var showTerms = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: $accepted) {
                HStack(spacing: 4) {
                    Text("I agree to the")
                    Button("Terms & Privacy Policy") { showTerms = true }
                }
                .font(.callout)
            }
            .toggleStyle(.switch)
            .accessibilityIdentifier("termsToggle")
            if let error { Text(error).font(.caption).foregroundStyle(RS.Colors.error) }
        }
        .sheet(isPresented: $showTerms) { LegalView() }
    }
}

struct LegalView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                Text("""
                **RideSync is a portfolio demonstration app.**

                • Fares are fictional, configurable demo rates — not market prices.
                • Payments use a sandbox provider. No real money moves and card numbers are never collected.
                • Location is used to set pickup points, show nearby vehicles and, for drivers on an active trip, share live position with the passenger. Background location is used only during driver trips.
                • Emergency features are simulated and do not contact emergency services. In an emergency, call 112.
                • You can delete your account at any time from Profile → Account. Financial records are retained in anonymised form.
                """)
                .padding()
            }
            .navigationTitle("Terms & Privacy")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct ForgotPasswordView: View {
    @Bindable var model: AuthViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: RS.Spacing.md) {
            Text("Reset password").font(RS.Typography.display)
            Text("Enter your email and we'll send you a reset link.").foregroundStyle(RS.Colors.textSecondary)
            RSTextField(title: "Email", text: $model.email, systemImage: "envelope", keyboard: .emailAddress, errorMessage: model.fieldErrors[.email])
            if let info = model.infoMessage { Label(info, systemImage: "checkmark.circle.fill").foregroundStyle(RS.Colors.success) }
            if let error = model.errorMessage { Text(error).foregroundStyle(RS.Colors.error) }
            RSPrimaryButton(title: "Send reset link", isLoading: model.isLoading) { Task { await model.sendPasswordReset() } }
            Spacer()
        }
        .padding()
        .background(RS.Colors.background.ignoresSafeArea())
    }
}

struct PhoneSignInView: View {
    @Environment(DependencyContainer.self) private var container
    @Bindable var model: AuthViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: RS.Spacing.md) {
            Text("Continue with phone").font(RS.Typography.display)
            RSTextField(title: "Mobile number", text: $model.phone, systemImage: "phone", keyboard: .phonePad,
                        contentType: .telephoneNumber, errorMessage: model.fieldErrors[.phone])
            if model.verificationID != nil {
                RSTextField(title: "6-digit code", text: $model.smsCode, systemImage: "number", keyboard: .numberPad, contentType: .oneTimeCode)
                if container.isDemo {
                    Text("Demo mode: the code is 123456 (no SMS is sent).").font(.caption).foregroundStyle(RS.Colors.warning)
                }
            }
            if let error = model.errorMessage { Text(error).foregroundStyle(RS.Colors.error).font(.callout) }
            RSPrimaryButton(title: model.verificationID == nil ? "Send code" : "Verify", isLoading: model.isLoading) {
                Task {
                    if model.verificationID == nil { await model.startPhoneSignIn() } else { await model.confirmPhoneCode() }
                }
            }
            Spacer()
        }
        .padding()
        .background(RS.Colors.background.ignoresSafeArea())
    }
}

struct EmailVerificationView: View {
    @Environment(DependencyContainer.self) private var container
    let email: String
    @State private var model: AuthViewModel?

    var body: some View {
        VStack(spacing: RS.Spacing.lg) {
            Spacer()
            Image(systemName: "envelope.badge.shield.half.filled").font(.system(size: 72)).foregroundStyle(RS.Colors.primary)
            Text("Verify your email").font(RS.Typography.display)
            Text("We sent a verification link to \(email). Open it, then come back here.")
                .multilineTextAlignment(.center).foregroundStyle(RS.Colors.textSecondary)
            if container.isDemo {
                Text("Demo mode: tapping \"I've verified\" simulates clicking the link.").font(.caption).foregroundStyle(RS.Colors.warning)
            }
            if let info = model?.infoMessage { Text(info).font(.callout).foregroundStyle(RS.Colors.textSecondary) }
            if let error = model?.errorMessage { Text(error).font(.callout).foregroundStyle(RS.Colors.error) }
            RSPrimaryButton(title: "I've verified", isLoading: model?.isLoading ?? false) { Task { await model?.checkVerification() } }
                .accessibilityIdentifier("verifiedButton")
            RSSecondaryButton(title: "Resend email") { Task { await model?.resendVerification() } }
            Button("Use a different account") { Task { await model?.signOut() } }.font(.callout)
            Spacer()
        }
        .padding()
        .background(RS.Colors.background.ignoresSafeArea())
        .onAppear { if model == nil { model = AuthViewModel(auth: container.auth) } }
    }
}

struct ProfileCompletionView: View {
    @Environment(DependencyContainer.self) private var container
    let email: String?
    let suggestedName: String?
    @State var preferredRole: UserRole
    @State private var model: AuthViewModel?

    var body: some View {
        ScrollView {
            if let model {
                ProfileCompletionForm(model: model, role: $preferredRole, email: email)
            }
        }
        .background(RS.Colors.background.ignoresSafeArea())
        .onAppear {
            guard model == nil else { return }
            let m = AuthViewModel(auth: container.auth)
            m.fullName = suggestedName ?? ""
            model = m
        }
    }
}

private struct ProfileCompletionForm: View {
    @Bindable var model: AuthViewModel
    @Binding var role: UserRole
    let email: String?

    var body: some View {
        VStack(alignment: .leading, spacing: RS.Spacing.md) {
            Text("Complete your profile").font(RS.Typography.display).padding(.top, RS.Spacing.lg)
            if let email { Text(email).foregroundStyle(RS.Colors.textSecondary) }
            Picker("I am a", selection: $role) {
                Text("Passenger").tag(UserRole.passenger)
                Text("Driver").tag(UserRole.driver)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("rolePicker")
            RSTextField(title: "Full name", text: $model.fullName, systemImage: "person", errorMessage: model.fieldErrors[.name])
                .accessibilityIdentifier("profileName")
            RSTextField(title: "Mobile number", text: $model.phone, systemImage: "phone", keyboard: .phonePad, errorMessage: model.fieldErrors[.phone])
                .accessibilityIdentifier("profilePhone")
            TermsToggle(accepted: $model.acceptedTerms, error: model.fieldErrors[.terms])
            if let error = model.errorMessage { Text(error).foregroundStyle(RS.Colors.error) }
            RSPrimaryButton(title: "Continue", isLoading: model.isLoading) { Task { await model.completeProfile(role: role) } }
                .accessibilityIdentifier("completeProfileButton")
        }
        .padding()
    }
}

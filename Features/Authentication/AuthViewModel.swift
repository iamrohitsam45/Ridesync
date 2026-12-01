import Foundation
import Observation
import RideSyncKit

@MainActor
@Observable
final class AuthViewModel {
    var fullName = ""
    var email = ""
    var password = ""
    var confirmPassword = ""
    var phone = ""
    var smsCode = ""
    var acceptedTerms = false

    private(set) var isLoading = false
    private(set) var verificationID: String?
    private(set) var infoMessage: String?
    var errorMessage: String?
    private(set) var fieldErrors: [Field: String] = [:]

    enum Field: Hashable { case name, email, password, confirmPassword, phone, terms }

    private let auth: AuthRepository

    init(auth: AuthRepository) {
        self.auth = auth
    }

    // MARK: Validation (pure, unit-tested)

    func validateSignIn() -> Bool {
        fieldErrors = [:]
        do { try Validator.email(email) } catch { fieldErrors[.email] = (error as? ValidationError)?.description }
        if password.isEmpty { fieldErrors[.password] = "Enter your password." }
        return fieldErrors.isEmpty
    }

    func validateRegistration() -> Bool {
        fieldErrors = [:]
        do { try Validator.name(fullName) } catch { fieldErrors[.name] = (error as? ValidationError)?.description }
        do { try Validator.email(email) } catch { fieldErrors[.email] = (error as? ValidationError)?.description }
        do { try Validator.password(password) } catch { fieldErrors[.password] = (error as? ValidationError)?.description }
        if password != confirmPassword { fieldErrors[.confirmPassword] = ValidationError.passwordMismatch.description }
        if !acceptedTerms { fieldErrors[.terms] = ValidationError.termsNotAccepted.description }
        return fieldErrors.isEmpty
    }

    // MARK: Actions

    func signIn() async {
        guard validateSignIn() else { return }
        await perform { try await self.auth.signIn(email: self.email, password: self.password) }
    }

    func register() async {
        guard validateRegistration() else { return }
        await perform { try await self.auth.register(fullName: self.fullName, email: self.email, password: self.password) }
    }

    func sendPasswordReset() async {
        fieldErrors = [:]
        do { try Validator.email(email) } catch {
            fieldErrors[.email] = (error as? ValidationError)?.description
            return
        }
        await perform {
            try await self.auth.sendPasswordReset(email: self.email)
            self.infoMessage = "If an account exists for \(self.email), a reset link is on its way."
        }
    }

    func startPhoneSignIn() async {
        fieldErrors = [:]
        do { _ = try Validator.normalizedIndianPhone(phone) } catch {
            fieldErrors[.phone] = ValidationError.invalidPhone.description
            return
        }
        await perform { self.verificationID = try await self.auth.startPhoneSignIn(phoneE164: self.phone) }
    }

    func confirmPhoneCode() async {
        guard let verificationID else { return }
        await perform { try await self.auth.confirmPhoneSignIn(verificationID: verificationID, code: self.smsCode) }
    }

    func signInWithApple(idToken: String, nonce: String, name: PersonNameComponents?) async {
        await perform { try await self.auth.signInWithApple(idToken: idToken, rawNonce: nonce, fullName: name) }
    }

    func signInDemo(role: UserRole) async {
        await perform { try await self.auth.signInDemo(role: role) }
    }

    func resendVerification() async {
        await perform {
            try await self.auth.sendEmailVerification()
            self.infoMessage = "Verification email sent."
        }
    }

    func checkVerification() async {
        await perform {
            let verified = try await self.auth.refreshEmailVerification()
            if !verified { self.infoMessage = "Not verified yet. Tap the link in your inbox, then try again." }
        }
    }

    func completeProfile(role: UserRole) async {
        fieldErrors = [:]
        do { try Validator.name(fullName) } catch { fieldErrors[.name] = (error as? ValidationError)?.description }
        do { _ = try Validator.normalizedIndianPhone(phone) } catch { fieldErrors[.phone] = ValidationError.invalidPhone.description }
        if !acceptedTerms { fieldErrors[.terms] = ValidationError.termsNotAccepted.description }
        guard fieldErrors.isEmpty else { return }
        await perform { try await self.auth.completeProfile(fullName: self.fullName, phone: self.phone, role: role) }
    }

    func signOut() async {
        try? await auth.signOut()
    }

    private func perform(_ work: @escaping () async throws -> Void) async {
        isLoading = true
        errorMessage = nil
        infoMessage = nil
        defer { isLoading = false }
        do {
            try await work()
        } catch {
            errorMessage = AppError.from(error).errorDescription
            Haptics.notify(.error)
        }
    }
}

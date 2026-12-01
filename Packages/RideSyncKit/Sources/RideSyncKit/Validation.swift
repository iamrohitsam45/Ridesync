import Foundation

public enum ValidationError: Error, Equatable, Sendable, CustomStringConvertible {
    case emptyName
    case invalidEmail
    case weakPassword
    case passwordMismatch
    case invalidPhone
    case termsNotAccepted
    case invalidRegistrationNumber
    case invalidLicense
    case messageTooLong
    case emptyMessage

    public var description: String {
        switch self {
        case .emptyName: return "Please enter your full name."
        case .invalidEmail: return "Enter a valid email address."
        case .weakPassword: return "Password needs 8+ characters with a letter and a number."
        case .passwordMismatch: return "Passwords do not match."
        case .invalidPhone: return "Enter a valid 10-digit Indian mobile number."
        case .termsNotAccepted: return "Please accept the Terms and Privacy Policy."
        case .invalidRegistrationNumber: return "Enter a valid registration number, e.g. KA01AB1234."
        case .invalidLicense: return "Enter a valid driving licence number."
        case .messageTooLong: return "Messages are limited to \(ChatMessage.maxLength) characters."
        case .emptyMessage: return "Message is empty."
        }
    }
}

public enum Validator {
    public static func email(_ value: String) throws {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        let parts = trimmed.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[1].contains("."),
              !parts[1].hasPrefix("."), !parts[1].hasSuffix("."), !trimmed.contains(" "), trimmed.count <= 254
        else { throw ValidationError.invalidEmail }
    }

    public static func password(_ value: String) throws {
        guard value.count >= 8,
              value.contains(where: { $0.isLetter }),
              value.contains(where: { $0.isNumber }) else { throw ValidationError.weakPassword }
    }

    public static func name(_ value: String) throws {
        guard value.trimmingCharacters(in: .whitespaces).count >= 2 else { throw ValidationError.emptyName }
    }

    /// Normalises Indian mobile numbers to E.164 (+91XXXXXXXXXX). Valid numbers start 6–9.
    public static func normalizedIndianPhone(_ value: String) throws -> String {
        var digits = value.filter(\.isNumber)
        if digits.count == 12, digits.hasPrefix("91") { digits.removeFirst(2) }
        if digits.count == 11, digits.hasPrefix("0") { digits.removeFirst() }
        guard digits.count == 10, let first = digits.first, "6789".contains(first) else { throw ValidationError.invalidPhone }
        return "+91" + digits
    }

    /// Indian vehicle registration, e.g. KA01AB1234 / KA 01 AB 1234 / 22BH1234AA.
    public static func normalizedRegistration(_ value: String) throws -> String {
        let compact = value.uppercased().filter { $0.isLetter || $0.isNumber }
        let standard = compact.range(of: "^[A-Z]{2}[0-9]{1,2}[A-Z]{0,3}[0-9]{4}$", options: .regularExpression) != nil
        let bharat = compact.range(of: "^[0-9]{2}BH[0-9]{4}[A-Z]{1,2}$", options: .regularExpression) != nil
        guard standard || bharat else { throw ValidationError.invalidRegistrationNumber }
        return compact
    }

    public static func license(_ value: String) throws {
        let compact = value.uppercased().filter { $0.isLetter || $0.isNumber }
        guard compact.range(of: "^[A-Z]{2}[0-9]{2}[0-9A-Z]{9,13}$", options: .regularExpression) != nil else { throw ValidationError.invalidLicense }
    }

    public static func chatMessage(_ value: String) throws -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ValidationError.emptyMessage }
        guard trimmed.count <= ChatMessage.maxLength else { throw ValidationError.messageTooLong }
        return trimmed
    }

    /// Masks a phone for display to the counterparty: +91 98•••••210
    public static func maskedPhone(_ e164: String) -> String {
        let digits = e164.filter(\.isNumber)
        guard digits.count >= 10 else { return "•••" }
        let local = String(digits.suffix(10))
        return "+91 " + local.prefix(2) + "•••••" + local.suffix(3)
    }
}

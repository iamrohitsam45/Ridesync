import SwiftUI

// MARK: - Buttons

struct RSPrimaryButton: View {
    let title: String
    var systemImage: String?
    var isLoading = false
    var isEnabled = true
    var tint: Color = RS.Colors.primary
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.impact(.medium)
            action()
        } label: {
            HStack(spacing: RS.Spacing.xs) {
                if isLoading {
                    ProgressView().tint(.white)
                } else if let systemImage {
                    Image(systemName: systemImage)
                }
                Text(title).font(RS.Typography.headline)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(.white)
            .background(tint.opacity(isEnabled ? 1 : 0.4), in: RoundedRectangle(cornerRadius: RS.Radius.md, style: .continuous))
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(!isEnabled || isLoading)
        .accessibilityLabel(isLoading ? "\(title), loading" : title)
    }
}

struct RSSecondaryButton: View {
    let title: String
    var systemImage: String?
    var tint: Color = RS.Colors.primary
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            HStack(spacing: RS.Spacing.xs) {
                if let systemImage { Image(systemName: systemImage) }
                Text(title).font(RS.Typography.headline)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(tint)
            .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: RS.Radius.md, style: .continuous))
        }
        .buttonStyle(PressableButtonStyle())
    }
}

struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(RS.Motion.quick, value: configuration.isPressed)
    }
}

/// Round glass map control.
struct GlassIconButton: View {
    let systemImage: String
    let accessibilityLabel: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(RS.Colors.textPrimary)
                .frame(width: 48, height: 48)
                .rsFloatingGlass(cornerRadius: 24)
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel(accessibilityLabel)
    }
}

// MARK: - Inputs

struct RSTextField: View {
    let title: String
    @Binding var text: String
    var systemImage: String
    var isSecure = false
    var keyboard: UIKeyboardType = .default
    var contentType: UITextContentType?
    var errorMessage: String?

    @State private var revealSecure = false

    var body: some View {
        VStack(alignment: .leading, spacing: RS.Spacing.xxs) {
            HStack(spacing: RS.Spacing.sm) {
                Image(systemName: systemImage).foregroundStyle(RS.Colors.textSecondary).frame(width: 20)
                Group {
                    if isSecure && !revealSecure {
                        SecureField(title, text: $text)
                    } else {
                        TextField(title, text: $text)
                            .keyboardType(keyboard)
                            .textInputAutocapitalization(keyboard == .emailAddress || isSecure ? .never : .words)
                            .autocorrectionDisabled(keyboard == .emailAddress || isSecure)
                    }
                }
                .textContentType(contentType)
                if isSecure {
                    Button { revealSecure.toggle() } label: {
                        Image(systemName: revealSecure ? "eye.slash" : "eye").foregroundStyle(RS.Colors.textSecondary)
                    }
                    .accessibilityLabel(revealSecure ? "Hide password" : "Show password")
                }
            }
            .padding(.horizontal, RS.Spacing.md)
            .frame(minHeight: 52)
            .background(RS.Colors.surface, in: RoundedRectangle(cornerRadius: RS.Radius.md, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: RS.Radius.md, style: .continuous)
                .strokeBorder(errorMessage == nil ? RS.Colors.separator : RS.Colors.error, lineWidth: 1))
            if let errorMessage {
                Text(errorMessage).font(RS.Typography.caption).foregroundStyle(RS.Colors.error)
                    .accessibilityLabel("Error: \(errorMessage)")
            }
        }
    }
}

// MARK: - Feedback & states

struct SkeletonView: View {
    var height: CGFloat = 16
    var cornerRadius: CGFloat = RS.Radius.sm
    @State private var phase: CGFloat = -1

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius)
            .fill(RS.Colors.skeleton)
            .frame(height: height)
            .overlay(
                GeometryReader { geo in
                    LinearGradient(colors: [.clear, .white.opacity(0.35), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: geo.size.width * 0.6)
                        .offset(x: phase * geo.size.width)
                }
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            )
            .onAppear {
                withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) { phase = 1.4 }
            }
            .accessibilityHidden(true)
    }
}

struct EmptyStateView: View {
    let systemImage: String
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: RS.Spacing.md) {
            Image(systemName: systemImage)
                .font(.system(size: 44))
                .foregroundStyle(RS.Colors.primary.gradient)
                .accessibilityHidden(true)
            Text(title).font(RS.Typography.headline)
            Text(message).font(RS.Typography.callout).foregroundStyle(RS.Colors.textSecondary).multilineTextAlignment(.center)
            if let actionTitle, let action {
                RSSecondaryButton(title: actionTitle, action: action).frame(maxWidth: 240)
            }
        }
        .padding(RS.Spacing.xl)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

struct StatusPill: View {
    let text: String
    var color: Color = RS.Colors.primary
    var systemImage: String?

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage) }
            Text(text)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 10).padding(.vertical, 5)
        .foregroundStyle(color)
        .background(color.opacity(0.14), in: Capsule())
    }
}

struct DemoModeBadge: View {
    var body: some View {
        StatusPill(text: "DEMO MODE", color: RS.Colors.warning, systemImage: "flask.fill")
            .accessibilityLabel("Demo mode. All rides, drivers and payments are simulated.")
            .accessibilityIdentifier("demoModeBadge")
    }
}

struct OfflineBanner: View {
    var body: some View {
        HStack(spacing: RS.Spacing.xs) {
            Image(systemName: "wifi.slash")
            Text("You're offline. We'll reconnect automatically.")
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.vertical, 8).padding(.horizontal, 14)
        .background(RS.Colors.warning, in: Capsule())
        .shadow(radius: 6)
        .accessibilityElement(children: .combine)
    }
}

struct ErrorBanner: View {
    let message: String
    var retry: (() -> Void)?
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: RS.Spacing.sm) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(RS.Colors.error)
            Text(message).font(RS.Typography.callout).frame(maxWidth: .infinity, alignment: .leading)
            if let retry {
                Button("Retry", action: retry).font(.callout.weight(.semibold))
            }
            Button(action: dismiss) { Image(systemName: "xmark") }.accessibilityLabel("Dismiss")
        }
        .padding(RS.Spacing.md)
        .rsFloatingGlass(cornerRadius: RS.Radius.md)
        .padding(.horizontal)
    }
}

struct SectionHeader: View {
    let title: String
    var body: some View {
        Text(title.uppercased())
            .font(.caption.weight(.semibold))
            .foregroundStyle(RS.Colors.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

struct RatingStars: View {
    let rating: Double
    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "star.fill").foregroundStyle(RS.Colors.warning)
            Text(String(format: "%.1f", rating)).font(.caption.weight(.semibold))
        }
        .accessibilityLabel(String(format: "Rated %.1f out of 5", rating))
    }
}

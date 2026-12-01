import SwiftUI
import UIKit

/// Centralised design tokens for RideSync.
enum RS {
    // MARK: Colors
    enum Palette {
        static let electricBlue = Color(hex: 0x2563EB)
        static let midnight = Color(hex: 0x0B1120)
        static let cyan = Color(hex: 0x06B6D4)
        static let emerald = Color(hex: 0x10B981)
        static let amber = Color(hex: 0xF59E0B)
        static let red = Color(hex: 0xEF4444)
        static let lightBackground = Color(hex: 0xF8FAFC)
        static let darkSurface = Color(hex: 0x111827)
    }

    enum Colors {
        static let primary = Palette.electricBlue
        static let secondary = Palette.cyan
        static let success = Palette.emerald
        static let warning = Palette.amber
        static let error = Palette.red
        static let background = Color(light: Palette.lightBackground, dark: Palette.midnight)
        static let surface = Color(light: .white, dark: Palette.darkSurface)
        static let elevatedSurface = Color(light: .white, dark: Color(hex: 0x1F2937))
        static let textPrimary = Color(light: Color(hex: 0x0F172A), dark: Color(hex: 0xF8FAFC))
        static let textSecondary = Color(light: Color(hex: 0x475569), dark: Color(hex: 0x94A3B8))
        static let separator = Color(light: Color(hex: 0xE2E8F0), dark: Color(hex: 0x1F2937))
        static let skeleton = Color(light: Color(hex: 0xE2E8F0), dark: Color(hex: 0x1F2937))
    }

    // MARK: Spacing (4-pt grid)
    enum Spacing {
        static let xxs: CGFloat = 4
        static let xs: CGFloat = 8
        static let sm: CGFloat = 12
        static let md: CGFloat = 16
        static let lg: CGFloat = 24
        static let xl: CGFloat = 32
        static let xxl: CGFloat = 48
    }

    enum Radius {
        static let sm: CGFloat = 8
        static let md: CGFloat = 14
        static let lg: CGFloat = 20
        static let xl: CGFloat = 28
        static let pill: CGFloat = 999
    }

    // MARK: Typography — built on text styles so Dynamic Type scales everything.
    enum Typography {
        static let display = Font.system(.largeTitle, design: .rounded).weight(.bold)
        static let title = Font.system(.title2, design: .rounded).weight(.bold)
        static let headline = Font.system(.headline, design: .rounded)
        static let body = Font.system(.body)
        static let callout = Font.system(.callout)
        static let caption = Font.system(.caption)
        static let mono = Font.system(.title, design: .monospaced).weight(.bold)
    }

    enum Shadow {
        static let card = (color: Color.black.opacity(0.08), radius: CGFloat(16), y: CGFloat(6))
        static let floating = (color: Color.black.opacity(0.18), radius: CGFloat(20), y: CGFloat(10))
    }

    enum Motion {
        static let quick = Animation.easeOut(duration: 0.18)
        static let standard = Animation.spring(response: 0.38, dampingFraction: 0.86)
        static let gentle = Animation.easeInOut(duration: 0.45)
        static let marker = Animation.linear(duration: 0.9)
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }

    /// Dynamic light/dark color.
    init(light: Color, dark: Color) {
        self.init(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light)
        })
    }
}

extension View {
    func rsCardStyle(padding: CGFloat = RS.Spacing.md) -> some View {
        self
            .padding(padding)
            .background(RS.Colors.surface, in: RoundedRectangle(cornerRadius: RS.Radius.lg, style: .continuous))
            .shadow(color: RS.Shadow.card.color, radius: RS.Shadow.card.radius, y: RS.Shadow.card.y)
    }

    func rsFloatingGlass(cornerRadius: CGFloat = RS.Radius.lg) -> some View {
        self
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(.white.opacity(0.15)))
            .shadow(color: RS.Shadow.floating.color, radius: RS.Shadow.floating.radius, y: RS.Shadow.floating.y)
    }
}

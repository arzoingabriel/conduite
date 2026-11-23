import SwiftUI
import UIKit

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

extension Color {
    /// Couleur qui s'adapte automatiquement au thème clair / sombre.
    init(light: UInt32, dark: UInt32) {
        self = Color(UIColor { trait in
            UIColor(hex: trait.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

enum Theme {
    static let accent = Color(light: 0x2563EB, dark: 0x7CA6FF)
    static let good = Color(light: 0x15803D, dark: 0x4ADE80)
    static let warn = Color(light: 0xC2410C, dark: 0xFBBF24)
    static let bad = Color(light: 0xDC2626, dark: 0xF87171)
    static let background = Color(light: 0xF5F6F8, dark: 0x090B0F)
    static let card = Color(light: 0xFFFFFF, dark: 0x13161C)
    static let cardStrong = Color(light: 0xECEEF2, dark: 0x1D2129)
    static let hairline = Color(light: 0xE5E7EB, dark: 0x252A33)
    static let textSecondary = Color(light: 0x6B7280, dark: 0x9BA3B0)

    static func speedColor(_ kmh: Double, limit: Double) -> Color {
        if kmh >= limit { return bad }
        if kmh >= limit * 0.75 { return warn }
        return good
    }
}

enum SpeedBand {
    case low, mid, high

    static func from(_ kmh: Double, limit: Double) -> SpeedBand {
        if kmh >= limit { return .high }
        if kmh >= limit * 0.75 { return .mid }
        return .low
    }

    var color: Color {
        switch self {
        case .low: return Theme.good
        case .mid: return Theme.warn
        case .high: return Theme.bad
        }
    }
}

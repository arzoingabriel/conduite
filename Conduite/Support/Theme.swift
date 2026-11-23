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
    static let accent = Color(light: 0x1E6BFF, dark: 0x5B9BFF)
    static let good = Color(light: 0x16A34A, dark: 0x34D399)
    static let warn = Color(light: 0xE08600, dark: 0xFBBF24)
    static let bad = Color(light: 0xDC2626, dark: 0xF87171)
    static let background = Color(light: 0xF2F4F8, dark: 0x0B0F17)
    static let card = Color(light: 0xFFFFFF, dark: 0x151B27)
    static let cardStrong = Color(light: 0xE8ECF4, dark: 0x1E2636)
    static let textSecondary = Color(light: 0x5B6475, dark: 0x9AA4B5)

    static func scoreColor(_ score: Int) -> Color {
        switch score {
        case 85...: return good
        case 65..<85: return warn
        default: return bad
        }
    }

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

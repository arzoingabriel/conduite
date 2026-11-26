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
    /// Encre : l'accent est neutre (noir en clair, blanc en sombre). La couleur reste rare et porte du sens.
    static let accent = Color(light: 0x111113, dark: 0xF2F2F4)
    /// Texte posé sur un aplat d'accent (blanc sur noir en clair, noir sur blanc en sombre).
    static let onAccent = Color(light: 0xFFFFFF, dark: 0x111113)
    /// Rouge du logo : un seul détail, le jour courant des graphiques.
    static let signal = Color(light: 0xD92B22, dark: 0xFF6259)
    static let good = Color(light: 0x1E7A4C, dark: 0x5BD398)
    static let warn = Color(light: 0xB45309, dark: 0xF2B24C)
    static let bad = Color(light: 0x9E1C16, dark: 0xF07878)
    static let background = Color(light: 0xF6F6F4, dark: 0x09090A)
    static let card = Color(light: 0xFFFFFF, dark: 0x141416)
    static let cardStrong = Color(light: 0xEEEEEB, dark: 0x202023)
    static let hairline = Color(light: 0xE4E4E0, dark: 0x28282C)
    static let textSecondary = Color(light: 0x6C6C70, dark: 0x9C9CA3)

    /// Arrondi unique de toutes les cartes.
    static let cardRadius: CGFloat = 20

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

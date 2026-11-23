import SwiftUI

enum EventType: String, Codable, CaseIterable, Identifiable {
    case hardBraking
    case harshAcceleration
    case sharpTurn
    case speedingPeak

    var id: String { rawValue }

    var label: String {
        switch self {
        case .hardBraking: return "Freinage brusque"
        case .harshAcceleration: return "Accélération brutale"
        case .sharpTurn: return "Virage serré"
        case .speedingPeak: return "Vitesse excessive"
        }
    }

    var shortLabel: String {
        switch self {
        case .hardBraking: return "Freinage"
        case .harshAcceleration: return "Accélération"
        case .sharpTurn: return "Virage"
        case .speedingPeak: return "Vitesse"
        }
    }

    var icon: String {
        switch self {
        case .hardBraking: return "exclamationmark.octagon.fill"
        case .harshAcceleration: return "bolt.fill"
        case .sharpTurn: return "arrow.triangle.turn.up.right.diamond.fill"
        case .speedingPeak: return "speedometer"
        }
    }

    /// Unité de la valeur enregistrée : force G ou vitesse.
    var unit: String { self == .speedingPeak ? "km/h" : "G" }
}

enum EventSeverity: String, Codable, CaseIterable {
    case moderate
    case high

    var label: String { self == .high ? "Marqué" : "Modéré" }
}

/// Mode de déplacement d'un trajet.
enum TransportKind: String, Codable, CaseIterable {
    case car
    /// Métro, tram, train, RER : détecté par heuristique, corrigeable par l'utilisateur.
    case transit

    var label: String { self == .car ? "Voiture" : "Transport en commun" }
}

enum Sensitivity: String, CaseIterable, Identifiable {
    case low, normal, high

    var id: String { rawValue }

    var label: String {
        switch self {
        case .low: return "Faible"
        case .normal: return "Normale"
        case .high: return "Élevée"
        }
    }

    /// Multiplicateur des seuils : plus la sensibilité est élevée, plus les seuils baissent.
    var thresholdFactor: Double {
        switch self {
        case .low: return 1.25
        case .normal: return 1.0
        case .high: return 0.8
        }
    }
}

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "Automatique"
        case .light: return "Clair"
        case .dark: return "Sombre"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum DriverFilter: String, CaseIterable, Identifiable {
    case all, driver, passenger

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return "Tous"
        case .driver: return "Conducteur"
        case .passenger: return "Passager"
        }
    }
}

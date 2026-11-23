import Foundation

/// Résultats d'analyse d'un trajet, stockés en JSON sur le trajet (`Trip.analysisJSON`).
/// Les données brutes (points GPS, événements) sont conservées : tout peut être recalculé.

enum StopKind: String, Codable {
    case trafficLight   // feu rouge, arrêt bref
    case jam            // embouteillage (arrêts rapprochés)
    case temporary      // arrêt temporaire
    case pause          // pause prolongée
    case parking        // stationnement final

    var label: String {
        switch self {
        case .trafficLight: return "Feu ou arrêt bref"
        case .jam: return "Embouteillage"
        case .temporary: return "Arrêt temporaire"
        case .pause: return "Pause prolongée"
        case .parking: return "Stationnement"
        }
    }
}

struct StopRecord: Codable, Identifiable {
    let id: UUID
    let start: Date
    let end: Date
    let latitude: Double
    let longitude: Double
    let kind: StopKind

    var duration: TimeInterval { end.timeIntervalSince(start) }
}

/// Portion du trajet sans mesure GPS. La distance est une estimation en ligne droite (minimum plausible).
struct GapRecord: Codable, Identifiable {
    let id: UUID
    let start: Date
    let end: Date
    let fromLatitude: Double
    let fromLongitude: Double
    let toLatitude: Double
    let toLongitude: Double
    let estimatedMeters: Double
    /// Faux si la vitesse implicite est impossible : on ne reconstitue alors rien.
    let isPlausible: Bool

    var duration: TimeInterval { end.timeIntervalSince(start) }
}

struct RoadStat: Codable, Identifiable {
    var id: String { roadClass }
    let roadClass: String
    var meters: Double
    var seconds: Double

    var averageKmh: Double { seconds > 0 ? meters / seconds * 3.6 : 0 }
}

/// Dépassement de la limitation détectée. Indication factuelle, sans valeur juridique.
struct SpeedingRecord: Codable, Identifiable {
    let id: UUID
    let start: Date
    let end: Date
    let latitude: Double
    let longitude: Double
    let limitKmh: Double
    let maxKmh: Double
    let roadName: String?

    var duration: TimeInterval { end.timeIntervalSince(start) }
    var excessKmh: Double { maxKmh - limitKmh }
}

struct ParkingRecord: Codable {
    let latitude: Double
    let longitude: Double
    let date: Date
    /// Précision estimée en mètres (rayon).
    let accuracyMeters: Double
    /// 0 à 1.
    let confidence: Double
    let fixCount: Int

    var confidenceLabel: String {
        switch confidence {
        case 0.75...: return "Élevée"
        case 0.45..<0.75: return "Moyenne"
        default: return "Faible"
        }
    }
}

struct TripAnalysis: Codable {
    var stops: [StopRecord] = []
    var gaps: [GapRecord] = []
    /// Secondes passées dans chaque plage : <30, 30-50, 50-90, 90-110, 110-130, ≥130 km/h.
    var speedBandSeconds: [Double] = []
    var roads: [RoadStat] = []
    var speeding: [SpeedingRecord] = []
    var parking: ParkingRecord?
    var nightMeters: Double = 0
    var nightSeconds: Double = 0
    /// Part des positions de précision ≤ 10 m.
    var gpsGoodFraction: Double = 0
    var meanAccuracyMeters: Double = 0
    /// Mètres reconstitués pendant les pertes de signal (inclus dans la distance du trajet).
    var estimatedMeters: Double = 0
    /// Vrai si les limitations ont pu être interrogées pour ce trajet.
    var limitsChecked: Bool = false
    var limitsNote: String?

    static let speedBandLabels = ["< 30", "30–50", "50–90", "90–110", "110–130", "≥ 130"]
}

extension Trip {
    var analysis: TripAnalysis {
        get {
            guard !analysisJSON.isEmpty, let data = analysisJSON.data(using: .utf8) else { return TripAnalysis() }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return (try? decoder.decode(TripAnalysis.self, from: data)) ?? TripAnalysis()
        }
        set {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            if let data = try? encoder.encode(newValue), let text = String(data: data, encoding: .utf8) {
                analysisJSON = text
            }
        }
    }
}

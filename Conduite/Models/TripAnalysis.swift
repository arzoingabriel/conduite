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

/// Période passée au-dessus de la limitation : orange sous 20 km/h d'excès, rouge à partir de 20 km/h.
struct ExcessSpan: Codable, Identifiable {
    /// Seuil entre « excès modéré » (orange) et « excès important » (rouge), en km/h au-dessus de la limitation.
    static let highThresholdKmh = 20.0

    let id: UUID
    let start: Date
    let end: Date
    let isHigh: Bool
    let maxExcessKmh: Double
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
    /// Périodes au-dessus de la limitation (carte : orange / rouge).
    var excessSpans: [ExcessSpan] = []
    /// Secondes en mouvement sur des routes dont la limitation est connue (dénominateur du pourcentage d'excès).
    var limitKnownSeconds: Double = 0
    /// Secondes au-dessus de la limitation (tolérance de mesure comprise), dont celles à 20 km/h ou plus au-dessus.
    var excessSeconds: Double = 0
    var highExcessSeconds: Double = 0
    /// Passages devant un radar fixe au-dessus de la vitesse tolérée (estimation GPS, pas une preuve de flash).
    var radarHits: [RadarHit] = []
    /// Vrai une fois les radars analysés : évite de refaire le calcul et de notifier deux fois.
    var radarChecked: Bool = false

    static let speedBandLabels = ["< 30", "30–50", "50–90", "90–110", "110–130", "≥ 130"]

    /// Part du temps passée en excès de vitesse (0 à 1), sur les portions où la limitation est connue.
    /// nil quand la limitation n'est connue que sur trop peu de temps pour que le pourcentage ait un sens.
    var excessShare: Double? {
        limitKnownSeconds >= 60 ? min(1, excessSeconds / limitKnownSeconds) : nil
    }

    init() {}

    private enum CodingKeys: String, CodingKey {
        case stops, gaps, speedBandSeconds, roads, speeding, parking, nightMeters, nightSeconds, gpsGoodFraction
        case meanAccuracyMeters, estimatedMeters, limitsChecked, limitsNote
        case excessSpans, limitKnownSeconds, excessSeconds, highExcessSeconds, radarHits, radarChecked
    }

    /// Lecture tolérante : une analyse enregistrée par une version précédente (sans les champs récents) reste lisible.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        stops = try c.decodeIfPresent([StopRecord].self, forKey: .stops) ?? []
        gaps = try c.decodeIfPresent([GapRecord].self, forKey: .gaps) ?? []
        speedBandSeconds = try c.decodeIfPresent([Double].self, forKey: .speedBandSeconds) ?? []
        roads = try c.decodeIfPresent([RoadStat].self, forKey: .roads) ?? []
        speeding = try c.decodeIfPresent([SpeedingRecord].self, forKey: .speeding) ?? []
        parking = try c.decodeIfPresent(ParkingRecord.self, forKey: .parking)
        nightMeters = try c.decodeIfPresent(Double.self, forKey: .nightMeters) ?? 0
        nightSeconds = try c.decodeIfPresent(Double.self, forKey: .nightSeconds) ?? 0
        gpsGoodFraction = try c.decodeIfPresent(Double.self, forKey: .gpsGoodFraction) ?? 0
        meanAccuracyMeters = try c.decodeIfPresent(Double.self, forKey: .meanAccuracyMeters) ?? 0
        estimatedMeters = try c.decodeIfPresent(Double.self, forKey: .estimatedMeters) ?? 0
        limitsChecked = try c.decodeIfPresent(Bool.self, forKey: .limitsChecked) ?? false
        limitsNote = try c.decodeIfPresent(String.self, forKey: .limitsNote)
        excessSpans = try c.decodeIfPresent([ExcessSpan].self, forKey: .excessSpans) ?? []
        limitKnownSeconds = try c.decodeIfPresent(Double.self, forKey: .limitKnownSeconds) ?? 0
        excessSeconds = try c.decodeIfPresent(Double.self, forKey: .excessSeconds) ?? 0
        highExcessSeconds = try c.decodeIfPresent(Double.self, forKey: .highExcessSeconds) ?? 0
        radarHits = try c.decodeIfPresent([RadarHit].self, forKey: .radarHits) ?? []
        radarChecked = try c.decodeIfPresent(Bool.self, forKey: .radarChecked) ?? false
    }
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

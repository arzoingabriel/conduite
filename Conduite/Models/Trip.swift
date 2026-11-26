import Foundation
import SwiftData

/// Un trajet. Toutes les propriétés ont une valeur par défaut et les relations sont
/// optionnelles : indispensable pour une éventuelle synchronisation CloudKit.
@Model
final class Trip {
    var id: UUID = UUID()
    var startDate: Date = Date()
    var endDate: Date?
    /// Mètres.
    var distance: Double = 0
    /// Secondes (pauses manuelles exclues).
    var duration: TimeInterval = 0
    /// Secondes passées à plus de 3 km/h.
    var movingDuration: TimeInterval = 0
    /// km/h.
    var averageSpeed: Double = 0
    /// km/h.
    var maxSpeed: Double = 0
    /// Faux = « je n'étais pas conducteur » : le trajet est exclu des statistiques.
    var isDriver: Bool = true
    var transportRawValue: String = TransportKind.car.rawValue
    /// Confiance (0 à 1) de la détection « transport en commun ». Estimation, pas une certitude.
    var transitConfidence: Double = 0
    /// Vrai dès que l'utilisateur a tranché lui-même : la détection automatique n'y touche plus.
    var isModeUserSet: Bool = false
    /// Arrêts intermédiaires (feux, embouteillages, stations), hors stationnement final.
    var stopCount: Int = 0
    /// Secondes passées à la vitesse maximale (à 2 km/h près).
    var maxSpeedHoldSeconds: Double = 0
    /// Analyse détaillée (arrêts, routes, limitations…) au format JSON : voir `TripAnalysis`.
    var analysisJSON: String = ""
    /// Mètres de la distance totale reconstitués (perte de signal GPS) : une estimation.
    var estimatedMeters: Double = 0
    /// Lieux de départ et d'arrivée (lieux personnalisés), classement automatique corrigeable.
    var startPlaceID: UUID?
    var endPlaceID: UUID?
    var startPlaceName: String = ""
    var endPlaceName: String = ""
    var isPlaceUserSet: Bool = false
    /// Position où le téléphone était au repos juste avant le départ (voiture garée) : bien plus fiable que le premier
    /// point GPS, enregistré seulement une fois le véhicule déjà lancé. (0, 0) = inconnue.
    var originLatitude: Double = 0
    var originLongitude: Double = 0
    /// Mètres et secondes de conduite entre le coucher et le lever du soleil.
    var nightMeters: Double = 0
    var nightSeconds: Double = 0
    /// Tentatives d'interrogation des limitations (OpenStreetMap) : plafonnées pour respecter le serveur public.
    var roadAnalysisAttempts: Int = 0
    /// Trajectoire sous-échantillonnée (~40 points, JSON [[lat, lon]]) pour comparer rapidement les itinéraires.
    var routePathJSON: String = ""
    /// Indication discrète : écart avec la durée habituelle sur un trajet similaire (vide si sans objet).
    var habitNote: String = ""
    /// Part des positions de précision ≤ 10 m (-1 = non calculée) et nombre de pertes de signal :
    /// copiés hors du JSON d'analyse pour que les listes restent rapides.
    var gpsGoodFraction: Double = -1
    var gapCount: Int = 0
    /// Secondes en mouvement sur des routes à limitation connue, et secondes au-dessus de cette limitation :
    /// copiés hors du JSON d'analyse pour le bilan (pourcentage d'excès de vitesse).
    var limitKnownSeconds: Double = 0
    var excessSeconds: Double = 0
    var name: String = ""
    var isAutoDetected: Bool = false
    var isSynced: Bool = false
    var lastSyncAttempt: Date?
    /// Véhicule utilisé (l'inverse est déclaré dans `Vehicle`).
    var vehicle: Vehicle?

    @Relationship(deleteRule: .cascade, inverse: \LocationPoint.trip)
    var points: [LocationPoint]? = []

    @Relationship(deleteRule: .cascade, inverse: \DrivingEvent.trip)
    var events: [DrivingEvent]? = []

    init(startDate: Date = Date(), isAutoDetected: Bool = false) {
        self.startDate = startDate
        self.isAutoDetected = isAutoDetected
    }
}

extension Trip {
    var sortedPoints: [LocationPoint] {
        (points ?? []).sorted { $0.timestamp < $1.timestamp }
    }

    var sortedEvents: [DrivingEvent] {
        (events ?? []).sorted { $0.timestamp < $1.timestamp }
    }

    var transport: TransportKind {
        get { TransportKind(rawValue: transportRawValue) ?? .car }
        set { transportRawValue = newValue.rawValue }
    }

    var isFinished: Bool { endDate != nil }

    /// Vitesse moyenne en mouvement (km/h) : distance divisée par le temps réellement passé en mouvement.
    var averageMovingSpeed: Double {
        guard movingDuration > 0 else { return 0 }
        return distance / movingDuration * 3.6
    }

    /// Vitesse moyenne globale (km/h) : distance divisée par la durée totale.
    var averageOverallSpeed: Double {
        guard duration > 0 else { return 0 }
        return distance / duration * 3.6
    }

    var eventCount: Int { events?.count ?? 0 }

    /// Part du temps en mouvement passée au-dessus de la limitation (0 à 1), sur les routes à limitation connue.
    /// nil si les limitations n'ont pas été analysées ou ne couvrent que trop peu de temps.
    var excessShare: Double? {
        limitKnownSeconds >= 60 ? min(1, excessSeconds / limitKnownSeconds) : nil
    }

    var displayName: String {
        if !name.isEmpty { return name }
        return "Trajet du " + startDate.formatted(.dateTime.day().month(.wide))
    }

    /// Vitesse moyenne en km/h, avec ou sans les arrêts.
    func averageSpeed(excludingStops: Bool) -> Double {
        let seconds = (excludingStops && movingDuration > 0) ? movingDuration : duration
        guard seconds > 0 else { return 0 }
        return distance / seconds * 3.6
    }
}

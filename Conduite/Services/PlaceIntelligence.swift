import Foundation
import CoreLocation

struct GeoPoint: Hashable {
    let latitude: Double
    let longitude: Double
}

/// Résumé léger d'un trajet pour les comparaisons (aucune dépendance à SwiftData).
struct RouteSummary: Identifiable {
    let id: UUID
    let start: Date
    let end: Date
    let startPoint: GeoPoint
    let endPoint: GeoPoint
    /// Trajectoire sous-échantillonnée (≈ 40 points).
    let path: [GeoPoint]
    let distance: Double
    let duration: TimeInterval
    let averageMovingKmh: Double
    let maxKmh: Double
    let stopCount: Int
    let stoppedSeconds: Double
    let speedingCount: Int
}

enum RouteSimilarity {
    /// Rayon de tolérance entre deux itinéraires.
    static let tolerance: Double = 150
    static let threshold = 0.8

    static func meters(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        TripAnalyzer.distance(a.latitude, a.longitude, b.latitude, b.longitude)
    }

    /// Part des points de `a` situés à moins de `tolerance` mètres d'un point de `b` (trajectoire de `b` interpolée).
    private static func coverage(of a: [GeoPoint], by b: [GeoPoint]) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        let near = a.filter { p in b.contains { meters(p, $0) <= tolerance } }.count
        return Double(near) / Double(a.count)
    }

    /// 0 à 1 : deux trajets sont similaires si départ et arrivée coïncident et si les itinéraires se recouvrent.
    static func similarity(_ a: RouteSummary, _ b: RouteSummary) -> Double {
        guard meters(a.startPoint, b.startPoint) <= 400, meters(a.endPoint, b.endPoint) <= 400 else { return 0 }
        // Distances voisines (±35 %) : évite de comparer un détour à un trajet direct.
        guard a.distance > 0, b.distance > 0, abs(a.distance - b.distance) / max(a.distance, b.distance) <= 0.35 else { return 0 }
        return min(coverage(of: a.path, by: b.path), coverage(of: b.path, by: a.path))
    }

    static func similarTrips(to trip: RouteSummary, in all: [RouteSummary]) -> [RouteSummary] {
        all.filter { $0.id != trip.id && similarity(trip, $0) >= threshold }
    }

    /// Durée habituelle (médiane) sur au moins 3 trajets similaires.
    static func habitualDuration(for trip: RouteSummary, in all: [RouteSummary]) -> (median: TimeInterval, count: Int)? {
        let similar = similarTrips(to: trip, in: all)
        guard similar.count >= 3, let median = TripAnalyzer.median(similar.map(\.duration)) else { return nil }
        return (median, similar.count)
    }

    /// Phrase discrète pour la fin d'un trajet. Rien si l'écart est faible ou l'historique insuffisant.
    static func durationNote(for trip: RouteSummary, in all: [RouteSummary]) -> String? {
        guard let habitual = habitualDuration(for: trip, in: all) else { return nil }
        let diff = trip.duration - habitual.median
        let minutes = Int((abs(diff) / 60).rounded())
        guard minutes >= 3, abs(diff) / habitual.median >= 0.10 else { return nil }
        let unit = minutes > 1 ? "minutes" : "minute"
        return "Ce trajet a duré \(minutes) \(unit) de \(diff > 0 ? "plus" : "moins") que votre moyenne habituelle."
    }
}

enum RoundTrips {
    static let maxReturnDelay: TimeInterval = 18 * 3600
    static let proximity: Double = 400

    /// Trajet de retour (ou d'aller) associé : l'arrivée de l'un est le départ de l'autre, dans un délai raisonnable.
    static func partner(of trip: RouteSummary, in all: [RouteSummary]) -> RouteSummary? {
        func reverse(_ a: RouteSummary, _ b: RouteSummary) -> Bool {
            b.start > a.end && b.start.timeIntervalSince(a.end) <= maxReturnDelay
                && RouteSimilarity.meters(a.endPoint, b.startPoint) <= proximity
                && RouteSimilarity.meters(a.startPoint, b.endPoint) <= proximity
                && RouteSimilarity.meters(a.startPoint, a.endPoint) > 500    // une boucle n'est pas un aller-retour
        }
        let candidates = all.filter { $0.id != trip.id }
        let returns = candidates.filter { reverse(trip, $0) }.sorted { $0.start < $1.start }
        if let next = returns.first { return next }
        let outbound = candidates.filter { reverse($0, trip) }.sorted { $0.start > $1.start }
        return outbound.first
    }
}

struct DestinationSuggestion: Identifiable {
    var id: String { key }
    let key: String
    let latitude: Double
    let longitude: Double
    let visits: Int
    let distinctDays: Int
}

enum RecurringDestinations {
    static let radius: Double = 150
    static let minVisits = 3
    static let minDays = 3

    /// Destinations visitées régulièrement et pas encore enregistrées, hors celles déjà refusées.
    static func suggestions(arrivals: [(point: GeoPoint, date: Date)],
                            savedPlaces: [(point: GeoPoint, radius: Double)],
                            dismissed: [GeoPoint]) -> [DestinationSuggestion] {
        struct Cluster { var lat: Double; var lon: Double; var count: Int; var days: Set<DateComponents> }
        var clusters: [Cluster] = []
        let calendar = Calendar(identifier: .gregorian)

        for arrival in arrivals {
            if savedPlaces.contains(where: { RouteSimilarity.meters(arrival.point, $0.point) <= $0.radius }) { continue }
            let day = calendar.dateComponents([.year, .month, .day], from: arrival.date)
            if let index = clusters.firstIndex(where: {
                RouteSimilarity.meters(arrival.point, GeoPoint(latitude: $0.lat, longitude: $0.lon)) <= radius
            }) {
                let n = Double(clusters[index].count)
                clusters[index].lat = (clusters[index].lat * n + arrival.point.latitude) / (n + 1)
                clusters[index].lon = (clusters[index].lon * n + arrival.point.longitude) / (n + 1)
                clusters[index].count += 1
                clusters[index].days.insert(day)
            } else {
                clusters.append(Cluster(lat: arrival.point.latitude, lon: arrival.point.longitude, count: 1, days: [day]))
            }
        }

        return clusters
            .filter { $0.count >= minVisits && $0.days.count >= minDays }
            .filter { cluster in
                !dismissed.contains { RouteSimilarity.meters($0, GeoPoint(latitude: cluster.lat, longitude: cluster.lon)) <= radius }
            }
            .sorted { $0.count > $1.count }
            .map {
                DestinationSuggestion(key: String(format: "%.4f,%.4f", $0.lat, $0.lon),
                                      latitude: $0.lat, longitude: $0.lon,
                                      visits: $0.count, distinctDays: $0.days.count)
            }
    }
}

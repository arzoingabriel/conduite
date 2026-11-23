import Foundation
import SwiftData

extension Trip {
    /// Résumé léger pour les comparaisons, à partir des données déjà calculées.
    var routeSummary: RouteSummary? {
        let path = TripAnalyzer.decodePath(routePathJSON)
        guard let first = path.first, let last = path.last, let end = endDate else { return nil }
        return RouteSummary(id: id, start: startDate, end: end, startPoint: first, endPoint: last, path: path,
                            distance: distance, duration: duration,
                            averageMovingKmh: averageMovingSpeed, maxKmh: maxSpeed,
                            stopCount: stopCount,
                            stoppedSeconds: analysis.stops.filter { $0.kind != .parking }.reduce(0) { $0 + $1.duration },
                            speedingCount: analysis.speeding.count)
    }
}

/// Comparaisons entre trajets : durée habituelle, trajets similaires, aller-retour.
enum TripInsights {
    /// Trajets de conducteur en voiture, terminés, avec une trajectoire exploitable.
    static func summaries(_ trips: [Trip]) -> [RouteSummary] {
        trips.filter { $0.isFinished && $0.isDriver && $0.transport == .car }.compactMap(\.routeSummary)
    }

    /// Met à jour la phrase « durée habituelle » du trajet. Aucune notification, aucune rubrique dédiée.
    @MainActor
    static func refreshHabitNote(for trip: Trip, context: ModelContext) {
        let all = (try? context.fetch(FetchDescriptor<Trip>(predicate: #Predicate { $0.endDate != nil }))) ?? []
        guard let summary = trip.routeSummary, trip.isDriver else { trip.habitNote = ""; return }
        trip.habitNote = RouteSimilarity.durationNote(for: summary, in: summaries(all)) ?? ""
    }
}

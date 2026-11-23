import Foundation
import SwiftData

/// Actions utilisateur sur un trajet (conducteur / passager, fusion, suppression).
enum TripActions {
    @MainActor
    static func setDriver(_ isDriver: Bool, for trip: Trip, context: ModelContext) {
        trip.isDriver = isDriver
        // Votre choix prime : la détection automatique ne reclasse plus ce trajet.
        trip.isModeUserSet = true
        if isDriver { trip.transport = .car }
        trip.isSynced = false
        try? context.save()
        Task { await LocalSyncService.shared.syncPending() }
    }

    @MainActor
    static func delete(_ trip: Trip, context: ModelContext) {
        context.delete(trip)
        try? context.save()
    }

    /// Trajet qui démarre moins de 45 min après la fin de `trip` : candidat à la fusion.
    static func mergeCandidate(after trip: Trip, in trips: [Trip]) -> Trip? {
        guard let end = trip.endDate else { return nil }
        return trips
            .filter { $0.id != trip.id && $0.isFinished && $0.startDate >= end }
            .sorted { $0.startDate < $1.startDate }
            .first { $0.startDate.timeIntervalSince(end) <= 45 * 60 }
    }

    /// Reprise de circulation : un trajet qui démarre moins de 4 minutes après la fin du précédent, au même endroit,
    /// est la suite du même déplacement (arrêt prolongé, embouteillage). Renvoie le trajet qui subsiste.
    @MainActor
    static func autoMergeIfResumed(_ trip: Trip, context: ModelContext) -> Trip {
        guard trip.transport == .car, trip.isDriver, !trip.isModeUserSet,
              let firstPoint = trip.sortedPoints.first else { return trip }
        let tripID = trip.id
        let descriptor = FetchDescriptor<Trip>(predicate: #Predicate { $0.endDate != nil && $0.id != tripID })
        let candidates = ((try? context.fetch(descriptor)) ?? [])
            .filter { $0.transport == .car && $0.isDriver && !$0.isModeUserSet && $0.startDate < trip.startDate }
            .sorted { $0.startDate > $1.startDate }
        guard let previous = candidates.first, let end = previous.endDate,
              trip.startDate.timeIntervalSince(end) >= 0, trip.startDate.timeIntervalSince(end) <= 240,
              previous.vehicle?.id == trip.vehicle?.id,
              let lastPoint = previous.sortedPoints.last else { return trip }
        let gap = RouteSimilarity.meters(GeoPoint(latitude: lastPoint.latitude, longitude: lastPoint.longitude),
                                         GeoPoint(latitude: firstPoint.latitude, longitude: firstPoint.longitude))
        guard gap <= 300 else { return trip }
        merge(previous, with: trip, context: context)
        return previous
    }

    /// Rattache le second trajet au premier et recalcule les statistiques.
    @MainActor
    static func merge(_ first: Trip, with second: Trip, context: ModelContext) {
        for point in second.points ?? [] { point.trip = first }
        for event in second.events ?? [] { event.trip = first }
        first.endDate = second.endDate ?? first.endDate
        first.isSynced = false
        context.delete(second)
        first.name = first.name.isEmpty ? second.name : first.name
        TripMetrics.recompute(first)
        try? context.save()
        Task { await LocalSyncService.shared.syncPending() }
    }
}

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

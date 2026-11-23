import Foundation
import SwiftData

/// Classe automatiquement les départs et arrivées selon les lieux personnalisés.
/// La correction manuelle ne concerne que ce classement de lieux, pas les données du trajet.
enum PlaceClassifier {
    /// Lieu le plus proche dont le rayon contient le point.
    static func place(for point: GeoPoint, in places: [SavedPlace]) -> SavedPlace? {
        places
            .map { ($0, RouteSimilarity.meters(point, GeoPoint(latitude: $0.latitude, longitude: $0.longitude))) }
            .filter { $0.1 <= $0.0.radius }
            .min { $0.1 < $1.1 }?.0
    }

    static func apply(to trip: Trip, places: [SavedPlace]) {
        guard !trip.isPlaceUserSet else { return }
        let points = trip.sortedPoints
        guard let first = points.first, let last = points.last else { return }
        let start = place(for: GeoPoint(latitude: first.latitude, longitude: first.longitude), in: places)
        let end = place(for: GeoPoint(latitude: last.latitude, longitude: last.longitude), in: places)
        trip.startPlaceID = start?.id
        trip.startPlaceName = start?.name ?? ""
        trip.endPlaceID = end?.id
        trip.endPlaceName = end?.name ?? ""
    }

    /// Reclasse tous les trajets non corrigés (après ajout ou modification d'un lieu).
    @MainActor
    static func reclassifyAll(context: ModelContext) {
        let places = (try? context.fetch(FetchDescriptor<SavedPlace>())) ?? []
        let trips = (try? context.fetch(FetchDescriptor<Trip>(predicate: #Predicate { $0.endDate != nil }))) ?? []
        for trip in trips where !trip.isPlaceUserSet { apply(to: trip, places: places) }
        try? context.save()
    }
}

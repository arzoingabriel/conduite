import Foundation
import CoreLocation

/// Nomme un trajet à partir des lieux favoris, ou du nom de la ville (géocodage inverse).
@MainActor
enum TripNamer {
    static func autoName(_ trip: Trip, places: [SavedPlace]) async -> String {
        let points = trip.sortedPoints
        guard let first = points.first, let last = points.last else { return "" }

        let start = await label(latitude: first.latitude, longitude: first.longitude, places: places)
        let end = await label(latitude: last.latitude, longitude: last.longitude, places: places)

        switch (start.isEmpty, end.isEmpty) {
        case (true, true): return ""
        case (false, true): return "Depuis \(start)"
        case (true, false): return "Vers \(end)"
        case (false, false): return start == end ? "Trajet autour de \(start)" : "\(start) → \(end)"
        }
    }

    private static func label(latitude: Double, longitude: Double, places: [SavedPlace]) async -> String {
        let location = CLLocation(latitude: latitude, longitude: longitude)
        if let place = places.first(where: { $0.location.distance(from: location) <= $0.radius }) {
            return place.name
        }
        let placemarks = try? await CLGeocoder().reverseGeocodeLocation(location)
        guard let mark = placemarks?.first else { return "" }
        return mark.locality ?? mark.subLocality ?? mark.name ?? ""
    }
}

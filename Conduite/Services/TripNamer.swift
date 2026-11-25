import Foundation
import CoreLocation

/// Nomme un trajet : lieu enregistré (Domicile, Travail…) en priorité, sinon l'adresse précise (rue), sinon la ville.
@MainActor
enum TripNamer {
    static func autoName(_ trip: Trip, places: [SavedPlace]) async -> String {
        guard !trip.sortedPoints.isEmpty else { return "" }

        var start = trip.startPlaceName
        if start.isEmpty, let point = PlaceClassifier.startCandidates(of: trip).first {
            start = await address(latitude: point.latitude, longitude: point.longitude)
        }
        var end = trip.endPlaceName
        if end.isEmpty, let point = PlaceClassifier.endCandidates(of: trip).first {
            end = await address(latitude: point.latitude, longitude: point.longitude)
        }
        return name(start: start, end: end)
    }

    static func name(start: String, end: String) -> String {
        switch (start.isEmpty, end.isEmpty) {
        case (true, true): return ""
        case (false, true): return "Depuis \(start)"
        case (true, false): return "Vers \(end)"
        case (false, false): return start == end ? "Trajet autour de \(start)" : "\(start) → \(end)"
        }
    }

    /// Libellé d'une adresse : site connu, sinon rue (avec numéro), sinon quartier, sinon ville.
    static func label(of mark: CLPlacemark) -> String {
        if let site = mark.areasOfInterest?.first, !site.isEmpty { return site }
        if let street = mark.thoroughfare, !street.isEmpty {
            if let number = mark.subThoroughfare, !number.isEmpty { return "\(number) \(street)" }
            return street
        }
        return mark.subLocality ?? mark.locality ?? mark.name ?? ""
    }

    /// Géocodage inverse avec une seconde tentative : le service limite les requêtes rapprochées.
    private static func address(latitude: Double, longitude: Double) async -> String {
        let location = CLLocation(latitude: latitude, longitude: longitude)
        for attempt in 0..<2 {
            if let mark = (try? await CLGeocoder().reverseGeocodeLocation(location))?.first {
                return label(of: mark)
            }
            if attempt == 0 { try? await Task.sleep(nanoseconds: 1_500_000_000) }
        }
        return ""
    }
}

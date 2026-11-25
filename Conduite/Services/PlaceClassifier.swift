import Foundation
import SwiftData

/// Classe automatiquement les départs et arrivées selon les lieux personnalisés.
/// La correction manuelle ne concerne que ce classement de lieux, pas les données du trajet.
enum PlaceClassifier {
    /// Marge ajoutée au rayon du lieu : le trajet n'est détecté qu'après le démarrage (quelques dizaines de mètres)
    /// et le GPS dérive près des bâtiments. Mieux vaut « Domicile » à 250 m que le nom de la ville.
    static let slackMeters: Double = 120

    /// Lieu le plus proche dont le rayon contient le point.
    static func place(for point: GeoPoint, in places: [SavedPlace]) -> SavedPlace? {
        place(near: [point], in: places, slack: 0)
    }

    /// Lieu le plus proche de l'un des points candidats (position au repos, premier ou dernier point, stationnement…).
    static func place(near candidates: [GeoPoint], in places: [SavedPlace], slack: Double = slackMeters) -> SavedPlace? {
        var best: (place: SavedPlace, distance: Double)?
        for place in places {
            let center = GeoPoint(latitude: place.latitude, longitude: place.longitude)
            guard let d = candidates.map({ RouteSimilarity.meters($0, center) }).min(),
                  d <= place.radius + slack else { continue }
            if best == nil || d < best!.distance { best = (place, d) }
        }
        return best?.place
    }

    /// Points qui décrivent le départ : position au repos avant le trajet, puis les premières positions enregistrées.
    static func startCandidates(of trip: Trip) -> [GeoPoint] {
        let firsts = trip.sortedPoints.prefix(3).map { GeoPoint(latitude: $0.latitude, longitude: $0.longitude) }
        var result: [GeoPoint] = []
        if trip.originLatitude != 0 || trip.originLongitude != 0 {
            let origin = GeoPoint(latitude: trip.originLatitude, longitude: trip.originLongitude)
            // Un point de repos très éloigné du premier point est périmé (autre véhicule, transport) : on l'ignore.
            if let first = firsts.first, RouteSimilarity.meters(origin, first) > 800 {
                // ignoré
            } else {
                result.append(origin)
            }
        }
        return result + firsts
    }

    /// Points qui décrivent l'arrivée : stationnement estimé, puis les dernières positions enregistrées.
    static func endCandidates(of trip: Trip) -> [GeoPoint] {
        var result: [GeoPoint] = []
        if let parking = trip.analysis.parking {
            result.append(GeoPoint(latitude: parking.latitude, longitude: parking.longitude))
        }
        result += trip.sortedPoints.suffix(3).map { GeoPoint(latitude: $0.latitude, longitude: $0.longitude) }
        return result
    }

    static func apply(to trip: Trip, places: [SavedPlace]) {
        guard !trip.isPlaceUserSet else { return }
        let start = place(near: startCandidates(of: trip), in: places)
        let end = place(near: endCandidates(of: trip), in: places)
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

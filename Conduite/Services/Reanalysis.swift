import Foundation
import SwiftData

/// Remet d'aplomb, une seule fois par révision de l'algorithme, les classements automatiques déjà enregistrés
/// (mode de déplacement et lieux). Ne touche jamais aux choix de l'utilisateur ni aux mesures du trajet.
enum Reanalysis {
    static let revision = 2
    private static let key = "analysisRevision"

    @MainActor
    static func runIfNeeded(context: ModelContext) {
        let defaults = UserDefaults.standard
        guard defaults.integer(forKey: key) < revision else { return }

        let finished = (try? context.fetch(FetchDescriptor<Trip>(predicate: #Predicate { $0.endDate != nil }))) ?? []
        for trip in finished where !trip.isModeUserSet && trip.transport == .transit {
            let assessment = TripAnalyzer.transitAssessment(TripAnalyzer.samples(from: trip))
            trip.transitConfidence = assessment.confidence
            if !assessment.isTransit {
                trip.transport = .car
                trip.isDriver = true
            }
        }
        PlaceClassifier.reclassifyAll(context: context)   // enregistre aussi
        defaults.set(revision, forKey: key)
    }
}

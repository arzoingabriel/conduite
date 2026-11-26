import Foundation
import SwiftData

/// Analyse routière d'un trajet : types de route et dépassements de limitation, via OpenStreetMap (Overpass).
/// Les positions du trajet sont envoyées à ce service tiers : fonction désactivable dans les réglages.
@MainActor
enum RoadAnalysisService {
    /// Les serveurs publics tombent souvent en panne : on réessaie à l'ouverture de l'app et du trajet.
    static let maxAttempts = 8

    static func analyze(_ trip: Trip, context: ModelContext) async {
        guard AppSettings.roadAnalysis, trip.isFinished, trip.transport == .car,
              trip.roadAnalysisAttempts < maxAttempts, !trip.analysis.limitsChecked else { return }

        let samples = TripAnalyzer.samples(from: trip)
        guard samples.count >= 20 else { return }

        trip.roadAnalysisAttempts += 1
        do {
            let ways = try await OverpassClient.shared.fetchWays(for: samples)
            let result = await Task.detached(priority: .utility) {
                RoadAnalyzer.analyze(samples: samples, ways: ways)
            }.value

            var analysis = trip.analysis
            analysis.roads = result.roads
            analysis.speeding = result.speeding
            analysis.excessSpans = result.excessSpans
            analysis.limitKnownSeconds = result.limitKnownSeconds
            analysis.excessSeconds = result.excessSeconds
            analysis.highExcessSeconds = result.highExcessSeconds
            analysis.limitsChecked = true
            analysis.limitsNote = result.matchedFraction < 0.5
                ? "Couverture cartographique partielle : \(Int((result.matchedFraction * 100).rounded())) % du trajet a pu être rattaché à une route."
                : nil
            trip.analysis = analysis
            trip.limitKnownSeconds = result.limitKnownSeconds
            trip.excessSeconds = result.excessSeconds
            trip.isSynced = false
        } catch let error as URLError where
            [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotConnectToHost].contains(error.code) {
            // Hors connexion : ce n'est pas un échec du serveur, on ne consomme pas de tentative.
            trip.roadAnalysisAttempts -= 1
        } catch {
            // Serveurs occupés ou réponse invalide : nouvel essai plus tard, dans la limite des tentatives.
            var analysis = trip.analysis
            analysis.limitsNote = "Les serveurs d'OpenStreetMap ne répondent pas pour le moment (essai du \(Date().formatted(date: .abbreviated, time: .shortened))). Nouvel essai automatique."
            trip.analysis = analysis
        }
        try? context.save()
    }

    /// Reprend les trajets récents dont l'analyse n'a pas pu être faite (hors ligne, serveur occupé).
    static func retryPending(context: ModelContext) async {
        guard AppSettings.roadAnalysis else { return }
        let since = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
        let attemptsLimit = maxAttempts
        let descriptor = FetchDescriptor<Trip>(
            predicate: #Predicate { $0.endDate != nil && $0.startDate > since && $0.roadAnalysisAttempts < attemptsLimit },
            sortBy: [SortDescriptor(\.startDate, order: .reverse)])
        for trip in ((try? context.fetch(descriptor)) ?? []).prefix(5) where !trip.analysis.limitsChecked {
            await analyze(trip, context: context)
        }
    }
}

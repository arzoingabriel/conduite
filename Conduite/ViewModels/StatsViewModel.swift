import Foundation
import SwiftUI

enum StatsPeriod: String, CaseIterable, Identifiable {
    case week, month, all

    var id: String { rawValue }

    var label: String {
        switch self {
        case .week: return "7 jours"
        case .month: return "30 jours"
        case .all: return "Total"
        }
    }

    var days: Int? {
        switch self {
        case .week: return 7
        case .month: return 30
        case .all: return nil
        }
    }
}

struct StatsSummary {
    var count = 0
    var distance = 0.0
    var duration = 0.0
    var movingDuration = 0.0
    var maxSpeed = 0.0

    /// Vitesse moyenne globale (km/h) : distance / durée totale.
    var averageSpeed: Double {
        duration > 0 ? distance / duration * 3.6 : 0
    }

    /// Vitesse moyenne en mouvement (km/h) : distance / temps réellement passé en mouvement.
    var averageMovingSpeed: Double {
        movingDuration > 0 ? distance / movingDuration * 3.6 : 0
    }
}

struct WeekBucket: Identifiable {
    let id: Date
    let kilometers: Double
}

/// Calcule les statistiques globales. Seuls les trajets où vous étiez conducteur comptent
/// (les passagers et les transports en commun sont exclus). Aucun score, aucune note.
struct StatsViewModel {
    let allTrips: [Trip]

    /// `vehicleID` nil = tous les véhicules.
    init(trips: [Trip], vehicleID: UUID? = nil) {
        allTrips = trips.filter {
            $0.isFinished && $0.isDriver && (vehicleID == nil || $0.vehicle?.id == vehicleID)
        }
    }

    func trips(in period: StatsPeriod, offset: Int = 0) -> [Trip] {
        guard let days = period.days else { return offset == 0 ? allTrips : [] }
        let calendar = Calendar.current
        let end = calendar.date(byAdding: .day, value: -days * offset, to: Date()) ?? Date()
        let start = calendar.date(byAdding: .day, value: -days, to: end) ?? end
        return allTrips.filter { $0.startDate > start && $0.startDate <= end }
    }

    func summary(for period: StatsPeriod, offset: Int = 0) -> StatsSummary {
        summarize(trips(in: period, offset: offset))
    }

    private func summarize(_ trips: [Trip]) -> StatsSummary {
        var s = StatsSummary()
        s.count = trips.count
        s.distance = trips.reduce(0) { $0 + $1.distance }
        s.duration = trips.reduce(0) { $0 + $1.duration }
        s.movingDuration = trips.reduce(0) { $0 + $1.movingDuration }
        s.maxSpeed = trips.map(\.maxSpeed).max() ?? 0
        return s
    }

    /// Variation en % de la distance par rapport à la période précédente (nil si pas de comparaison possible).
    func distanceChange(for period: StatsPeriod) -> Double? {
        guard period != .all else { return nil }
        let current = summary(for: period).distance
        let previous = summary(for: period, offset: 1).distance
        guard previous > 0 else { return nil }
        return (current - previous) / previous * 100
    }

    var weeklyKilometers: [WeekBucket] {
        let calendar = Calendar.current
        var buckets: [Date: Double] = [:]
        for trip in allTrips {
            let week = calendar.dateInterval(of: .weekOfYear, for: trip.startDate)?.start ?? trip.startDate
            buckets[week, default: 0] += trip.distance / 1000
        }
        return buckets.map { WeekBucket(id: $0.key, kilometers: $0.value) }
            .sorted { $0.id < $1.id }
            .suffix(8)
            .map { $0 }
    }
}

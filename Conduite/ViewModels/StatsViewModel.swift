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
    var averageScore = 0.0
    var eventCount = 0

    var averageSpeed: Double {
        let seconds = AppSettings.excludeStops && movingDuration > 0 ? movingDuration : duration
        return seconds > 0 ? distance / seconds * 3.6 : 0
    }
}

struct ScorePoint: Identifiable {
    let id: Int
    let date: Date
    let score: Int
}

struct WeekBucket: Identifiable {
    let id: Date
    let kilometers: Double
}

struct Insight: Identifiable {
    enum Tone { case good, neutral, warning }
    let id = UUID()
    let icon: String
    let title: String
    let text: String
    let tone: Tone

    var color: Color {
        switch tone {
        case .good: return Theme.good
        case .neutral: return Theme.accent
        case .warning: return Theme.warn
        }
    }
}

struct Records {
    var bestScore: Int?
    var longestTripMeters: Double?
    var topSpeed: Double?
    var cleanStreak = 0
}

/// Calcule les statistiques globales. Seuls les trajets où vous étiez conducteur comptent.
struct StatsViewModel {
    let allTrips: [Trip]

    /// `vehicleID` nil = tous les véhicules.
    init(trips: [Trip], vehicleID: UUID? = nil) {
        allTrips = trips.filter {
            $0.isFinished && $0.isDriver && (vehicleID == nil || $0.vehicle?.id == vehicleID)
        }
    }

    // MARK: Bilan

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
        s.averageScore = trips.isEmpty ? 0 : Double(trips.reduce(0) { $0 + $1.safetyScore }) / Double(trips.count)
        s.eventCount = trips.reduce(0) { $0 + $1.eventCount }
        return s
    }

    /// Variation en % par rapport à la période précédente (nil si pas de comparaison possible).
    func distanceChange(for period: StatsPeriod) -> Double? {
        guard period != .all else { return nil }
        let current = summary(for: period).distance
        let previous = summary(for: period, offset: 1).distance
        guard previous > 0 else { return nil }
        return (current - previous) / previous * 100
    }

    func scoreChange(for period: StatsPeriod) -> Double? {
        guard period != .all else { return nil }
        let current = summary(for: period)
        let previous = summary(for: period, offset: 1)
        guard current.count > 0, previous.count > 0 else { return nil }
        return current.averageScore - previous.averageScore
    }

    // MARK: Graphiques

    var lastTenScores: [ScorePoint] {
        let last = Array(allTrips.sorted { $0.startDate < $1.startDate }.suffix(10))
        return last.enumerated().map { ScorePoint(id: $0.offset, date: $0.element.startDate, score: $0.element.safetyScore) }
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

    // MARK: Records

    var records: Records {
        var r = Records()
        r.bestScore = allTrips.map(\.safetyScore).max()
        r.longestTripMeters = allTrips.map(\.distance).max()
        r.topSpeed = allTrips.map(\.maxSpeed).max()
        for trip in allTrips.sorted(by: { $0.startDate > $1.startDate }) {
            if trip.eventCount == 0 { r.cleanStreak += 1 } else { break }
        }
        return r
    }

    // MARK: Conseils personnalisés

    var insights: [Insight] {
        var list: [Insight] = []
        let recent = trips(in: .month)
        guard recent.count >= 2 else {
            return [Insight(icon: "sparkles", title: "Bienvenue",
                            text: "Roulez quelques fois : des conseils personnalisés apparaîtront ici.", tone: .neutral)]
        }

        let events = recent.flatMap { $0.events ?? [] }
        let km = max(recent.reduce(0) { $0 + $1.distance } / 1000, 1)

        // Type d'événement dominant
        let grouped = Dictionary(grouping: events, by: \.type)
        if let top = grouped.max(by: { $0.value.count < $1.value.count }), top.value.count >= 3 {
            let advice: String
            switch top.key {
            case .hardBraking: advice = "Anticipez davantage et gardez plus de distance de sécurité."
            case .harshAcceleration: advice = "Appuyez plus progressivement sur l'accélérateur : c'est aussi plus économique."
            case .sharpTurn: advice = "Ralentissez avant d'entrer dans les virages."
            case .speedingPeak: advice = "Surveillez votre vitesse sur les grands axes."
            }
            list.append(Insight(icon: top.key.icon, title: "\(top.key.shortLabel) : point à travailler",
                                text: "\(top.value.count) événements ce mois-ci. \(advice)", tone: .warning))
        }

        // Moment de la journée le plus risqué
        if events.count >= 4 {
            let byHour = Dictionary(grouping: events) { Calendar.current.component(.hour, from: $0.timestamp) }
            if let worst = byHour.max(by: { $0.value.count < $1.value.count }), worst.value.count >= 3 {
                list.append(Insight(icon: "clock.fill", title: "Heure sensible",
                                    text: "La plupart des événements arrivent vers \(worst.key) h.", tone: .neutral))
            }
        }

        // Tendance du score
        if let change = scoreChange(for: .week) {
            if change >= 3 {
                list.append(Insight(icon: "arrow.up.right.circle.fill", title: "Vous progressez",
                                    text: "Score moyen en hausse de \(Fmt.number(change)) pts cette semaine.", tone: .good))
            } else if change <= -3 {
                list.append(Insight(icon: "arrow.down.right.circle.fill", title: "Score en baisse",
                                    text: "Score moyen en baisse de \(Fmt.number(abs(change))) pts cette semaine.", tone: .warning))
            }
        }

        // Éco-conduite (estimation d'après freinages et accélérations brusques)
        let harsh = events.filter { $0.type == .hardBraking || $0.type == .harshAcceleration }.count
        let per100 = Double(harsh) / km * 100
        let (label, tone): (String, Insight.Tone) = per100 < 2 ? ("bonne", .good) : (per100 < 6 ? ("moyenne", .neutral) : ("à améliorer", .warning))
        list.append(Insight(icon: "leaf.fill", title: "Éco-conduite \(label)",
                            text: "\(Fmt.number(per100, 1)) freinages/accélérations brusques pour 100 km (estimation).", tone: tone))

        if list.count == 1, events.isEmpty {
            list.insert(Insight(icon: "checkmark.seal.fill", title: "Conduite irréprochable",
                                text: "Aucun événement dangereux ces 30 derniers jours.", tone: .good), at: 0)
        }
        return list
    }
}

import Foundation
import CoreLocation

enum ScoreCalculator {
    /// Au-delà de cette distance, les pénalités sont diluées (rapportées à la distance parcourue).
    static let referenceKm = 15.0

    /// Part de 100 ; -5 pts par événement modéré, -10 pts par événement sévère.
    /// Sur un trajet de plus de 15 km, la pénalité totale est ramenée à 15 km.
    static func score(severities: [EventSeverity], distanceMeters: Double) -> Int {
        let penalty = severities.reduce(0.0) { $0 + $1.penalty }
        let km = distanceMeters / 1000
        let factor = km <= referenceKm ? 1.0 : referenceKm / km
        let value = 100 - penalty * factor
        return max(0, min(100, Int(value.rounded())))
    }

    static func score(for trip: Trip) -> Int {
        score(severities: (trip.events ?? []).map(\.severity), distanceMeters: trip.distance)
    }
}

/// Recalcule les métriques d'un trajet à partir de ses points (récupération après crash, fusion, simulation).
enum TripMetrics {
    static func recompute(_ trip: Trip) {
        let pts = trip.sortedPoints
        var dist = 0.0
        var moving = 0.0

        if pts.count > 1 {
            for i in 1..<pts.count {
                let a = pts[i - 1]
                let b = pts[i]
                let dt = b.timestamp.timeIntervalSince(a.timestamp)
                guard dt > 0, dt < 30 else { continue }
                let d = CLLocation(latitude: a.latitude, longitude: a.longitude)
                    .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
                if d / dt < 90, b.speed >= 1.8 { dist += d }
                if b.speed >= 3 { moving += dt }
            }
        }

        let end = trip.endDate ?? pts.last?.timestamp ?? trip.startDate
        trip.distance = dist
        trip.duration = max(0, end.timeIntervalSince(trip.startDate))
        trip.movingDuration = min(moving, trip.duration)
        trip.maxSpeed = pts.map(\.speed).max() ?? 0
        trip.averageSpeed = trip.averageSpeed(excludingStops: AppSettings.excludeStops)
        trip.safetyScore = ScoreCalculator.score(for: trip)
    }
}

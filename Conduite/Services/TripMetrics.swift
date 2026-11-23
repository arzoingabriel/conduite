import Foundation
import CoreLocation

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
        // Temps en mouvement : tout sauf les arrêts détectés (phases de conduite).
        let phaseMoving = AnalysisEngine.movingSeconds(TripAnalyzer.samples(from: trip))
        trip.movingDuration = min(phaseMoving > 0 ? phaseMoving : moving, trip.duration)
        trip.maxSpeed = pts.map(\.speed).max() ?? 0
        trip.averageSpeed = trip.averageSpeed(excludingStops: AppSettings.excludeStops)
        TripAnalyzer.apply(to: trip)
    }
}

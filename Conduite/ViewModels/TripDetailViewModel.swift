import SwiftUI
import MapKit
import Observation

struct ChartSample: Identifiable {
    let id: Int
    let date: Date
    let speed: Double
    let coordinate: CLLocationCoordinate2D
}

struct RouteSegment: Identifiable {
    let id: Int
    let coordinates: [CLLocationCoordinate2D]
    let band: SpeedBand
}

struct EventMark: Identifiable {
    let id: UUID
    let event: DrivingEvent
    let coordinate: CLLocationCoordinate2D
    let speed: Double
}

/// Prépare les données d'un trajet pour la carte (tracé coloré) et le graphique de vitesse.
@Observable
final class TripDetailViewModel {
    let trip: Trip
    private(set) var samples: [ChartSample] = []
    private(set) var segments: [RouteSegment] = []
    private(set) var eventMarks: [EventMark] = []
    private(set) var mapRect: MKMapRect?
    private(set) var startCoordinate: CLLocationCoordinate2D?
    private(set) var endCoordinate: CLLocationCoordinate2D?

    init(trip: Trip) {
        self.trip = trip
        rebuild()
    }

    func rebuild() {
        let points = trip.sortedPoints
        let limit = AppSettings.speedLimit

        samples = Self.downsample(points, maxCount: 300).enumerated().map { index, p in
            ChartSample(id: index, date: p.timestamp, speed: p.speed, coordinate: p.coordinate)
        }

        let route = Self.downsample(points, maxCount: 500)
        startCoordinate = route.first?.coordinate
        endCoordinate = route.last?.coordinate
        segments = Self.buildSegments(route, limit: limit)
        mapRect = Self.boundingRect(route.map(\.coordinate) + trip.sortedEvents.map(\.coordinate))

        eventMarks = trip.sortedEvents.map { event in
            let nearest = samples.min { abs($0.date.timeIntervalSince(event.timestamp)) < abs($1.date.timeIntervalSince(event.timestamp)) }
            let speed = event.type == .speedingPeak ? event.value : (nearest?.speed ?? 0)
            return EventMark(id: event.id, event: event, coordinate: event.coordinate, speed: speed)
        }
    }

    // MARK: - Calculs

    private static func downsample(_ points: [LocationPoint], maxCount: Int) -> [LocationPoint] {
        guard points.count > maxCount else { return points }
        let step = Double(points.count - 1) / Double(maxCount - 1)
        return (0..<maxCount).map { points[Int((Double($0) * step).rounded())] }
    }

    private static func buildSegments(_ route: [LocationPoint], limit: Double) -> [RouteSegment] {
        var result: [RouteSegment] = []
        var current: [CLLocationCoordinate2D] = []
        var currentBand: SpeedBand?

        for point in route {
            let band = SpeedBand.from(point.speed, limit: limit)
            if currentBand == nil { currentBand = band }
            if band != currentBand {
                current.append(point.coordinate)
                if let previousBand = currentBand, current.count > 1 {
                    result.append(RouteSegment(id: result.count, coordinates: current, band: previousBand))
                }
                current = [point.coordinate]
                currentBand = band
            } else {
                current.append(point.coordinate)
            }
        }
        if let band = currentBand, current.count > 1 {
            result.append(RouteSegment(id: result.count, coordinates: current, band: band))
        }
        return result
    }

    private static func boundingRect(_ coordinates: [CLLocationCoordinate2D]) -> MKMapRect? {
        guard !coordinates.isEmpty else { return nil }
        var rect = MKMapRect.null
        for coordinate in coordinates {
            let point = MKMapPoint(coordinate)
            rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 0, height: 0))
        }
        let padX = max(rect.width * 0.2, 400)
        let padY = max(rect.height * 0.2, 400)
        return rect.insetBy(dx: -padX, dy: -padY)
    }
}

import SwiftUI
import MapKit
import Observation

struct ChartSample: Identifiable {
    let id: Int
    let date: Date
    let speed: Double
    let coordinate: CLLocationCoordinate2D
}

/// Niveau d'excès de vitesse d'un tronçon : vert (aucun), orange (moins de 20 km/h au-dessus), rouge (20 km/h ou plus).
enum ExcessLevel {
    case none, moderate, high

    var color: Color {
        switch self {
        case .none: return Theme.good
        case .moderate: return Theme.warn
        case .high: return Theme.bad
        }
    }
}

struct RouteSegment: Identifiable {
    let id: Int
    let coordinates: [CLLocationCoordinate2D]
    let level: ExcessLevel
}

struct EventMark: Identifiable {
    let id: UUID
    let event: DrivingEvent
    let coordinate: CLLocationCoordinate2D
    let speed: Double
}

struct StopMark: Identifiable {
    let id: UUID
    let record: StopRecord
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: record.latitude, longitude: record.longitude) }
}

struct GapSegment: Identifiable {
    let id: UUID
    let from: CLLocationCoordinate2D
    let to: CLLocationCoordinate2D
    let record: GapRecord
}

struct SpeedingMark: Identifiable {
    let id: UUID
    let record: SpeedingRecord
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: record.latitude, longitude: record.longitude) }
}

/// Position du véhicule à un instant donné (relecture, sélection).
struct ReplayPoint {
    let time: Date
    let coordinate: CLLocationCoordinate2D
    let speedKmh: Double
    /// Vrai si l'instant tombe dans une perte de signal : la position est interpolée, pas mesurée.
    let isEstimated: Bool
}

/// Prépare les données d'un trajet pour la carte, le graphique, la relecture et les analyses.
/// La synchronisation carte/graphique s'appuie sur les horodatages, jamais sur des indices de tableau.
@Observable
final class TripDetailViewModel {
    let trip: Trip
    private(set) var analysis = TripAnalysis()
    private(set) var track: [TrackSample] = []
    private(set) var samples: [ChartSample] = []
    private(set) var segments: [RouteSegment] = []
    private(set) var gapSegments: [GapSegment] = []
    private(set) var eventMarks: [EventMark] = []
    private(set) var mapRect: MKMapRect?
    private(set) var startCoordinate: CLLocationCoordinate2D?
    private(set) var endCoordinate: CLLocationCoordinate2D?
    private(set) var startTime = Date()
    private(set) var endTime = Date()

    init(trip: Trip) {
        self.trip = trip
        rebuild()
    }

    var parkingCoordinate: CLLocationCoordinate2D? {
        analysis.parking.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
    }

    func rebuild() {
        analysis = trip.analysis
        let points = trip.sortedPoints
        track = points.map {
            TrackSample(time: $0.timestamp, latitude: $0.latitude, longitude: $0.longitude,
                        speedKmh: $0.speed, accuracy: $0.horizontalAccuracy)
        }
        startTime = track.first?.time ?? trip.startDate
        endTime = track.last?.time ?? (trip.endDate ?? trip.startDate)

        samples = Self.downsample(points, maxCount: 300).enumerated().map { index, p in
            ChartSample(id: index, date: p.timestamp, speed: p.speed, coordinate: p.coordinate)
        }

        let route = Self.downsample(points, maxCount: 600)
        startCoordinate = route.first?.coordinate
        endCoordinate = route.last?.coordinate
        segments = Self.buildSegments(route, spans: analysis.excessSpans)

        gapSegments = analysis.gaps.map {
            GapSegment(id: $0.id,
                       from: CLLocationCoordinate2D(latitude: $0.fromLatitude, longitude: $0.fromLongitude),
                       to: CLLocationCoordinate2D(latitude: $0.toLatitude, longitude: $0.toLongitude), record: $0)
        }
        // Carte épurée : seuls les virages gardent une pastille ronde (le stationnement a son propre repère).
        eventMarks = trip.sortedEvents.filter { $0.type == .sharpTurn }.map { event in
            let speed = event.type == .speedingPeak ? event.value : (event.speedKmh > 0 ? event.speedKmh : (nearestSample(to: event.timestamp)?.speedKmh ?? 0))
            return EventMark(id: event.id, event: event, coordinate: event.coordinate, speed: speed)
        }

        var coordinates = route.map(\.coordinate) + trip.sortedEvents.map(\.coordinate)
        if let parking = parkingCoordinate { coordinates.append(parking) }
        mapRect = Self.boundingRect(coordinates)
    }

    // MARK: - Position à un instant (interpolation sur les horodatages)

    private func nearestSample(to date: Date) -> TrackSample? {
        track.min { abs($0.time.timeIntervalSince(date)) < abs($1.time.timeIntervalSince(date)) }
    }

    func point(at date: Date) -> ReplayPoint? {
        guard let first = track.first, let last = track.last else { return nil }
        if date <= first.time { return ReplayPoint(time: first.time, coordinate: Self.coordinate(first), speedKmh: first.speedKmh, isEstimated: false) }
        if date >= last.time { return ReplayPoint(time: last.time, coordinate: Self.coordinate(last), speedKmh: last.speedKmh, isEstimated: false) }

        // Recherche dichotomique de l'intervalle [a, b] contenant `date`.
        var low = 0, high = track.count - 1
        while high - low > 1 {
            let mid = (low + high) / 2
            if track[mid].time <= date { low = mid } else { high = mid }
        }
        let a = track[low], b = track[high]
        let span = b.time.timeIntervalSince(a.time)
        let f = span > 0 ? date.timeIntervalSince(a.time) / span : 0
        return ReplayPoint(time: date,
                           coordinate: CLLocationCoordinate2D(latitude: a.latitude + (b.latitude - a.latitude) * f,
                                                              longitude: a.longitude + (b.longitude - a.longitude) * f),
                           speedKmh: a.speedKmh + (b.speedKmh - a.speedKmh) * f,
                           isEstimated: span >= AnalysisEngine.minGap)
    }

    /// Instant du trajet dont la position est la plus proche du point touché sur la carte.
    func nearestTime(to coordinate: CLLocationCoordinate2D) -> Date? {
        let mx = 111_320 * cos(coordinate.latitude * .pi / 180)
        var best: (time: Date, d: Double)?
        for s in track {
            let dx = (s.longitude - coordinate.longitude) * mx
            let dy = (s.latitude - coordinate.latitude) * 110_540
            let d = dx * dx + dy * dy
            if best == nil || d < best!.d { best = (s.time, d) }
        }
        return best?.time
    }

    func events(near date: Date, window: TimeInterval = 4) -> [EventMark] {
        eventMarks.filter { abs($0.event.timestamp.timeIntervalSince(date)) <= window }
    }

    func speeding(at date: Date) -> SpeedingRecord? {
        analysis.speeding.first { date >= $0.start.addingTimeInterval(-1) && date <= $0.end.addingTimeInterval(1) }
    }

    private static func coordinate(_ s: TrackSample) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: s.latitude, longitude: s.longitude)
    }

    // MARK: - Calculs

    private static func downsample(_ points: [LocationPoint], maxCount: Int) -> [LocationPoint] {
        guard points.count > maxCount else { return points }
        let step = Double(points.count - 1) / Double(maxCount - 1)
        return (0..<maxCount).map { points[Int((Double($0) * step).rounded())] }
    }

    /// Niveau d'excès à un instant donné (une marge d'une seconde de chaque côté d'une période).
    static func level(at date: Date, spans: [ExcessSpan]) -> ExcessLevel {
        var level = ExcessLevel.none
        for span in spans where date >= span.start.addingTimeInterval(-1) && date <= span.end.addingTimeInterval(1) {
            if span.isHigh { return .high }
            level = .moderate
        }
        return level
    }

    /// Découpe le tracé en tronçons de couleur constante : vert, orange ou rouge selon les périodes d'excès.
    static func buildSegments(_ route: [LocationPoint], spans: [ExcessSpan]) -> [RouteSegment] {
        var result: [RouteSegment] = []
        var current: [CLLocationCoordinate2D] = []
        var currentLevel: ExcessLevel?

        for point in route {
            let level = spans.isEmpty ? .none : level(at: point.timestamp, spans: spans)
            if currentLevel == nil { currentLevel = level }
            if level != currentLevel {
                current.append(point.coordinate)
                if let previous = currentLevel, current.count > 1 {
                    result.append(RouteSegment(id: result.count, coordinates: current, level: previous))
                }
                current = [point.coordinate]
                currentLevel = level
            } else {
                current.append(point.coordinate)
            }
        }
        if let level = currentLevel, current.count > 1 {
            result.append(RouteSegment(id: result.count, coordinates: current, level: level))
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

/// Lecture animée du trajet : avance dans le temps réel des horodatages, à 1×, 2× ou 4×.
@Observable
final class ReplayController {
    private(set) var time: Date
    private(set) var isPlaying = false
    private(set) var multiplier: Double = 1
    let start: Date
    let end: Date
    @ObservationIgnored private var task: Task<Void, Never>?

    init(start: Date, end: Date) {
        self.start = start
        self.end = max(end, start)
        self.time = start
    }

    var duration: TimeInterval { end.timeIntervalSince(start) }
    var fraction: Double { duration > 0 ? time.timeIntervalSince(start) / duration : 0 }

    func seek(to date: Date) {
        time = min(max(date, start), end)
    }

    func seek(fraction: Double) {
        seek(to: start.addingTimeInterval(duration * min(max(fraction, 0), 1)))
    }

    func step(seconds: TimeInterval) { seek(to: time.addingTimeInterval(seconds)) }

    func cycleSpeed() { multiplier = multiplier == 1 ? 2 : (multiplier == 2 ? 4 : 1) }

    func toggle() { isPlaying ? pause() : play() }

    func play() {
        guard duration > 0 else { return }
        if time >= end { time = start }
        isPlaying = true
        task?.cancel()
        task = Task { @MainActor [weak self] in
            while let self, self.isPlaying, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 50_000_000)
                self.time = self.time.addingTimeInterval(0.05 * self.multiplier)
                if self.time >= self.end {
                    self.time = self.end
                    self.isPlaying = false
                }
            }
        }
    }

    func pause() {
        isPlaying = false
        task?.cancel()
    }

    deinit { task?.cancel() }
}

import Foundation
import CoreLocation

/// Fonctions d'analyse pures (sans base de données) : testables et réutilisables par tous les écrans et exports.
enum AnalysisEngine {

    // MARK: - Plages de vitesse

    /// Bornes basses des plages : <30, 30-50, 50-90, 90-110, 110-130, ≥130 km/h.
    static let bandEdges: [Double] = [30, 50, 90, 110, 130]

    static func bandIndex(for kmh: Double) -> Int {
        bandEdges.firstIndex { kmh < $0 } ?? bandEdges.count
    }

    /// Secondes passées dans chaque plage de vitesse (arrêts compris dans la première).
    static func speedBandSeconds(_ samples: [TrackSample]) -> [Double] {
        var result = [Double](repeating: 0, count: bandEdges.count + 1)
        guard samples.count > 1 else { return result }
        for index in 1..<samples.count {
            let dt = samples[index].time.timeIntervalSince(samples[index - 1].time)
            guard dt > 0, dt <= 2.5 else { continue }
            result[bandIndex(for: samples[index].speedKmh)] += dt
        }
        return result
    }

    // MARK: - Pertes de signal

    static let minGap: TimeInterval = 8
    static let maxGap: TimeInterval = 15 * 60

    /// Coupures de mesure. La reconstitution est une ligne droite : une estimation prudente, jamais une trace exacte.
    static func gaps(_ samples: [TrackSample]) -> [GapRecord] {
        guard samples.count > 1 else { return [] }
        var result: [GapRecord] = []
        for index in 1..<samples.count {
            let a = samples[index - 1]
            let b = samples[index]
            let dt = b.time.timeIntervalSince(a.time)
            guard dt >= minGap, dt <= maxGap else { continue }
            let meters = TripAnalyzer.distance(a.latitude, a.longitude, b.latitude, b.longitude)
            // Véhicule resté sur place : c'est un arrêt (compté ailleurs), pas une perte de signal.
            if meters < 50, a.speedKmh < TripAnalyzer.stopSpeedKmh, b.speedKmh < TripAnalyzer.stopSpeedKmh { continue }
            let plausible = meters / dt <= 60          // 216 km/h maximum
            result.append(GapRecord(id: UUID(), start: a.time, end: b.time,
                                    fromLatitude: a.latitude, fromLongitude: a.longitude,
                                    toLatitude: b.latitude, toLongitude: b.longitude,
                                    estimatedMeters: plausible ? meters : 0, isPlausible: plausible))
        }
        return result
    }

    // MARK: - Classement des arrêts

    /// Distingue feu, embouteillage, arrêt temporaire, pause et stationnement final.
    static func classifyStops(_ stops: [StopInfo], samples: [TrackSample]) -> [StopRecord] {
        guard let first = samples.first?.time, let last = samples.last?.time else { return [] }
        // Seuls les arrêts en cours de route comptent pour reconnaître un embouteillage.
        let intermediate = stops.filter {
            $0.start > first.addingTimeInterval(5) && $0.end < last.addingTimeInterval(-5)
        }
        return stops.map { stop in
            let isFinal = stop.end >= last.addingTimeInterval(-5)
            let isInitial = stop.start <= first.addingTimeInterval(5)
            let kind: StopKind
            if isFinal && !isInitial {
                kind = .parking
            } else if isInitial {
                kind = .temporary
            } else {
                // Embouteillage : au moins 3 arrêts dans un rayon de 600 m et une fenêtre de 10 min.
                let cluster = intermediate.filter {
                    abs($0.start.timeIntervalSince(stop.start)) <= 600
                        && TripAnalyzer.distance($0.latitude, $0.longitude, stop.latitude, stop.longitude) <= 600
                }
                if stop.duration > 600 { kind = .pause }
                else if cluster.count >= 3 && stop.duration <= 240 { kind = .jam }
                else if stop.duration > 90 { kind = .temporary }
                else { kind = .trafficLight }
            }
            return StopRecord(id: stop.id, start: stop.start, end: stop.end,
                              latitude: stop.latitude, longitude: stop.longitude, kind: kind)
        }
    }

    // MARK: - Stationnement

    /// Position de stationnement la plus fiable : moyenne pondérée (1/précision²) des positions stables de la fin,
    /// après rejet des valeurs aberrantes. Précision estimée et confiance sont fournies, jamais promises centimétriques.
    static func parking(_ samples: [TrackSample]) -> ParkingRecord? {
        // Fenêtre immobile finale : positions consécutives à l'arrêt, en partant de la fin.
        var window: [TrackSample] = []
        for sample in samples.reversed() {
            if sample.speedKmh < TripAnalyzer.stopSpeedKmh { window.append(sample) } else { break }
        }
        window.reverse()
        guard window.count >= 3,
              let start = window.first?.time, let end = window.last?.time,
              end.timeIntervalSince(start) >= 15 else { return nil }

        func centroid(_ pts: [TrackSample]) -> (lat: Double, lon: Double, sigma: Double) {
            var sw = 0.0, slat = 0.0, slon = 0.0
            for p in pts {
                let w = 1 / pow(max(p.accuracy, 3), 2)
                sw += w; slat += w * p.latitude; slon += w * p.longitude
            }
            return (slat / sw, slon / sw, (1 / sw).squareRoot())
        }

        var c = centroid(window)
        // Rejet des aberrations (sauts GPS, repli Wi-Fi) : > 2,5 × médiane des distances, avec un plancher de 25 m.
        let dists = window.map { TripAnalyzer.distance($0.latitude, $0.longitude, c.lat, c.lon) }
        let med = TripAnalyzer.median(dists) ?? 0
        let limit = max(25, 2.5 * med)
        let kept = zip(window, dists).filter { $0.1 <= limit }.map(\.0)
        guard kept.count >= 3 else { return nil }
        c = centroid(kept)

        let spread = (kept.map {
            pow(TripAnalyzer.distance($0.latitude, $0.longitude, c.lat, c.lon), 2)
        }.reduce(0, +) / Double(kept.count)).squareRoot()
        let accuracy = max(c.sigma, spread, 2)

        let countFactor = min(1, Double(kept.count) / 10)
        let accuracyFactor: Double
        switch accuracy {
        case ..<5: accuracyFactor = 1
        case ..<10: accuracyFactor = 0.8
        case ..<20: accuracyFactor = 0.5
        default: accuracyFactor = 0.25
        }
        return ParkingRecord(latitude: c.lat, longitude: c.lon, date: start,
                             accuracyMeters: accuracy, confidence: countFactor * accuracyFactor, fixCount: kept.count)
    }

    // MARK: - Qualité du GPS

    static func quality(_ samples: [TrackSample]) -> (goodFraction: Double, meanAccuracy: Double) {
        guard !samples.isEmpty else { return (0, 0) }
        let good = samples.filter { $0.accuracy <= 10 }.count
        let mean = samples.map(\.accuracy).reduce(0, +) / Double(samples.count)
        return (Double(good) / Double(samples.count), mean)
    }

    // MARK: - Phases (usage interne : améliorent les calculs, aucune section dédiée dans l'interface)

    enum Phase: String { case start, moving, stopped, resume, parked }

    /// Découpe le trajet en phases : démarrage, circulation, arrêt, reprise, stationnement final.
    static func phases(_ samples: [TrackSample]) -> [(phase: Phase, start: Date, end: Date)] {
        guard samples.count > 1 else { return [] }
        let stops = TripAnalyzer.stops(in: samples)
        let last = samples.last!.time
        var result: [(phase: Phase, start: Date, end: Date)] = []
        var cursor = samples.first!.time
        var firstMotion = true

        func addMoving(until end: Date) {
            guard end > cursor else { return }
            if firstMotion {
                let startEnd = min(end, cursor.addingTimeInterval(10))
                result.append((.start, cursor, startEnd))
                if end > startEnd { result.append((.moving, startEnd, end)) }
                firstMotion = false
            } else {
                let resumeEnd = min(end, cursor.addingTimeInterval(10))
                result.append((.resume, cursor, resumeEnd))
                if end > resumeEnd { result.append((.moving, resumeEnd, end)) }
            }
        }

        for stop in stops {
            if stop.start > cursor { addMoving(until: stop.start) }
            let isFinal = stop.end >= last.addingTimeInterval(-5)
            result.append((isFinal ? .parked : .stopped, stop.start, stop.end))
            cursor = stop.end
        }
        if last > cursor { addMoving(until: last) }
        return result
    }

    /// Temps réellement passé en mouvement : tout sauf les arrêts et le stationnement.
    static func movingSeconds(_ samples: [TrackSample]) -> TimeInterval {
        phases(samples).filter { $0.phase != .stopped && $0.phase != .parked }
            .reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }
    }

    // MARK: - Analyse complète

    /// Toutes les analyses qui ne dépendent pas du réseau.
    static func fullAnalysis(_ samples: [TrackSample]) -> TripAnalysis {
        var analysis = TripAnalysis()
        analysis.stops = classifyStops(TripAnalyzer.stops(in: samples), samples: samples)
        let found = gaps(samples)
        analysis.gaps = found
        analysis.estimatedMeters = found.reduce(0) { $0 + $1.estimatedMeters }
        analysis.speedBandSeconds = speedBandSeconds(samples)
        analysis.parking = parking(samples)
        let q = quality(samples)
        analysis.gpsGoodFraction = q.goodFraction
        analysis.meanAccuracyMeters = q.meanAccuracy
        let n = night(samples)
        analysis.nightMeters = n.meters
        analysis.nightSeconds = n.seconds
        return analysis
    }

    // MARK: - Nuit

    /// Distance et durée parcourues entre le coucher et le lever du soleil (au lieu et à l'heure de chaque tronçon).
    static func night(_ samples: [TrackSample]) -> (meters: Double, seconds: Double) {
        guard samples.count > 1 else { return (0, 0) }
        var meters = 0.0, seconds = 0.0
        for index in 1..<samples.count {
            let a = samples[index - 1], b = samples[index]
            let dt = b.time.timeIntervalSince(a.time)
            guard dt > 0, dt <= 30 else { continue }
            let mid = a.time.addingTimeInterval(dt / 2)
            let lat = (a.latitude + b.latitude) / 2, lon = (a.longitude + b.longitude) / 2
            guard !SolarCalculator.isDaylight(at: mid, latitude: lat, longitude: lon) else { continue }
            seconds += dt
            if b.speedKmh >= 1.8 {
                meters += TripAnalyzer.distance(a.latitude, a.longitude, b.latitude, b.longitude)
            }
        }
        return (meters, seconds)
    }
}

/// Lever et coucher du soleil (algorithme « Almanac for Computers », précision de quelques minutes).
enum SolarCalculator {
    private static func rad(_ d: Double) -> Double { d * .pi / 180 }
    private static func deg(_ r: Double) -> Double { r * 180 / .pi }
    private static func norm(_ value: Double, _ range: Double) -> Double {
        let r = value.truncatingRemainder(dividingBy: range)
        return r < 0 ? r + range : r
    }

    /// Heure UT (en heures décimales) de l'événement pour le jour UTC donné.
    private static func eventHour(year: Int, month: Int, day: Int, latitude: Double, longitude: Double, rising: Bool) -> Double? {
        let n1 = floor(275.0 * Double(month) / 9)
        let n2 = floor(Double(month + 9) / 12)
        let n3 = 1 + floor((Double(year) - 4 * floor(Double(year) / 4) + 2) / 3)
        let n = n1 - n2 * n3 + Double(day) - 30
        let lngHour = longitude / 15
        let t = n + ((rising ? 6.0 : 18.0) - lngHour) / 24
        let m = 0.9856 * t - 3.289
        let l = norm(m + 1.916 * sin(rad(m)) + 0.020 * sin(rad(2 * m)) + 282.634, 360)
        var ra = norm(deg(atan(0.91764 * tan(rad(l)))), 360)
        ra += floor(l / 90) * 90 - floor(ra / 90) * 90
        ra /= 15
        let sinDec = 0.39782 * sin(rad(l))
        let cosDec = cos(asin(sinDec))
        let cosH = (cos(rad(90.833)) - sinDec * sin(rad(latitude))) / (cosDec * cos(rad(latitude)))
        guard cosH <= 1, cosH >= -1 else { return nil }   // soleil de minuit ou nuit polaire
        let h = (rising ? 360 - deg(acos(cosH)) : deg(acos(cosH))) / 15
        let localT = h + ra - 0.06571 * t - 6.622
        return norm(localT - lngHour, 24)
    }

    /// Lever et coucher (UTC) pour le jour UTC contenant `date`.
    static func sunriseSunset(on date: Date, latitude: Double, longitude: Double) -> (sunrise: Date, sunset: Date)? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        guard let y = c.year, let mo = c.month, let d = c.day,
              let rise = eventHour(year: y, month: mo, day: d, latitude: latitude, longitude: longitude, rising: true),
              let set = eventHour(year: y, month: mo, day: d, latitude: latitude, longitude: longitude, rising: false),
              let midnight = calendar.date(from: DateComponents(year: y, month: mo, day: d)) else { return nil }
        let sunrise = midnight.addingTimeInterval(rise * 3600)
        var sunset = midnight.addingTimeInterval(set * 3600)
        if sunset < sunrise { sunset = sunset.addingTimeInterval(86_400) }
        return (sunrise, sunset)
    }

    /// Vrai en plein jour. Aux latitudes polaires (soleil de minuit), le jour est supposé continu.
    static func isDaylight(at date: Date, latitude: Double, longitude: Double) -> Bool {
        for offset in [-1.0, 0.0, 1.0] {
            let probe = date.addingTimeInterval(offset * 86_400)
            if let sun = sunriseSunset(on: probe, latitude: latitude, longitude: longitude),
               date >= sun.sunrise, date <= sun.sunset {
                return true
            }
        }
        // Aucun jour ne contient l'instant : nuit, sauf si le soleil ne se couche pas (cas polaire).
        return sunriseSunset(on: date, latitude: latitude, longitude: longitude) == nil
    }
}

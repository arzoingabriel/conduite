import Foundation
import CoreLocation

/// Point de trajectoire simplifié : l'analyseur ne dépend ni de SwiftData ni de l'interface.
struct TrackSample {
    let time: Date
    let latitude: Double
    let longitude: Double
    /// km/h (vitesse lissée, comme enregistrée).
    let speedKmh: Double
    /// Précision horizontale en mètres.
    let accuracy: Double

    init(time: Date, latitude: Double, longitude: Double, speedKmh: Double, accuracy: Double = 5) {
        self.time = time
        self.latitude = latitude
        self.longitude = longitude
        self.speedKmh = speedKmh
        self.accuracy = accuracy
    }
}

struct StopInfo: Identifiable {
    let id = UUID()
    let start: Date
    let end: Date
    let latitude: Double
    let longitude: Double

    var duration: TimeInterval { end.timeIntervalSince(start) }
}

struct TransitAssessment {
    /// 0 à 1. Estimation heuristique : jamais une certitude.
    let confidence: Double
    let isTransit: Bool
    let reasons: [String]

    static let none = TransitAssessment(confidence: 0, isTransit: false, reasons: [])
}

/// Analyse factuelle d'un trajet : arrêts, vitesse tenue, et détection probable d'un déplacement en métro, tram ou train.
///
/// Pourquoi une heuristique : iOS classe souvent un train comme « automotive » et ne fournit aucun mode « train ».
/// On s'appuie donc sur ce qui distingue un transport guidé d'une voiture :
/// - des accélérations très douces et régulières ;
/// - des arrêts de durée et d'espacement réguliers (stations), contrairement aux feux et embouteillages ;
/// - des pertes de signal GPS (tunnels, métro enterré) avec reprise plus loin.
/// Un trajet sans aucun arrêt intermédiaire n'est jamais classé en transport en commun.
enum TripAnalyzer {
    static let stopSpeedKmh = 3.0
    static let minStopDuration: TimeInterval = 10
    static let transitThreshold = 0.65

    // MARK: - Arrêts

    static func stops(in samples: [TrackSample]) -> [StopInfo] {
        var raw: [StopInfo] = []
        var i = 0
        while i < samples.count {
            guard samples[i].speedKmh < stopSpeedKmh else { i += 1; continue }
            var j = i
            // Une coupure de plus de 15 s (perte GPS) interrompt l'arrêt : ce n'est pas un arrêt mesuré,
            // sauf si la position n'a pas bougé (véhicule resté sur place, par exemple entre deux trajets reliés).
            while j + 1 < samples.count,
                  samples[j + 1].speedKmh < stopSpeedKmh,
                  samples[j + 1].time.timeIntervalSince(samples[j].time) <= 15
                    || distance(samples[j].latitude, samples[j].longitude,
                                samples[j + 1].latitude, samples[j + 1].longitude) < 50 {
                j += 1
            }
            if samples[j].time.timeIntervalSince(samples[i].time) >= minStopDuration {
                let middle = samples[(i + j) / 2]
                raw.append(StopInfo(start: samples[i].time, end: samples[j].time,
                                    latitude: middle.latitude, longitude: middle.longitude))
            }
            i = j + 1
        }

        // Deux arrêts séparés de moins de 8 s sont un seul arrêt (bruit GPS).
        var merged: [StopInfo] = []
        for stop in raw {
            if let last = merged.last, stop.start.timeIntervalSince(last.end) < 8 {
                merged[merged.count - 1] = StopInfo(start: last.start, end: stop.end,
                                                    latitude: last.latitude, longitude: last.longitude)
            } else {
                merged.append(stop)
            }
        }
        return merged
    }

    /// Arrêts survenus en cours de route (ni le démarrage, ni le stationnement final).
    static func intermediateStops(_ stops: [StopInfo], in samples: [TrackSample]) -> [StopInfo] {
        guard let first = samples.first?.time, let last = samples.last?.time else { return [] }
        return stops.filter {
            $0.start > first.addingTimeInterval(5) && $0.end < last.addingTimeInterval(-5)
        }
    }

    // MARK: - Vitesse maximale tenue

    /// Secondes passées à moins de 2 km/h de la vitesse maximale (minimum 1 s si le maximum est atteint).
    static func maxSpeedHold(_ samples: [TrackSample]) -> TimeInterval {
        guard samples.count > 1, let maxSpeed = samples.map(\.speedKmh).max(), maxSpeed > 0 else { return 0 }
        var total = 0.0
        for index in 1..<samples.count {
            let dt = samples[index].time.timeIntervalSince(samples[index - 1].time)
            guard dt > 0, dt <= 2.5 else { continue }
            if samples[index].speedKmh >= maxSpeed - 2 { total += dt }
        }
        return max(1, total.rounded())
    }

    // MARK: - Accélérations

    /// Valeurs absolues des accélérations (m/s²) entre échantillons consécutifs.
    static func accelerations(_ samples: [TrackSample]) -> [Double] {
        guard samples.count > 1 else { return [] }
        var result: [Double] = []
        for index in 1..<samples.count {
            let dt = samples[index].time.timeIntervalSince(samples[index - 1].time)
            guard dt >= 0.5, dt <= 2.5 else { continue }
            result.append(abs(samples[index].speedKmh - samples[index - 1].speedKmh) / 3.6 / dt)
        }
        return result
    }

    // MARK: - Détection transport en commun

    static func transitAssessment(_ samples: [TrackSample]) -> TransitAssessment {
        guard samples.count >= 30, let maxSpeed = samples.map(\.speedKmh).max(), maxSpeed >= 30 else { return .none }

        let allStops = stops(in: samples)
        let inter = intermediateStops(allStops, in: samples)
        // Sans arrêt intermédiaire, rien ne distingue un train direct d'une voiture : on ne classe pas.
        guard inter.count >= 2 else { return .none }

        var score = 0.0
        var reasons: [String] = []

        // 1. Douceur des accélérations (poids 0,40).
        if let p90 = percentile(accelerations(samples), 0.9) {
            if p90 <= 0.9 { score += 0.40; reasons.append("accélérations très douces") }
            else if p90 <= 1.2 { score += 0.28; reasons.append("accélérations douces") }
            else if p90 <= 1.5 { score += 0.12 }
        }

        // 2. Régularité des temps d'arrêt (poids 0,25) : une station dure 12 à 150 s, de façon répétée.
        let dwells = inter.map(\.duration)
        let dwellOK = dwells.allSatisfy { $0 >= 12 && $0 <= 150 }
        if dwellOK, coefficientOfVariation(dwells) <= 0.6 {
            score += 0.25
            reasons.append("arrêts de durée régulière")
        }

        // 3. Régularité de l'espacement entre arrêts (poids 0,15).
        let spacings = zip(inter, inter.dropFirst()).map {
            distance($0.latitude, $0.longitude, $1.latitude, $1.longitude)
        }
        if !spacings.isEmpty, let med = median(spacings), med >= 400, med <= 4000,
           coefficientOfVariation(spacings) <= 0.7 {
            score += 0.15
            reasons.append("stations régulièrement espacées")
        }

        // 4. Perte de signal avec reprise plus loin : tunnel ou métro enterré (poids 0,20).
        var gaps = 0
        for index in 1..<samples.count {
            let dt = samples[index].time.timeIntervalSince(samples[index - 1].time)
            guard dt > 20 else { continue }
            let jump = distance(samples[index - 1].latitude, samples[index - 1].longitude,
                                samples[index].latitude, samples[index].longitude)
            if jump > 400 { gaps += 1 }
        }
        if gaps >= 1 { score += 0.20; reasons.append("perte de signal puis reprise plus loin") }

        // Des accélérations douces et des feux réguliers suffisent en ville : sans stations régulièrement
        // espacées ni coupure de signal, on ne classe jamais un trajet en transport.
        let structural = reasons.contains("stations régulièrement espacées")
            || reasons.contains("perte de signal puis reprise plus loin")
        let confidence = structural ? min(1, max(0, score)) : min(0.5, max(0, score))
        return TransitAssessment(confidence: confidence, isTransit: confidence >= transitThreshold, reasons: reasons)
    }

    // MARK: - Statistiques utilitaires

    static func percentile(_ values: [Double], _ p: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let index = min(sorted.count - 1, max(0, Int((Double(sorted.count - 1) * p).rounded())))
        return sorted[index]
    }

    static func median(_ values: [Double]) -> Double? { percentile(values, 0.5) }

    static func coefficientOfVariation(_ values: [Double]) -> Double {
        guard values.count > 1 else { return 0 }
        let mean = values.reduce(0, +) / Double(values.count)
        guard mean > 0 else { return 0 }
        let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)
        return variance.squareRoot() / mean
    }

    static func distance(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        CLLocation(latitude: lat1, longitude: lon1).distance(from: CLLocation(latitude: lat2, longitude: lon2))
    }
}

// MARK: - Application à un trajet enregistré

extension TripAnalyzer {
    /// Trajectoire réduite à `count` points régulièrement répartis, au format JSON [[lat, lon]].
    static func encodePath(_ samples: [TrackSample], count: Int) -> String {
        guard samples.count >= 2 else { return "" }
        let step = Double(samples.count - 1) / Double(count - 1)
        let picked = (0..<count).map { samples[min(samples.count - 1, Int((Double($0) * step).rounded()))] }
        let pairs = picked.map { [$0.latitude, $0.longitude] }
        guard let data = try? JSONSerialization.data(withJSONObject: pairs),
              let text = String(data: data, encoding: .utf8) else { return "" }
        return text
    }

    static func decodePath(_ json: String) -> [GeoPoint] {
        guard let data = json.data(using: .utf8),
              let pairs = try? JSONSerialization.jsonObject(with: data) as? [[Double]] else { return [] }
        return pairs.compactMap { $0.count == 2 ? GeoPoint(latitude: $0[0], longitude: $0[1]) : nil }
    }

    static func samples(from trip: Trip, until end: Date? = nil) -> [TrackSample] {
        trip.sortedPoints
            .filter { end == nil || $0.timestamp <= end! }
            .map { TrackSample(time: $0.timestamp, latitude: $0.latitude, longitude: $0.longitude,
                               speedKmh: $0.speed, accuracy: $0.horizontalAccuracy) }
    }

    /// Calcule toutes les analyses factuelles du trajet (arrêts, stationnement, pertes de signal, nuit…) et le mode
    /// de déplacement. Ne touche ni au choix manuel de l'utilisateur ni aux résultats routiers déjà obtenus.
    static func apply(to trip: Trip) {
        let track = samples(from: trip)
        let tripStops = stops(in: track)
        trip.stopCount = intermediateStops(tripStops, in: track).count
        trip.maxSpeedHoldSeconds = maxSpeedHold(track)

        var analysis = trip.analysis
        let fresh = AnalysisEngine.fullAnalysis(track)
        analysis.stops = fresh.stops
        analysis.gaps = fresh.gaps
        analysis.speedBandSeconds = fresh.speedBandSeconds
        analysis.parking = fresh.parking
        analysis.nightMeters = fresh.nightMeters
        analysis.nightSeconds = fresh.nightSeconds
        analysis.gpsGoodFraction = fresh.gpsGoodFraction
        analysis.meanAccuracyMeters = fresh.meanAccuracyMeters
        analysis.estimatedMeters = fresh.estimatedMeters
        trip.analysis = analysis
        trip.nightMeters = fresh.nightMeters
        trip.nightSeconds = fresh.nightSeconds
        trip.estimatedMeters = fresh.estimatedMeters
        trip.routePathJSON = encodePath(track, count: 40)
        trip.gpsGoodFraction = fresh.gpsGoodFraction
        trip.gapCount = fresh.gaps.count

        guard !trip.isModeUserSet else { return }
        let assessment = transitAssessment(track)
        trip.transitConfidence = assessment.confidence
        if assessment.isTransit {
            trip.transport = .transit
            trip.isDriver = false
        } else {
            // Un trajet autrefois classé « transport » à tort redevient un trajet au volant.
            if trip.transport == .transit { trip.isDriver = true }
            trip.transport = .car
        }
    }
}

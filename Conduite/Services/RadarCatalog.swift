import Foundation
import SwiftData

/// Radar fixe de vitesse (liste officielle « Liste des radars fixes en France », data.gouv.fr, Licence Ouverte 2.0).
/// Les radars de vitesse moyenne, de feu rouge et de passage à niveau n'en font pas partie : ils ne mesurent pas
/// la vitesse en un point.
struct FixedRadar: Hashable {
    /// ETD discriminant, ETU urbain nouvelle génération, ETT tourelle, ETF classique.
    let type: String
    let limitKmh: Double
    let latitude: Double
    let longitude: Double
}

/// Un passage devant un radar fixe, à une vitesse supérieure à la limitation plus la marge technique.
/// C'est une estimation faite avec le GPS du téléphone : jamais une preuve de flash.
struct RadarHit: Codable, Identifiable, Equatable {
    let id: UUID
    let date: Date
    let latitude: Double
    let longitude: Double
    let limitKmh: Double
    let speedKmh: Double
    /// Vitesse mesurée à partir de laquelle un flash est possible (limite + marge technique).
    let thresholdKmh: Double
    let radarType: String

    var excessKmh: Double { speedKmh - limitKmh }
}

/// Index spatial en grille : retrouver les radars proches d'un segment sans parcourir toute la liste.
struct RadarIndex {
    private static let cellDegrees = 0.02
    private(set) var radars: [FixedRadar]
    private var cells: [Int: [Int]] = [:]

    init(radars: [FixedRadar]) {
        self.radars = radars
        for (position, radar) in radars.enumerated() {
            let key = Self.key(la: Self.cell(radar.latitude), lo: Self.cell(radar.longitude))
            cells[key, default: []].append(position)
        }
    }

    private static func cell(_ degrees: Double) -> Int { Int((degrees / cellDegrees).rounded(.down)) }
    private static func key(la: Int, lo: Int) -> Int { la &* 100_000 &+ lo }

    /// Radars des neuf cases autour d'un point (environ 3 km de côté).
    func nearby(latitude: Double, longitude: Double) -> [FixedRadar] {
        let la = Self.cell(latitude), lo = Self.cell(longitude)
        var found: [FixedRadar] = []
        for dLa in -1...1 {
            for dLo in -1...1 {
                for position in cells[Self.key(la: la + dLa, lo: lo + dLo)] ?? [] { found.append(radars[position]) }
            }
        }
        return found
    }
}

enum RadarCatalog {
    /// Lecture du CSV embarqué (`type;vma;lat;lon`, une ligne d'en-tête). Les lignes illisibles sont ignorées.
    static func parse(_ text: String) -> [FixedRadar] {
        var result: [FixedRadar] = []
        for (number, line) in text.components(separatedBy: .newlines).enumerated() where number > 0 {
            let parts = line.split(separator: ";", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count >= 4, let limit = Double(parts[1]), limit > 0,
                  let latitude = Double(parts[2]), let longitude = Double(parts[3]) else { continue }
            result.append(FixedRadar(type: parts[0], limitKmh: limit, latitude: latitude, longitude: longitude))
        }
        return result
    }

    private final class BundleToken {}

    /// Chargé une seule fois, au premier besoin.
    static let shared: RadarIndex = {
        guard let url = Bundle(for: BundleToken.self).url(forResource: "radars-fixes", withExtension: "csv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return RadarIndex(radars: []) }
        return RadarIndex(radars: parse(text))
    }()
}

/// Repère, après coup, les passages devant un radar fixe au-dessus de la vitesse tolérée.
enum RadarAnalyzer {
    /// Distance maximale entre le tracé et le radar pour compter un passage (mètres).
    static let passRadiusMeters = 25.0
    /// Au-delà de cet écart entre deux positions, on ne suppose rien sur ce qui s'est passé entre les deux.
    static let maxSegmentSeconds: TimeInterval = 15
    /// Positions trop imprécises : ignorées.
    static let maxAccuracyMeters = 50.0

    /// Marge technique des radars : 5 km/h jusqu'à 100 km/h de limitation, 5 % au-delà.
    static func flashThreshold(limitKmh: Double) -> Double {
        limitKmh < 100 ? limitKmh + 5 : limitKmh * 1.05
    }

    struct Sample {
        let date: Date
        let latitude: Double
        let longitude: Double
        let speedKmh: Double
        let accuracy: Double
    }

    static func samples(from trip: Trip) -> [Sample] {
        trip.sortedPoints.map {
            Sample(date: $0.timestamp, latitude: $0.latitude, longitude: $0.longitude,
                   speedKmh: $0.speed, accuracy: $0.horizontalAccuracy)
        }
    }

    /// Mètres par degré de latitude (la longitude se corrige avec le cosinus de la latitude).
    private static let metersPerDegree = 111_195.0

    /// Passages au-dessus de la vitesse tolérée, un par radar (le plus rapide), dans l'ordre du trajet.
    static func hits(samples: [Sample], index: RadarIndex) -> [RadarHit] {
        guard samples.count > 1, !index.radars.isEmpty else { return [] }
        var best: [FixedRadar: RadarHit] = [:]

        for position in 1..<samples.count {
            let a = samples[position - 1], b = samples[position]
            let seconds = b.date.timeIntervalSince(a.date)
            guard seconds > 0, seconds <= maxSegmentSeconds,
                  a.accuracy <= maxAccuracyMeters, b.accuracy <= maxAccuracyMeters else { continue }

            let midLatitude = (a.latitude + b.latitude) / 2
            let midLongitude = (a.longitude + b.longitude) / 2
            let cosLat = cos(midLatitude * .pi / 180)

            for radar in index.nearby(latitude: midLatitude, longitude: midLongitude) {
                // Plan local centré sur le radar, en mètres.
                let ax = (a.longitude - radar.longitude) * cosLat * metersPerDegree
                let ay = (a.latitude - radar.latitude) * metersPerDegree
                let bx = (b.longitude - radar.longitude) * cosLat * metersPerDegree
                let by = (b.latitude - radar.latitude) * metersPerDegree
                let dx = bx - ax, dy = by - ay
                let length2 = dx * dx + dy * dy
                let t = length2 > 0 ? min(1, max(0, -(ax * dx + ay * dy) / length2)) : 0
                let px = ax + t * dx, py = ay + t * dy
                guard (px * px + py * py).squareRoot() <= passRadiusMeters else { continue }

                let speed = a.speedKmh + t * (b.speedKmh - a.speedKmh)
                let threshold = flashThreshold(limitKmh: radar.limitKmh)
                guard speed > threshold else { continue }
                if let known = best[radar], known.speedKmh >= speed { continue }
                best[radar] = RadarHit(id: UUID(),
                                       date: a.date.addingTimeInterval(t * seconds),
                                       latitude: radar.latitude, longitude: radar.longitude,
                                       limitKmh: radar.limitKmh, speedKmh: speed,
                                       thresholdKmh: threshold, radarType: radar.type)
            }
        }
        return best.values.sorted { $0.date < $1.date }
    }

    /// Analyse un trajet de conducteur en voiture, enregistre le résultat et le renvoie.
    @discardableResult
    static func apply(to trip: Trip, index: RadarIndex = RadarCatalog.shared) -> [RadarHit] {
        let found = hits(samples: samples(from: trip), index: index)
        var analysis = trip.analysis
        analysis.radarHits = found
        analysis.radarChecked = true
        trip.analysis = analysis
        return found
    }

    // MARK: Trajets déjà enregistrés

    private static let backfillKey = "radarRevision"
    private static let backfillRevision = 1

    /// Une seule fois : calcule les passages des trajets déjà enregistrés, sans aucune notification.
    @MainActor
    static func backfillIfNeeded(context: ModelContext) {
        guard UserDefaults.standard.integer(forKey: backfillKey) < backfillRevision else { return }
        Task { @MainActor in
            let finished = (try? context.fetch(FetchDescriptor<Trip>(predicate: #Predicate { $0.endDate != nil }))) ?? []
            var processed = 0
            for trip in finished where trip.isDriver && trip.transport == .car && !trip.analysis.radarChecked {
                apply(to: trip)
                processed += 1
                if processed % 3 == 0 {
                    try? context.save()
                    await Task.yield()
                }
            }
            try? context.save()
            UserDefaults.standard.set(backfillRevision, forKey: backfillKey)
        }
    }
}

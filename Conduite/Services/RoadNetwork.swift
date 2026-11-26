import Foundation
import CoreLocation

/// Tronçon routier OpenStreetMap utile à l'analyse.
struct RoadWay {
    let id: Int64
    let highway: String
    let ref: String
    let name: String
    /// nil si inconnue ou incertaine : aucun dépassement n'est alors déclaré.
    let maxspeedKmh: Double?
    /// Limitation conditionnelle (pluie, horaires…) : la limite applicable est incertaine.
    let hasConditionalLimit: Bool
    let oneway: Bool
    let geometry: [GeoPoint]

    /// Classe de route (approximation par les étiquettes OSM : la numérotation française prime).
    var roadClass: String {
        let first = ref.split(whereSeparator: { $0 == ";" || $0 == " " }).first.map(String.init) ?? ""
        if first.hasPrefix("A") && !highway.hasPrefix("residential") { return RoadClass.motorway }
        if first.hasPrefix("N") && first.dropFirst().first?.isNumber == true { return RoadClass.national }
        if first.hasPrefix("D") && first.dropFirst().first?.isNumber == true { return RoadClass.departmental }
        switch highway {
        case "motorway", "motorway_link": return RoadClass.motorway
        case "trunk", "trunk_link", "primary", "primary_link": return RoadClass.national
        case "secondary", "secondary_link", "tertiary", "tertiary_link": return RoadClass.departmental
        default: return RoadClass.local
        }
    }

    var isLocalRoad: Bool { roadClass == RoadClass.local }
}

enum RoadClass {
    static let motorway = "Autoroutes"
    static let national = "Routes nationales"
    static let departmental = "Routes départementales"
    static let local = "Urbain et local"
    static let all = [motorway, national, departmental, local]
}

struct RoadAnalysis {
    let roads: [RoadStat]
    let speeding: [SpeedingRecord]
    /// Part des positions en mouvement rattachées à une route avec confiance.
    let matchedFraction: Double
    /// Périodes au-dessus de la limitation, séparées en orange (moins de 20 km/h d'excès) et rouge (20 km/h ou plus).
    var excessSpans: [ExcessSpan] = []
    /// Secondes en mouvement sur des routes à limitation connue.
    var limitKnownSeconds: Double = 0
    /// Secondes au-dessus de la limitation (tolérance de mesure comprise), et part à 20 km/h ou plus au-dessus.
    var excessSeconds: Double = 0
    var highExcessSeconds: Double = 0
}

enum RoadGeometry {
    /// Distance en mètres d'un point à un segment, et cap du segment (0 = nord, sens horaire).
    static func project(_ p: GeoPoint, _ a: GeoPoint, _ b: GeoPoint) -> (distance: Double, bearing: Double) {
        let mx = 111_320 * cos(p.latitude * .pi / 180)
        let my = 110_540.0
        let ax = (a.longitude - p.longitude) * mx, ay = (a.latitude - p.latitude) * my
        let bx = (b.longitude - p.longitude) * mx, by = (b.latitude - p.latitude) * my
        let dx = bx - ax, dy = by - ay
        let len2 = dx * dx + dy * dy
        let t = len2 > 0 ? max(0, min(1, -(ax * dx + ay * dy) / len2)) : 0
        let cx = ax + t * dx, cy = ay + t * dy
        var bearing = atan2(dx, dy) * 180 / .pi
        if bearing < 0 { bearing += 360 }
        return ((cx * cx + cy * cy).squareRoot(), bearing)
    }

    static func bearing(from a: GeoPoint, to b: GeoPoint) -> Double? {
        let mx = 111_320 * cos(a.latitude * .pi / 180)
        let dx = (b.longitude - a.longitude) * mx, dy = (b.latitude - a.latitude) * 110_540
        guard (dx * dx + dy * dy).squareRoot() >= 3 else { return nil }
        var bearing = atan2(dx, dy) * 180 / .pi
        if bearing < 0 { bearing += 360 }
        return bearing
    }

    /// Écart angulaire 0…180°.
    static func angleDifference(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return d > 180 ? 360 - d : d
    }
}

enum MaxspeedParser {
    /// Limitation en km/h, ou nil si absente ou incertaine (on n'invente jamais une limite par défaut).
    static func parse(_ raw: String?) -> Double? {
        guard let text = raw?.trimmingCharacters(in: .whitespaces).lowercased(), !text.isEmpty else { return nil }
        switch text {
        case "fr:urban": return 50
        case "fr:motorway": return 130
        case "fr:rural", "fr:trunk", "none", "signals", "variable", "walk": return nil
        default: break
        }
        if text.hasSuffix("mph") {
            let number = text.replacingOccurrences(of: "mph", with: "").trimmingCharacters(in: .whitespaces)
            return Double(number).map { $0 * 1.609_344 }
        }
        return Double(text.replacingOccurrences(of: "km/h", with: "").trimmingCharacters(in: .whitespaces))
    }
}

enum RoadAnalyzer {
    static let matchRadius: Double = 20
    static let maxHeadingDifference: Double = 40

    /// Tolérance avant de déclarer un dépassement : 5 km/h jusqu'à 100 km/h, 5 % au-delà (marge de mesure).
    static func tolerance(for limit: Double) -> Double { limit <= 100 ? 5 : limit * 0.05 }

    private struct Match { let way: RoadWay; let distance: Double; let headingDifference: Double }

    private static func bestMatch(at index: Int, samples: [TrackSample], ways: [RoadWay]) -> Match? {
        let s = samples[index]
        let point = GeoPoint(latitude: s.latitude, longitude: s.longitude)
        let previous = samples[max(0, index - 1)], next = samples[min(samples.count - 1, index + 1)]
        let heading = RoadGeometry.bearing(from: GeoPoint(latitude: previous.latitude, longitude: previous.longitude),
                                           to: GeoPoint(latitude: next.latitude, longitude: next.longitude))

        var best: (match: Match, score: Double)?
        for way in ways {
            guard way.geometry.count >= 2 else { continue }
            var nearest: (distance: Double, bearing: Double)?
            for i in 1..<way.geometry.count {
                let r = RoadGeometry.project(point, way.geometry[i - 1], way.geometry[i])
                if nearest == nil || r.distance < nearest!.distance { nearest = r }
            }
            guard let n = nearest, n.distance <= matchRadius else { continue }

            var headingDiff = 0.0
            if let heading, s.speedKmh >= 10 {
                // Sens unique : le sens de circulation compte. Sinon, l'axe de la route suffit.
                let forward = RoadGeometry.angleDifference(heading, n.bearing)
                headingDiff = way.oneway ? forward : min(forward, 180 - forward)
                if headingDiff > maxHeadingDifference { continue }
            }
            // Routes parallèles : à vive allure, une voie locale est peu plausible.
            let penalty = (s.speedKmh > 80 && way.isLocalRoad) ? 15.0 : 0
            let score = n.distance + headingDiff * 0.3 + penalty
            if best == nil || score < best!.score {
                best = (Match(way: way, distance: n.distance, headingDifference: headingDiff), score)
            }
        }
        return best?.match
    }

    static func analyze(samples: [TrackSample], ways: [RoadWay]) -> RoadAnalysis {
        guard samples.count > 1, !ways.isEmpty else { return RoadAnalysis(roads: [], speeding: [], matchedFraction: 0) }

        var stats: [String: RoadStat] = [:]
        var movingTotal = 0, matched = 0
        var speeding: [SpeedingRecord] = []

        struct Run { var start: Date; var end: Date; var limit: Double; var peak: Double; var peakLat: Double; var peakLon: Double; var name: String? }
        var run: Run?
        func close(_ r: Run?) {
            guard let r, r.end.timeIntervalSince(r.start) >= 4 else { return }
            speeding.append(SpeedingRecord(id: UUID(), start: r.start, end: r.end, latitude: r.peakLat, longitude: r.peakLon,
                                           limitKmh: r.limit, maxKmh: r.peak, roadName: r.name))
        }

        // Temps au-dessus de la limitation, avec deux niveaux : orange sous 20 km/h d'excès, rouge à partir de 20 km/h.
        var limitKnown = 0.0, excessTotal = 0.0, excessHigh = 0.0
        var spans: [ExcessSpan] = []
        struct SpanRun { var start: Date; var end: Date; var isHigh: Bool; var maxExcess: Double }
        var spanRun: SpanRun?
        func closeSpan() {
            if let r = spanRun {
                spans.append(ExcessSpan(id: UUID(), start: r.start, end: r.end, isHigh: r.isHigh, maxExcessKmh: r.maxExcess))
            }
            spanRun = nil
        }

        for index in 0..<samples.count {
            let s = samples[index]
            guard s.speedKmh >= 10 else { close(run); run = nil; closeSpan(); continue }
            movingTotal += 1
            let dt = index > 0 ? min(samples[index].time.timeIntervalSince(samples[index - 1].time), 2.5) : 0

            guard let match = bestMatch(at: index, samples: samples, ways: ways) else {
                // Hors route connue : une courte perte d'appariement ne coupe pas un dépassement en cours.
                if let r = run, s.time.timeIntervalSince(r.end) > 3 { close(run); run = nil }
                if let r = spanRun, s.time.timeIntervalSince(r.end) > 3 { closeSpan() }
                continue
            }
            matched += 1

            var stat = stats[match.way.roadClass] ?? RoadStat(roadClass: match.way.roadClass, meters: 0, seconds: 0)
            stat.seconds += dt
            stat.meters += s.speedKmh / 3.6 * dt
            stats[match.way.roadClass] = stat

            // Limite incertaine (inconnue, conditionnelle, appariement douteux) : aucun événement.
            guard let limit = match.way.maxspeedKmh, !match.way.hasConditionalLimit,
                  match.distance <= 15, match.headingDifference <= 30 else {
                close(run); run = nil; closeSpan(); continue
            }
            limitKnown += dt
            if s.speedKmh > limit + tolerance(for: limit) {
                let excessKmh = s.speedKmh - limit
                let isHigh = excessKmh >= ExcessSpan.highThresholdKmh
                excessTotal += dt
                if isHigh { excessHigh += dt }
                if var r = spanRun, r.isHigh == isHigh, s.time.timeIntervalSince(r.end) <= 3 {
                    r.end = s.time
                    r.maxExcess = max(r.maxExcess, excessKmh)
                    spanRun = r
                } else {
                    closeSpan()
                    spanRun = SpanRun(start: s.time, end: s.time, isHigh: isHigh, maxExcess: excessKmh)
                }
                if var r = run, r.limit == limit, s.time.timeIntervalSince(r.end) <= 3 {
                    r.end = s.time
                    if s.speedKmh > r.peak { r.peak = s.speedKmh; r.peakLat = s.latitude; r.peakLon = s.longitude }
                    run = r
                } else {
                    close(run)
                    run = Run(start: s.time, end: s.time, limit: limit, peak: s.speedKmh,
                              peakLat: s.latitude, peakLon: s.longitude, name: match.way.name.isEmpty ? match.way.ref : match.way.name)
                }
            } else {
                close(run); run = nil
                closeSpan()
            }
        }
        close(run)
        closeSpan()

        let ordered = RoadClass.all.compactMap { stats[$0] }
        return RoadAnalysis(roads: ordered, speeding: speeding,
                            matchedFraction: movingTotal > 0 ? Double(matched) / Double(movingTotal) : 0,
                            excessSpans: spans, limitKnownSeconds: limitKnown,
                            excessSeconds: excessTotal, highExcessSeconds: excessHigh)
    }
}

// MARK: - Accès réseau (OpenStreetMap / Overpass)

enum OverpassError: Error { case busy, badResponse, empty }

/// Une seule requête par trajet, espacée des autres : le serveur public d'Overpass limite l'usage.
actor OverpassClient {
    static let shared = OverpassClient()
    private var lastRequest = Date.distantPast

    /// Serveurs publics essayés à tour de rôle : le principal est souvent surchargé (erreurs 502/504).
    /// Chaque serveur est interrogé au plus une fois par tentative.
    static let endpoints: [URL] = [
        "https://overpass-api.de/api/interpreter",
        "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
        "https://overpass.kumi.systems/api/interpreter",
        "https://overpass.private.coffee/api/interpreter"
    ].compactMap { URL(string: $0) }

    /// Points de la trace espacés d'environ `spacing` mètres, limités en nombre.
    /// Une requête légère est indispensable : les serveurs publics sont lents et limitent la charge.
    static func routePoints(_ samples: [TrackSample], spacing: Double = 250, maxPoints: Int = 300) -> [GeoPoint] {
        var result: [GeoPoint] = []
        var last: GeoPoint?
        for s in samples where s.speedKmh >= 3 {
            let p = GeoPoint(latitude: s.latitude, longitude: s.longitude)
            if let l = last, RouteSimilarity.meters(l, p) < spacing { continue }
            result.append(p); last = p
        }
        if result.count > maxPoints {
            let step = Double(result.count) / Double(maxPoints)
            result = (0..<maxPoints).map { result[Int(Double($0) * step)] }
        }
        return result
    }

    static func query(for points: [GeoPoint]) -> String {
        let filter = "[\"highway\"~\"^(motorway|motorway_link|trunk|trunk_link|primary|primary_link|secondary|secondary_link|tertiary|tertiary_link|unclassified|residential|living_street|service)$\"]"
        var parts: [String] = []
        var index = 0
        while index < points.count {
            let chunk = points[index..<min(index + 60, points.count)]
            let coords = chunk.map { String(format: "%.5f,%.5f", $0.latitude, $0.longitude) }.joined(separator: ",")
            parts.append("way(around:25,\(coords))\(filter);")
            index += 55     // léger recouvrement entre morceaux
        }
        return "[out:json][timeout:60];(\(parts.joined()));out tags geom;"
    }

    static func parse(_ data: Data) throws -> [RoadWay] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let elements = root["elements"] as? [[String: Any]] else { throw OverpassError.badResponse }
        var seen = Set<Int64>()
        var ways: [RoadWay] = []
        for e in elements where (e["type"] as? String) == "way" {
            guard let id = (e["id"] as? NSNumber)?.int64Value, !seen.contains(id),
                  let geometry = e["geometry"] as? [[String: Double]] else { continue }
            seen.insert(id)
            let tags = e["tags"] as? [String: String] ?? [:]
            let oneway = ["yes", "true", "1"].contains(tags["oneway"] ?? "") || tags["highway"] == "motorway"
            ways.append(RoadWay(id: id,
                                highway: tags["highway"] ?? "",
                                ref: tags["ref"] ?? "",
                                name: tags["name"] ?? "",
                                maxspeedKmh: MaxspeedParser.parse(tags["maxspeed"]),
                                hasConditionalLimit: tags.keys.contains { $0.hasPrefix("maxspeed:conditional") || $0 == "maxspeed:variable" },
                                oneway: oneway,
                                geometry: geometry.compactMap { g in
                                    guard let lat = g["lat"], let lon = g["lon"] else { return nil }
                                    return GeoPoint(latitude: lat, longitude: lon)
                                }))
        }
        return ways
    }

    func fetchWays(for samples: [TrackSample]) async throws -> [RoadWay] {
        let points = Self.routePoints(samples)
        guard points.count >= 2 else { throw OverpassError.empty }

        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=;")
        let body = ("data=" + (Self.query(for: points).addingPercentEncoding(withAllowedCharacters: allowed) ?? ""))
            .data(using: .utf8)

        var lastError: Error = OverpassError.busy
        for endpoint in Self.endpoints {
            // Un serveur à la fois, espacé du précédent : on reste poli avec ces services gratuits.
            let wait = 2 - Date().timeIntervalSince(lastRequest)
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            lastRequest = Date()

            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.timeoutInterval = 75
            request.setValue("Conduite/1.0 (application personnelle)", forHTTPHeaderField: "User-Agent")
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = body

            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    lastError = OverpassError.busy          // 429, 502, 504… : serveur surchargé, on essaie le suivant
                    continue
                }
                let ways = try Self.parse(data)
                // Aucune route en réponse alors que le trajet est en zone habitée : serveur dégradé, on essaie le suivant.
                if ways.isEmpty { lastError = OverpassError.empty; continue }
                return ways
            } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost].contains(error.code) {
                throw error                                  // hors ligne : inutile d'essayer les autres serveurs
            } catch {
                lastError = error
                continue
            }
        }
        throw lastError
    }
}

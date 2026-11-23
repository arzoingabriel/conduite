import XCTest
@testable import Conduite

/// Route synthétique orientée est–ouest à la latitude de Montpellier.
private func way(id: Int64, highway: String = "motorway", ref: String = "A9", maxspeed: Double? = 130,
                 conditional: Bool = false, oneway: Bool = true, offsetNorthMeters: Double = 0,
                 name: String = "") -> RoadWay {
    let lat = 43.61 + offsetNorthMeters / 110_540
    let pts = (0...40).map { GeoPoint(latitude: lat, longitude: 3.80 + Double($0) * 0.0005) }   // ≈ 1,6 km
    return RoadWay(id: id, highway: highway, ref: ref, name: name, maxspeedKmh: maxspeed,
                   hasConditionalLimit: conditional, oneway: oneway, geometry: pts)
}

/// Véhicule roulant vers l'est (ou l'ouest) sur la route, à vitesse constante `kmh` pendant `seconds`.
private func drive(kmh: Double, seconds: Int, eastbound: Bool = true, startLon: Double = 3.8005,
                   offsetNorthMeters: Double = 0) -> [TrackSample] {
    let t0 = Date(timeIntervalSince1970: 1_750_000_000)
    let lat = 43.61 + offsetNorthMeters / 110_540
    let step = kmh / 3.6 / (111_320 * cos(43.61 * .pi / 180))
    return (0..<seconds).map { i in
        let lon = startLon + (eastbound ? 1 : -1) * Double(i) * step
        return TrackSample(time: t0.addingTimeInterval(Double(i)), latitude: lat, longitude: lon, speedKmh: kmh, accuracy: 5)
    }
}

final class RoadNetworkTests: XCTestCase {
    func testMaxspeedParsing() {
        XCTAssertEqual(MaxspeedParser.parse("90"), 90)
        XCTAssertEqual(MaxspeedParser.parse("FR:urban"), 50)
        XCTAssertEqual(MaxspeedParser.parse("30 km/h"), 30)
        XCTAssertEqual(MaxspeedParser.parse("50 mph") ?? 0, 80.47, accuracy: 0.05)
        XCTAssertNil(MaxspeedParser.parse("none"))
        XCTAssertNil(MaxspeedParser.parse("FR:rural"), "limite rurale incertaine : jamais déclarée")
        XCTAssertNil(MaxspeedParser.parse(nil))
        XCTAssertNil(MaxspeedParser.parse(""))
    }

    func testRoadClassMapping() {
        XCTAssertEqual(way(id: 1, highway: "motorway", ref: "A9").roadClass, RoadClass.motorway)
        XCTAssertEqual(way(id: 2, highway: "primary", ref: "N113").roadClass, RoadClass.national)
        XCTAssertEqual(way(id: 3, highway: "secondary", ref: "D612").roadClass, RoadClass.departmental)
        XCTAssertEqual(way(id: 4, highway: "residential", ref: "").roadClass, RoadClass.local)
        XCTAssertEqual(way(id: 5, highway: "trunk", ref: "").roadClass, RoadClass.national)
    }

    func testNoSpeedingWithinTolerance() {
        let result = RoadAnalyzer.analyze(samples: drive(kmh: 133, seconds: 30), ways: [way(id: 1)])
        XCTAssertTrue(result.speeding.isEmpty, "133 pour 130 : dans la marge de 5 %")
    }

    func testSpeedingIsDetectedWithDurationAndAmplitude() {
        let result = RoadAnalyzer.analyze(samples: drive(kmh: 142, seconds: 30), ways: [way(id: 1, name: "A9")])
        XCTAssertEqual(result.speeding.count, 1)
        let event = result.speeding[0]
        XCTAssertEqual(event.limitKmh, 130)
        XCTAssertEqual(event.maxKmh, 142, accuracy: 0.1)
        XCTAssertEqual(event.excessKmh, 12, accuracy: 0.1)
        XCTAssertGreaterThanOrEqual(event.duration, 20)
        XCTAssertEqual(event.roadName, "A9")
    }

    func testShortSpikeIsIgnored() {
        var s = drive(kmh: 120, seconds: 20)
        let t = s.last!.time
        s.append(TrackSample(time: t.addingTimeInterval(1), latitude: 43.61, longitude: 3.8100, speedKmh: 150, accuracy: 5))
        s.append(TrackSample(time: t.addingTimeInterval(2), latitude: 43.61, longitude: 3.8101, speedKmh: 120, accuracy: 5))
        XCTAssertTrue(RoadAnalyzer.analyze(samples: s, ways: [way(id: 1)]).speeding.isEmpty)
    }

    func testUnknownOrConditionalLimitIsNeverDeclared() {
        let unknown = RoadAnalyzer.analyze(samples: drive(kmh: 140, seconds: 30), ways: [way(id: 1, maxspeed: nil)])
        XCTAssertTrue(unknown.speeding.isEmpty)
        let conditional = RoadAnalyzer.analyze(samples: drive(kmh: 140, seconds: 30), ways: [way(id: 1, conditional: true)])
        XCTAssertTrue(conditional.speeding.isEmpty)
    }

    func testOppositeDirectionOnOneWayIsNotMatched() {
        let result = RoadAnalyzer.analyze(samples: drive(kmh: 140, seconds: 30, eastbound: false, startLon: 3.819),
                                          ways: [way(id: 1, oneway: true)])
        XCTAssertTrue(result.speeding.isEmpty)
        XCTAssertEqual(result.matchedFraction, 0, accuracy: 0.01)
    }

    func testParallelServiceRoadDoesNotStealTheMatch() {
        // Autoroute (limite 130) et voie de service parallèle à 18 m (limite 30) : à 140 km/h, c'est l'autoroute.
        let motorway = way(id: 1, highway: "motorway", ref: "A9", maxspeed: 130)
        let service = way(id: 2, highway: "service", ref: "", maxspeed: 30, oneway: false, offsetNorthMeters: 18)
        let result = RoadAnalyzer.analyze(samples: drive(kmh: 140, seconds: 30), ways: [service, motorway])
        XCTAssertEqual(result.speeding.count, 1)
        XCTAssertEqual(result.speeding.first?.limitKmh, 130)
    }

    func testRoadClassStatsAccumulate() {
        let result = RoadAnalyzer.analyze(samples: drive(kmh: 110, seconds: 40), ways: [way(id: 1)])
        XCTAssertEqual(result.roads.count, 1)
        XCTAssertEqual(result.roads[0].roadClass, RoadClass.motorway)
        XCTAssertEqual(result.roads[0].seconds, 39, accuracy: 2)
        XCTAssertEqual(result.roads[0].averageKmh, 110, accuracy: 2)
        XCTAssertGreaterThan(result.matchedFraction, 0.95)
    }

    func testOffRoadSamplesAreNotCounted() {
        let result = RoadAnalyzer.analyze(samples: drive(kmh: 100, seconds: 20, offsetNorthMeters: 300), ways: [way(id: 1)])
        XCTAssertTrue(result.roads.isEmpty)
        XCTAssertEqual(result.matchedFraction, 0)
    }

    func testOverpassJSONParsing() throws {
        let json = """
        {"elements":[
          {"type":"way","id":10,"tags":{"highway":"motorway","ref":"A9","maxspeed":"130"},
           "geometry":[{"lat":43.61,"lon":3.80},{"lat":43.61,"lon":3.81}]},
          {"type":"way","id":11,"tags":{"highway":"residential","maxspeed":"30","maxspeed:conditional":"50 @ (22:00-06:00)","name":"Rue X"},
           "geometry":[{"lat":43.62,"lon":3.80},{"lat":43.62,"lon":3.81}]},
          {"type":"node","id":99}
        ]}
        """.data(using: .utf8)!
        let ways = try OverpassClient.parse(json)
        XCTAssertEqual(ways.count, 2)
        XCTAssertEqual(ways[0].maxspeedKmh, 130)
        XCTAssertTrue(ways[0].oneway)
        XCTAssertTrue(ways[1].hasConditionalLimit)
        XCTAssertEqual(ways[1].name, "Rue X")
    }

    func testOverpassQueryUsesPolylineAroundAndStaysBounded() {
        let samples = drive(kmh: 100, seconds: 600)
        let points = OverpassClient.routePoints(samples)
        XCTAssertGreaterThan(points.count, 3)
        XCTAssertLessThanOrEqual(points.count, 300)
        XCTAssertGreaterThanOrEqual(OverpassClient.endpoints.count, 3, "plusieurs serveurs de secours")
        XCTAssertEqual(OverpassClient.endpoints.count, Set(OverpassClient.endpoints).count)
        let q = OverpassClient.query(for: points)
        XCTAssertTrue(q.contains("way(around:25,"))
        XCTAssertTrue(q.hasPrefix("[out:json]"))
        XCTAssertTrue(q.hasSuffix("out tags geom;"))
    }
}

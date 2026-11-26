import XCTest
@testable import Conduite

/// Excès de vitesse : pourcentage du temps, niveaux orange / rouge, compatibilité des analyses déjà enregistrées.
final class ExcessShareTests: XCTestCase {
    private func motorway() -> RoadWay {
        let pts = (0...40).map { GeoPoint(latitude: 43.61, longitude: 3.80 + Double($0) * 0.0005) }
        return RoadWay(id: 1, highway: "motorway", ref: "A9", name: "", maxspeedKmh: 130,
                       hasConditionalLimit: false, oneway: true, geometry: pts)
    }

    private func drive(kmh: Double, seconds: Int) -> [TrackSample] {
        let t0 = Date(timeIntervalSince1970: 1_750_000_000)
        let step = kmh / 3.6 / (111_320 * cos(43.61 * .pi / 180))
        return (0..<seconds).map { i in
            TrackSample(time: t0.addingTimeInterval(Double(i)), latitude: 43.61, longitude: 3.8005 + Double(i) * step,
                        speedKmh: kmh, accuracy: 5)
        }
    }

    func testModerateExcessIsOrange() {
        let r = RoadAnalyzer.analyze(samples: drive(kmh: 142, seconds: 30), ways: [motorway()])
        XCTAssertEqual(r.excessSpans.count, 1)
        XCTAssertFalse(r.excessSpans[0].isHigh)
        XCTAssertGreaterThan(r.excessSeconds, 20)
        XCTAssertEqual(r.highExcessSeconds, 0)
    }

    func testHighExcessIsRed() {
        let r = RoadAnalyzer.analyze(samples: drive(kmh: 155, seconds: 30), ways: [motorway()])
        XCTAssertEqual(r.excessSpans.count, 1)
        XCTAssertTrue(r.excessSpans[0].isHigh)
        XCTAssertGreaterThan(r.highExcessSeconds, 20)
    }

    func testNoExcessGivesZeroShare() {
        let r = RoadAnalyzer.analyze(samples: drive(kmh: 120, seconds: 90), ways: [motorway()])
        XCTAssertEqual(r.excessSeconds, 0)
        XCTAssertGreaterThan(r.limitKnownSeconds, 30)   // la route de test ne mesure que 1,6 km
        XCTAssertTrue(r.excessSpans.isEmpty)
    }

    func testShareIsHalfWhenHalfOfTheTimeIsOver() {
        var a = TripAnalysis()
        a.limitKnownSeconds = 600
        a.excessSeconds = 300
        XCTAssertEqual(a.excessShare ?? 0, 0.5, accuracy: 0.001)
        a.limitKnownSeconds = 30
        XCTAssertNil(a.excessShare, "trop peu de données pour un pourcentage")
    }

    func testTripShareAndStatsSummary() {
        let t = Trip()
        t.limitKnownSeconds = 400
        t.excessSeconds = 200
        XCTAssertEqual(t.excessShare ?? 0, 0.5, accuracy: 0.001)
        t.endDate = Date()
        XCTAssertEqual(StatsViewModel(trips: [t]).summary(for: .all).excessShare ?? 0, 0.5, accuracy: 0.001)
    }

    func testSegmentsFollowExcessSpans() {
        let t0 = Date(timeIntervalSince1970: 1_750_000_000)
        let span = ExcessSpan(id: UUID(), start: t0.addingTimeInterval(10), end: t0.addingTimeInterval(20),
                              isHigh: true, maxExcessKmh: 30)
        XCTAssertEqual(TripDetailViewModel.level(at: t0.addingTimeInterval(15), spans: [span]), .high)
        XCTAssertEqual(TripDetailViewModel.level(at: t0.addingTimeInterval(40), spans: [span]), .none)
        let moderate = ExcessSpan(id: UUID(), start: t0, end: t0.addingTimeInterval(5), isHigh: false, maxExcessKmh: 8)
        XCTAssertEqual(TripDetailViewModel.level(at: t0.addingTimeInterval(2), spans: [moderate]), .moderate)
    }

    func testOldAnalysisJSONStillDecodes() throws {
        let json = #"{"stops":[],"gaps":[],"speedBandSeconds":[1,2],"roads":[],"speeding":[],"limitsChecked":true}"#
        let a = try JSONDecoder().decode(TripAnalysis.self, from: Data(json.utf8))
        XCTAssertTrue(a.limitsChecked)
        XCTAssertTrue(a.excessSpans.isEmpty)
        XCTAssertEqual(a.excessSeconds, 0)
    }
}

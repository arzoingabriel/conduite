import XCTest
@testable import Conduite

final class PhaseTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_750_000_000)

    private func track(_ legs: [(speed: Double, seconds: Int)], lonStep: Double = 0.0002) -> [TrackSample] {
        var t = t0
        var lon = 3.87
        var result: [TrackSample] = []
        for leg in legs {
            for _ in 0..<leg.seconds {
                t = t.addingTimeInterval(1)
                if leg.speed > 3 { lon += lonStep }
                result.append(TrackSample(time: t, latitude: 43.61, longitude: lon, speedKmh: leg.speed, accuracy: 5))
            }
        }
        return result
    }

    func testPhasesSequence() {
        let s = track([(0, 15), (40, 60), (0, 40), (40, 60), (0, 30)])
        let phases = AnalysisEngine.phases(s).map(\.phase)
        XCTAssertEqual(phases.first, .stopped, "attente au départ")
        XCTAssertTrue(phases.contains(.start))
        XCTAssertTrue(phases.contains(.resume), "reprise après l'arrêt")
        XCTAssertEqual(phases.last, .parked)
    }

    func testMovingSecondsExcludesStops() {
        let s = track([(0, 15), (40, 60), (0, 40), (40, 60), (0, 30)])
        let moving = AnalysisEngine.movingSeconds(s)
        XCTAssertEqual(moving, 120, accuracy: 8)
    }

    func testStationaryGapIsAStopNotAGap() {
        // Deux relevés immobiles séparés de 4 minutes au même endroit (trajets reliés après un arrêt).
        var s = track([(40, 30), (0, 20)])
        let last = s.last!
        let resume = TrackSample(time: last.time.addingTimeInterval(240), latitude: last.latitude,
                                 longitude: last.longitude, speedKmh: 0, accuracy: 5)
        s.append(resume)
        s += (1...20).map {
            TrackSample(time: resume.time.addingTimeInterval(Double($0)), latitude: last.latitude,
                        longitude: last.longitude, speedKmh: 0, accuracy: 5)
        }
        XCTAssertTrue(AnalysisEngine.gaps(s).isEmpty, "véhicule resté sur place : ce n'est pas une perte de signal")
        let stops = TripAnalyzer.stops(in: s)
        XCTAssertEqual(stops.count, 1)
        XCTAssertGreaterThan(stops[0].duration, 250)
    }

    func testCreepingJamIsClassifiedAsJam() {
        // Stop-and-go : trois arrêts de 20 s en 3 minutes, rapprochés.
        let s = track([(40, 30), (0, 20), (15, 20), (0, 20), (15, 20), (0, 20), (40, 40), (0, 30)], lonStep: 0.00004)
        let records = AnalysisEngine.classifyStops(TripAnalyzer.stops(in: s), samples: s)
        XCTAssertEqual(records.filter { $0.kind == .jam }.count, 3)
        XCTAssertEqual(records.last?.kind, .parking)
    }

    func testLongPauseIsClassifiedAsPause() {
        let s = track([(40, 30), (0, 700), (40, 30), (0, 30)])
        let records = AnalysisEngine.classifyStops(TripAnalyzer.stops(in: s), samples: s)
        XCTAssertTrue(records.contains { $0.kind == .pause })
    }

    func testFullAnalysisIsConsistent() {
        let s = track([(0, 10), (50, 120), (0, 30), (90, 100), (0, 30)])
        let a = AnalysisEngine.fullAnalysis(s)
        XCTAssertEqual(a.speedBandSeconds.count, 6)
        XCTAssertNotNil(a.parking)
        XCTAssertFalse(a.stops.isEmpty)
        XCTAssertEqual(a.gpsGoodFraction, 1, accuracy: 0.001)
    }
}

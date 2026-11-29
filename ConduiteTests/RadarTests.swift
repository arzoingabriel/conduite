import XCTest
import UserNotifications
@testable import Conduite

final class RadarTests: XCTestCase {
    private let radar = FixedRadar(type: "ETF", limitKmh: 80, latitude: 48.0, longitude: 2.0)

    /// Roule vers le nord en passant à `offsetMeters` à l'est du radar, une position toutes les `step` secondes.
    private func drive(speed: Double, offsetMeters: Double = 0, step: TimeInterval = 1,
                       accuracy: Double = 5, phase: Double = 0) -> [RadarAnalyzer.Sample] {
        let metersPerSecond = speed / 3.6
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let cosLat = cos(48.0 * .pi / 180)
        return (-20...20).map { i in
            let north = metersPerSecond * (Double(i) + phase) * step
            return RadarAnalyzer.Sample(date: start.addingTimeInterval(Double(i + 20) * step),
                                        latitude: 48.0 + north / 111_195.0,
                                        longitude: 2.0 + offsetMeters / (111_195.0 * cosLat),
                                        speedKmh: speed, accuracy: accuracy)
        }
    }

    private func hits(_ samples: [RadarAnalyzer.Sample], radars: [FixedRadar]? = nil) -> [RadarHit] {
        RadarAnalyzer.hits(samples: samples, index: RadarIndex(radars: radars ?? [radar]))
    }

    // MARK: Marge technique

    func testFlashThresholdFollowsTheOfficialMargin() {
        XCTAssertEqual(RadarAnalyzer.flashThreshold(limitKmh: 50), 55, accuracy: 0.001)
        XCTAssertEqual(RadarAnalyzer.flashThreshold(limitKmh: 80), 85, accuracy: 0.001)
        XCTAssertEqual(RadarAnalyzer.flashThreshold(limitKmh: 90), 95, accuracy: 0.001)
        XCTAssertEqual(RadarAnalyzer.flashThreshold(limitKmh: 110), 115.5, accuracy: 0.001)
        XCTAssertEqual(RadarAnalyzer.flashThreshold(limitKmh: 130), 136.5, accuracy: 0.001)
    }

    func testSpeedAboveTheMarginIsAPossibleFlash() {
        let found = hits(drive(speed: 95))
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.speedKmh ?? 0, 95, accuracy: 0.01)
        XCTAssertEqual(found.first?.limitKmh, 80)
        XCTAssertEqual(found.first?.thresholdKmh ?? 0, 85, accuracy: 0.001)
    }

    func testSpeedInsideTheMarginIsNotFlagged() {
        XCTAssertTrue(hits(drive(speed: 84)).isEmpty)
        XCTAssertTrue(hits(drive(speed: 70)).isEmpty)
    }

    func testMarginIsFivePercentAboveOneHundred() {
        let fast = FixedRadar(type: "ETD", limitKmh: 110, latitude: 48.0, longitude: 2.0)
        XCTAssertTrue(hits(drive(speed: 115), radars: [fast]).isEmpty)
        XCTAssertEqual(hits(drive(speed: 117), radars: [fast]).count, 1)
    }

    // MARK: Géométrie et qualité des mesures

    func testFarPassageIsIgnored() {
        XCTAssertTrue(hits(drive(speed: 100, offsetMeters: 100)).isEmpty)
        XCTAssertEqual(hits(drive(speed: 100, offsetMeters: 10)).count, 1)
    }

    func testSparsePositionsStillCatchThePassage() {
        // Une position toutes les 5 s à 95 km/h : plus de 130 m entre deux points, le radar est au milieu d'un segment.
        XCTAssertEqual(hits(drive(speed: 95, step: 5, phase: 0.5)).count, 1)
    }

    func testSignalGapsAreNotInterpolated() {
        XCTAssertTrue(hits(drive(speed: 95, step: 20)).isEmpty)
    }

    func testImprecisePositionsAreIgnored() {
        XCTAssertTrue(hits(drive(speed: 95, accuracy: 80)).isEmpty)
    }

    func testOnlyTheFastestPassagePerRadarIsKept() {
        let slow = drive(speed: 90)
        let later = drive(speed: 100).map {
            RadarAnalyzer.Sample(date: $0.date.addingTimeInterval(3600), latitude: $0.latitude, longitude: $0.longitude,
                                 speedKmh: $0.speedKmh, accuracy: $0.accuracy)
        }
        let found = hits(slow + later)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.speedKmh ?? 0, 100, accuracy: 0.01)
    }

    // MARK: Liste des radars

    func testCatalogParsingSkipsBrokenLines() {
        let text = "type;vma;lat;lon\nETD;80;48.10000;2.30000\nn'importe quoi\nETF;0;48.0;2.0\nETT;50;45.5;4.5\n"
        let radars = RadarCatalog.parse(text)
        XCTAssertEqual(radars.count, 2)
        XCTAssertEqual(radars.first?.limitKmh, 80)
        XCTAssertEqual(radars.last?.type, "ETT")
    }

    func testIndexFindsOnlyCloseRadars() {
        let far = FixedRadar(type: "ETF", limitKmh: 90, latitude: 49.0, longitude: 3.0)
        let index = RadarIndex(radars: [radar, far])
        XCTAssertEqual(index.nearby(latitude: 48.001, longitude: 2.001), [radar])
        XCTAssertTrue(index.nearby(latitude: 45.0, longitude: 0.0).isEmpty)
    }

    func testBundledCatalogIsLoadedAndPlausible() {
        let all = RadarCatalog.shared.radars
        XCTAssertGreaterThan(all.count, 2000, "la liste officielle doit être embarquée dans l'app")
        XCTAssertTrue(all.allSatisfy { $0.limitKmh > 0 && $0.latitude > 41 && $0.latitude < 52 })
    }

    // MARK: Enregistrement

    func testAnalysisKeepsRadarHitsAndReadsOldRecords() throws {
        var analysis = TripAnalysis()
        analysis.radarHits = hits(drive(speed: 95))
        analysis.radarChecked = true
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(analysis)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let back = try decoder.decode(TripAnalysis.self, from: data)
        XCTAssertEqual(back.radarHits.map(\.id), analysis.radarHits.map(\.id))
        XCTAssertTrue(back.radarChecked)

        let old = try decoder.decode(TripAnalysis.self, from: Data("{}".utf8))
        XCTAssertTrue(old.radarHits.isEmpty)
        XCTAssertFalse(old.radarChecked)
    }

    // MARK: Notification : textes et toucher

    func testRadarNotificationOpensTheTrip() throws {
        let tripID = UUID()
        let found = hits(drive(speed: 95))
        let content = NotificationService.radarContent(tripID: tripID, hits: found)
        XCTAssertEqual(content.title, "Possible flash radar")
        XCTAssertEqual(content.body, "95 km/h au passage d'un radar limité à 80 km/h.")
        XCTAssertEqual(NotificationService.route(from: content.userInfo), .trip(tripID))
    }

    func testSeveralRadarsMakeOneSummary() {
        let first = RadarHit(id: UUID(), date: Date(), latitude: 0, longitude: 0, limitKmh: 80, speedKmh: 92, thresholdKmh: 85, radarType: "ETF")
        let second = RadarHit(id: UUID(), date: Date(), latitude: 0, longitude: 0, limitKmh: 50, speedKmh: 71, thresholdKmh: 55, radarType: "ETU")
        XCTAssertEqual(NotificationText.radarBody([first, second]),
                       "2 radars passés au-dessus de la tolérance, jusqu'à 71 km/h pour 50.")
    }

    func testEveryNotificationCarriesAReadableRoute() {
        for item in NotificationService.testSet() {
            let route = NotificationService.testRoute(for: item.id)
            XCTAssertEqual(AppRoute(rawValue: route.rawValue), route, item.id)
        }
        XCTAssertNil(NotificationService.route(from: [:]))
        XCTAssertNil(NotificationService.route(from: ["route": "n'importe quoi"]))
    }
}

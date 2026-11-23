import XCTest
@testable import Conduite

private func iso(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

private func sample(_ t: Date, _ s: Double, lat: Double = 43.61, lon: Double = 3.87, acc: Double = 5) -> TrackSample {
    TrackSample(time: t, latitude: lat, longitude: lon, speedKmh: s, accuracy: acc)
}

final class AnalysisEngineTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_750_000_000)

    func testSpeedBandsCountSeconds() {
        var s: [TrackSample] = []
        for i in 0..<11 { s.append(sample(t0.addingTimeInterval(Double(i)), 20)) }      // 10 s < 30
        for i in 11..<21 { s.append(sample(t0.addingTimeInterval(Double(i)), 100)) }    // 10 s 90–110
        let bands = AnalysisEngine.speedBandSeconds(s)
        XCTAssertEqual(bands.count, 6)
        XCTAssertEqual(bands[0], 10, accuracy: 1)
        XCTAssertEqual(bands[3], 10, accuracy: 1)
    }

    func testGapIsDetectedAndEstimated() {
        let a = sample(t0, 50, lon: 3.870)
        let b = sample(t0.addingTimeInterval(40), 50, lon: 3.875)      // ≈ 400 m en 40 s
        let gaps = AnalysisEngine.gaps([a, b])
        XCTAssertEqual(gaps.count, 1)
        XCTAssertTrue(gaps[0].isPlausible)
        XCTAssertEqual(gaps[0].estimatedMeters, 400, accuracy: 40)
    }

    func testImplausibleGapIsNotReconstructed() {
        let a = sample(t0, 50, lon: 3.87)
        let b = sample(t0.addingTimeInterval(10), 50, lon: 4.50)       // ≈ 50 km en 10 s
        let gaps = AnalysisEngine.gaps([a, b])
        XCTAssertEqual(gaps.count, 1)
        XCTAssertFalse(gaps[0].isPlausible)
        XCTAssertEqual(gaps[0].estimatedMeters, 0)
    }

    func testNormalSamplingHasNoGap() {
        let s = (0..<30).map { sample(t0.addingTimeInterval(Double($0)), 40) }
        XCTAssertTrue(AnalysisEngine.gaps(s).isEmpty)
    }

    // MARK: Arrêts

    func testStopClassification() {
        // départ à l'arrêt 20 s, roule, feu 30 s, roule, stationnement final 40 s
        var s: [TrackSample] = []
        var t = t0
        func add(_ speed: Double, _ seconds: Int) {
            for _ in 0..<seconds { t = t.addingTimeInterval(1); s.append(sample(t, speed)) }
        }
        add(0, 20); add(40, 60); add(0, 30); add(40, 60); add(0, 40)
        let stops = TripAnalyzer.stops(in: s)
        let records = AnalysisEngine.classifyStops(stops, samples: s)
        XCTAssertEqual(records.last?.kind, .parking)
        XCTAssertTrue(records.contains { $0.kind == .trafficLight })
    }

    // MARK: Stationnement

    func testParkingEstimateIsNearTheTrueSpot() {
        var s: [TrackSample] = []
        for i in 0..<10 { s.append(sample(t0.addingTimeInterval(Double(i)), 30, lon: 3.870 + Double(i) * 0.0001)) }
        let spotLat = 43.6100, spotLon = 3.8710
        let jitter: [(Double, Double)] = [(0.00002, 0.00001), (-0.00001, 0.00002), (0.00001, -0.00002), (-0.00002, -0.00001),
                                          (0.00001, 0.00001), (-0.00001, -0.00001), (0.0, 0.00002), (0.00002, 0.0)]
        for (i, j) in jitter.enumerated() {
            s.append(sample(t0.addingTimeInterval(Double(10 + i * 3)), 0, lat: spotLat + j.0, lon: spotLon + j.1, acc: 5))
        }
        // un saut GPS aberrant (repli Wi-Fi) au milieu du stationnement
        s.append(sample(t0.addingTimeInterval(40), 0, lat: spotLat + 0.001, lon: spotLon + 0.001, acc: 60))
        for k in 0..<3 { s.append(sample(t0.addingTimeInterval(Double(43 + k * 3)), 0, lat: spotLat, lon: spotLon, acc: 5)) }

        guard let parking = AnalysisEngine.parking(s) else { return XCTFail("stationnement non détecté") }
        let error = TripAnalyzer.distance(parking.latitude, parking.longitude, spotLat, spotLon)
        XCTAssertLessThan(error, 5, "erreur \(error) m")
        XCTAssertLessThan(parking.accuracyMeters, 12)
        XCTAssertGreaterThan(parking.confidence, 0.5)
        XCTAssertGreaterThanOrEqual(parking.fixCount, 8)
    }

    func testParkingNeedsEnoughStableFixes() {
        let s = (0..<10).map { sample(t0.addingTimeInterval(Double($0)), 30) } + [sample(t0.addingTimeInterval(11), 0)]
        XCTAssertNil(AnalysisEngine.parking(s))
    }

    func testPoorAccuracyLowersConfidence() {
        func build(acc: Double) -> [TrackSample] {
            (0..<12).map { sample(t0.addingTimeInterval(Double($0 * 3)), 0, lat: 43.6100 + Double($0 % 3) * 0.00005, lon: 3.871, acc: acc) }
        }
        let good = AnalysisEngine.parking(build(acc: 5))
        let bad = AnalysisEngine.parking(build(acc: 30))
        XCTAssertNotNil(good); XCTAssertNotNil(bad)
        XCTAssertGreaterThan(good!.confidence, bad!.confidence)
    }

    // MARK: Soleil et nuit

    func testSunriseAndSunsetMontpellierSummer() {
        let sun = SolarCalculator.sunriseSunset(on: iso("2025-06-21T12:00:00Z"), latitude: 43.61, longitude: 3.87)
        XCTAssertNotNil(sun)
        let hours = { (d: Date) -> Double in d.timeIntervalSince(iso("2025-06-21T00:00:00Z")) / 3600 }
        XCTAssertEqual(hours(sun!.sunrise), 4.18, accuracy: 0.35)    // ≈ 04:11 UTC
        XCTAssertEqual(hours(sun!.sunset), 19.35, accuracy: 0.35)    // ≈ 19:21 UTC
    }

    func testSunriseAndSunsetMontpellierWinter() {
        let sun = SolarCalculator.sunriseSunset(on: iso("2025-12-21T12:00:00Z"), latitude: 43.61, longitude: 3.87)
        XCTAssertNotNil(sun)
        let hours = { (d: Date) -> Double in d.timeIntervalSince(iso("2025-12-21T00:00:00Z")) / 3600 }
        XCTAssertEqual(hours(sun!.sunrise), 7.2, accuracy: 0.35)
        XCTAssertEqual(hours(sun!.sunset), 16.3, accuracy: 0.35)
    }

    func testDaylightAtDifferentHours() {
        XCTAssertTrue(SolarCalculator.isDaylight(at: iso("2025-06-21T12:00:00Z"), latitude: 43.61, longitude: 3.87))
        XCTAssertFalse(SolarCalculator.isDaylight(at: iso("2025-06-21T23:30:00Z"), latitude: 43.61, longitude: 3.87))
        XCTAssertFalse(SolarCalculator.isDaylight(at: iso("2025-12-21T18:00:00Z"), latitude: 43.61, longitude: 3.87))
        XCTAssertTrue(SolarCalculator.isDaylight(at: iso("2025-12-21T11:00:00Z"), latitude: 43.61, longitude: 3.87))
    }

    func testNightPortionOfATrip() {
        let night = iso("2025-12-21T20:00:00Z")
        var s: [TrackSample] = []
        for i in 0..<60 { s.append(sample(night.addingTimeInterval(Double(i)), 50, lon: 3.87 + Double(i) * 0.0002)) }
        let result = AnalysisEngine.night(s)
        XCTAssertEqual(result.seconds, 59, accuracy: 2)
        XCTAssertGreaterThan(result.meters, 500)

        let day = iso("2025-12-21T11:00:00Z")
        var d: [TrackSample] = []
        for i in 0..<60 { d.append(sample(day.addingTimeInterval(Double(i)), 50, lon: 3.87 + Double(i) * 0.0002)) }
        XCTAssertEqual(AnalysisEngine.night(d).seconds, 0)
    }

    // MARK: Qualité GPS

    func testQuality() {
        let s = [sample(t0, 10, acc: 5), sample(t0.addingTimeInterval(1), 10, acc: 8), sample(t0.addingTimeInterval(2), 10, acc: 20), sample(t0.addingTimeInterval(3), 10, acc: 4)]
        let q = AnalysisEngine.quality(s)
        XCTAssertEqual(q.goodFraction, 0.75, accuracy: 0.001)
        XCTAssertEqual(q.meanAccuracy, 9.25, accuracy: 0.001)
    }
}

// MARK: - Lieux, similarité, aller-retour, destinations

private func route(_ id: UUID = UUID(), start: String, minutes: Double, from: GeoPoint, to: GeoPoint, offset: Double = 0, distance: Double = 8000) -> RouteSummary {
    let s = iso(start)
    let path = (0..<40).map { i -> GeoPoint in
        let f = Double(i) / 39
        return GeoPoint(latitude: from.latitude + (to.latitude - from.latitude) * f + offset,
                        longitude: from.longitude + (to.longitude - from.longitude) * f + offset)
    }
    return RouteSummary(id: id, start: s, end: s.addingTimeInterval(minutes * 60),
                        startPoint: path.first!, endPoint: path.last!, path: path,
                        distance: distance, duration: minutes * 60, averageMovingKmh: 40, maxKmh: 90,
                        stopCount: 2, stoppedSeconds: 60, speedingCount: 0)
}

final class PlaceIntelligenceTests: XCTestCase {
    private let home = GeoPoint(latitude: 43.600, longitude: 3.870)
    private let work = GeoPoint(latitude: 43.650, longitude: 3.950)
    private let far = GeoPoint(latitude: 43.700, longitude: 4.100)

    func testSimilarRoutesAreMatched() {
        let a = route(start: "2025-03-03T07:30:00Z", minutes: 20, from: home, to: work)
        let b = route(start: "2025-03-04T07:35:00Z", minutes: 22, from: home, to: work, offset: 0.0004)
        XCTAssertGreaterThanOrEqual(RouteSimilarity.similarity(a, b), RouteSimilarity.threshold)
    }

    func testDifferentDestinationsAreNotSimilar() {
        let a = route(start: "2025-03-03T07:30:00Z", minutes: 20, from: home, to: work)
        let c = route(start: "2025-03-05T07:30:00Z", minutes: 35, from: home, to: far, distance: 20000)
        XCTAssertEqual(RouteSimilarity.similarity(a, c), 0)
    }

    func testHabitualDurationNeedsHistory() {
        let a = route(start: "2025-03-10T07:30:00Z", minutes: 32, from: home, to: work)
        let two = (0..<2).map { route(start: "2025-03-0\($0 + 1)T07:30:00Z", minutes: 20, from: home, to: work) }
        XCTAssertNil(RouteSimilarity.durationNote(for: a, in: two))
    }

    func testDurationNoteWording() {
        let past = (1...4).map { route(start: "2025-03-0\($0)T07:30:00Z", minutes: 20, from: home, to: work) }
        let longer = route(start: "2025-03-10T07:30:00Z", minutes: 32, from: home, to: work)
        XCTAssertEqual(RouteSimilarity.durationNote(for: longer, in: past + [longer]),
                       "Ce trajet a duré 12 minutes de plus que votre moyenne habituelle.")
        let shorter = route(start: "2025-03-11T07:30:00Z", minutes: 14, from: home, to: work)
        XCTAssertEqual(RouteSimilarity.durationNote(for: shorter, in: past + [shorter]),
                       "Ce trajet a duré 6 minutes de moins que votre moyenne habituelle.")
        let similar = route(start: "2025-03-12T07:30:00Z", minutes: 21, from: home, to: work)
        XCTAssertNil(RouteSimilarity.durationNote(for: similar, in: past + [similar]), "écart trop faible")
    }

    func testRoundTripIsAssociated() {
        let outbound = route(start: "2025-03-03T07:30:00Z", minutes: 20, from: home, to: work)
        let back = route(start: "2025-03-03T17:40:00Z", minutes: 25, from: work, to: home)
        let other = route(start: "2025-03-03T12:00:00Z", minutes: 10, from: home, to: far, distance: 15000)
        let partner = RoundTrips.partner(of: outbound, in: [outbound, back, other])
        XCTAssertEqual(partner?.id, back.id)
        XCTAssertEqual(RoundTrips.partner(of: back, in: [outbound, back, other])?.id, outbound.id)
    }

    func testNoRoundTripWithoutMatch() {
        let outbound = route(start: "2025-03-03T07:30:00Z", minutes: 20, from: home, to: work)
        let unrelated = route(start: "2025-03-03T17:40:00Z", minutes: 25, from: far, to: work, distance: 15000)
        XCTAssertNil(RoundTrips.partner(of: outbound, in: [outbound, unrelated]))
        let tooLate = route(start: "2025-03-05T17:40:00Z", minutes: 25, from: work, to: home)
        XCTAssertNil(RoundTrips.partner(of: outbound, in: [outbound, tooLate]))
    }

    func testRecurringDestinationSuggestion() {
        let gym = GeoPoint(latitude: 43.6200, longitude: 3.8800)
        let arrivals = ["2025-03-03T18:00:00Z", "2025-03-05T18:10:00Z", "2025-03-07T17:55:00Z"].map {
            (point: GeoPoint(latitude: gym.latitude + Double.random(in: -0.0003...0.0003), longitude: gym.longitude), date: iso($0))
        }
        let found = RecurringDestinations.suggestions(arrivals: arrivals, savedPlaces: [], dismissed: [])
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.visits, 3)
    }

    func testRecurringIgnoresSavedAndDismissedAndSameDay() {
        let spot = GeoPoint(latitude: 43.62, longitude: 3.88)
        let days = ["2025-03-03T18:00:00Z", "2025-03-05T18:00:00Z", "2025-03-07T18:00:00Z"]
        let arrivals = days.map { (point: spot, date: iso($0)) }
        XCTAssertTrue(RecurringDestinations.suggestions(arrivals: arrivals, savedPlaces: [(point: spot, radius: 200)], dismissed: []).isEmpty)
        XCTAssertTrue(RecurringDestinations.suggestions(arrivals: arrivals, savedPlaces: [], dismissed: [spot]).isEmpty)
        let sameDay = ["2025-03-03T08:00:00Z", "2025-03-03T12:00:00Z", "2025-03-03T18:00:00Z"].map { (point: spot, date: iso($0)) }
        XCTAssertTrue(RecurringDestinations.suggestions(arrivals: sameDay, savedPlaces: [], dismissed: []).isEmpty, "un seul jour : pas régulier")
    }
}

// MARK: - Carburant

final class FuelMathTests: XCTestCase {
    private func entry(_ day: Int, qty: Double, cost: Double, odo: Double, full: Bool = true) -> FuelSample {
        FuelSample(date: Date(timeIntervalSince1970: 1_750_000_000 + Double(day) * 86_400), quantity: qty, totalCost: cost, odometerKm: odo, isFullTank: full)
    }

    func testMeasuredConsumption() {
        let entries = [entry(0, qty: 40, cost: 72, odo: 10_000), entry(10, qty: 35, cost: 63, odo: 10_500), entry(20, qty: 36, cost: 64.8, odo: 11_000)]
        let r = FuelMath.result(entries: entries, trackedKm: { _, _ in 0 })
        XCTAssertEqual(r?.reliability, .measured)
        XCTAssertEqual(r?.consumption ?? 0, 7.1, accuracy: 0.01)          // (35+36)/1000 km
        XCTAssertEqual(r?.costPerKm ?? 0, 0.1278, accuracy: 0.001)
    }

    func testEstimatedFallbackIsLabelled() {
        let entries = [entry(0, qty: 40, cost: 72, odo: 0), entry(10, qty: 35, cost: 63, odo: 0)]
        let r = FuelMath.result(entries: entries, trackedKm: { _, _ in 500 })
        XCTAssertEqual(r?.reliability, .estimated)
        XCTAssertEqual(r?.consumption ?? 0, 7.0, accuracy: 0.01)
    }

    func testPartialFillsAreNotUsedForConsumption() {
        let entries = [entry(0, qty: 40, cost: 72, odo: 10_000), entry(10, qty: 20, cost: 36, odo: 10_300, full: false)]
        XCTAssertNil(FuelMath.result(entries: entries, trackedKm: { _, _ in 0 }))
    }

    func testTripEstimate() {
        let e = FuelMath.tripEstimate(distanceMeters: 25_000, consumptionPer100: 6.4, pricePerUnit: 1.80)
        XCTAssertEqual(e?.liters ?? 0, 1.6, accuracy: 0.001)
        XCTAssertEqual(e?.cost ?? 0, 2.88, accuracy: 0.001)
        XCTAssertEqual(e?.costPerKm ?? 0, 0.1152, accuracy: 0.0005)
        XCTAssertNil(FuelMath.tripEstimate(distanceMeters: 0, consumptionPer100: 6, pricePerUnit: 1.8))
    }

    func testPricesAndMonthlySpend() {
        XCTAssertEqual(FuelMath.pricePerUnit(cost: 72, quantity: 40) ?? 0, 1.8, accuracy: 0.0001)
        XCTAssertNil(FuelMath.pricePerUnit(cost: 0, quantity: 40))
        let entries = [entry(0, qty: 40, cost: 72, odo: 0), entry(1, qty: 30, cost: 60, odo: 0), entry(40, qty: 30, cost: 55, odo: 0)]
        let months = FuelMath.monthlySpend(entries)
        XCTAssertGreaterThanOrEqual(months.count, 2)
        XCTAssertEqual(months.map(\.euros).reduce(0, +), 187, accuracy: 0.001)
    }
}

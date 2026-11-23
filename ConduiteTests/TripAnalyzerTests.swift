import XCTest
@testable import Conduite

/// Générateur de trajets synthétiques : la vitesse est lissée sur 3 s comme dans l'app.
private struct TrackBuilder {
    var samples: [TrackSample] = []
    private var time = Date(timeIntervalSince1970: 1_700_000_000)
    private var distance = 0.0
    private var raw: [Double] = []
    /// Direction constante vers l'est, à latitude de Montpellier.
    private let lat = 43.61
    private let lon0 = 3.87

    mutating func push(speedMs: Double, seconds: Int = 1, gap: Bool = false) {
        for _ in 0..<seconds {
            time = time.addingTimeInterval(1)
            distance += speedMs
            raw.append(speedMs * 3.6)
            let window = raw.suffix(3)
            let smooth = window.reduce(0, +) / Double(window.count)
            let lon = lon0 + distance / (111_320 * cos(lat * .pi / 180))
            samples.append(TrackSample(time: time, latitude: lat, longitude: lon, speedKmh: smooth))
        }
    }

    /// Signal perdu `seconds` secondes à vitesse constante : la position saute, sans échantillon.
    mutating func tunnel(seconds: Int, speedMs: Double) {
        time = time.addingTimeInterval(Double(seconds))
        distance += speedMs * Double(seconds)
    }

    /// Accélération ou freinage linéaire de `from` à `to` (m/s) avec l'accélération `a` (m/s²).
    mutating func ramp(from: Double, to: Double, accel a: Double) {
        var v = from
        let step = to > from ? a : -a
        while (step > 0 && v < to) || (step < 0 && v > to) {
            v += step
            push(speedMs: max(0, v))
        }
    }
}

final class TripAnalyzerTests: XCTestCase {
    /// Métro / tram : accélérations 1,0 m/s², arrêts de 20 à 30 s toutes les ~1,2 km.
    private func transitTrack(withTunnel: Bool = false) -> [TrackSample] {
        var b = TrackBuilder()
        b.push(speedMs: 0, seconds: 20)                 // attente au départ
        for station in 0..<6 {
            b.ramp(from: 0, to: 17, accel: 1.0)         // ~61 km/h
            b.push(speedMs: 17, seconds: 45)
            if withTunnel && station == 2 { b.tunnel(seconds: 40, speedMs: 17) }
            b.ramp(from: 17, to: 0, accel: 1.0)
            b.push(speedMs: 0, seconds: station % 2 == 0 ? 25 : 30)
        }
        b.push(speedMs: 0, seconds: 20)
        return b.samples
    }

    /// Voiture en ville : accélérations de 2,5 m/s², feux de durées et d'espacements irréguliers.
    private func carCityTrack() -> [TrackSample] {
        var b = TrackBuilder()
        b.push(speedMs: 0, seconds: 20)
        let cruises = [12, 55, 20, 80, 8, 33]
        let reds = [14, 48, 9, 70, 22, 40]
        for i in 0..<cruises.count {
            b.ramp(from: 0, to: 14, accel: 2.6)
            b.push(speedMs: 14, seconds: cruises[i])
            b.ramp(from: 14, to: 0, accel: 3.0)
            b.push(speedMs: 0, seconds: reds[i])
        }
        b.push(speedMs: 0, seconds: 20)
        return b.samples
    }

    /// Voiture sur autoroute : aucune station.
    private func carHighwayTrack() -> [TrackSample] {
        var b = TrackBuilder()
        b.push(speedMs: 0, seconds: 20)
        b.ramp(from: 0, to: 33, accel: 1.8)
        b.push(speedMs: 33, seconds: 600)
        b.ramp(from: 33, to: 0, accel: 2.0)
        b.push(speedMs: 0, seconds: 20)
        return b.samples
    }

    // MARK: - Arrêts

    func testStopsAreDetectedWithDuration() {
        var b = TrackBuilder()
        b.push(speedMs: 0, seconds: 15)
        b.ramp(from: 0, to: 12, accel: 2)
        b.push(speedMs: 12, seconds: 30)
        b.ramp(from: 12, to: 0, accel: 2)
        b.push(speedMs: 0, seconds: 35)
        b.ramp(from: 0, to: 12, accel: 2)
        b.push(speedMs: 12, seconds: 30)
        b.ramp(from: 12, to: 0, accel: 2)
        b.push(speedMs: 0, seconds: 15)

        let all = TripAnalyzer.stops(in: b.samples)
        XCTAssertEqual(all.count, 3, "départ, arrêt intermédiaire, stationnement final")
        let inter = TripAnalyzer.intermediateStops(all, in: b.samples)
        XCTAssertEqual(inter.count, 1)
        XCTAssertEqual(inter[0].duration, 35, accuracy: 6)
    }

    func testShortStopIsIgnored() {
        var b = TrackBuilder()
        b.push(speedMs: 10, seconds: 20)
        b.push(speedMs: 0, seconds: 4)
        b.push(speedMs: 10, seconds: 20)
        XCTAssertTrue(TripAnalyzer.stops(in: b.samples).isEmpty)
    }

    func testSignalLossDoesNotCreateAFakeStop() {
        var b = TrackBuilder()
        b.push(speedMs: 0, seconds: 5)
        b.push(speedMs: 0, seconds: 12)
        b.tunnel(seconds: 60, speedMs: 15)
        b.push(speedMs: 0, seconds: 12)
        // Aucun arrêt ne doit « traverser » la coupure de 60 s.
        for stop in TripAnalyzer.stops(in: b.samples) {
            XCTAssertLessThan(stop.duration, 30)
        }
    }

    // MARK: - Transport en commun

    func testMetroLikeTripIsClassifiedAsTransit() {
        let result = TripAnalyzer.transitAssessment(transitTrack())
        XCTAssertTrue(result.isTransit, "confiance \(result.confidence) \(result.reasons)")
    }

    func testMetroWithTunnelGainsConfidence() {
        let plain = TripAnalyzer.transitAssessment(transitTrack())
        let tunnel = TripAnalyzer.transitAssessment(transitTrack(withTunnel: true))
        XCTAssertGreaterThanOrEqual(tunnel.confidence, plain.confidence)
        XCTAssertTrue(tunnel.isTransit)
    }

    func testCarInCityWithTrafficLightsIsNotTransit() {
        let result = TripAnalyzer.transitAssessment(carCityTrack())
        XCTAssertFalse(result.isTransit, "confiance \(result.confidence) \(result.reasons)")
    }

    func testHighwayCarIsNotTransit() {
        let result = TripAnalyzer.transitAssessment(carHighwayTrack())
        XCTAssertFalse(result.isTransit)
        XCTAssertEqual(result.confidence, 0, "pas d'arrêt intermédiaire : jamais classé")
    }

    func testTooShortTrackIsNeverClassified() {
        var b = TrackBuilder()
        b.push(speedMs: 10, seconds: 10)
        XCTAssertFalse(TripAnalyzer.transitAssessment(b.samples).isTransit)
    }

    // MARK: - Vitesse maximale tenue

    func testMaxSpeedHold() {
        var b = TrackBuilder()
        b.push(speedMs: 20, seconds: 10)
        b.push(speedMs: 40, seconds: 8)        // 144 km/h pendant 8 s
        b.push(speedMs: 20, seconds: 10)
        let hold = TripAnalyzer.maxSpeedHold(b.samples)
        XCTAssertGreaterThanOrEqual(hold, 6)
        XCTAssertLessThanOrEqual(hold, 9)
    }
}

final class FormattingAndNotificationTests: XCTestCase {
    func testTripFinishedBodyHasTheExactStructure() {
        let body = NotificationText.tripFinishedBody(duration: 32 * 60, distanceMeters: 24_600, maxSpeedKmh: 112)
        XCTAssertTrue(body.hasPrefix("32 min · 24"), body)
        XCTAssertTrue(body.hasSuffix(" km · 112 km/h"), body)
        XCTAssertEqual(body.components(separatedBy: " · ").count, 3)
    }

    func testFixedNotificationTexts() {
        XCTAssertEqual(NotificationText.tripFinishedTitle, "Trajet terminé")
        XCTAssertEqual(NotificationText.weeklyTitle, "Votre bilan hebdomadaire est prêt")
        XCTAssertEqual(NotificationText.weeklyBody, "Découvrez votre activité de conduite de la semaine.")
        XCTAssertEqual(NotificationText.monthlyTitle, "Votre bilan mensuel est prêt")
        XCTAssertEqual(NotificationText.monthlyBody, "Retrouvez le récapitulatif de votre activité de conduite.")
        XCTAssertEqual(NotificationText.recordTitle, "Nouvelle vitesse maximale")
        XCTAssertEqual(NotificationText.locationTitle, "Activez votre localisation")
        XCTAssertEqual(NotificationText.locationBody,
                       "Autorisez l'accès à votre position pour continuer à suivre vos trajets.")
    }

    func testRecordBody() {
        XCTAssertEqual(NotificationText.recordBody(speedKmh: 156, seconds: 8), "156 km/h pendant 8 secondes")
        XCTAssertEqual(NotificationText.recordBody(speedKmh: 130, seconds: 1), "130 km/h pendant 1 seconde")
        XCTAssertEqual(NotificationText.recordBody(speedKmh: 130, seconds: 120), "130 km/h pendant 2 minutes")
    }

    func testSpeedRecordRules() {
        XCTAssertFalse(NotificationText.isNewRecord(newMax: 150, previousMax: nil), "pas de record sans historique")
        XCTAssertFalse(NotificationText.isNewRecord(newMax: 120, previousMax: 130))
        XCTAssertFalse(NotificationText.isNewRecord(newMax: 130.4, previousMax: 130))
        XCTAssertTrue(NotificationText.isNewRecord(newMax: 156, previousMax: 130))
    }

    func testAverageSpeedsAreDistinct() {
        let trip = Trip()
        trip.distance = 10_000
        trip.duration = 1200
        trip.movingDuration = 900
        XCTAssertEqual(trip.averageOverallSpeed, 30, accuracy: 0.01)
        XCTAssertEqual(trip.averageMovingSpeed, 40, accuracy: 0.01)
    }

    func testTransportDefaultsToCar() {
        let trip = Trip()
        XCTAssertEqual(trip.transport, .car)
        trip.transport = .transit
        XCTAssertEqual(trip.transportRawValue, "transit")
    }
}

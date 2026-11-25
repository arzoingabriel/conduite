import XCTest
import SwiftData
@testable import Conduite

/// Tests de bout en bout sur une base en mémoire : enregistrement, analyse, fusion, export, restauration.
@MainActor
final class IntegrationTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private let base = Date(timeIntervalSince1970: 1_750_000_000)

    override func setUpWithError() throws {
        container = try ModelContainer(for: Persistence.schema,
                                       configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
    }

    // MARK: Aides

    /// Vitesses (km/h) d'une rampe d'accélération ou de freinage, une valeur par seconde.
    private func ramp(from: Double, to: Double, accel: Double) -> [Double] {
        var v = from / 3.6
        let target = to / 3.6
        var result: [Double] = []
        let step = target > v ? accel : -accel
        while (step > 0 && v < target) || (step < 0 && v > target) {
            v += step
            result.append(max(0, v) * 3.6)
        }
        return result
    }

    @discardableResult
    private func makeTrip(start: Date, speeds: [Double], lat: Double = 43.61, lon0: Double = 3.87, accuracy: Double = 5) -> Trip {
        let trip = Trip(startDate: start, isAutoDetected: true)
        context.insert(trip)
        var t = start
        var lon = lon0
        for speed in speeds {
            t = t.addingTimeInterval(1)
            if speed > 3 { lon += speed / 3.6 / 80_630 }
            let p = LocationPoint(timestamp: t, latitude: lat, longitude: lon, speed: speed, altitude: 40, horizontalAccuracy: accuracy)
            context.insert(p)
            p.trip = trip
        }
        trip.endDate = t
        TripMetrics.recompute(trip)
        return trip
    }

    private func transitSpeeds() -> [Double] {
        var s = [Double](repeating: 0, count: 15)
        for _ in 0..<6 {
            s += ramp(from: 0, to: 61, accel: 1.0)
            s += [Double](repeating: 61, count: 45)
            s += ramp(from: 61, to: 0, accel: 1.0)
            s += [Double](repeating: 0, count: 25)
        }
        return s
    }

    private func carSpeeds() -> [Double] {
        var s = [Double](repeating: 0, count: 15)
        for (cruise, red) in zip([12, 55, 20, 80, 8, 33], [14, 48, 9, 70, 22, 40]) {
            s += ramp(from: 0, to: 50, accel: 2.6)
            s += [Double](repeating: 50, count: cruise)
            s += ramp(from: 50, to: 0, accel: 3.0)
            s += [Double](repeating: 0, count: red)
        }
        return s
    }

    // MARK: Analyse d'un trajet enregistré

    func testRecordedTransitTripIsExcludedFromStats() {
        let trip = makeTrip(start: base, speeds: transitSpeeds())
        XCTAssertEqual(trip.transport, .transit)
        XCTAssertFalse(trip.isDriver, "un transport en commun détecté ne compte pas dans les statistiques")
        XCTAssertGreaterThanOrEqual(trip.stopCount, 5)
        let stats = StatsViewModel(trips: [trip]).summary(for: .all)
        XCTAssertEqual(stats.count, 0)
    }

    func testRecordedCarTripStaysACarTrip() {
        let trip = makeTrip(start: base, speeds: carSpeeds())
        XCTAssertEqual(trip.transport, .car)
        XCTAssertTrue(trip.isDriver)
        XCTAssertEqual(StatsViewModel(trips: [trip]).summary(for: .all).count, 1)
    }

    func testUserChoiceOverridesAutomaticDetection() {
        let trip = makeTrip(start: base, speeds: transitSpeeds())
        TripActions.setDriver(true, for: trip, context: context)
        XCTAssertTrue(trip.isDriver)
        XCTAssertEqual(trip.transport, .car)
        TripMetrics.recompute(trip)                      // nouveau calcul : la décision de l'utilisateur est conservée
        XCTAssertEqual(trip.transport, .car)
        XCTAssertTrue(trip.isDriver)
    }

    func testAnalysisIsStoredAndParkingIsFound() {
        let trip = makeTrip(start: base, speeds: carSpeeds() + [Double](repeating: 0, count: 60))
        let analysis = trip.analysis
        XCTAssertFalse(analysis.stops.isEmpty)
        XCTAssertNotNil(analysis.parking)
        XCTAssertEqual(analysis.speedBandSeconds.count, 6)
        XCTAssertGreaterThan(trip.averageMovingSpeed, trip.averageOverallSpeed, "la moyenne en mouvement exclut les arrêts")
        XCTAssertFalse(trip.routePathJSON.isEmpty)
        XCTAssertEqual(TripAnalyzer.decodePath(trip.routePathJSON).count, 40)
    }

    // MARK: Reprise de circulation

    func testResumedTripIsMergedWithThePreviousOne() throws {
        let a = makeTrip(start: base, speeds: [Double](repeating: 0, count: 5) + ramp(from: 0, to: 50, accel: 2) + [Double](repeating: 50, count: 120) + ramp(from: 50, to: 0, accel: 3))
        let lastLon = a.sortedPoints.last!.longitude
        let b = makeTrip(start: a.endDate!.addingTimeInterval(120),
                         speeds: ramp(from: 0, to: 50, accel: 2) + [Double](repeating: 50, count: 120) + ramp(from: 50, to: 0, accel: 3),
                         lon0: lastLon)
        let survivor = TripActions.autoMergeIfResumed(b, context: context)
        XCTAssertEqual(survivor.id, a.id)
        let trips = try context.fetch(FetchDescriptor<Trip>())
        XCTAssertEqual(trips.count, 1)
        XCTAssertGreaterThan(a.duration, 250)
    }

    func testFarAwayTripIsNotMerged() throws {
        let a = makeTrip(start: base, speeds: ramp(from: 0, to: 50, accel: 2) + [Double](repeating: 50, count: 120) + ramp(from: 50, to: 0, accel: 3))
        let b = makeTrip(start: a.endDate!.addingTimeInterval(120), speeds: ramp(from: 0, to: 50, accel: 2) + [Double](repeating: 50, count: 120),
                         lon0: 3.95)
        XCTAssertEqual(TripActions.autoMergeIfResumed(b, context: context).id, b.id)
        XCTAssertEqual(try context.fetch(FetchDescriptor<Trip>()).count, 2)
    }

    func testLateTripIsNotMerged() throws {
        let a = makeTrip(start: base, speeds: ramp(from: 0, to: 50, accel: 2) + [Double](repeating: 50, count: 120) + ramp(from: 50, to: 0, accel: 3))
        let lastLon = a.sortedPoints.last!.longitude
        let b = makeTrip(start: a.endDate!.addingTimeInterval(900), speeds: ramp(from: 0, to: 50, accel: 2) + [Double](repeating: 50, count: 120),
                         lon0: lastLon)
        XCTAssertEqual(TripActions.autoMergeIfResumed(b, context: context).id, b.id)
    }

    // MARK: Lieux

    func testPlaceClassification() {
        let trip = makeTrip(start: base, speeds: ramp(from: 0, to: 50, accel: 2) + [Double](repeating: 50, count: 100) + ramp(from: 50, to: 0, accel: 3))
        let first = trip.sortedPoints.first!, last = trip.sortedPoints.last!
        let home = SavedPlace(name: "Domicile", icon: "house.fill", latitude: first.latitude, longitude: first.longitude)
        let work = SavedPlace(name: "Travail", icon: "briefcase.fill", latitude: last.latitude, longitude: last.longitude)
        context.insert(home); context.insert(work)
        PlaceClassifier.apply(to: trip, places: [home, work])
        XCTAssertEqual(trip.startPlaceName, "Domicile")
        XCTAssertEqual(trip.endPlaceName, "Travail")
        // La correction manuelle de l'utilisateur est préservée.
        trip.isPlaceUserSet = true
        trip.endPlaceName = "Autre"
        PlaceClassifier.apply(to: trip, places: [home, work])
        XCTAssertEqual(trip.endPlaceName, "Autre")
    }

    func testPlaceMatchingToleratesLateStartAndUsesRestingOrigin() {
        let trip = makeTrip(start: base, speeds: ramp(from: 0, to: 50, accel: 2) + [Double](repeating: 50, count: 100) + ramp(from: 50, to: 0, accel: 3))
        let first = trip.sortedPoints.first!
        // « Domicile » à ~180 m du premier point enregistré, rayon 100 m : seule la marge de tolérance le retrouve.
        let home = SavedPlace(name: "Domicile", icon: "house.fill", latitude: first.latitude - 0.0016, longitude: first.longitude)
        home.radius = 100
        context.insert(home)
        PlaceClassifier.apply(to: trip, places: [home])
        XCTAssertEqual(trip.startPlaceName, "Domicile")
        // Un lieu vraiment trop loin n'est pas retenu.
        let far = SavedPlace(name: "Loin", icon: "mappin.circle.fill", latitude: first.latitude - 0.01, longitude: first.longitude)
        far.radius = 100
        context.insert(far)
        trip.isPlaceUserSet = false
        PlaceClassifier.apply(to: trip, places: [far])
        XCTAssertEqual(trip.startPlaceName, "")
        // La position au repos avant le départ est prioritaire.
        trip.originLatitude = far.latitude
        trip.originLongitude = far.longitude
        PlaceClassifier.apply(to: trip, places: [far])
        XCTAssertEqual(trip.startPlaceName, "")  // périmée (> 800 m du premier point) : ignorée
        trip.originLatitude = first.latitude - 0.0016
        trip.originLongitude = first.longitude
        PlaceClassifier.apply(to: trip, places: [home])
        XCTAssertEqual(trip.startPlaceName, "Domicile")
    }

    // MARK: Export et restauration

    func testFullExportAndRestoreRoundTrip() throws {
        let vehicle = Vehicle(name: "Clio", plate: "AB-123-CD", fuelType: .petrol, odometerKm: 10_000)
        context.insert(vehicle)
        let fuel = FuelEntry(date: base, quantity: 40, totalCost: 72, odometerKm: 10_100)
        context.insert(fuel); fuel.vehicle = vehicle
        let place = SavedPlace(name: "Maison", icon: "house.fill", latitude: 43.61, longitude: 3.87)
        context.insert(place)
        let trip = makeTrip(start: base, speeds: carSpeeds())
        trip.vehicle = vehicle
        trip.name = "Maison → Travail"
        let event = DrivingEvent(type: .hardBraking, severity: .high, value: 0.6, timestamp: base.addingTimeInterval(100), latitude: 43.61, longitude: 3.871)
        event.speedKmh = 72
        context.insert(event); event.trip = trip
        try context.save()

        let url = try ExportService.fullJSON(context: context)
        let json = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(json.contains("conduite-export"))
        XCTAssertTrue(json.contains("horizontalAccuracy"), "les informations de fiabilité sont exportées")

        // Restauration dans une base vide.
        let other = try ModelContainer(for: Persistence.schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let result = try ExportService.importJSON(from: url, context: other.mainContext)
        XCTAssertEqual(result.trips, 1)
        XCTAssertEqual(result.vehicles, 1)
        XCTAssertEqual(result.fuel, 1)
        XCTAssertEqual(result.places, 1)

        let restored = try other.mainContext.fetch(FetchDescriptor<Trip>())
        XCTAssertEqual(restored.count, 1)
        XCTAssertEqual(restored[0].id, trip.id)
        XCTAssertEqual(restored[0].name, "Maison → Travail")
        XCTAssertEqual(restored[0].sortedPoints.count, trip.sortedPoints.count)
        XCTAssertEqual(restored[0].sortedEvents.first?.speedKmh ?? 0, 72, accuracy: 0.01)
        XCTAssertEqual(restored[0].vehicle?.name, "Clio")
        XCTAssertEqual(restored[0].distance, trip.distance, accuracy: 0.01)
        XCTAssertEqual(restored[0].analysis.stops.count, trip.analysis.stops.count)

        // Une seconde restauration ne duplique rien et ne supprime rien.
        let again = try ExportService.importJSON(from: url, context: other.mainContext)
        XCTAssertEqual(again.trips, 0)
        XCTAssertEqual(again.skipped, 1)
        XCTAssertEqual(try other.mainContext.fetch(FetchDescriptor<Trip>()).count, 1)
    }

    func testInvalidBackupIsRejectedWithoutTouchingData() throws {
        makeTrip(start: base, speeds: carSpeeds())
        try context.save()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("invalide.json")
        try "{\"hello\":1}".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try ExportService.importJSON(from: url, context: context))
        XCTAssertEqual(try context.fetch(FetchDescriptor<Trip>()).count, 1)
    }

    func testCSVExportsHaveHeadersAndUnits() throws {
        let trip = makeTrip(start: base, speeds: carSpeeds())
        let all = try String(contentsOf: ExportService.tripsCSV([trip]), encoding: .utf8)
        XCTAssertTrue(all.hasPrefix("id,debut,fin,nom,vehicule,conducteur,mode,distance_km,"))
        XCTAssertEqual(all.components(separatedBy: "\n").count, 2)
        let one = try String(contentsOf: ExportService.csv(for: trip), encoding: .utf8)
        XCTAssertTrue(one.contains("precision_m"))
        XCTAssertTrue(one.contains("arret,debut,fin"))
        let gpx = try String(contentsOf: ExportService.gpx(for: trip), encoding: .utf8)
        XCTAssertTrue(gpx.contains("<trkpt"))
        XCTAssertTrue(gpx.contains("<time>"))
    }

    func testPDFReportsAreValidPDFs() throws {
        let trip = makeTrip(start: base, speeds: carSpeeds() + [Double](repeating: 0, count: 60))
        let url = try ExportService.pdf(for: trip, fuelEstimate: FuelTripEstimate(liters: 1.6, cost: 2.9, costPerKm: 0.12))
        let data = try Data(contentsOf: url)
        XCTAssertGreaterThan(data.count, 2_000)
        XCTAssertEqual(String(data: data.prefix(5), encoding: .ascii), "%PDF-")

        let monthly = try ExportService.monthlyPDF(month: base, trips: [trip], vehicles: [])
        let monthlyData = try Data(contentsOf: monthly)
        XCTAssertEqual(String(data: monthlyData.prefix(5), encoding: .ascii), "%PDF-")
    }

    // MARK: Statistiques

    func testStatsExcludePassengerTrips() {
        let driver = makeTrip(start: base, speeds: carSpeeds())
        let passenger = makeTrip(start: base.addingTimeInterval(86_400), speeds: carSpeeds())
        TripActions.setDriver(false, for: passenger, context: context)
        let stats = StatsViewModel(trips: [driver, passenger]).summary(for: .all)
        XCTAssertEqual(stats.count, 1)
        XCTAssertEqual(stats.distance, driver.distance, accuracy: 0.01)
        XCTAssertEqual(stats.averageMovingSpeed, driver.averageMovingSpeed, accuracy: 0.5)
    }

    func testVehicleOdometerAndFuelFromTrips() {
        let vehicle = Vehicle(name: "Clio", fuelType: .petrol, odometerKm: 10_000)
        vehicle.baseDate = base.addingTimeInterval(-86_400)
        context.insert(vehicle)
        let trip = makeTrip(start: base, speeds: carSpeeds())
        trip.vehicle = vehicle
        try? context.save()
        let model = VehicleViewModel(vehicle: vehicle)
        XCTAssertEqual(model.odometerKm, 10_000 + trip.distance / 1000, accuracy: 0.001)

        for (index, odo) in [10_000.0, 10_500.0, 11_000.0].enumerated() {
            let entry = FuelEntry(date: base.addingTimeInterval(Double(index) * 86_400), quantity: 35, totalCost: 63, odometerKm: odo)
            context.insert(entry); entry.vehicle = vehicle
        }
        try? context.save()
        let result = VehicleViewModel(vehicle: vehicle).fuelResult
        XCTAssertEqual(result?.reliability, .measured)
        XCTAssertEqual(result?.consumption ?? 0, 7.0, accuracy: 0.01)
        XCTAssertNotNil(VehicleViewModel(vehicle: vehicle).estimate(for: trip))
    }
}

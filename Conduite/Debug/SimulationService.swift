#if DEBUG || SIMULATION
import SwiftUI
import SwiftData
import CoreLocation

/// Mode simulation : génère des trajets complets avec événements dangereux, sans bouger.
/// Utile dans le Simulateur Xcode (pas de GPS réel) et pour tester la synchronisation avec le serveur.
enum SimulationService {
    private static let startLatitude = 43.6108
    private static let startLongitude = 3.8767

    /// Vitesse (km/h) à la seconde `t` d'un trajet de `total` secondes : ville, rocade, ville.
    private static func speed(at t: Int, total: Int) -> Double {
        let f = Double(t) / Double(total)
        let noise = sin(Double(t) / 7) * 3
        switch f {
        case ..<0.08: return 6 + f / 0.08 * 44 + noise            // démarrage
        case ..<0.35: return 48 + noise + (t % 40 < 5 ? -30 : 0)   // ville avec feux
        case ..<0.70: return 108 + noise * 1.5                     // rocade
        case ..<0.74: return 138                                    // pointe de vitesse
        case ..<0.92: return 52 + noise
        default: return max(0, 52 * (1 - (f - 0.92) / 0.08))       // arrivée
        }
    }

    /// Trajet terminé généré instantanément (non synchronisé, prêt à envoyer au serveur).
    @MainActor
    @discardableResult
    static func generateCompletedTrip(in context: ModelContext, minutes: Int = 18, asPassenger: Bool = false) -> Trip {
        let total = minutes * 60
        let start = Date().addingTimeInterval(-Double(total) - 120)
        let trip = Trip(startDate: start, isAutoDetected: true)
        trip.name = "Trajet simulé"
        trip.isDriver = !asPassenger
        context.insert(trip)
        trip.vehicle = VehicleStore.activeVehicle(in: context)

        var latitude = startLatitude
        var longitude = startLongitude
        var heading = 0.9

        for t in 0..<total {
            let kmh = speed(at: t, total: total)
            heading += sin(Double(t) / 55) * 0.012
            let meters = kmh / 3.6
            latitude += cos(heading) * meters / 111_320
            longitude += sin(heading) * meters / (111_320 * cos(latitude * .pi / 180))
            let point = LocationPoint(timestamp: start.addingTimeInterval(Double(t)),
                                      latitude: latitude, longitude: longitude,
                                      speed: max(0, kmh), altitude: 45 + sin(Double(t) / 90) * 12,
                                      horizontalAccuracy: 5)
            context.insert(point)
            point.trip = trip
        }

        let scripted: [(Double, EventType, EventSeverity, Double)] = [
            (0.12, .harshAcceleration, .moderate, 0.43),
            (0.28, .hardBraking, .high, 0.66),
            (0.45, .sharpTurn, .moderate, 0.49),
            (0.72, .speedingPeak, .moderate, 138),
            (0.85, .hardBraking, .moderate, 0.51)
        ]
        let points = trip.sortedPoints
        for (fraction, type, severity, value) in scripted {
            let index = min(points.count - 1, Int(fraction * Double(points.count)))
            let p = points[index]
            let event = DrivingEvent(type: type, severity: severity, value: value,
                                     timestamp: p.timestamp, latitude: p.latitude, longitude: p.longitude)
            context.insert(event)
            event.trip = trip
        }

        trip.endDate = start.addingTimeInterval(Double(total))
        TripMetrics.recompute(trip)
        trip.isSynced = false
        try? context.save()
        Task { await LocalSyncService.shared.syncPending() }
        return trip
    }

    /// Trajet « en direct » accéléré : alimente le vrai moteur de télémétrie avec des positions fictives.
    @MainActor
    static func runLive(telemetry: TelemetryManager, seconds: Int = 150) {
        guard telemetry.beginSimulation() != nil else { return }
        Task { @MainActor in
            var latitude = startLatitude
            var longitude = startLongitude
            var heading = 0.9
            let origin = Date()

            for t in 0..<seconds {
                guard telemetry.state.isActive else { return }
                let kmh = live(at: t)
                heading += sin(Double(t) / 20) * 0.02
                let meters = kmh / 3.6
                latitude += cos(heading) * meters / 111_320
                longitude += sin(heading) * meters / (111_320 * cos(latitude * .pi / 180))

                let location = CLLocation(coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
                                          altitude: 50, horizontalAccuracy: 5, verticalAccuracy: 5,
                                          course: heading * 180 / .pi, speed: kmh / 3.6,
                                          timestamp: origin.addingTimeInterval(Double(t)))
                telemetry.ingest(location)

                // Pas de capteurs réels dans le simulateur : on injecte des événements.
                switch t {
                case 25: telemetry.registerEvent(.harshAcceleration, severity: .moderate, value: 0.44)
                case 52: telemetry.registerEvent(.hardBraking, severity: .high, value: 0.62)
                case 80: telemetry.registerEvent(.sharpTurn, severity: .moderate, value: 0.5)
                default: break
                }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            telemetry.finishTrip()
        }
    }

    /// Trajet de tram/métro simulé : accélérations douces, arrêts réguliers de ~25 s. Doit être détecté comme transport en commun.
    @MainActor
    @discardableResult
    static func generateTransitTrip(in context: ModelContext) -> Trip {
        let start = Date().addingTimeInterval(-1_500)
        let trip = Trip(startDate: start, isAutoDetected: true)
        trip.name = "Tram simulé"
        context.insert(trip)
        trip.vehicle = VehicleStore.activeVehicle(in: context)

        var t = 0.0
        var lon = startLongitude
        var speed = 0.0                                  // m/s
        func add(_ v: Double) {
            speed = v
            lon += v / (111_320 * cos(startLatitude * .pi / 180))
            let point = LocationPoint(timestamp: start.addingTimeInterval(t), latitude: startLatitude, longitude: lon,
                                      speed: v * 3.6, altitude: 40, horizontalAccuracy: 6)
            context.insert(point)
            point.trip = trip
            t += 1
        }
        for _ in 0..<15 { add(0) }
        for _ in 0..<6 {
            while speed < 17 { add(min(17, speed + 1.0)) }                   // accélération 1,0 m/s²
            for _ in 0..<45 { add(17) }
            while speed > 0 { add(max(0, speed - 1.0)) }
            for _ in 0..<25 { add(0) }                                       // station
        }
        trip.endDate = start.addingTimeInterval(t)
        TripMetrics.recompute(trip)
        try? context.save()
        return trip
    }

    /// Véhicule de démonstration avec quelques pleins, pour voir la page d'accueil remplie.
    @MainActor
    @discardableResult
    static func createDemoVehicle(in context: ModelContext) -> Vehicle {
        let vehicle = Vehicle(name: "Renault Clio V", plate: "AB-123-CD", fuelType: .petrol, odometerKm: 12_000)
        vehicle.baseDate = Calendar.current.date(byAdding: .day, value: -60, to: Date()) ?? Date()
        context.insert(vehicle)
        let fills: [(Int, Double, Double, Double)] = [(-45, 38.0, 68.4, 12_050), (-25, 36.5, 65.7, 12_560), (-8, 37.2, 67.0, 13_070)]
        for (days, liters, cost, odometer) in fills {
            let entry = FuelEntry(date: Calendar.current.date(byAdding: .day, value: days, to: Date()) ?? Date(),
                                  quantity: liters, totalCost: cost, odometerKm: odometer)
            context.insert(entry)
            entry.vehicle = vehicle
        }
        try? context.save()
        VehicleStore.setActive(vehicle)
        return vehicle
    }

    private static func live(at t: Int) -> Double {
        switch t {
        case 0..<10: return 8 + Double(t) * 4.5
        case 10..<50: return 52 + sin(Double(t) / 5) * 4
        case 50..<54: return 25                       // freinage brusque (chute > 15 km/h)
        case 54..<90: return 95 + sin(Double(t) / 6) * 6
        case 90..<110: return 136                      // dépassement du seuil de vitesse
        case 110..<135: return 60
        default: return max(0, 60 - Double(t - 135) * 4)
        }
    }
}

/// Section « Mode simulation » des réglages.
struct SimulationSection: View {
    @Environment(\.modelContext) private var context
    @Environment(TelemetryManager.self) private var telemetry
    @State private var message: String?

    var body: some View {
        Section {
            Button("Créer un véhicule de démonstration") {
                let vehicle = SimulationService.createDemoVehicle(in: context)
                message = "Véhicule « \(vehicle.name) » créé avec 3 pleins."
            }
            Button("Générer un trajet simulé (18 min)") {
                let trip = SimulationService.generateCompletedTrip(in: context)
                message = "Trajet créé : \(Fmt.km(trip.distance)), \(trip.eventCount) événements."
            }
            Button("Générer un trajet de tram simulé") {
                let trip = SimulationService.generateTransitTrip(in: context)
                message = trip.transport == .transit
                    ? "Détecté comme transport en commun (confiance \(Int(trip.transitConfidence * 100)) %)."
                    : "Non détecté comme transport en commun (confiance \(Int(trip.transitConfidence * 100)) %)."
            }
            Button("Générer un trajet simulé en passager") {
                SimulationService.generateCompletedTrip(in: context, minutes: 10, asPassenger: true)
                message = "Trajet passager créé (exclu des statistiques)."
            }
            Button("Lancer une conduite simulée en direct") {
                SimulationService.runLive(telemetry: telemetry)
                message = "Retournez sur l'onglet Conduite."
            }
            .disabled(telemetry.state.isActive)
            if let message { Text(message).font(.footnote).foregroundStyle(Theme.textSecondary) }
        } header: {
            Text("Mode simulation")
        } footer: {
            Text("Outils de test : aucun GPS ni capteur n'est nécessaire.")
        }
    }
}
#endif

import Foundation
import SwiftData

/// Jeu de données fictif pour visualiser l'app (captures d'écran automatiques, démonstration).
/// Activé uniquement par l'argument de lancement « -demoData YES » et jamais sur une base qui contient déjà des trajets.
enum DemoData {
    @MainActor
    static func seedIfRequested(context: ModelContext) {
        guard UserDefaults.standard.bool(forKey: "demoData") else { return }
        let existing = (try? context.fetchCount(FetchDescriptor<Trip>())) ?? 0
        guard existing == 0 else { return }

        let vehicle = Vehicle(name: "Peugeot 2008", plate: "AB-123-CD", fuelType: .petrol, odometerKm: 41_000)
        context.insert(vehicle)
        UserDefaults.standard.set(vehicle.id.uuidString, forKey: SettingsKey.activeVehicleID)

        let home = SavedPlace(name: "Domicile", icon: "house.fill", latitude: 48.9930, longitude: 2.3590)
        let work = SavedPlace(name: "Travail", icon: "briefcase.fill", latitude: 48.9700, longitude: 2.4100)
        context.insert(home); context.insert(work)

        func ramp(_ from: Double, _ to: Double, _ accel: Double) -> [Double] {
            var result: [Double] = []
            var v = from
            let step = accel * 3.6
            while abs(v - to) > step { v += v < to ? step : -step; result.append(v) }
            return result
        }
        func profile(cruises: [Int], reds: [Int], top: Double) -> [Double] {
            var s = [Double](repeating: 0, count: 12)
            for (c, r) in zip(cruises, reds) {
                s += ramp(0, top, 2.4) + [Double](repeating: top, count: c) + ramp(top, 0, 2.8) + [Double](repeating: 0, count: r)
            }
            return s
        }

        let now = Date()
        // (jours en arrière, heure de départ, départ, arrivée, sens est-ouest, profil)
        let demo: [(Int, Int, SavedPlace, SavedPlace, Bool, [Double])] = [
            (0, 8, home, work, true, profile(cruises: [120, 200, 90], reds: [25, 40, 15], top: 62)),
            (0, 18, work, home, false, profile(cruises: [100, 220, 110], reds: [30, 20, 25], top: 58)),
            (1, 8, home, work, true, profile(cruises: [130, 180, 100], reds: [20, 35, 10], top: 64)),
            (1, 19, work, home, false, profile(cruises: [90, 240, 80], reds: [40, 25, 20], top: 56)),
            (2, 8, home, work, true, profile(cruises: [110, 210, 95], reds: [22, 38, 12], top: 60)),
            (3, 18, work, home, false, profile(cruises: [105, 230, 85], reds: [28, 22, 18], top: 59)),
            (4, 8, home, work, true, profile(cruises: [125, 190, 105], reds: [24, 30, 14], top: 63))
        ]

        for item in demo {
            let (daysAgo, hour, from, to, _, speeds) = item
            let day = Calendar.current.date(byAdding: .day, value: -daysAgo, to: now) ?? now
            var start = Calendar.current.date(bySettingHour: hour, minute: 5, second: 0, of: day) ?? day
            if start > now { start = now.addingTimeInterval(-3600) }

            let trip = Trip(startDate: start, isAutoDetected: true)
            context.insert(trip)
            trip.vehicle = vehicle
            var t = start
            var travelled = 0.0
            let sum = speeds.reduce(0, +)
            for (index, speed) in speeds.enumerated() {
                t = t.addingTimeInterval(1)
                travelled += sum > 0 ? speed / sum : 0
                let fraction = index == 0 ? 0 : min(1, travelled)
                let bulge = (daysAgo % 2 == 0 ? 0.004 : -0.003) * sin(fraction * .pi)
                let lat = from.latitude + (to.latitude - from.latitude) * fraction + bulge
                let lon = from.longitude + (to.longitude - from.longitude) * fraction
                let point = LocationPoint(timestamp: t, latitude: lat, longitude: lon, speed: speed, altitude: 40, horizontalAccuracy: 5)
                context.insert(point)
                point.trip = trip
            }
            trip.endDate = t
            TripMetrics.recompute(trip)
            trip.startPlaceID = from.id; trip.startPlaceName = from.name
            trip.endPlaceID = to.id; trip.endPlaceName = to.name
            trip.name = "\(from.name) → \(to.name)"
            trip.isPlaceUserSet = true
            trip.isModeUserSet = true
            trip.transport = .car
            trip.isDriver = true
        }
        vehicle.baseOdometerKm = 41_000
        try? context.save()
    }
}

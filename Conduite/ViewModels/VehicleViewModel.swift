import Foundation

struct DayKm: Identifiable {
    let id: Date
    let label: String
    let kilometers: Double
    let isToday: Bool
}

struct FuelStats {
    /// L/100 km (ou kWh/100 km).
    var consumption: Double
    /// Euros par km.
    var costPerKm: Double
    /// Euros pour 100 km.
    var costPer100Km: Double { costPerKm * 100 }
}

/// Statistiques d'un véhicule pour la page d'accueil. Seuls les trajets où vous étiez conducteur comptent.
struct VehicleViewModel {
    let vehicle: Vehicle

    var driverTrips: [Trip] {
        (vehicle.trips ?? []).filter { $0.isFinished && $0.isDriver }
    }

    /// Compteur estimé = dernier compteur saisi + kilomètres suivis depuis.
    var odometerKm: Double {
        let tracked = driverTrips.filter { $0.startDate >= vehicle.baseDate }.reduce(0) { $0 + $1.distance }
        return vehicle.baseOdometerKm + tracked / 1000
    }

    var trackedKm: Double { driverTrips.reduce(0) { $0 + $1.distance } / 1000 }

    private func trips(daysBack from: Int, to: Int) -> [Trip] {
        let calendar = Calendar.current
        let end = calendar.date(byAdding: .day, value: -to, to: Date()) ?? Date()
        let start = calendar.date(byAdding: .day, value: -from, to: Date()) ?? Date()
        return driverTrips.filter { $0.startDate > start && $0.startDate <= end }
    }

    var weekTrips: [Trip] { trips(daysBack: 7, to: 0) }

    var weekKm: Double { weekTrips.reduce(0) { $0 + $1.distance } / 1000 }

    var weekDuration: TimeInterval { weekTrips.reduce(0) { $0 + $1.duration } }

    var weekAverageSpeed: Double {
        let moving = weekTrips.reduce(0) { $0 + $1.movingDuration }
        let total = weekTrips.reduce(0) { $0 + $1.duration }
        let seconds = AppSettings.excludeStops && moving > 0 ? moving : total
        return seconds > 0 ? weekKm * 1000 / seconds * 3.6 : 0
    }

    var weekMaxSpeed: Double { weekTrips.map(\.maxSpeed).max() ?? 0 }

    /// Variation de la distance par rapport aux 7 jours précédents, en %.
    var weekChangePercent: Double? {
        let previous = trips(daysBack: 14, to: 7).reduce(0) { $0 + $1.distance } / 1000
        guard previous > 0 else { return nil }
        return (weekKm - previous) / previous * 100
    }

    var averageScore: Double? {
        let trips = driverTrips
        guard !trips.isEmpty else { return nil }
        return Double(trips.reduce(0) { $0 + $1.safetyScore }) / Double(trips.count)
    }

    /// Événements dangereux pour 100 km sur 30 jours.
    var eventsPer100Km: Double? {
        let recent = trips(daysBack: 30, to: 0)
        let km = recent.reduce(0) { $0 + $1.distance } / 1000
        guard km >= 5 else { return nil }
        return Double(recent.reduce(0) { $0 + $1.eventCount }) / km * 100
    }

    var lastSevenDays: [DayKm] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        return (0..<7).map { offset in
            let day = calendar.date(byAdding: .day, value: -(6 - offset), to: today) ?? today
            let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day
            let km = driverTrips.filter { $0.startDate >= day && $0.startDate < next }
                .reduce(0) { $0 + $1.distance } / 1000
            let letter = day.formatted(.dateTime.weekday(.narrow)).uppercased()
            return DayKm(id: day, label: letter, kilometers: km, isToday: offset == 6)
        }
    }

    var lastTrip: Trip? {
        driverTrips.max { $0.startDate < $1.startDate }
    }

    // MARK: Carburant

    var sortedFuelEntries: [FuelEntry] {
        (vehicle.fuelEntries ?? []).sorted { $0.date > $1.date }
    }

    /// Consommation et coût au km, calculés entre pleins complets successifs dont le compteur est connu.
    var fuelStats: FuelStats? {
        let full = (vehicle.fuelEntries ?? [])
            .filter { $0.isFullTank && $0.odometerKm > 0 && $0.quantity > 0 }
            .sorted { $0.odometerKm < $1.odometerKm }
        guard full.count >= 2 else { return nil }

        var quantity = 0.0
        var cost = 0.0
        var km = 0.0
        for index in 1..<full.count {
            let distance = full[index].odometerKm - full[index - 1].odometerKm
            guard distance > 0 else { continue }
            km += distance
            quantity += full[index].quantity
            cost += full[index].totalCost
        }
        guard km > 0 else { return nil }
        return FuelStats(consumption: quantity / km * 100, costPerKm: cost / km)
    }

    var lastFuelEntry: FuelEntry? { sortedFuelEntries.first }
}

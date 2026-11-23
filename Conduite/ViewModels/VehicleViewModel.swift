import Foundation
import CoreLocation

struct DayKm: Identifiable {
    let id: Date
    let label: String
    let kilometers: Double
    let isToday: Bool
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

    /// Vitesse moyenne de la semaine : en mouvement ou globale, selon le réglage.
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

    // MARK: Stationnement

    var parking: (coordinate: CLLocationCoordinate2D, date: Date, accuracy: Double, confidence: Double)? {
        guard let date = vehicle.parkedAt, vehicle.parkedLatitude != 0 || vehicle.parkedLongitude != 0 else { return nil }
        return (CLLocationCoordinate2D(latitude: vehicle.parkedLatitude, longitude: vehicle.parkedLongitude),
                date, vehicle.parkedAccuracy, vehicle.parkedConfidence)
    }

    // MARK: Carburant

    var sortedFuelEntries: [FuelEntry] {
        (vehicle.fuelEntries ?? []).sorted { $0.date > $1.date }
    }

    var fuelSamples: [FuelSample] {
        (vehicle.fuelEntries ?? []).map {
            FuelSample(date: $0.date, quantity: $0.quantity, totalCost: $0.totalCost,
                       odometerKm: $0.odometerKm, isFullTank: $0.isFullTank)
        }
    }

    /// Consommation et coût au km : mesurés (compteur) ou estimés (km suivis), clairement distingués.
    var fuelResult: FuelResult? {
        FuelMath.result(entries: fuelSamples) { from, to in
            driverTrips.filter { $0.startDate >= from && $0.startDate < to }.reduce(0) { $0 + $1.distance } / 1000
        }
    }

    var averagePricePerUnit: Double? { FuelMath.averagePrice(fuelSamples) }

    /// Estimation (jamais une dépense réelle) du carburant et du coût d'un trajet.
    func estimate(for trip: Trip) -> FuelTripEstimate? {
        guard let result = fuelResult, let price = averagePricePerUnit else { return nil }
        return FuelMath.tripEstimate(distanceMeters: trip.distance, consumptionPer100: result.consumption, pricePerUnit: price)
    }

    var monthlySpend: [(month: Date, euros: Double)] { FuelMath.monthlySpend(fuelSamples) }

    var consumptionSeries: [(date: Date, per100: Double)] { FuelMath.consumptionSeries(fuelSamples) }

    var lastFuelEntry: FuelEntry? { sortedFuelEntries.first }
}

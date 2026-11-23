import Foundation

struct FuelSample {
    let date: Date
    /// Litres ou kWh.
    let quantity: Double
    let totalCost: Double
    /// 0 = compteur non renseigné.
    let odometerKm: Double
    let isFullTank: Bool
}

enum FuelReliability {
    /// Calculée entre pleins complets dont le compteur est renseigné.
    case measured
    /// Calculée avec les kilomètres suivis par l'app entre deux pleins : moins fiable.
    case estimated

    var label: String { self == .measured ? "Mesurée" : "Estimée" }
}

struct FuelResult {
    /// L/100 km (ou kWh/100 km).
    let consumption: Double
    /// Euros par km.
    let costPerKm: Double
    let reliability: FuelReliability

    var costPer100Km: Double { costPerKm * 100 }
}

struct FuelTripEstimate {
    let liters: Double
    let cost: Double
    let costPerKm: Double
}

/// Calculs de carburant : une estimation n'est jamais présentée comme une mesure.
enum FuelMath {
    static func pricePerUnit(cost: Double, quantity: Double) -> Double? {
        guard quantity > 0, cost > 0 else { return nil }
        return cost / quantity
    }

    /// Consommation et coût au km. `trackedKm(from, to)` fournit les km suivis par l'app (repli, estimation).
    static func result(entries: [FuelSample], trackedKm: (Date, Date) -> Double) -> FuelResult? {
        let full = entries.filter { $0.isFullTank && $0.quantity > 0 }

        // 1. Méthode mesurée : pleins complets avec compteur.
        let withOdometer = full.filter { $0.odometerKm > 0 }.sorted { $0.odometerKm < $1.odometerKm }
        if withOdometer.count >= 2 {
            var q = 0.0, c = 0.0, km = 0.0
            for index in 1..<withOdometer.count {
                let d = withOdometer[index].odometerKm - withOdometer[index - 1].odometerKm
                guard d > 0 else { continue }
                km += d; q += withOdometer[index].quantity; c += withOdometer[index].totalCost
            }
            if km > 0 { return FuelResult(consumption: q / km * 100, costPerKm: c / km, reliability: .measured) }
        }

        // 2. Repli estimé : pleins complets consécutifs et kilomètres suivis entre les deux dates.
        let byDate = full.sorted { $0.date < $1.date }
        guard byDate.count >= 2 else { return nil }
        var q = 0.0, c = 0.0, km = 0.0
        for index in 1..<byDate.count {
            let d = trackedKm(byDate[index - 1].date, byDate[index].date)
            guard d >= 50 else { continue }          // trop peu de kilomètres : trop imprécis
            km += d; q += byDate[index].quantity; c += byDate[index].totalCost
        }
        guard km > 0 else { return nil }
        return FuelResult(consumption: q / km * 100, costPerKm: c / km, reliability: .estimated)
    }

    /// Prix moyen à l'unité sur les derniers pleins.
    static func averagePrice(_ entries: [FuelSample], last count: Int = 3) -> Double? {
        let recent = entries.sorted { $0.date > $1.date }.prefix(count)
        let q = recent.reduce(0) { $0 + $1.quantity }
        let c = recent.reduce(0) { $0 + $1.totalCost }
        return pricePerUnit(cost: c, quantity: q)
    }

    /// Estimation pour un trajet : consommation moyenne × distance, au prix moyen récent.
    static func tripEstimate(distanceMeters: Double, consumptionPer100: Double, pricePerUnit: Double) -> FuelTripEstimate? {
        guard distanceMeters > 0, consumptionPer100 > 0, pricePerUnit > 0 else { return nil }
        let km = distanceMeters / 1000
        let liters = km * consumptionPer100 / 100
        let cost = liters * pricePerUnit
        return FuelTripEstimate(liters: liters, cost: cost, costPerKm: cost / km)
    }

    /// Dépenses réellement enregistrées par mois (les 12 derniers mois au plus).
    static func monthlySpend(_ entries: [FuelSample], calendar: Calendar = .current) -> [(month: Date, euros: Double)] {
        var buckets: [Date: Double] = [:]
        for entry in entries {
            let month = calendar.dateInterval(of: .month, for: entry.date)?.start ?? entry.date
            buckets[month, default: 0] += entry.totalCost
        }
        return buckets.map { (month: $0.key, euros: $0.value) }.sorted { $0.month < $1.month }.suffix(12).map { $0 }
    }

    /// Évolution de la consommation entre pleins complets successifs (compteur renseigné).
    static func consumptionSeries(_ entries: [FuelSample]) -> [(date: Date, per100: Double)] {
        let full = entries.filter { $0.isFullTank && $0.odometerKm > 0 && $0.quantity > 0 }.sorted { $0.odometerKm < $1.odometerKm }
        guard full.count >= 2 else { return [] }
        var result: [(date: Date, per100: Double)] = []
        for index in 1..<full.count {
            let d = full[index].odometerKm - full[index - 1].odometerKm
            if d > 0 { result.append((full[index].date, full[index].quantity / d * 100)) }
        }
        return result
    }
}

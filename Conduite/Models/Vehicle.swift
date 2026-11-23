import Foundation
import SwiftData

enum FuelType: String, Codable, CaseIterable, Identifiable {
    case petrol, diesel, hybrid, electric, lpg

    var id: String { rawValue }

    var label: String {
        switch self {
        case .petrol: return "Essence"
        case .diesel: return "Diesel"
        case .hybrid: return "Hybride"
        case .electric: return "Électrique"
        case .lpg: return "GPL"
        }
    }

    var quantityUnit: String { self == .electric ? "kWh" : "L" }
    var consumptionUnit: String { self == .electric ? "kWh/100 km" : "L/100 km" }
}

/// Un véhicule suivi. Compatible CloudKit : valeurs par défaut partout, relations optionnelles.
@Model
final class Vehicle {
    var id: UUID = UUID()
    var name: String = ""
    var plate: String = ""
    var fuelTypeRawValue: String = FuelType.petrol.rawValue
    /// Compteur kilométrique saisi par l'utilisateur à `baseDate`.
    var baseOdometerKm: Double = 0
    var baseDate: Date = Date()
    var createdAt: Date = Date()
    /// Dernier stationnement connu (0/0 = aucun). Estimation avec précision et confiance.
    var parkedLatitude: Double = 0
    var parkedLongitude: Double = 0
    var parkedAt: Date?
    var parkedAccuracy: Double = 0
    var parkedConfidence: Double = 0
    /// Photo du véhicule (importée ou trouvée par son modèle) et sa miniature pour les listes.
    @Attribute(.externalStorage) var photoData: Data?
    var thumbData: Data?
    /// Source de la photo trouvée automatiquement (ex. « Wikipédia : Renault Clio V »), vide pour une photo personnelle.
    var photoCredit: String = ""

    @Relationship(deleteRule: .nullify, inverse: \Trip.vehicle)
    var trips: [Trip]? = []

    @Relationship(deleteRule: .cascade, inverse: \FuelEntry.vehicle)
    var fuelEntries: [FuelEntry]? = []

    init(name: String = "", plate: String = "", fuelType: FuelType = .petrol, odometerKm: Double = 0) {
        self.name = name
        self.plate = plate
        self.fuelTypeRawValue = fuelType.rawValue
        self.baseOdometerKm = odometerKm
    }

    var fuelType: FuelType {
        get { FuelType(rawValue: fuelTypeRawValue) ?? .petrol }
        set { fuelTypeRawValue = newValue.rawValue }
    }
}

/// Un plein de carburant (ou une recharge).
@Model
final class FuelEntry {
    var id: UUID = UUID()
    var date: Date = Date()
    /// Litres ou kWh.
    var quantity: Double = 0
    /// Prix total payé, en euros.
    var totalCost: Double = 0
    /// Compteur au moment du plein (0 = non renseigné).
    var odometerKm: Double = 0
    /// Plein complet : nécessaire pour calculer la consommation.
    var isFullTank: Bool = true
    var vehicle: Vehicle?

    init(date: Date = Date(), quantity: Double = 0, totalCost: Double = 0, odometerKm: Double = 0, isFullTank: Bool = true) {
        self.date = date
        self.quantity = quantity
        self.totalCost = totalCost
        self.odometerKm = odometerKm
        self.isFullTank = isFullTank
    }
}

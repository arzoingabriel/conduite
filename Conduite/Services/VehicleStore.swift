import Foundation
import SwiftData

/// Véhicule « actif » : celui auquel les nouveaux trajets sont rattachés automatiquement.
enum VehicleStore {
    static func activeVehicle(in context: ModelContext) -> Vehicle? {
        let descriptor = FetchDescriptor<Vehicle>(sortBy: [SortDescriptor(\.createdAt)])
        let vehicles = (try? context.fetch(descriptor)) ?? []
        let stored = UserDefaults.standard.string(forKey: SettingsKey.activeVehicleID) ?? ""
        if let id = UUID(uuidString: stored), let match = vehicles.first(where: { $0.id == id }) {
            return match
        }
        return vehicles.first
    }

    static func setActive(_ vehicle: Vehicle) {
        UserDefaults.standard.set(vehicle.id.uuidString, forKey: SettingsKey.activeVehicleID)
    }
}

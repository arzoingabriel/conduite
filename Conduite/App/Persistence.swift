import Foundation
import SwiftData

enum Persistence {
    static let schema = Schema([Trip.self, LocationPoint.self, DrivingEvent.self, SavedPlace.self, Vehicle.self, FuelEntry.self])

    /// Conteneur unique partagé par l'app et les Raccourcis Siri.
    /// Sans compte développeur payant, CloudKit est désactivé. Avec un compte payant :
    /// ajouter le drapeau de compilation ICLOUD et les capacités iCloud (voir README).
    static let container: ModelContainer = {
        #if ICLOUD
        let configuration = ModelConfiguration(schema: schema, cloudKitDatabase: .automatic)
        #else
        let configuration = ModelConfiguration(schema: schema, cloudKitDatabase: .none)
        #endif
        do {
            return try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            fatalError("Impossible de créer la base de données : \(error)")
        }
    }()
}

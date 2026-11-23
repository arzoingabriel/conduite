import Foundation
import SwiftData

enum Persistence {
    static let schema = Schema([Trip.self, LocationPoint.self, DrivingEvent.self, SavedPlace.self, Vehicle.self, FuelEntry.self])

    /// Incrémenté à chaque évolution du modèle de données. Quand il change, la base existante est copiée avant
    /// toute migration : aucune donnée utilisateur n'est jamais réinitialisée.
    private static let schemaVersion = 4
    private static let schemaVersionKey = "storeSchemaVersion"

    private static var supportDirectory: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
    }

    /// Copie de sécurité de la base avant une migration (les 3 dernières sont conservées).
    private static func backupStoreIfSchemaChanged() {
        let defaults = UserDefaults.standard
        guard defaults.integer(forKey: schemaVersionKey) != schemaVersion else { return }
        defer { defaults.set(schemaVersion, forKey: schemaVersionKey) }

        guard let support = supportDirectory else { return }
        let fileManager = FileManager.default
        let names = ["default.store", "default.store-wal", "default.store-shm"]
        guard fileManager.fileExists(atPath: support.appendingPathComponent("default.store").path) else { return }

        let stamp = Date().formatted(.iso8601.year().month().day().dateSeparator(.dash))
        let backups = support.appendingPathComponent("Sauvegardes", isDirectory: true)
        let target = backups.appendingPathComponent("avant-schema-\(schemaVersion)-\(stamp)", isDirectory: true)
        try? fileManager.createDirectory(at: target, withIntermediateDirectories: true)
        for name in names {
            let source = support.appendingPathComponent(name)
            if fileManager.fileExists(atPath: source.path) {
                try? fileManager.copyItem(at: source, to: target.appendingPathComponent(name))
            }
        }
        // Rotation : on garde les trois plus récentes.
        if let all = try? fileManager.contentsOfDirectory(at: backups, includingPropertiesForKeys: [.creationDateKey]) {
            let sorted = all.sorted {
                ((try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast)
                    > ((try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast)
            }
            for old in sorted.dropFirst(3) { try? fileManager.removeItem(at: old) }
        }
    }

    /// Conteneur unique partagé par l'app et les Raccourcis Siri.
    /// Sans compte développeur payant, CloudKit est désactivé. Avec un compte payant :
    /// ajouter le drapeau de compilation ICLOUD et les capacités iCloud (voir README).
    static let container: ModelContainer = {
        // Au tout premier lancement le dossier de données peut ne pas exister encore : on le crée.
        if let support = supportDirectory {
            try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        }
        backupStoreIfSchemaChanged()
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

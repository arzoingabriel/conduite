import AppIntents
import SwiftData

/// Raccourci Siri / app Raccourcis : « Dernier trajet en passager ».
struct LastTripPassengerIntent: AppIntent {
    static var title: LocalizedStringResource = "Dernier trajet en passager"
    static var description = IntentDescription("Retire le dernier trajet de vos statistiques (vous n'étiez pas conducteur).")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let context = Persistence.container.mainContext
        var descriptor = FetchDescriptor<Trip>(predicate: #Predicate { $0.endDate != nil },
                                               sortBy: [SortDescriptor(\.startDate, order: .reverse)])
        descriptor.fetchLimit = 1
        guard let trip = try context.fetch(descriptor).first else {
            return .result(dialog: "Je n'ai trouvé aucun trajet.")
        }
        TripActions.setDriver(false, for: trip, context: context)
        return .result(dialog: "C'est noté : ce trajet est retiré de vos statistiques.")
    }
}

struct ConduiteShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: LastTripPassengerIntent(),
            phrases: ["Dernier trajet en passager dans \(.applicationName)"],
            shortTitle: "Trajet en passager",
            systemImageName: "person.2.fill"
        )
    }
}

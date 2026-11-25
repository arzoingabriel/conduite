import SwiftUI
import SwiftData

@main
struct ConduiteApp: App {
    private let telemetry = TelemetryManager.shared
    private let sync = LocalSyncService.shared

    init() {
        AppSettings.registerDefaults()
        // Exécuté aussi quand iOS relance l'app en arrière-plan pour un nouveau trajet.
        let context = Persistence.container.mainContext
        DemoData.seedIfRequested(context: context)
        TelemetryManager.shared.configure(context: context)
        LocalSyncService.shared.configure(context: context)
        NotificationService.shared.configure(context: context)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(telemetry)
                .environment(sync)
        }
        .modelContainer(Persistence.container)
    }
}

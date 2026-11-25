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
        Self.styleTabBar()
        DemoData.seedIfRequested(context: context)
        TelemetryManager.shared.configure(context: context)
        LocalSyncService.shared.configure(context: context)
        NotificationService.shared.configure(context: context)
    }

    /// Barre d'onglets sobre : fond uni, filet fin, icônes discrètes, onglet actif en couleur d'accent.
    private static func styleTabBar() {
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = UIColor(Theme.background)
        appearance.shadowColor = UIColor(Theme.hairline)
        let muted = UIColor(Theme.textSecondary)
        for layout in [appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance, appearance.compactInlineLayoutAppearance] {
            layout.normal.iconColor = muted
            layout.normal.titleTextAttributes = [.foregroundColor: muted, .font: UIFont.systemFont(ofSize: 10, weight: .medium)]
            layout.selected.titleTextAttributes = [.font: UIFont.systemFont(ofSize: 10, weight: .semibold)]
        }
        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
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

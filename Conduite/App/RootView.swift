import SwiftUI

struct RootView: View {
    @AppStorage(SettingsKey.didOnboard) private var didOnboard = false
    @AppStorage(SettingsKey.appearance) private var appearance = AppearanceMode.system.rawValue
    @Environment(\.scenePhase) private var scenePhase
    @Environment(TelemetryManager.self) private var telemetry
    @Environment(LocalSyncService.self) private var sync

    var body: some View {
        Group {
            if let gallery = UserDefaults.standard.string(forKey: "gallery") {
                DemoGallery(name: gallery)
            } else if didOnboard {
                MainTabView()
            } else {
                OnboardingView { didOnboard = true }
            }
        }
        .tint(Theme.accent)
        .preferredColorScheme(AppearanceMode(rawValue: appearance)?.colorScheme)
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            telemetry.refreshAuthorization()
            Task {
                await sync.syncPending()
                await RoadAnalysisService.retryPending(context: Persistence.container.mainContext)
            }
        }
    }
}

struct MainTabView: View {
    @Environment(TelemetryManager.self) private var telemetry
    @State private var selection = UserDefaults.standard.integer(forKey: "startTab")

    var body: some View {
        TabView(selection: $selection) {
            LiveDriveView()
                .tabItem { Label("Conduite", systemImage: "steeringwheel") }
                .tag(0)
            TripHistoryView()
                .tabItem { Label("Trajets", systemImage: "list.bullet.rectangle") }
                .tag(1)
            StatsAndSettingsView()
                .tabItem { Label("Bilan", systemImage: "chart.bar.xaxis") }
                .tag(2)
            ProfileView()
                .tabItem { Label("Profil", systemImage: "person.crop.circle") }
                .tag(3)
        }
        // Dès qu'un trajet démarre (automatiquement ou non), on revient sur l'écran de conduite.
        .onChange(of: telemetry.state) { _, state in
            if state == .recording { selection = 0 }
        }
    }
}

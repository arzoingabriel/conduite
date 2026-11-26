import SwiftUI

struct RootView: View {
    @AppStorage(SettingsKey.didOnboard) private var didOnboard = false
    @AppStorage(SettingsKey.appearance) private var appearance = AppearanceMode.system.rawValue
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSplash = UserDefaults.standard.string(forKey: "gallery") == nil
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
        .overlay {
            if showSplash {
                SplashView().transition(.opacity)
            }
        }
        .task {
            guard showSplash else { return }
            try? await Task.sleep(nanoseconds: 1_300_000_000)
            withAnimation(.easeInOut(duration: 0.45)) { showSplash = false }
        }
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
    private var router = AppRouter.shared

    var body: some View {
        TabView(selection: $selection) {
            LiveDriveView()
                .tabItem { Label("Accueil", systemImage: "house") }
                .tag(0)
            TripHistoryView()
                .tabItem { Label("Trajets", systemImage: "list.bullet") }
                .tag(1)
            StatsAndSettingsView()
                .tabItem { Label("Bilan", systemImage: "chart.bar") }
                .tag(2)
            ProfileView()
                .tabItem { Label("Profil", systemImage: "person") }
                .tag(3)
        }
        // Une notification touchée dépose une destination : on bascule sur l'onglet qui la porte.
        .onChange(of: router.pending) { _, _ in applyRoute() }
        .onAppear { applyRoute() }
        // Dès qu'un trajet démarre (automatiquement ou non), on revient sur l'écran de conduite.
        .onChange(of: telemetry.state) { _, state in
            if state == .recording { selection = 0 }
        }
    }

    private func applyRoute() {
        guard let route = router.pending else { return }
        selection = route.tab
        if route == .home { router.pending = nil }
    }
}

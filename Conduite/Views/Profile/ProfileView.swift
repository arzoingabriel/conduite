import SwiftUI
import SwiftData

/// Onglet Profil : tout ce qui se règle ou se gère, rangé par rubrique. Le Bilan ne contient plus que des statistiques.
struct ProfileView: View {
    @Environment(TelemetryManager.self) private var telemetry
    @Environment(LocalSyncService.self) private var sync
    @Query(sort: \Vehicle.createdAt) private var vehicles: [Vehicle]
    @Query private var places: [SavedPlace]
    @Query(filter: #Predicate<Trip> { $0.endDate != nil }) private var trips: [Trip]
    @AppStorage(SettingsKey.appearance) private var appearance = AppearanceMode.system.rawValue
    @AppStorage(SettingsKey.autoDetect) private var autoDetect = true
    @AppStorage(SettingsKey.speedLimit) private var speedLimit = 130.0
    @AppStorage(SettingsKey.roadAnalysis) private var roadAnalysis = true
    @AppStorage(SettingsKey.serverURL) private var serverURL = ""
    @State private var path: [SettingsSection] = []

    private var driverKm: Double {
        trips.filter { $0.isDriver }.reduce(0) { $0 + $1.distance } / 1000
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 18) {
                    header

                    ForEach(HealthChecker.issues(telemetry: telemetry, sync: sync).prefix(2)) { issue in
                        HealthBanner(issue: issue) { action in
                            switch action {
                            case .openSettings: HealthChecker.openSystemSettings()
                            case .requestLocation: telemetry.requestPermissions()
                            }
                        }
                    }

                    group("Mon espace", [.vehicles, .places, .car])
                    group("Application", [.driving, .detection, .appearance])
                    group("Données", [.data, .privacy, .server])
                    group(nil, [.about])
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Profil")
            .navigationDestination(for: SettingsSection.self) { SettingsView(only: $0) }
            .onAppear(perform: openPendingSection)
            .onChange(of: AppRouter.shared.pending) { _, _ in openPendingSection() }
        }
    }

    private func openPendingSection() {
        if let section = AppRouter.shared.take({ (route: AppRoute) -> SettingsSection? in
            if case .settings(let section) = route { return section } else { return nil }
        }) {
            path = [section]
        }
    }

    // MARK: - En-tête

    private var header: some View {
        HStack(spacing: 14) {
            Image("Logo")
                .resizable()
                .scaledToFit()
                .frame(width: 60, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Conduite").font(.title3.weight(.semibold))
                Text("\(vehicles.count) véhicule\(vehicles.count > 1 ? "s" : "") · \(trips.count) trajet\(trips.count > 1 ? "s" : "") · \(Fmt.number(driverKm)) km")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
        }
        .card()
    }

    // MARK: - Rubriques

    private func group(_ title: String?, _ sections: [SettingsSection]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .textCase(.uppercase)
                    .padding(.horizontal, 4)
            }
            VStack(spacing: 0) {
                ForEach(Array(sections.enumerated()), id: \.element) { index, section in
                    NavigationLink(value: section) {
                        row(section)
                    }
                    .buttonStyle(.plain)
                    if index < sections.count - 1 { Divider().padding(.leading, 16) }
                }
            }
            .cardFlush()
        }
    }

    private func row(_ section: SettingsSection) -> some View {
        HStack(spacing: 14) {
            Image(systemName: section.icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(section.title).font(.system(.body).weight(.medium))
                Text(summary(section)).font(.caption).foregroundStyle(Theme.textSecondary).lineLimit(1)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.textSecondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    /// Une ligne de résumé sous chaque rubrique : on voit l'état sans ouvrir la page.
    private func summary(_ section: SettingsSection) -> String {
        switch section {
        case .vehicles:
            return vehicles.isEmpty ? "Aucun véhicule : ajoutez le vôtre" : vehicles.map(\.name).joined(separator: ", ")
        case .places:
            return places.isEmpty ? "Domicile, travail, salle de sport…" : "\(places.count) lieu\(places.count > 1 ? "x" : "")"
        case .car:
            let names = AppSettings.carBluetoothNames
            return names.isEmpty ? "Aucun appareil associé" : names.joined(separator: ", ")
        case .driving:
            return "Alerte de vitesse à \(Int(speedLimit)) km/h"
        case .detection:
            let permission = telemetry.authorization == .authorizedAlways ? "position « Toujours »" : "position à corriger"
            return autoDetect ? "Automatique · \(permission)" : "Démarrage manuel"
        case .appearance:
            return AppearanceMode(rawValue: appearance)?.label ?? "Automatique"
        case .data:
            return "Exporter, sauvegarder, restaurer"
        case .privacy:
            return roadAnalysis ? "Activée (OpenStreetMap)" : "Désactivée"
        case .server:
            return serverURL.isEmpty ? "Non configuré" : serverURL
        case .about:
            return "Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")"
        }
    }
}

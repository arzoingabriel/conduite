import SwiftUI
import SwiftData
import CoreLocation

struct SettingsView: View {
    @Environment(\.modelContext) private var context
    @Environment(TelemetryManager.self) private var telemetry
    @Environment(LocalSyncService.self) private var sync

    @AppStorage(SettingsKey.speedLimit) private var speedLimit = 130.0
    @AppStorage(SettingsKey.sensitivity) private var sensitivity = Sensitivity.normal.rawValue
    @AppStorage(SettingsKey.excludeStops) private var excludeStops = true
    @AppStorage(SettingsKey.keepAwake) private var keepAwake = true
    @AppStorage(SettingsKey.appearance) private var appearance = AppearanceMode.system.rawValue
    @AppStorage(SettingsKey.stopDelayMinutes) private var stopDelay = 5
    @AppStorage(SettingsKey.autoDetect) private var autoDetect = true
    @AppStorage(SettingsKey.serverURL) private var serverURL = ""
    @AppStorage(SettingsKey.serverToken) private var serverToken = ""
    @AppStorage(SettingsKey.notifyTripEnd) private var notifyTripEnd = true
    @AppStorage(SettingsKey.haptics) private var haptics = true

    @Query(sort: \SavedPlace.name) private var places: [SavedPlace]
    @Query(sort: \Vehicle.createdAt) private var vehicles: [Vehicle]
    @State private var showAddVehicle = false

    @State private var testResult: String?
    @State private var isTesting = false
    @State private var addingPlace = false
    @State private var customPlaceName = ""
    @State private var askCustomName = false
    @State private var placeError: String?
    @State private var confirmCleanup = false
    @State private var cleanupMessage: String?

    var body: some View {
        Form {
            vehiclesSection
            drivingSection
            detectionSection
            appearanceSection
            placesSection
            serverSection
            dataSection
            #if DEBUG || SIMULATION
            SimulationSection()
            #endif
            aboutSection
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Réglages")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Véhicules

    private var vehiclesSection: some View {
        Section {
            ForEach(vehicles) { vehicle in
                NavigationLink {
                    VehicleDetailView(vehicle: vehicle)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(vehicle.name.isEmpty ? "Véhicule" : vehicle.name)
                        Text("\(Fmt.number(VehicleViewModel(vehicle: vehicle).odometerKm)) km")
                            .font(.footnote).foregroundStyle(Theme.textSecondary)
                    }
                }
            }
            Button {
                showAddVehicle = true
            } label: {
                Label("Ajouter un véhicule", systemImage: "plus.circle.fill")
            }
        } header: {
            Text("Véhicules")
        } footer: {
            Text("Les nouveaux trajets sont rattachés au véhicule sélectionné sur l'accueil.")
        }
        .sheet(isPresented: $showAddVehicle) { VehicleEditView(vehicle: nil) }
    }

    // MARK: - Conduite

    private var drivingSection: some View {
        Section {
            Stepper(value: $speedLimit, in: 50...200, step: 5) {
                LabeledContent("Alerte de vitesse", value: "\(Int(speedLimit)) km/h")
            }
            Picker("Sensibilité", selection: $sensitivity) {
                ForEach(Sensitivity.allCases) { Text($0.label).tag($0.rawValue) }
            }
            Toggle("Exclure les arrêts (< 3 km/h) de la moyenne", isOn: $excludeStops)
            Toggle("Garder l'écran allumé en conduisant", isOn: $keepAwake)
                .onChange(of: keepAwake) { _, _ in telemetry.refreshIdleTimer() }
            Toggle("Vibration lors d'une alerte", isOn: $haptics)
        } header: {
            Text("Conduite")
        } footer: {
            Text("La sensibilité règle les seuils de freinage, d'accélération et de virage (de 0,36 G en élevée à 0,56 G en faible).")
        }
    }

    // MARK: - Détection automatique

    private var detectionSection: some View {
        Section {
            Toggle("Démarrage automatique des trajets", isOn: $autoDetect)
                .onChange(of: autoDetect) { _, value in telemetry.setAutoDetect(value) }
            Picker("Fin du trajet après un arrêt de", selection: $stopDelay) {
                ForEach([3, 5, 10, 20], id: \.self) { Text("\($0) min").tag($0) }
            }
            Toggle("Notification en fin de trajet", isOn: $notifyTripEnd)
            LabeledContent("Localisation") {
                Text(authorizationText).foregroundStyle(authorizationColor)
            }
            Button("Ouvrir les réglages iOS") { HealthChecker.openSystemSettings() }
        } header: {
            Text("Détection automatique")
        } footer: {
            Text("Pour un démarrage fiable : localisation sur « Toujours », Mouvement et forme activé, Actualisation en arrière-plan activée. Ne fermez pas l'app depuis le sélecteur d'applications.")
        }
    }

    private var authorizationText: String {
        switch telemetry.authorization {
        case .authorizedAlways: return "Toujours ✓"
        case .authorizedWhenInUse: return "Pendant l'utilisation"
        case .denied, .restricted: return "Refusée"
        default: return "Non demandée"
        }
    }

    private var authorizationColor: Color {
        telemetry.authorization == .authorizedAlways ? Theme.good : Theme.warn
    }

    // MARK: - Apparence

    private var appearanceSection: some View {
        Section("Apparence") {
            Picker("Thème", selection: $appearance) {
                ForEach(AppearanceMode.allCases) { Text($0.label).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
        }
    }

    // MARK: - Lieux

    private var placesSection: some View {
        Section {
            ForEach(places) { place in
                Label(place.name, systemImage: place.icon)
            }
            .onDelete { offsets in
                for index in offsets { context.delete(places[index]) }
                try? context.save()
            }
            Button {
                addingPlace = true
            } label: {
                Label("Ajouter ma position actuelle", systemImage: "plus.circle.fill")
            }
        } header: {
            Text("Lieux favoris")
        } footer: {
            Text("Les trajets sont nommés automatiquement, par exemple « Maison → Travail ».")
        }
        .confirmationDialog("Enregistrer ma position comme…", isPresented: $addingPlace, titleVisibility: .visible) {
            Button("Maison") { savePlace(named: "Maison", icon: "house.fill") }
            Button("Travail") { savePlace(named: "Travail", icon: "briefcase.fill") }
            Button("Autre lieu…") { customPlaceName = ""; askCustomName = true }
            Button("Annuler", role: .cancel) {}
        }
        .alert("Nom du lieu", isPresented: $askCustomName) {
            TextField("Ex. : Salle de sport", text: $customPlaceName)
            Button("Enregistrer") {
                let name = customPlaceName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { savePlace(named: name, icon: "mappin.circle.fill") }
            }
            Button("Annuler", role: .cancel) {}
        }
        .alert("Position introuvable", isPresented: Binding(get: { placeError != nil }, set: { if !$0 { placeError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(placeError ?? "") }
    }

    private func savePlace(named name: String, icon: String) {
        Task {
            let fetcher = LocationFetcher()
            guard let location = await fetcher.fetch() else {
                placeError = "Vérifiez que la localisation est autorisée, puis réessayez."
                return
            }
            context.insert(SavedPlace(name: name, icon: icon,
                                      latitude: location.coordinate.latitude,
                                      longitude: location.coordinate.longitude))
            try? context.save()
        }
    }

    // MARK: - Serveur local

    private var serverSection: some View {
        Section {
            TextField("http://192.168.1.20:8080", text: $serverURL)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("Clé d'accès (facultatif)", text: $serverToken)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button {
                isTesting = true
                Task {
                    testResult = await sync.testConnection()
                    isTesting = false
                }
            } label: {
                HStack {
                    Text("Tester la connexion")
                    if isTesting { Spacer(); ProgressView() }
                }
            }
            .disabled(serverURL.isEmpty || isTesting)
            if let testResult { Text(testResult).font(.footnote).foregroundStyle(Theme.textSecondary) }

            Button("Synchroniser maintenant") { Task { await sync.syncPending() } }
                .disabled(serverURL.isEmpty || sync.isSyncing)

            if let last = sync.lastSuccess {
                LabeledContent("Dernier envoi", value: last.formatted(date: .abbreviated, time: .shortened))
            }
            if let error = sync.lastError {
                Text(error).font(.footnote).foregroundStyle(Theme.warn)
            }
        } header: {
            Text("Serveur local")
        } footer: {
            Text("Laissez vide pour désactiver. Les trajets sont envoyés en JSON vers /api/trips dès que le serveur est joignable (Wi-Fi maison).")
        }
    }

    // MARK: - Données

    private var dataSection: some View {
        Section {
            Button("Alléger les anciens trajets (plus de 90 jours)") { confirmCleanup = true }
            if let cleanupMessage { Text(cleanupMessage).font(.footnote).foregroundStyle(Theme.textSecondary) }
        } header: {
            Text("Données")
        } footer: {
            Text("Supprime le détail GPS des vieux trajets mais garde leurs statistiques.")
        }
        .confirmationDialog("Alléger les anciens trajets ?", isPresented: $confirmCleanup, titleVisibility: .visible) {
            Button("Alléger", role: .destructive) { cleanup() }
        } message: {
            Text("Le tracé sur la carte et la courbe de vitesse de ces trajets seront supprimés.")
        }
    }

    private func cleanup() {
        let limit = Calendar.current.date(byAdding: .day, value: -90, to: Date()) ?? Date()
        let descriptor = FetchDescriptor<Trip>(predicate: #Predicate { $0.startDate < limit })
        var removed = 0
        for trip in (try? context.fetch(descriptor)) ?? [] {
            for point in trip.points ?? [] { context.delete(point); removed += 1 }
        }
        try? context.save()
        cleanupMessage = "\(removed) points supprimés."
    }

    // MARK: - À propos

    private var aboutSection: some View {
        Section("À propos") {
            LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")
            #if ICLOUD
            LabeledContent("Sauvegarde iCloud", value: "Activée")
            #else
            LabeledContent("Sauvegarde iCloud", value: "Désactivée")
            #endif
        }
    }
}

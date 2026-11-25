import SwiftUI
import SwiftData
import CoreLocation

/// Les rubriques du profil : chacune ouvre une page courte et ciblée.
enum SettingsSection: String, CaseIterable, Identifiable {
    case vehicles, places, car, driving, detection, appearance, privacy, server, data, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .vehicles: return "Mes véhicules"
        case .places: return "Mes lieux"
        case .car: return "Bluetooth et CarPlay"
        case .driving: return "Conduite et alertes"
        case .detection: return "Suivi automatique"
        case .appearance: return "Apparence"
        case .privacy: return "Analyse routière"
        case .server: return "Serveur local"
        case .data: return "Données et exports"
        case .about: return "À propos"
        }
    }

    var icon: String {
        switch self {
        case .vehicles: return "car.fill"
        case .places: return "mappin.and.ellipse"
        case .car: return "dot.radiowaves.left.and.right"
        case .driving: return "speedometer"
        case .detection: return "location.fill"
        case .appearance: return "circle.lefthalf.filled"
        case .privacy: return "road.lanes"
        case .server: return "server.rack"
        case .data: return "square.and.arrow.up"
        case .about: return "info.circle.fill"
        }
    }
}

struct SettingsView: View {
    /// nil = toutes les rubriques ; sinon une seule page ciblée.
    var only: SettingsSection? = nil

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
    @AppStorage(SettingsKey.roadAnalysis) private var roadAnalysis = true
    @State private var showNewPlace = false
    @State private var editingPlace: SavedPlace?
    @State private var confirmCleanup = false
    @State private var cleanupMessage: String?
    @State private var carNames = AppSettings.carBluetoothNames
    @State private var carMessage: String?
    @State private var exportItem: ShareItem?
    @State private var dataMessage: String?
    @State private var showImporter = false
    @State private var notificationTestMessage: String?

    var body: some View {
        Form {
            if shows(.vehicles) { vehiclesSection }
            if shows(.places) { placesSection }
            if shows(.car) { carSection }
            if shows(.driving) { drivingSection }
            if shows(.detection) { detectionSection }
            if shows(.appearance) { appearanceSection }
            if shows(.privacy) { privacySection }
            if shows(.server) { serverSection }
            if shows(.data) { dataSection }
            if shows(.about) {
                #if DEBUG || SIMULATION
                SimulationSection()
                #endif
                aboutSection
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(only?.title ?? "Réglages")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func shows(_ section: SettingsSection) -> Bool { only == nil || only == section }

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
            Toggle("Moyenne sans les arrêts", isOn: $excludeStops)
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
            Picker("Fin du trajet après un arrêt de", selection: $stopDelay)
                .accessibilityHint("Durée d'immobilité avant que le trajet se termine automatiquement") {
                ForEach([3, 5, 10, 20], id: \.self) { Text("\($0) min").tag($0) }
            }
            Toggle("Notifications de l'app", isOn: $notifyTripEnd)
            Button {
                Task {
                    let ok = await NotificationService.shared.scheduleTest(delay: 30)
                    notificationTestMessage = ok
                        ? "Les 5 notifications arrivent dans 30 secondes, une toutes les 4 secondes. Verrouillez l'iPhone ou quittez l'app pour les voir comme en vrai."
                        : "Les notifications sont refusées pour Conduite. Autorisez-les dans les réglages d'iOS, puis réessayez."
                }
            } label: {
                Text("Tester les notifications")
            }
            if let notificationTestMessage {
                Text(notificationTestMessage).font(.footnote).foregroundStyle(Theme.textSecondary)
            }
            LabeledContent("Position") {
                Text(authorizationText).foregroundStyle(authorizationColor)
            }
            Button("Ouvrir les réglages iOS") { HealthChecker.openSystemSettings() }
        } header: {
            Text("Démarrage et fin des trajets")
        } footer: {
            Text("Pour un suivi fiable, dans les réglages d'iOS : Position sur « Toujours », Mouvement et forme activé, Actualisation en arrière-plan activée. Ne fermez pas l'app depuis le sélecteur d'applications.")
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
                Button { editingPlace = place } label: {
                    HStack {
                        Label(place.name, systemImage: place.icon)
                        Spacer()
                        Text("zone de \(Int(place.radius)) m").font(.footnote).foregroundStyle(Theme.textSecondary)
                    }
                }
                .foregroundStyle(.primary)
            }
            .onDelete { offsets in
                for index in offsets { context.delete(places[index]) }
                try? context.save()
                PlaceClassifier.reclassifyAll(context: context)
            }
            Button { showNewPlace = true } label: {
                Label("Ajouter un lieu", systemImage: "plus.circle.fill")
            }
        } header: {
            Text("Mes lieux")
        } footer: {
            Text("Domicile, travail, salle de sport… Les départs et arrivées dans la zone d'un lieu sont reconnus et nommés automatiquement (par exemple « Domicile → Travail »).")
        }
        .sheet(isPresented: $showNewPlace) { PlaceEditView(place: nil, prefill: nil) }
        .sheet(item: $editingPlace) { PlaceEditView(place: $0, prefill: nil) }
    }

    // MARK: - Voiture (Bluetooth / CarPlay)

    private var carSection: some View {
        Section {
            if CarConnectionMonitor.shared.isCarConnected {
                Label("Véhicule connecté", systemImage: "car.fill").foregroundStyle(Theme.good)
            }
            ForEach(carNames, id: \.self) { name in
                HStack {
                    Label(name, systemImage: "dot.radiowaves.left.and.right")
                    Spacer()
                    Button(role: .destructive) {
                        carNames.removeAll { $0 == name }
                        AppSettings.carBluetoothNames = carNames
                        CarConnectionMonitor.shared.evaluate()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Retirer \(name)")
                }
            }
            .onDelete { offsets in
                carNames.remove(atOffsets: offsets)
                AppSettings.carBluetoothNames = carNames
            }
            Button {
                if let name = CarConnectionMonitor.shared.currentExternalOutputName {
                    if !carNames.contains(name) { carNames.append(name) }
                    AppSettings.carBluetoothNames = carNames
                    CarConnectionMonitor.shared.evaluate()
                    carMessage = "« \(name) » est associé à votre véhicule."
                } else {
                    carMessage = "Connectez d'abord l'iPhone au Bluetooth du véhicule (audio), puis réessayez."
                }
            } label: {
                Label("Associer le Bluetooth du véhicule", systemImage: "plus.circle.fill")
            }
            if let carMessage { Text(carMessage).font(.footnote).foregroundStyle(Theme.textSecondary) }
        } header: {
            Text("Appareils associés")
        } footer: {
            Text("CarPlay et le Bluetooth associé servent d'indice pour démarrer et terminer le suivi plus vite quand l'app est active. iOS ne permet pas de réveiller une app fermée à cette connexion : la détection par mouvement reste le mécanisme principal, et la vitesse GPS confirme toujours un trajet.")
        }
    }

    // MARK: - Confidentialité

    private var privacySection: some View {
        Section {
            Toggle("Limitations de vitesse et types de route", isOn: $roadAnalysis)
        } header: {
            Text("Analyse routière")
        } footer: {
            Text("Pour connaître la limitation et le type de chaque route, le tracé d'un trajet terminé est envoyé une seule fois à OpenStreetMap (service Overpass). Aucun compte, aucun identifiant. Désactivez pour que les positions ne quittent jamais votre téléphone.")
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
            Menu {
                Button("Sauvegarde complète (JSON)") { exportData { try ExportService.fullJSON(context: context) } }
                Button("Historique des trajets (CSV)") { exportData { try ExportService.tripsCSV(allTrips()) } }
                Button("Statistiques (CSV)") { exportData { try ExportService.statsCSV(allTrips()) } }
                Button("Bilan du mois (PDF)") {
                    exportData { try ExportService.monthlyPDF(month: Date(), trips: allTrips(), vehicles: vehicles) }
                }
            } label: {
                Label("Exporter mes données", systemImage: "square.and.arrow.up")
            }
            Button { showImporter = true } label: {
                Label("Restaurer une sauvegarde", systemImage: "square.and.arrow.down")
            }
            Button("Alléger les anciens trajets (plus de 90 jours)") { confirmCleanup = true }
            if let dataMessage { Text(dataMessage).font(.footnote).foregroundStyle(Theme.textSecondary) }
            if let cleanupMessage { Text(cleanupMessage).font(.footnote).foregroundStyle(Theme.textSecondary) }
        } header: {
            Text("Données")
        } footer: {
            Text("La sauvegarde JSON contient tout (trajets, positions, véhicules, pleins, lieux) et se restaure sur un autre iPhone sans rien supprimer. Enregistrez-la dans l'app Fichiers (iCloud Drive) pour une copie hors du téléphone.")
        }
        .sheet(item: $exportItem) { ShareSheet(url: $0.url) }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url):
                do {
                    let r = try ExportService.importJSON(from: url, context: context)
                    PlaceClassifier.reclassifyAll(context: context)
                    dataMessage = "Restauré : \(r.trips) trajet(s), \(r.vehicles) véhicule(s), \(r.fuel) plein(s), \(r.places) lieu(x). \(r.skipped) déjà présent(s), ignoré(s)."
                } catch {
                    dataMessage = error.localizedDescription
                }
            case .failure(let error):
                dataMessage = error.localizedDescription
            }
        }
        .confirmationDialog("Alléger les anciens trajets ?", isPresented: $confirmCleanup, titleVisibility: .visible) {
            Button("Alléger", role: .destructive) { cleanup() }
        } message: {
            Text("Le tracé sur la carte et la courbe de vitesse de ces trajets seront supprimés ; leurs statistiques et analyses sont conservées. Exportez d'abord une sauvegarde si vous voulez garder les tracés.")
        }
    }

    private func allTrips() -> [Trip] {
        (try? context.fetch(FetchDescriptor<Trip>(predicate: #Predicate { $0.endDate != nil }))) ?? []
    }

    private func exportData(_ make: () throws -> URL) {
        do { exportItem = ShareItem(url: try make()); dataMessage = nil } catch { dataMessage = error.localizedDescription }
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

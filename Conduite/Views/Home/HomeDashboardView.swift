import SwiftUI
import SwiftData
import Charts
import CoreLocation

/// Page d'accueil : tableau de bord du véhicule actif. Le démarrage manuel reste possible via un petit bouton.
struct HomeDashboardView: View {
    @Environment(TelemetryManager.self) private var telemetry
    @Environment(LocalSyncService.self) private var sync
    @Query(sort: \Vehicle.createdAt) private var vehicles: [Vehicle]
    @Query(HomeDashboardView.pendingDescriptor) private var pendingTrips: [Trip]
    @Query(filter: #Predicate<Trip> { $0.endDate != nil }, sort: \Trip.startDate, order: .reverse) private var finishedTrips: [Trip]
    @Query private var places: [SavedPlace]
    @AppStorage(SettingsKey.activeVehicleID) private var activeID = ""
    @AppStorage(SettingsKey.autoDetect) private var autoDetect = true
    @AppStorage(SettingsKey.serverURL) private var serverURL = ""

    @State private var showAddVehicle = false
    @State private var showAddFuel = false
    @State private var suggestionToSave: DestinationSuggestion?
    @State private var dismissed = AppSettings.dismissedDestinations

    static var pendingDescriptor: FetchDescriptor<Trip> {
        FetchDescriptor<Trip>(predicate: #Predicate { $0.isSynced == false && $0.endDate != nil })
    }

    private var selected: Vehicle? {
        vehicles.first { $0.id.uuidString == activeID } ?? vehicles.first
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                header

                ForEach(HealthChecker.issues(telemetry: telemetry, sync: sync).prefix(2)) { issue in
                    HealthBanner(issue: issue) { action in
                        switch action {
                        case .openSettings: HealthChecker.openSystemSettings()
                        case .requestLocation: telemetry.requestPermissions()
                        }
                    }
                }

                if vehicles.isEmpty {
                    emptyVehicleCard
                } else if let vehicle = selected {
                    vehicleChips
                    dashboard(for: VehicleViewModel(vehicle: vehicle))
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .sheet(isPresented: $showAddVehicle) { VehicleEditView(vehicle: nil) }
        .sheet(isPresented: $showAddFuel) {
            if let vehicle = selected { FuelEntryView(vehicle: vehicle) }
        }
        .sheet(item: $suggestionToSave) { suggestion in
            PlaceEditView(place: nil, prefill: CLLocationCoordinate2D(latitude: suggestion.latitude, longitude: suggestion.longitude))
        }
    }

    // MARK: - En-tête

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide)).capitalized)
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                Text("Mes véhicules").font(.largeTitle.weight(.semibold))
            }
            Spacer()
            Button {
                if telemetry.authorization == .notDetermined {
                    telemetry.requestPermissions()
                } else {
                    telemetry.startTrip(auto: false)
                }
            } label: {
                Image(systemName: "play.fill")
                    .font(.headline)
                    .foregroundStyle(Theme.accent)
                    .frame(width: 44, height: 44)
                    .background(Theme.card, in: Circle())
            }
            .accessibilityLabel("Démarrer un trajet manuellement")
        }
        .padding(.top, 8)
    }

    // MARK: - Sélecteur de véhicule

    private var vehicleChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(vehicles) { vehicle in
                    let isSelected = vehicle.id == selected?.id
                    Button {
                        VehicleStore.setActive(vehicle)
                        activeID = vehicle.id.uuidString
                    } label: {
                        HStack(spacing: 8) {
                            VehicleAvatar(vehicle: vehicle, size: 24)
                            Text(vehicle.name.isEmpty ? "Véhicule" : vehicle.name)
                                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                        }
                            .padding(.leading, 8)
                            .padding(.trailing, 14)
                            .padding(.vertical, 6)
                            .foregroundStyle(isSelected ? Theme.background : Theme.textSecondary)
                            .background(isSelected ? Color.primary : Theme.card, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Button { showAddVehicle = true } label: {
                    Image(systemName: "plus")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .foregroundStyle(Theme.textSecondary)
                        .background(Theme.card, in: Capsule())
                }
                .accessibilityLabel("Ajouter un véhicule")
            }
        }
    }

    // MARK: - Tableau de bord

    @ViewBuilder
    private func dashboard(for model: VehicleViewModel) -> some View {
        NavigationLink(value: model.vehicle) {
            heroCard(model)
        }
        .buttonStyle(.plain)

        HStack(spacing: 10) {
            miniStat("Semaine", "\(Fmt.number(model.weekKm)) km")
            miniStat("Temps", Fmt.duration(model.weekDuration))
            miniStat("Moyenne", "\(Fmt.speed(model.weekAverageSpeed)) km/h")
        }

        weekChart(model)

        HStack(spacing: 10) {
            smallCard(icon: "bolt.fill", tint: Theme.warn, title: "Vitesse max (7 j)",
                      value: model.weekMaxSpeed > 0 ? "\(Fmt.speed(model.weekMaxSpeed)) km/h" : "–")
            smallCard(icon: "car.fill", tint: Theme.accent, title: "Trajets (7 j)",
                      value: "\(model.weekTrips.count)")
        }

        fuelCard(model)

        if let suggestion = currentSuggestion { suggestionCard(suggestion) }

        if let last = model.lastTrip {
            VStack(alignment: .leading, spacing: 8) {
                Text("Activité récente")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .textCase(.uppercase)
                NavigationLink(value: last) {
                    VStack(alignment: .leading, spacing: 8) {
                        TripRow(trip: last)
                        if !last.habitNote.isEmpty {
                            Text(last.habitNote).font(.footnote).foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .card()
                }
                .buttonStyle(.plain)
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: "car.side.fill").font(.title).foregroundStyle(Theme.textSecondary)
                Text("Aucun trajet pour ce véhicule").font(.subheadline.weight(.medium))
                Text("Roulez : le premier trajet démarrera tout seul.")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
            .card()
        }

        if !serverURL.isEmpty, !pendingTrips.isEmpty {
            PillLabel(text: "\(pendingTrips.count) trajet\(pendingTrips.count > 1 ? "s" : "") à synchroniser",
                      icon: "arrow.triangle.2.circlepath", color: Theme.warn)
        }
    }

    private func heroCard(_ model: VehicleViewModel) -> some View {
        VStack(spacing: 0) {
            if let photo = VehicleImageCache.photo(for: model.vehicle) {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFill()
                    .frame(height: 176)
                    .frame(maxWidth: .infinity)
                    .clipped()
            }

            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.vehicle.name.isEmpty ? "Véhicule" : model.vehicle.name)
                            .font(.system(.title3, design: .rounded).weight(.semibold))
                        Text([model.vehicle.plate, model.vehicle.fuelType.label].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.footnote).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    trackingBadge
                }

                VStack(alignment: .leading, spacing: 4) {
                    Eyebrow("Compteur estimé")
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(Fmt.number(model.odometerKm))
                            .font(.system(size: 40, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .minimumScaleFactor(0.6)
                            .lineLimit(1)
                        Text("km").font(.subheadline).foregroundStyle(Theme.textSecondary)
                    }
                }

                HStack(spacing: 8) {
                    if let change = model.weekChangePercent {
                        PillLabel(text: "\(change >= 0 ? "+" : "")\(Fmt.number(change)) % cette semaine", color: Theme.good)
                    }
                    PillLabel(text: "\(model.driverTrips.count) trajet\(model.driverTrips.count > 1 ? "s" : "")",
                              color: Theme.textSecondary)
                    Spacer()
                    Text("Fiche")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                }

                if let parking = model.parking {
                    Divider()
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Garée \(parking.date.formatted(.relative(presentation: .named)))")
                                .font(.subheadline.weight(.medium))
                            Text("Précision ±\(Int(parking.accuracy.rounded())) m · confiance \(confidenceLabel(parking.confidence))")
                                .font(.caption).foregroundStyle(Theme.textSecondary)
                        }
                        Spacer()
                        Button {
                            let url = URL(string: "http://maps.apple.com/?ll=\(parking.coordinate.latitude),\(parking.coordinate.longitude)&q=Ma%20voiture")!
                            UIApplication.shared.open(url)
                        } label: {
                            Text("Itinéraire")
                                .font(.footnote.weight(.semibold))
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(Theme.accent.opacity(0.12), in: Capsule())
                        }
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .cardFlush()
    }

    private func confidenceLabel(_ value: Double) -> String {
        value >= 0.75 ? "élevée" : (value >= 0.45 ? "moyenne" : "faible")
    }

    /// État du suivi automatique, lisible d'un coup d'œil.
    @ViewBuilder
    private var trackingBadge: some View {
        if telemetry.state == .probing {
            PillLabel(text: "Vérification", icon: "dot.radiowaves.left.and.right", color: Theme.accent)
        } else if autoDetect, telemetry.authorization == .authorizedAlways {
            PillLabel(text: telemetry.carConnected ? "Voiture détectée" : "Suivi auto actif",
                      icon: telemetry.carConnected ? "car.fill" : "checkmark.circle.fill", color: Theme.good)
        } else if autoDetect {
            PillLabel(text: "Suivi limité", icon: "exclamationmark.triangle.fill", color: Theme.warn)
        } else {
            PillLabel(text: "Suivi manuel", icon: "pause.circle.fill", color: Theme.textSecondary)
        }
    }

    private func miniStat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(Theme.textSecondary)
            Text(value)
                .font(.system(.headline, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.7)
                .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func smallCard(icon: String, tint: Color, title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Eyebrow(title).lineLimit(1)
            Text(value)
                .font(.system(.headline, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.7)
                .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func weekChart(_ model: VehicleViewModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("7 derniers jours").font(.system(.headline, design: .rounded))
                Spacer()
                Text("km par jour").font(.caption).foregroundStyle(Theme.textSecondary)
            }
            Chart(model.lastSevenDays) { day in
                BarMark(x: .value("Jour", day.label), y: .value("km", day.kilometers))
                    .foregroundStyle(day.isToday ? Theme.accent : Theme.cardStrong)
                    .cornerRadius(6)
            }
            .chartYAxis(.hidden)
            .frame(height: 110)
        }
        .card()
    }

    // MARK: - Carburant

    private func fuelCard(_ model: VehicleViewModel) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Carburant").font(.system(.headline, design: .rounded))
                Spacer()
                Button { showAddFuel = true } label: {
                    Text("+ Plein").font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(Theme.accent.opacity(0.12), in: Capsule())
                }
            }
            if let result = model.fuelResult {
                HStack(spacing: 10) {
                    fuelFigure("Consommation", "\(Fmt.number(result.consumption, 1)) \(model.vehicle.fuelType.consumptionUnit)")
                    fuelFigure("Coût au km", "\(Fmt.number(result.costPerKm, 2)) €")
                    fuelFigure("Pour 100 km", "\(Fmt.number(result.costPer100Km, 1)) €")
                }
                Text(result.reliability == .measured
                     ? "Mesurée entre pleins complets avec compteur."
                     : "Estimée avec les km suivis : renseignez le compteur à chaque plein pour une mesure fiable.")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            } else {
                Text("Ajoutez deux pleins complets avec le compteur pour voir la consommation et le coût au km.")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
            }
            if let last = model.lastFuelEntry {
                Text("Dernier plein : \(Fmt.number(last.quantity, 1)) \(model.vehicle.fuelType.quantityUnit) · \(Fmt.number(last.totalCost, 2)) € · \(last.date.formatted(date: .abbreviated, time: .omitted))")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
        }
        .card()
    }

    private func fuelFigure(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(Theme.textSecondary)
            Text(value).font(.system(.subheadline, design: .rounded).weight(.semibold)).minimumScaleFactor(0.7).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Destination récurrente

    private var currentSuggestion: DestinationSuggestion? {
        let arrivals: [(point: GeoPoint, date: Date)] = finishedTrips
            .filter { $0.isDriver && $0.transport == .car }
            .compactMap { trip in
                guard let parking = trip.analysis.parking else { return nil }
                return (GeoPoint(latitude: parking.latitude, longitude: parking.longitude), trip.endDate ?? trip.startDate)
            }
        let saved = places.map { (point: GeoPoint(latitude: $0.latitude, longitude: $0.longitude), radius: $0.radius) }
        let refused = dismissed.compactMap { text -> GeoPoint? in
            let parts = text.split(separator: ",").compactMap { Double($0) }
            return parts.count == 2 ? GeoPoint(latitude: parts[0], longitude: parts[1]) : nil
        }
        return RecurringDestinations.suggestions(arrivals: arrivals, savedPlaces: saved, dismissed: refused).first
    }

    private func suggestionCard(_ suggestion: DestinationSuggestion) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow("Lieu récurrent")
            Text("Vous vous rendez régulièrement à cet endroit. Voulez-vous l'enregistrer comme lieu ?")
                .font(.subheadline)
            Text("\(suggestion.visits) arrivées sur \(suggestion.distinctDays) jours différents")
                .font(.caption).foregroundStyle(Theme.textSecondary)
            HStack(spacing: 10) {
                Button("Enregistrer") { suggestionToSave = suggestion }
                    .buttonStyle(PrimaryButtonStyle())
                Button("Pas maintenant") {
                    dismissed.append(suggestion.key)
                    AppSettings.dismissedDestinations = dismissed
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
        .card()
    }

    // MARK: - Aucun véhicule

    private var emptyVehicleCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "car.fill").font(.system(size: 44)).foregroundStyle(Theme.accent)
            Text("Ajoutez votre véhicule").font(.title3.weight(.semibold))
            Text("Kilométrage, consommation et coût au km : tout est suivi par véhicule. Vos trajets lui sont rattachés automatiquement.")
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
            Button("Ajouter un véhicule") { showAddVehicle = true }
                .buttonStyle(PrimaryButtonStyle())
        }
        .padding(.vertical, 12)
        .card()
    }
}

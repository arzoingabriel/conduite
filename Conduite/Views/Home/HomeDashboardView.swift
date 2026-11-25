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
                    if vehicles.count > 1 { vehicleChips }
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
                Text(Fmt.sentenceDate(Date()))
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                Text("Accueil").font(.largeTitle.weight(.semibold))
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
                            Text(vehicle.name.isEmpty ? "Véhicule" : vehicle.name)
                                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                        }
                            .padding(.horizontal, 16)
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

        weekChart(model)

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
                        TripRow(trip: last, showsChevron: true)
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
                PhotoBanner(image: photo, height: 176)
            }

            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.vehicle.name.isEmpty ? "Véhicule" : model.vehicle.name)
                            .font(.title2.weight(.semibold))
                            .tracking(-0.3)
                        Text([model.vehicle.plate, model.vehicle.fuelType.label].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    trackingBadge
                }

                VStack(alignment: .leading, spacing: 6) {
                    Eyebrow("Compteur estimé")
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(Fmt.number(model.odometerKm))
                            .font(.system(size: 52, weight: .light))
                            .tracking(-1.5)
                            .monospacedDigit()
                            .minimumScaleFactor(0.6)
                            .lineLimit(1)
                        Text("km").font(.body).foregroundStyle(Theme.textSecondary)
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    Eyebrow("7 derniers jours")
                    HStack(alignment: .top, spacing: 0) {
                        heroFigure("Distance", "\(Fmt.number(model.weekKm)) km")
                        heroDivider
                        heroFigure("Durée", Fmt.duration(model.weekDuration))
                        heroDivider
                        heroFigure("Vitesse max", model.weekMaxSpeed > 0 ? "\(Fmt.speed(model.weekMaxSpeed)) km/h" : "–")
                    }
                }

                if let parking = model.parking {
                    Rectangle().fill(Theme.hairline).frame(height: 0.5)
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Stationné \(parking.date.formatted(.relative(presentation: .named)))")
                                .font(.subheadline.weight(.medium))
                            Text("Position à ±\(Int(parking.accuracy.rounded())) m · fiabilité \(confidenceLabel(parking.confidence))")
                                .font(.caption).foregroundStyle(Theme.textSecondary)
                        }
                        Spacer()
                        Button {
                            let url = URL(string: "http://maps.apple.com/?ll=\(parking.coordinate.latitude),\(parking.coordinate.longitude)&q=Mon%20v%C3%A9hicule")!
                            UIApplication.shared.open(url)
                        } label: {
                            Text("Itinéraire")
                                .font(.footnote.weight(.semibold))
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(Theme.accent.opacity(0.10), in: Capsule())
                        }
                    }
                }

                Rectangle().fill(Theme.hairline).frame(height: 0.5)
                HStack {
                    Text("\(model.driverTrips.count) trajet\(model.driverTrips.count > 1 ? "s" : "") enregistré\(model.driverTrips.count > 1 ? "s" : "")")
                        .font(.subheadline).foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Text("Fiche du véhicule")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.accent)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .cardFlush()
    }

    private func heroFigure(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(Theme.textSecondary)
            Text(value)
                .font(.system(.body).weight(.medium))
                .monospacedDigit()
                .minimumScaleFactor(0.7)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var heroDivider: some View {
        Rectangle().fill(Theme.hairline).frame(width: 0.5, height: 34).padding(.trailing, 14)
    }

    private func confidenceLabel(_ value: Double) -> String {
        value >= 0.75 ? "élevée" : (value >= 0.45 ? "moyenne" : "faible")
    }

    /// État du suivi automatique, lisible d'un coup d'œil.
    @ViewBuilder
    private var trackingBadge: some View {
        if telemetry.state == .probing {
            PillLabel(text: "Détection en cours", icon: "dot.radiowaves.left.and.right", color: Theme.accent)
        } else if autoDetect, telemetry.authorization == .authorizedAlways {
            PillLabel(text: telemetry.carConnected ? "Véhicule connecté" : "Suivi actif",
                      icon: telemetry.carConnected ? "car.fill" : "checkmark.circle.fill", color: Theme.good)
        } else if autoDetect {
            PillLabel(text: "Suivi limité", icon: "exclamationmark.triangle.fill", color: Theme.warn)
        } else {
            PillLabel(text: "Suivi manuel", icon: "pause.circle.fill", color: Theme.textSecondary)
        }
    }





    private func weekChart(_ model: VehicleViewModel) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("Cette semaine").font(.headline)
                Spacer()
                Text("km par jour").font(.caption).foregroundStyle(Theme.textSecondary)
            }
            Chart(model.lastSevenDays) { day in
                BarMark(x: .value("Jour", day.label), y: .value("km", day.kilometers), width: .fixed(18))
                    .foregroundStyle(day.isToday ? Theme.accent : Theme.textSecondary.opacity(0.22))
                    .cornerRadius(5)
            }
            .chartYAxis(.hidden)
            .chartXAxis {
                AxisMarks { _ in
                    AxisValueLabel().font(.caption2).foregroundStyle(Theme.textSecondary)
                }
            }
            .frame(height: 96)
        }
        .card()
    }

    // MARK: - Carburant

    private func fuelCard(_ model: VehicleViewModel) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("Carburant").font(.headline)
                Spacer()
                Button { showAddFuel = true } label: {
                    Text("Ajouter un plein").font(.subheadline.weight(.medium))
                }
            }
            if let result = model.fuelResult {
                HStack(alignment: .top, spacing: 0) {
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
                    .font(.subheadline).foregroundStyle(Theme.textSecondary)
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
            Text(value).font(.system(.subheadline).weight(.semibold)).minimumScaleFactor(0.7).lineLimit(1)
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

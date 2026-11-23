import SwiftUI
import SwiftData
import Charts

/// Page d'accueil : tableau de bord du véhicule actif. Le démarrage manuel reste possible via un petit bouton.
struct HomeDashboardView: View {
    @Environment(TelemetryManager.self) private var telemetry
    @Environment(LocalSyncService.self) private var sync
    @Query(sort: \Vehicle.createdAt) private var vehicles: [Vehicle]
    @Query(HomeDashboardView.pendingDescriptor) private var pendingTrips: [Trip]
    @AppStorage(SettingsKey.activeVehicleID) private var activeID = ""
    @AppStorage(SettingsKey.autoDetect) private var autoDetect = true
    @AppStorage(SettingsKey.serverURL) private var serverURL = ""

    @State private var showAddVehicle = false
    @State private var showAddFuel = false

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
            statusDot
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

    @ViewBuilder
    private var statusDot: some View {
        if telemetry.state == .probing {
            PillLabel(text: "Vérification", icon: "dot.radiowaves.left.and.right", color: Theme.accent)
        } else if autoDetect, telemetry.authorization == .authorizedAlways {
            PillLabel(text: "Auto", icon: "checkmark.circle.fill", color: Theme.good)
        } else if autoDetect {
            PillLabel(text: "Limitée", icon: "exclamationmark.triangle.fill", color: Theme.warn)
        } else {
            PillLabel(text: "Manuel", icon: "pause.circle.fill", color: Theme.textSecondary)
        }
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
                        Text(vehicle.name.isEmpty ? "Véhicule" : vehicle.name)
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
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
            smallCard(icon: "exclamationmark.triangle.fill", tint: Theme.warn, title: "Événements (30 j)",
                      value: model.eventsPer100Km.map { "\(Fmt.number($0, 1)) /100 km" } ?? "–")
        }

        fuelCard(model)

        if let last = model.lastTrip {
            VStack(alignment: .leading, spacing: 8) {
                Text("Dernier trajet")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .textCase(.uppercase)
                NavigationLink(value: last) { TripRow(trip: last).card() }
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
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.vehicle.name.isEmpty ? "Véhicule" : model.vehicle.name).font(.headline)
                    Text([model.vehicle.plate, model.vehicle.fuelType.label].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.footnote).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                ScoreRing(score: model.averageScore.map { Int($0.rounded()) })
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Compteur estimé").font(.footnote).foregroundStyle(Theme.textSecondary)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Fmt.number(model.odometerKm))
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                    Text("km").font(.subheadline).foregroundStyle(Theme.textSecondary)
                }
            }

            HStack(spacing: 8) {
                if let change = model.weekChangePercent {
                    PillLabel(text: "\(change >= 0 ? "+" : "")\(Fmt.number(change)) % cette semaine",
                              icon: change >= 0 ? "arrow.up.right" : "arrow.down.right",
                              color: Theme.good)
                }
                PillLabel(text: "\(model.driverTrips.count) trajet\(model.driverTrips.count > 1 ? "s" : "")",
                          color: Theme.textSecondary)
            }
        }
        .card()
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
            Label { Text(title).foregroundStyle(Theme.textSecondary) } icon: { Image(systemName: icon).foregroundStyle(tint) }
                .font(.caption)
                .lineLimit(1)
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
                Text("7 derniers jours").font(.subheadline.weight(.semibold))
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
                Label("Carburant", systemImage: "fuelpump.fill").font(.subheadline.weight(.semibold))
                Spacer()
                Button { showAddFuel = true } label: {
                    Label("Plein", systemImage: "plus.circle.fill").font(.subheadline.weight(.semibold))
                }
            }
            if let stats = model.fuelStats {
                HStack(spacing: 10) {
                    fuelFigure("Consommation", "\(Fmt.number(stats.consumption, 1)) \(model.vehicle.fuelType.consumptionUnit)")
                    fuelFigure("Coût au km", "\(Fmt.number(stats.costPerKm, 2)) €")
                    fuelFigure("Pour 100 km", "\(Fmt.number(stats.costPer100Km, 1)) €")
                }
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

    // MARK: - Aucun véhicule

    private var emptyVehicleCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "car.fill").font(.system(size: 44)).foregroundStyle(Theme.accent)
            Text("Ajoutez votre véhicule").font(.title3.weight(.semibold))
            Text("Kilométrage, consommation, coût au km et score de conduite : tout est suivi par véhicule. Vos trajets lui sont rattachés automatiquement.")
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

/// Anneau de score moyen (0 à 100).
struct ScoreRing: View {
    let score: Int?

    var body: some View {
        ZStack {
            Circle().stroke(Theme.cardStrong, lineWidth: 7)
            if let score {
                Circle()
                    .trim(from: 0, to: CGFloat(score) / 100)
                    .stroke(Theme.scoreColor(score), style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(score)").font(.system(.title3, design: .rounded).weight(.bold)).monospacedDigit()
            } else {
                Text("–").font(.title3).foregroundStyle(Theme.textSecondary)
            }
        }
        .frame(width: 60, height: 60)
        .accessibilityLabel(score.map { "Score moyen \($0) sur 100" } ?? "Pas encore de score")
    }
}

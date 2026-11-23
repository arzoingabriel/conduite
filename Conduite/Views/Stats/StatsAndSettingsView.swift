import SwiftUI
import SwiftData
import Charts

struct StatsAndSettingsView: View {
    @Query(filter: #Predicate<Trip> { $0.endDate != nil }, sort: \Trip.startDate) private var trips: [Trip]
    @Query(sort: \Vehicle.createdAt) private var vehicles: [Vehicle]
    @State private var period: StatsPeriod = .week
    @State private var vehicleFilter: UUID?

    private var stats: StatsViewModel { StatsViewModel(trips: trips, vehicleID: vehicleFilter) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Picker("Période", selection: $period) {
                        ForEach(StatsPeriod.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    if stats.allTrips.isEmpty {
                        emptyCard
                    } else {
                        summaryGrid
                        comparisonCard
                        weeklyChartCard
                        fuelCard
                        nightRow
                        roadSection
                        reportCard
                    }

                    NavigationLink {
                        SettingsView()
                    } label: {
                        HStack {
                            Label("Réglages", systemImage: "gearshape.fill").font(.headline)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(Theme.textSecondary)
                        }
                        .card()
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Bilan")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink { SettingsView() } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Réglages")
                }
                if vehicles.count > 1 {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Picker("Véhicule", selection: $vehicleFilter) {
                                Text("Tous les véhicules").tag(UUID?.none)
                                ForEach(vehicles) { Text($0.name).tag(Optional($0.id)) }
                            }
                        } label: {
                            Label(vehicles.first { $0.id == vehicleFilter }?.name ?? "Tous", systemImage: "car.fill")
                        }
                    }
                }
            }
        }
    }

    // MARK: - Cartes

    private var emptyCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "chart.bar.xaxis").font(.largeTitle).foregroundStyle(Theme.textSecondary)
            Text("Pas encore de statistiques").font(.headline)
            Text("Elles apparaîtront après votre premier trajet en tant que conducteur.")
                .font(.subheadline).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .card()
    }

    private var summaryGrid: some View {
        let s = stats.summary(for: period)
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            StatCard(title: "Distance", value: Fmt.distance(s.distance), unit: "km", icon: "road.lanes")
            StatCard(title: "Temps de conduite", value: Fmt.duration(s.duration), icon: "timer")
            StatCard(title: "Trajets", value: "\(s.count)", icon: "car.fill")
            StatCard(title: "Vitesse max", value: Fmt.speed(s.maxSpeed), unit: "km/h", icon: "bolt.fill", tint: Theme.warn)
            StatCard(title: "Moyenne globale", value: Fmt.speed(s.averageSpeed), unit: "km/h", icon: "gauge.medium")
            StatCard(title: "Moyenne en mouvement", value: Fmt.speed(s.averageMovingSpeed), unit: "km/h", icon: "gauge.high")
        }
    }

    @ViewBuilder
    private var comparisonCard: some View {
        if let distance = stats.distanceChange(for: period) {
            HStack(spacing: 12) {
                Image(systemName: distance >= 0 ? "arrow.up.right" : "arrow.down.right")
                    .foregroundStyle(Theme.accent)
                    .frame(width: 32, height: 32)
                    .background(Theme.accent.opacity(0.14), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("Par rapport à la période précédente").font(.footnote).foregroundStyle(Theme.textSecondary)
                    Text("Distance \(distance >= 0 ? "+" : "")\(Fmt.number(distance)) %")
                        .font(.subheadline.weight(.semibold))
                }
                Spacer()
            }
            .card()
        }
    }

    // MARK: - Carburant, nuit, routes, rapport (sections discrètes)

    @ViewBuilder
    private var fuelCard: some View {
        let recorded = stats.recordedFuelSpend(for: period, vehicles: vehicles)
        let estimated = stats.estimatedFuelSpend(for: period)
        if recorded > 0 || estimated > 0 {
            VStack(alignment: .leading, spacing: 10) {
                Label("Carburant", systemImage: "fuelpump.fill").font(.subheadline.weight(.semibold))
                HStack {
                    Text("Dépenses enregistrées").font(.subheadline)
                    Spacer()
                    Text("\(Fmt.number(recorded, 2)) €").font(.subheadline.weight(.semibold)).monospacedDigit()
                }
                HStack {
                    Text("Dépenses estimées (trajets)").font(.subheadline)
                    Spacer()
                    Text(estimated > 0 ? "≈ \(Fmt.number(estimated, 2)) €" : "–")
                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                }
                Text("Les dépenses estimées viennent de la consommation moyenne de chaque véhicule : ce ne sont pas des montants saisis.")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
            .card()
        }
    }

    @ViewBuilder
    private var nightRow: some View {
        let night = stats.night(for: period)
        if night.seconds > 0 {
            HStack(spacing: 12) {
                Image(systemName: "moon.fill").foregroundStyle(Theme.accent)
                    .frame(width: 32, height: 32).background(Theme.accent.opacity(0.14), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("Conduite de nuit").font(.subheadline.weight(.semibold))
                    Text("\(Fmt.km(night.meters)) · \(Fmt.duration(night.seconds)) · \(Int((night.share * 100).rounded())) % des trajets")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
            }
            .card()
        }
    }

    private var roadSection: some View {
        AnalysisSection(title: "Types de route", icon: "road.lanes") {
            let roads = stats.roadBreakdown(for: period)
            if roads.isEmpty {
                Text("Pas encore de trajet analysé sur cette période.").font(.footnote).foregroundStyle(Theme.textSecondary)
            }
            ForEach(roads) { road in
                HStack {
                    Text(road.roadClass).font(.subheadline)
                    Spacer()
                    Text("\(Fmt.km(road.meters)) · \(Fmt.duration(road.seconds)) · \(Fmt.speed(road.averageKmh)) km/h")
                        .font(.caption).foregroundStyle(Theme.textSecondary).monospacedDigit()
                }
            }
            Text("Classement approximatif d'après les données OpenStreetMap.").font(.caption).foregroundStyle(Theme.textSecondary)
        }
    }

    @State private var reportURL: ShareItem?
    @State private var reportError: String?

    private var reportCard: some View {
        Button {
            do { reportURL = ShareItem(url: try ExportService.monthlyPDF(month: Date(), trips: trips, vehicles: vehicles)) }
            catch { reportError = error.localizedDescription }
        } label: {
            HStack {
                Label("Bilan mensuel en PDF", systemImage: "doc.richtext").font(.subheadline.weight(.semibold))
                Spacer()
                Image(systemName: "square.and.arrow.up").foregroundStyle(Theme.accent)
            }
            .card()
        }
        .buttonStyle(.plain)
        .sheet(item: $reportURL) { ShareSheet(url: $0.url) }
        .alert("Export impossible", isPresented: Binding(get: { reportError != nil }, set: { if !$0 { reportError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(reportError ?? "") }
    }

    private var weeklyChartCard: some View {
        let buckets = stats.weeklyKilometers
        return VStack(alignment: .leading, spacing: 12) {
            Text("Kilomètres par semaine").font(.headline)
            Chart(buckets) { bucket in
                BarMark(x: .value("Semaine", bucket.id, unit: .weekOfYear), y: .value("km", bucket.kilometers))
                    .foregroundStyle(Theme.accent.gradient)
                    .cornerRadius(6)
            }
            .frame(height: 150)
        }
        .card()
    }
}

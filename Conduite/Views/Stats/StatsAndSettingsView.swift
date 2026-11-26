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
                        weeklyChartCard
                        fuelCard
                        nightRow
                        roadSection
                        reportCard
                    }

                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Bilan")
            .onAppear(perform: openPendingPeriod)
            .onChange(of: AppRouter.shared.pending) { _, _ in openPendingPeriod() }
            .toolbar {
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

    /// Un bilan hebdomadaire ou mensuel touché dans une notification ouvre la bonne période.
    private func openPendingPeriod() {
        if let wanted = AppRouter.shared.take({ (route: AppRoute) -> StatsPeriod? in
            if case .stats(let period) = route { return period } else { return nil }
        }) {
            period = wanted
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
        let change = stats.distanceChange(for: period)
        return VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 6) {
                Eyebrow("Distance parcourue")
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Fmt.distance(s.distance))
                        .font(.system(size: 56, weight: .light))
                        .tracking(-1.5)
                        .monospacedDigit()
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                    Text("km").font(.body).foregroundStyle(Theme.textSecondary)
                }
                if let change {
                    HStack(spacing: 4) {
                        Image(systemName: change >= 0 ? "arrow.up.right" : "arrow.down.right")
                        Text("\(change >= 0 ? "+" : "")\(Fmt.number(change)) % par rapport à la période précédente")
                    }
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Theme.textSecondary)
                }
            }

            Rectangle().fill(Theme.hairline).frame(height: 0.5)

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 18) {
                GridRow {
                    figure("Durée", Fmt.duration(s.duration))
                    figure("Trajets", "\(s.count)")
                    figure("Vitesse max", "\(Fmt.speed(s.maxSpeed)) km/h")
                }
                GridRow {
                    figure("Vitesse moyenne", "\(Fmt.speed(s.averageSpeed)) km/h")
                    figure("Hors arrêts", "\(Fmt.speed(s.averageMovingSpeed)) km/h")
                    figure("Excès de vitesse", s.excessShare.map { "\(Int(($0 * 100).rounded())) %" } ?? "—")
                }
            }
        }
        .card()
    }

    private func figure(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(Theme.textSecondary).lineLimit(1).minimumScaleFactor(0.8)
            Text(value).font(.body.weight(.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Carburant, nuit, routes, rapport (sections discrètes)

    @ViewBuilder
    private var fuelCard: some View {
        let recorded = stats.recordedFuelSpend(for: period, vehicles: vehicles)
        let estimated = stats.estimatedFuelSpend(for: period)
        if recorded > 0 || estimated > 0 {
            VStack(alignment: .leading, spacing: 10) {
                Text("Carburant").font(.headline)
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
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("Par semaine").font(.headline)
                Spacer()
                Text("km").font(.caption).foregroundStyle(Theme.textSecondary)
            }
            Chart(buckets) { bucket in
                BarMark(x: .value("Semaine", bucket.id, unit: .weekOfYear), y: .value("km", bucket.kilometers), width: .ratio(0.5))
                    .foregroundStyle(bucket.id == buckets.last?.id ? Theme.signal : Theme.textSecondary.opacity(0.28))
                    .cornerRadius(5)
            }
            .chartYAxis {
                AxisMarks(position: .trailing) { _ in
                    AxisGridLine().foregroundStyle(Theme.hairline)
                    AxisValueLabel().font(.caption2).foregroundStyle(Theme.textSecondary)
                }
            }
            .chartXAxis {
                AxisMarks { _ in
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated)).font(.caption2).foregroundStyle(Theme.textSecondary)
                }
            }
            .frame(height: 140)
        }
        .card()
    }
}

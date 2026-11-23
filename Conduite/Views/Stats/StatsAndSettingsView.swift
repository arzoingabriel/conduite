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
                        scoreChartCard
                        weeklyChartCard
                        recordsCard
                        insightsCard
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
            StatCard(title: "Temps", value: Fmt.duration(s.duration), icon: "timer")
            StatCard(title: "Vitesse max", value: Fmt.speed(s.maxSpeed), unit: "km/h", icon: "bolt.fill", tint: Theme.warn)
            StatCard(title: "Score moyen", value: s.count == 0 ? "–" : Fmt.number(s.averageScore),
                     unit: s.count == 0 ? "" : "/100", icon: "shield.lefthalf.filled",
                     tint: s.count == 0 ? Theme.textSecondary : Theme.scoreColor(Int(s.averageScore)))
            StatCard(title: "Trajets", value: "\(s.count)", icon: "car.fill")
            StatCard(title: "Moyenne", value: Fmt.speed(s.averageSpeed), unit: "km/h", icon: "gauge.medium")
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
                    let scoreText = stats.scoreChange(for: period).map { " · score \($0 >= 0 ? "+" : "")\(Fmt.number($0)) pts" } ?? ""
                    Text("Distance \(distance >= 0 ? "+" : "")\(Fmt.number(distance)) %\(scoreText)")
                        .font(.subheadline.weight(.semibold))
                }
                Spacer()
            }
            .card()
        }
    }

    private var scoreChartCard: some View {
        let points = stats.lastTenScores
        return VStack(alignment: .leading, spacing: 12) {
            Text("Score des 10 derniers trajets").font(.headline)
            if points.count < 2 {
                Text("Il faut au moins deux trajets pour tracer la courbe.")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
            } else {
                Chart(points) { point in
                    LineMark(x: .value("Trajet", point.id), y: .value("Score", point.score))
                        .foregroundStyle(Theme.accent)
                        .interpolationMethod(.monotone)
                    PointMark(x: .value("Trajet", point.id), y: .value("Score", point.score))
                        .foregroundStyle(Theme.scoreColor(point.score))
                }
                .chartYScale(domain: 0...100)
                .chartXAxis(.hidden)
                .frame(height: 160)
            }
        }
        .card()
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

    private var recordsCard: some View {
        let r = stats.records
        return VStack(alignment: .leading, spacing: 12) {
            Text("Records").font(.headline)
            HStack(spacing: 10) {
                recordTile(icon: "trophy.fill", value: r.bestScore.map { "\($0)" } ?? "–", label: "Meilleur score", tint: Theme.warn)
                recordTile(icon: "flame.fill", value: "\(r.cleanStreak)", label: "Trajets sans incident", tint: Theme.good)
            }
            HStack(spacing: 10) {
                recordTile(icon: "road.lanes", value: r.longestTripMeters.map { Fmt.km($0) } ?? "–", label: "Plus long trajet", tint: Theme.accent)
                recordTile(icon: "bolt.fill", value: r.topSpeed.map { "\(Fmt.speed($0)) km/h" } ?? "–", label: "Vitesse max", tint: Theme.bad)
            }
        }
        .card()
    }

    private func recordTile(icon: String, value: String, label: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: icon).foregroundStyle(tint)
            Text(value).font(.system(.title3, design: .rounded).weight(.bold)).minimumScaleFactor(0.7).lineLimit(1)
            Text(label).font(.caption).foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.cardStrong, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var insightsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Conseils").font(.headline)
            ForEach(stats.insights) { insight in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: insight.icon)
                        .foregroundStyle(insight.color)
                        .frame(width: 32, height: 32)
                        .background(insight.color.opacity(0.14), in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(insight.title).font(.subheadline.weight(.semibold))
                        Text(insight.text).font(.footnote).foregroundStyle(Theme.textSecondary)
                    }
                }
            }
        }
        .card()
    }
}

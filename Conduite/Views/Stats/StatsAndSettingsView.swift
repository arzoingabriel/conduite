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

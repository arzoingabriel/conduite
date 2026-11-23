import SwiftUI
import SwiftData

struct TripRow: View {
    let trip: Trip

    var body: some View {
        HStack(spacing: 12) {
            TripLeadingIcon(trip: trip)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(trip.displayName).font(.headline).lineLimit(1)
                    if trip.transport == .transit {
                        PillLabel(text: "Transport", color: Theme.textSecondary)
                    } else if !trip.isDriver {
                        PillLabel(text: "Passager", color: Theme.textSecondary)
                    }
                }
                Text("\(Fmt.time(trip.startDate)) · \(Fmt.km(trip.distance)) · \(Fmt.duration(trip.duration))")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                HStack(spacing: 10) {
                    Label("\(Fmt.speed(trip.maxSpeed)) km/h max", systemImage: "bolt.fill")
                    Label("\(Fmt.speed(trip.averageMovingSpeed)) km/h moy.", systemImage: "gauge.medium")
                    if trip.stopCount > 0 {
                        Label("\(trip.stopCount)", systemImage: "octagon.fill")
                    }
                    if trip.isNightTrip {
                        Image(systemName: "moon.fill")
                    }
                    if trip.hasPoorGPS {
                        Label("GPS faible", systemImage: "antenna.radiowaves.left.and.right.slash").foregroundStyle(Theme.warn)
                    }
                }
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 4)
            SyncIcon(trip: trip)
        }
        .contentShape(Rectangle())
    }
}

extension Trip {
    /// Trajet effectué pour l'essentiel entre le coucher et le lever du soleil.
    var isNightTrip: Bool { duration > 0 && nightSeconds / duration >= 0.5 }

    /// Qualité GPS notablement dégradée : information utile, sinon rien n'est affiché.
    var hasPoorGPS: Bool {
        gpsGoodFraction >= 0 && (gpsGoodFraction < 0.5 || gapCount >= 3)
    }
}

struct TripHistoryView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Trip> { $0.endDate != nil },
           sort: \Trip.startDate, order: .reverse) private var trips: [Trip]
    @State private var filter: DriverFilter = .all
    @State private var nightOnly = false
    @State private var search = ""

    private var filtered: [Trip] {
        trips.filter { trip in
            switch filter {
            case .all: break
            case .driver: if !trip.isDriver { return false }
            case .passenger: if trip.isDriver { return false }
            }
            if nightOnly && !trip.isNightTrip { return false }
            let query = search.trimmingCharacters(in: .whitespaces)
            if !query.isEmpty {
                let haystack = [trip.name, trip.startPlaceName, trip.endPlaceName, trip.vehicle?.name ?? "", trip.vehicle?.plate ?? ""]
                    .joined(separator: " ")
                if haystack.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) == nil { return false }
            }
            return true
        }
    }

    private var sections: [(day: Date, trips: [Trip])] {
        let grouped = Dictionary(grouping: filtered) { Calendar.current.startOfDay(for: $0.startDate) }
        return grouped.keys.sorted(by: >).map { (day: $0, trips: grouped[$0] ?? []) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if filtered.isEmpty {
                    emptyState
                } else {
                    List {
                        ForEach(sections, id: \.day) { section in
                            Section {
                                ForEach(section.trips) { trip in
                                    NavigationLink(value: trip) {
                                        TripRow(trip: trip)
                                    }
                                    .listRowBackground(Theme.card)
                                    .swipeActions(edge: .trailing) {
                                        Button(role: .destructive) {
                                            TripActions.delete(trip, context: context)
                                        } label: {
                                            Label("Supprimer", systemImage: "trash")
                                        }
                                    }
                                    .swipeActions(edge: .leading) {
                                        Button {
                                            TripActions.setDriver(!trip.isDriver, for: trip, context: context)
                                        } label: {
                                            Label(trip.isDriver ? "Passager" : "Conducteur",
                                                  systemImage: trip.isDriver ? "person.2.fill" : "steeringwheel")
                                        }
                                        .tint(Theme.accent)
                                    }
                                }
                            } header: {
                                Text(Fmt.dayTitle(section.day))
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Trajets")
            .navigationDestination(for: Trip.self) { TripDetailView(trip: $0) }
            .searchable(text: $search, prompt: "Lieu, véhicule, nom")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink { SettingsView() } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Réglages")
                }
                ToolbarItem(placement: .principal) {
                    Picker("Filtre", selection: $filter) {
                        ForEach(DriverFilter.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 260)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { nightOnly.toggle() } label: {
                        Image(systemName: nightOnly ? "moon.fill" : "moon")
                    }
                    .accessibilityLabel("Trajets de nuit")
                    .accessibilityValue(nightOnly ? "activé" : "désactivé")
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "road.lanes").font(.system(size: 44)).foregroundStyle(Theme.textSecondary)
            Text(trips.isEmpty ? "Aucun trajet" : "Aucun résultat").font(.headline)
            Text(trips.isEmpty ? "Vos trajets apparaîtront ici dès que vous aurez roulé."
                               : "Modifiez la recherche ou les filtres.")
                .font(.subheadline).foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

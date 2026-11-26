import SwiftUI
import SwiftData

struct TripRow: View {
    let trip: Trip
    /// Chevron dessiné par la ligne elle-même (hors des listes, qui l'ajoutent seules).
    var showsChevron = false
    @Environment(LocalSyncService.self) private var sync

    /// Étiquettes utiles seulement : mode, nuit, GPS dégradé, envoi en attente (deux au maximum).
    private var tags: [(text: String, color: Color)] {
        var result: [(text: String, color: Color)] = []
        if trip.transport == .transit {
            result.append(("Transport", Theme.textSecondary))
        } else if !trip.isDriver {
            result.append(("Passager", Theme.textSecondary))
        }
        if trip.hasPoorGPS { result.append(("GPS faible", Theme.warn)) }
        if sync.isEnabled && !trip.isSynced { result.append(("En attente", Theme.warn)) }
        return Array(result.prefix(2))
    }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            RouteThumbnail(id: trip.id, path: TripAnalyzer.decodePath(trip.routePathJSON), size: 56)
            VStack(alignment: .leading, spacing: 5) {
                routeTitle
                Text("\(Fmt.time(trip.startDate)) · \(Fmt.duration(trip.duration))")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                if !tags.isEmpty {
                    // Si deux étiquettes ne tiennent pas côte à côte, seule la plus utile reste : jamais de retour à la ligne.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            ForEach(tags, id: \.text) { PillLabel(text: $0.text, color: $0.color) }
                        }
                        PillLabel(text: tags[0].text, color: tags[0].color)
                    }
                    .padding(.top, 2)
                }
            }
            .layoutPriority(1)

            Spacer(minLength: 6)

            VStack(alignment: .trailing, spacing: 3) {
                Text(Fmt.km(trip.distance))
                    .font(.system(.body).weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                Text("max \(Fmt.speed(trip.maxSpeed)) km/h")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)

            if showsChevron {
                Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.textSecondary.opacity(0.6))
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    /// Départ puis arrivée sur deux lignes nettes, jamais coupées au milieu ; un nom simple sinon.
    @ViewBuilder
    private var routeTitle: some View {
        if let route = trip.routeNames {
            VStack(alignment: .leading, spacing: 2) {
                Text(route.from)
                    .font(.system(.body).weight(.semibold))
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Image(systemName: "arrow.turn.down.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                    Text(route.to)
                        .font(.system(.body).weight(.medium))
                        .lineLimit(1)
                }
            }
        } else {
            Text(trip.displayName)
                .font(.system(.body).weight(.semibold))
                .lineLimit(2)
        }
    }
}

extension Trip {
    /// Départ et arrivée extraits du nom automatique « A → B » (lieux personnalisés ou villes).
    var routeNames: (from: String, to: String)? {
        let parts = name.components(separatedBy: " → ")
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        return (parts[0], parts[1])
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
    @State private var path = NavigationPath()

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

    /// Ouvre directement le trajet demandé par une notification.
    private func openPendingTrip() {
        guard let id = AppRouter.shared.take({ (route: AppRoute) -> UUID? in
            if case .trip(let id) = route { return id } else { return nil }
        }) else { return }
        if let trip = trips.first(where: { $0.id == id }) {
            path = NavigationPath()
            path.append(trip)
        }
    }

    private var sections: [(day: Date, trips: [Trip])] {
        let grouped = Dictionary(grouping: filtered) { Calendar.current.startOfDay(for: $0.startDate) }
        return grouped.keys.sorted(by: >).map { (day: $0, trips: grouped[$0] ?? []) }
    }

    var body: some View {
        NavigationStack(path: $path) {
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
            .onAppear(perform: openPendingTrip)
            .onChange(of: AppRouter.shared.pending) { _, _ in openPendingTrip() }
            .searchable(text: $search, prompt: "Lieu, véhicule, nom")
            .toolbar {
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

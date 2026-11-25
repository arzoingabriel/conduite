import SwiftUI
import SwiftData

struct TripRow: View {
    let trip: Trip
    @Environment(LocalSyncService.self) private var sync

    /// Étiquettes utiles seulement : mode, nuit, GPS dégradé, envoi en attente (deux au maximum).
    private var tags: [(text: String, color: Color)] {
        var result: [(text: String, color: Color)] = []
        if trip.transport == .transit {
            result.append(("Transport", Theme.textSecondary))
        } else if !trip.isDriver {
            result.append(("Passager", Theme.textSecondary))
        }
        if trip.isNightTrip { result.append(("Nuit", Theme.accent)) }
        if trip.hasPoorGPS { result.append(("GPS faible", Theme.warn)) }
        if sync.isEnabled && !trip.isSynced { result.append(("En attente", Theme.warn)) }
        return Array(result.prefix(2))
    }

    private var drivenVehicle: Vehicle? { trip.isDriver && trip.transport == .car ? trip.vehicle : nil }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VehicleAvatar(vehicle: drivenVehicle, size: 46,
                          fallback: drivenVehicle == nil && trip.transport != .transit ? "–" : nil,
                          symbol: trip.transport == .transit ? "point.topleft.down.to.point.bottomright.curvepath" : nil)
                .opacity(trip.isDriver ? 1 : 0.6)

            VStack(alignment: .leading, spacing: 5) {
                routeTitle
                Text("\(Fmt.time(trip.startDate)) → \(Fmt.time(trip.endDate ?? trip.startDate)) · \(Fmt.duration(trip.duration))")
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
                }
            }
            .layoutPriority(1)

            Spacer(minLength: 6)

            VStack(alignment: .trailing, spacing: 3) {
                Text(Fmt.km(trip.distance))
                    .font(.system(.body, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                Text("max \(Fmt.speed(trip.maxSpeed)) km/h")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .contentShape(Rectangle())
    }

    /// Départ et arrivée sur deux lignes lisibles (jamais tronqués au milieu d'un nom) ; un nom simple sinon.
    @ViewBuilder
    private var routeTitle: some View {
        if let route = trip.routeNames {
            VStack(alignment: .leading, spacing: 1) {
                Text(route.from)
                    .font(.system(.body, design: .rounded).weight(.semibold))
                    .lineLimit(2)
                Text("→ \(route.to)")
                    .font(.system(.subheadline, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
            }
        } else {
            Text(trip.displayName)
                .font(.system(.body, design: .rounded).weight(.semibold))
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

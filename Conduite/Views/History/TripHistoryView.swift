import SwiftUI
import SwiftData

struct TripRow: View {
    let trip: Trip
    /// Icônes des lieux enregistrés (Domicile, Travail…) : affichées à la place des repères génériques.
    var placeIcons: [UUID: String] = [:]
    @Environment(LocalSyncService.self) private var sync

    private static let height: CGFloat = 108
    private static let mapWidth: CGFloat = 116

    /// Étiquette utile seulement (mode, GPS dégradé, envoi en attente) : une seule, la plus importante.
    private var tag: (text: String, color: Color)? {
        if trip.transport == .transit { return ("Transport", Theme.textSecondary) }
        if !trip.isDriver { return ("Passager", Theme.textSecondary) }
        if trip.hasPoorGPS { return ("GPS faible", Theme.warn) }
        if sync.isEnabled && !trip.isSynced { return ("En attente", Theme.warn) }
        return nil
    }

    var body: some View {
        HStack(spacing: 0) {
            RouteMapBanner(id: trip.id, path: TripAnalyzer.decodePath(trip.routePathJSON),
                           width: Self.mapWidth, height: Self.height)

            VStack(alignment: .leading, spacing: 0) {
                routeBlock
                    .frame(maxHeight: .infinity, alignment: .center)
                Rectangle().fill(Theme.hairline).frame(height: 0.5)
                metrics
                    .frame(height: 40)
            }
            .padding(.leading, 2)
            .padding(.trailing, 14)
        }
        .frame(height: Self.height)
        .frame(maxWidth: .infinity)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).stroke(Theme.hairline, lineWidth: 0.5))
        .contentShape(Rectangle())
    }

    // MARK: Départ → arrivée

    private func marker(placeID: UUID?, fallback: String, isStart: Bool) -> some View {
        Group {
            if let placeID, let icon = placeIcons[placeID] {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.primary)
            } else if isStart {
                Circle().stroke(Theme.textSecondary, lineWidth: 1.6).frame(width: 8, height: 8)
            } else {
                Image(systemName: fallback).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.textSecondary)
            }
        }
        .frame(width: 16, height: 16)
    }

    private var routeBlock: some View {
        HStack(alignment: .center, spacing: 10) {
            if let route = trip.routeNames {
                VStack(spacing: 2) {
                    marker(placeID: trip.startPlaceID, fallback: "circle", isStart: true)
                    VStack(spacing: 2.5) {
                        ForEach(0..<2, id: \.self) { _ in Circle().fill(Theme.textSecondary.opacity(0.45)).frame(width: 2, height: 2) }
                    }
                    marker(placeID: trip.endPlaceID, fallback: "mappin", isStart: false)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(route.from).font(.system(.body).weight(.semibold)).lineLimit(1)
                    Text(route.to).font(.system(.body).weight(.semibold)).lineLimit(1)
                }
            } else {
                Text(trip.displayName).font(.system(.body).weight(.semibold)).lineLimit(2)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 4) {
                if let tag {
                    PillLabel(text: tag.text, color: tag.color)
                } else {
                    Text(Fmt.time(trip.startDate)).font(.footnote.weight(.medium)).foregroundStyle(Theme.textSecondary).monospacedDigit()
                    Text(Fmt.duration(trip.duration)).font(.caption).foregroundStyle(Theme.textSecondary.opacity(0.8)).monospacedDigit()
                }
            }
            .fixedSize()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.textSecondary.opacity(0.55))
        }
    }

    // MARK: Chiffres

    private var metrics: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.left.arrow.right").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.textSecondary)
                Text(Fmt.km(trip.distance)).font(.subheadline.weight(.semibold)).monospacedDigit()
            }
            Rectangle().fill(Theme.hairline).frame(width: 0.5, height: 18)
            HStack(spacing: 6) {
                Image(systemName: "speedometer").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.textSecondary)
                Text("Vmax").font(.caption).foregroundStyle(Theme.textSecondary)
                Text("\(Fmt.speed(trip.maxSpeed)) km/h").font(.subheadline.weight(.semibold)).monospacedDigit()
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.85)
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
    @Query private var places: [SavedPlace]

    private var placeIcons: [UUID: String] {
        Dictionary(places.map { ($0.id, $0.icon) }, uniquingKeysWith: { first, _ in first })
    }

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
    /// Au lancement à froid, la liste des trajets peut ne pas être chargée quand la notification arrive : on garde la
    /// destination en attente tant que la liste est vide, et on la reprend dès qu'elle se remplit.
    private func openPendingTrip() {
        guard case .trip(let id)? = AppRouter.shared.pending else { return }
        if let trip = trips.first(where: { $0.id == id }) {
            AppRouter.shared.pending = nil
            path = NavigationPath()
            path.append(trip)
        } else if !trips.isEmpty {
            AppRouter.shared.pending = nil   // trajet supprimé : on abandonne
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
                                    TripRow(trip: trip, placeIcons: placeIcons)
                                        .overlay { NavigationLink(value: trip) { EmptyView() }.opacity(0) }
                                    .listRowBackground(Color.clear)
                                    .listRowSeparator(.hidden)
                                    .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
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
                                HStack(alignment: .firstTextBaseline) {
                                    Text(Fmt.dayTitle(section.day)).font(.subheadline.weight(.semibold))
                                    Spacer()
                                    let km = section.trips.reduce(0) { $0 + $1.distance }
                                    Text("\(section.trips.count) trajet\(section.trips.count > 1 ? "s" : "") · \(Fmt.km(km))")
                                        .font(.footnote).foregroundStyle(Theme.textSecondary).monospacedDigit()
                                }
                                .foregroundStyle(Color.primary)
                                .textCase(nil)
                                .padding(.horizontal, 2)
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Trajets")
            .navigationDestination(for: Trip.self) { TripDetailView(trip: $0) }
            .onAppear(perform: openPendingTrip)
            .onChange(of: AppRouter.shared.pending) { _, _ in openPendingTrip() }
            .onChange(of: trips.count) { _, _ in openPendingTrip() }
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

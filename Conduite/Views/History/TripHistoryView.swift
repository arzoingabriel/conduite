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

struct TripHistoryView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Trip> { $0.endDate != nil },
           sort: \Trip.startDate, order: .reverse) private var trips: [Trip]
    @State private var filter: DriverFilter = .all

    private var filtered: [Trip] {
        trips.filter {
            switch filter {
            case .all: return true
            case .driver: return $0.isDriver
            case .passenger: return !$0.isDriver
            }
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
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Filtre", selection: $filter) {
                        ForEach(DriverFilter.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 280)
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "road.lanes").font(.system(size: 44)).foregroundStyle(Theme.textSecondary)
            Text(filter == .all ? "Aucun trajet" : "Aucun trajet dans cette catégorie").font(.headline)
            Text("Vos trajets apparaîtront ici dès que vous aurez roulé.")
                .font(.subheadline).foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

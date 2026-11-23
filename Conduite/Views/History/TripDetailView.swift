import SwiftUI
import SwiftData
import MapKit
import Charts

struct TripDetailView: View {
    let trip: Trip

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Trip.startDate) private var allTrips: [Trip]
    @Query(sort: \Vehicle.createdAt) private var vehicles: [Vehicle]
    @AppStorage(SettingsKey.excludeStops) private var excludeStops = true

    @State private var model: TripDetailViewModel
    @State private var camera: MapCameraPosition
    @State private var selectedEvent: EventMark?
    @State private var replay: Double = 0
    @State private var shareItem: ShareItem?
    @State private var confirmDelete = false
    @State private var renaming = false
    @State private var draftName = ""
    @State private var exportError: String?

    init(trip: Trip) {
        self.trip = trip
        let viewModel = TripDetailViewModel(trip: trip)
        _model = State(initialValue: viewModel)
        if let rect = viewModel.mapRect {
            _camera = State(initialValue: MapCameraPosition.rect(rect))
        } else {
            _camera = State(initialValue: MapCameraPosition.automatic)
        }
    }

    private var replaySample: ChartSample? {
        guard !model.samples.isEmpty else { return nil }
        return model.samples[min(max(Int(replay), 0), model.samples.count - 1)]
    }

    private var mergeCandidate: Trip? { TripActions.mergeCandidate(after: trip, in: allTrips) }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                mapCard
                driverCard
                statsGrid
                if model.samples.count > 1 { chartCard }
                if !trip.sortedEvents.isEmpty { eventsCard }
                actionsCard
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(trip.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { draftName = trip.name; renaming = true } label: { Image(systemName: "pencil") }
                    .accessibilityLabel("Renommer")
            }
        }
        .alert("Renommer le trajet", isPresented: $renaming) {
            TextField("Nom", text: $draftName)
            Button("Enregistrer") {
                trip.name = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
                trip.isSynced = false
                try? context.save()
            }
            Button("Annuler", role: .cancel) {}
        }
        .confirmationDialog("Supprimer ce trajet ?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Supprimer", role: .destructive) {
                TripActions.delete(trip, context: context)
                dismiss()
            }
        } message: {
            Text("Cette action est définitive.")
        }
        .sheet(item: $shareItem) { ShareSheet(url: $0.url) }
        .alert("Export impossible", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(exportError ?? "") }
    }

    // MARK: - Carte

    private var mapCard: some View {
        VStack(spacing: 0) {
            Map(position: $camera) {
                ForEach(model.segments) { segment in
                    MapPolyline(coordinates: segment.coordinates)
                        .stroke(segment.band.color, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                }
                if let start = model.startCoordinate {
                    Marker("Départ", systemImage: "flag.fill", coordinate: start).tint(Theme.good)
                }
                if let end = model.endCoordinate {
                    Marker("Arrivée", systemImage: "flag.checkered", coordinate: end).tint(Theme.accent)
                }
                ForEach(model.eventMarks) { mark in
                    Annotation(mark.event.type.shortLabel, coordinate: mark.coordinate) {
                        Button { selectedEvent = mark } label: {
                            Image(systemName: mark.event.type.icon)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(7)
                                .background(mark.event.severity == .high ? Theme.bad : Theme.warn, in: Circle())
                                .overlay(Circle().stroke(.white, lineWidth: 2))
                        }
                    }
                }
                if let sample = replaySample, replay > 0 {
                    Annotation("", coordinate: sample.coordinate) {
                        Circle().fill(Theme.accent).frame(width: 16, height: 16)
                            .overlay(Circle().stroke(.white, lineWidth: 3))
                    }
                }
            }
            .mapStyle(.standard(elevation: .flat))
            .frame(height: 300)

            if let mark = selectedEvent {
                HStack(spacing: 12) {
                    Image(systemName: mark.event.type.icon).foregroundStyle(mark.event.severity == .high ? Theme.bad : Theme.warn)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(mark.event.type.label).font(.subheadline.weight(.semibold))
                        Text("\(Fmt.time(mark.event.timestamp)) · \(Fmt.speed(mark.speed)) km/h · \(mark.event.type == .speedingPeak ? "\(Fmt.speed(mark.event.value)) km/h" : Fmt.g(mark.event.value))")
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Button { selectedEvent = nil } label: { Image(systemName: "xmark.circle.fill") }
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(14)
                .background(Theme.card)
            } else {
                legend.padding(12).frame(maxWidth: .infinity).background(Theme.card)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var legend: some View {
        HStack(spacing: 14) {
            legendItem(.low, "Fluide")
            legendItem(.mid, "Rapide")
            legendItem(.high, "Excessive")
            Spacer()
        }
    }

    private func legendItem(_ band: SpeedBand, _ text: String) -> some View {
        HStack(spacing: 5) {
            Capsule().fill(band.color).frame(width: 16, height: 5)
            Text(text).font(.caption).foregroundStyle(Theme.textSecondary)
        }
    }

    // MARK: - Conducteur / passager

    private var driverCaption: String {
        if trip.transport == .transit && !trip.isModeUserSet {
            return "Déplacement probablement en transport en commun (détection automatique, estimation). Il est retiré de vos statistiques. Activez l'interrupteur si vous conduisiez."
        }
        return trip.isDriver ? "Ce trajet compte dans vos statistiques." : "Ce trajet est retiré de vos statistiques."
    }

    private var driverCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(
                get: { trip.isDriver },
                set: { TripActions.setDriver($0, for: trip, context: context) }
            )) {
                Label("J'étais le conducteur", systemImage: "steeringwheel").font(.headline)
            }
            Text(driverCaption)
                .font(.footnote).foregroundStyle(Theme.textSecondary)

            if !vehicles.isEmpty {
                Divider().padding(.vertical, 4)
                Picker(selection: Binding<Vehicle?>(
                    get: { trip.vehicle },
                    set: { newValue in
                        trip.vehicle = newValue
                        trip.isSynced = false
                        try? context.save()
                    }
                )) {
                    Text("Aucun").tag(Vehicle?.none)
                    ForEach(vehicles) { vehicle in
                        Text(vehicle.name.isEmpty ? "Véhicule" : vehicle.name).tag(Optional(vehicle))
                    }
                } label: {
                    Label("Véhicule", systemImage: "car.fill")
                }
            }
        }
        .card()
    }

    // MARK: - Statistiques

    private var statsGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            StatCard(title: "Distance", value: Fmt.distance(trip.distance), unit: "km", icon: "road.lanes")
            StatCard(title: "Durée", value: Fmt.duration(trip.duration), icon: "timer")
            StatCard(title: "Moyenne globale", value: Fmt.speed(trip.averageOverallSpeed),
                     unit: "km/h", icon: "gauge.medium")
            StatCard(title: "Moyenne en mouvement", value: Fmt.speed(trip.averageMovingSpeed),
                     unit: "km/h", icon: "gauge.high")
            StatCard(title: "Pointe", value: Fmt.speed(trip.maxSpeed), unit: "km/h", icon: "bolt.fill", tint: Theme.warn)
            StatCard(title: "Arrêts", value: "\(trip.stopCount)", icon: "octagon.fill", tint: Theme.textSecondary)
        }
    }

    // MARK: - Graphique et lecture

    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Vitesse").font(.headline)
            Chart {
                ForEach(model.samples) { sample in
                    LineMark(x: .value("Heure", sample.date), y: .value("km/h", sample.speed))
                        .foregroundStyle(Theme.accent)
                        .interpolationMethod(.monotone)
                }
                ForEach(model.eventMarks) { mark in
                    PointMark(x: .value("Heure", mark.event.timestamp), y: .value("km/h", mark.speed))
                        .foregroundStyle(Theme.bad)
                        .symbolSize(80)
                }
                if let sample = replaySample, replay > 0 {
                    RuleMark(x: .value("Lecture", sample.date))
                        .foregroundStyle(Theme.textSecondary.opacity(0.7))
                        .annotation(position: .top, alignment: .center) {
                            Text("\(Fmt.speed(sample.speed)) km/h")
                                .font(.caption.weight(.semibold))
                                .padding(4)
                                .background(Theme.cardStrong, in: RoundedRectangle(cornerRadius: 6))
                        }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.hour().minute())
                }
            }
            .frame(height: 190)

            VStack(alignment: .leading, spacing: 4) {
                Label("Rejouer le trajet", systemImage: "play.circle.fill")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.textSecondary)
                Slider(value: $replay, in: 0...Double(max(model.samples.count - 1, 1)), step: 1)
                if let sample = replaySample, replay > 0 {
                    Text("\(Fmt.time(sample.date)) · \(Fmt.speed(sample.speed)) km/h")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .card()
    }

    // MARK: - Événements

    private var eventsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Événements").font(.headline)
            ForEach(trip.sortedEvents) { event in
                HStack(spacing: 12) {
                    Image(systemName: event.type.icon)
                        .foregroundStyle(event.severity == .high ? Theme.bad : Theme.warn)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(event.type.label).font(.subheadline.weight(.semibold))
                        Text("\(Fmt.time(event.timestamp)) · \(event.severity.label)")
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Text(event.type == .speedingPeak ? "\(Fmt.speed(event.value)) km/h" : Fmt.g(event.value))
                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                }
            }
        }
        .card()
    }

    // MARK: - Actions

    private var actionsCard: some View {
        VStack(spacing: 10) {
            if let next = mergeCandidate {
                let gap = Int(next.startDate.timeIntervalSince(trip.endDate ?? next.startDate) / 60)
                Button {
                    TripActions.merge(trip, with: next, context: context)
                    model.rebuild()
                } label: {
                    Label("Fusionner avec le trajet suivant (\(gap) min plus tard)", systemImage: "arrow.triangle.merge")
                }
                .buttonStyle(SecondaryButtonStyle())
            }

            Menu {
                Button("Exporter en CSV") { export { try ExportService.csv(for: trip) } }
                Button("Exporter en GPX") { export { try ExportService.gpx(for: trip) } }
            } label: {
                Label("Exporter", systemImage: "square.and.arrow.up")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(Theme.cardStrong, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }

            Button(role: .destructive) { confirmDelete = true } label: {
                Label("Supprimer le trajet", systemImage: "trash")
                    .font(.headline)
                    .foregroundStyle(Theme.bad)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(Theme.bad.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }

    private func export(_ make: () throws -> URL) {
        do { shareItem = ShareItem(url: try make()) } catch { exportError = error.localizedDescription }
    }
}

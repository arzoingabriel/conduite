import SwiftUI
import SwiftData
import MapKit
import Charts

/// Les trois pages du détail : la carte reste visible au-dessus, seul le contenu change.
enum DetailPage: String, CaseIterable, Identifiable {
    case summary, analysis, options

    var id: String { rawValue }

    var label: String {
        switch self {
        case .summary: return "Résumé"
        case .analysis: return "Analyses"
        case .options: return "Options"
        }
    }
}

/// Détail d'un trajet : les données essentielles d'abord, les analyses secondaires dans des sections repliables.
struct TripDetailView: View {
    let trip: Trip

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Trip.startDate) private var allTrips: [Trip]
    @Query(sort: \Vehicle.createdAt) private var vehicles: [Vehicle]
    @Query(sort: \SavedPlace.name) private var places: [SavedPlace]

    @State private var model: TripDetailViewModel
    @State private var replay: ReplayController
    @State private var camera: MapCameraPosition
    @State private var selectedTime: Date?
    @State private var chartSelection: Date?
    @State private var shareItem: ShareItem?
    @State private var confirmDelete = false
    @State private var renaming = false
    @State private var draftName = ""
    @State private var exportError: String?
    @State private var similar: [RouteSummary] = []
    @State private var partner: Trip?
    @State private var analyzingRoads = false
    @State private var showFullMap = false
    @State private var page: DetailPage = .summary
    @Namespace private var tabNamespace

    init(trip: Trip) {
        self.trip = trip
        let viewModel = TripDetailViewModel(trip: trip)
        _model = State(initialValue: viewModel)
        _replay = State(initialValue: ReplayController(start: viewModel.startTime, end: viewModel.endTime))
        if let rect = viewModel.mapRect {
            _camera = State(initialValue: MapCameraPosition.rect(rect))
        } else {
            _camera = State(initialValue: MapCameraPosition.automatic)
        }
    }

    private var vehicleModel: VehicleViewModel? { trip.vehicle.map { VehicleViewModel(vehicle: $0) } }
    private var mergeCandidate: Trip? { TripActions.mergeCandidate(after: trip, in: allTrips) }

    var body: some View {
        ScrollView {
            VStack(spacing: -28) {
                mapHero

                VStack(alignment: .leading, spacing: 28) {
                    titleBlock
                    keyFigures
                    pageTabs

                    Group {
                        switch page {
                        case .summary:
                            if model.samples.count > 1 { speedCard }
                            if !model.analysis.radarHits.isEmpty { radarCard }
                            if !trip.habitNote.isEmpty { habitNote }
                        case .analysis:
                            if let partner { roundTripCard(partner) }
                            if !similar.isEmpty { comparisonSection }
                            analysisSections
                        case .options:
                            driverCard
                            placesCard
                            actionsCard
                        }
                    }
                    .transition(.opacity)
                }
                .padding(.horizontal, 20)
                .padding(.top, 26)
                .padding(.bottom, 48)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.background, in: UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous))
            }
        }
        .ignoresSafeArea(edges: .top)
        .scrollIndicators(.hidden)
        .fullScreenCover(isPresented: $showFullMap) {
            FullScreenMapView(model: model, selectedTime: $selectedTime, onSelect: select)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { draftName = trip.name; renaming = true } label: {
                    Image(systemName: "pencil")
                        .font(.subheadline.weight(.semibold))
                        .padding(8)
                        .background(.regularMaterial, in: Circle())
                }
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
        .onAppear(perform: loadComparisons)
        .task { await analyzeRoadsIfNeeded() }
        .onDisappear { replay.pause() }
        .onChange(of: chartSelection) { _, newValue in if let newValue { select(newValue) } }
        .onChange(of: replay.time) { _, newValue in selectedTime = newValue }
    }

    // MARK: - Sélection synchronisée (carte ⇄ graphique ⇄ relecture)

    private func select(_ date: Date) {
        selectedTime = date
        replay.seek(to: date)
    }

    /// À l'ouverture, une analyse routière en attente est relancée automatiquement (les serveurs publics sont instables).
    private func analyzeRoadsIfNeeded() async {
        guard AppSettings.roadAnalysis, trip.isFinished, trip.transport == .car,
              !trip.analysis.limitsChecked, trip.roadAnalysisAttempts < RoadAnalysisService.maxAttempts else { return }
        analyzingRoads = true
        await RoadAnalysisService.analyze(trip, context: context)
        model.rebuild()
        analyzingRoads = false
    }

    private func loadComparisons() {
        guard let summary = trip.routeSummary, trip.isDriver else { return }
        let others = TripInsights.summaries(allTrips)
        similar = RouteSimilarity.similarTrips(to: summary, in: others)
        if let match = RoundTrips.partner(of: summary, in: others) {
            partner = allTrips.first { $0.id == match.id }
        }
    }

    // MARK: - En-tête

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow("\(Fmt.sentenceDate(trip.startDate)) · \(Fmt.time(trip.startDate))")
            if let route = trip.routeNames {
                VStack(alignment: .leading, spacing: 2) {
                    Text(route.from).font(.title.weight(.bold)).tracking(-0.6)
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                        Text(route.to).font(.title.weight(.bold)).tracking(-0.6)
                    }
                }
            } else {
                Text(trip.displayName).font(.title.weight(.bold)).tracking(-0.6)
            }
            if let vehicle = trip.vehicle, !vehicle.name.isEmpty {
                Text(vehicle.name).font(.subheadline).foregroundStyle(Theme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Onglets textuels à filet : plus légers qu'un sélecteur segmenté.
    private var pageTabs: some View {
        HStack(spacing: 26) {
            ForEach(DetailPage.allCases) { item in
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { page = item }
                } label: {
                    VStack(spacing: 8) {
                        Text(item.label)
                            .font(.subheadline.weight(page == item ? .semibold : .regular))
                            .foregroundStyle(page == item ? Color.primary : Theme.textSecondary)
                        ZStack {
                            Capsule().fill(Color.clear).frame(height: 2)
                            if page == item {
                                Capsule().fill(Color.primary).frame(height: 2)
                                    .matchedGeometryEffect(id: "tab", in: tabNamespace)
                            }
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 0.5) }
    }

    // MARK: - Carte

    private var mapHero: some View {
        TripMapView(model: model, selectedTime: selectedTime, onSelect: select, camera: $camera)
            .frame(height: 400)
            .overlay(alignment: .topTrailing) {
                Button { showFullMap = true } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(10)
                        .background(.regularMaterial, in: Circle())
                }
                .padding(.top, 110)
                .padding(.trailing, 16)
                .accessibilityLabel("Carte en plein écran")
            }
            .overlay(alignment: .bottomLeading) {
                selectionReadout
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.leading, 16)
                    .padding(.bottom, 44)
            }
    }

    @ViewBuilder
    private var selectionReadout: some View {
        if let time = selectedTime, let point = model.point(at: time) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Text(point.time.formatted(date: .omitted, time: .standard)).font(.subheadline.weight(.semibold)).monospacedDigit()
                    Text("\(Fmt.speed(point.speedKmh)) km/h").font(.subheadline).monospacedDigit()
                    if point.isEstimated { PillLabel(text: "Position estimée", icon: "questionmark.circle", color: Theme.warn) }
                    Spacer()
                }
                ForEach(model.events(near: time)) { mark in
                    Label("\(mark.event.type.label) · \(mark.event.type == .speedingPeak ? "\(Fmt.speed(mark.event.value)) km/h" : Fmt.g(mark.event.value)) · \(Fmt.speed(mark.speed)) km/h",
                          systemImage: mark.event.type.icon)
                        .font(.footnote).foregroundStyle(mark.event.severity == .high ? Theme.bad : Theme.warn)
                }
                if let speeding = model.speeding(at: time) {
                    Label("Au-dessus de la limitation détectée : \(Fmt.speed(speeding.maxKmh)) pour \(Fmt.speed(speeding.limitKmh)) km/h",
                          systemImage: "speedometer").font(.footnote).foregroundStyle(Theme.bad)
                }
            }
        } else {
            HStack(spacing: 12) {
                legendItem(.none, "Dans la limite")
                legendItem(.moderate, "Excès < 20 km/h")
                legendItem(.high, "Excès ≥ 20 km/h")
            }
        }
    }

    private func legendItem(_ level: ExcessLevel, _ text: String) -> some View {
        HStack(spacing: 5) {
            Capsule().fill(level.color).frame(width: 16, height: 5)
            Text(text).font(.caption).foregroundStyle(Theme.textSecondary).lineLimit(1).fixedSize()
        }
    }

    // MARK: - Possibles flashs radar

    private var radarCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Possibles flashs radar").font(.headline)
            ForEach(model.analysis.radarHits) { hit in
                Button { select(hit.date) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(Fmt.speed(hit.speedKmh)) km/h pour \(Fmt.speed(hit.limitKmh)) km/h")
                                .font(.subheadline.weight(.medium)).foregroundStyle(Theme.bad)
                            Text("\(Fmt.time(hit.date)) · +\(Fmt.speed(hit.excessKmh)) km/h")
                                .font(.caption).foregroundStyle(Theme.textSecondary)
                        }
                        Spacer()
                    }
                }
                .buttonStyle(.plain)
            }
            Text("Estimation d'après le GPS du téléphone et la liste officielle des radars fixes, marge technique comprise (5 km/h, ou 5 % au-delà de 100 km/h). Le sens contrôlé par le radar n'est pas connu : ce n'est pas une preuve de flash.")
                .font(.caption).foregroundStyle(Theme.textSecondary)
        }
        .card()
    }

    // MARK: - Graphique de vitesse et relecture

    private var speedCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("Vitesse").font(.headline)
                Spacer()
                Text("km/h").font(.caption).foregroundStyle(Theme.textSecondary)
            }
            Chart {
                ForEach(model.analysis.speeding) { event in
                    RectangleMark(xStart: .value("Début", event.start),
                                  xEnd: .value("Fin", max(event.end, event.start.addingTimeInterval(2))),
                                  yStart: .value("Min", 0),
                                  yEnd: .value("Max", max(trip.maxSpeed * 1.1, 10)))
                        .foregroundStyle(Theme.bad.opacity(0.14))
                }
                ForEach(model.samples) { sample in
                    AreaMark(x: .value("Heure", sample.date), y: .value("km/h", sample.speed))
                        .foregroundStyle(LinearGradient(colors: [Theme.accent.opacity(0.22), Theme.accent.opacity(0.0)],
                                                        startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Heure", sample.date), y: .value("km/h", sample.speed))
                        .foregroundStyle(Theme.accent)
                        .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.monotone)
                }
                ForEach(model.eventMarks) { mark in
                    PointMark(x: .value("Heure", mark.event.timestamp), y: .value("km/h", mark.speed))
                        .foregroundStyle(Theme.bad)
                        .symbolSize(50)
                }
                if let time = selectedTime {
                    RuleMark(x: .value("Sélection", time))
                        .foregroundStyle(Theme.textSecondary.opacity(0.6))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                }
            }
            .chartXSelection(value: $chartSelection)
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine().foregroundStyle(Theme.hairline)
                    AxisValueLabel().font(.caption2).foregroundStyle(Theme.textSecondary)
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisValueLabel(format: .dateTime.hour().minute()).font(.caption2).foregroundStyle(Theme.textSecondary)
                }
            }
            .frame(height: 170)

            HStack(spacing: 14) {
                Button { replay.toggle() } label: {
                    Image(systemName: replay.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.onAccent)
                        .frame(width: 38, height: 38)
                        .background(Theme.accent, in: Circle())
                }
                .accessibilityLabel(replay.isPlaying ? "Pause" : "Lecture")

                Slider(value: Binding(get: { replay.fraction }, set: { replay.seek(fraction: $0) }))
                    .tint(Theme.accent)

                Button { replay.cycleSpeed() } label: {
                    Text("\(Int(replay.multiplier))×")
                        .font(.footnote.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(Theme.textSecondary)
                        .frame(minWidth: 30)
                }
                .accessibilityLabel("Vitesse de lecture")
            }
            .buttonStyle(.plain)
        }
        .card()
    }

    // MARK: - Statistiques essentielles

    private var keyFigures: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .top, spacing: 0) {
                bigFigure("Distance", Fmt.distance(trip.distance), "km")
                bigFigure("Durée", Fmt.duration(trip.duration), "")
                bigFigure("Moyenne", Fmt.speed(trip.averageOverallSpeed), "km/h")
            }

            Rectangle().fill(Theme.hairline).frame(height: 0.5)

            HStack(alignment: .top, spacing: 0) {
                smallFigure("Pointe", "\(Fmt.speed(trip.maxSpeed)) km/h")
                smallFigure("Hors arrêts", "\(Fmt.speed(trip.averageMovingSpeed)) km/h")
                smallFigure("Arrêts", "\(trip.stopCount)")
            }

            if let share = trip.excessShare {
                HStack {
                    Text("Excès de vitesse").font(.subheadline).foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Text("\(Int((share * 100).rounded())) % du temps")
                        .font(.subheadline.weight(.medium)).monospacedDigit()
                        .foregroundStyle(share >= 0.5 ? Theme.bad : (share > 0 ? Theme.warn : Theme.good))
                }
            }
            if trip.nightSeconds > 60 {
                HStack {
                    Text("Conduite de nuit").font(.subheadline).foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Text("\(Fmt.km(trip.nightMeters)) · \(Fmt.duration(trip.nightSeconds))")
                        .font(.subheadline.weight(.medium)).monospacedDigit()
                }
            }
            if trip.estimatedMeters > 50 {
                Text("Dont \(Fmt.number(trip.estimatedMeters / 1000, 1)) km estimés : le signal GPS a été perdu (tunnel, parking couvert). Cette portion n'est pas une mesure.")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private func bigFigure(_ title: String, _ value: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Eyebrow(title)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 32, weight: .light))
                    .tracking(-0.8)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if !unit.isEmpty {
                    Text(unit).font(.footnote).foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func smallFigure(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(Theme.textSecondary)
            Text(value).font(.body.weight(.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var habitNote: some View {
        HStack(spacing: 10) {
            Image(systemName: "clock.arrow.circlepath").foregroundStyle(Theme.accent)
            Text(trip.habitNote).font(.subheadline)
            Spacer(minLength: 0)
        }
        .card()
    }

    // MARK: - Conducteur, véhicule, lieux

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
            Text(driverCaption).font(.footnote).foregroundStyle(Theme.textSecondary)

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

    private var placesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            placeRow(title: "Départ", name: trip.startPlaceName, icon: "flag.fill") { choice in
                trip.startPlaceID = choice?.id; trip.startPlaceName = choice?.name ?? ""
            }
            Divider()
            placeRow(title: "Arrivée", name: trip.endPlaceName, icon: "flag.checkered") { choice in
                trip.endPlaceID = choice?.id; trip.endPlaceName = choice?.name ?? ""
            }
        }
        .card()
    }

    private func placeRow(title: String, name: String, icon: String, apply: @escaping (SavedPlace?) -> Void) -> some View {
        HStack {
            Label(title, systemImage: icon).font(.subheadline)
            Spacer()
            Menu {
                Button("Aucun lieu") { update(apply, nil) }
                ForEach(places) { place in
                    Button { update(apply, place) } label: { Label(place.name, systemImage: place.icon) }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(name.isEmpty ? "Non classé" : name)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(name.isEmpty ? Theme.textSecondary : Theme.accent)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2).foregroundStyle(Theme.textSecondary)
                }
            }
        }
    }

    /// Correction manuelle du classement des lieux uniquement (pas des données du trajet).
    private func update(_ apply: (SavedPlace?) -> Void, _ place: SavedPlace?) {
        apply(place)
        trip.isPlaceUserSet = true
        if !trip.startPlaceName.isEmpty, !trip.endPlaceName.isEmpty {
            trip.name = trip.startPlaceName == trip.endPlaceName
                ? "Trajet autour de \(trip.startPlaceName)" : "\(trip.startPlaceName) → \(trip.endPlaceName)"
        }
        trip.isSynced = false
        try? context.save()
    }

    // MARK: - Aller-retour et comparaison

    private func roundTripCard(_ other: Trip) -> some View {
        let distance = trip.distance + other.distance
        let duration = trip.duration + other.duration
        let cost = [trip, other].compactMap { vehicleModel?.estimate(for: $0)?.cost }
        return VStack(alignment: .leading, spacing: 10) {
            Label("Aller-retour", systemImage: "arrow.left.arrow.right").font(.headline)
            HStack(spacing: 10) {
                roundFigure("Distance totale", "\(Fmt.km(distance))")
                roundFigure("Durée totale", Fmt.duration(duration))
                if cost.count == 2 { roundFigure("Coût estimé", "\(Fmt.number(cost.reduce(0, +), 2)) €") }
            }
            NavigationLink(value: other) {
                HStack {
                    Text("Trajet associé : \(other.displayName)").font(.footnote)
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote)
                }
                .foregroundStyle(Theme.accent)
            }
        }
        .card()
    }

    private func roundFigure(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(Theme.textSecondary)
            Text(value).font(.system(.subheadline).weight(.semibold)).minimumScaleFactor(0.7).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var comparisonSection: some View {
        AnalysisSection(startExpanded: true, title: "Comparaison · \(similar.count) trajet\(similar.count > 1 ? "s" : "") similaire\(similar.count > 1 ? "s" : "")",
                        icon: "arrow.triangle.branch") {
            if let me = trip.routeSummary {
                let n = Double(similar.count)
                VStack(spacing: 8) {
                    comparisonRow("Distance", "\(Fmt.km(me.distance))", "\(Fmt.km(similar.map(\.distance).reduce(0, +) / n))")
                    comparisonRow("Durée", Fmt.duration(me.duration), Fmt.duration(similar.map(\.duration).reduce(0, +) / n))
                    comparisonRow("Moy. en mouvement", "\(Fmt.speed(me.averageMovingKmh)) km/h", "\(Fmt.speed(similar.map(\.averageMovingKmh).reduce(0, +) / n)) km/h")
                    comparisonRow("Vitesse max", "\(Fmt.speed(me.maxKmh)) km/h", "\(Fmt.speed(similar.map(\.maxKmh).reduce(0, +) / n)) km/h")
                    comparisonRow("Arrêts", "\(me.stopCount)", Fmt.number(similar.map { Double($0.stopCount) }.reduce(0, +) / n, 1))
                    comparisonRow("Temps à l'arrêt", Fmt.duration(me.stoppedSeconds), Fmt.duration(similar.map(\.stoppedSeconds).reduce(0, +) / n))
                    comparisonRow("Dépassements détectés", "\(me.speedingCount)", Fmt.number(similar.map { Double($0.speedingCount) }.reduce(0, +) / n, 1))
                }
                HStack {
                    Spacer()
                    Text("Ce trajet").font(.caption.weight(.semibold)).frame(width: 90, alignment: .trailing)
                    Text("Moyenne").font(.caption.weight(.semibold)).frame(width: 90, alignment: .trailing)
                }
                .foregroundStyle(Theme.textSecondary)
                .padding(.top, -4)
            }
        }
    }

    private func comparisonRow(_ title: String, _ mine: String, _ average: String) -> some View {
        HStack {
            Text(title).font(.subheadline)
            Spacer()
            Text(mine).font(.subheadline.weight(.semibold)).monospacedDigit().frame(width: 90, alignment: .trailing)
            Text(average).font(.subheadline).foregroundStyle(Theme.textSecondary).monospacedDigit().frame(width: 90, alignment: .trailing)
        }
    }

    // MARK: - Analyses secondaires

    @ViewBuilder
    private var analysisSections: some View {
        stopsSection
        speedDistributionSection
        limitsSection
        if !model.eventMarks.isEmpty { eventsSection }
        if let estimate = vehicleModel?.estimate(for: trip) { fuelSection(estimate) }
        qualitySection
        if let parking = model.analysis.parking { parkingSection(parking) }
    }

    private var stopsSection: some View {
        AnalysisSection(startExpanded: true, title: "Arrêts · \(model.analysis.stops.count)", icon: "octagon.fill") {
            if model.analysis.stops.isEmpty {
                Text("Aucun arrêt détecté.").font(.footnote).foregroundStyle(Theme.textSecondary)
            }
            ForEach(model.analysis.stops) { stop in
                Button { select(stop.start) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(stop.kind.label).font(.subheadline.weight(.medium))
                            Text("\(Fmt.time(stop.start)) – \(Fmt.time(stop.end))").font(.caption).foregroundStyle(Theme.textSecondary)
                        }
                        Spacer()
                        Text(Fmt.duration(stop.duration)).font(.subheadline).monospacedDigit()
                    }
                }
                .buttonStyle(.plain)
            }
            let stopped = model.analysis.stops.filter { $0.kind != .parking }.reduce(0) { $0 + $1.duration }
            Text("Temps total à l'arrêt en cours de route : \(Fmt.duration(stopped)).")
                .font(.caption).foregroundStyle(Theme.textSecondary)
        }
    }

    private var speedDistributionSection: some View {
        AnalysisSection(startExpanded: true, title: "Vitesses", icon: "speedometer") {
            let seconds = model.analysis.speedBandSeconds
            let total = max(seconds.reduce(0, +), 1)
            ForEach(Array(seconds.enumerated()), id: \.offset) { index, value in
                HStack(spacing: 10) {
                    Text(TripAnalysis.speedBandLabels[index] + " km/h").font(.caption).frame(width: 84, alignment: .leading)
                    GeometryReader { geo in
                        Capsule().fill(Theme.cardStrong)
                            .overlay(alignment: .leading) {
                                Capsule().fill(Theme.accent).frame(width: max(2, geo.size.width * value / total))
                            }
                    }
                    .frame(height: 8)
                    Text(Fmt.duration(value)).font(.caption).monospacedDigit().frame(width: 60, alignment: .trailing)
                }
            }
            if !model.analysis.roads.isEmpty {
                Divider().padding(.vertical, 4)
                Text("Par type de route").font(.subheadline.weight(.semibold))
                ForEach(model.analysis.roads) { road in
                    HStack {
                        Text(road.roadClass).font(.subheadline)
                        Spacer()
                        Text("\(Fmt.km(road.meters)) · \(Fmt.duration(road.seconds)) · \(Fmt.speed(road.averageKmh)) km/h")
                            .font(.caption).foregroundStyle(Theme.textSecondary).monospacedDigit()
                    }
                }
            }
        }
    }

    private var limitsSection: some View {
        AnalysisSection(startExpanded: true, title: "Limitations de vitesse", icon: "exclamationmark.triangle.fill") {
            if !AppSettings.roadAnalysis {
                Text("Analyse désactivée dans les réglages.").font(.footnote).foregroundStyle(Theme.textSecondary)
            } else if !model.analysis.limitsChecked {
                if analyzingRoads {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Consultation d'OpenStreetMap en cours… (peut prendre jusqu'à une minute)")
                            .font(.footnote).foregroundStyle(Theme.textSecondary)
                    }
                } else {
                    Text("Analyse en attente. Elle demande une connexion et dépend de serveurs publics parfois indisponibles ; elle est relancée automatiquement.")
                        .font(.footnote).foregroundStyle(Theme.textSecondary)
                    if let note = model.analysis.limitsNote {
                        Text(note).font(.caption).foregroundStyle(Theme.warn)
                    }
                    Button("Réessayer maintenant") {
                        trip.roadAnalysisAttempts = 0
                        Task {
                            analyzingRoads = true
                            await RoadAnalysisService.analyze(trip, context: context)
                            model.rebuild()
                            analyzingRoads = false
                        }
                    }
                    .font(.footnote.weight(.semibold))
                }
            } else {
                if model.analysis.speeding.isEmpty {
                    Text("Aucun dépassement détecté sur les routes dont la limitation est connue.")
                        .font(.footnote).foregroundStyle(Theme.textSecondary)
                }
                ForEach(model.analysis.speeding) { event in
                    Button { select(event.start) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(Fmt.speed(event.maxKmh)) km/h pour \(Fmt.speed(event.limitKmh)) km/h")
                                    .font(.subheadline.weight(.medium)).foregroundStyle(Theme.bad)
                                Text("\(Fmt.time(event.start)) · +\(Fmt.speed(event.excessKmh)) km/h\(event.roadName.map { " · \($0)" } ?? "")")
                                    .font(.caption).foregroundStyle(Theme.textSecondary)
                            }
                            Spacer()
                            Text(Fmt.duration(event.duration)).font(.subheadline).monospacedDigit()
                        }
                    }
                    .buttonStyle(.plain)
                }
                if let note = model.analysis.limitsNote {
                    Text(note).font(.caption).foregroundStyle(Theme.warn)
                }
                Text("Indications fournies à titre informatif d'après OpenStreetMap (limitations connues, tolérance de mesure incluse). Elles n'ont aucune valeur juridique.")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private var eventsSection: some View {
        AnalysisSection(startExpanded: true, title: "Accélérations et freinages · \(model.eventMarks.count)", icon: "bolt.fill") {
            ForEach(model.eventMarks) { mark in
                Button { select(mark.event.timestamp) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: mark.event.type.icon)
                            .foregroundStyle(mark.event.severity == .high ? Theme.bad : Theme.warn).frame(width: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mark.event.type.label).font(.subheadline.weight(.medium))
                            Text("\(Fmt.time(mark.event.timestamp)) · \(Fmt.speed(mark.speed)) km/h · \(mark.event.severity.label)")
                                .font(.caption).foregroundStyle(Theme.textSecondary)
                        }
                        Spacer()
                        Text(mark.event.type == .speedingPeak ? "\(Fmt.speed(mark.event.value)) km/h" : Fmt.g(mark.event.value))
                            .font(.subheadline).monospacedDigit()
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func fuelSection(_ estimate: FuelTripEstimate) -> some View {
        AnalysisSection(title: "Carburant (estimation)", icon: "fuelpump.fill") {
            HStack(spacing: 10) {
                roundFigure("Consommé", "\(Fmt.number(estimate.liters, 2)) \(trip.vehicle?.fuelType.quantityUnit ?? "L")")
                roundFigure("Coût estimé", "\(Fmt.number(estimate.cost, 2)) €")
                roundFigure("Au km", "\(Fmt.number(estimate.costPerKm, 2)) €")
            }
            Text("Estimation : consommation moyenne du véhicule × distance, au prix moyen des derniers pleins. Ce n'est pas une dépense enregistrée.")
                .font(.caption).foregroundStyle(Theme.textSecondary)
        }
    }

    private var qualitySection: some View {
        AnalysisSection(title: "Qualité du GPS", icon: "location.fill") {
            let a = model.analysis
            HStack(spacing: 10) {
                roundFigure("Positions précises", "\(Int((a.gpsGoodFraction * 100).rounded())) %")
                roundFigure("Précision moyenne", "±\(Int(a.meanAccuracyMeters.rounded())) m")
                roundFigure("Pertes de signal", "\(a.gaps.count)")
            }
            ForEach(a.gaps) { gap in
                Button { select(gap.start) } label: {
                    HStack {
                        Text("Signal perdu à \(Fmt.time(gap.start))").font(.subheadline)
                        Spacer()
                        Text(gap.isPlausible ? "\(Fmt.duration(gap.duration)) · ≈ \(Fmt.number(gap.estimatedMeters / 1000, 2)) km estimés"
                                             : "\(Fmt.duration(gap.duration)) · non reconstitué")
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                }
                .buttonStyle(.plain)
            }
            Text("Les portions sans signal sont tracées en pointillés : une estimation en ligne droite, jamais une trace exacte.")
                .font(.caption).foregroundStyle(Theme.textSecondary)
        }
    }

    private func parkingSection(_ parking: ParkingRecord) -> some View {
        AnalysisSection(title: "Stationnement", icon: "parkingsign") {
            HStack(spacing: 10) {
                roundFigure("Heure", Fmt.time(parking.date))
                roundFigure("Précision estimée", "±\(Int(parking.accuracyMeters.rounded())) m")
                roundFigure("Confiance", parking.confidenceLabel)
            }
            Button {
                let url = URL(string: "http://maps.apple.com/?ll=\(parking.latitude),\(parking.longitude)&q=Mon%20v%C3%A9hicule")!
                UIApplication.shared.open(url)
            } label: {
                Label("Ouvrir dans Plans", systemImage: "map.fill").font(.footnote.weight(.semibold))
            }
            Text("Position moyenne de \(parking.fixCount) relevés GPS stables, valeurs aberrantes écartées. La précision d'un iPhone reste de l'ordre de quelques mètres.")
                .font(.caption).foregroundStyle(Theme.textSecondary)
        }
    }

    // MARK: - Actions

    private var actionsCard: some View {
        VStack(spacing: 0) {
            if let next = mergeCandidate {
                let gap = Int(next.startDate.timeIntervalSince(trip.endDate ?? next.startDate) / 60)
                actionRow("Fusionner avec le trajet suivant", detail: "\(gap) min plus tard", icon: "arrow.triangle.merge") {
                    TripActions.merge(trip, with: next, context: context)
                    model.rebuild()
                }
                Rectangle().fill(Theme.hairline).frame(height: 0.5)
            }

            Menu {
                Button("Rapport PDF") { exportPDF() }
                Button("Données CSV") { export { try ExportService.csv(for: trip) } }
                Button("Parcours GPX") { export { try ExportService.gpx(for: trip) } }
                Button("Données JSON") { export { try ExportService.json(for: trip) } }
            } label: {
                actionLabel("Exporter", detail: nil, icon: "square.and.arrow.up", color: Theme.accent)
            }

            Rectangle().fill(Theme.hairline).frame(height: 0.5)
            actionRow("Supprimer le trajet", detail: nil, icon: "trash", color: Theme.bad) { confirmDelete = true }
        }
        .cardFlush()
    }

    private func actionRow(_ title: String, detail: String?, icon: String, color: Color = Theme.accent,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) { actionLabel(title, detail: detail, icon: icon, color: color) }
            .buttonStyle(.plain)
    }

    private func actionLabel(_ title: String, detail: String?, icon: String, color: Color) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 15, weight: .medium)).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body)
                if let detail { Text(detail).font(.caption).foregroundStyle(Theme.textSecondary) }
            }
            Spacer()
        }
        .foregroundStyle(color)
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .contentShape(Rectangle())
    }

    private func export(_ make: () throws -> URL) {
        do { shareItem = ShareItem(url: try make()) } catch { exportError = error.localizedDescription }
    }

    private func exportPDF() {
        export {
            try ExportService.pdf(for: trip, fuelEstimate: vehicleModel?.estimate(for: trip))
        }
    }
}

/// Section d'analyse repliable : les rubriques principales sont ouvertes, les secondaires se déplient d'un toucher.
struct AnalysisSection<Content: View>: View {
    let title: String
    let icon: String
    let content: () -> Content
    @State private var expanded: Bool

    init(startExpanded: Bool = false, title: String, icon: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.icon = icon
        self.content = content
        _expanded = State(initialValue: startExpanded)
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 10) { content() }
                .padding(.top, 10)
        } label: {
            Text(title).font(.headline).foregroundStyle(.primary)
        }
        .tint(Theme.textSecondary)
        .card()
    }
}

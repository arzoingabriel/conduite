import SwiftUI
import MapKit

/// Carte d'un trajet : tracé coloré par vitesse, pertes de signal en pointillés, arrêts, dépassements,
/// événements, stationnement, et marqueur de la position sélectionnée (graphique, carte ou relecture).
struct TripMapView: View {
    let model: TripDetailViewModel
    let selectedTime: Date?
    let onSelect: (Date) -> Void
    @Binding var camera: MapCameraPosition

    var body: some View {
        MapReader { proxy in
            Map(position: $camera) {
                ForEach(model.segments) { segment in
                    MapPolyline(coordinates: segment.coordinates)
                        .stroke(segment.band.color, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                }
                ForEach(model.gapSegments) { gap in
                    MapPolyline(coordinates: [gap.from, gap.to])
                        .stroke(Theme.textSecondary, style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: [6, 6]))
                }
                if let start = model.startCoordinate {
                    Marker("Départ", systemImage: "flag.fill", coordinate: start).tint(Theme.good)
                }
                if let end = model.endCoordinate {
                    Marker("Arrivée", systemImage: "flag.checkered", coordinate: end).tint(Theme.accent)
                }
                if let parking = model.parkingCoordinate {
                    Marker("Stationnement", systemImage: "parkingsign", coordinate: parking).tint(Theme.accent)
                }
                ForEach(model.stopMarks) { stop in
                    Annotation("", coordinate: stop.coordinate) {
                        Image(systemName: "octagon.fill").font(.caption2).foregroundStyle(Theme.textSecondary)
                            .padding(3).background(.white.opacity(0.85), in: Circle())
                    }
                }
                ForEach(model.speedingMarks) { mark in
                    Annotation("", coordinate: mark.coordinate) {
                        Image(systemName: "speedometer").font(.caption2.weight(.bold)).foregroundStyle(.white)
                            .padding(5).background(Theme.bad, in: Circle())
                    }
                }
                ForEach(model.eventMarks) { mark in
                    Annotation(mark.event.type.shortLabel, coordinate: mark.coordinate) {
                        Button { onSelect(mark.event.timestamp) } label: {
                            Image(systemName: mark.event.type.icon)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(7)
                                .background(mark.event.severity == .high ? Theme.bad : Theme.warn, in: Circle())
                                .overlay(Circle().stroke(.white, lineWidth: 2))
                        }
                    }
                }
                if let time = selectedTime, let point = model.point(at: time) {
                    Annotation("", coordinate: point.coordinate) {
                        Circle().fill(Theme.accent).frame(width: 18, height: 18)
                            .overlay(Circle().stroke(.white, style: StrokeStyle(lineWidth: 3, dash: point.isEstimated ? [3, 3] : [])))
                    }
                }
            }
            .mapStyle(.standard(elevation: .flat))
            .onTapGesture { location in
                if let coordinate = proxy.convert(location, from: .local), let time = model.nearestTime(to: coordinate) {
                    onSelect(time)
                }
            }
        }
    }
}

/// Carte en plein écran, avec la vitesse et l'heure du point touché.
struct FullScreenMapView: View {
    let model: TripDetailViewModel
    @Binding var selectedTime: Date?
    let onSelect: (Date) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var camera: MapCameraPosition

    init(model: TripDetailViewModel, selectedTime: Binding<Date?>, onSelect: @escaping (Date) -> Void) {
        self.model = model
        _selectedTime = selectedTime
        self.onSelect = onSelect
        if let rect = model.mapRect {
            _camera = State(initialValue: MapCameraPosition.rect(rect))
        } else {
            _camera = State(initialValue: MapCameraPosition.automatic)
        }
    }

    var body: some View {
        NavigationStack {
            TripMapView(model: model, selectedTime: selectedTime, onSelect: onSelect, camera: $camera)
                .ignoresSafeArea(edges: .bottom)
                .overlay(alignment: .bottom) {
                    if let time = selectedTime, let point = model.point(at: time) {
                        HStack(spacing: 12) {
                            Text(point.time.formatted(date: .omitted, time: .standard)).monospacedDigit()
                            Text("\(Fmt.speed(point.speedKmh)) km/h").monospacedDigit()
                            if point.isEstimated { Text("estimée").foregroundStyle(Theme.warn) }
                        }
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 24)
                    }
                }
                .navigationTitle(model.trip.displayName)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Fermer") { dismiss() } }
                }
        }
    }
}

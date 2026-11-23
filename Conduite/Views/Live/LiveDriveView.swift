import SwiftUI
import SwiftData

/// Onglet 1 : tableau de bord du véhicule à l'arrêt, écran de conduite pendant un trajet.
struct LiveDriveView: View {
    @Environment(TelemetryManager.self) private var telemetry
    @AppStorage(SettingsKey.speedLimit) private var speedLimit = 130.0
    @AppStorage(SettingsKey.excludeStops) private var excludeStops = true

    @State private var confirmFinish = false

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                if telemetry.state.isActive {
                    activeView
                } else {
                    HomeDashboardView()
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Trip.self) { TripDetailView(trip: $0) }
            .navigationDestination(for: Vehicle.self) { VehicleDetailView(vehicle: $0) }
        }
    }

    // MARK: - Actif

    private var activeView: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            VStack(spacing: 16) {
                alertBanner
                    .frame(height: 56)

                SpeedGauge(speed: telemetry.currentSpeedKmh,
                           limit: speedLimit,
                           paused: telemetry.state == .paused,
                           stopped: telemetry.isStopped)
                    .frame(maxWidth: 320)
                    .padding(.top, 4)

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    StatCard(title: "Moyenne",
                             value: Fmt.speed(telemetry.averageSpeedKmh(excludeStops: excludeStops, at: timeline.date)),
                             unit: "km/h", icon: "gauge.medium")
                    StatCard(title: "Pointe", value: Fmt.speed(telemetry.maxSpeedKmh),
                             unit: "km/h", icon: "bolt.fill", tint: Theme.warn)
                    StatCard(title: "Distance", value: Fmt.distance(telemetry.distanceMeters),
                             unit: "km", icon: "road.lanes")
                    StatCard(title: "Durée", value: Fmt.clock(telemetry.elapsed(at: timeline.date)),
                             icon: "timer")
                }

                Spacer(minLength: 0)
                controls
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }

    @ViewBuilder
    private var alertBanner: some View {
        if let alert = telemetry.lastAlert {
            let color = alert.severity == .high ? Theme.bad : Theme.warn
            HStack(spacing: 12) {
                Image(systemName: alert.type.icon).font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(alert.type.label).font(.subheadline.weight(.semibold))
                    Text(alert.type == .speedingPeak ? "\(Fmt.speed(alert.value)) km/h" : Fmt.g(alert.value))
                        .font(.caption)
                }
                Spacer()
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(maxHeight: .infinity)
            .background(color, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .transition(.move(edge: .top).combined(with: .opacity))
        } else {
            HStack(spacing: 8) {
                Circle().fill(telemetry.state == .paused ? Theme.warn : Theme.good).frame(width: 8, height: 8)
                Text(statusText).font(.footnote.weight(.medium)).foregroundStyle(Theme.textSecondary)
                Spacer()
                if telemetry.eventCount > 0 {
                    PillLabel(text: "\(telemetry.eventCount) événement\(telemetry.eventCount > 1 ? "s" : "")",
                              icon: "exclamationmark.triangle.fill", color: Theme.warn)
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private var statusText: String {
        if telemetry.state == .paused { return "Trajet en pause" }
        if telemetry.isStopped { return "À l'arrêt" }
        return "Enregistrement en cours"
    }

    private var controls: some View {
        HStack(spacing: 12) {
            if telemetry.state == .paused {
                Button { telemetry.resume() } label: {
                    Label("Reprendre", systemImage: "play.fill")
                }
                .buttonStyle(PrimaryButtonStyle())
            } else {
                Button { telemetry.pause() } label: {
                    Label("Pause", systemImage: "pause.fill")
                }
                .buttonStyle(SecondaryButtonStyle())
            }

            Button { confirmFinish = true } label: {
                Label("Terminer", systemImage: "stop.fill")
            }
            .buttonStyle(PrimaryButtonStyle(color: Theme.bad))
            .confirmationDialog("Terminer le trajet ?", isPresented: $confirmFinish, titleVisibility: .visible) {
                Button("Terminer et enregistrer", role: .destructive) { telemetry.finishTrip() }
                Button("Abandonner sans enregistrer", role: .destructive) { telemetry.discardCurrentTrip() }
                Button("Continuer", role: .cancel) {}
            }
        }
    }
}

/// Compteur de vitesse géant avec jauge circulaire dynamique.
struct SpeedGauge: View {
    let speed: Double
    let limit: Double
    let paused: Bool
    let stopped: Bool

    private var maxValue: Double { max(160, limit + 30) }
    private var progress: Double { min(max(speed / maxValue, 0), 1) }
    private var color: Color { paused ? Theme.textSecondary : Theme.speedColor(speed, limit: limit) }

    var body: some View {
        ZStack {
            Circle()
                .trim(from: 0, to: 0.75)
                .stroke(Theme.cardStrong, style: StrokeStyle(lineWidth: 18, lineCap: .round))
                .rotationEffect(.degrees(135))
            Circle()
                .trim(from: 0, to: 0.75 * progress)
                .stroke(color, style: StrokeStyle(lineWidth: 18, lineCap: .round))
                .rotationEffect(.degrees(135))
                .animation(.easeOut(duration: 0.4), value: progress)

            VStack(spacing: 0) {
                Text("\(Int(speed.rounded()))")
                    .font(.system(size: 96, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.5)
                    .contentTransition(.numericText())
                Text("km/h")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(Theme.textSecondary)
                if paused {
                    PillLabel(text: "Pause", icon: "pause.fill", color: Theme.warn).padding(.top, 6)
                } else if stopped {
                    PillLabel(text: "À l'arrêt", icon: "parkingsign", color: Theme.textSecondary).padding(.top, 6)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Vitesse \(Int(speed.rounded())) kilomètres par heure")
    }
}

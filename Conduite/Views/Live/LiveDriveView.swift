import SwiftUI
import SwiftData

/// Onglet Accueil : tableau de bord du véhicule à l'arrêt, écran de conduite plein écran pendant un trajet.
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
            .toolbar(telemetry.state.isActive ? .hidden : .visible, for: .tabBar)
            .animation(.easeInOut(duration: 0.25), value: telemetry.state.isActive)
            .navigationDestination(for: Trip.self) { TripDetailView(trip: $0) }
            .navigationDestination(for: Vehicle.self) { VehicleDetailView(vehicle: $0) }
        }
    }

    // MARK: - Actif

    private var activeView: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            LiveHUD(speed: telemetry.currentSpeedKmh,
                    limit: speedLimit,
                    paused: telemetry.state == .paused,
                    stopped: telemetry.isStopped,
                    average: telemetry.averageSpeedKmh(excludeStops: excludeStops, at: timeline.date),
                    maxSpeed: telemetry.maxSpeedKmh,
                    distanceMeters: telemetry.distanceMeters,
                    elapsed: telemetry.elapsed(at: timeline.date),
                    eventCount: telemetry.eventCount,
                    alert: telemetry.lastAlert.map {
                        LiveHUD.Alert(title: $0.type.label,
                                      detail: $0.type == .speedingPeak ? "\(Fmt.speed($0.value)) km/h" : Fmt.g($0.value),
                                      icon: $0.type.icon,
                                      isHigh: $0.severity == .high)
                    },
                    onPause: { telemetry.pause() },
                    onResume: { telemetry.resume() },
                    onFinish: { confirmFinish = true })
        }
        .confirmationDialog("Terminer le trajet ?", isPresented: $confirmFinish, titleVisibility: .visible) {
            Button("Terminer et enregistrer", role: .destructive) { telemetry.finishTrip() }
            Button("Abandonner sans enregistrer", role: .destructive) { telemetry.discardCurrentTrip() }
            Button("Continuer", role: .cancel) {}
        }
    }
}

/// Palette fixe du tableau de bord de conduite : toujours sombre, lisible de jour comme de nuit, sans reflets.
private enum HUD {
    static let background = Color(red: 0.027, green: 0.027, blue: 0.031)
    static let panel = Color.white.opacity(0.06)
    static let hairline = Color.white.opacity(0.10)
    static let secondary = Color.white.opacity(0.55)
    static let good = Color(red: 0.36, green: 0.83, blue: 0.60)
    static let warn = Color(red: 0.95, green: 0.70, blue: 0.30)
    static let bad = Color(red: 0.94, green: 0.47, blue: 0.47)
}

/// Écran de conduite : vitesse en grand, quatre chiffres clés, deux gestes. Rien d'autre.
struct LiveHUD: View {
    struct Alert {
        let title: String
        let detail: String
        let icon: String
        let isHigh: Bool
    }

    let speed: Double
    let limit: Double
    let paused: Bool
    let stopped: Bool
    let average: Double
    let maxSpeed: Double
    let distanceMeters: Double
    let elapsed: TimeInterval
    let eventCount: Int
    let alert: Alert?
    let onPause: () -> Void
    let onResume: () -> Void
    let onFinish: () -> Void

    private var statusText: String {
        if paused { return "En pause" }
        if stopped { return "À l'arrêt" }
        return "Enregistrement"
    }

    var body: some View {
        ZStack {
            HUD.background.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                    .padding(.top, 8)
                    .frame(height: 64)

                Spacer(minLength: 0)
                SpeedGauge(speed: speed, limit: limit, paused: paused)
                    .frame(maxWidth: 330)
                Spacer(minLength: 0)

                figures
                    .padding(.bottom, 20)
                controls
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
        }
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private var topBar: some View {
        if let alert {
            HStack(spacing: 12) {
                Image(systemName: alert.icon).font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(alert.title).font(.subheadline.weight(.semibold))
                    Text(alert.detail).font(.caption).opacity(0.85)
                }
                Spacer()
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(maxHeight: .infinity)
            .background(alert.isHigh ? HUD.bad.opacity(0.9) : HUD.warn.opacity(0.9), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .transition(.move(edge: .top).combined(with: .opacity))
        } else {
            HStack(spacing: 8) {
                Circle().fill(paused ? HUD.warn : (stopped ? HUD.secondary : HUD.good)).frame(width: 7, height: 7)
                Text(statusText).font(.footnote.weight(.medium)).foregroundStyle(HUD.secondary)
                Spacer()
                if eventCount > 0 {
                    Text("\(eventCount) événement\(eventCount > 1 ? "s" : "")")
                        .font(.footnote.weight(.medium)).foregroundStyle(HUD.warn)
                }
            }
        }
    }

    private var figures: some View {
        HStack(spacing: 0) {
            figure("Distance", Fmt.distance(distanceMeters), "km")
            divider
            figure("Durée", Fmt.clock(elapsed), "")
            divider
            figure("Moyenne", Fmt.speed(average), "km/h")
            divider
            figure("Pointe", Fmt.speed(maxSpeed), "km/h")
        }
        .padding(.vertical, 16)
        .background(HUD.panel, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }

    private var divider: some View {
        Rectangle().fill(HUD.hairline).frame(width: 0.5, height: 32)
    }

    private func figure(_ title: String, _ value: String, _ unit: String) -> some View {
        VStack(spacing: 5) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold)).tracking(0.8)
                .foregroundStyle(HUD.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: 20, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                if !unit.isEmpty {
                    Text(unit).font(.system(size: 11)).foregroundStyle(HUD.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Button(action: paused ? onResume : onPause) {
                Label(paused ? "Reprendre" : "Pause", systemImage: paused ? "play.fill" : "pause.fill")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            Button(action: onFinish) {
                Label("Terminer", systemImage: "stop.fill")
                    .font(.headline)
                    .foregroundStyle(HUD.background)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
        .buttonStyle(.plain)
    }
}

/// Compteur de vitesse : arc fin, chiffre géant et léger, couleur selon la limite d'alerte réglée.
struct SpeedGauge: View {
    let speed: Double
    let limit: Double
    let paused: Bool

    private var maxValue: Double { max(160, limit + 30) }
    private var progress: Double { min(max(speed / maxValue, 0), 1) }
    private var color: Color {
        if paused { return HUD.secondary }
        if speed >= limit { return HUD.bad }
        if speed >= limit * 0.75 { return HUD.warn }
        return HUD.good
    }

    var body: some View {
        ZStack {
            Circle()
                .trim(from: 0, to: 0.75)
                .stroke(Color.white.opacity(0.10), style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(135))
            Circle()
                .trim(from: 0, to: 0.75 * progress)
                .stroke(color, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(135))
                .animation(.easeOut(duration: 0.4), value: progress)

            VStack(spacing: 2) {
                Text("\(Int(speed.rounded()))")
                    .font(.system(size: 112, weight: .light))
                    .tracking(-4)
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.5)
                    .contentTransition(.numericText())
                Text("km/h")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(HUD.secondary)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Vitesse \(Int(speed.rounded())) kilomètres par heure")
    }
}

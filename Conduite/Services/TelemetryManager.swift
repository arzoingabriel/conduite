import Foundation
import CoreLocation
import CoreMotion
import SwiftData
import UIKit
import Observation

enum TripState: Equatable {
    /// Rien ne se passe : on attend (position significative + sortie de zone).
    case idle
    /// Réveillé par iOS : on vérifie très brièvement si on roule.
    case probing
    case recording
    case paused

    var isActive: Bool { self == .recording || self == .paused }
}

struct DrivingAlert: Identifiable, Equatable {
    let id = UUID()
    let type: EventType
    let severity: EventSeverity
    let value: Double
    let date: Date
}

/// Cœur de l'app : GPS, détection automatique des trajets, capteurs de mouvement, événements dangereux.
@Observable
final class TelemetryManager: NSObject, CLLocationManagerDelegate {
    static let shared = TelemetryManager()

    // MARK: - État observable par l'interface

    private(set) var state: TripState = .idle
    private(set) var currentSpeedKmh: Double = 0
    private(set) var maxSpeedKmh: Double = 0
    private(set) var distanceMeters: Double = 0
    private(set) var movingTime: TimeInterval = 0
    private(set) var isStopped = false
    private(set) var gpsAccuracy: Double?
    private(set) var authorization: CLAuthorizationStatus = .notDetermined
    private(set) var lastAlert: DrivingAlert?
    private(set) var currentTrip: Trip?
    private(set) var eventCount = 0
    private(set) var isSimulating = false
    private(set) var lastFixDate: Date?

    // MARK: - Dépendances et état interne (non observés)

    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private let motion = CMMotionManager()
    @ObservationIgnored let activity = ActivityMonitor()
    @ObservationIgnored private var context: ModelContext?

    @ObservationIgnored private var speedWindow: [(date: Date, kmh: Double)] = []
    @ObservationIgnored private var previousLocation: CLLocation?
    @ObservationIgnored private var previousRawKmh: Double?
    @ObservationIgnored private var lastValidLocation: CLLocation?
    @ObservationIgnored private var lastCourse: Double?
    @ObservationIgnored private var lastPointDate: Date = .distantPast
    @ObservationIgnored private var lastSave: Date = .distantPast
    @ObservationIgnored private var stoppedSince: Date?
    @ObservationIgnored private var pauseStartedAt: Date?
    @ObservationIgnored private var pausedTotal: TimeInterval = 0
    @ObservationIgnored private var lastEventDate: [EventType: Date] = [:]
    @ObservationIgnored private var probeHits = 0
    @ObservationIgnored private var probeTask: Task<Void, Never>?
    @ObservationIgnored private var alertTask: Task<Void, Never>?
    @ObservationIgnored private var wantsAlways = false
    @ObservationIgnored private var stopAnchor: CLLocation?
    /// Début d'une phase à vitesse de marche (< 9 km/h) après avoir roulé : fin de trajet si elle dure.
    /// Dernier endroit où la voiture s'est garée (mémorisé) : sert de point de départ du trajet suivant.
    private var idleAnchor: CLLocation? {
        get {
            let d = UserDefaults.standard
            guard d.object(forKey: "idleAnchorLat") != nil else { return nil }
            return CLLocation(latitude: d.double(forKey: "idleAnchorLat"), longitude: d.double(forKey: "idleAnchorLon"))
        }
        set {
            let d = UserDefaults.standard
            if let c = newValue?.coordinate {
                d.set(c.latitude, forKey: "idleAnchorLat")
                d.set(c.longitude, forKey: "idleAnchorLon")
            } else {
                d.removeObject(forKey: "idleAnchorLat")
                d.removeObject(forKey: "idleAnchorLon")
            }
        }
    }
    @ObservationIgnored private var walkingSince: Date?
    @ObservationIgnored private var hasDriven = false
    @ObservationIgnored private var carDisconnectedAt: Date?
    @ObservationIgnored let carMonitor = CarConnectionMonitor.shared
    private(set) var carConnected = false

    // Filtres de mouvement
    @ObservationIgnored private var smoothLong = 0.0
    @ObservationIgnored private var smoothLat = 0.0
    @ObservationIgnored private var brakeCount = 0
    @ObservationIgnored private var accelCount = 0
    @ObservationIgnored private var turnCount = 0

    // Seuils (en G) avant application de la sensibilité
    private let brakeThreshold = 0.45
    private let accelThreshold = 0.40
    private let turnThreshold = 0.45
    private let maxAccuracy = 20.0
    private let stopSpeedKmh = 3.0

    // MARK: - Initialisation

    private override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.activityType = .automotiveNavigation
        manager.pausesLocationUpdatesAutomatically = false
        manager.distanceFilter = kCLDistanceFilterNone
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        authorization = manager.authorizationStatus
    }

    /// À appeler une seule fois au lancement (aussi quand iOS relance l'app en arrière-plan).
    func configure(context: ModelContext) {
        guard self.context == nil else { return }
        self.context = context
        authorization = manager.authorizationStatus
        NotificationService.shared.locationAccessChanged(authorization)
        NotificationService.shared.refreshSummaries(context: context)
        recoverUnfinishedTrips()
        Task { @MainActor in
            Reanalysis.runIfNeeded(context: context)
            RadarAnalyzer.backfillIfNeeded(context: context)
        }
        activity.onAutomotive = { [weak self] start in self?.automotiveDetected(since: start) }
        carMonitor.onChange = { [weak self] connected in self?.carConnectionChanged(connected) }
        carMonitor.start()
        carConnected = carMonitor.isCarConnected
        Task { @MainActor in await RoadAnalysisService.retryPending(context: context) }
        if AppSettings.autoDetect {
            activity.start()
            if state == .idle {
                startIdleMonitoring()
                activity.queryRecent { [weak self] start in
                    if let start { self?.automotiveDetected(since: start) }
                }
            }
        }
    }

    // MARK: - Autorisations

    func refreshAuthorization() {
        authorization = manager.authorizationStatus
    }

    /// Demande « Pendant l'utilisation », puis enchaîne sur « Toujours ».
    func requestPermissions() {
        wantsAlways = true
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse: manager.requestAlwaysAuthorization()
        default: break
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorization = manager.authorizationStatus
        NotificationService.shared.locationAccessChanged(authorization)
        if authorization == .authorizedWhenInUse && wantsAlways {
            manager.requestAlwaysAuthorization()
        }
        if authorization == .authorizedAlways || authorization == .authorizedWhenInUse,
           state == .idle, AppSettings.autoDetect {
            startIdleMonitoring()
        }
    }

    // MARK: - Détection automatique

    func setAutoDetect(_ enabled: Bool) {
        if enabled {
            activity.start()
            if state == .idle { startIdleMonitoring() }
        } else {
            activity.stop()
            stopIdleMonitoring()
            if state == .probing { endProbing() }
        }
    }

    private func startIdleMonitoring() {
        guard authorization == .authorizedAlways || authorization == .authorizedWhenInUse else { return }
        if CLLocationManager.significantLocationChangeMonitoringAvailable() {
            manager.startMonitoringSignificantLocationChanges()
        }
        armParkedRegion()
    }

    private func stopIdleMonitoring() {
        manager.stopMonitoringSignificantLocationChanges()
        for region in manager.monitoredRegions { manager.stopMonitoring(for: region) }
    }

    /// Cercle autour de la voiture garée : en sortir réveille l'app, même fermée.
    private func armParkedRegion() {
        guard CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return }
        guard let location = idleAnchor ?? lastValidLocation ?? manager.location else { return }
        for region in manager.monitoredRegions { manager.stopMonitoring(for: region) }
        let region = CLCircularRegion(center: location.coordinate, radius: 150, identifier: "parked")
        region.notifyOnExit = true
        region.notifyOnEntry = false
        manager.startMonitoring(for: region)
    }

    func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        guard region.identifier == "parked" else { return }
        beginProbing()
    }

    /// Indice « voiture » (CarPlay ou Bluetooth associé) : accélère la vérification au départ et la fin du trajet.
    /// Il ne démarre jamais un trajet seul : la vitesse GPS doit le confirmer.
    private func carConnectionChanged(_ connected: Bool) {
        carConnected = connected
        if connected {
            carDisconnectedAt = nil
            if state == .idle { beginProbing() }
        } else if state.isActive {
            carDisconnectedAt = now
        }
    }

    private func automotiveDetected(since start: Date) {
        guard AppSettings.autoDetect, state == .idle else { return }
        beginProbing()
    }

    /// Courte phase de vérification : GPS précis pendant 2 min maximum, sans enregistrer.
    private func beginProbing() {
        guard state == .idle, AppSettings.autoDetect, context != nil else { return }
        guard authorization == .authorizedAlways || authorization == .authorizedWhenInUse else { return }
        state = .probing
        probeHits = 0
        manager.startUpdatingLocation()
        probeTask?.cancel()
        probeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { self?.endProbing() }
        }
    }

    private func endProbing() {
        guard state == .probing else { return }
        probeTask?.cancel()
        state = .idle
        manager.stopUpdatingLocation()
        armParkedRegion()
    }

    private func handleProbe(_ location: CLLocation) {
        guard location.horizontalAccuracy >= 0, location.horizontalAccuracy <= 50, location.speed >= 0 else { return }
        lastValidLocation = location
        let kmh = location.speed * 3.6
        let driving = kmh >= 20 || (activity.isAutomotive && kmh >= 8)
        probeHits = driving ? probeHits + 1 : 0
        if probeHits >= 2, !activity.isCycling {
            startTrip(auto: true, backdatedTo: activity.automotiveStart)
            process(location)
        }
    }

    // MARK: - Cycle de vie d'un trajet

    /// Heure de référence : l'horloge réelle, ou celle de la simulation.
    var now: Date { isSimulating ? (lastFixDate ?? Date()) : Date() }

    @discardableResult
    func startTrip(auto: Bool, backdatedTo: Date? = nil, simulated: Bool = false) -> Trip? {
        guard let context, state == .idle || state == .probing else { return nil }
        probeTask?.cancel()
        resetCounters()
        isSimulating = simulated

        var start = Date()
        if let backdatedTo, start.timeIntervalSince(backdatedTo) < 300, backdatedTo < start { start = backdatedTo }

        let trip = Trip(startDate: start, isAutoDetected: auto)
        // Point de départ réel : où le téléphone était au repos, sinon la dernière position connue avant le départ.
        if let origin = idleAnchor ?? manager.location {
            trip.originLatitude = origin.coordinate.latitude
            trip.originLongitude = origin.coordinate.longitude
        }
        context.insert(trip)
        trip.vehicle = VehicleStore.activeVehicle(in: context)
        currentTrip = trip
        state = .recording
        try? context.save()

        if !simulated {
            manager.allowsBackgroundLocationUpdates = true
            manager.startUpdatingLocation()
            stopIdleMonitoring()
            startMotion()
        }
        applyIdleTimer()
        return trip
    }

    func pause() {
        guard state == .recording else { return }
        state = .paused
        pauseStartedAt = now
    }

    func resume() {
        guard state == .paused else { return }
        if let started = pauseStartedAt { pausedTotal += max(0, now.timeIntervalSince(started)) }
        pauseStartedAt = nil
        previousLocation = nil
        previousRawKmh = nil
        speedWindow.removeAll()
        stoppedSince = nil
        state = .recording
    }

    /// Termine le trajet. Un trajet de moins de 500 m ou de moins d'1 minute est supprimé (faux départ).
    func finishTrip(endingAt requestedEnd: Date? = nil) {
        guard let trip = currentTrip, state.isActive, let context else { return }
        let end = requestedEnd ?? now
        if state == .paused, let started = pauseStartedAt { pausedTotal += max(0, end.timeIntervalSince(started)) }

        stopMotion()
        if !isSimulating { manager.stopUpdatingLocation() }

        trip.endDate = end
        trip.duration = max(0, end.timeIntervalSince(trip.startDate) - pausedTotal)
        trip.distance = distanceMeters
        trip.movingDuration = min(movingTime, trip.duration)
        trip.maxSpeed = maxSpeedKmh
        trip.averageSpeed = trip.averageSpeed(excludingStops: AppSettings.excludeStops)
        // Arrêts, stationnement, pertes de signal, nuit et détection métro/train/tram, calculés AVANT de retirer
        // les positions de l'arrêt final : elles servent à localiser précisément la voiture stationnée.
        TripAnalyzer.apply(to: trip)
        // Puis on retire l'arrêt final des données du trajet (l'heure d'arrivée est le début de cet arrêt).
        // Le lieu où la voiture s'est arrêtée devient le point de départ du prochain trajet.
        if let parked = trip.sortedPoints.last(where: { $0.timestamp <= end }) {
            idleAnchor = CLLocation(latitude: parked.latitude, longitude: parked.longitude)
        }
        let late = (trip.points ?? []).filter { $0.timestamp > end }
        late.forEach { context.delete($0) }
        trip.isSynced = false

        let discarded = trip.distance < 500 || trip.duration < 60
        if discarded {
            context.delete(trip)
            try? context.save()
        } else {
            try? context.save()
            postProcess(trip, context: context)
        }

        backToIdle()
    }

    /// Abandonne le trajet en cours sans rien garder.
    func discardCurrentTrip() {
        guard let trip = currentTrip, let context else { return }
        stopMotion()
        if !isSimulating { manager.stopUpdatingLocation() }
        context.delete(trip)
        try? context.save()
        backToIdle()
    }

    private func backToIdle() {
        currentTrip = nil
        state = .idle
        isSimulating = false
        resetCounters()
        currentSpeedKmh = 0
        applyIdleTimer()
        if AppSettings.autoDetect { startIdleMonitoring() }
    }

    /// Nom automatique, notification, synchronisation.
    private func postProcess(_ trip: Trip, context: ModelContext) {
        Task { @MainActor in
            // Reprise de circulation : un trajet relancé tout de suite au même endroit n'est qu'un seul déplacement.
            let current = TripActions.autoMergeIfResumed(trip, context: context)
            let places = (try? context.fetch(FetchDescriptor<SavedPlace>())) ?? []
            PlaceClassifier.apply(to: current, places: places)
            let generated = await TripNamer.autoName(current, places: places)
            guard current.modelContext != nil else { return }
            if !generated.isEmpty || current.name.isEmpty { current.name = generated }

            // Dernier stationnement connu du véhicule (estimation, avec précision et confiance).
            if current.transport == .car, current.isDriver,
               let parking = current.analysis.parking, let vehicle = current.vehicle {
                vehicle.parkedLatitude = parking.latitude
                vehicle.parkedLongitude = parking.longitude
                vehicle.parkedAt = parking.date
                vehicle.parkedAccuracy = parking.accuracyMeters
                vehicle.parkedConfidence = parking.confidence
            }
            TripInsights.refreshHabitNote(for: current, context: context)
            // Passages devant un radar fixe, uniquement pour un vrai trajet de conducteur en voiture.
            var radarHits: [RadarHit] = []
            if current.transport == .car, current.isDriver { radarHits = RadarAnalyzer.apply(to: current) }
            try? context.save()

            NotificationService.shared.tripFinished(current)
            NotificationService.shared.radarPossibleFlash(for: current, hits: radarHits)
            NotificationService.shared.speedRecordIfNeeded(for: current, context: context)
            NotificationService.shared.refreshSummaries(context: context)
            await RoadAnalysisService.analyze(current, context: context)
            await LocalSyncService.shared.syncPending()
        }
    }

    private func resetCounters() {
        speedWindow.removeAll()
        previousLocation = nil
        previousRawKmh = nil
        lastCourse = nil
        lastPointDate = .distantPast
        lastSave = .distantPast
        stoppedSince = nil
        pauseStartedAt = nil
        pausedTotal = 0
        stopAnchor = nil
        walkingSince = nil
        hasDriven = false
        carDisconnectedAt = nil
        lastEventDate.removeAll()
        distanceMeters = 0
        maxSpeedKmh = 0
        movingTime = 0
        eventCount = 0
        isStopped = false
        smoothLong = 0
        smoothLat = 0
        brakeCount = 0
        accelCount = 0
        turnCount = 0
        lastAlert = nil
    }

    /// Un trajet resté ouvert (app tuée par iOS) est repris s'il est récent, sinon clôturé.
    private func recoverUnfinishedTrips() {
        guard let context else { return }
        let descriptor = FetchDescriptor<Trip>(predicate: #Predicate { $0.endDate == nil },
                                               sortBy: [SortDescriptor(\.startDate, order: .reverse)])
        guard let open = try? context.fetch(descriptor), !open.isEmpty else { return }

        for (index, trip) in open.enumerated() {
            let lastDate = trip.sortedPoints.last?.timestamp ?? trip.startDate
            if index == 0, Date().timeIntervalSince(lastDate) < 180 {
                resume(existing: trip)
                continue
            }
            trip.endDate = lastDate
            TripMetrics.recompute(trip)
            if trip.distance < 500 || trip.duration < 60 { context.delete(trip) }
        }
        try? context.save()
    }

    private func resume(existing trip: Trip) {
        resetCounters()
        currentTrip = trip
        distanceMeters = trip.distance
        maxSpeedKmh = trip.maxSpeed
        movingTime = trip.movingDuration
        eventCount = trip.eventCount
        state = .recording
        manager.startUpdatingLocation()
        startMotion()
        applyIdleTimer()
    }

    // MARK: - Localisation

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if isSimulating { return }
        for location in locations { handle(location) }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Les erreurs « position inconnue » sont passagères : on continue d'attendre.
    }

    private func handle(_ location: CLLocation) {
        switch state {
        case .idle:
            // Réveil par changement de position significatif : on vérifie si on roule.
            if AppSettings.autoDetect {
                beginProbing()
                if state == .probing { handleProbe(location) }
            }
        case .probing:
            handleProbe(location)
        case .recording, .paused:
            process(location)
        }
    }

    /// Injection directe d'un point (simulation).
    func ingest(_ location: CLLocation) {
        guard state.isActive else { return }
        process(location)
    }

    private func isValid(_ location: CLLocation) -> Bool {
        guard location.horizontalAccuracy >= 0, location.horizontalAccuracy <= maxAccuracy else { return false }
        guard location.speed >= 0 else { return false }
        // Vitesse GPS peu fiable (incertitude supérieure à ~22 km/h) : le point est ignoré.
        if location.speedAccuracy >= 0, location.speedAccuracy > 6 { return false }
        // Horodatage non croissant : doublon ou position rejouée.
        if let last = lastFixDate, location.timestamp <= last, !isSimulating { return false }
        if !isSimulating, abs(location.timestamp.timeIntervalSinceNow) > 15 { return false }
        return true
    }

    private func process(_ location: CLLocation) {
        guard let trip = currentTrip, let context else { return }
        gpsAccuracy = location.horizontalAccuracy >= 0 ? location.horizontalAccuracy : nil
        guard isValid(location) else { return }

        lastValidLocation = location
        lastFixDate = location.timestamp

        // Vitesse lissée sur une fenêtre glissante de 3 secondes.
        let rawKmh = location.speed * 3.6
        speedWindow.append((location.timestamp, rawKmh))
        speedWindow.removeAll { location.timestamp.timeIntervalSince($0.date) > 3 }
        let smoothed = speedWindow.map(\.kmh).reduce(0, +) / Double(max(speedWindow.count, 1))
        currentSpeedKmh = smoothed

        if location.course >= 0, location.speed > 2 { lastCourse = location.course }

        guard state == .recording else {
            previousLocation = nil
            return
        }

        if let previous = previousLocation {
            let dt = location.timestamp.timeIntervalSince(previous.timestamp)
            let d = location.distance(from: previous)
            if dt > 0 {
                // Saut GPS aberrant (plus de 324 km/h) : on ignore le point.
                if d / dt > 90 { return }
                // Perte de signal en roulant (tunnel, parking couvert) : la distance en ligne droite est ajoutée
                // et le temps compté comme déplacement. C'est une estimation, signalée comme telle à l'analyse.
                let wasMoving = (previousRawKmh ?? 0) >= 10
                if dt >= 8, dt <= 900, wasMoving, rawKmh >= 3, d >= 30 {
                    distanceMeters += d
                    movingTime += dt
                } else {
                    if location.speed >= 0.5 { distanceMeters += d }
                    if smoothed >= stopSpeedKmh { movingTime += min(dt, 5) }
                }

                // Repli GPS : chute de vitesse > 15 km/h en ~1 s.
                if let before = previousRawKmh, dt <= 1.5, before - rawKmh > 15 {
                    let g = (before - rawKmh) / 3.6 / dt / 9.81
                    registerEvent(.hardBraking, severity: g >= brakeThreshold * 1.4 ? .high : .moderate, value: g)
                }
            }
        }
        previousLocation = location
        previousRawKmh = rawKmh

        maxSpeedKmh = max(maxSpeedKmh, smoothed)

        // Marche à pied après le stationnement : on arrête au moment où la voiture s'est arrêtée,
        // pas à l'arrivée à pied (sinon le trajet se termine chez soi).
        if smoothed > 20 { hasDriven = true }
        if smoothed < 9 {
            if walkingSince == nil { walkingSince = location.timestamp }
            if hasDriven, let since = walkingSince,
               location.timestamp.timeIntervalSince(since) >= 120,
               trip.isAutoDetected || distanceMeters > 200 {
                finishTrip(endingAt: since)
                return
            }
        } else {
            walkingSince = nil
        }

        // Arrêt prolongé → fin automatique du trajet.
        isStopped = smoothed < stopSpeedKmh
        if isStopped {
            if stoppedSince == nil {
                stoppedSince = location.timestamp
                stopAnchor = location
            } else if let anchor = stopAnchor, location.distance(from: anchor) > 40 {
                // Le véhicule avance au pas (embouteillage) : ce n'est pas un stationnement, on repart de zéro.
                stoppedSince = location.timestamp
                stopAnchor = location
            }
            // Voiture déconnectée (Bluetooth / CarPlay) : la fin du trajet est confirmée plus vite.
            let delay = carDisconnectedAt != nil ? min(60, AppSettings.stopDelay) : AppSettings.stopDelay
            if let since = stoppedSince,
               location.timestamp.timeIntervalSince(since) >= delay,
               trip.isAutoDetected || distanceMeters > 200 {
                finishTrip(endingAt: since)
                return
            }
        } else {
            stoppedSince = nil
            stopAnchor = nil
        }

        if smoothed > AppSettings.speedLimit {
            let severity: EventSeverity = smoothed > AppSettings.speedLimit + 20 ? .high : .moderate
            registerEvent(.speedingPeak, severity: severity, value: smoothed)
        }

        if location.timestamp.timeIntervalSince(lastPointDate) >= 0.9 {
            lastPointDate = location.timestamp
            let point = LocationPoint(timestamp: location.timestamp,
                                      latitude: location.coordinate.latitude,
                                      longitude: location.coordinate.longitude,
                                      speed: smoothed,
                                      altitude: location.altitude,
                                      horizontalAccuracy: location.horizontalAccuracy)
            context.insert(point)
            point.trip = trip
        }

        trip.distance = distanceMeters
        trip.maxSpeed = maxSpeedKmh
        trip.movingDuration = movingTime
        if location.timestamp.timeIntervalSince(lastSave) > 15 {
            lastSave = location.timestamp
            try? context.save()
        }
    }

    // MARK: - Capteurs de mouvement

    private func startMotion() {
        guard motion.isDeviceMotionAvailable else { return }
        let frame: CMAttitudeReferenceFrame =
            CMMotionManager.availableAttitudeReferenceFrames().contains(.xTrueNorthZVertical)
            ? .xTrueNorthZVertical : .xArbitraryZVertical
        motion.deviceMotionUpdateInterval = 1.0 / 20.0
        motion.startDeviceMotionUpdates(using: frame, to: .main) { [weak self] data, _ in
            guard let self, let data else { return }
            self.process(motion: data, northReferenced: frame == .xTrueNorthZVertical)
        }
    }

    private func stopMotion() {
        if motion.isDeviceMotionActive { motion.stopDeviceMotionUpdates() }
    }

    /// Projette l'accélération de l'utilisateur (sans la gravité) sur les axes du véhicule.
    private func process(motion data: CMDeviceMotion, northReferenced: Bool) {
        guard state == .recording, northReferenced, currentSpeedKmh >= 10, let course = lastCourse else { return }
        // Téléphone manipulé : on ignore.
        let rotation = data.rotationRate
        if abs(rotation.x) + abs(rotation.y) + abs(rotation.z) > 4 { return }

        let r = data.attitude.rotationMatrix
        let a = data.userAcceleration
        // Appareil → repère terrestre (x = nord, y = ouest, z = vertical).
        let north = r.m11 * a.x + r.m21 * a.y + r.m31 * a.z
        let west = r.m12 * a.x + r.m22 * a.y + r.m32 * a.z
        let east = -west

        let theta = course * .pi / 180
        let longitudinal = north * cos(theta) + east * sin(theta)
        let lateral = -north * sin(theta) + east * cos(theta)
        evaluate(longitudinalG: longitudinal, lateralG: lateral)
    }

    /// Détecte freinage, accélération et virage (filtrage + durée minimale de 3 échantillons).
    func evaluate(longitudinalG: Double, lateralG: Double) {
        guard state == .recording else { return }
        smoothLong = smoothLong * 0.65 + longitudinalG * 0.35
        smoothLat = smoothLat * 0.65 + lateralG * 0.35

        let factor = AppSettings.sensitivity.thresholdFactor
        let brake = brakeThreshold * factor
        let accel = accelThreshold * factor
        let turn = turnThreshold * factor

        brakeCount = smoothLong <= -brake ? brakeCount + 1 : 0
        accelCount = smoothLong >= accel ? accelCount + 1 : 0
        turnCount = (abs(smoothLat) >= turn && currentSpeedKmh > 20) ? turnCount + 1 : 0

        if brakeCount >= 3 {
            let g = -smoothLong
            registerEvent(.hardBraking, severity: g >= brake * 1.4 ? .high : .moderate, value: g)
            brakeCount = 0
        }
        if accelCount >= 3 {
            let g = smoothLong
            registerEvent(.harshAcceleration, severity: g >= accel * 1.4 ? .high : .moderate, value: g)
            accelCount = 0
        }
        if turnCount >= 3 {
            let g = abs(smoothLat)
            registerEvent(.sharpTurn, severity: g >= turn * 1.4 ? .high : .moderate, value: g)
            turnCount = 0
        }
    }

    // MARK: - Événements

    /// Enregistre un événement avec délai anti-spam (5 s ; 30 s pour la vitesse excessive).
    func registerEvent(_ type: EventType, severity: EventSeverity, value: Double) {
        guard let trip = currentTrip, state == .recording, let context else { return }
        let date = now
        let cooldown: TimeInterval = type == .speedingPeak ? 30 : 5
        if let last = lastEventDate[type], date.timeIntervalSince(last) < cooldown { return }
        lastEventDate[type] = date

        let coordinate = lastValidLocation?.coordinate ?? manager.location?.coordinate
        let event = DrivingEvent(type: type,
                                 severity: severity,
                                 value: value,
                                 timestamp: date,
                                 latitude: coordinate?.latitude ?? 0,
                                 longitude: coordinate?.longitude ?? 0)
        event.speedKmh = currentSpeedKmh
        context.insert(event)
        event.trip = trip
        eventCount += 1

        let alert = DrivingAlert(type: type, severity: severity, value: value, date: date)
        lastAlert = alert
        if AppSettings.haptics {
            UINotificationFeedbackGenerator().notificationOccurred(severity == .high ? .error : .warning)
        }
        alertTask?.cancel()
        alertTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if self?.lastAlert?.id == alert.id { self?.lastAlert = nil }
            }
        }
    }

    // MARK: - Utilitaires pour l'interface

    func elapsed(at date: Date = Date()) -> TimeInterval {
        guard let trip = currentTrip else { return 0 }
        let reference = isSimulating ? (lastFixDate ?? trip.startDate) : date
        let end = state == .paused ? (pauseStartedAt ?? reference) : reference
        return max(0, end.timeIntervalSince(trip.startDate) - pausedTotal)
    }

    func averageSpeedKmh(excludeStops: Bool, at date: Date = Date()) -> Double {
        let seconds = excludeStops ? movingTime : elapsed(at: date)
        guard seconds > 5 else { return 0 }
        return distanceMeters / seconds * 3.6
    }

    private func applyIdleTimer() {
        let keepAwake = state.isActive && AppSettings.keepAwake
        DispatchQueue.main.async { UIApplication.shared.isIdleTimerDisabled = keepAwake }
    }

    /// Appelé quand le réglage « empêcher la mise en veille » change.
    func refreshIdleTimer() { applyIdleTimer() }

    // MARK: - Simulation

    func beginSimulation() -> Trip? {
        guard state == .idle || state == .probing else { return nil }
        return startTrip(auto: false, simulated: true)
    }
}

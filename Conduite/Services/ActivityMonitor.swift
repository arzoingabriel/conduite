import Foundation
import CoreMotion
import Observation

/// Reconnaît l'activité « en voiture » grâce au coprocesseur de mouvement de l'iPhone.
@Observable
final class ActivityMonitor {
    private(set) var isAutomotive = false
    private(set) var isCycling = false
    private(set) var automotiveStart: Date?

    @ObservationIgnored private let manager = CMMotionActivityManager()
    @ObservationIgnored private var running = false
    @ObservationIgnored var onAutomotive: ((Date) -> Void)?

    static var isAvailable: Bool { CMMotionActivityManager.isActivityAvailable() }
    static var authorization: CMAuthorizationStatus { CMMotionActivityManager.authorizationStatus() }

    func start() {
        guard Self.isAvailable, !running else { return }
        running = true
        manager.startActivityUpdates(to: .main) { [weak self] activity in
            guard let self, let activity else { return }
            self.apply(activity)
        }
    }

    func stop() {
        manager.stopActivityUpdates()
        running = false
    }

    private func apply(_ activity: CMMotionActivity) {
        if activity.automotive && activity.confidence != .low {
            if !isAutomotive { automotiveStart = activity.startDate }
            isAutomotive = true
            isCycling = false
            onAutomotive?(automotiveStart ?? activity.startDate)
        } else if activity.cycling {
            isCycling = true
            isAutomotive = false
        } else if activity.walking || activity.running || activity.stationary {
            isAutomotive = false
            isCycling = false
        }
    }

    /// Si l'activité la plus récente (dernières minutes) est « en voiture », renvoie son début.
    func queryRecent(minutes: Double = 5, completion: @escaping (Date?) -> Void) {
        guard Self.isAvailable else { completion(nil); return }
        let now = Date()
        manager.queryActivityStarting(from: now.addingTimeInterval(-minutes * 60), to: now, to: .main) { activities, _ in
            let known = (activities ?? []).filter {
                $0.confidence != .low && ($0.automotive || $0.walking || $0.running || $0.cycling || $0.stationary)
            }
            if let last = known.last, last.automotive {
                completion(last.startDate)
            } else {
                completion(nil)
            }
        }
    }

    /// Déclenche la demande d'autorisation « Mouvement et forme ».
    func requestAuthorization() {
        let now = Date()
        manager.queryActivityStarting(from: now.addingTimeInterval(-60), to: now, to: .main) { _, _ in }
    }
}

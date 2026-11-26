import Foundation
import UserNotifications
import CoreLocation
import SwiftData

/// Textes exacts des cinq notifications autorisées. Aucune autre notification n'existe dans l'app.
enum NotificationText {
    // 1. Fin de trajet
    static let tripFinishedTitle = "Trajet terminé"

    static func tripFinishedBody(duration: TimeInterval, distanceMeters: Double, maxSpeedKmh: Double) -> String {
        "\(Fmt.duration(duration)) · \(Fmt.km(distanceMeters)) · \(Fmt.speed(maxSpeedKmh)) km/h"
    }

    // 2. Bilan hebdomadaire
    static let weeklyTitle = "Votre bilan hebdomadaire est prêt"
    static let weeklyBody = "Découvrez votre activité de conduite de la semaine."

    // 3. Bilan mensuel
    static let monthlyTitle = "Votre bilan mensuel est prêt"
    static let monthlyBody = "Retrouvez le récapitulatif de votre activité de conduite."

    // 4. Record de vitesse maximale
    static let recordTitle = "Nouvelle vitesse maximale"

    static func recordBody(speedKmh: Double, seconds: Double) -> String {
        let s = max(1, Int(seconds.rounded()))
        let duration: String
        if s < 60 {
            duration = "\(s) seconde\(s > 1 ? "s" : "")"
        } else {
            let m = s / 60
            duration = "\(m) minute\(m > 1 ? "s" : "")"
        }
        return "\(Fmt.speed(speedKmh)) km/h pendant \(duration)"
    }

    /// Un record exige un historique (pas de record pour le tout premier trajet) et un dépassement net.
    static func isNewRecord(newMax: Double, previousMax: Double?) -> Bool {
        guard let previousMax, previousMax > 0 else { return false }
        return newMax >= previousMax + 1
    }

    // 5. Localisation désactivée
    static let locationTitle = "Activez votre localisation"
    static let locationBody = "Autorisez l'accès à votre position pour continuer à suivre vos trajets."
}

/// Calendrier des bilans : fonctions pures, testables.
enum NotificationSchedule {
    /// Prochain dimanche à 18 h : fin de la semaine (la semaine française commence le lundi).
    static func nextWeeklySummary(after date: Date, calendar: Calendar = .current) -> Date? {
        calendar.nextDate(after: date, matching: DateComponents(hour: 18, minute: 0, weekday: 1), matchingPolicy: .nextTime)
    }

    /// Prochain dernier jour de mois à 18 h (ce mois-ci s'il n'est pas encore passé, sinon le suivant).
    static func nextMonthlySummary(after date: Date, calendar: Calendar = .current) -> Date? {
        for offset in 0...1 {
            guard let anchor = calendar.date(byAdding: .month, value: offset, to: date),
                  let month = calendar.dateInterval(of: .month, for: anchor),
                  let lastDay = calendar.date(byAdding: .day, value: -1, to: month.end),
                  let evening = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: lastDay),
                  evening > date else { continue }
            return evening
        }
        return nil
    }
}

/// Les cinq notifications locales de l'app. Rien ne dépend d'un serveur.
final class NotificationService: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationService()

    private var context: ModelContext?
    private let categoryId = "TRIP_END"
    private let passengerActionId = "PASSENGER"
    private let weeklyId = "summary.weekly"
    private let monthlyId = "summary.monthly"

    private let hadAlwaysKey = "hadAlwaysAuthorization"
    private let locationNotifiedKey = "locationLostNotified"

    func configure(context: ModelContext) {
        self.context = context
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let action = UNNotificationAction(identifier: passengerActionId,
                                          title: "Je n'étais pas conducteur",
                                          options: [])
        let category = UNNotificationCategory(identifier: categoryId,
                                              actions: [action],
                                              intentIdentifiers: [],
                                              options: [])
        center.setNotificationCategories([category])
    }

    @discardableResult
    func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    // MARK: 1. Fin de trajet

    /// Uniquement pour un vrai trajet de conducteur terminé (pas un transport en commun, pas un passager).
    func tripFinished(_ trip: Trip) {
        guard AppSettings.notifyTripEnd, trip.isDriver, trip.transport == .car else { return }
        let content = UNMutableNotificationContent()
        content.title = NotificationText.tripFinishedTitle
        content.body = NotificationText.tripFinishedBody(duration: trip.duration,
                                                         distanceMeters: trip.distance,
                                                         maxSpeedKmh: trip.maxSpeed)
        content.categoryIdentifier = categoryId
        content.userInfo = ["tripID": trip.id.uuidString, "route": AppRoute.trip(trip.id).rawValue]
        content.sound = nil
        let request = UNNotificationRequest(identifier: "trip." + trip.id.uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    // MARK: 2 et 3. Bilans hebdomadaire et mensuel

    /// Planifie le prochain bilan seulement s'il existe des trajets sur la période : jamais de bilan vide.
    func refreshSummaries(context: ModelContext) {
        let center = UNUserNotificationCenter.current()
        guard AppSettings.notifyTripEnd else {
            center.removePendingNotificationRequests(withIdentifiers: [weeklyId, monthlyId])
            return
        }
        let descriptor = FetchDescriptor<Trip>(predicate: #Predicate { $0.endDate != nil && $0.isDriver == true })
        let trips = (try? context.fetch(descriptor)) ?? []
        let calendar = Calendar.current
        let now = Date()

        // Dimanche 18 h : fin de semaine (la semaine française commence le lundi).
        if let target = NotificationSchedule.nextWeeklySummary(after: now, calendar: calendar),
           let week = calendar.dateInterval(of: .weekOfYear, for: target),
           trips.contains(where: { week.contains($0.startDate) }) {
            schedule(id: weeklyId, title: NotificationText.weeklyTitle, body: NotificationText.weeklyBody, at: target, route: .stats(.week))
        } else {
            center.removePendingNotificationRequests(withIdentifiers: [weeklyId])
        }

        // Dernier jour du mois, 18 h.
        if let target = NotificationSchedule.nextMonthlySummary(after: now, calendar: calendar),
           let month = calendar.dateInterval(of: .month, for: target),
           trips.contains(where: { month.contains($0.startDate) }) {
            schedule(id: monthlyId, title: NotificationText.monthlyTitle, body: NotificationText.monthlyBody, at: target, route: .stats(.month))
        } else {
            center.removePendingNotificationRequests(withIdentifiers: [monthlyId])
        }
    }

    private func schedule(id: String, title: String, body: String, at date: Date, route: AppRoute) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = nil
        content.userInfo = ["route": route.rawValue]
        let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    // MARK: 4. Record de vitesse maximale

    /// Uniquement pour la vitesse maximale, jamais pour une autre statistique.
    func speedRecordIfNeeded(for trip: Trip, context: ModelContext) {
        guard AppSettings.notifyTripEnd, trip.isDriver, trip.transport == .car else { return }
        let tripID = trip.id
        let descriptor = FetchDescriptor<Trip>(predicate: #Predicate {
            $0.endDate != nil && $0.isDriver == true && $0.id != tripID
        })
        let others = (try? context.fetch(descriptor)) ?? []
        let previousMax = others.filter { $0.transport == .car }.map(\.maxSpeed).max()
        guard NotificationText.isNewRecord(newMax: trip.maxSpeed, previousMax: previousMax) else { return }

        let content = UNMutableNotificationContent()
        content.title = NotificationText.recordTitle
        content.body = NotificationText.recordBody(speedKmh: trip.maxSpeed, seconds: trip.maxSpeedHoldSeconds)
        content.sound = nil
        content.userInfo = ["route": AppRoute.trip(trip.id).rawValue]
        // Identifiant lié au trajet : un même événement ne peut pas être notifié deux fois.
        let request = UNNotificationRequest(identifier: "record." + trip.id.uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    // MARK: 5. Localisation désactivée

    /// Informe une seule fois quand l'accès « Toujours » vient d'être perdu, puis se réarme au retour de l'autorisation.
    func locationAccessChanged(_ status: CLAuthorizationStatus) {
        let defaults = UserDefaults.standard
        if status == .authorizedAlways {
            defaults.set(true, forKey: hadAlwaysKey)
            defaults.set(false, forKey: locationNotifiedKey)
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["location.lost"])
            return
        }
        let lost = status == .denied || status == .restricted || status == .authorizedWhenInUse
        guard lost, defaults.bool(forKey: hadAlwaysKey), !defaults.bool(forKey: locationNotifiedKey) else { return }
        defaults.set(true, forKey: locationNotifiedKey)

        let content = UNMutableNotificationContent()
        content.title = NotificationText.locationTitle
        content.body = NotificationText.locationBody
        content.userInfo = ["route": AppRoute.settings(.detection).rawValue]
        let request = UNNotificationRequest(identifier: "location.lost", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    /// Destination des notifications de test : celle de la vraie notification équivalente (le trajet d'exemple n'existe pas).
    static func testRoute(for id: String) -> AppRoute {
        switch id {
        case "test.weekly": return .stats(.week)
        case "test.monthly": return .stats(.month)
        case "test.location": return .settings(.detection)
        default: return .home
        }
    }

    // MARK: Test des notifications (action explicite depuis les réglages)

    /// Les cinq notifications avec des valeurs d'exemple : mêmes textes et même mise en forme que les vraies.
    static func testSet() -> [(id: String, title: String, body: String)] {
        [
            ("test.trip", NotificationText.tripFinishedTitle,
             NotificationText.tripFinishedBody(duration: 32 * 60, distanceMeters: 24_600, maxSpeedKmh: 112)),
            ("test.weekly", NotificationText.weeklyTitle, NotificationText.weeklyBody),
            ("test.monthly", NotificationText.monthlyTitle, NotificationText.monthlyBody),
            ("test.record", NotificationText.recordTitle, NotificationText.recordBody(speedKmh: 156, seconds: 8)),
            ("test.location", NotificationText.locationTitle, NotificationText.locationBody)
        ]
    }

    /// Programme les cinq notifications : la première arrive après `delay` secondes, les autres s'espacent de 4 s
    /// pour qu'on puisse les voir une par une. Renvoie faux si l'autorisation des notifications est refusée.
    func scheduleTest(delay: TimeInterval = 30) async -> Bool {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            guard await requestAuthorization() else { return false }
        } else if settings.authorizationStatus == .denied {
            return false
        }

        let center = UNUserNotificationCenter.current()
        let items = Self.testSet()
        center.removePendingNotificationRequests(withIdentifiers: items.map(\.id))
        for (index, item) in items.enumerated() {
            let content = UNMutableNotificationContent()
            content.title = item.title
            content.body = item.body
            content.sound = .default
            if item.id == "test.trip" { content.categoryIdentifier = categoryId }
            content.userInfo = ["route": Self.testRoute(for: item.id).rawValue]
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay + Double(index) * 4, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: item.id, content: content, trigger: trigger))
        }
        return true
    }

    // MARK: UNUserNotificationCenterDelegate

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        // Toucher la notification (ou la faire glisser) : on ouvre directement l'écran concerné.
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
           let raw = info["route"] as? String, let route = AppRoute(rawValue: raw) {
            await MainActor.run { AppRouter.shared.open(route) }
            return
        }
        guard response.actionIdentifier == passengerActionId,
              let idString = info["tripID"] as? String,
              let id = UUID(uuidString: idString) else { return }
        await MainActor.run {
            guard let context else { return }
            var descriptor = FetchDescriptor<Trip>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            if let trip = try? context.fetch(descriptor).first {
                TripActions.setDriver(false, for: trip, context: context)
            }
        }
    }
}

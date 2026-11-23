import Foundation
import UserNotifications
import SwiftData

/// Notification discrète en fin de trajet, avec un bouton « Je n'étais pas conducteur ».
final class NotificationService: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationService()

    private var context: ModelContext?
    private let categoryId = "TRIP_END"
    private let passengerActionId = "PASSENGER"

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

    func tripFinished(_ trip: Trip) {
        guard AppSettings.notifyTripEnd else { return }
        let content = UNMutableNotificationContent()
        content.title = trip.name.isEmpty ? "Trajet terminé" : trip.name
        content.body = "\(Fmt.km(trip.distance)) · \(Fmt.duration(trip.duration)) · score \(trip.safetyScore)"
        content.categoryIdentifier = categoryId
        content.userInfo = ["tripID": trip.id.uuidString]
        content.sound = nil
        let request = UNNotificationRequest(identifier: trip.id.uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    // MARK: UNUserNotificationCenterDelegate

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == passengerActionId,
              let idString = response.notification.request.content.userInfo["tripID"] as? String,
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

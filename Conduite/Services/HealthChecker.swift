import Foundation
import UIKit
import CoreLocation
import CoreMotion
import UserNotifications

struct HealthIssue: Identifiable {
    enum Level { case critical, warning, info }
    enum Action { case openSettings, requestLocation }

    let id: String
    let level: Level
    let icon: String
    let title: String
    let message: String
    var action: Action?
    var actionTitle: String?
}

/// Vérifie que tout est en place pour que la détection automatique fonctionne.
/// Sans cela, un trajet pourrait ne pas être enregistré sans que personne ne s'en aperçoive.
enum HealthChecker {
    static func issues(telemetry: TelemetryManager, sync: LocalSyncService) -> [HealthIssue] {
        var result: [HealthIssue] = []

        switch telemetry.authorization {
        case .denied, .restricted:
            result.append(HealthIssue(id: "loc-denied", level: .critical, icon: "location.slash.fill",
                                      title: "Localisation désactivée",
                                      message: "Sans localisation, aucun trajet ne peut être enregistré.",
                                      action: .openSettings, actionTitle: "Ouvrir les réglages"))
        case .notDetermined:
            result.append(HealthIssue(id: "loc-undetermined", level: .critical, icon: "location.fill",
                                      title: "Autorisation à donner",
                                      message: "Autorisez la localisation pour enregistrer vos trajets.",
                                      action: .requestLocation, actionTitle: "Autoriser"))
        case .authorizedWhenInUse:
            if AppSettings.autoDetect {
                result.append(HealthIssue(id: "loc-always", level: .warning, icon: "location.circle.fill",
                                          title: "Choisissez « Toujours »",
                                          message: "La détection automatique ne marche que si la localisation est réglée sur « Toujours ».",
                                          action: .openSettings, actionTitle: "Ouvrir les réglages"))
            }
        default:
            break
        }

        let motion = ActivityMonitor.authorization
        if motion == .denied || motion == .restricted {
            result.append(HealthIssue(id: "motion", level: .warning, icon: "figure.walk.motion",
                                      title: "Mouvement et forme désactivé",
                                      message: "Conduite ne peut pas reconnaître que vous roulez en voiture.",
                                      action: .openSettings, actionTitle: "Ouvrir les réglages"))
        }

        if UIApplication.shared.backgroundRefreshStatus != .available {
            result.append(HealthIssue(id: "bgrefresh", level: .warning, icon: "arrow.clockwise.circle.fill",
                                      title: "Actualisation en arrière-plan coupée",
                                      message: "Activez-la pour Conduite afin que l'app se réveille toute seule.",
                                      action: .openSettings, actionTitle: "Ouvrir les réglages"))
        }

        if ProcessInfo.processInfo.isLowPowerModeEnabled {
            result.append(HealthIssue(id: "lowpower", level: .info, icon: "battery.25percent",
                                      title: "Mode économie d'énergie",
                                      message: "Il peut retarder le démarrage automatique des trajets."))
        }

        if telemetry.state == .recording, let accuracy = telemetry.gpsAccuracy, accuracy > 20 {
            result.append(HealthIssue(id: "gps", level: .info, icon: "antenna.radiowaves.left.and.right.slash",
                                      title: "Signal GPS faible",
                                      message: "Précision actuelle : \(Int(accuracy)) m. Les points imprécis sont ignorés."))
        }

        if sync.isEnabled, let error = sync.lastError {
            result.append(HealthIssue(id: "sync", level: .info, icon: "exclamationmark.icloud.fill",
                                      title: "Synchronisation en attente",
                                      message: error))
        }

        return result
    }

    static func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
}

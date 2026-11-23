import Foundation

enum SettingsKey {
    static let speedLimit = "speedLimit"
    static let sensitivity = "sensitivity"
    static let excludeStops = "excludeStops"
    static let keepAwake = "keepAwake"
    static let appearance = "appearance"
    static let stopDelayMinutes = "stopDelayMinutes"
    static let autoDetect = "autoDetect"
    static let serverURL = "serverURL"
    static let serverToken = "serverToken"
    static let notifyTripEnd = "notifyTripEnd"
    static let haptics = "haptics"
    static let didOnboard = "didOnboard"
    static let activeVehicleID = "activeVehicleID"
}

/// Accès hors SwiftUI aux réglages (les vues utilisent `@AppStorage` avec les mêmes clés et valeurs par défaut).
enum AppSettings {
    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            SettingsKey.speedLimit: 130.0,
            SettingsKey.sensitivity: Sensitivity.normal.rawValue,
            SettingsKey.excludeStops: true,
            SettingsKey.keepAwake: true,
            SettingsKey.appearance: AppearanceMode.system.rawValue,
            SettingsKey.stopDelayMinutes: 5,
            SettingsKey.autoDetect: true,
            SettingsKey.serverURL: "",
            SettingsKey.serverToken: "",
            SettingsKey.notifyTripEnd: true,
            SettingsKey.haptics: true,
            SettingsKey.didOnboard: false,
            SettingsKey.activeVehicleID: ""
        ])
    }

    private static var defaults: UserDefaults { .standard }

    static var speedLimit: Double { defaults.double(forKey: SettingsKey.speedLimit) }
    static var sensitivity: Sensitivity {
        Sensitivity(rawValue: defaults.string(forKey: SettingsKey.sensitivity) ?? "") ?? .normal
    }
    static var excludeStops: Bool { defaults.bool(forKey: SettingsKey.excludeStops) }
    static var keepAwake: Bool { defaults.bool(forKey: SettingsKey.keepAwake) }
    static var stopDelay: TimeInterval { Double(max(1, defaults.integer(forKey: SettingsKey.stopDelayMinutes))) * 60 }
    static var autoDetect: Bool { defaults.bool(forKey: SettingsKey.autoDetect) }
    static var serverURL: String { (defaults.string(forKey: SettingsKey.serverURL) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    static var serverToken: String { (defaults.string(forKey: SettingsKey.serverToken) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    static var notifyTripEnd: Bool { defaults.bool(forKey: SettingsKey.notifyTripEnd) }
    static var haptics: Bool { defaults.bool(forKey: SettingsKey.haptics) }
}

import Foundation
import Observation

/// Destinations ouvertes depuis l'extérieur de l'app (toucher une notification) : l'écran voulu s'affiche directement.
enum AppRoute: Equatable {
    case home
    case trip(UUID)
    case stats(StatsPeriod)
    case settings(SettingsSection)

    /// Forme texte stockée dans la notification (`userInfo["route"]`).
    var rawValue: String {
        switch self {
        case .home: return "home"
        case .trip(let id): return "trip:" + id.uuidString
        case .stats(let period): return "stats:" + period.rawValue
        case .settings(let section): return "settings:" + section.rawValue
        }
    }

    init?(rawValue: String) {
        let parts = rawValue.split(separator: ":", maxSplits: 1).map(String.init)
        guard let kind = parts.first else { return nil }
        let value = parts.count > 1 ? parts[1] : ""
        switch kind {
        case "home": self = .home
        case "trip":
            guard let id = UUID(uuidString: value) else { return nil }
            self = .trip(id)
        case "stats":
            guard let period = StatsPeriod(rawValue: value) else { return nil }
            self = .stats(period)
        case "settings":
            guard let section = SettingsSection(rawValue: value) else { return nil }
            self = .settings(section)
        default: return nil
        }
    }

    /// Onglet qui porte la destination : 0 Accueil, 1 Trajets, 2 Bilan, 3 Profil.
    var tab: Int {
        switch self {
        case .home: return 0
        case .trip: return 1
        case .stats: return 2
        case .settings: return 3
        }
    }
}

/// Aiguillage unique : la notification dépose une destination, l'onglet concerné la consomme dès qu'il est affiché.
@MainActor
@Observable
final class AppRouter {
    static let shared = AppRouter()

    var pending: AppRoute?

    func open(_ route: AppRoute) { pending = route }

    /// Renvoie la destination en attente et la retire, si elle intéresse le filtre donné.
    func take<T>(_ extract: (AppRoute) -> T?) -> T? {
        guard let pending, let value = extract(pending) else { return nil }
        self.pending = nil
        return value
    }
}

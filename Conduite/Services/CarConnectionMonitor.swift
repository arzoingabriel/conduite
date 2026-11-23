import Foundation
import AVFoundation

/// Détecte une connexion à la voiture (CarPlay ou Bluetooth audio) à partir de la sortie audio du téléphone.
///
/// Limites réelles d'iOS : aucune API publique ne réveille une app fermée à la connexion Bluetooth ou CarPlay.
/// Ce signal n'est donc exploité que lorsque l'app s'exécute (suivi en cours, réveil par la zone de stationnement).
/// Il sert d'indice : il accélère le démarrage et la fin du suivi, mais ne déclenche jamais seul un trajet,
/// pour éviter les faux départs avec un casque ou une enceinte.
final class CarConnectionMonitor {
    static let shared = CarConnectionMonitor()

    private(set) var isCarConnected = false
    var onChange: ((Bool) -> Void)?
    private var started = false

    /// Nom de la sortie audio externe actuelle (pour l'associer à la voiture dans les réglages).
    var currentExternalOutputName: String? {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        return outputs.first { [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .carAudio].contains($0.portType) }?.portName
    }

    func start() {
        guard !started else { return }
        started = true
        // Catégorie non intrusive : ne coupe pas la musique, n'active pas de mode audio en arrière-plan.
        try? AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil,
                                               queue: .main) { [weak self] _ in self?.evaluate() }
        evaluate()
    }

    func evaluate() {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        let names = AppSettings.carBluetoothNames
        let connected = outputs.contains { port in
            port.portType == .carAudio || (names.contains(port.portName)
                && [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE].contains(port.portType))
        }
        guard connected != isCarConnected else { return }
        isCarConnected = connected
        onChange?(connected)
    }
}

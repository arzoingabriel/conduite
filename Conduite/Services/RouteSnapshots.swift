import Foundation
import MapKit
import UIKit
import SwiftUI
import os

/// Vignette satellite d'un trajet : la vraie carte (Apple Plans) cadrée sur le tracé, avec le tracé dessiné dessus.
/// Générée une seule fois par trajet puis gardée sur le disque : la liste reste instantanée et fonctionne hors connexion
/// pour les trajets déjà vus. Sans réseau ou en cas d'échec, la liste garde la silhouette simple (voir `RouteGlyph`).
final class RouteSnapshotStore: @unchecked Sendable {
    static let shared = RouteSnapshotStore()

    private let memory = NSCache<NSString, UIImage>()
    private let limiter = SnapshotLimiter(limit: 2)
    private let directory: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        let url = base.appendingPathComponent("RouteSnapshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    // MARK: Fonctions pures (testées)

    /// Région carrée (en mètres) qui contient tout le tracé avec de l'air autour. Plancher : on ne zoome jamais à l'excès.
    static func region(for path: [GeoPoint]) -> MKCoordinateRegion? {
        guard let minLat = path.map(\.latitude).min(), let maxLat = path.map(\.latitude).max(),
              let minLon = path.map(\.longitude).min(), let maxLon = path.map(\.longitude).max() else { return nil }
        let midLat = (minLat + maxLat) / 2
        let midLon = (minLon + maxLon) / 2
        let cosLat = max(cos(midLat * .pi / 180), 0.1)
        let side = max(max(maxLat - minLat, (maxLon - minLon) * cosLat) * 1.7, 0.004)
        return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: midLat, longitude: midLon),
                                  span: MKCoordinateSpan(latitudeDelta: side, longitudeDelta: side / cosLat))
    }

    /// Vrai si l'image est quasi uniforme (tuiles absentes) : une vraie imagerie satellite a toujours du relief.
    static func isBlank(_ image: UIImage) -> Bool { contrast(of: image) < 5 }

    /// Écart-type de la luminance sur 16 x 16 points : ~0 pour une image unie, plusieurs dizaines pour de l'imagerie.
    static func contrast(of image: UIImage) -> Double {
        guard let cg = image.cgImage else { return 0 }
        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .none
            context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return 0 }
        let lumas = (0..<(side * side)).map {
            0.299 * Double(pixels[$0 * 4]) + 0.587 * Double(pixels[$0 * 4 + 1]) + 0.114 * Double(pixels[$0 * 4 + 2])
        }
        let mean = lumas.reduce(0, +) / Double(lumas.count)
        let variance = lumas.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(lumas.count)
        return variance.squareRoot()
    }

    /// Clé stable (identique d'un lancement à l'autre) : change si le tracé change, par exemple après une fusion.
    static func cacheKey(id: UUID, path: [GeoPoint], size: CGSize, scale: CGFloat) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for point in path {
            for value in [Int((point.latitude * 100_000).rounded()), Int((point.longitude * 100_000).rounded())] {
                hash = (hash ^ UInt64(bitPattern: Int64(value))) &* 1_099_511_628_211
            }
        }
        return "v2-\(id.uuidString)-\(String(hash, radix: 16))-\(Int(size.width))x\(Int(size.height))@\(Int(scale))"
    }

    // MARK: Accès

    private let inFlight = OSAllocatedUnfairLock<[String: Task<UIImage?, Never>]>(initialState: [:])

    func image(id: UUID, path: [GeoPoint], size: CGSize, scale: CGFloat) async -> UIImage? {
        guard path.count > 1 else { return nil }
        let key = Self.cacheKey(id: id, path: path, size: size, scale: scale)
        if let cached = memory.object(forKey: key as NSString) { return cached }

        let file = directory.appendingPathComponent(key + ".png")
        if let data = try? Data(contentsOf: file), let image = UIImage(data: data, scale: scale) {
            memory.setObject(image, forKey: key as NSString)
            return image
        }

        // Le rendu vit sa propre vie : faire défiler la liste (qui annule les tâches des lignes) ne l'interrompt pas,
        // et deux lignes identiques partagent le même travail.
        let task: Task<UIImage?, Never> = inFlight.withLock { running in
            if let existing = running[key] { return existing }
            let created = Task<UIImage?, Never> { [self] in
                let result = await produce(key: key, file: file, path: path, size: size, scale: scale)
                inFlight.withLock { $0[key] = nil }
                return result
            }
            running[key] = created
            return created
        }
        return await task.value
    }

    private func produce(key: String, file: URL, path: [GeoPoint], size: CGSize, scale: CGFloat) async -> UIImage? {
        await limiter.acquire()
        var result: UIImage?
        for attempt in 0..<2 where result == nil {
            if attempt > 0 { try? await Task.sleep(nanoseconds: 1_500_000_000) }
            result = await render(path: path, size: size, scale: scale)
        }
        await limiter.release()
        guard let image = result else { return nil }
        memory.setObject(image, forKey: key as NSString)
        if let png = image.pngData() { try? png.write(to: file, options: .atomic) }
        return image
    }

    // MARK: Diagnostic (affiché dans Profil > À propos)

    private static let statusKey = "routeSnapshotStatus"

    static func record(_ message: String) {
        let stamp = Date().formatted(date: .omitted, time: .shortened)
        UserDefaults.standard.set("\(message) (\(stamp))", forKey: statusKey)
    }

    static var statusText: String {
        UserDefaults.standard.string(forKey: statusKey) ?? "Pas encore générées"
    }

    // MARK: Rendu

    private func render(path: [GeoPoint], size requested: CGSize, scale: CGFloat) async -> UIImage? {
        guard let region = Self.region(for: path) else { return nil }
        let options = MKMapSnapshotter.Options()
        options.region = region
        options.size = requested
        options.scale = scale
        options.mapType = .satellite
        options.pointOfInterestFilter = .excludingAll
        options.showsBuildings = false

        let snapshot: MKMapSnapshotter.Snapshot? = await withCheckedContinuation { continuation in
            let snapshotter = MKMapSnapshotter(options: options)
            snapshotter.start(with: .main) { snapshot, error in
                if let error { Self.record("Plans : \(error.localizedDescription)") }
                else if snapshot == nil { Self.record("Plans n'a rien renvoyé") }
                continuation.resume(returning: snapshot)
                withExtendedLifetime(snapshotter) {}
            }
        }
        guard let snapshot else { return nil }
        // Sans réseau, Plans renvoie parfois une vignette unie « sans données » : on ne la garde pas (ni en mémoire, ni sur disque).
        let contrast = Self.contrast(of: snapshot.image)
        guard contrast >= 5 else {
            Self.record("Fonds de carte vides (contraste \(Int(contrast))) : connexion requise ?")
            return nil
        }
        Self.record("Carte reçue (contraste \(Int(contrast)))")

        let size = snapshot.image.size
        let base = min(size.width, size.height)
        let renderer = UIGraphicsImageRenderer(size: size, format: {
            let format = UIGraphicsImageRendererFormat()
            format.scale = snapshot.image.scale
            format.opaque = true
            return format
        }())
        return renderer.image { context in
            UIColor.black.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            snapshot.image.draw(at: .zero)
            // Léger voile sombre : le tracé blanc ressort sur n'importe quelle imagerie.
            UIColor.black.withAlphaComponent(0.22).setFill()
            context.fill(CGRect(origin: .zero, size: size))

            let raw = path.map { snapshot.point(for: CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)) }
            let points = RouteGlyph.simplified(raw, tolerance: RouteGlyph.tolerance(for: base))
            guard points.count > 1 else { return }
            let line = UIBezierPath(cgPath: RouteGlyph.roundedPath(points, radius: base * 0.09).cgPath)
            line.lineCapStyle = .round
            line.lineJoinStyle = .round

            UIColor.white.withAlphaComponent(0.16).setStroke()
            line.lineWidth = base * 0.10
            line.stroke()
            UIColor.black.withAlphaComponent(0.35).setStroke()
            line.lineWidth = base * 0.055
            line.stroke()
            UIColor.white.setStroke()
            line.lineWidth = base * 0.028
            line.stroke()

            // Départ : cercle évidé. Arrivée : point plein.
            let r = base * 0.045
            let start = UIBezierPath(ovalIn: CGRect(x: points[0].x - r, y: points[0].y - r, width: r * 2, height: r * 2))
            UIColor.black.withAlphaComponent(0.55).setFill(); start.fill()
            UIColor.white.setStroke(); start.lineWidth = base * 0.022; start.stroke()

            let end = points[points.count - 1]
            let rEnd = r * 1.05
            let endCircle = UIBezierPath(ovalIn: CGRect(x: end.x - rEnd, y: end.y - rEnd, width: rEnd * 2, height: rEnd * 2))
            UIColor.white.setFill(); endCircle.fill()
            UIColor.black.withAlphaComponent(0.35).setStroke(); endCircle.lineWidth = base * 0.012; endCircle.stroke()
        }
    }
}

/// Au plus deux vignettes générées à la fois : le service de cartes limite les requêtes rapprochées.
actor SnapshotLimiter {
    private let limit: Int
    private var running = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) { self.limit = limit }

    func acquire() async {
        if running < limit { running += 1; return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func release() {
        if waiting.isEmpty { running = max(0, running - 1) } else { waiting.removeFirst().resume() }
    }
}

/// Bandeau carte d'une ligne de la liste : la silhouette d'abord (instantanée), puis la carte satellite qui apparaît en fondu
/// et se fond dans la carte du trajet.
struct RouteMapBanner: View {
    let id: UUID
    let path: [GeoPoint]
    var width: CGFloat = 108
    var height: CGFloat = 104

    @State private var map: UIImage?
    @Environment(\.displayScale) private var displayScale

    private var requestedSize: CGSize { CGSize(width: width * 2, height: height * 2) }

    var body: some View {
        ZStack {
            Theme.cardStrong
            // La silhouette n'est qu'un repli : dès que la carte est là, elle disparaît (jamais deux tracés superposés).
            if map == nil { RouteGlyph(path: path, size: min(width, height) * 0.62) }
            if let map {
                Image(uiImage: map)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            }
        }
        .frame(width: width, height: height)
        .clipped()
        // Fondu vers la carte de la ligne : l'image se dissout dans le fond, sans bord net.
        .overlay {
            LinearGradient(stops: [.init(color: .clear, location: 0.55), .init(color: Theme.card, location: 1)],
                           startPoint: .leading, endPoint: .trailing)
        }
        .task(id: RouteSnapshotStore.cacheKey(id: id, path: path, size: requestedSize, scale: displayScale)) {
            let image = await RouteSnapshotStore.shared.image(id: id, path: path, size: requestedSize, scale: displayScale)
            withAnimation(.easeOut(duration: 0.25)) { map = image }
        }
        .accessibilityHidden(true)
    }
}

import SwiftUI
import UIKit

struct CardModifier: ViewModifier {
    var padding: CGFloat = 20

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).stroke(Theme.hairline, lineWidth: 0.5))
    }
}

extension View {
    func card() -> some View { modifier(CardModifier()) }

    /// Carte sans marge intérieure (photo pleine largeur, listes).
    func cardFlush() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).stroke(Theme.hairline, lineWidth: 0.5))
    }
}

/// Petit titre en capitales espacées, sobre : remplace les icônes devant les libellés.
struct Eyebrow: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.7)
            .foregroundStyle(Theme.textSecondary)
    }
}

/// Chiffre clé : libellé discret, grande valeur arrondie. Aucune icône (les paramètres `icon` et `tint` sont conservés
/// pour la compatibilité des écrans, mais ne sont plus affichés).
struct StatCard: View {
    let title: String
    let value: String
    var unit: String = ""
    var icon: String = ""
    var tint: Color = Theme.accent

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow(title).lineLimit(1).minimumScaleFactor(0.8)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 30, weight: .medium))
                    .tracking(-0.6)
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                if !unit.isEmpty {
                    Text(unit).font(.subheadline).foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .card()
        .accessibilityElement(children: .combine)
    }
}

/// Vignette du véhicule : sa photo si elle existe, sinon ses initiales. C'est le « vrai véhicule » des listes.
struct VehicleAvatar: View {
    let vehicle: Vehicle?
    var size: CGFloat = 46
    /// Texte affiché à la place des initiales (ex. « Tram » pour un transport en commun).
    var fallback: String?
    /// Symbole neutre affiché à la place des initiales (déplacement hors voiture : aucun mode n'est affirmé).
    var symbol: String?

    private var monogram: String {
        if let fallback { return fallback }
        let words = (vehicle?.name ?? "").split(separator: " ").prefix(2)
        let letters = words.compactMap { $0.first }.map { String($0).uppercased() }.joined()
        return letters.isEmpty ? "–" : letters
    }

    var body: some View {
        ZStack {
            if let image = VehicleImageCache.thumb(for: vehicle) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Theme.cardStrong
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: size * 0.38, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    Text(monogram)
                        .font(.system(size: size * 0.32, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
        // Vignette rectangulaire : une voiture est plus large que haute, elle reste entière et lisible.
        .frame(width: size * 1.55, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// Bandeau photo pleine largeur. La taille de l'image ne influence jamais la mise en page : elle est dessinée
/// dans un cadre dont la largeur est celle de l'écran (sans cela, une photo large élargissait toute la page).
struct PhotoBanner: View {
    let image: UIImage
    var height: CGFloat = 176
    /// Fond derrière la voiture détourée : transparent dans une carte, la couleur de carte ailleurs.
    var background: Color = .clear

    var body: some View {
        background
            .frame(height: height)
            .frame(maxWidth: .infinity)
            .overlay {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(.horizontal, 12)
            }
            .clipped()
            .accessibilityHidden(true)
    }
}

/// Étiquette discrète : un point de couleur et du texte, sans icône.
struct PillLabel: View {
    let text: String
    var icon: String?
    var color: Color = Theme.accent

    /// Étiquette discrète : filet fin, aucun aplat. La couleur n'apparaît que pour une alerte ou une info clé.
    private var isNeutral: Bool { color == Theme.textSecondary }

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .tracking(0.2)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(isNeutral ? Theme.textSecondary : color)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .overlay(Capsule().stroke(isNeutral ? Theme.hairline : color.opacity(0.35), lineWidth: 1))
    }
}

/// Icône de statut de synchronisation : verte = envoyé, orange = en attente.
struct SyncIcon: View {
    let trip: Trip
    @Environment(LocalSyncService.self) private var sync

    var body: some View {
        if sync.isEnabled {
            Image(systemName: trip.isSynced ? "checkmark.icloud.fill" : "arrow.triangle.2.circlepath.icloud")
                .foregroundStyle(trip.isSynced ? Theme.good : Theme.warn)
                .accessibilityLabel(trip.isSynced ? "Synchronisé" : "En attente de synchronisation")
        }
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    var color: Color = Theme.accent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(color == Theme.accent ? Theme.onAccent : Color.white)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(color, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Theme.accent)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(Theme.cardStrong, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// Bandeau expliquant un problème qui empêcherait l'enregistrement automatique.
struct HealthBanner: View {
    let issue: HealthIssue
    let onAction: (HealthIssue.Action) -> Void

    private var color: Color {
        switch issue.level {
        case .critical: return Theme.bad
        case .warning: return Theme.warn
        case .info: return Theme.accent
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: issue.icon).font(.title3).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 4) {
                Text(issue.title).font(.subheadline.weight(.semibold))
                Text(issue.message).font(.footnote).foregroundStyle(Theme.textSecondary)
                if let action = issue.action, let title = issue.actionTitle {
                    Button(title) { onAction(action) }
                        .font(.footnote.weight(.semibold))
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Feuille de partage iOS (export CSV / GPX).
struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Silhouette du trajet : le tracé réel, redessiné en petit, départ (cercle vide) et arrivée (point plein).
/// Chaque trajet a ainsi sa propre forme, reconnaissable d'un coup d'œil dans la liste.
struct RouteGlyph: View {
    let path: [GeoPoint]
    var size: CGFloat = 48

    var body: some View {
        Canvas { context, canvas in
            let points = Self.simplified(projected(in: canvas), tolerance: Self.tolerance(for: canvas.width))
            guard points.count > 1 else { return }
            context.stroke(Self.smoothPath(points), with: .color(Color.primary.opacity(0.85)),
                           style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
            // Un seul repère : le point d'arrivée. Le départ se devine, le dessin reste sobre et homogène.
            let r: CGFloat = 3.2
            let end = points[points.count - 1]
            context.fill(Path(ellipseIn: CGRect(x: end.x - r, y: end.y - r, width: r * 2, height: r * 2)),
                         with: .color(Theme.signal))
        }
        .frame(width: size, height: size)
        .background(Theme.cardStrong.opacity(0.7), in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
        .accessibilityHidden(true)
    }

    /// Projette les coordonnées dans le cadre en gardant les proportions réelles (la longitude se resserre avec la latitude).
    private func projected(in canvas: CGSize) -> [CGPoint] {
        guard path.count > 1,
              let minLat = path.map(\.latitude).min(), let maxLat = path.map(\.latitude).max(),
              let minLon = path.map(\.longitude).min(), let maxLon = path.map(\.longitude).max() else { return [] }
        let midLat = (minLat + maxLat) / 2 * .pi / 180
        let width = max((maxLon - minLon) * cos(midLat), 1e-6)
        let height = max(maxLat - minLat, 1e-6)
        let inset: CGFloat = 11
        let scale = min((canvas.width - inset * 2) / width, (canvas.height - inset * 2) / height)
        let offsetX = (canvas.width - width * scale) / 2
        let offsetY = (canvas.height - height * scale) / 2
        return path.map {
            CGPoint(x: offsetX + ($0.longitude - minLon) * cos(midLat) * scale,
                    y: offsetY + (maxLat - $0.latitude) * scale)
        }
    }

    /// Simplification légère : on gomme le bruit du GPS (moins d'un point d'écart), jamais la forme du trajet.
    static func tolerance(for width: CGFloat) -> CGFloat { width * 0.018 }

    /// Ramer-Douglas-Peucker : ne garde que les virages qui comptent, pour des silhouettes toutes aussi épurées.
    static func simplified(_ points: [CGPoint], tolerance: CGFloat) -> [CGPoint] {
        guard points.count > 2, let first = points.first, let last = points.last else { return points }
        var farthest = 0
        var maxDistance: CGFloat = 0
        for index in 1..<(points.count - 1) {
            let d = distance(points[index], from: first, to: last)
            if d > maxDistance { maxDistance = d; farthest = index }
        }
        guard maxDistance > tolerance else { return [first, last] }
        let left = simplified(Array(points[0...farthest]), tolerance: tolerance)
        let right = simplified(Array(points[farthest...]), tolerance: tolerance)
        return Array(left.dropLast()) + right
    }

    private static func distance(_ p: CGPoint, from a: CGPoint, to b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let length = (dx * dx + dy * dy).squareRoot()
        guard length > 0 else { return ((p.x - a.x) * (p.x - a.x) + (p.y - a.y) * (p.y - a.y)).squareRoot() }
        return abs(dy * p.x - dx * p.y + b.x * a.y - b.y * a.x) / length
    }

    /// Courbe douce passant par les milieux des segments : les angles vifs disparaissent.
    static func smoothPath(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        if points.count == 2 { path.addLine(to: points[1]); return path }
        for index in 1..<(points.count - 1) {
            let mid = CGPoint(x: (points[index].x + points[index + 1].x) / 2, y: (points[index].y + points[index + 1].y) / 2)
            path.addQuadCurve(to: index == points.count - 2 ? points[points.count - 1] : mid, control: points[index])
        }
        return path
    }
}

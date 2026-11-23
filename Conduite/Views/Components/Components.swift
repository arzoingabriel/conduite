import SwiftUI
import UIKit

struct CardModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

extension View {
    func card() -> some View { modifier(CardModifier()) }
}

struct StatCard: View {
    let title: String
    let value: String
    var unit: String = ""
    let icon: String
    var tint: Color = Theme.accent

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(tint)
                Text(title).foregroundStyle(Theme.textSecondary)
            }
            .font(.footnote.weight(.medium))

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 28, weight: .bold, design: .rounded))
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

/// Icône de tête d'une ligne de trajet : voiture, passager ou transport en commun. Aucune note.
struct TripLeadingIcon: View {
    let trip: Trip

    private var symbol: String {
        if trip.transport == .transit { return "tram.fill" }
        return trip.isDriver ? "car.fill" : "person.2.fill"
    }

    private var tint: Color { trip.isDriver ? Theme.accent : Theme.textSecondary }

    var body: some View {
        ZStack {
            Circle().fill(tint.opacity(0.14))
            Image(systemName: symbol).font(.subheadline).foregroundStyle(tint)
        }
        .frame(width: 44, height: 44)
        .accessibilityLabel(trip.transport == .transit ? "Transport en commun" : (trip.isDriver ? "Conducteur" : "Passager"))
    }
}

struct PillLabel: View {
    let text: String
    var icon: String?
    var color: Color = Theme.accent

    var body: some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon) }
            Text(text)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(color)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(color.opacity(0.14), in: Capsule())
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
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(color, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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

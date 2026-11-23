import SwiftUI
import UserNotifications
import CoreLocation
import CoreMotion

struct OnboardingView: View {
    let onFinish: () -> Void

    @Environment(TelemetryManager.self) private var telemetry
    @State private var page = 0
    @State private var notificationsAllowed = false
    @State private var motionRequested = false

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                TabView(selection: $page) {
                    welcomePage.tag(0)
                    permissionsPage.tag(1)
                    readyPage.tag(2)
                }
                .tabViewStyle(.page(indexDisplayMode: .always))

                Button(page == 2 ? "Commencer" : "Continuer") {
                    if page < 2 { withAnimation { page += 1 } } else { onFinish() }
                }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
        }
        .task { await refreshNotificationStatus() }
    }

    // MARK: Pages

    private var welcomePage: some View {
        VStack(spacing: 22) {
            Spacer()
            Image("Logo")
                .resizable()
                .scaledToFit()
                .frame(width: 150, height: 150)
                .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
                .accessibilityHidden(true)
            Text("Conduite").font(.largeTitle.bold())
            Text("Vos trajets s'enregistrent tout seuls.\nVitesse, distance, arrêts, carburant : tout est suivi pour vous.")
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.textSecondary)
            Spacer()
        }
        .padding(.horizontal, 32)
    }

    private var permissionsPage: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 12)
            Text("Trois autorisations").font(.title.bold())
            Text("Pour fonctionner sans que vous y pensiez, l'app a besoin de :")
                .font(.subheadline).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)

            permissionRow(icon: "location.fill",
                          title: "Localisation « Toujours »",
                          detail: "Démarre le trajet même si l'app est fermée.",
                          done: telemetry.authorization == .authorizedAlways) {
                telemetry.requestPermissions()
            }
            permissionRow(icon: "figure.walk.motion",
                          title: "Mouvement et forme",
                          detail: "Reconnaît que vous roulez en voiture.",
                          done: motionRequested || ActivityMonitor.authorization == .authorized) {
                telemetry.activity.requestAuthorization()
                motionRequested = true
            }
            permissionRow(icon: "bell.fill",
                          title: "Notifications",
                          detail: "Résumé en fin de trajet.",
                          done: notificationsAllowed) {
                Task {
                    notificationsAllowed = await NotificationService.shared.requestAuthorization()
                }
            }
            Spacer()
        }
        .padding(.horizontal, 24)
    }

    private var readyPage: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "checkmark.seal.fill").font(.system(size: 70)).foregroundStyle(Theme.good)
            Text("C'est prêt").font(.title.bold())
            VStack(alignment: .leading, spacing: 14) {
                tip("car.fill", "Montez en voiture et roulez : le trajet démarre automatiquement.")
                tip("person.2.fill", "Passager ? Ouvrez le trajet et désactivez « J'étais le conducteur ».")
                tip("xmark.app.fill", "Ne fermez pas l'app depuis le sélecteur d'applications : iOS ne la relancerait plus.")
            }
            Spacer()
        }
        .padding(.horizontal, 32)
    }

    // MARK: Éléments

    private func permissionRow(icon: String, title: String, detail: String, done: Bool,
                               action: @escaping () -> Void) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(Theme.accent)
                .frame(width: 40, height: 40)
                .background(Theme.accent.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.footnote).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            if done {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.good).font(.title2)
            } else {
                Button("Autoriser", action: action)
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
            }
        }
        .card()
    }

    private func tip(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundStyle(Theme.accent).frame(width: 26)
            Text(text).font(.subheadline)
        }
    }

    private func refreshNotificationStatus() async {
        let status = await NotificationService.authorizationStatus()
        notificationsAllowed = status == .authorized || status == .provisional
    }
}

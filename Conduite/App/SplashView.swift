import SwiftUI

/// Écran d'accueil : l'arc du logo seul, sur fond blanc, à l'identique de l'écran de lancement système (aucun saut),
/// puis un fondu vers l'app. Toujours clair, quel que soit le thème de l'iPhone.
struct SplashView: View {
    var body: some View {
        ZStack {
            Color.white.ignoresSafeArea()
            Image("SplashArc")
                .resizable()
                .scaledToFit()
                .frame(width: 220)
        }
        .environment(\.colorScheme, .light)
        .accessibilityHidden(true)
    }
}

# Conduite

App iPhone (iOS 17+, SwiftUI) qui enregistre automatiquement vos trajets en voiture, calcule des statistiques factuelles (vitesses, distances, arrêts, carburant), détecte les transports en commun et analyse chaque trajet. **Aucun score, aucune note.**

> **Statut.** Le code compile et ses tests automatiques passent dans le cloud (voir `docs/COMPTE_RENDU.md`). Il n'a **jamais été essayé dans un vrai véhicule** : les seuils de détection (démarrage, fin de trajet, métro, événements) doivent être validés sur vos trajets réels.

## Documentation

- [`docs/COMPTE_RENDU.md`](docs/COMPTE_RENDU.md) : ce qui existait, conservé, modifié, ajouté, supprimé, tests, limites, essais restants.
- [`docs/RECHERCHE.md`](docs/RECHERCHE.md) : recherche technique (démarrage automatique, Bluetooth/CarPlay, stationnement, limitations de vitesse, métro/train) et sources.

## Structure

```
project.yml                 Description du projet (XcodeGen génère le .xcodeproj)
Conduite/
  App/         ConduiteApp, RootView, Persistence (SwiftData + copie de sécurité avant migration), AppIntents (Siri)
  Models/      Trip, LocationPoint, DrivingEvent, SavedPlace, Vehicle (+ FuelEntry), TripAnalysis, Enums
  Services/    TelemetryManager (GPS, capteurs, détection auto), ActivityMonitor, CarConnectionMonitor,
               TripAnalyzer + AnalysisEngine (arrêts, stationnement, nuit, pertes de signal, métro/train),
               RoadNetwork + RoadAnalysisService (routes, limitations : OpenStreetMap),
               PlaceIntelligence (trajets similaires, aller-retour, destinations récurrentes), PlaceClassifier,
               FuelMath, NotificationService, ExportService + PDFReports, LocalSyncService, HealthChecker
  ViewModels/  TripDetailViewModel (+ ReplayController), StatsViewModel, VehicleViewModel
  Views/       Home, Live, History, Vehicles, Stats, Settings, Onboarding, Components
  Debug/       SimulationService (mode simulation)
ConduiteTests/  Tests unitaires et d'intégration (base en mémoire)
server/serveur_test.py      Petit serveur de réception (Python, aucune dépendance)
.github/workflows/          Tests + build cloud → Conduite.ipa
docs/                       Compte rendu et recherche
```

## Les quatre onglets

1. **Conduite** : tableau de bord du véhicule (compteur estimé, semaine, graphique 7 jours, carburant, stationnement de la voiture, activité récente). Un petit bouton « lecture » permet un démarrage manuel ; sinon tout est automatique. Pendant un trajet : vitesse en grand, 4 chiffres, pause/terminer.
2. **Trajets** : historique par jour, recherche (lieu, véhicule, nom), filtres Tous / Conducteur / Passager et trajets de nuit, balayage pour passer en passager. Chaque ligne : lieux, heure, distance, durée, vitesse max, moyenne en mouvement, arrêts.
3. **Bilan** (statistiques seulement) : 7 jours / 30 jours / total (distance, temps, trajets, vitesses moyennes globale et en mouvement, maximum), carburant (dépenses saisies et estimées, distinguées), conduite de nuit, types de route, bilan mensuel PDF.

4. **Profil** : tout ce qui se règle ou se gère, rangé par rubrique avec un résumé sous chaque ligne : véhicules, lieux, voiture et Bluetooth, conduite et alertes, suivi automatique, apparence, données et exports, analyse routière, serveur local, à propos. Les alertes d'autorisation manquante y apparaissent aussi.

Le détail d'un trajet garde la carte en haut et se lit en trois pages (Résumé, Analyses, Options). Il réunit : carte et graphique de vitesse synchronisés (par horodatage), relecture animée 1×/2×/4×, arrêts classés, vitesses par plage, limitations de vitesse, accélérations et freinages, carburant estimé, qualité GPS, stationnement, comparaison avec les trajets similaires, aller-retour. Les analyses secondaires sont repliées.

## Installer sur votre iPhone (compte Apple gratuit)

1. **Compilation cloud** : sur GitHub (`arzoingabriel/conduite`), onglet *Actions* → *Build IPA* → téléchargez l'artefact `Conduite-ipa`.
2. **Installation** avec **AltStore** (voir le guide d'installation) : AltServer sur le PC, AltStore sur l'iPhone, puis « Sideload .ipa » en maintenant Maj.
3. **Renouvellement** : un Apple ID gratuit limite l'app à 7 jours ; AltStore la renouvelle seul si le PC est allumé sur le même Wi-Fi. **Réinstaller par-dessus, ne jamais supprimer l'app** : les données sont conservées.
4. **Réglages iPhone** : localisation sur **Toujours**, *Mouvement et forme* activé, *Actualisation en arrière-plan* activée. Ne pas fermer l'app depuis le sélecteur d'applications.

Au premier lancement après une mise à jour, une **copie de sécurité de la base** est faite automatiquement avant toute migration.

## Sauvegarde

- **iCloud / CloudKit : impossible avec un compte Apple gratuit** (il exige un compte développeur payant). Le code est prêt : avec un compte payant, ajouter `ICLOUD` aux conditions de compilation et les capacités iCloud (voir plus bas).
- **En attendant** : *Réglages → Données → Exporter → Sauvegarde complète (JSON)*, à enregistrer dans l'app Fichiers (iCloud Drive). *Restaurer une sauvegarde* la réimporte sur le même iPhone ou un autre, par fusion : rien n'est supprimé ni écrasé.
- Les trajets peuvent aussi être envoyés vers un serveur local (voir plus bas).

### Passer en CloudKit (compte payant, 99 €/an)

1. Dans `project.yml`, ajouter `ICLOUD` aux `SWIFT_ACTIVE_COMPILATION_CONDITIONS`.
2. Créer `Conduite/Conduite.entitlements` avec le conteneur iCloud (CloudKit) et les modes d'arrière-plan, l'ajouter à la cible.
3. Compiler et signer avec un certificat développeur. Les modèles respectent déjà les règles CloudKit (valeurs par défaut partout, relations optionnelles, pas de `unique`). La résolution des conflits est celle de SwiftData/CloudKit (dernier écrit gagne).

## Exports

*Réglages → Données → Exporter* : sauvegarde JSON complète, historique CSV, statistiques CSV, bilan du mois PDF. Dans un trajet : rapport PDF, CSV, GPX, JSON. Les unités, les dates (ISO 8601) et les indicateurs de fiabilité (précision GPS, valeurs estimées) sont inclus.

## Serveur local de test

```powershell
python server\serveur_test.py            # port 8080
python server\serveur_test.py 9000 macle # port 9000 + clé d'accès
```
Dans l'app : *Bilan → Réglages → Serveur local* → `http://<IP du PC>:8080`. Contrat : `POST /api/trips` (JSON, en-tête `X-Api-Key` facultatif), `GET /health`.

## Mode simulation

*Bilan → Réglages → Mode simulation* : véhicule de démonstration, trajet complet, trajet de tram (doit être détecté comme transport en commun), conduite simulée en direct. Pour retirer ces outils : supprimer `SIMULATION` dans `project.yml`.

## Notifications (exactement cinq)

Fin de trajet · bilan hebdomadaire · bilan mensuel · nouvelle vitesse maximale · localisation désactivée. Textes exacts, aucune autre notification dans le code. Voir `docs/COMPTE_RENDU.md`.

## Limites à connaître

Voir `docs/COMPTE_RENDU.md` (limites techniques et essais restants) et `docs/RECHERCHE.md`.

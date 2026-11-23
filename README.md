# Conduite

App iPhone (iOS 17+, SwiftUI) qui enregistre automatiquement vos trajets en voiture, détecte freinages / accélérations / virages brusques et excès de vitesse, calcule un score de conduite et envoie les trajets vers un serveur local.

> **Statut : code complet, jamais compilé.** Il a été écrit sur Windows, sans Xcode. La première compilation dans le cloud (étape 2) peut afficher des erreurs à corriger : c'est normal, envoyez-les et on les règle.

## Structure

```
project.yml                 Description du projet (XcodeGen génère le .xcodeproj)
Conduite/
  App/         ConduiteApp, RootView, Persistence (SwiftData), AppIntents (Siri/Raccourcis)
  Models/      Trip, LocationPoint, DrivingEvent, SavedPlace, Vehicle (+ FuelEntry), Enums
  Services/    TelemetryManager (GPS + capteurs + détection auto), ActivityMonitor,
               LocalSyncService, NotificationService, ScoreCalculator, TripNamer, ExportService, HealthChecker
  ViewModels/  TripDetailViewModel, StatsViewModel
  Views/       Home, Live, History, Vehicles, Stats, Settings, Onboarding, Components
  Debug/       SimulationService (mode simulation)
server/serveur_test.py      Petit serveur de réception (Python, aucune dépendance)
.github/workflows/          Build cloud → Conduite.ipa
```

## Véhicules, kilométrage et carburant

La page d'accueil est un tableau de bord du **véhicule actif** (compteur estimé, score, semaine, graphique 7 jours, consommation et coût au km). Le démarrage manuel est un petit bouton « lecture » en haut à droite ; le reste est automatique.

- **Compteur estimé** = dernier compteur saisi + kilomètres des trajets où vous étiez conducteur depuis cette date. Recalez-le à tout moment via *Modifier* sur la fiche du véhicule.
- **Rattachement** : chaque nouveau trajet est rattaché au véhicule sélectionné sur l'accueil. On peut le changer dans le détail du trajet.
- **Carburant** : saisissez vos pleins (quantité, prix, compteur). La consommation et le coût au km se calculent entre deux **pleins complets** dont le compteur est renseigné.
- **Statistiques** : le bilan peut être filtré par véhicule dès qu'il y en a deux.

## Installer sur votre iPhone (compte Apple gratuit)

**1. Mettre le projet sur GitHub** (compte gratuit) : créez un dépôt privé `conduite`, puis poussez ce dossier.

**2. Compiler dans le cloud** : sur GitHub, onglet *Actions* → *Build IPA* → *Run workflow*. Au bout de ~10 min, téléchargez l'artefact `Conduite-ipa` (dézippez : `Conduite.ipa`).

**3. Installer depuis le PC Windows** avec **AltStore** (https://altstore.io) :
- installez iTunes et iCloud pour Windows (versions du site d'Apple, pas du Microsoft Store), puis AltServer ;
- branchez l'iPhone, installez AltStore dessus via AltServer ;
- dans AltStore, *My Apps* → `+` → choisissez `Conduite.ipa`.

**4. Renouvellement** : un Apple ID gratuit limite l'app à 7 jours. AltServer la renouvelle tout seul si le PC est allumé sur le même Wi-Fi. Mettre AltServer en démarrage automatique de Windows. **Toujours réinstaller par-dessus : ne jamais supprimer l'app**, sinon les trajets sont perdus.

**5. Réglages iPhone** : localisation sur **Toujours**, *Mouvement et forme* activé, *Actualisation en arrière-plan* activée. Ne pas fermer l'app depuis le sélecteur d'applications.

## Passer au compte payant (99 €/an)

Apps valables 1 an, et sauvegarde iCloud possible :
1. Dans `project.yml`, ajouter `ICLOUD` aux `SWIFT_ACTIVE_COMPILATION_CONDITIONS`.
2. Créer `Conduite/Conduite.entitlements` avec le conteneur iCloud (CloudKit) et l'ajouter à la cible.
3. Compiler et signer avec Xcode (Mac) ou un service de build avec votre certificat.

## Serveur local de test

```powershell
python server\serveur_test.py            # port 8080
python server\serveur_test.py 9000 macle # port 9000 + clé d'accès
```
Dans l'app : *Bilan → Réglages → Serveur local* → `http://<IP du PC>:8080`. Les trajets arrivent dans `server/trips/`. Contrat : `POST /api/trips` (JSON, en-tête `X-Api-Key` facultatif), `GET /health`.

## Mode simulation

*Bilan → Réglages → Mode simulation* : génère un trajet complet avec événements (ou lance une conduite simulée en direct) sans bouger. Pour retirer ces outils : supprimer `SIMULATION` dans `project.yml`.

## Limites à connaître

- **Démarrage automatique** : iOS réveille l'app quand vous sortez d'un cercle de 150 m autour de la voiture garée. Les premières dizaines de mètres peuvent manquer.
- **Train / bus** : iOS ne distingue pas ces trajets d'une voiture. Utilisez « Je n'étais pas conducteur ».
- **Détection d'événements** : repose sur la boussole du téléphone pour orienter les axes ; elle est moins fiable si le téléphone est dans une poche ou bougé. Un repli GPS détecte les freinages très forts.
- **Non fait** : widget et Live Activity (extensions séparées, à revoir avec un compte payant), détection de choc, Apple Watch.

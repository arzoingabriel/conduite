# Compte rendu : évolution de Conduite

Ce document répond à la partie 16 du cahier des charges. Il distingue toujours ce qui est **vérifié** (compilation et tests automatiques dans le cloud) de ce qui reste **à valider dans un véhicule réel**.

## 1. Ce qui existait avant (audit)

| Fonction | État avant |
|---|---|
| Suivi GPS, distance, durée, vitesse lissée | **Fonctionnel** (jamais essayé en véhicule) |
| Démarrage automatique (zone de 150 m, changement de position, vérification courte) | **Fonctionnel** sur le papier, jamais essayé en véhicule |
| Fin automatique après un arrêt | **Partiel** : un délai fixe, sans détection des arrêts intermédiaires |
| Événements (freinage, accélération, virage, vitesse) | **Fonctionnel**, seuils non validés en véhicule |
| Score de conduite | **Présent** (refusé) |
| Notification de fin de trajet | **Fonctionnelle**, textes différents de ceux demandés |
| Bluetooth / CarPlay | **Inexistant** |
| Stationnement | **Inexistant** (une zone de réveil seulement) |
| Pertes de signal | **Partiel** : la distance en ligne droite s'ajoutait sans être signalée |
| Recherche dans l'historique | **Inexistante** (le cahier des charges la supposait présente) |
| Filtres Tous / Conducteur / Passager | **Fonctionnels** |
| Carte colorée, graphique de vitesse | **Fonctionnels**, non synchronisés ; la « relecture » n'était qu'un curseur sans animation |
| Véhicules, compteur estimé, pleins, consommation | **Fonctionnels** |
| Lieux | **Partiel** : nommage des trajets seulement |
| Exports | CSV et GPX par trajet **fonctionnels** ; JSON et PDF **inexistants** |
| Synchronisation vers un serveur local | **Fonctionnelle** (serveur de test vérifié) |
| iCloud / CloudKit | **Désactivé** (compte Apple gratuit) |
| Détection transport en commun | **Inexistante** |

## 2. Ce qui a été conservé

Les trois onglets (Conduite, Trajets, Bilan), l'identité visuelle (fond clair, cartes blanches, bleu, vert, orange, rouge), le démarrage automatique, le suivi GPS, les événements, les véhicules, les pleins, le serveur local, le mode simulation, les filtres Tous / Conducteur / Passager, le balayage passager, le thème clair/sombre. Les données existantes sont conservées : les nouveaux champs ont des valeurs par défaut (migration légère SwiftData), et une copie de la base est faite avant toute migration.

## 3. Ce qui a été modifié

- **Suivi** : pertes de signal comptées comme déplacement estimé et signalées ; arrêt final confirmé par l'immobilité de la position (un véhicule qui avance au pas relance le compte) ; vitesses GPS peu fiables et horodatages en doublon rejetés ; reprise après un arrêt de moins de 4 minutes, au même endroit, fusionnée en un seul trajet ; indice Bluetooth / CarPlay.
- **Fin de trajet** : les positions de l'arrêt final servent d'abord à localiser la voiture, puis sont retirées.
- **Notifications** : réduites aux cinq demandées, avec les textes exacts.
- **Vitesse moyenne** : deux indicateurs distincts, globale et en mouvement, cohérents partout.
- **Écrans** : accueil (stationnement, lieu récurrent, carburant mesuré ou estimé, durée habituelle), historique (recherche, trajets de nuit, lieux), détail (refondu), bilan (carburant, nuit, types de route, PDF), réglages (lieux, voiture, analyse routière, exports, restauration).
- **Logo** : fichier fourni utilisé tel quel (redimensionné à 1024 px, sans recadrage ni retouche) pour l'icône et l'accueil de première utilisation.

## 4. Ce qui a été ajouté

Détection des arrêts et classement (feu, embouteillage, arrêt temporaire, pause, stationnement) · phases de conduite (usage interne) · position de stationnement avec précision et confiance · détection des pertes de signal · estimation prudente de la distance · qualité du GPS · plages de vitesse · conduite de nuit (lever et coucher du soleil) · types de route et limitations de vitesse (OpenStreetMap) · dépassements localisés · carte et graphique synchronisés par horodatage · relecture animée 1×/2×/4× · comparaison avec les trajets similaires · durée habituelle · aller-retour · destinations récurrentes · lieux personnalisés illimités (adresse, position, zone) avec classement automatique et correction · carburant par trajet, dépenses mensuelles, évolution de la consommation · détection métro/train/tram · exports CSV / GPX / JSON / PDF · restauration d'une sauvegarde · copie de sécurité avant migration · recherche dans l'historique.

## 5. Ce qui a été supprimé

Tous les scores : pastille de l'historique, anneau de l'accueil, carte « Score » du détail, score moyen et graphique d'évolution du bilan, records, conseils fondés sur un score, mention dans l'accueil de première utilisation. La propriété `safetyScore` a disparu du modèle (migration légère). Aucune fonctionnalité de la liste refusée n'a été (ré)introduite.

## 6. Fichiers principaux

- Modèles : `Trip`, `Vehicle`, `DrivingEvent`, `SavedPlace`, `TripAnalysis` (nouveau), `Enums`.
- Services : `TelemetryManager`, `TripAnalyzer` et `AnalysisEngine` (nouveaux), `RoadNetwork` et `RoadAnalysisService` (nouveaux), `PlaceIntelligence`, `PlaceClassifier`, `TripInsights`, `FuelMath`, `CarConnectionMonitor`, `NotificationService`, `ExportService`, `PDFReports`, `TripMetrics`, `TripActions`.
- Écrans : `HomeDashboardView`, `TripHistoryView`, `TripDetailView`, `StatsAndSettingsView`, `SettingsView`, `PlaceEditView`, `VehicleDetailView`.
- Tests : `ConduiteTests/` (voir plus bas). Build : `.github/workflows/build-ipa.yml`, `project.yml`.

## 7. Migrations

Les champs ajoutés ont tous une valeur par défaut ; le champ retiré (`safetyScore`) est supprimé par la migration légère de SwiftData. Avant la première ouverture d'une base d'une version précédente, `Persistence` copie les fichiers de la base dans `Application Support/Sauvegardes/` (les trois dernières copies sont gardées). La restauration JSON fusionne par identifiant et ne supprime rien. **Cette migration n'a pas été essayée sur la base réelle de votre iPhone** : en cas de souci, la copie de sécurité permet de récupérer la base.

## 8. Tests réalisés et résultats

Exécutés dans le cloud sur simulateur iPhone, à chaque envoi. **Dernier résultat vérifié : compilation réussie, 78 tests exécutés, 0 échec** (exécution GitHub Actions n° 45257415860, `** TEST SUCCEEDED **`). Les tests couvrent la logique et l'enregistrement en base ; ils ne remplacent pas un essai en voiture (voir section 9).

| Domaine | Ce qui est vérifié |
|---|---|
| Arrêts | détection avec durée, arrêt bref ignoré, perte de signal ≠ arrêt, arrêt qui traverse une coupure immobile, classement feu / embouteillage / pause / stationnement |
| Phases | succession départ, circulation, arrêt, reprise, stationnement ; temps en mouvement |
| Transport en commun | tram et métro avec ou sans tunnel détectés ; voiture en ville avec feux et autoroute non détectées ; trajet trop court jamais classé ; choix manuel prioritaire |
| Stationnement | position proche du point réel avec saut GPS aberrant écarté ; pas assez de relevés = pas de résultat ; mauvaise précision = confiance plus faible |
| Pertes de signal | détection, estimation, coupure invraisemblable non reconstituée |
| Soleil et nuit | lever/coucher à Montpellier été et hiver (±20 min), jour/nuit, part de nuit d'un trajet |
| Routes et limitations | tolérance, dépassement détecté avec durée et amplitude, pic bref ignoré, limite inconnue ou conditionnelle jamais déclarée, sens interdit, voie parallèle, classes de route, hors route, lecture des réponses Overpass, requête |
| Comparaison | trajets similaires, destinations différentes, durée habituelle avec historique suffisant, formulation exacte, écart faible ignoré |
| Aller-retour, destinations récurrentes | association, absence d'association, délai, suggestion, lieu déjà enregistré, refus, un seul jour |
| Carburant | consommation mesurée, repli estimé signalé, pleins partiels ignorés, estimation par trajet, dépenses mensuelles |
| Notifications | textes exacts des cinq, corps du message, durée du record, règles de record, calendrier hebdomadaire et mensuel (dimanche 18 h, dernier jour 18 h, février) |
| Bout en bout (base en mémoire) | enregistrement et analyse, mode transport exclu des stats, choix manuel conservé, stationnement, fusion après reprise, pas de fusion trop loin ou trop tard, lieux, export JSON puis restauration, double restauration sans doublon, sauvegarde invalide rejetée sans toucher aux données, CSV / GPX, PDF valides, statistiques sans passager, compteur et carburant |

Vérification complémentaire par lecture du code : il n'existe que quatre points de création de notification, correspondant aux cinq notifications autorisées ; aucun score ne subsiste dans le code.

## 9. Ce qui nécessite des essais dans un véhicule réel

Aucune de ces fonctions n'a été essayée hors de scénarios synthétiques :
- le **démarrage automatique** (zone de 150 m, vérification courte, seuils de vitesse) et sa fiabilité quand l'app est fermée ;
- la **fin de trajet** (délai, arrêts longs, embouteillages) ;
- la **détection métro / train / tram** : les seuils sont des hypothèses ;
- la **détection des freinages et accélérations** (orientation du téléphone, boussole) ;
- la **précision du stationnement** en ville et en parking ;
- la **couverture des limitations** OpenStreetMap sur vos routes ;
- la **consommation de batterie** ;
- la **migration** sur la base existante de l'iPhone.

## 10. Limitations techniques restantes

1. **iCloud / CloudKit** : impossible avec un compte Apple gratuit. Le code est prêt (voir `README.md`) ; en attendant, sauvegarde et restauration JSON.
2. **Bluetooth et CarPlay** : iOS ne permet pas de réveiller une app fermée à la connexion. Ils servent d'indice seulement quand l'app s'exécute (voir `docs/RECHERCHE.md`). Le démarrage repose sur le mouvement et le GPS.
3. **Métro enterré** : sans GPS, rien n'est enregistré. Le train direct sans arrêt peut être pris pour de la voiture.
4. **Limitations de vitesse** : la qualité dépend d'OpenStreetMap ; une limite absente, conditionnelle ou rurale générique n'est jamais déclarée. Fonction qui envoie le tracé d'un trajet terminé à un service tiers (désactivable). Pas de valeur juridique.
5. **Localisation sans compte payant** : l'app expire au bout de 7 jours sans renouvellement (AltStore).
6. **Widget et Live Activity** (non demandés ici) : extensions séparées, non réalisées.
7. **Précision du stationnement** : de l'ordre de quelques mètres au mieux, jamais centimétrique.
8. **Carte** : tuiles Apple (nécessitent une connexion) ; le PDF dessine le parcours sans fond de carte.
9. Les valeurs **estimées** (distance sans signal, consommation par trajet, dépenses estimées, métro) sont toujours signalées comme telles.

## 11. Évolution demandée après la livraison : onglet Profil

Le cahier des charges fixait exactement trois onglets. À votre demande explicite (« une page bilan et une page profil avec les réglages, les lieux »), un **quatrième onglet, Profil**, a été ajouté : véhicules, lieux, Bluetooth, réglages, données, analyse routière, serveur, à propos. Le Bilan ne contient plus que des statistiques. Le détail d'un trajet garde la carte en haut et se lit en trois pages (Résumé, Analyses, Options). Si vous préférez revenir à trois onglets, le Profil peut être replacé dans le Bilan.

L'analyse routière utilise désormais quatre serveurs OpenStreetMap à tour de rôle (le principal était en panne le jour des essais) avec huit tentatives et un nouvel essai automatique à l'ouverture d'un trajet.

## 12. Refonte visuelle et photo du véhicule

- **Design** : fond et cartes plus sobres (rayon 24, filet fin, ombre très légère), typographie arrondie, libellés en petites capitales, pastilles réduites à un point de couleur et du texte. Les icônes décoratives ont été retirées des cartes, des chiffres clés, de l'historique et du Profil ; les icônes de la barre d'onglets restent.
- **Liste des trajets** : à gauche la vignette du **vrai véhicule** (photo, sinon ses initiales) ; le titre, l'heure, la durée et le véhicule à côté ; la distance et la vitesse max à droite. Les trajets passager et transport en commun n'affichent pas le véhicule.
- **Photo du véhicule** : à choisir dans la photothèque, ou trouvée automatiquement à partir du modèle exact (Wikipédia, jusqu'à 4 propositions). Seul le nom du modèle est envoyé, jamais une position. La source de la photo est affichée sur la fiche. La photo apparaît sur l'accueil, la fiche, les pastilles et la liste.
- **Limite** : la sauvegarde JSON n'inclut pas les photos (poids) ; elles sont à remettre après une restauration. La photo trouvée est l'image de l'article du modèle : elle peut ne pas correspondre à votre couleur ou à votre finition, d'où la possibilité de choisir la vôtre.

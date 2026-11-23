# Recherche technique

Ce document explique les choix faits pour les fonctions les plus exigeantes, et leurs limites réelles. Les sources web sont des échanges de développeurs et la documentation publique : elles confirment des tendances, pas des garanties. Tout ce qui touche à un vrai véhicule doit être validé par des essais.

## 1. Démarrage automatique et Bluetooth / CarPlay

**Constat.** Aucune API publique d'iOS ne réveille une app fermée quand l'iPhone se connecte au Bluetooth d'une voiture ou à CarPlay. Les développeurs rapportent que CarPlay n'est détectable que lorsque l'app est déjà ouverte dans la scène CarPlay, et que le Bluetooth classique est visible via la sortie audio seulement si l'app s'exécute. Le signal `automotive` de Core Motion est le principal indice en arrière-plan, avec une confiance parfois faible même en voiture.
Sources : [Detect car in background](https://developer.apple.com/forums/thread/95485), [Start app if connected to CarPlay](https://developer.apple.com/forums/thread/820693), [Reliable background trigger when CarPlay connects](https://developer.apple.com/forums/thread/853745), [Automotive accuracy issues](https://developer.apple.com/forums/thread/771915).

**Architecture retenue** (la meilleure compatible avec ces restrictions) :
1. **Zone de sortie** : à l'arrêt, un cercle de 150 m est posé autour de la voiture. En sortir réveille l'app, même fermée.
2. **Changement de position significatif** : filet de sécurité si la zone n'a pas déclenché.
3. **Vérification courte** (2 min max) : GPS précis. Un trajet démarre si la vitesse dépasse 20 km/h deux fois de suite, ou 8 km/h avec l'activité « voiture ». Le cyclisme est écarté.
4. **Indice Bluetooth / CarPlay** (`AVAudioSession`, sortie audio) : ne s'exécute que quand l'app est active. Il accélère la vérification au départ et réduit à 60 s la confirmation de fin de trajet quand la voiture se déconnecte. Il ne démarre jamais un trajet seul, pour éviter les faux départs avec un casque ou une enceinte.

**Limite connue.** Ne pas fermer l'app depuis le sélecteur d'applications : iOS ne la relance alors plus de façon fiable.

## 2. Précision du stationnement

**Constat.** La précision d'un GPS grand public est de l'ordre de 5 m à ciel ouvert, bien moins en ville. Un relevé isolé peut sauter de plusieurs dizaines de mètres (repli Wi-Fi, parking couvert). Les développeurs recommandent de rejeter les relevés trop imprécis, d'exiger plusieurs relevés dans un petit rayon sur une durée, et de ne pas se fier à `isStationary` seul.
Sources : [Improving GPS location accuracy](https://developer.apple.com/forums/thread/8492), [Location via GPS jumps](https://developer.apple.com/forums/thread/797906), [CLLocationUpdate isStationary](https://developer.apple.com/forums/thread/750531).

**Méthode retenue** (`AnalysisEngine.parking`) :
- fenêtre = relevés consécutifs immobiles (< 3 km/h) en fin de trajet, au moins 3 relevés et 15 s ;
- moyenne pondérée par 1/précision² (les relevés précis pèsent plus) ;
- rejet des aberrations : tout relevé à plus de 2,5 × la distance médiane (plancher 25 m) est écarté, puis recalcul ;
- précision estimée = max(incertitude statistique, dispersion réelle, 2 m) ;
- confiance = nombre de relevés retenus (jusqu'à 10) × facteur de précision (≤ 5 m : 1 ; ≤ 10 m : 0,8 ; ≤ 20 m : 0,5 ; au-delà : 0,25).

Les positions de la fenêtre immobile sont gardées jusqu'au calcul, puis retirées du trajet. Aucune précision centimétrique n'est promise : la valeur affichée est « ± X m » avec un niveau de confiance. Un feu rouge, un embouteillage ou une pause ne sont pas un stationnement : seul l'arrêt final du trajet l'est (arrêt de plus de 3 à 20 min selon le réglage, ou fin manuelle), et un véhicule qui avance au pas (déplacement > 40 m) relance le compte à rebours.

## 3. Limitations de vitesse et types de route

**Source.** OpenStreetMap, via l'API publique Overpass. Elle ne demande ni compte ni clé, mais son usage est encadré : le wiki recommande de rester très en dessous de 100 requêtes par jour pour un usage individuel, de mettre en cache et d'espacer les appels ; un client qui provoque des erreurs 429/406 répétées est banni.
Source : [Overpass API (wiki OSM)](https://wiki.openstreetmap.org/wiki/Overpass_API), [Manuel utilisateur](https://dev.overpass-api.de/overpass-doc/en/preface/commons.html).

**Choix.**
- **une seule requête par trajet terminé**, 2 s minimum entre deux requêtes, 3 tentatives maximum, 5 trajets au plus à la reprise ; le résultat est enregistré avec le trajet (aucun nouvel appel) ;
- la requête suit la trace (points espacés de 150 m, rayon 25 m) et ne demande que les routes carrossables ;
- **respect de la vie privée** : le tracé d'un trajet terminé est envoyé à ce service tiers. C'est une fonction désactivable (Réglages → Analyse routière), annoncée avec ce texte. Désactivée, aucune position ne quitte le téléphone ;
- **appariement** : distance ≤ 20 m, sens de circulation respecté sur les routes à sens unique, écart de cap ≤ 40°, pénalité pour les voies locales à vive allure (routes parallèles, bretelles) ;
- **incertitude** : une limitation absente, conditionnelle (`maxspeed:conditional`), rurale générique (`FR:rural`, dont la valeur varie selon les départements), ou un appariement douteux (> 15 m ou cap > 30°) ne produisent **jamais** d'événement ;
- **tolérance** : 5 km/h jusqu'à 100 km/h, 5 % au-delà. Un dépassement doit durer au moins 4 s pour être retenu ;
- **statut** : indication factuelle et informative, sans valeur juridique, comme demandé.

**Limite connue.** La couverture et la fiabilité des limitations d'OSM dépendent des contributeurs. Un trajet partiellement couvert l'indique (« X % du trajet rattaché »).

## 4. Détection métro / train / tram

**Constat.** iOS ne propose aucun mode « train » dans Core Motion et classe souvent un train comme `automotive`. Le métro enterré ne reçoit aucun signal GPS : rien n'est enregistré, donc le problème ne se pose pas. Restent le tram, le RER et le train en surface.

**Méthode retenue** (`TripAnalyzer.transitAssessment`), à partir des seules données du trajet, un trajet sans arrêt intermédiaire n'est jamais classé :
- douceur des accélérations (poids 0,40) ;
- durée régulière des arrêts, 12 à 150 s (0,25) ;
- espacement régulier des arrêts, 400 m à 4 km (0,15) ;
- perte de signal puis reprise plus loin, tunnel (0,20).
Seuil : 0,6. Un trajet détecté est exclu des statistiques, marqué « Transport », et reste corrigeable d'un interrupteur ; le choix de l'utilisateur prime ensuite sur toute détection.

**Limite connue.** Les seuils viennent d'hypothèses et de trajets simulés, pas de mesures. Un train direct sans arrêt, ou une voiture dans un long embouteillage très régulier, peuvent être mal classés. À régler sur vos vrais trajets.

## 5. Données déjà prévues pour la reconstitution

Les points GPS bruts (position, vitesse lissée, précision, horodatage) et les événements sont conservés. Toutes les analyses (arrêts, stationnement, nuit, routes, comparaisons) peuvent donc être recalculées si un algorithme évolue. La nuit est calculée avec l'algorithme « Almanac for Computers » (quelques minutes de précision), au lieu et à l'heure de chaque tronçon.

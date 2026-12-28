<img src="docs/icon.png" width="128" alt="Icône de FreeboxBar">

# FreeboxBar

App de barre de menus macOS (SwiftUI, macOS 14+) qui affiche les statistiques d'une Freebox (testée sur Freebox Ultra, API v16).

Projet indépendant et gratuit, sans lien avec Free ni Iliad.

<img src="docs/screenshot.png" width="350" alt="Fenêtre de FreeboxBar : débits, graphique, système, fibre, appareils connectés et coupures Internet">

## Fonctions
- Débits ↓/↑ en temps réel dans la barre de menus (ou icône seule)
- Débits en cours vs bande passante max, graphique des 5 dernières minutes
- Volumes reçus et envoyés depuis le démarrage, IP publique, type de lien
- Système : uptime, firmware, températures, ventilateurs
- Fibre : état du lien et puissances optiques (si l'API les donne)
- Liste des appareils connectés (Wi-Fi / Ethernet)
- Notifications macOS quand la Freebox perd puis retrouve son accès à Internet
- Notification quand la box elle-même ne répond plus depuis une minute, puis à son retour
- Journal des coupures (date, durée), exportable en CSV
- Réglages : fréquence de rafraîchissement, affichage, lancement au démarrage

## Journal des coupures : limites
- Une coupure n'est vue que si l'app tourne, sur un Mac allumé et connecté à la Freebox.
- Les coupures de moins de 5 secondes sont ignorées.
- Une box éteinte ou injoignable déclenche une notification, mais n'est pas comptée comme une coupure Internet.
- Si la fin n'a pas été observée (veille, redémarrage de la box), la durée affichée est un minimum.
- Le journal reste sur le Mac : `~/Library/Application Support/FreeboxBar/outages.json`.

## Build
Nécessite les outils de développement Xcode.

```bash
./scripts/build-app.sh
open build/FreeboxBar.app
```

Ou, pour compiler, installer dans /Applications et relancer en une fois :
```bash
./scripts/install.sh
```

## Tests
```bash
swift test
```

## Premier lancement
Clic sur l'icône → **Appairer** → valider sur l'écran de la Freebox Server.
Le jeton d'application est stocké dans le trousseau macOS.
Si une box refuse le jeton (accès révoqué, ou Mac connecté à une autre Freebox), l'appairage est conservé : seul « Oublier l'appairage » le supprime.
Gestion des droits : Freebox OS → Paramètres → Gestion des accès → Applications.

## Debug
`FREEBOX_DEBUG=1 build/FreeboxBar.app/Contents/MacOS/FreeboxBar` affiche les réponses JSON brutes.

**Ne publiez pas cette sortie telle quelle dans une issue** : elle contient des jetons d'accès, votre IP publique et la liste de vos appareils.

## Notes
- Communication en HTTP local avec `mafreebox.freebox.fr` (le mot de passe de session est un HMAC, le jeton n'est jamais renvoyé après l'appairage).
- `build-app.sh` signe avec le premier certificat Apple trouvé, ou celui indiqué dans `SIGN_IDENTITY`. Sans certificat, la signature est ad hoc et macOS peut redemander l'accès au trousseau après chaque rebuild.

## Licence
[MIT](LICENSE)

# Navigateur (ligne 6.9 de la 0.6, maquette B24)

Étude : [etude-06-navigateur.md](../../docs/etudes/etude-06-navigateur.md). Journal : [06-journal-s26.md](../../docs/versions/06-journal-s26.md). Essai de faisabilité du moteur : [essais/faisabilite/](essais/faisabilite/LISEZ-MOI.md).

**État** : installable (suite 2 du shell 26, 2026-12-14). Deux moteurs derrière `vueweb.h`, choisis par `appli.mk` selon ce que `pkg-config` trouve :
- `vueweb-wpe.c` : WPE WebKit 2.54 par WPEPlatform, **première forme** (écran sans tête, image copiée). Pris là où WPE est installé : l'image, où `devices/samsung-beyond1lte/paquets.d/s26-navigateur.txt` ajoute `wpewebkit` (24 paquets, 207 Mo) ; l'appli y est installée (`INSTALLER := oui`). Essayé contre le vrai moteur en arm64 : `scripts/navigateur-wpe-arm64.sh`, 35 sur 35 ; construit comme l'image le fera (`make navigateur check-navigateur`, `make install`) : `scripts/navigateur-wpe-appli-arm64.sh`, 3 sur 3 ;
- `vueweb-factice.c` (pages inventées) : ailleurs, c'est-à-dire au banc natif (Ubuntu n'a pas WPE WebKit), pour les rendus et les essais de l'interface ; rien n'y est installé.

Jamais vu sur le téléphone : la séance ([essais/seance/](essais/seance/LISEZ-MOI.md)) en mesurera la mémoire et la chauffe.

| Fichier | Rôle |
|---|---|
| `main.c` | `main()` seul ; `ztnavigateur [ADRESSE]` ; `--render PAGE PNG` dans une base jetable |
| `nav.h` | ce qui se partage sans écran : adresses, onglets, réglages, base |
| `adresse.c` | saisie vers adresse ou recherche (schémas dangereux jamais ouverts), moteurs, hôte de la barre, nettoyage des textes venus des pages |
| `onglets.c` | onglets en calcul pur : courant, sortes, lesquels décharger (trois vivants) |
| `stock.c` | `~/.local/share/ztos/navigateur/navigateur.db` (schéma de l'étude, 3.4) : historique, favoris, suggestions locales, session, réglages ; rien d'un onglet privé |
| `vueweb.h` | l'interface étroite vers le moteur ; `vueweb-factice.c` sa réalisation de banc |
| `nav-ui.h`, `navigateur.c` | cycle de vie, onglets vivants et déchargés, actions, doigt, clavier |
| `pages.c` | page web et barre d'adresse en bas, suggestions, page d'un onglet neuf, pivot onglets / privés en vignettes, menu « … », favoris, historique, téléchargements |
| `reglages.c` | paramètres et choix du moteur |
| `langue-fr.h`, `ztnavigateur.desktop`, `ztnavigateur.svg` | phrases, lanceur (`Exec=ztnavigateur %u`, types http, https, HTML), icône |
| `rendus/` | pages rendues au banc, à regarder contre B24 |

Essais : `scripts/banc-natif.sh applis navigateur check-navigateur` (`test-adresse`, `test-onglets`, `test-stock`, `test-navigateur` : pages en PNG, barre, onglets vivants, navigation privée qui ne laisse rien). En mode rapide : `scripts/test-navigateur-b1lte.sh`.

Valeurs par défaut prises en attendant x13alx (questions de l'étude, section 6) : DuckDuckGo ; suggestions du moteur coupées (les locales restent) ; pisteurs bloqués, publicités non ; trois onglets vivants ; une session privée commune ; historique gardé un an ; aucune position donnée aux sites.

Fait avec le moteur (couche WPE) : téléchargements (dossier Téléchargements, jamais d'écrasement, nom sûr, échec et annulation suivis dans la base, page des téléchargements) ; liens `tel:` et `sms:` donnés au clavier de Téléphone et à Messages, seulement sur un geste de la personne ; certificat refusé (page non montrée, la barre le sait) ; autorisations refusées par défaut.

Pas encore fait, et pourquoi : partager (pas de pièce commune de partage : cercle grisé) ; bloqueur, autorisations par site, suggestions du moteur en ligne ; contexte de saisie (clavier dans les champs des pages) ; plate-forme WPE sans copie ; instance unique et `mimeapps.list` (lot N7).

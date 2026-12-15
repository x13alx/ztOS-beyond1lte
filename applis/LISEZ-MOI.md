# applis/ : les applications de ztOS

Applications écrites pour ztOS, en C, sur le cœur de ztMETRO (ZrnMetroCore). Licence : `GPL-2.0-or-later`, comme le cœur (texte dans `COPYING`). Socle posé par le shell 3 de la 0.6 le 2026-12-14.

## En deux minutes

```sh
# dans WSL, à la racine de son worktree (banc natif x86-64, sans root)
scripts/banc-natif.sh applis               # tout compiler, tous les tests
scripts/banc-natif.sh applis fichiers      # une appli
scripts/banc-natif.sh applis check-commun  # les tests d'un dossier
scripts/banc-natif.sh sorties              # où sont les PNG rendus par les tests
```

Pour commencer une appli : copier `modele/` sous un autre nom, changer `NOM` dans `appli.mk`. Le `Makefile` n'est jamais modifié.

## Arborescence

```
applis/
  Makefile            un seul ; un dossier avec appli.mk = une appli
  COPYING             GPL version 2
  outils/             lancer-test.sh
  image/              fragments pour le script d'image et packages.txt (shell 1)
  commun/             pièces communes : en-têtes zc-*.h FIGÉS, zc.h les inclut tous
    tests/            test-*.c
  modele/             l'appli modèle, à copier
  <appli>/
    appli.mk          NOM, PAQUETS, COEUR, INSTALLER (voir modele/appli.mk)
    main.c            main() SEUL (les tests se lient à tout sauf main.c)
    *.c *.h           pages, données ; aucun fichier au-delà d'environ 1 500 lignes
    langue-fr.h       les phrases de l'appli (et langue-de.h)
    *.desktop *.svg   installés par la règle générale
    donnees/          installé dans /usr/local/share/ztos/<NOM>/
    tests/test-*.c    un programme par fichier ; code de sortie 0 = réussi
```

## Règles

1. **Fichiers** : chaque shell n'écrit que dans son dossier. `Makefile`, `commun/*.h`, `outils/`, `image/`, `modele/`, `commun/zc-init.c` : shell 3. `commun/*.c` : shell 6 (sauf `zc-init.c`, `bt.c`, `telephonie/`).
2. **En-têtes figés** : une signature publiée dans `commun/*.h` ne change plus. Ce qui manque s'ajoute. Une demande : l'écrire dans son fichier « prêt », section « Demandes au shell 3 ».
3. **En-tête de fichier** : ligne 1 `// SPDX-License-Identifier: GPL-2.0-or-later`, puis le rôle du fichier et « Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), date ». Notre code, inspiré des modèles, jamais un fichier repris tel quel.
4. **Langue** : la clé est le texte anglais, comme dans tout ztMETRO. Les phrases de l'appli vont dans `<appli>/langue-fr.h` (paires `{ "clé", "français" },`), ajoutées par `zt_lang_add` avant `zmc_run` (voir `modele/modele.c`). Jamais dans `core/ztlang-fr.h`. Un nom, un numéro, un texte de l'utilisateur passent par les fonctions `_raw`.
5. **Rien ne tourne quand rien ne bouge** : pas de `zmc_every` laissé armé, `zmc_on_frame(NULL)` en fin d'animation, base fermée ou au repos quand l'appli n'est pas devant. Ce qui est long passe par `zc_travail`.
6. **Données** : `~/.local/share/ztos/<appli>/`, caches dans `~/.cache/ztos/<appli>/`, par `zc_chemin_donnees` et `zc_chemin_cache`. Bases par `zc_base_ouvrir`. Corbeille par `zc-corbeille.h`.
7. **Noms des programmes** : `zt` + nom français pour une appli neuve (`ztgalerie`, `ztmusique`, `zthorloge`, `ztnavigateur`) ; une appli qui remplace celle de l'amont garde son nom (`ztfiles`, `ztphone`, `ztcontacts`), parce que le shell les connaît en dur.
8. **Démons** (`COEUR := non`) : liés à `libzc.a` sans le cœur ; ils n'utilisent que `zc-base.h`, `zc-util.h`, `zc-corbeille.h`, `zc-ouvrir.h`, qui ne dépendent ni du cœur ni de cairo (de `zc-ouvrir.h`, seulement le journal des récents : `zc_ouvrir` et `zc_appli_pour` tirent `zc-types`, donc cairo). Ils n'appellent pas `zc_init`.
9. **Tests** : sans écran. Calcul pur en test unitaire ; pages par `zmc_render_png` (PNG dans `$ZC_TEST_SORTIE`). Le test tourne dans un dossier personnel vide, en français. Largeurs de tablette : `ZMC_RENDER_WIDTH=600` ou `900`.
10. **Limites du banc natif** : SQLite 3.46 (téléphone : 3.55), polices de l'hôte : un PNG du banc se juge à l'œil. Le passage en arm64 se fait à la construction de l'image.

## Les pièces communes

| En-tête | Pièce | Écrite par |
|---|---|---|
| `zc.h` | `zc_init`, inclut tout | shell 3 (fait) |
| `zc-couleur.h`, `zc-monogramme.h` | moteur de couleur, monogramme, pastille | shell 6 |
| `zc-pin.h` | pavé à astérisques | shell 6 |
| `zc-types.h` | icônes des 40 types | shell 6 |
| `zc-base.h`, `zc-travail.h` | SQLite, fil de travail | shell 6 |
| `zc-cercles.h`, `zc-grille.h`, `zc-voile.h` | cercles et menu, grille, dégradé | shell 6 |
| `zc-vignettes.h` | cache de vignettes | shell 6 (avec la grille) |
| `zc-util.h` | chemins XDG, écriture atomique, lancer, textes | shell 6 (pris le 2026-12-14) |
| `zc-corbeille.h`, `zc-ouvrir.h` | corbeille XDG, ouverture, journal commun des récents (`zc-corbeille.c`, `zc-ouvrir.c`, `zc-recents.c`, d'après Fichiers) | shell 3, fait |
| `zc-forme.h`, `zc-onglets.h` | mise en page selon la largeur (seuils 600 et 1 000 points, deux colonnes), onglets du bas à butée (maquette B18, à poser dans le pied `.footer`) | shell 3, fait |

## Ce que le cœur apporte de neuf (correctifs du shell 3)

| Correctif | Apport | État |
|---|---|---|
| 0300 | `zt_lang_add` : tables de langue par appli | fait |
| 0301 | rappel `.pinch(phase, rapport, cx, cy)` de `struct zmc_app` : pincement à deux doigts (phases 0 début, 1 mouvement, 2 fin, 3 annulation ; rapport = écart sur écart de départ ; cx, cy = milieu, en points de fenêtre) ; `zmc_test_touch` pour les tests | fait |
| 0302 | rappel `.footer(cr, page)` : pied fixe en bas de fenêtre (cr NULL : sa hauteur, 0 = pas de pied ; sinon le dessiner en 0, 0) ; ses `zmc_add_hit`/`zmc_round_button` répondent au toucher simple | fait |
| 0303 | rappel `.resized()` : nouvelle taille prise entière entre deux images ; `ZMC_RENDER_WIDTH` jusqu'à 2560 points et `ZMC_RENDER_SCALE` (1 à 4) au banc ; `zmc_test_resize` pour les tests | fait |
| 0304 | bordures gris clair des contrôles du cœur (`zmc_toggle`, `zmc_textbox`, `zmc_button`, `zmc_round_button`, `zmc_picker`) ; `core/ztedge.h` (`ZT_EDGE_REST`, `zt_edge_rect`, `zt_edge_ring`), écrit par le shell 5 | fait |
| 0305 | clavier du shell : `zmc_textbox` dit « new » quand le focus change de boîte ; `zmc_textbox_kind(…, ZMC_KIND_DIGITS ou ZMC_KIND_PHONE)` donne le pavé ; `zmc_keyboard_kind` pour un champ dessiné par l'appli | fait |
| 0306 | un doigt qui glisse sur le pied (`.footer`) est proposé à `.touch` : glisser d'onglet en onglet, tirer au-delà du dernier | fait |
| 0307 | une cible de rendu GL pour l'appli (vidéo par libmpv) : `zmc_gpu_proc`, `zmc_gpu_target_new`, `zmc_gpu_target_fill`, `zmc_gpu_target`, `zmc_gpu_target_free`  ; ou la texture seule : `zmc_gpu_texture_new`, `_draw`, `_free` (l'appli a son framebuffer) | fait, essayé sans GPU seulement |
| 0308 | `zmc_list_show` : la ligne est placée au prochain dessin de la liste, avec les rangs de ce dessin | fait |
| 0309 | pivot à deux onglets sur écran large : pas de titre répété au repos ni en glissement | fait |
| 0310 | tables du cœur : « Clock » et la phrase de l'alarme à l'extinction (français, allemand) | fait |
| 0311 | `.pane` : une colonne qui défile seule à côté de la page (liste et fil sur tablette) | fait |
| 0312 | tables du cœur : la phrase du code qui ne peut pas être vérifié (0418 du shell 4) | fait |
| 0313 | `zmc_render_png` pose `zmc.page` (colonne et pied de la page rendue) | fait |
| 0314 | une page qui tient à l'écran ne défile pas (plus de rebond) ; `ZMC_RENDER_HAUTEURS=1` : hauteur de chaque page rendue | fait |
| 0315 | le curseur du champ en saisie (toucher, glisser, appui long : tout) ; `zmc_edit` pour l'appliquer depuis `.text` | fait ; chaque appli doit passer à `zmc_edit` |
| 0316 | les huit phrases de la prise USB (0422 du shell 4), en français et en allemand | fait |
| 0317 | le champ en saisie est oublié quand la page change, l'onglet change ou le clavier se ferme (curseur à la fin au retour) | fait |

Noms confirmés. Exemples : `applis/commun/tests/test-coeur.c` (33 contrôles). La règle d'échelle du shell (360 points à tout écran, plafond 4) reste dans `ztmetro.c`, hors de ces correctifs.

## Tablette : deux volets (`zc-forme`)

Aujourd'hui le shell donne 360 points à tout écran : tout ce qui suit ne se voit qu'au banc (`ZMC_RENDER_WIDTH`), jusqu'à ce que la règle d'échelle du shell change. L'écrire maintenant coûte peu, et l'appli est prête.

1. **À chaque dessin, partir de la largeur** : `struct zc_colonnes c; zc_colonnes(&c);` dans `.render`. Rien n'est gardé : une nouvelle taille (`.resized`, correctif 0303) ne demande alors rien de plus que le dessin qui suit.
2. **Téléphone** (`!c.deux`, moins de 600 points) : la liste sur toute la largeur ; un toucher fait `zmc_go(PAGE_DETAIL, 1)`, comme avant.
3. **Deux volets** (`c.deux`, 600 points et plus) : la liste dans `c.x1, c.l1` (320 à 360 points), le détail de la ligne choisie dans `c.x2, c.l2`, **sur la même page**. Un toucher choisit la ligne, sans changer de page ; le cœur redessine la page après `.activate`. Marquer la ligne choisie (couleur d'accent). En bureau (1 000 points et plus), le détail est plafonné à 720 points et centré dans son espace.
4. **Les widgets du cœur prennent toute la largeur** (`zmc_entry`, `zmc_switch`, `zmc_header`…) : dans un volet, dessiner la ligne soi-même (`zmc_text` avec une largeur, `zmc_add_hit(x, y, l, h, action, i)` borné au volet). Le titre (`zmc_header`) reste en haut, sur toute la largeur.
5. **Retour** : en deux volets il n'y a pas de page de détail ; `.back` ne la connaît que s'il y est.
6. **Grilles** : `zc_colonnes_de(largeur_du_volet, module)` pour le nombre de vignettes par ligne dans un volet.
7. **Essayer** : `ZMC_RENDER_WIDTH=600` (2 400 px à l'échelle 4) et `ZMC_RENDER_WIDTH=1000 ZMC_RENDER_SCALE=2` (2 000 px), dans le test de l'appli ; `zmc_test_touch` pour vérifier qu'un toucher dans un volet ne touche pas l'autre.

Exemple complet : l'appli modèle (`modele/modele.c`, fonctions `ligne`, `detail`, `render`, `activate` ; son test `modele/tests/test-modele.c`). Rendus : [600 points](../docs/versions/06-s03-tablette/modele-600.png), [1 000 points](../docs/versions/06-s03-tablette/modele-1000.png).

## Langues

Chaque phrase d'une appli a sa traduction **française et allemande** : `scripts/test-langues-applis.sh` (une seconde, lecture des sources) casse sinon. Une table par langue, `langue-fr.h` et `langue-de.h`, chacune passée à `zt_lang_add(ZT_FR, …)` et `zt_lang_add(ZT_DE, …)` dans l'initialisation (voir `modele/modele.c`). Une clé déjà dans la table du cœur (`core/ztlang-fr.h`, `-de.h`) ou de `commun/` n'est pas à recopier.

## Dans l'image

`image/etape-applis.sh` : le fragment à insérer dans `scripts/build-b1lte-image.sh`, entre l'installation de ztMETRO et l'effacement de son arbre. Paquets : `devices/samsung-beyond1lte/paquets.d/s03-applis.txt` (une appli qui a besoin d'un paquet écrit son propre fragment, `paquets.d/<lot>.txt`). Essai rapide : `scripts/tests-rapides.sh --lot s03`. Installation : programmes dans `/usr/local/bin`, `.desktop` dans `/usr/local/share/applications`, icônes dans `/usr/local/share/icons/hicolor/scalable/apps`.

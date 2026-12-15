# Musique (ligne 6.5 de la 0.6)

Étude : [etude-06-musique.md](../../docs/etudes/etude-06-musique.md). Journal : [06-journal-s24.md](../../docs/versions/06-journal-s24.md). Maquettes : B23 et « B23 · lecture » (`docs/etudes/visuels/applis-systeme/gen6.py`).

Deux programmes, deux dossiers du socle (`applis/LISEZ-MOI.md`) :

- **`ztmusique`** (ce dossier) : l'interface, sur ZrnMetroCore. Elle lit la base, écrit les listes, les favoris et les réglages, et commande le démon par son socket. Elle ne lie ni libmpv ni ffmpeg.
- **`zmusiqued`** ([../zmusiqued](../zmusiqued)) : le démon de lecture. Contrat entre les deux : [../zmusiqued/PROTOCOLE.md](../zmusiqued/PROTOCOLE.md).

## L'interface

| Fichier | Rôle |
|---|---|
| `main.c` | `main()` seul ; `ztmusique FICHIER…` joue des fichiers ; `--render PAGE PNG` dessine une page sans écran |
| `musique.c` | cycle de vie, renvoi des pages et des actions, menus « … », balayage (`zmusiqued --balayage`), fichiers ouverts |
| `donnees.c` | la bibliothèque lue dans la base (sur le fil de travail, connexion à lui), les listes, favoris et réglages écrits |
| `lien.c` | le socket du démon : le lancer à la première commande, lire `etat`, `file`, `erreur` |
| `pages-biblio.c` | pivot albums (grille 3 à 6, pincement), artistes, morceaux, listes ; pages d'un album, d'un artiste, d'une liste |
| `pages-lecture.c` | lecteur (barre et temps posés au GPU, une image par seconde seulement en lecture), doigt sur la barre, appui long ; file d'attente ; pied fixe (mini-lecteur, barre basse) |
| `pages-autres.c` | recherche (à chaque lettre), paramètres (dossiers, actualiser, ReplayGain) |
| `appui.c` | l'appui long en calcul pur : ×2 à 500 ms, ×4 à 2 s, recul de même |
| `exemple.c` | données inventées des rendus |
| `langue-fr.h`, `ztmusique.desktop`, `ztmusique.svg` | phrases, lanceur (types MIME audio, `Exec=ztmusique %F`), icône |
| `rendus/` | les pages rendues au banc, à regarder contre la maquette B23 |

Tests : `scripts/banc-natif.sh applis musique check-musique` (`test-musique` : douze pages en PNG, tablette à 600 points, appui long, lignes du démon, position sans tic ; `test-tri`).

## Partagé avec le démon

| Fichier | Rôle |
|---|---|
| `mu.h` | les déclarations communes |
| `mu-base.c` | le schéma de la base (`~/.local/share/ztos/musique/musique.db`, ouverte par `zc_base_ouvrir`), ses chemins |
| `mu-tri.c` | la clé de tri et de recherche (`zc_plier` sans article de tête), les extensions audio |

Ces deux fichiers n'utilisent ni le cœur ni cairo : `applis/zmusiqued/appli.mk` les compile aussi.

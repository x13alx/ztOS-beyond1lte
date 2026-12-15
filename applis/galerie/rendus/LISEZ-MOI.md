# Galerie : rendus pour juger l'écran

Pages de la Galerie rendues sans écran par l'essai des pages (`tests/test-ecran.c`), sur cinq images fabriquées (paysages en couleurs unies, pas des photos). Chaque rendu existe à 360 points de large (téléphone, 1440 pixels) et à 600 points (tablette, suffixe `-600`). Pour les refaire, dans WSL, à la racine du dépôt : `sh applis/galerie/tests/rendus.sh` (15 s).

| Fichier | Maquette | Ce que montre le rendu |
|---|---|---|
| `chrono.png` | B7 | chronologie, 4 par ligne, mois et barre des onglets |
| `chrono-6.png` | B9 | la même, pincée à 6 par ligne |
| `albums.png` | B7 | albums automatiques, dossiers, mes albums ; bandeau noir à 40 % |
| `vue.png` | B10 | visionneuse : voile #2A2623, nom, « type · poids · date », cinq cercles |
| `vue-immersif.png` | B10 | après un toucher : la photo seule |
| `vue-volet.png` | B11 | volet des détails et « effacer les métadonnées » |
| `vue-menu.png` | B10 | menu « … » |
| `retouche.png` | B13 | retouche : cadre, rogner, pivoter, retourner |
| `retouche-rognee.png` | B13 | le cadre rogné de moitié par un coin |
| `corbeille.png` | B8 | corbeille : jours restants sur la tuile |

Ce que les rendus ne montrent pas : les mouvements (glisser, réarrangement des tuiles, volet qui glisse, vidéo), qui ne se voient que sur le téléphone ; la barre des onglets est bien dessinée (pied fixe), mais la vidéo n'a pas de rendu fixe.

Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.

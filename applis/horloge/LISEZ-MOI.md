# Horloge (`zthorloge`)

L'appli Horloge de ztOS (ligne 6.8 de la 0.6). Écrite pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), le 2026-12-14, d'après [etude-06-horloge.md](../../docs/etudes/etude-06-horloge.md) ; fonctionnement de KClock, dessin ztMETRO. **Pas de maquette** : les rendus de `rendus/` sont une proposition à x13alx.

## Ce qu'elle fait

Un pivot à quatre onglets, dans l'ordre de l'étude :

| Onglet | Contenu | Données |
|---|---|---|
| alarmes | « prochaine alarme dans … », liste (heure, libellé · jours, interrupteur), avertissement si l'heure n'est pas sûre ; appui long : modifier, supprimer | `zalarmd` |
| monde | l'heure d'ici en grand, la date, les villes (écart, hier/demain, heure) ; ajouter par recherche dans la base tz du système (`zone1970.tab`, `iso3166.tab`) | `horloge.db` |
| minuteur | plusieurs minuteurs : restant, « fin à 14:52 », barre, lecture/pause, zéro, +1:00 ; préréglages 1, 5, 10, 15, 30 min, 1 h | `zalarmd` |
| chronomètre | temps en grand, démarrer/pause, tour, zéro ; tours avec le meilleur (vert) et le pire (rouge) | `horloge.db` |

Fiches poussées : alarme (heure et minute sur le sélecteur à roues commun, `zc-roues`, appelé dans `roues.c` seulement ; sept jours, libellé, son, vibreur, report), minuteur (durée sur les mêmes roues, préréglages, libellé), ville (recherche). Page de sonnerie, `zthorloge --sonnerie`, lancée par ztMETRO sur `alarm_screen` : l'heure en très grand, ce qui sonne, « répéter » (ou « relancer » pour un minuteur) et « arrêter » ; elle se ferme seule quand plus rien ne sonne.

## Rien ne tourne quand rien ne bouge

- Alarmes, monde, sonnerie : un `timerfd` calé sur la minute pleine (heure murale, annulé si l'heure saute).
- Minuteur : `zmc_every(1000)` seulement si un minuteur tourne et que l'onglet est devant.
- Chronomètre en marche et devant : le temps est dessiné en surcouche à chaque image, la page n'est pas redessinée.
- L'appli quitte le premier plan : au tic suivant tout s'arrête, la connexion `watch` à `zalarmd` est fermée ; tout reprend à la première image dessinée au retour.
- Appli fermée : le chronomètre « continue » sans processus (cumul et départ sur `CLOCK_BOOTTIME`, `boot_id`, repli sur l'heure murale après un redémarrage).

## Base `horloge.db`

`~/.local/share/ztos/zthorloge/horloge.db` (0700 / 0600), WAL, `application_id` `0x5A48524C`, `user_version` 1 : tables `ville`, `chrono` (une ligne), `tour`. Ouverte le temps d'une lecture ou d'une écriture.

## Essais

`scripts/banc-natif.sh applis check-horloge` : calculs (chronomètre, durées, fuseaux, jours, pliage, recherche) et les neuf pages (avec les roues) rendues en PNG à 360 et 600 points, la vraie base, le pied fixe (`scripts/banc-natif.sh sorties`). `zthorloge --render PAGE FICHIER` (pages : `alarmes`, `alarme`, `monde`, `ville`, `minuteurs`, `minuteur`, `chrono`, `sonnerie`, `roues`) rend une page avec les données d'exemple, sans service ni base.

## En attente d'autres pièces

- `alarm_screen` dans ztMETRO (shell 4) pour que la page de sonnerie passe au-dessus du verrouillage.
- Base ouverte par `zc-base`, boutons dans le pied fixe (0302), heure et durée par `zc-roues` : faits.
- L'icône de la tuile : `apps/ztapps.c` connaît `ztclock.desktop`, pas `zthorloge.desktop`.

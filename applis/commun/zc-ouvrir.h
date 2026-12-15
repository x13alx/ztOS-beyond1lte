// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : ouvrir un fichier dans l'appli qui convient, et le
 * journal des fichiers ouverts (l'onglet « récents » de Fichiers, alimenté
 * par toutes les applis).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Journal : ~/.local/share/ztos/recents (texte, une ligne par fichier,
 * « secondes<TAB>chemin », 200 lignes au plus, réécrit d'un bloc).
 * Cette pièce ne dépend ni du cœur ni de cairo.
 */
#ifndef ZC_OUVRIR_H
#define ZC_OUVRIR_H

#include <stdbool.h>
#include <stdint.h>

/* Le programme de ztOS qui ouvre ce fichier d'après son type (zc-types.h :
 * image et vidéo -> ztgalerie, son -> ztmusique, web -> ztnavigateur, PDF ->
 * ztpdf), ou NULL : aucun des nôtres. (PDF : version 1.2, demande du shell 22.) */
const char *zc_appli_pour(const char *chemin);
/* Le choix « toujours » de la personne pour ce type (mimeapps.list,
 * zc-applis) s'il y en a un ; sinon ce programme avec le chemin ; à défaut,
 * xdg-open. Note le fichier dans le journal. Faux si rien n'a pu être
 * lancé. (Version 1.1 : le choix « toujours », demande du shell 22.) */
bool zc_ouvrir(const char *chemin);

struct zc_recent { char chemin[4096]; int64_t ouvert_le; };
/* À appeler par une appli quand elle ouvre un fichier de l'utilisateur. */
void zc_recent_noter(const char *chemin);
/* Du plus récent au plus ancien, fichiers disparus retirés ; tableau à
 * libérer par free ; rend le nombre d'entrées. */
int zc_recents(struct zc_recent **liste);
void zc_recents_vider(void);

#endif

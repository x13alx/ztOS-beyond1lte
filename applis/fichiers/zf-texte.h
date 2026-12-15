// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Fichiers : texte propre aux noms de fichiers. Le pliage (minuscules, sans
// accents) et l'ordre naturel des noms sont zc_plier et zc_comparer_noms
// (zc-util, shell 6), les seuls de ztOS. Aucune dépendance hors de la libc.
#ifndef ZF_TEXTE_H
#define ZF_TEXTE_H

#include <stdbool.h>
#include <stddef.h>

/* L'extension d'un nom, sans le point : pointe dans `nom`, ou sur son 0 final
 * s'il n'en a pas. Un nom qui commence par un point n'a pas pour extension ce
 * qui suit ce point (« .bashrc » n'a pas d'extension). */
const char *zf_extension(const char *nom);

/* Longueur du nom sans son extension ni le point : ce que le renommage
 * présélectionne. */
size_t zf_longueur_sans_extension(const char *nom);

/* Le nom à essayer quand `nom` est pris : numero 1 rend `nom`, 2 rend
 * « nom (2).ext », etc. Pour un dossier, le numéro va au bout du nom entier.
 * Faux si le résultat ne tient pas. */
bool zf_nom_numero(char *sortie, size_t taille, const char *nom, int numero, bool dossier);

#endif

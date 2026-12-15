// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : petits utilitaires (chemins XDG, textes, fichiers).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Cette pièce ne dépend pas de cairo. Elle ne dépend pas du cœur, sauf
 * zc_taille_lisible et zc_date_relative, qui traduisent par ztlang (donc
 * libzmc.a ; elles sont à part, dans zc-util-langue.c) : un démon peut
 * appeler tout le reste. (Version 1.1, demande du shell 6.)
 */
#ifndef ZC_UTIL_H
#define ZC_UTIL_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <time.h>

/* ---- chemins ----
 * Données :  $XDG_DATA_HOME/ztos/<appli>/<nom>    (défaut ~/.local/share)
 * Caches :   $XDG_CACHE_HOME/ztos/<appli>/<nom>   (défaut ~/.cache)
 * Réglages : $XDG_CONFIG_HOME/ztos/<appli>/<nom>  (défaut ~/.config)
 * Le dossier est créé (0700). `nom` NULL ou "" : le dossier lui-même.
 * Faux si le chemin ne tient pas dans `sortie` ou si le dossier ne se crée pas. */
bool zc_chemin_donnees(char *sortie, size_t n, const char *appli, const char *nom);
bool zc_chemin_cache(char *sortie, size_t n, const char *appli, const char *nom);
bool zc_chemin_reglages(char *sortie, size_t n, const char *appli, const char *nom);
/* mkdir -p, en 0700. */
bool zc_creer_dossier(const char *chemin);

/* ---- fichiers ---- */
/* Écrit dans un fichier voisin, fsync, puis rename : le fichier est entier
 * ou inchangé. `mode` : 0600 pour ce qui est personnel. */
bool zc_ecrire_atomique(const char *chemin, const void *donnees, size_t taille, int mode);
/* Tout le fichier dans une mémoire à libérer par free (un 0 ajouté à la
 * fin) ; NULL si absent ou plus gros que `max` octets. */
char *zc_lire_fichier(const char *chemin, size_t max, size_t *taille);

/* ---- textes ---- */
/* « 2,4 Mo », « 512 o », « 1,2 Go » : virgule ou point selon la langue. */
void zc_taille_lisible(char *sortie, size_t n, uint64_t octets);
/* « à l'instant », « il y a 5 min », « hier », « lundi », « 3 déc. »,
 * « 3 déc. 2025 » : par ztlang (langue et formats des Paramètres). */
void zc_date_relative(char *sortie, size_t n, time_t quand, time_t maintenant);
/* « 3:07 », « 1:02:45 ». */
void zc_duree(char *sortie, size_t n, int64_t secondes);
/* Le pliage de recherche : minuscules, sans accents ni ligatures (é -> e,
 * œ -> oe, ß -> ss), espaces réduits. La seule fonction de pliage : les
 * colonnes « pliées » des bases et les mots cherchés passent tous par elle. */
void zc_plier(char *sortie, size_t n, const char *texte);
/* Ordre alphabétique sans casse ni accents (pour qsort sur des char *). */
int zc_comparer_noms(const char *a, const char *b);
/* Les clés de tri (version 1.2, repris de zc-tri.h du shell 6, demande 8 du
 * shell 22 ; même garde : l'un, l'autre ou les deux). */
#ifndef ZC_TRI_DECLARE
#define ZC_TRI_DECLARE
/* La clé de tri de `nom` : le nom plié (zc_plier), un octet 0x01, le nom
 * d'origine. Rend sa longueur. Pour qu'elle soit entière, `n` doit valoir au
 * moins 2 × strlen(nom) + 2 (le pliage peut allonger : « ß » donne « ss ») ;
 * plus court, elle est coupée (l'ordre reste juste sur ce qu'elle garde). */
size_t zc_cle_nom(char *sortie, size_t n, const char *nom);
/* L'ordre de deux clés : < 0, 0, > 0, sans repliage. */
int zc_comparer_cles(const char *a, const char *b);
#endif

/* ---- lancer un autre programme ----
 * argv terminé par NULL ; double fork, rien n'est attendu. Faux si le
 * programme n'a pas pu être lancé. */
bool zc_lancer(const char *const *argv);

#endif

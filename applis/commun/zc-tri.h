// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : trier des milliers de noms sans les replier à chaque
 * comparaison (demande 8 du shell 22 : 0,4 à 0,6 s pour 20 000 noms par
 * zc_comparer_noms). En-tête du shell 6, en attendant sa place dans
 * zc-util.h (demandé au shell 3) ; mêmes déclarations, sous la même garde.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Usage : une clé par entrée, faite une fois (à la lecture du dossier) :
 *   char cle[2 * NAME_MAX + 4];  zc_cle_nom(cle, sizeof(cle), nom);
 * puis qsort sur zc_comparer_cles. Garantie : trier par clé donne le même
 * ordre que trier par zc_comparer_noms (ordre naturel sans casse ni accents,
 * départage stable sur le nom d'origine).
 */
#ifndef ZC_TRI_DECLARE
#define ZC_TRI_DECLARE

#include <stddef.h>

/* La clé de tri de `nom` : le nom plié (zc_plier), un octet 0x01, le nom
 * d'origine. Rend sa longueur. Pour qu'elle soit entière, `n` doit valoir au
 * moins 2 × strlen(nom) + 2 (le pliage peut allonger : « ß » donne « ss ») ;
 * plus court, elle est coupée (l'ordre reste juste sur ce qu'elle garde). */
size_t zc_cle_nom(char *sortie, size_t n, const char *nom);
/* L'ordre de deux clés : < 0, 0, > 0, sans repliage. */
int zc_comparer_cles(const char *a, const char *b);

#endif

// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/fichiers : les favoris (dossiers et fichiers épinglés) et les
 * récents (fichiers ouverts ces derniers jours). Deux fichiers texte, pas de
 * base. Aucune dépendance au cœur ni à cairo.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Favoris : $XDG_CONFIG_HOME/ztos/fichiers/favoris, un chemin par ligne.
 * Récents : $XDG_DATA_HOME/ztos/recents, « secondes<TAB>chemin », 200 lignes
 * au plus : le journal commun décrit par ../commun/zc-ouvrir.h, que toutes
 * les applis alimentent. Tant que zc-ouvrir.c n'existe pas, Fichiers le lit
 * et l'écrit lui-même, dans ce format exact.
 */
#ifndef ZF_LISTES_H
#define ZF_LISTES_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* ---- favoris ---- */

struct zf_favoris {
	char **chemins;	/* dans l'ordre d'ajout */
	int n, cap;
};

/* Lit le fichier. S'il n'existe pas (premier lancement) : Documents,
 * Téléchargements, Images, Musique, Vidéos, pour ceux qui existent, et le
 * fichier est écrit. */
void zf_favoris_charge(struct zf_favoris *f);
void zf_favoris_libere(struct zf_favoris *f);
bool zf_favoris_contient(const struct zf_favoris *f, const char *chemin);
/* Ajoute et écrit le fichier. Rend 0, EEXIST, EINVAL (chemin relatif ou
 * avec un saut de ligne) ou l'errno de l'écriture. */
int zf_favoris_ajoute(struct zf_favoris *f, const char *chemin);
/* Retire et écrit. Rend 0 ou ENOENT. */
int zf_favoris_retire(struct zf_favoris *f, const char *chemin);
/* Un renommage ou un déplacement fait dans l'appli : le favori suit, ainsi
 * que tout favori rangé dessous. Vrai si quelque chose a changé (et le
 * fichier est écrit). */
bool zf_favoris_deplace(struct zf_favoris *f, const char *ancien, const char *nouveau);

/* ---- récents ---- */

struct zf_recent {
	char *chemin;
	int64_t ouvert_le;	/* secondes Unix */
};

/* Note l'ouverture de `chemin` (absolu). Une ligne plus ancienne du même
 * chemin est remplacée ; au-delà de 200 lignes, les plus anciennes partent.
 * Rend 0 ou un errno. */
int zf_recents_note(const char *chemin, int64_t maintenant);
/* Du plus récent au plus ancien ; les fichiers disparus et ce qui a été
 * ouvert avant `depuis` (secondes Unix ; 0 : tout) sont laissés de côté.
 * Rend le nombre d'entrées ; *liste est à rendre à zf_recents_libere. */
int zf_recents_liste(struct zf_recent **liste, int64_t depuis);
void zf_recents_libere(struct zf_recent *liste, int n);
/* Efface le journal. */
void zf_recents_vide(void);

#endif

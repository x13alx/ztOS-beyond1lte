// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/musique : ce que l'interface (ztmusique) et le démon de lecture
 * (applis/zmusiqued) partagent : la base, ses chemins, la clé de tri.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 * Étude : docs/etudes/etude-06-musique.md. Contrat du socket : ../zmusiqued/PROTOCOLE.md.
 *
 * Ni le cœur ni cairo : le démon se lie à ce fichier sans eux.
 *
 * Un seul écrivain par table :
 *   démon et balayage : meta, dossier, artiste, album, morceau, file, reprise
 *   interface         : liste, liste_morceau, favori, reglage
 */
#ifndef MU_H
#define MU_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <sqlite3.h>
#include "zc-base.h"
#include "zc-util.h"

#define MU_APPLI "musique"		/* ~/.local/share/ztos/musique/, ~/.cache/ztos/musique/ */
#define MU_SCHEMA 1
#define MU_ARTISTE_INCONNU "Artiste inconnu"
#define MU_ARTISTES_DIVERS "Artistes divers"
#define MU_FILE_MAX 20000
#define MU_POCHETTE_PX 480		/* côté des pochettes gardées dans le cache */

/* La base : ~/.local/share/ztos/musique/musique.db (zc_base_ouvrir). */
extern const struct zc_base mu_base;

/* Chemins. Chaînes statiques ; les dossiers sont créés en 0700. NULL : impossible. */
const char *mu_dossier_pochettes(void);	/* ~/.cache/ztos/musique/pochettes */
const char *mu_dossier_execution(void);	/* $XDG_RUNTIME_DIR/ztmusique */
const char *mu_chemin_socket(void);	/* …/moteur.sock */

int mu_sql(sqlite3 *db, const char *sql);	/* zc_base_faire, l'erreur dite sur stderr */
int64_t mu_maintenant(void);		/* secondes Unix */
int64_t mu_mono_ms(void);		/* CLOCK_MONOTONIC, millisecondes */

/* Clé de tri et de recherche : le pliage commun (zc_plier) sans article de tête
 * (« The Beatles » se range sous B). Rend la longueur. */
size_t mu_cle_tri(char *sortie, size_t n, const char *texte);
/* Vrai si le nom de fichier porte une extension audio que le balayage retient. */
bool mu_est_audio(const char *nom);
/* Extension en minuscules, sans le point, ou "" ; chaîne statique. */
const char *mu_extension(const char *nom);
uint64_t mu_fnv1a(const void *octets, size_t n);

#endif

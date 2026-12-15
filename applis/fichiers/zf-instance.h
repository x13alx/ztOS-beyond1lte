// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Fichiers : une seule instance. « ztfiles <chemin> » lancé quand Fichiers
// tourne déjà remet le chemin à l'instance vivante et s'arrête (étude,
// § 3.8). Une socket Unix dans $XDG_RUNTIME_DIR, pas de D-Bus.
//
// Fichiers : la mesure d'un dossier pour « propriétés » (Q9 : la taille
// cumulée seulement à la demande), sur un fil à elle, annulable.
#ifndef ZF_INSTANCE_H
#define ZF_INSTANCE_H

#include <stdbool.h>
#include <stdint.h>

#include "zf-chemin.h"

/* ---- instance unique ----
 * `nom` : nom de la socket dans $XDG_RUNTIME_DIR (« ztfiles.sock »).
 * Rend :
 *   >= 0 : nous sommes la seule instance ; descripteur d'écoute (non
 *          bloquant), à donner à zmc_watch_fd ;
 *   ZF_INSTANCE_REMISE : une instance vivante a reçu `chemin` : sortir ;
 *   ZF_INSTANCE_SEULE : pas de $XDG_RUNTIME_DIR ou socket impossible :
 *          tourner quand même, sans instance unique.
 * Une socket laissée par une instance morte est reprise. */
#define ZF_INSTANCE_REMISE (-1)
#define ZF_INSTANCE_SEULE (-2)
int zf_instance_prend(const char *nom, const char *chemin);
/* Sur le descripteur d'écoute devenu lisible : le chemin remis par une
 * autre instance (vide : juste « montre-toi »). Vrai si un message est lu. */
bool zf_instance_lit(int fd, char *chemin, size_t taille);
/* À la sortie : ferme et retire la socket. */
void zf_instance_rend(int fd, const char *nom);

/* ---- mesure d'un dossier ---- */
struct zf_mesure_resultat {
	int64_t fichiers, dossiers, liens, autres;
	int64_t octets;		/* somme des tailles apparentes des fichiers */
	int64_t disque;		/* place occupée (blocs) */
	int64_t illisibles;	/* dossiers qu'on n'a pas pu ouvrir */
	bool fini;		/* la mesure est finie : les nombres sont complets */
};
struct zf_mesure;
struct zf_mesure *zf_mesure_cree(void);
void zf_mesure_detruit(struct zf_mesure *m);
int zf_mesure_fd(const struct zf_mesure *m);	/* lisible : nouveau résultat (au plus 4 fois par seconde, et à la fin) */
/* Annule la mesure en cours et en lance une sur `chemin` (fichier ou dossier ;
 * sans suivre les liens ni changer de système de fichiers). */
void zf_mesure_lance(struct zf_mesure *m, const char *chemin);
void zf_mesure_arrete(struct zf_mesure *m);
/* Depuis le fil d'interface : le dernier résultat de la mesure demandée. */
bool zf_mesure_recolte(struct zf_mesure *m, struct zf_mesure_resultat *r);

#endif

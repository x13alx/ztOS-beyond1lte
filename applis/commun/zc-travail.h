// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : le fil de travail. Un seul fil permanent et une
 * file : ce qui est long (décodage, requête, parcours de dossier) ne tourne
 * jamais sur le fil de la boucle. Le fil dort quand la file est vide.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Deux règles du cœur :
 *  - `faire` ne dessine pas de texte par le cœur (zmc_text et les siens
 *    partagent un objet pango unique) et n'appelle aucune fonction zmc_ ;
 *  - pour changer ce que lit le dessin d'une ligne de liste, `fini` tient
 *    zmc_list_lock.
 */
#ifndef ZC_TRAVAIL_H
#define ZC_TRAVAIL_H

#include <stdbool.h>

/* À appeler une fois, après zc_init et avant zmc_run : crée le fil et
 * enregistre son réveil (eventfd) par zmc_watch_fd. */
void zc_travail_init(void);
/* `faire(arg)` tourne sur le fil de travail, dans l'ordre des demandes ;
 * puis `fini(arg)` tourne sur le fil de la boucle (ou jamais si la tâche a
 * été annulée ; `fini` peut être NULL). Rend un numéro de tâche (> 0). */
int zc_travail(void (*faire)(void *arg), void (*fini)(void *arg), void *arg);
/* Annule une tâche pas encore commencée : vrai si elle ne tournera pas
 * (`abandon(arg)`, s'il est donné, libère alors arg). Une tâche déjà en
 * cours va au bout et son `fini` est appelé. */
bool zc_travail_annuler(int tache, void (*abandon)(void *arg));
int zc_travail_en_attente(void);	/* tâches ni finies ni annulées */
/* Attendre au plus `ms` que des tâches finissent, et appeler leurs `fini`
 * ici. Pour les essais, et pour un programme sans la boucle du cœur. Rend
 * le nombre de tâches restantes. (Version 1.1, demande du shell 6.) */
int zc_travail_attendre(int ms);
/* Vrai si le fil de travail tourne (zc_travail_init fait). Sans lui, ne rien
 * demander qui attendrait le fil sous zmc_list_lock (interblocage) ; demande
 * du shell 6, version 1.1. */
bool zc_travail_actif(void);

#endif

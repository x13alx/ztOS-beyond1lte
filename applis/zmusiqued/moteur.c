// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/zmusiqued : le choix du moteur de lecture. libmpv toujours,
 * sauf ZMUSIQUE_MOTEUR=faux (bancs) : une horloge sans son ni décodage.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include "demon.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const struct moteur *m = &moteur_libmpv;

int mo_init(void)
{
	const char *choix = getenv("ZMUSIQUE_MOTEUR");
	if (choix && !strcmp(choix, "faux")) {
		m = &moteur_faux;
		fprintf(stderr, "zmusiqued : moteur de banc (ZMUSIQUE_MOTEUR=faux), aucun son\n");
	}
	return m->init();
}

int mo_ouvrir(const char *gain, double volume) { return m->ouvrir(gain, volume); }
bool mo_ouvert(void) { return m->ouvert(); }
void mo_fermer(void) { m->fermer(); }
uint64_t mo_charger(const char *chemin, int64_t debut_ms) { return m->charger(chemin, debut_ms); }
uint64_t mo_preparer(const char *chemin) { return m->preparer(chemin); }
void mo_oublier(void) { m->oublier(); }
void mo_passer(void) { m->passer(); }
void mo_pause(bool pause) { m->pause(pause); }
void mo_aller(int64_t ms, bool relatif) { m->aller(ms, relatif); }
void mo_vitesse(double v) { m->vitesse(v); }
void mo_muet(bool muet) { m->muet(muet); }
void mo_volume(double v) { m->volume(v); }
void mo_boucle(bool un_seul) { m->boucle(un_seul); }
int64_t mo_position(void) { return m->position(); }
int64_t mo_duree(void) { return m->duree(); }
bool mo_evenement(struct mo_evenement *e) { return m->evenement(e); }

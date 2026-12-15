// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/appareil : ce que main.c, les pages et les tests partagent.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef APPAREIL_H
#define APPAREIL_H

#include "zc.h"

enum { PAGE_VISEE };

/* les deux capteurs arrière : le principal par défaut (étude 4.2) */
enum { CAPTEUR_PRINCIPAL, CAPTEUR_ULTRA, N_CAPTEURS };

/*
 * La source d'images : une façade que la vraie source (libcamera, forme A de
 * l'étude 4.2) prendra telle quelle. image() rend une surface cairo ARGB32 ou
 * RGB24 (le XRGB8888 de l'ISP logiciel, sans conversion), qui reste à la
 * source ; NULL : pas d'image.
 */
struct source {
	const char *nom;
	bool (*ouvrir)(int capteur);
	cairo_surface_t *(*image)(void);
	void (*avancer)(void);		/* fausse source : l'image suivante */
	void (*fermer)(void);
};
extern const struct source source_fausse;

extern const struct zmc_app appareil_appli;
void appareil_init(const struct source *s);
void appareil_fin(void);

/* état lisible par les tests */
int appareil_capteur(void);
const char *appareil_derniere(void);	/* chemin de la dernière photo, "" sinon */

/* les gestes, pour les tests comme pour .activate */
bool appareil_declencher(void);		/* une photo : vrai si enregistrée */
void appareil_basculer(void);		/* principal <-> ultra grand-angle */
/* ouvrir la dernière photo dans la Galerie ; zc_ouvrir par défaut,
 * remplacé dans les tests */
extern bool (*appareil_ouvrir)(const char *chemin);

/* photo.c : nom et enregistrement */
bool photo_nom(char *sortie, size_t n, time_t quand, int rang);
bool photo_enregistrer(cairo_surface_t *image, char *chemin, size_t n);
/* la plus récente de ~/Pictures/ztCamera (le nom suit l'heure) ; faux sinon */
bool photo_derniere(char *chemin, size_t n);

#endif

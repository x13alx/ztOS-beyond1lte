// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : le pavé à astérisques (maquette B5,
 * prototype-code-pin.html). Sert au PIN de la carte et, par le shell, au
 * code de verrouillage.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 * Version 1.1 (2026-12-14, demandes du shell 6) : zc_pin_asterisque, et les
 * commentaires de `max`, de `anim` et de zc_pin_saut précisés.
 *
 * Le code ne passe jamais par un journal ; zc_pin_effacer écrase la mémoire.
 * PIN d'une carte : 4 à 8 chiffres, donc min 4, max 8, validation par la
 * touche. Code de verrouillage : min = max = 6, validation seule.
 */
#ifndef ZC_PIN_H
#define ZC_PIN_H

#include <stdbool.h>
#include <stdint.h>
#include <cairo.h>

#define ZC_PIN_MAX 8

/* Les actions du pavé : `action` est donnée à zc_pin_init ; un toucher donne
 * (action, arg) avec arg 0..9 pour un chiffre, puis : */
#define ZC_PIN_EFFACER	10
#define ZC_PIN_VALIDER	11

struct zc_pin {
	char code[ZC_PIN_MAX + 1];	/* les chiffres saisis, terminés par 0 */
	int n;				/* combien */
	int min, max;			/* longueur admise. Emplacements dessinés : `min`
				 * au repos, un de plus par chiffre tapé au-delà,
				 * jusqu'à `max` (décision de x13alx du 2026-12-14,
				 * « PIN 4 À 8 » ; version 1.3 : plus six au repos) */
	bool valider_seul;		/* le code part dès que n == max */
	int action;
	/* animation, tenue par la pièce : ne pas y toucher */
	int anim;			/* 0 rien, 1 saut, 2 tremblement, 3 fondu d'un
				 * astérisque, 4 fondu de tous après le tremblement */
	int anim_rang;
	uint32_t anim_debut;
	double asterisques_y;		/* où la rangée a été dessinée, pour l'overlay */
};

void zc_pin_init(struct zc_pin *p, int min, int max, bool valider_seul, int action);
/* Depuis .render : la rangée d'astérisques puis le pavé, sur toute la
 * largeur, à partir de y. Rend le bas du pavé. */
double zc_pin_dessiner(cairo_t *cr, struct zc_pin *p, double y);
/* Depuis .activate, pour (p->action, arg). Vrai quand un code est à
 * vérifier : il est dans p->code ; l'appli répond par zc_pin_refuser ou passe
 * à la suite, puis zc_pin_effacer. */
bool zc_pin_touche(struct zc_pin *p, int arg);
/* Depuis .text (clavier matériel) : chiffres, "\b", "\n". Même retour. */
bool zc_pin_texte(struct zc_pin *p, const char *typed);
/* Depuis .overlay : l'astérisque qui saute, la rangée qui tremble. Ne coûte
 * rien quand rien ne bouge (la pièce retire son zmc_on_frame elle-même). */
void zc_pin_overlay(struct zc_pin *p);
void zc_pin_refuser(struct zc_pin *p);	/* tremblement (300 ms) puis vidage */
void zc_pin_effacer(struct zc_pin *p);	/* vide et écrase le code (explicit_bzero) */

/* Les deux courbes, pour les essais sans écran : t de 0 à 1. `montee` est
 * une part du côté de l'astérisque, vers le haut (0,20 au sommet) ;
 * `echelle` sa taille relative. */
void zc_pin_saut(double t, double *montee, double *echelle);	/* 200 ms */
double zc_pin_tremblement(double t);				/* décalage en points */
/* Un astérisque, son centre en cx, cy, dans un carré de `cote` points, de
 * couleur rgb (0xRRGGBB). Cairo seul : sert aussi au shell (code de
 * verrouillage), sans le cœur. */
void zc_pin_asterisque(cairo_t *cr, double cx, double cy, double cote, uint32_t rgb);

#endif

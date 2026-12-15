// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : la grille de vignettes à colonnes variables
 * (maquette B9 : 3, 4, 5 ou 6 par ligne). Posée sur la liste virtuelle du
 * cœur : une ligne de liste porte `colonnes` vignettes, donc des milliers de
 * vignettes ne coûtent que les lignes proches de l'écran.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Une seule grille par page (la liste du cœur n'a pas de donnée d'appel).
 * Les titres de section ne sont pas dans la version 1.
 */
#ifndef ZC_GRILLE_H
#define ZC_GRILLE_H

#include <stdbool.h>
#include <stdint.h>
#include <cairo.h>

#define ZC_GRILLE_MIN	3
#define ZC_GRILLE_MAX	6

struct zc_grille {
	int n;			/* nombre de vignettes */
	int colonnes;		/* ZC_GRILLE_MIN..ZC_GRILLE_MAX */
	double ecart;		/* entre deux vignettes, points */
	uint64_t revision;	/* change quand une vignette se dessinerait autrement */
	/* une vignette carrée de côté `cote`, son coin haut gauche à l'origine.
	 * `dessiner` tourne aussi sur le fil du cœur qui dessine les rangées
	 * d'avance, sous `zmc_list_lock` : texte du cœur permis, rien qui prenne
	 * `zmc_list_lock` (version 1.2, demande 10 du shell 6). */
	void (*dessiner)(cairo_t *cr, int i, double cote);
	int action;		/* un toucher donne (action, i) ; un appui long, hold(action, i) */
};

/* Depuis .render, à la hauteur y ; rend où la grille finit. */
double zc_grille(cairo_t *cr, double y, const struct zc_grille *g);
double zc_grille_cote(const struct zc_grille *g, double largeur);
/* Depuis le rappel .pinch du cœur (correctif 0301) : change `colonnes` d'un
 * cran quand le rapport passe 1,25 (moins de colonnes) ou 0,8 (plus), une
 * fois par geste ou par cran. Vrai si `colonnes` a changé : l'appli augmente
 * sa `revision` et appelle zmc_redraw. */
bool zc_grille_pincer(struct zc_grille *g, int phase, double rapport);
/* Le réarrangement en 250 ms (maquette B9 ; version 1.1, repris de
 * zc-mouvements.h du shell 6). Change le nombre de colonnes (ramené à 3..6)
 * et lance le réarrangement si la grille est à l'écran. Vrai si `colonnes` a
 * changé : augmenter `revision` et appeler zmc_redraw. zc_grille_pincer passe
 * par elle. Même modèle que la montée du menu (zc-cercles.h). */
bool zc_grille_changer(struct zc_grille *g, int colonnes);
void zc_grille_overlay(void);	/* depuis .overlay, sur la page de la grille */
/* La ligne de liste qui porte la vignette i, à remettre en haut d'écran après un changement de
 * colonnes : pour zmc_list_show(page, zc_grille_ligne(g, i)). */
int zc_grille_ligne(const struct zc_grille *g, int i);

/* ---- grille à sections (version 1.2, repris de zc-sections.h du shell 6) ----
 * (même garde que zc-sections.h : l'un ou l'autre, jamais les deux) */
#ifndef ZC_SECTIONS_H
#define ZC_SECTIONS_H
struct zc_sections {
	int n;					/* nombre de sections (au moins 1) */
	/* rang de la première vignette de la section s, croissant ; premier(0) = 0 */
	int (*premier)(int s);
	/* l'en-tête de la section s, son coin haut gauche à l'origine, sur toute
	 * la largeur, opaque ; peut tourner sur le fil du cœur qui dessine
	 * d'avance (pas de zmc_text : pango directement) */
	void (*titre)(cairo_t *cr, int s, double largeur, double hauteur);
};

/* Depuis .render, à la place de zc_grille ; rend où la grille finit. */
double zc_grille_sections(cairo_t *cr, double y, const struct zc_grille *g, const struct zc_sections *s);
/* La ligne de liste qui porte la vignette i (pour zmc_list_show), dans la
 * grille à sections dessinée en dernier. */
int zc_grille_sections_ligne(const struct zc_grille *g, const struct zc_sections *s, int i);
/* La hauteur d'un en-tête à ce nombre de colonnes, sur cette largeur. */
double zc_grille_sections_titre_h(const struct zc_grille *g, double largeur);

#endif

#endif

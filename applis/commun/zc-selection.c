// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : la sélection multiple (voir zc-selection.h).
 * Mesures de la maquette (gen6.py, × 1,58 pour 360 points) : case de 16
 * (25 points), bord de 1,5 (2,4 points) en #888, cochée pleine d'accent avec
 * une coche blanche.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "zrnmetrocore.h"
#include "zc-util.h"
#include "zc-selection.h"
#include "zc-theme.h"

#define BORD_CASE   2.4
#define GRIS_CASE   0x888888
#define CADRE       3.0
#define SOMBRE      0.35

/* rang où la clé est, ou devrait être (dichotomie) */
static int place(const struct zc_selection *s, uint64_t cle)
{
	int bas = 0, haut = s->n;
	while (bas < haut) {
		int m = (bas + haut) / 2;
		if (s->cles[m] < cle)
			bas = m + 1;
		else
			haut = m;
	}
	return bas;
}

bool zc_selection_contient(const struct zc_selection *s, uint64_t cle)
{
	if (!s || s->n == 0)
		return false;
	int i = place(s, cle);
	return i < s->n && s->cles[i] == cle;
}

int zc_selection_nombre(const struct zc_selection *s)
{
	return s ? s->n : 0;
}

/* sous zmc_list_lock (une ligne peut lire la sélection sur le fil du cœur) */
static void choisir(struct zc_selection *s, uint64_t cle, bool oui)
{
	int i = place(s, cle);
	bool la = i < s->n && s->cles[i] == cle;
	if (oui == la)
		return;
	if (!oui) {
		memmove(&s->cles[i], &s->cles[i + 1], sizeof(uint64_t) * (size_t)(s->n - i - 1));
		s->n--;
		return;
	}
	if (s->n == s->capacite) {
		int c = s->capacite ? s->capacite * 2 : 32;
		uint64_t *t = realloc(s->cles, sizeof(uint64_t) * (size_t)c);
		if (!t)
			return;
		s->cles = t;
		s->capacite = c;
	}
	memmove(&s->cles[i + 1], &s->cles[i], sizeof(uint64_t) * (size_t)(s->n - i));
	s->cles[i] = cle;
	s->n++;
}

void zc_selection_entrer(struct zc_selection *s)
{
	if (!s)
		return;
	zmc_list_lock(true);
	s->active = true;
	zmc_list_lock(false);
}

void zc_selection_quitter(struct zc_selection *s)
{
	if (!s)
		return;
	zmc_list_lock(true);
	s->active = false;
	s->n = 0;
	zmc_list_lock(false);
}

void zc_selection_choisir(struct zc_selection *s, uint64_t cle, bool oui)
{
	if (!s)
		return;
	zmc_list_lock(true);
	choisir(s, cle, oui);
	zmc_list_lock(false);
}

bool zc_selection_basculer(struct zc_selection *s, uint64_t cle)
{
	if (!s)
		return false;
	zmc_list_lock(true);
	bool oui = !zc_selection_contient(s, cle);
	choisir(s, cle, oui);
	zmc_list_lock(false);
	return oui;
}

void zc_selection_tout(struct zc_selection *s, const uint64_t *cles, int n)
{
	if (!s || !cles)
		return;
	zmc_list_lock(true);
	for (int i = 0; i < n; i++)
		choisir(s, cles[i], true);
	zmc_list_lock(false);
}

void zc_selection_vider(struct zc_selection *s)
{
	if (!s)
		return;
	zmc_list_lock(true);
	s->n = 0;
	zmc_list_lock(false);
}

static int compare(const void *a, const void *b)
{
	uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b;
	return x < y ? -1 : x > y;
}

int zc_selection_garder(struct zc_selection *s, const uint64_t *presentes, int n)
{
	if (!s || s->n == 0)
		return 0;
	uint64_t *triees = n > 0 ? malloc(sizeof(uint64_t) * (size_t)n) : NULL;
	if (n > 0 && !triees)
		return 0;
	if (n > 0) {
		memcpy(triees, presentes, sizeof(uint64_t) * (size_t)n);
		qsort(triees, (size_t)n, sizeof(uint64_t), compare);
	}
	zmc_list_lock(true);
	int k = 0, partis = 0;
	for (int i = 0; i < s->n; i++) {
		uint64_t c = s->cles[i];
		bool la = n > 0 && bsearch(&c, triees, (size_t)n, sizeof(uint64_t), compare);
		if (la)
			s->cles[k++] = c;
		else
			partis++;
	}
	s->n = k;
	zmc_list_lock(false);
	free(triees);
	return partis;
}

void zc_selection_liberer(struct zc_selection *s)
{
	if (!s)
		return;
	zmc_list_lock(true);
	free(s->cles);
	s->cles = NULL;
	s->n = s->capacite = 0;
	s->active = false;
	zmc_list_lock(false);
}

uint64_t zc_selection_cle_chemin(const char *chemin)
{
	uint64_t h = 1469598103934665603ULL;
	for (const char *p = chemin ? chemin : ""; *p; p++) {
		h ^= (unsigned char)*p;
		h *= 1099511628211ULL;
	}
	return h;
}

/* ---- dessin (peut tourner sur le fil du cœur) ---- */

static void couleur(cairo_t *cr, uint32_t rgb, double a)
{
	cairo_set_source_rgba(cr, ((rgb >> 16) & 0xff) / 255.0, ((rgb >> 8) & 0xff) / 255.0, (rgb & 0xff) / 255.0, a);
}

static uint32_t accent(void)
{
	return zmc.accent ? zmc.accent : 0x0050EF;
}

void zc_case(cairo_t *cr, double x, double y, double cote, bool cochee)
{
	if (cote <= 0)
		return;
	double b = BORD_CASE * cote / 25.0;
	cairo_save(cr);
	cairo_new_path(cr);
	if (cochee) {
		couleur(cr, accent(), 1);
		cairo_rectangle(cr, x, y, cote, cote);
		cairo_fill(cr);
		/* la coche du pictogramme « valider », dans un carré de 24 */
		cairo_translate(cr, x + cote * 0.1, y + cote * 0.1);
		cairo_scale(cr, cote * 0.8 / 24, cote * 0.8 / 24);
		cairo_set_source_rgb(cr, 1, 1, 1);
		cairo_set_line_width(cr, 2.6);
		cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND);
		cairo_set_line_join(cr, CAIRO_LINE_JOIN_ROUND);
		cairo_move_to(cr, 5, 12.5);
		cairo_line_to(cr, 9.5, 17);
		cairo_line_to(cr, 19, 7);
		cairo_stroke(cr);
	} else {
		couleur(cr, zc_palette()->fond, 1);     /* le fond de la case : celui du thème, même sur une photo */
		cairo_rectangle(cr, x, y, cote, cote);
		cairo_fill(cr);
		couleur(cr, GRIS_CASE, 1);
		cairo_set_line_width(cr, b);
		cairo_rectangle(cr, x + b / 2, y + b / 2, cote - b, cote - b);
		cairo_stroke(cr);
	}
	cairo_restore(cr);
}

void zc_selection_tuile(cairo_t *cr, double cote, bool choisie)
{
	if (cote <= 0)
		return;
	double c = cote * 0.22 < 18 ? 18 : cote * 0.22 > 25 ? 25 : cote * 0.22;
	cairo_save(cr);
	cairo_new_path(cr);
	if (choisie) {
		cairo_set_source_rgba(cr, 0, 0, 0, SOMBRE);
		cairo_rectangle(cr, 0, 0, cote, cote);
		cairo_fill(cr);
		couleur(cr, accent(), 1);
		cairo_set_line_width(cr, CADRE);
		cairo_rectangle(cr, CADRE / 2, CADRE / 2, cote - CADRE, cote - CADRE);
		cairo_stroke(cr);
	}
	zc_case(cr, cote - c - 5, 5, c, choisie);
	cairo_restore(cr);
}

void zc_selection_resume(char *sortie, size_t n, int nombre, int64_t octets)
{
	if (!sortie || n == 0)
		return;
	char texte[96];
	if (nombre == 1)
		snprintf(texte, sizeof(texte), "%s", ZT_("1 item selected"));
	else
		snprintf(texte, sizeof(texte), ZT_("%d items selected"), nombre);
	if (octets < 0) {
		snprintf(sortie, n, "%s", texte);
		return;
	}
	char t[32];
	zc_taille_lisible(t, sizeof(t), (uint64_t)octets);
	snprintf(sortie, n, "%s · %s", texte, t);
}

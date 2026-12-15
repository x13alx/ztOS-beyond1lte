// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : la page de la corbeille commune (voir
 * zc-corbeille-vue.h). Liste virtuelle du cœur (une corbeille peut être
 * longue) ; une ligne de 70 points : case de 25, icône de 54, nom en 20,
 * ligne grise en 14 (mesures de la liste de B18, × 1,58). Les lignes se
 * dessinent aussi sur le fil du cœur : elles n'appellent ni zmc_text ni la
 * langue ; leurs textes sont faits au chargement, sur le fil de la boucle.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <pango/pangocairo.h>
#include "zrnmetrocore.h"
#include "zc-cercles.h"
#include "zc-types.h"
#include "zc-util.h"
#include "zc-corbeille-vue.h"
#include "zc-theme.h"

#define LIGNE_H     70.0
#define CASE        25.0
#define ICONE       54.0
#define ECART       14.0
#define NOM_CORPS   20.0
#define SOUS_CORPS  14.0

static struct zc_corbeille_vue *courante;

static const char *base_de(const char *chemin)
{
	const char *b = strrchr(chemin, '/');
	return b && b[1] ? b + 1 : chemin;
}

/* « Documents › Factures · 412 Ko · hier » : le dossier d'origine, depuis
 * le dossier personnel s'il y est */
static void ligne_grise(char *sortie, size_t n, const struct zc_jete *j, int64_t maintenant)
{
	char dossier[PATH_MAX], taille[32], quand[64];
	snprintf(dossier, sizeof(dossier), "%s", j->origine);
	char *barre = strrchr(dossier, '/');
	if (barre)
		*barre = '\0';
	const char *maison = getenv("HOME");
	const char *montre = dossier;
	size_t lm = maison ? strlen(maison) : 0;
	if (lm > 1 && strncmp(dossier, maison, lm) == 0 && (dossier[lm] == '/' || dossier[lm] == '\0'))
		montre = dossier[lm] ? dossier + lm + 1 : ZT_("home");
	char chemin[PATH_MAX];
	size_t o = 0;
	for (const char *p = montre; *p && o + 6 < sizeof(chemin); p++) {
		if (*p == '/') {
			memcpy(chemin + o, " \xe2\x80\xba ", 5);    /* « › » */
			o += 5;
		} else {
			chemin[o++] = *p;
		}
	}
	chemin[o] = '\0';
	zc_taille_lisible(taille, sizeof(taille), (uint64_t)(j->taille > 0 ? j->taille : 0));
	zc_date_relative(quand, sizeof(quand), (time_t)j->jete_le, (time_t)maintenant);
	snprintf(sortie, n, "%s · %s · %s", chemin, taille, quand);
}

static uint64_t cle_de(const struct zc_jete *j)
{
	return zc_selection_cle_chemin(j->nom);
}

int zc_corbeille_vue_charger(struct zc_corbeille_vue *v)
{
	if (!v)
		return 0;
	struct zc_jete *liste = NULL;
	int n = zc_corbeille_lister(&liste);
	if (v->garder && liste) {               /* le filtre de l'appli, dans l'ordre */
		int k = 0;
		for (int i = 0; i < n; i++)
			if (v->garder(&liste[i]))
				liste[k++] = liste[i];
		n = k;
	}
	char (*sous)[192] = n > 0 ? calloc((size_t)n, sizeof(*sous)) : NULL;
	int64_t maintenant = v->maintenant ? v->maintenant : (int64_t)time(NULL);
	for (int i = 0; sous && i < n; i++)
		ligne_grise(sous[i], sizeof(sous[i]), &liste[i], maintenant);
	uint64_t *cles = n > 0 ? malloc(sizeof(uint64_t) * (size_t)n) : NULL;
	for (int i = 0; cles && i < n; i++)
		cles[i] = cle_de(&liste[i]);
	zc_selection_garder(&v->sel, cles, cles ? n : 0);
	free(cles);
	zmc_list_lock(true);            /* les lignes lisent la liste sur le fil du cœur */
	free(v->liste);
	free(v->sous);
	v->liste = liste;
	v->sous = sous;
	v->n = sous || n == 0 ? n : 0;
	v->sel.active = true;
	v->revision++;
	zmc_list_lock(false);
	return v->n;
}

/* ---- dessin d'une ligne (aussi sur le fil du cœur) ---- */

static void texte(cairo_t *cr, const char *s, const char *police, double corps, double x, double y,
                  double largeur, uint32_t rgb)
{
	PangoLayout *pl = pango_cairo_create_layout(cr);
	PangoFontDescription *d = pango_font_description_from_string(police);
	pango_font_description_set_absolute_size(d, corps * PANGO_SCALE);
	pango_layout_set_font_description(pl, d);
	pango_font_description_free(d);
	pango_layout_set_text(pl, s, -1);
	pango_layout_set_width(pl, (int)(largeur * PANGO_SCALE));
	pango_layout_set_ellipsize(pl, PANGO_ELLIPSIZE_END);
	cairo_set_source_rgb(cr, ((rgb >> 16) & 0xff) / 255.0, ((rgb >> 8) & 0xff) / 255.0, (rgb & 0xff) / 255.0);
	cairo_move_to(cr, x, y);
	pango_cairo_show_layout(cr, pl);
	g_object_unref(pl);
}

static void ligne(cairo_t *cr, int i)
{
	const struct zc_corbeille_vue *v = courante;
	if (!v || i < 0 || i >= v->n)
		return;
	const struct zc_jete *j = &v->liste[i];
	double x = ZMC_MARGIN, my = (LIGNE_H - ICONE) / 2;
	zc_case(cr, x, (LIGNE_H - CASE) / 2, CASE, zc_selection_contient(&v->sel, cle_de(j)));
	x += CASE + ECART;
	if (j->dossier)
		zc_icone_dossier(cr, x, my, ICONE);
	else
		zc_icone_type(cr, zc_type_de(j->origine), x, my, ICONE);
	x += ICONE + ECART;
	double l = zmc.width - ZMC_MARGIN - x;
	texte(cr, base_de(j->origine), FONT_REGULAR, NOM_CORPS, x, my - 2, l, zc_palette()->encre);
	texte(cr, v->sous[i], FONT_REGULAR, SOUS_CORPS, x, my + 28, l, zc_palette()->secondaire);
}

static bool toucher(int i, double x, double y, struct zmc_hit *hit)
{
	const struct zc_corbeille_vue *v = courante;
	(void)x;
	(void)y;
	if (!v || i < 0 || i >= v->n)
		return false;
	*hit = (struct zmc_hit){ 0, 0, zmc.width, LIGNE_H, v->action, i, false, false };
	return true;
}

double zc_corbeille_vue(cairo_t *cr, double y, struct zc_corbeille_vue *v)
{
	if (!v)
		return y;
	courante = v;
	if (v->n == 0) {
		uint32_t g = zc_palette()->secondaire;
		cairo_set_source_rgb(cr, ((g >> 16) & 0xff) / 255.0, ((g >> 8) & 0xff) / 255.0, (g & 0xff) / 255.0);
		return y + zmc_text(cr, "the trash is empty", FONT_LIGHT, 20, ZMC_MARGIN, y + 8, zmc.width - 2 * ZMC_MARGIN) + 16;
	}
	struct zmc_list l = {
		.count = v->n,
		.row_h = LIGNE_H,
		.revision = v->revision * 1000003 + (uint64_t)zmc.width,
		.draw_row = ligne,
		.row_hit = toucher,
	};
	return zmc_list(cr, y, &l);
}

void zc_corbeille_vue_toucher(struct zc_corbeille_vue *v, int i)
{
	if (!v || i < 0 || i >= v->n)
		return;
	zc_selection_basculer(&v->sel, cle_de(&v->liste[i]));
	v->revision++;
}

void zc_corbeille_vue_tout(struct zc_corbeille_vue *v)
{
	if (!v)
		return;
	for (int i = 0; i < v->n; i++)
		zc_selection_choisir(&v->sel, cle_de(&v->liste[i]), true);
	v->revision++;
}

int zc_corbeille_vue_choisis(const struct zc_corbeille_vue *v, int64_t *octets)
{
	int n = 0;
	int64_t o = 0;
	for (int i = 0; v && i < v->n; i++)
		if (zc_selection_contient(&v->sel, cle_de(&v->liste[i]))) {
			n++;
			o += v->liste[i].taille > 0 ? v->liste[i].taille : 0;
		}
	if (octets)
		*octets = o;
	return n;
}

/* « nom (k).ext » dans le dossier d'origine */
static enum zc_corbeille_code restaurer_ailleurs(const struct zc_jete *j)
{
	char dossier[PATH_MAX], base[NAME_MAX + 1], ext[NAME_MAX + 1] = "", essai[PATH_MAX + 16];
	snprintf(dossier, sizeof(dossier), "%s", j->origine);
	char *barre = strrchr(dossier, '/');
	if (!barre)
		return ZC_CORBEILLE_ECHEC;
	*barre = '\0';
	snprintf(base, sizeof(base), "%s", barre + 1);
	char *point = j->dossier ? NULL : strrchr(base, '.');
	if (point && point != base) {
		snprintf(ext, sizeof(ext), "%s", point);
		*point = '\0';
	}
	for (int k = 2; k < 100; k++) {
		snprintf(essai, sizeof(essai), "%s/%s (%d)%s", dossier, base, k, ext);
		enum zc_corbeille_code r = zc_corbeille_restaurer_vers(j->nom, essai);
		if (r != ZC_CORBEILLE_PRIS)
			return r;
	}
	return ZC_CORBEILLE_PRIS;
}

static int traiter(struct zc_corbeille_vue *v, bool restaurer)
{
	int faits = 0;
	for (int i = 0; v && i < v->n; i++) {
		const struct zc_jete *j = &v->liste[i];
		if (!zc_selection_contient(&v->sel, cle_de(j)))
			continue;
		enum zc_corbeille_code r = restaurer ? zc_corbeille_restaurer(j->nom) : zc_corbeille_supprimer(j->nom);
		if (restaurer && r == ZC_CORBEILLE_PRIS)
			r = restaurer_ailleurs(j);
		faits += r == ZC_CORBEILLE_OK;
	}
	if (v) {
		zc_selection_vider(&v->sel);
		zc_corbeille_vue_charger(v);
	}
	return faits;
}

int zc_corbeille_vue_restaurer(struct zc_corbeille_vue *v)
{
	return traiter(v, true);
}

int zc_corbeille_vue_supprimer(struct zc_corbeille_vue *v)
{
	return traiter(v, false);
}

int zc_corbeille_vue_vider(struct zc_corbeille_vue *v)
{
	int n = v ? v->n : 0;
	if (zc_corbeille_supprimer(NULL) != ZC_CORBEILLE_OK)
		n = 0;
	if (v) {
		zc_selection_vider(&v->sel);
		zc_corbeille_vue_charger(v);
	}
	return n;
}

double zc_corbeille_vue_cercles(cairo_t *cr, const struct zc_corbeille_vue *v, double droite, double y,
                                int action_restaurer, int action_supprimer, int action_plus)
{
	bool rien = zc_corbeille_vue_choisis(v, NULL) == 0;
	const struct zc_cercle c[3] = {
		{ "restaurer", "restore", action_restaurer, 0, false, rien },
		{ "supprimer", "delete", action_supprimer, 0, false, rien },
		{ "plus", NULL, action_plus, 0, false, false },
	};
	return zc_cercles(cr, c, 3, droite, y);
}

bool zc_corbeille_garder_medias(const struct zc_jete *j)
{
	if (!j || j->dossier)
		return false;
	const struct zc_type *t = zc_type_de(j->origine);
	return t && (t->famille == ZC_F_IMAGE || t->famille == ZC_F_VIDEO);
}

void zc_corbeille_vue_liberer(struct zc_corbeille_vue *v)
{
	if (!v)
		return;
	zmc_list_lock(true);
	if (courante == v)
		courante = NULL;
	free(v->liste);
	free(v->sous);
	v->liste = NULL;
	v->sous = NULL;
	v->n = 0;
	zmc_list_lock(false);
	zc_selection_liberer(&v->sel);
}

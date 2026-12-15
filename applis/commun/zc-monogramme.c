// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : le monogramme (voir zc-monogramme.h, maquette B4 v5).
 * Les initiales d'un contact, deux ou trois grandes lettres légères posées
 * sur le bas de la zone, qui dépassent à droite, sur une couleur du moteur ;
 * et la pastille des listes. Prénom composé ou deux prénoms : trois lettres.
 * Cairo, pango et GLib seulement : rien du cœur.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */

#include <stdbool.h>
#include <string.h>
#include <glib.h>
#include <pango/pangocairo.h>
#include "zc-monogramme.h"

/* la police légère du cœur (FONT_LIGHT de zrnmetrocore.h), redite ici pour
 * que cette pièce se compile et s'essaie sans le cœur */
#define POLICE_LEGERE "Segoe UI Light, Selawik Light, Selawik, Open Sans Light, sans-serif"
#define POLICE_PASTILLE "Segoe UI Semilight, Selawik Semilight, Selawik, Open Sans, sans-serif"

/* Proportions relevées sur la maquette (gen6.py, monogramme) :
 * zone 186 x 230, lettres de 150 ; fiche 214 x 150, lettres de 118 ;
 * carré de 64, lettres de 50. */
#define CORPS_SUR_HAUTEUR 0.79   /* 118 / 150 */
#define CORPS_SUR_LARGEUR 0.81   /* 150 / 186 */
#define TROIS_LETTRES     0.69   /* 104 / 150 */
#define RETRAIT_GAUCHE    0.10   /* 14 / 150, en corps */
#define LEVEE_TROIS       0.09   /* trois lettres : la base un peu au-dessus du bord */
#define INTERLETTRE      -0.027  /* -4 / 150, en corps */
/* la pastille : lettres centrées, plus petites à trois */
#define PASTILLE_DEUX     0.44
#define PASTILLE_TROIS    0.34

/* Particules ignorées dans le nom (étude, question Q6 : « les ignorer »). */
static const char *const particules[] = {
	"de", "du", "des", "d", "van", "von", "der", "den", "di", "da", NULL
};

static bool est_particule(const char *mot, size_t octets)
{
	char *pli = g_utf8_strdown(mot, (gssize)octets);
	bool oui = false;
	for (int i = 0; particules[i]; i++)
		if (strcmp(pli, particules[i]) == 0) {
			oui = true;
			break;
		}
	g_free(pli);
	return oui;
}

struct mot { const char *debut; size_t octets; };

/* Découpe un texte en mots : les séparateurs sont tout ce qui n'est ni lettre
 * ni chiffre (espace, trait d'union, apostrophe, point). */
static int mots(const char *texte, struct mot *m, int max)
{
	int n = 0;
	const char *p = texte, *debut = NULL;
	while (p && *p) {
		gunichar c = g_utf8_get_char(p);
		const char *apres = g_utf8_next_char(p);
		if (g_unichar_isalnum(c)) {
			if (!debut)
				debut = p;
		} else if (debut) {
			if (n < max)
				m[n++] = (struct mot){ debut, (size_t)(p - debut) };
			debut = NULL;
		}
		p = apres;
	}
	if (debut && n < max)
		m[n++] = (struct mot){ debut, (size_t)(p - debut) };
	return n;
}

/* Retire les particules, sauf si tout le nom n'est fait que de particules. */
static int sans_particules(struct mot *m, int n)
{
	int k = 0;
	struct mot garde[8];
	for (int i = 0; i < n && k < 8; i++)
		if (!est_particule(m[i].debut, m[i].octets))
			garde[k++] = m[i];
	if (k == 0)
		return n;
	memcpy(m, garde, (size_t)k * sizeof(*m));
	return k;
}

/* Ajoute à s la majuscule de la lettre de rang « rang » du mot. */
static bool lettre(GString *s, const struct mot *m, int rang)
{
	const char *p = m->debut, *fin = m->debut + m->octets;
	for (int i = 0; i < rang && p < fin; i++)
		p = g_utf8_next_char(p);
	if (p >= fin)
		return false;
	g_string_append_unichar(s, g_unichar_toupper(g_utf8_get_char(p)));
	return true;
}

static char *propre(const char *texte)
{
	if (!texte || !g_utf8_validate(texte, -1, NULL))
		return g_strdup("");
	return g_utf8_normalize(texte, -1, G_NORMALIZE_NFC);
}

int zc_initiales(char *sortie, size_t n, const char *prenom, const char *nom)
{
	if (!sortie || n == 0)
		return 0;
	sortie[0] = '\0';

	char *p = propre(prenom), *q = propre(nom);
	struct mot mp[8], mn[8];
	int np = mots(p, mp, 8);
	int nn = sans_particules(mn, mots(q, mn, 8));
	GString *s = g_string_new(NULL);
	int lettres = 0;

	if (np > 0 && nn > 0) {
		/* un ou deux prénoms, puis le nom */
		for (int i = 0; i < np && i < 2; i++)
			lettres += lettre(s, &mp[i], 0);
		lettres += lettre(s, &mn[0], 0);
	} else {
		/* un seul champ rempli : ses mots, trois au plus ; un seul mot
		 * donne ses deux premières lettres */
		struct mot *m = np > 0 ? mp : mn;
		int k = np > 0 ? np : nn;
		if (np > 0)
			k = sans_particules(m, k);
		if (k == 1) {
			lettres += lettre(s, &m[0], 0);
			lettres += lettre(s, &m[0], 1);
		} else {
			for (int i = 0; i < k && i < 3; i++)
				lettres += lettre(s, &m[i], 0);
		}
	}

	if (s->len < n)
		memcpy(sortie, s->str, s->len + 1);
	else
		lettres = 0;       /* tampon trop court : rien plutôt qu'un morceau */
	g_string_free(s, TRUE);
	g_free(p);
	g_free(q);
	return lettres;
}

void zc_monogramme(cairo_t *cr, const char *lettres, const struct zc_couleur *c,
                   double x, double y, double l, double h)
{
	if (l <= 0 || h <= 0)
		return;
	cairo_save(cr);
	cairo_rectangle(cr, x, y, l, h);
	cairo_clip(cr);
	if (c)
		zc_couleur_peindre(cr, c, x, y, l, h);

	glong nl = lettres && g_utf8_validate(lettres, -1, NULL) ? g_utf8_strlen(lettres, -1) : 0;
	if (nl > 0) {
		double corps = CORPS_SUR_HAUTEUR * h;
		if (corps > CORPS_SUR_LARGEUR * l)
			corps = CORPS_SUR_LARGEUR * l;
		double retrait = RETRAIT_GAUCHE * corps;  /* le même pour 2 et 3 lettres */
		double levee = 0;
		if (nl >= 3) {
			levee = LEVEE_TROIS * corps * TROIS_LETTRES;
			corps *= TROIS_LETTRES;
		}

		PangoLayout *pl = pango_cairo_create_layout(cr);
		PangoFontDescription *d = pango_font_description_from_string(POLICE_LEGERE);
		pango_font_description_set_absolute_size(d, corps * PANGO_SCALE);
		pango_layout_set_font_description(pl, d);
		pango_font_description_free(d);
		PangoAttrList *a = pango_attr_list_new();
		pango_attr_list_insert(a, pango_attr_letter_spacing_new(
			(int)(INTERLETTRE * corps * PANGO_SCALE)));
		pango_layout_set_attributes(pl, a);
		pango_attr_list_unref(a);
		pango_layout_set_text(pl, lettres, -1);

		/* la ligne de base posée sur le bord bas de la zone */
		double base = pango_layout_get_baseline(pl) / (double)PANGO_SCALE;
		cairo_set_source_rgb(cr, 1, 1, 1);
		cairo_move_to(cr, x + retrait, y + h - levee - base);
		pango_cairo_show_layout(cr, pl);
		g_object_unref(pl);
	}
	cairo_restore(cr);
}

void zc_pastille(cairo_t *cr, const char *lettres, const struct zc_couleur *c,
                 double x, double y, double cote)
{
	if (cote <= 0)
		return;
	cairo_save(cr);
	cairo_rectangle(cr, x, y, cote, cote);
	cairo_clip(cr);
	if (c)
		zc_couleur_peindre(cr, c, x, y, cote, cote);

	glong nl = lettres && g_utf8_validate(lettres, -1, NULL) ? g_utf8_strlen(lettres, -1) : 0;
	if (nl > 0) {
		double corps = (nl >= 3 ? PASTILLE_TROIS : PASTILLE_DEUX) * cote;
		PangoLayout *pl = pango_cairo_create_layout(cr);
		PangoFontDescription *d = pango_font_description_from_string(POLICE_PASTILLE);
		pango_font_description_set_absolute_size(d, corps * PANGO_SCALE);
		pango_layout_set_font_description(pl, d);
		pango_font_description_free(d);
		pango_layout_set_text(pl, lettres, -1);
		/* centrées sur l'encre des lettres, pas sur la ligne : des capitales
		 * n'ont pas de jambage */
		PangoRectangle encre;
		pango_layout_get_extents(pl, &encre, NULL);
		cairo_set_source_rgb(cr, 1, 1, 1);
		cairo_move_to(cr,
			x + (cote - encre.width / (double)PANGO_SCALE) / 2 - encre.x / (double)PANGO_SCALE,
			y + (cote - encre.height / (double)PANGO_SCALE) / 2 - encre.y / (double)PANGO_SCALE);
		pango_cairo_show_layout(cr, pl);
		g_object_unref(pl);
	}
	cairo_restore(cr);
}

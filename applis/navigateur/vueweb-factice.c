// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/navigateur : le moteur factice. Il ne charge rien : chaque
 * adresse donne une page inventée (comme la maquette B24 : un titre, des
 * lignes, une image), dessinée par cairo. Il sert au banc natif, aux rendus
 * et aux essais de l'interface, tant que la couche WPE (vueweb-wpe.c) n'est
 * pas écrite ; il ne va jamais dans l'image (appli.mk).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

#include "vueweb.h"

#define HIST_MAX	50
#define PAGE_H		1400.0	/* hauteur d'une page inventée, en points */

struct vueweb {
	bool privee, visible, ordinateur;
	const struct vueweb_rappels *r;
	void *donnee;
	char hist[HIST_MAX][NAV_ADRESSE_MAX];
	int n_hist, ici;		/* ici : rang de la page montrée, -1 si aucune */
	char titre[NAV_TITRE_MAX];
	double x, y, l, h, defile;
	double doigt_y, defile_depart;
	int doigt;
	char cherche[128];
	enum vueweb_erreur erreur;
	bool champ;
	double champ_bas;
};

static struct nav_reglages reglages;
int vueweb_factice_vivantes;	/* lu par les essais : vues créées moins détruites */

/* le titre d'une page inventée, d'après l'hôte */
static void titre_de(const char *adresse, char *t, size_t n)
{
	static const struct { const char *hote, *titre; } connus[] = {
		{ "ztos.online", "ztOS" },
		{ "meteo.example", "Météo · Laval" },
		{ "fr.wikipedia.org", "Wikipédia" },
		{ "duckduckgo.com", "DuckDuckGo" },
	};
	char h[256];
	nav_hote(adresse, h, sizeof(h));
	for (size_t i = 0; i < sizeof(connus) / sizeof(connus[0]); i++)
		if (!strcasecmp(h, connus[i].hote)) {
			snprintf(t, n, "%s", connus[i].titre);
			return;
		}
	snprintf(t, n, "%s", h);
}

struct vueweb *vueweb_creer(bool privee, const struct vueweb_rappels *r, void *donnee)
{
	struct vueweb *v = calloc(1, sizeof(*v));
	if (!v)
		return NULL;
	v->privee = privee;
	v->r = r;
	v->donnee = donnee;
	v->ici = -1;
	v->visible = true;
	vueweb_factice_vivantes++;
	return v;
}

void vueweb_detruire(struct vueweb *v)
{
	if (!v)
		return;
	vueweb_factice_vivantes--;
	free(v);
}

static void montre(struct vueweb *v)
{
	char h[256];
	titre_de(v->hist[v->ici], v->titre, sizeof(v->titre));
	v->defile = 0;
	/* deux hôtes d'essai : l'un ne répond pas (le délai), l'autre est
	 * introuvable (le réseau) ; la page d'erreur de l'appli les montre */
	nav_hote(v->hist[v->ici], h, sizeof(h));
	v->erreur = !strcasecmp(h, "lent.example") ? VW_ERREUR_DELAI
		  : !strcasecmp(h, "injoignable.example") ? VW_ERREUR_RESEAU : VW_ERREUR_AUCUNE;
	if (v->r && v->r->change)
		v->r->change(v, v->donnee);
	if (v->r && v->r->fini)
		v->r->fini(v, v->erreur == VW_ERREUR_AUCUNE, v->donnee);
}

enum vueweb_erreur vueweb_erreur(const struct vueweb *v) { return v->erreur; }

/* pour les essais : un champ de la page prend (ou rend) le clavier */
void vueweb_factice_champ(struct vueweb *v, bool actif, double bas, int genre)
{
	v->champ = actif;
	v->champ_bas = bas;
	if (v->r && v->r->saisie)
		v->r->saisie(v, actif, bas, genre, v->donnee);
}

void vueweb_charger(struct vueweb *v, const char *adresse)
{
	if (!adresse || !adresse[0])
		return;
	char num[48];
	if (nav_lien_externe(adresse, num, sizeof(num)) != NAV_LIEN_AUCUN) {
		/* comme un lien touché : à l'appli, jamais chargé */
		if (v->r && v->r->externe)
			v->r->externe(v, adresse, v->donnee);
		return;
	}
	if (v->ici < HIST_MAX - 1) {
		v->ici++;
	} else {
		memmove(v->hist[0], v->hist[1], sizeof(v->hist[0]) * (HIST_MAX - 1));
	}
	snprintf(v->hist[v->ici], sizeof(v->hist[0]), "%s", adresse);
	v->n_hist = v->ici + 1;	/* ce qui était « suivant » est oublié */
	montre(v);
}

void vueweb_recharger(struct vueweb *v)
{
	if (v->ici >= 0)
		montre(v);
}

void vueweb_arreter(struct vueweb *v) { (void)v; }

void vueweb_precedent(struct vueweb *v)
{
	if (vueweb_peut_reculer(v)) {
		v->ici--;
		montre(v);
	}
}

void vueweb_suivant(struct vueweb *v)
{
	if (vueweb_peut_avancer(v)) {
		v->ici++;
		montre(v);
	}
}

bool vueweb_peut_reculer(const struct vueweb *v) { return v->ici > 0; }
bool vueweb_peut_avancer(const struct vueweb *v) { return v->ici >= 0 && v->ici < v->n_hist - 1; }
const char *vueweb_adresse(const struct vueweb *v) { return v->ici >= 0 ? v->hist[v->ici] : ""; }
const char *vueweb_titre(const struct vueweb *v) { return v->titre; }
double vueweb_avancement(const struct vueweb *v) { (void)v; return 1; }

enum vueweb_surete vueweb_surete(const struct vueweb *v)
{
	return v->ici >= 0 && nav_adresse_chiffree(v->hist[v->ici]) ? VW_CHIFFRE : VW_SANS_CHIFFRE;
}

void vueweb_placer(struct vueweb *v, double x, double y, double l, double h)
{
	v->x = x;
	v->y = y;
	v->l = l;
	v->h = h;
}

void vueweb_visible(struct vueweb *v, bool visible) { v->visible = visible; }

/* une page inventée, son haut en 0, `l` de large, décalée de `defile` */
static void page(cairo_t *cr, const struct vueweb *v, double l, double defile)
{
	unsigned graine = 0;
	for (const char *p = vueweb_adresse(v); *p; p++)
		graine = graine * 31 + (unsigned char)*p;
	double m = 14, y = 10 - defile, texte = reglages.texte > 0 ? reglages.texte / 100.0 : 1;
	cairo_set_source_rgb(cr, 1, 1, 1);
	cairo_paint(cr);
	cairo_set_source_rgb(cr, 0.13, 0.13, 0.13);
	cairo_rectangle(cr, m, y + 4, (l - 2 * m) * 0.7, 22 * texte);
	cairo_fill(cr);
	y += 36 * texte;
	for (int bloc = 0; y < PAGE_H - defile && bloc < 12; bloc++) {
		int n = 3 + (int)((graine >> (bloc % 8)) % 4);
		for (int i = 0; i < n; i++) {
			double part = i == n - 1 ? 0.55 + ((graine >> i) % 30) / 100.0 : 1;
			cairo_set_source_rgb(cr, 0.8, 0.8, 0.8);
			cairo_rectangle(cr, m, y, (l - 2 * m) * part, 7 * texte);
			cairo_fill(cr);
			y += 13 * texte;
		}
		y += 6;
		if (bloc % 2 == 0) {
			cairo_set_source_rgb(cr, 0.87, 0.87, 0.93);
			cairo_rectangle(cr, m, y, l - 2 * m, 120);
			cairo_fill(cr);
			y += 130;
		}
	}
}

bool vueweb_dessiner(struct vueweb *v, cairo_t *cr)
{
	cairo_save(cr);
	cairo_rectangle(cr, v->x, v->y, v->l, v->h);
	cairo_clip(cr);
	cairo_translate(cr, v->x, v->y);
	page(cr, v, v->l, v->defile);
	cairo_restore(cr);
	return true;
}

void vueweb_presenter(struct vueweb *v) { (void)v; }

cairo_surface_t *vueweb_vignette(struct vueweb *v, int l, int h)
{
	if (v->ici < 0 || l <= 0 || h <= 0 || v->l <= 0)
		return NULL;
	cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, l, h);
	cairo_t *cr = cairo_create(s);
	double e = l / v->l;	/* la largeur de la page tient dans la vignette */
	cairo_scale(cr, e, e);
	page(cr, v, v->l, v->defile);
	cairo_destroy(cr);
	return s;
}

bool vueweb_toucher(struct vueweb *v, int phase, int id, double x, double y, uint32_t temps)
{
	(void)x;
	(void)temps;
	switch (phase) {
	case 0:
		v->doigt = id;
		v->doigt_y = y;
		v->defile_depart = v->defile;
		return true;
	case 1:
		if (id == v->doigt) {
			double d = v->defile_depart + v->doigt_y - y, max = PAGE_H - v->h;
			v->defile = d < 0 ? 0 : d > max ? (max > 0 ? max : 0) : d;
			if (v->r && v->r->image)
				v->r->image(v, v->donnee);
		}
		return true;
	default:
		return true;
	}
}

void vueweb_taper(struct vueweb *v, const char *texte) { (void)v; (void)texte; }

bool vueweb_saisie_active(const struct vueweb *v, double *bas)
{
	if (bas)
		*bas = v->champ_bas;
	return v->champ;
}

int vueweb_chercher(struct vueweb *v, const char *mots, bool en_arriere)
{
	(void)en_arriere;
	snprintf(v->cherche, sizeof(v->cherche), "%s", mots);
	return mots[0] && strcasestr(v->titre, mots) ? 1 : 0;
}

void vueweb_chercher_fin(struct vueweb *v) { v->cherche[0] = 0; }
void vueweb_version_ordinateur(struct vueweb *v, bool oui) { v->ordinateur = oui; }

/* l'état : les adresses de l'historique, séparées par un octet nul, puis le rang */
bool vueweb_etat(const struct vueweb *v, void **octets, size_t *n)
{
	size_t t = 16;
	for (int i = 0; i < v->n_hist; i++)
		t += strlen(v->hist[i]) + 1;
	char *b = malloc(t), *p = b;
	if (!b)
		return false;
	p += sprintf(p, "%d", v->ici) + 1;
	for (int i = 0; i < v->n_hist; i++)
		p += sprintf(p, "%s", v->hist[i]) + 1;
	*octets = b;
	*n = (size_t)(p - b);
	return true;
}

bool vueweb_restaurer(struct vueweb *v, const void *octets, size_t n)
{
	const char *p = octets, *fin = p + n;
	if (!n || p[n - 1] != 0)
		return false;	/* état abîmé : refusé, on rechargera l'adresse */
	int ici = atoi(p);
	p += strlen(p) + 1;
	v->n_hist = 0;
	while (p < fin && v->n_hist < HIST_MAX) {
		snprintf(v->hist[v->n_hist++], sizeof(v->hist[0]), "%s", p);
		p += strlen(p) + 1;
	}
	if (v->n_hist == 0 || ici < 0 || ici >= v->n_hist) {
		v->n_hist = 0;
		v->ici = -1;
		return false;
	}
	v->ici = ici;
	montre(v);
	return true;
}

void vueweb_appliquer(const struct nav_reglages *r) { reglages = *r; }
void vueweb_effacer_donnees(void) {}
void vueweb_attendre(int ms) { (void)ms; }
void vueweb_suivre_telechargements(void (*suivi)(const struct vueweb_telech *t)) { (void)suivi; }
void vueweb_annuler_telechargement(int id) { (void)id; }

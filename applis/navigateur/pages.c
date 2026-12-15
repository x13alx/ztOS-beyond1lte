// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/navigateur : les pages (maquette B24). La page web et sa
 * barre d'adresse en bas, claire comme la page (façon Internet Explorer
 * mobile) ; les suggestions pendant la frappe ; la page d'un onglet neuf ;
 * le pivot onglets / privés en vignettes ; le menu « … » ; favoris,
 * historique, téléchargements.
 * Tout texte venu d'une page (titre, adresse) passe par les fonctions
 * « _raw » : jamais traduit, jamais lu comme une clé.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <string.h>
#include <time.h>

#include "nav-ui.h"

#define BARRE_H		48.0	/* la barre d'adresse */
#define CHAMP_H		32.0
#define BOUTON_L	40.0
#define SUGG_H		56.0	/* une ligne de suggestion */
#define LIGNE_H		64.0	/* une ligne de favori ou d'historique */
#define ONGLET_MODULE	150.0	/* largeur visée d'une vignette d'onglet */
#define ONGLET_ECART	10.0
#define ONGLET_TITRE_H	26.0
#define BANDE_H		40.0	/* la bande d'onglets de la tablette */
#define BANDE_ONGLET_L	220.0	/* largeur visée d'un onglet de la bande */

/* ---------------- petites aides ---------------- */

static void rgb(cairo_t *cr, uint32_t c) { zmc_set_rgb(cr, c); }

static void rect(cairo_t *cr, uint32_t c, double x, double y, double l, double h)
{
	rgb(cr, c);
	cairo_rectangle(cr, x, y, l, h);
	cairo_fill(cr);
}

/* un texte venu d'une page, sur une ligne, coupé à `l` */
static void brut(cairo_t *cr, uint32_t c, const char *s, const char *police, double taille,
		 double x, double y, double l)
{
	rgb(cr, c);
	zmc_text_line_raw(cr, s, police, taille, x, y, l);
}

/* le cadenas de la barre, dessiné ici (noir sur la barre claire) */
static void cadenas(cairo_t *cr, double x, double y, double t)
{
	cairo_save(cr);
	cairo_set_line_width(cr, t / 8);
	cairo_new_path(cr);
	cairo_arc(cr, x + t / 2, y + t * 0.42, t * 0.24, 3.14159, 0);
	cairo_stroke(cr);
	cairo_rectangle(cr, x + t * 0.14, y + t * 0.42, t * 0.72, t * 0.52);
	cairo_fill(cr);
	cairo_restore(cr);
}

/* une croix (fermer, annuler) */
static void croix(cairo_t *cr, double cx, double cy, double t)
{
	cairo_save(cr);
	cairo_set_line_width(cr, 1.8);
	cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND);
	cairo_new_path(cr);
	cairo_move_to(cr, cx - t / 2, cy - t / 2);
	cairo_line_to(cr, cx + t / 2, cy + t / 2);
	cairo_move_to(cr, cx + t / 2, cy - t / 2);
	cairo_line_to(cr, cx - t / 2, cy + t / 2);
	cairo_stroke(cr);
	cairo_restore(cr);
}

double nav_barre_h(void) { return BARRE_H; }

/* Tablette (600 points et plus) : barre en haut, sous une bande d'onglets.
 * Téléphone : en bas, sauf si le réglage dit « en haut ». */
bool nav_barre_en_haut(void)
{
	return nav.r.barre == NAV_BARRE_HAUT || (nav.r.barre == NAV_BARRE_AUTO && zc_forme() != ZC_TELEPHONE);
}

bool nav_bande_onglets(void)
{
	return nav_barre_en_haut() && zc_forme() != ZC_TELEPHONE;
}

/* la hauteur de ce qui est en haut de la page web */
static double haut_h(void)
{
	return nav_barre_en_haut() ? BARRE_H + (nav_bande_onglets() ? BANDE_H : 0) : 0;
}

static double hauteur_pied(int page)
{
	switch (page) {
	case P_PAGE:
		return nav.menu || nav_barre_en_haut() ? 0 : BARRE_H;
	case P_ONGLETS:
	case P_PRIVES:
		return nav.menu ? 0 : ZC_RANGEE_H + 8;
	default:
		return 0;
	}
}

void nav_zone_web(double *x, double *y, double *l, double *h)
{
	*x = 0;
	*y = haut_h();
	*l = zmc.width;
	*h = zmc.height - hauteur_pied(P_PAGE) - *y;
}

/* ---------------- la barre d'adresse ---------------- */

/* La barre se dessine dans le pied (téléphone, en bas) ou en haut de la
 * page (tablette, ou réglage « en haut ») : ses zones de toucher sont
 * décalées de barre_y (0 dans le pied). */
static double barre_y;

static void hit(double x, double y, double l, double h, int action, int arg)
{
	zmc_add_hit(x, y + barre_y, l, h, action, arg);
}

/* un chevron (précédent, suivant), noir sur la barre */
static void chevron(cairo_t *cr, double cx, double cy, int sens, bool actif)
{
	cairo_save(cr);
	rgb(cr, actif ? 0x000000 : 0xb0b0b0);
	cairo_set_line_width(cr, 2);
	cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND);
	cairo_set_line_join(cr, CAIRO_LINE_JOIN_ROUND);
	cairo_new_path(cr);
	cairo_move_to(cr, cx + 4 * sens, cy - 8);
	cairo_line_to(cr, cx - 4 * sens, cy);
	cairo_line_to(cr, cx + 4 * sens, cy + 8);
	cairo_stroke(cr);
	cairo_restore(cr);
}

static void barre_normale(cairo_t *cr, const struct nav_onglet *t, bool boutons, bool compteur)
{
	double l = zmc.width, droite = l - 8, gauche = 10;
	/* tablette : précédent, suivant, recharger à gauche du champ */
	if (boutons) {
		bool av = t && t->vue && vueweb_peut_reculer(t->vue), ap = t && t->vue && vueweb_peut_avancer(t->vue);
		chevron(cr, 4 + BOUTON_L / 2, BARRE_H / 2, 1, av);
		hit(4, 0, BOUTON_L, BARRE_H, A_PRECEDENT, 0);
		chevron(cr, 4 + BOUTON_L * 1.5, BARRE_H / 2, -1, ap);
		hit(4 + BOUTON_L, 0, BOUTON_L, BARRE_H, A_SUIVANT, 0);
		rgb(cr, t && t->vue ? 0x000000 : 0xb0b0b0);
		zc_picto(cr, "actualiser", 4 + BOUTON_L * 2.5 - 10, BARRE_H / 2 - 10, 20);
		hit(4 + 2 * BOUTON_L, 0, BOUTON_L, BARRE_H, A_RECHARGER, 0);
		gauche = 4 + 3 * BOUTON_L + 6;
	}
	/* « … » */
	rgb(cr, 0x000000);
	for (int i = -1; i <= 1; i++) {
		cairo_new_path(cr);
		cairo_arc(cr, droite - BOUTON_L / 2 + i * 6, BARRE_H / 2, 1.8, 0, 6.2832);
		cairo_fill(cr);
	}
	hit(droite - BOUTON_L, 0, BOUTON_L, BARRE_H, A_BARRE_PLUS, 0);
	droite -= BOUTON_L;
	/* le compteur d'onglets dans un carré (pas avec la bande d'onglets) */
	if (compteur) {
	char n[8];
	int compte = nav.o.n ? nav_onglets_compte(&nav.o, t && t->prive) : 0;
	snprintf(n, sizeof(n), compte > 99 ? ":)" : "%d", compte);
	double c = 24, cx = droite - BOUTON_L / 2;
	cairo_set_line_width(cr, 1.5);
	rgb(cr, 0x333333);
	cairo_rectangle(cr, cx - c / 2, (BARRE_H - c) / 2, c, c);
	cairo_stroke(cr);
	zmc_text_centred(cr, n, FONT_SEMIBOLD, 12, cx, (BARRE_H - c) / 2 + 4);
	hit(droite - BOUTON_L, 0, BOUTON_L, BARRE_H, A_BARRE_ONGLETS, 0);
	droite -= BOUTON_L;
	}
	droite -= 4;
	/* le champ : cadenas et hôte */
	double x = gauche, y = (BARRE_H - CHAMP_H) / 2, lc = droite - x;
	rect(cr, 0xffffff, x, y, lc, CHAMP_H);
	cairo_set_line_width(cr, 1.5);
	rgb(cr, 0x888888);
	cairo_rectangle(cr, x, y, lc, CHAMP_H);
	cairo_stroke(cr);
	double tx = x + 8;
	char hote[NAV_ADRESSE_MAX];
	const char *adresse = t && t->vue ? vueweb_adresse(t->vue) : t ? t->adresse : "";
	if (adresse[0]) {
		enum vueweb_surete s = t->vue ? vueweb_surete(t->vue) : (nav_adresse_chiffree(adresse) ? VW_CHIFFRE : VW_SANS_CHIFFRE);
		if (s == VW_CHIFFRE) {
			rgb(cr, 0x000000);
			cadenas(cr, tx, y + 10, 12);
			tx += 17;
		} else if (s == VW_MELANGE || s == VW_CERTIFICAT_REFUSE) {
			rgb(cr, 0xe51400);
			cadenas(cr, tx, y + 10, 12);
			tx += 17;
		}
		nav_hote(adresse, hote, sizeof(hote));
		brut(cr, 0x000000, hote, FONT_REGULAR, 15, tx, y + 7, x + lc - tx - 6);
	} else {
		rgb(cr, 0x767676);
		zmc_text_line(cr, t && t->prive ? "search or address, privately" : "search or address",
			      FONT_REGULAR, 15, tx, y + 7, x + lc - tx - 6);
	}
	hit(x, 0, lc, BARRE_H, A_BARRE_ADRESSE, 0);
	/* l'avancement : un trait d'accent en haut de la barre */
	if (t && t->vue && vueweb_avancement(t->vue) < 1) {
		zmc_accent(cr);
		cairo_rectangle(cr, 0, 0, l * vueweb_avancement(t->vue), 3);
		cairo_fill(cr);
	}
}

/* le champ où l'on tape : le texte, le curseur ; toute la sélection en accent */
static void champ_saisie(cairo_t *cr, const char *texte, bool choisi, double x, double l)
{
	double y = (BARRE_H - CHAMP_H) / 2;
	rect(cr, 0xffffff, x, y, l, CHAMP_H);
	cairo_set_line_width(cr, 2);
	zmc_accent(cr);
	cairo_rectangle(cr, x, y, l, CHAMP_H);
	cairo_stroke(cr);
	double tl = zmc_text_width_raw(texte, FONT_REGULAR, 15), dispo = l - 16;
	cairo_save(cr);
	cairo_rectangle(cr, x + 2, y, l - 4, CHAMP_H);
	cairo_clip(cr);
	double tx = x + 8 - (tl > dispo ? tl - dispo : 0);	/* la fin reste visible */
	if (choisi && texte[0]) {
		zmc_accent(cr);
		cairo_rectangle(cr, tx - 1, y + 6, tl + 2, CHAMP_H - 12);
		cairo_fill(cr);
		rgb(cr, 0xffffff);
	} else {
		rgb(cr, 0x000000);
	}
	zmc_text_raw(cr, texte, FONT_REGULAR, 15, tx, y + 7, 0);
	if (!choisi)
		rect(cr, 0x000000, tx + tl + 1, y + 7, 1.5, CHAMP_H - 14);
	cairo_restore(cr);
}

static void barre_saisie(cairo_t *cr)
{
	double l = zmc.width;
	champ_saisie(cr, nav.texte, nav.tout_choisi, 10, l - 10 - BOUTON_L - 8);
	hit(10, 0, l - 10 - BOUTON_L - 8, BARRE_H, A_BARRE_EFFACER, 0);
	rgb(cr, 0x000000);
	croix(cr, l - 8 - BOUTON_L / 2, BARRE_H / 2, 12);
	hit(l - 8 - BOUTON_L, 0, BOUTON_L + 8, BARRE_H, A_BARRE_ANNULER, 0);
}

static void barre_recherche(cairo_t *cr)
{
	double l = zmc.width, droite = l - 8;
	rgb(cr, 0x000000);
	croix(cr, droite - BOUTON_L / 2, BARRE_H / 2, 12);
	hit(droite - BOUTON_L, 0, BOUTON_L + 8, BARRE_H, A_CHERCHE_FIN, 0);
	droite -= BOUTON_L;
	zc_picto(cr, "suivant", droite - BOUTON_L / 2 - 10, BARRE_H / 2 - 10, 20);
	hit(droite - BOUTON_L, 0, BOUTON_L, BARRE_H, A_CHERCHE_SUIVANT, 0);
	droite -= BOUTON_L;
	zc_picto(cr, "precedent", droite - BOUTON_L / 2 - 10, BARRE_H / 2 - 10, 20);
	hit(droite - BOUTON_L, 0, BOUTON_L, BARRE_H, A_CHERCHE_PRECEDENT, 0);
	droite -= BOUTON_L;
	char n[24] = "";
	if (nav.mots[0] && nav.trouves >= 0)
		snprintf(n, sizeof(n), "%d", nav.trouves);
	double ln = zmc_text_width_raw(n, FONT_REGULAR, 13);
	rgb(cr, 0x555555);
	zmc_text_raw(cr, n, FONT_REGULAR, 13, droite - ln - 4, BARRE_H / 2 - 9, 0);
	droite -= ln + 10;
	champ_saisie(cr, nav.mots, false, 10, droite - 10);
}

/* la barre entière, son haut en 0 (le décalage est fait par l'appelant) */
static void barre(cairo_t *cr, bool tablette)
{
	rect(cr, 0xf0f0f0, 0, 0, zmc.width, BARRE_H);
	rect(cr, 0xcccccc, 0, nav_barre_en_haut() ? BARRE_H - 1 : 0, zmc.width, 1);
	if (nav.saisie)
		barre_saisie(cr);
	else if (nav.recherche)
		barre_recherche(cr);
	else
		barre_normale(cr, nav_courant(), tablette, !tablette);
}

/* la bande d'onglets de la tablette : les onglets de la sorte du courant,
 * le courant clair comme la barre, les autres sombres ; « + » au bout */
static void bande(cairo_t *cr)
{
	const struct nav_onglet *c = nav_courant();
	bool prive = c && c->prive;
	int n = nav_onglets_compte(&nav.o, prive);
	double plus = 48, dispo = zmc.width - plus, lo = n ? dispo / n : dispo;
	if (lo > BANDE_ONGLET_L)
		lo = BANDE_ONGLET_L;
	if (lo < 120)
		lo = 120;
	int vus = (int)(dispo / lo), premier = 0;
	if (vus < 1)
		vus = 1;
	/* le courant reste visible : la bande commence assez loin */
	for (int k = 0; k < n; k++)
		if (nav_onglet_de_sorte(&nav.o, prive, k) == nav.o.courant && k >= vus)
			premier = k - vus + 1;
	rect(cr, 0x000000, 0, 0, zmc.width, BANDE_H);
	for (int k = premier; k < n && k < premier + vus; k++) {
		int i = nav_onglet_de_sorte(&nav.o, prive, k);
		const struct nav_onglet *t = &nav.o.t[i];
		bool courant = i == nav.o.courant;
		double x = (k - premier) * lo;
		rect(cr, courant ? 0xf0f0f0 : 0x2b2b2b, x + 1, 4, lo - 2, BANDE_H - 4);
		char hote[NAV_ADRESSE_MAX];
		nav_hote(t->adresse, hote, sizeof(hote));
		const char *titre = t->titre[0] ? t->titre : hote;
		uint32_t encre = courant ? 0x000000 : 0xffffff;
		double tx = x + 10;
		if (t->prive) {
			rgb(cr, encre);
			cadenas(cr, tx, 15, 11);
			tx += 16;
		}
		if (titre[0])
			brut(cr, encre, titre, FONT_REGULAR, 13, tx, 12, x + lo - 34 - tx);
		else {
			rgb(cr, encre);
			zmc_text_line(cr, "new tab", FONT_REGULAR, 13, tx, 12, x + lo - 34 - tx);
		}
		zmc_add_hit(x, 0, lo - 32, BANDE_H, A_ONGLET_MONTRER, t->id);
		rgb(cr, encre);
		croix(cr, x + lo - 16, BANDE_H / 2 + 2, 8);
		zmc_add_hit(x + lo - 32, 0, 32, BANDE_H, A_ONGLET_FERMER, t->id);
	}
	/* « + » : un onglet de la même sorte */
	double px = (n < vus ? n : vus) * lo;
	rgb(cr, 0xffffff);
	zc_picto(cr, "ajouter", px + plus / 2 - 10, BANDE_H / 2 - 8, 20);
	zmc_add_hit(px, 0, plus, BANDE_H, prive ? A_ONGLET_PRIVE : A_ONGLET_NOUVEAU, 0);
}

/* ---------------- la page web ---------------- */

/* la page d'un onglet neuf : à nous, dessinée ici, rien n'est chargé */
static void accueil(cairo_t *cr, const struct nav_onglet *t, double y0, double h)
{
	double m = ZMC_MARGIN, y = y0 + 28, l = zmc.width - 2 * m;
	if (zc_forme() != ZC_TELEPHONE) {
		m = (zmc.width - 560) / 2;	/* une colonne lisible au milieu */
		l = 560;
	}
	rect(cr, 0x000000, 0, y0, zmc.width, h);
	rgb(cr, 0xffffff);
	y += zmc_text(cr, t && t->prive ? "private tab" : "new tab", FONT_LIGHT, 34, m, y, l) + 10;
	rgb(cr, 0x9a9a9a);
	y += zmc_text(cr, t && t->prive
		? "Nothing from a private tab is kept: no history, no cookies once the last private tab is closed."
		: nav_barre_en_haut() ? "Type an address, or words to search, in the bar above."
		: "Type an address, or words to search, in the bar below.",
		FONT_REGULAR, 15, m, y, l) + 22;
	if (t && t->prive)
		return;
	struct nav_ligne f[6];
	int n = nav_stock_favoris(f, 6);
	if (!n)
		return;
	rgb(cr, 0x9a9a9a);
	y += zmc_text(cr, "FAVORITES", FONT_SEMIBOLD, 12, m, y, l) + 8;
	for (int i = 0; i < n && y + 52 < y0 + h; i++) {
		char hote[256];
		nav_hote(f[i].adresse, hote, sizeof(hote));
		brut(cr, 0xffffff, f[i].titre[0] ? f[i].titre : hote, FONT_SEMILIGHT, 19, m, y, l);
		brut(cr, 0x9a9a9a, hote, FONT_REGULAR, 13, m, y + 25, l);
		zmc_add_hit(m - 8, y - 4, l + 16, 52, A_FAVORI_ACCUEIL, i);
		y += 56;
	}
}

/* les suggestions collées à la barre (au-dessus en bas, dessous en haut),
 * la page voilée derrière, entre `haut` et `bas` */
static void suggestions(cairo_t *cr, double haut, double bas, bool sous_la_barre)
{
	cairo_set_source_rgba(cr, 0, 0, 0, 0.6);
	cairo_rectangle(cr, 0, haut, zmc.width, bas - haut);
	cairo_fill(cr);
	zmc_add_hit(0, haut, zmc.width, bas - haut, A_BARRE_ANNULER, 0);	/* toucher la page : on renonce */
	int n = nav.n_sugg + (nav.texte[0] ? 1 : 0);
	double h = n * SUGG_H, y = sous_la_barre ? haut : bas - h, m = ZMC_MARGIN, l = zmc.width - 2 * m;
	if (!n)
		return;
	rect(cr, 0x1f1f1f, 0, y, zmc.width, h);
	if (nav.texte[0]) {
		/* la première ligne : aller à l'adresse, ou chercher les mots */
		char ligne[NAV_ADRESSE_MAX + 64], hote[NAV_ADRESSE_MAX];
		if (nav_est_adresse(nav.texte)) {
			char a[NAV_ADRESSE_MAX];
			nav_adresse_de_saisie(nav.texte, nav.r.moteur, a, sizeof(a));
			nav_hote(a, hote, sizeof(hote));
			snprintf(ligne, sizeof(ligne), ZT_("go to %s"), hote);
		} else {
			snprintf(ligne, sizeof(ligne), ZT_("search %s"), nav_moteurs[nav.r.moteur].nom);
		}
		rgb(cr, 0xffffff);
		zc_picto(cr, nav_est_adresse(nav.texte) ? "suivant" : "chercher", m, y + 16, 22);
		brut(cr, 0xffffff, nav.texte, FONT_SEMILIGHT, 18, m + 34, y + 7, l - 34);
		brut(cr, 0x9a9a9a, ligne, FONT_REGULAR, 12, m + 34, y + 32, l - 34);
		zmc_add_hit(0, y, zmc.width, SUGG_H, A_SUGGESTION, -1);
		y += SUGG_H;
	}
	for (int i = 0; i < nav.n_sugg; i++, y += SUGG_H) {
		char hote[NAV_ADRESSE_MAX];
		nav_hote(nav.sugg[i].adresse, hote, sizeof(hote));
		rgb(cr, 0xffffff);
		zc_picto(cr, nav.sugg[i].favori ? "favori-plein" : "actualiser", m, y + 16, 22);
		brut(cr, 0xffffff, nav.sugg[i].titre[0] ? nav.sugg[i].titre : hote, FONT_SEMILIGHT, 18, m + 34, y + 7, l - 34);
		brut(cr, 0x9a9a9a, hote, FONT_REGULAR, 12, m + 34, y + 32, l - 34);
		zmc_add_hit(0, y, zmc.width, SUGG_H, A_SUGGESTION, i);
	}
}

/* une page qui n'a pas pu s'afficher : notre page d'erreur, avec
 * « réessayer » (suite de 21 h 05, point 5 : jamais une barre qui tourne
 * sans fin) */
static void page_erreur(cairo_t *cr, const struct nav_onglet *t, double y0, double h)
{
	double m = ZMC_MARGIN, y = y0 + 28, l = zmc.width - 2 * m;
	if (zc_forme() != ZC_TELEPHONE) {
		m = (zmc.width - 560) / 2;
		l = 560;
	}
	enum vueweb_erreur e = vueweb_erreur(t->vue);
	static const char *const titres[] = {
		[VW_ERREUR_DELAI] = "This page didn't answer",
		[VW_ERREUR_RESEAU] = "This page can't be reached",
		[VW_ERREUR_CERTIFICAT] = "This site isn't safe",
		[VW_ERREUR_PROCESSUS] = "This page stopped",
	};
	static const char *const details[] = {
		[VW_ERREUR_DELAI] = "Nothing came back in 20 seconds. The network may be slow or down.",
		[VW_ERREUR_RESEAU] = "Check that Wi-Fi or mobile data is on, then try again.",
		[VW_ERREUR_CERTIFICAT] = "Its certificate was refused: the page is not shown, to keep what you type safe.",
		[VW_ERREUR_PROCESSUS] = "It used too much, or ran into a fault. Reloading starts it again.",
	};
	char hote[NAV_ADRESSE_MAX];
	rect(cr, 0x000000, 0, y0, zmc.width, h);
	rgb(cr, 0xffffff);
	y += zmc_text(cr, titres[e], FONT_LIGHT, 30, m, y, l) + 8;
	nav_hote(t->adresse, hote, sizeof(hote));
	brut(cr, 0x9a9a9a, hote, FONT_REGULAR, 15, m, y, l);
	y += 30;
	rgb(cr, 0x9a9a9a);
	y += zmc_text(cr, details[e], FONT_REGULAR, 15, m, y, l) + 24;
	if (e != VW_ERREUR_CERTIFICAT)
		zmc_button(cr, m, y, 180, "try again", A_RECHARGER, 0);
}

double nav_page_web(cairo_t *cr)
{
	double x, y, l, h;
	struct nav_onglet *t = nav_courant();
	nav_zone_web(&x, &y, &l, &h);
	if (!t || !t->adresse[0] || !t->vue) {
		accueil(cr, t, y, h);
	} else if (vueweb_erreur(t->vue) != VW_ERREUR_AUCUNE) {
		vueweb_placer(t->vue, x, y, l, h);
		page_erreur(cr, t, y, h);
	} else {
		vueweb_placer(t->vue, x, y, l, h);
		if (!vueweb_dessiner(t->vue, cr))
			rect(cr, 0xffffff, x, y, l, h);	/* sous l'image du GPU */
	}
	if (nav_barre_en_haut()) {
		double yb = 0;
		if (nav_bande_onglets()) {
			bande(cr);
			yb = BANDE_H;
		}
		cairo_save(cr);
		cairo_translate(cr, 0, yb);
		barre_y = yb;
		barre(cr, nav_bande_onglets());
		barre_y = 0;
		cairo_restore(cr);
	}
	if (nav.saisie)
		suggestions(cr, y, y + h, nav_barre_en_haut());
	return zmc.height;	/* la page ne défile pas : le moteur défile lui-même */
}

/* ---------------- les onglets ---------------- */

void nav_vignettes_oublier(void)
{
	for (int i = 0; i < nav.o.n; i++)
		if (nav.o.t[i].vignette) {
			cairo_surface_destroy(nav.o.t[i].vignette);
			nav.o.t[i].vignette = NULL;
		}
}

static void vignette(cairo_t *cr, struct nav_onglet *t, double x, double y, double l, double h)
{
	int px = (int)(l * (zmc.scale > 0 ? zmc.scale : 1)), py = (int)(h * (zmc.scale > 0 ? zmc.scale : 1));
	cairo_surface_t *s = t->vignette;
	/* une autre taille : refaite si la vue vit, sinon l'ancienne est agrandie */
	if (s && t->vue && (cairo_image_surface_get_width(s) != px || cairo_image_surface_get_height(s) != py)) {
		cairo_surface_destroy(s);
		s = t->vignette = NULL;
	}
	if (!s && t->vue && !t->prive)
		s = t->vignette = vueweb_vignette(t->vue, px, py);
	if (!s && t->vue && t->prive)
		s = vueweb_vignette(t->vue, px, py);	/* privé : jamais gardée */
	if (s) {
		cairo_save(cr);
		cairo_rectangle(cr, x, y, l, h);
		cairo_clip(cr);
		cairo_translate(cr, x, y);
		cairo_scale(cr, l / cairo_image_surface_get_width(s), l / cairo_image_surface_get_width(s));
		cairo_set_source_surface(cr, s, 0, 0);
		cairo_paint(cr);
		cairo_restore(cr);
		if (s != t->vignette)
			cairo_surface_destroy(s);
		return;
	}
	/* rien à montrer : un onglet neuf, ou déchargé sans image */
	rect(cr, 0x2b2b2b, x, y, l, h);
	rgb(cr, 0x9a9a9a);
	zc_picto(cr, t->prive ? "verrou" : "onglets", x + l / 2 - 16, y + h / 2 - 16, 32);
}

double nav_page_onglets(cairo_t *cr, bool prives)
{
	double y = zmc_pivot_next(cr, prives ? "private" : "tabs", prives ? "tabs" : "private", ZMC_ACT_PIVOT,
				  prives ? P_ONGLETS : P_PRIVES);
	double m = ZMC_MARGIN, l = zmc.width - 2 * m;
	int n = nav_onglets_compte(&nav.o, prives);
	if (n == 0) {
		rgb(cr, 0x9a9a9a);
		y += zmc_text(cr, prives
			? "Private tabs leave nothing behind: no history, no cookies once the last one is closed."
			: "No tabs open.", FONT_REGULAR, 16, m, y + 8, l) + 24;
		return y;
	}
	int col = zc_colonnes_de(l + ONGLET_ECART, ONGLET_MODULE + ONGLET_ECART);
	if (col < 2)
		col = 2;
	double cl = (l - (col - 1) * ONGLET_ECART) / col, vh = cl * 1.15;
	y += 6;
	for (int k = 0; k < n; k++) {
		int i = nav_onglet_de_sorte(&nav.o, prives, k);
		struct nav_onglet *t = &nav.o.t[i];
		double x = m + (k % col) * (cl + ONGLET_ECART), yy = y + (k / col) * (vh + ONGLET_TITRE_H + ONGLET_ECART);
		rect(cr, 0x1f1f1f, x, yy, cl, vh + ONGLET_TITRE_H);
		vignette(cr, t, x, yy, cl, vh);
		char hote[NAV_ADRESSE_MAX];
		nav_hote(t->adresse, hote, sizeof(hote));
		const char *titre = t->titre[0] ? t->titre : hote;
		if (titre[0])
			brut(cr, 0xffffff, titre, FONT_REGULAR, 13, x + 6, yy + vh + 4, cl - 12);
		else {
			rgb(cr, 0xffffff);
			zmc_text_line(cr, "new tab", FONT_REGULAR, 13, x + 6, yy + vh + 4, cl - 12);
		}
		if (i == nav.o.courant) {
			cairo_set_line_width(cr, 3);
			zmc_accent(cr);
			cairo_rectangle(cr, x + 1.5, yy + 1.5, cl - 3, vh + ONGLET_TITRE_H - 3);
			cairo_stroke(cr);
		}
		zmc_add_hit(x, yy, cl, vh + ONGLET_TITRE_H, A_ONGLET_MONTRER, t->id);
		/* la croix, dans un carré sombre en haut à droite */
		rect(cr, 0x000000, x + cl - 28, yy, 28, 28);
		rgb(cr, 0xffffff);
		croix(cr, x + cl - 14, yy + 14, 10);
		zmc_add_hit(x + cl - 40, yy, 40, 40, A_ONGLET_FERMER, t->id);
	}
	int rangs = (n + col - 1) / col;
	return y + rangs * (vh + ONGLET_TITRE_H + ONGLET_ECART) + 8;
}

/* ---------------- favoris, historique, téléchargements ---------------- */

/* les téléchargements : le nom du fichier, son état et sa taille ; un toucher
 * ouvre un fichier fini dans l'appli qui convient */
static double page_telechargements(cairo_t *cr, double y)
{
	double m = ZMC_MARGIN, l = zmc.width - 2 * m;
	if (nav.telech_change)
		nav_telechargements_relire();
	if (nav.n_telech == 0) {
		rgb(cr, 0x9a9a9a);
		return y + zmc_text(cr, "No downloads yet.", FONT_REGULAR, 16, m, y + 8, l) + 24;
	}
	static const char *const etats[] = { "downloading", "done", "failed", "cancelled" };
	for (int i = 0; i < nav.n_telech; i++, y += LIGNE_H) {
		const struct nav_telech *e = &nav.telech[i];
		const char *nom = strrchr(e->chemin, '/');
		char taille[32], recu[32], detail[160];
		brut(cr, 0xffffff, nom ? nom + 1 : e->chemin, FONT_SEMILIGHT, 20, m, y, l);
		zc_taille_lisible(recu, sizeof(recu), e->recu);
		zc_taille_lisible(taille, sizeof(taille), e->total);
		int k = e->etat >= 0 && e->etat <= 3 ? e->etat : 2;
		if (e->etat == 0 && e->total > 0)
			snprintf(detail, sizeof(detail), "%s · %s / %s", ZT_(etats[k]), recu, taille);
		else
			snprintf(detail, sizeof(detail), "%s · %s", ZT_(etats[k]), recu);
		brut(cr, e->etat == 2 ? 0xe51400 : 0x9a9a9a, detail, FONT_REGULAR, 13, m, y + 28, l);
		if (e->etat == 0 && e->total > 0) {
			rect(cr, 0x333333, m, y + 50, l, 3);
			zmc_accent(cr);
			cairo_rectangle(cr, m, y + 50, l * (double)e->recu / (double)e->total, 3);
			cairo_fill(cr);
		}
		zmc_add_hit(0, y - 4, zmc.width, LIGNE_H, A_TELECH_TOUCHE, i);
	}
	return y + 16;
}

double nav_page_liste(cairo_t *cr, int page)
{
	const char *titre = page == P_FAVORIS ? "favorites" : page == P_HISTORIQUE ? "history" : "downloads";
	double y = zmc_header(cr, titre), m = ZMC_MARGIN, l = zmc.width - 2 * m;
	if (page == P_TELECH)
		return page_telechargements(cr, y);
	if (nav.n_liste == 0) {
		rgb(cr, 0x9a9a9a);
		return y + zmc_text(cr, page == P_FAVORIS ? "No favorites yet. Add one from the … menu of a page."
				   : page == P_HISTORIQUE ? "No history." : "No downloads yet.",
				   FONT_REGULAR, 16, m, y + 8, l) + 24;
	}
	time_t maintenant = time(NULL);
	for (int i = 0; i < nav.n_liste; i++, y += LIGNE_H) {
		const struct nav_ligne *e = &nav.liste[i];
		char hote[512], detail[640], quand[64];
		nav_hote(e->adresse, hote, sizeof(hote));
		brut(cr, 0xffffff, e->titre[0] ? e->titre : hote, FONT_SEMILIGHT, 20, m, y, l);
		if (page == P_HISTORIQUE) {
			zc_date_relative(quand, sizeof(quand), (time_t)e->quand, maintenant);
			snprintf(detail, sizeof(detail), "%s · %s", hote, quand);
		} else {
			snprintf(detail, sizeof(detail), "%s", hote);
		}
		brut(cr, 0x9a9a9a, detail, FONT_REGULAR, 13, m, y + 28, l);
		zmc_add_hit(0, y - 4, zmc.width, LIGNE_H, A_LIGNE_OUVRIR, i);
	}
	return y + 16;
}

/* ---------------- le pied fixe ---------------- */

double nav_pied(cairo_t *cr, int page)
{
	double h = hauteur_pied(page);
	if (!cr || h == 0)
		return h;
	if (page == P_PAGE) {
		barre_y = 0;
		barre(cr, false);
		return h;
	}
	bool prives = page == P_PRIVES;
	struct zc_cercle c[] = {
		{ .picto = "ajouter", .etiquette = "new", .action = prives ? A_ONGLET_PRIVE : A_ONGLET_NOUVEAU },
		{ .picto = prives ? "onglets" : "verrou", .etiquette = prives ? "ordinary" : "privately",
		  .action = prives ? A_ONGLET_NOUVEAU : A_ONGLET_PRIVE },
		{ .picto = "supprimer", .etiquette = "close all", .action = A_ONGLETS_TOUS,
		  .eteint = nav_onglets_compte(&nav.o, prives) == 0 },
		{ .picto = "plus", .action = A_ONGLETS_PLUS },
	};
	zc_cercles(cr, c, 4, zmc.width - ZMC_MARGIN, 4);
	return h;
}

/* ---------------- les menus « … » ---------------- */

static const char *const lignes_page[] = {
	"new tab", "new private tab", "favorites", "history", "downloads", "find in page", "desktop version", "settings",
};
static const char *const lignes_page_bureau[] = {
	"new tab", "new private tab", "favorites", "history", "downloads", "find in page", "mobile version", "settings",
};
static const char *const lignes_onglets[] = { "favorites", "history", "downloads", "settings" };
static const char *const lignes_effacer[] = { "clear history", "clear cookies and site data", "clear everything" };
static const char *const lignes_ligne[] = { "open in a new tab", "remove" };

void nav_menu_dessiner(cairo_t *cr, int page)
{
	(void)page;
	struct nav_onglet *t = nav_courant();
	const char *adresse = t && t->vue ? vueweb_adresse(t->vue) : "";
	bool favori = adresse[0] && !(t && t->prive) && nav_stock_est_favori(adresse);
	struct zc_cercle c[] = {
		{ .picto = "onglets", .etiquette = "tabs", .action = A_MENU_CERCLE, .arg = 0 },
		{ .picto = favori ? "favori-plein" : "favori", .etiquette = "favorite", .action = A_MENU_CERCLE, .arg = 1,
		  .eteint = !adresse[0] || (t && t->prive) },
		/* partager : la pièce commune de partage n'existe pas encore (étude, 3.3) */
		{ .picto = "partager", .etiquette = "share", .action = A_MENU_CERCLE, .arg = 2, .eteint = true },
		{ .picto = "actualiser", .etiquette = "reload", .action = A_MENU_CERCLE, .arg = 3, .eteint = !adresse[0] },
	};
	struct zc_menu m = { .action_ligne = A_MENU_LIGNE, .action_fermer = A_MENU_FERMER };
	switch (nav.menu) {
	case M_PAGE:
		m.cercles = c;
		m.n_cercles = 4;
		m.lignes = nav.ordinateur ? lignes_page_bureau : lignes_page;
		m.n_lignes = 8;
		break;
	case M_ONGLETS:
		m.lignes = lignes_onglets;
		m.n_lignes = 4;
		break;
	case M_EFFACER:
		m.lignes = lignes_effacer;
		m.n_lignes = 3;
		break;
	case M_LIGNE:
		m.lignes = lignes_ligne;
		m.n_lignes = 2;
		break;
	default:
		return;
	}
	zc_menu(cr, &m);
}

// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/musique : le lecteur (« en cours »), page entière au téléphone
 * ou volet de droite sur un grand écran, la file d'attente, le mini-lecteur et
 * la barre basse (dans le pied fixe du cœur, correctif 0302).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 * Maquettes B23 « lecteur » et « file d'attente » (gen6.py : mus_lect,
 * mus_file, .mcover, .prog, .ptime, .mctl, .mini-lect, .bbar ; téléphone
 * dessiné à 228 de large, donc ×1,58 pour 360 points). Grand écran : étude
 * Musique § 3.15 (deux volets : la bibliothèque à gauche, le lecteur à droite).
 *
 * Modèle lu en entier : ztzroovmusic.c de l'amont (Zerone-Laboratories/ztOS,
 * 39d6a59). Repris en idée : la page dessinée une fois, et ce qui bouge en
 * lisant (la barre, les temps) posé au GPU par-dessus, une image par seconde,
 * seulement en lecture et le lecteur à l'écran ; le déplacement dans le
 * morceau par le doigt brut, l'ordre envoyé à la levée. À nous : l'appui long
 * (avance et recul rapides), le pied fixe, le volet fixe au GPU, la file en base.
 */
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/timerfd.h>
#include <unistd.h>

#include "musique.h"

#define GRIS		0x8A8A8A
#define BARRE_H		70.0	/* .bbar : 44 × 1,58 */
#define MINI_H		70.0	/* .mini-lect : 44 × 1,58 */
#define MINI_FOND	0x262626
#define BARRE_FOND	0x1A1A1A
#define PROG_H		5.0	/* .prog : 3 × 1,58 */
#define TEMPS_H		20.0
#define VOLET_ETROIT	340.0	/* en dessous : les cinq cercles sur deux rangées */
#define VOLET_FOND	0x0E0E0E

/* Où sont les choses d'un lecteur dessiné, posées par son dessin : en points
 * de page pour la page entière, en points de fenêtre pour le volet (fixe). */
#define BOUTONS_MAX 8
struct bouton { double x, y, l, h; int action; };
struct geo {
	double x0, l;				/* le lecteur occupe x0 .. x0 + l */
	double barre_x, barre_y, barre_l, temps_y;
	double ctl_y, prec_x, suiv_x;
	struct bouton b[BOUTONS_MAX];		/* ses boutons (volet) */
	int nb;
	cairo_surface_t *temps;			/* les deux temps, pour la surcouche */
	unsigned rev_temps;
	int64_t seconde, duree;
};
static struct geo geo_page = { .seconde = -1 }, geo_volet = { .seconde = -1 };

/* ---- deux volets ---- */

bool m_page_a_volet(int page)
{
	return page != P_LECTEUR && page != P_FILE;
}

bool m_deux_volets(int page)
{
	struct zc_colonnes c;
	zc_colonnes(&c);
	return c.deux && m_page_a_volet(page) && m_a_un_morceau();
}

double m_largeur_gauche(void)
{
	struct zc_colonnes c;
	zc_colonnes(&c);
	return c.l1;
}

/* ---- le pied : mini-lecteur et barre basse ---- */

static const struct { const char *picto, *nom; int page; } onglets[] = {
	{ "liste", "library", P_ALBUMS },
	{ "file", "playing", P_LECTEUR },
	{ "chercher", "search", P_RECHERCHE },
	{ "reglages", "settings", P_REGLAGES },
};

static int onglet_de(int page)
{
	if (page <= P_LISTES || page == P_ALBUM || page == P_ARTISTE || page == P_LISTE || page == P_NOUVELLE_LISTE)
		return 0;
	if (page == P_LECTEUR || page == P_FILE)
		return 1;
	return page == P_RECHERCHE ? 2 : 3;
}

static bool avec_mini(int page)
{
	/* en deux volets, le lecteur est déjà à droite : pas de mini-lecteur */
	return m_a_un_morceau() && page != P_LECTEUR && page != P_FILE && !m_deux_volets(page);
}

static void mini(cairo_t *cr, double y)
{
	zmc_set_rgb(cr, MINI_FOND);
	cairo_rectangle(cr, 0, y, zmc.width, MINI_H);
	cairo_fill(cr);
	double v = 47, x = ZMC_MARGIN;
	m_pochette(cr, m_lec.pochette, m_lec.album[0] ? m_lec.album : m_lec.titre, x, y + (MINI_H - v) / 2, v);
	x += v + 14;
	double l = zmc.width - x - 64;
	cairo_set_source_rgb(cr, 1, 1, 1);
	zmc_text_line_raw(cr, m_lec.titre, FONT_SEMILIGHT, 17, x, y + 13, l);
	zmc_set_rgb(cr, GRIS);
	zmc_text_line_raw(cr, m_lec.artiste, FONT_REGULAR, 13, x, y + 38, l);
	cairo_set_source_rgb(cr, 1, 1, 1);
	zc_picto(cr, m_joue() ? "pause" : "lecture", zmc.width - ZMC_MARGIN - 32, y + (MINI_H - 32) / 2, 32);
	/* le bouton d'abord : la première zone posée prend le toucher */
	zmc_add_hit(zmc.width - 68, y, 68, MINI_H, A_MINI_BASCULE, 0);
	zmc_add_hit(0, y, zmc.width - 68, MINI_H, A_MINI, 0);
}

double m_pied(cairo_t *cr, int page)
{
	double h = BARRE_H + (avec_mini(page) ? MINI_H : 0);
	if (!cr)
		return h;	/* demandé souvent, et du fil qui dessine d'avance : la réponse seule */
	double y = 0;
	if (avec_mini(page)) {
		mini(cr, y);
		y += MINI_H;
	}
	zmc_set_rgb(cr, BARRE_FOND);
	cairo_rectangle(cr, 0, y, zmc.width, BARRE_H);
	cairo_fill(cr);
	int actif = onglet_de(page), n = (int)(sizeof(onglets) / sizeof(onglets[0]));
	double pas = zmc.width / n;
	for (int i = 0; i < n; i++) {
		double cx = pas * i + pas / 2;
		if (i == actif)
			cairo_set_source_rgb(cr, 1, 1, 1);
		else
			zmc_set_rgb(cr, 0x888888);
		zc_picto(cr, onglets[i].picto, cx - 13, y + 10, 26);
		zmc_text_centred(cr, onglets[i].nom, FONT_REGULAR, 11, cx, y + 42);
		zmc_add_hit(pas * i, y, pas, BARRE_H, A_BARRE, i);
	}
	return h;
}

/* ---- le lecteur ---- */

static int64_t apercu = -1;	/* le doigt sur la barre : où il est, en ms */

static int64_t position_montree(void)
{
	return apercu >= 0 ? apercu : m_position();
}

static double fraction(void)
{
	if (m_lec.duree <= 0)
		return 0;
	double f = (double)position_montree() / (double)m_lec.duree;
	return f < 0 ? 0 : f > 1 ? 1 : f;
}

/* Les deux temps, l'origine de cr au bord gauche du lecteur. */
static void dessiner_temps(cairo_t *cr, const struct geo *g, double y)
{
	char a[16], b[16];
	zc_duree(a, sizeof(a), position_montree() / 1000);
	zc_duree(b, sizeof(b), m_lec.duree / 1000);
	double x = g->barre_x - g->x0;
	cairo_set_source_rgba(cr, 1, 1, 1, 0.7);
	zmc_text_raw(cr, a, FONT_REGULAR, 13, x, y, 0);
	zmc_text_raw(cr, b, FONT_REGULAR, 13, x + g->barre_l - zmc_text_width_raw(b, FONT_REGULAR, 13), y, 0);
}

static void bouton(struct geo *g, double x, double y, double l, double h, int action)
{
	if (g->nb < BOUTONS_MAX)
		g->b[g->nb++] = (struct bouton){ x, y, l, h, action };
}

/* Un cercle du lecteur : posé comme zone de la page (page entière), ou retenu
 * dans g (volet, collé au GPU : ses touchers passent par .touch). */
static void cercle(cairo_t *cr, struct geo *g, bool volet, struct zc_cercle c, double cx, double cy, double d)
{
	int n = zmc.n_hits;
	zc_cercle(cr, &c, cx, cy, d);
	if (volet) {
		zmc.n_hits = n;
		if (c.action != A_RIEN)
			bouton(g, cx - ZC_CERCLE_TOUCHER / 2, cy - ZC_CERCLE_TOUCHER / 2, ZC_CERCLE_TOUCHER, ZC_CERCLE_TOUCHER, c.action);
	}
}

static void grand_bouton(cairo_t *cr, struct geo *g, bool volet, double cx, double cy)
{
	double d = ZC_GRAND_CERCLE_D;
	cairo_set_source_rgb(cr, 1, 1, 1);
	cairo_new_path(cr);
	cairo_arc(cr, cx, cy, d / 2, 0, 2 * M_PI);
	cairo_fill(cr);
	cairo_set_source_rgb(cr, 0, 0, 0);
	zc_picto(cr, m_joue() ? "pause" : "lecture", cx - 17, cy - 17, 34);
	if (volet)
		bouton(g, cx - d / 2, cy - d / 2, d, d, A_LECT_BASCULE);
	else
		zmc_add_hit(cx - d / 2, cy - d / 2, d, d, A_LECT_BASCULE, 0);
}

/*
 * Le lecteur dans le rectangle x0, 0, l, h. Page entière (volet faux) : ses
 * zones sont celles de la page. Volet : dessiné à part et collé au GPU ; ses
 * boutons sont retenus dans g. La barre de progression : le fond ici, la part
 * jouée et les temps au GPU (m_surcouche_lecteur), sauf dans un rendu.
 */
static double lecteur(cairo_t *cr, struct geo *g, double x0, double l, double h, bool volet)
{
	char petit[300];
	g->x0 = x0;
	g->l = l;
	g->nb = 0;
	double m = ZMC_MARGIN, xd = x0 + l - m;
	if (m_lec.album[0])
		snprintf(petit, sizeof(petit), "%s · %s", ZT_("NOW PLAYING"), m_lec.album);
	else
		snprintf(petit, sizeof(petit), "%s", ZT_("NOW PLAYING"));
	cairo_set_source_rgb(cr, 1, 1, 1);
	zmc_text_line_raw(cr, petit, FONT_SEMIBOLD, 11.5, x0 + m, 14, l - 2 * m - 52);
	if (!volet)
		zmc_add_hit(0, 0, l - 60, 40, ZMC_ACT_BACK, 0);
	cercle(cr, g, volet, (struct zc_cercle){ .picto = "file", .action = A_LECT_FILE }, xd - 18, 22, 36);

	if (!m_a_un_morceau()) {
		cairo_set_source_rgb(cr, 1, 1, 1);
		zmc_text(cr, "Nothing playing", FONT_SEMILIGHT, 30, x0 + m, 80, l - 2 * m);
		zmc_set_rgb(cr, GRIS);
		zmc_text(cr, "Choose an album, an artist or a song in the library.", FONT_REGULAR, 15, x0 + m, 130, l - 2 * m);
		return h;
	}

	/* la pochette : .mcover, marges de 30 (× 1,58), carrée, bornée par la hauteur */
	bool etroit = l < VOLET_ETROIT;
	double y = 50, cote = l - 2 * 47;
	double place = h - (etroit ? 400 : 360);
	if (cote > place)
		cote = place > 100 ? place : 100;
	m_pochette(cr, m_lec.pochette, m_lec.album[0] ? m_lec.album : m_lec.titre, x0 + (l - cote) / 2, y, cote);
	y += cote + 22;

	cairo_set_source_rgb(cr, 1, 1, 1);
	zmc_text_line_raw(cr, m_lec.titre, FONT_SEMILIGHT, etroit ? 24 : 30, x0 + m, y, l - 2 * m);
	y += etroit ? 36 : 44;
	char sous[600];
	if (m_lec.album[0])
		snprintf(sous, sizeof(sous), "%s · %s", m_lec.artiste, m_lec.album);
	else
		snprintf(sous, sizeof(sous), "%s", m_lec.artiste);
	zmc_set_rgb(cr, GRIS);
	zmc_text_line_raw(cr, sous, FONT_REGULAR, 16, x0 + m, y, l - 2 * m);
	y += 34;

	g->barre_x = x0 + m;
	g->barre_l = l - 2 * m;
	g->barre_y = y;
	zmc_set_rgb(cr, 0x333333);
	cairo_rectangle(cr, g->barre_x, y, g->barre_l, PROG_H);
	cairo_fill(cr);
	g->temps_y = y + PROG_H + 5;
	if (m_rendu) {
		zmc_accent(cr);
		cairo_rectangle(cr, g->barre_x, y, g->barre_l * fraction(), PROG_H);
		cairo_fill(cr);
		cairo_save(cr);
		cairo_translate(cr, x0, 0);
		dessiner_temps(cr, g, g->temps_y);
		cairo_restore(cr);
	}
	y = g->temps_y + TEMPS_H + 24;

	/* les commandes : .mctl ; étroit, précédent, lecture, suivant, puis aléatoire, répéter */
	g->ctl_y = y + ZC_GRAND_CERCLE_D / 2;
	struct zc_cercle alea = { .picto = "aleatoire", .action = A_LECT_ALEA, .actif = m_lec.alea };
	struct zc_cercle rep = { .picto = m_lec.repetition == 2 ? "repeter-un" : "repeter", .action = A_LECT_REP,
				 .actif = m_lec.repetition != 0 };
	struct zc_cercle prec = { .picto = "precedent", .action = A_RIEN };	/* le doigt est suivi par .touch */
	struct zc_cercle suiv = { .picto = "suivant", .action = A_RIEN };
	double cx = x0 + l / 2;
	if (etroit) {
		double pas = (l - 2 * m) / 3;
		g->prec_x = cx - pas;
		g->suiv_x = cx + pas;
		cercle(cr, g, volet, prec, g->prec_x, g->ctl_y, ZC_CERCLE_D);
		cercle(cr, g, volet, suiv, g->suiv_x, g->ctl_y, ZC_CERCLE_D);
		grand_bouton(cr, g, volet, cx, g->ctl_y);
		y = g->ctl_y + ZC_GRAND_CERCLE_D / 2 + 18 + ZC_CERCLE_D / 2;
		cercle(cr, g, volet, alea, cx - pas / 2, y, ZC_CERCLE_D);
		cercle(cr, g, volet, rep, cx + pas / 2, y, ZC_CERCLE_D);
		y += ZC_CERCLE_D / 2 + 16;
	} else {
		double pas = (l - 2 * m) / 5;
		g->prec_x = x0 + m + pas * 1.5;
		g->suiv_x = x0 + m + pas * 3.5;
		cercle(cr, g, volet, alea, x0 + m + pas * 0.5, g->ctl_y, ZC_CERCLE_D);
		cercle(cr, g, volet, prec, g->prec_x, g->ctl_y, ZC_CERCLE_D);
		cercle(cr, g, volet, suiv, g->suiv_x, g->ctl_y, ZC_CERCLE_D);
		cercle(cr, g, volet, rep, x0 + m + pas * 4.5, g->ctl_y, ZC_CERCLE_D);
		grand_bouton(cr, g, volet, cx, g->ctl_y);
		y = g->ctl_y + ZC_GRAND_CERCLE_D / 2 + 16;
	}

	if (m_lec.erreur[0]) {
		zmc_set_rgb(cr, 0xE0A040);
		zmc_text_line_raw(cr, m_lec.erreur, FONT_REGULAR, 13, x0 + m, y, l - 2 * m);
		y += 22;
	}
	return y > h ? y : h;
}

double m_page_lecteur(cairo_t *cr)
{
	return lecteur(cr, &geo_page, 0, zmc.width, zmc.height, false);
}

/* ---- le volet de droite ---- */

static cairo_surface_t *surface_volet;
static unsigned revision_volet = 1;
static char signe_volet[3200];

static void volet_rect(double *x, double *l, double *h)
{
	struct zc_colonnes c;
	zc_colonnes(&c);
	*x = c.l1;
	*l = zmc.width - c.l1;	/* tout ce qui reste, fond noir ; le lecteur centré dans sa colonne */
	*h = zmc.height - m_pied(NULL, zmc.page);
}

/* Dans un rendu, le volet est dessiné dans la page (rien n'y est collé au GPU). */
void m_volet_dans_page(cairo_t *cr)
{
	double x, l, h;
	volet_rect(&x, &l, &h);
	zmc_set_rgb(cr, VOLET_FOND);
	cairo_rectangle(cr, x, 0, l, h);
	cairo_fill(cr);
	lecteur(cr, &geo_volet, x, l, h, true);
}

/* Le volet, redessiné seulement quand ce qu'il montre change ; collé au GPU, fixe. */
static void volet_surcouche(void)
{
	double x, l, h;
	char signe[3200];
	volet_rect(&x, &l, &h);
	int s = zmc.scale > 0 ? zmc.scale : 4;
	snprintf(signe, sizeof(signe), "%.0f %.0f %.0f %d %d %lld %d %d %d %d %s|%s|%s|%s|%s", x, l, h, s, m_lec.etat,
		 (long long)m_lec.morceau, m_lec.rang, m_lec.alea, m_lec.repetition, m_lec.n, m_lec.titre, m_lec.artiste,
		 m_lec.album, m_lec.pochette, m_lec.erreur);
	if (!surface_volet || strcmp(signe, signe_volet)) {
		snprintf(signe_volet, sizeof(signe_volet), "%s", signe);
		if (surface_volet)
			cairo_surface_destroy(surface_volet);
		surface_volet = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, (int)ceil(l * s), (int)ceil(h * s));
		zmc_list_lock(true);	/* le texte passe par la mise en page unique du cœur */
		cairo_t *cr = cairo_create(surface_volet);
		cairo_scale(cr, s, s);
		cairo_translate(cr, -x, 0);
		zmc_set_rgb(cr, VOLET_FOND);
		cairo_rectangle(cr, x, 0, l, h);
		cairo_fill(cr);
		lecteur(cr, &geo_volet, x, l, h, true);
		cairo_destroy(cr);
		zmc_list_lock(false);
		cairo_surface_flush(surface_volet);
		revision_volet++;
	}
	double coins[4][3] = { { x, 0, 0 }, { x + l, 0, 0 }, { x, h, 0 }, { x + l, h, 0 } };
	zmc_gpu_quad(surface_volet, revision_volet, coins, 1);
}

/* ---- la surcouche : la part jouée et les temps, rien n'est redessiné dans la page ---- */

static void barre_au_gpu(struct geo *g, double decalage)
{
	if (g->barre_l <= 0)
		return;
	uint32_t a = zmc.accent ? zmc.accent : 0x0050EF;
	zmc_gpu_rect(g->barre_x, g->barre_y - decalage, g->barre_l * fraction(), PROG_H,
		     ((a >> 16) & 255) / 255.0, ((a >> 8) & 255) / 255.0, (a & 255) / 255.0);
	int s = zmc.scale > 0 ? zmc.scale : 4;
	int64_t sec = position_montree() / 1000;
	if (!g->temps)
		g->temps = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, (int)ceil(g->l * s), (int)(TEMPS_H * s));
	if (sec != g->seconde || m_lec.duree != g->duree) {
		g->seconde = sec;
		g->duree = m_lec.duree;
		zmc_list_lock(true);
		cairo_t *cr = cairo_create(g->temps);
		cairo_set_operator(cr, CAIRO_OPERATOR_SOURCE);
		cairo_set_source_rgba(cr, 0, 0, 0, 0);
		cairo_paint(cr);
		cairo_set_operator(cr, CAIRO_OPERATOR_OVER);
		cairo_scale(cr, s, s);
		dessiner_temps(cr, g, 0);
		cairo_destroy(cr);
		zmc_list_lock(false);
		cairo_surface_flush(g->temps);
		g->rev_temps++;
	}
	double t = g->temps_y - decalage;
	double coins[4][3] = { { g->x0, t, 0 }, { g->x0 + g->l, t, 0 }, { g->x0, t + TEMPS_H, 0 },
			       { g->x0 + g->l, t + TEMPS_H, 0 } };
	zmc_gpu_quad(g->temps, g->rev_temps, coins, 1);
}

void m_surcouche_lecteur(void)
{
	if (zmc.page == P_LECTEUR) {
		if (m_a_un_morceau())
			barre_au_gpu(&geo_page, zmc.scroll);
		return;
	}
	if (m_deux_volets(zmc.page)) {
		volet_surcouche();
		if (geo_volet.temps && (int)ceil(geo_volet.l * (zmc.scale > 0 ? zmc.scale : 4)) !=
						cairo_image_surface_get_width(geo_volet.temps)) {
			cairo_surface_destroy(geo_volet.temps);	/* la fenêtre a changé de taille */
			geo_volet.temps = NULL;
			geo_volet.seconde = -1;
		}
		barre_au_gpu(&geo_volet, 0);
	}
}

/* Une image par seconde, seulement en lecture et le lecteur à l'écran. */
static void tic(void)
{
	if ((zmc.page == P_LECTEUR || m_deux_volets(zmc.page)) && !zmc.anim_active)
		zmc_present();
}

void m_tics(void)
{
	static bool arme;
	bool voulu = !m_rendu && (zmc.page == P_LECTEUR || m_deux_volets(zmc.page)) && m_joue() && apercu < 0;
	if (voulu != arme) {
		arme = voulu;
		zmc_every(voulu ? 1000 : 0, voulu ? tic : NULL);
	}
}

/* ---- le doigt : la barre, l'appui long sur précédent et suivant, les boutons du volet ---- */

static enum { T_RIEN, T_BARRE, T_APPUI, T_VOLET } t_mode;
static struct geo *t_geo;
static double t_x0, t_y0;
static struct m_appui appui;
static int minuterie = -1;

static void armer(int ms)
{
	struct itimerspec t = { 0 };
	if (minuterie < 0)
		return;
	if (ms > 0) {
		t.it_value.tv_sec = ms / 1000;
		t.it_value.tv_nsec = (long)(ms % 1000) * 1000000;
	}
	timerfd_settime(minuterie, 0, &t, NULL);
}

static void echue(int fd, void *donnee)
{
	uint64_t n;
	(void)donnee;
	if (read(fd, &n, sizeof(n)) < 0) { /* rien à vider */ }
	m_appui_minuterie();
}

void m_appui_minuterie(void)
{
	int suite = -1;
	int v = m_appui_temps(&appui, zmc_now_ms(), &suite);
	if (v) {
		zmc_haptic(v == 2 || v == -2 ? "tick" : "tap");
		m_commande("vitesse %d", v);
	}
	armer(suite > 0 ? suite : 0);
}

static void apercu_de(double x)
{
	double f = (x - t_geo->barre_x) / t_geo->barre_l;
	f = f < 0 ? 0 : f > 1 ? 1 : f;
	apercu = (int64_t)(f * (double)m_lec.duree);
	zmc_present();
}

bool m_toucher_lecteur(int phase, double x, double y)
{
	if (phase == 0) {
		double py;
		t_mode = T_RIEN;
		if (!m_a_un_morceau() || m_menu.ouvert)
			return false;
		if (zmc.page == P_LECTEUR) {
			t_geo = &geo_page;
			py = y + zmc.scroll;
		} else if (m_deux_volets(zmc.page) && x >= geo_volet.x0 && y < zmc.height - m_pied(NULL, zmc.page)) {
			t_geo = &geo_volet;	/* le volet est fixe : points de fenêtre */
			py = y;
			t_mode = T_VOLET;	/* à moins que ce soit la barre ou précédent, suivant */
			t_x0 = x;
			t_y0 = y;
		} else {
			return false;
		}
		struct geo *g = t_geo;
		if (m_lec.duree > 0 && fabs(py - g->barre_y) < 18 && x >= g->barre_x - 8 && x <= g->barre_x + g->barre_l + 8) {
			t_mode = T_BARRE;
			zmc_haptic("tick");
			apercu_de(x);
			m_tics();
			return true;
		}
		double r = ZC_CERCLE_TOUCHER / 2;
		int sens = 0;
		if (fabs(py - g->ctl_y) < r && fabs(x - g->prec_x) < r)
			sens = -1;
		else if (fabs(py - g->ctl_y) < r && fabs(x - g->suiv_x) < r)
			sens = 1;
		if (!sens)
			return t_mode == T_VOLET;	/* le volet garde ses touchers : rien dessous ne les prend */
		if (minuterie < 0) {
			minuterie = timerfd_create(CLOCK_MONOTONIC, TFD_CLOEXEC | TFD_NONBLOCK);
			if (minuterie >= 0)
				zmc_watch_fd(minuterie, echue, NULL);
		}
		t_mode = T_APPUI;
		armer(m_appui_debut(&appui, sens, zmc_now_ms()));
		return true;
	}
	if (phase == 1) {
		if (t_mode == T_BARRE)
			apercu_de(x);
		return true;
	}
	if (t_mode == T_BARRE) {
		if (phase == 2 && apercu >= 0) {
			m_commande("position %lld", (long long)apercu);
			/* tenu jusqu'à ce que le démon dise où il est allé */
			m_lec.pos = apercu;
			m_lec.a = zmc_now_ms();
		}
		apercu = -1;
		m_tics();
		zmc_present();
	} else if (t_mode == T_APPUI) {
		int sens = appui.sens;
		armer(0);
		int r = m_appui_fin(&appui);
		if (r == APPUI_COURT && phase == 2)
			m_commande(sens < 0 ? "precedent" : "suivant");
		else if (r == APPUI_LACHE)
			m_commande("vitesse 1");
		zmc_haptic("tap");
	} else if (t_mode == T_VOLET && phase == 2 && fabs(x - t_x0) + fabs(y - t_y0) < 12) {
		/* un toucher sans glisser sur un bouton du volet */
		for (int i = 0; i < geo_volet.nb; i++) {
			if (t_x0 >= geo_volet.b[i].x && t_x0 < geo_volet.b[i].x + geo_volet.b[i].l &&
			    t_y0 >= geo_volet.b[i].y && t_y0 < geo_volet.b[i].y + geo_volet.b[i].h) {
				zmc_haptic("tap");
				m_action_lecture(geo_volet.b[i].action, 0);
				break;
			}
		}
	}
	t_mode = T_RIEN;
	return true;
}

/* ---- la file d'attente ---- */

static void dessiner_file(cairo_t *cr, int r)
{
	if (r < 0 || r >= m_detail.n)
		return;
	m_rang_morceau(cr, &m_detail.morceaux[r], r == m_lec.rang, false);
}

static bool toucher_file(int r, double x, double y, struct zmc_hit *h)
{
	*h = (struct zmc_hit){ 0, 0, zmc.width, 64, A_FILE_LIGNE, r, false, false };
	return true;
}

/* « album « Titre » », « liste « Route » », « toute la bibliothèque »… */
static void origine_texte(char *s, size_t n, const char *origine)
{
	long long id;
	sqlite3_stmt *q = NULL;
	s[0] = 0;
	if (sscanf(origine, "album:%lld", &id) == 1)
		sqlite3_prepare_v2(m_base, "SELECT titre FROM album WHERE id = ?", -1, &q, NULL);
	else if (sscanf(origine, "artiste:%lld", &id) == 1)
		sqlite3_prepare_v2(m_base, "SELECT nom FROM artiste WHERE id = ?", -1, &q, NULL);
	else if (sscanf(origine, "liste:%lld", &id) == 1)
		sqlite3_prepare_v2(m_base, "SELECT nom FROM liste WHERE id = ?", -1, &q, NULL);
	if (q) {
		sqlite3_bind_int64(q, 1, id);
		if (sqlite3_step(q) == SQLITE_ROW)
			snprintf(s, n, " · « %s »", (const char *)sqlite3_column_text(q, 0));
		sqlite3_finalize(q);
		return;
	}
	if (!strcmp(origine, "tout"))
		snprintf(s, n, " · %s", ZT_("all songs"));
	else if (!strcmp(origine, "favoris"))
		snprintf(s, n, " · %s", ZT_("favourites"));
}

double m_page_file(cairo_t *cr)
{
	char s[400], d[24], o[300];
	double y = zmc_header(cr, "queue");
	m_texte_duree(d, sizeof(d), m_detail.duree_ms);
	origine_texte(o, sizeof(o), m_detail.sous_titre);
	snprintf(s, sizeof(s), m_detail.n == 1 ? ZT_("%d song · %s") : ZT_("%d songs · %s"), m_detail.n, d);
	strncat(s, o, sizeof(s) - strlen(s) - 1);
	y = m_chapeau(cr, y, s);
	struct zc_cercle c[] = {
		{ .picto = "aleatoire", .etiquette = "shuffle", .action = A_FILE_ALEA, .actif = m_lec.alea, .eteint = !m_detail.n },
		{ .picto = "enregistrer", .etiquette = "save", .action = A_FILE_ENREGISTRER, .eteint = !m_detail.n },
		{ .picto = "supprimer", .etiquette = "clear", .action = A_FILE_VIDER, .eteint = !m_detail.n },
	};
	y += zc_cercles(cr, c, 3, zmc.width - ZMC_MARGIN, y) + 6;
	if (!m_detail.n) {
		zmc_set_rgb(cr, GRIS);
		return y + zmc_text(cr, "The queue is empty.", FONT_REGULAR, 15, ZMC_MARGIN, y + 8, zmc.width) + 24;
	}
	struct zmc_list l = {
		.count = m_detail.n, .row_h = 64, .revision = m_revision * 16 + P_FILE + (uint64_t)(m_lec.rang + 1) * 7919,
		.draw_row = dessiner_file, .row_hit = toucher_file,
	};
	return zmc_list(cr, y, &l) + 8;
}

/* ---- les actions ---- */

void m_action_lecture(int action, int arg)
{
	switch (action) {
	case A_BARRE:
		if (arg == 0 && zmc.page > P_LISTES && zmc.page != P_LECTEUR && zmc.page != P_FILE && zmc.page != P_RECHERCHE
		    && zmc.page != P_REGLAGES)
			zmc_go(P_ALBUMS, -1);	/* depuis une page poussée : retour à la bibliothèque */
		else if (arg == 0)
			m_aller(P_ALBUMS);
		else if (arg == 1)
			m_aller(P_LECTEUR);
		else if (arg == 2)
			m_aller(P_RECHERCHE);
		else
			m_aller(P_REGLAGES);
		break;
	case A_MINI:
		m_aller(P_LECTEUR);
		break;
	case A_MINI_BASCULE:
	case A_LECT_BASCULE:
		m_commande("bascule");
		break;
	case A_LECT_ALEA:
	case A_FILE_ALEA:
		m_commande("aleatoire %d", !m_lec.alea);
		break;
	case A_LECT_REP:
		m_commande("repetition %s", m_lec.repetition == 0 ? "tout" : m_lec.repetition == 1 ? "un" : "non");
		break;
	case A_LECT_FILE:
		m_detail_file();
		zmc_go(P_FILE, 1);
		break;
	case A_FILE_LIGNE:
		m_commande("aller %d", arg);
		break;
	case A_FILE_ENREGISTRER:
		m_nouvelle_liste("file");	/* une liste neuve, que la file remplit à sa création */
		break;
	case A_FILE_VIDER:
		m_commande("vider");
		break;
	default:
		break;
	}
}

bool m_tenir_lecture(int action, int arg)
{
	if (action == A_FILE_LIGNE && arg >= 0 && arg < m_detail.n) {
		m_menu_ouvrir_file(arg);
		return true;
	}
	return false;
}

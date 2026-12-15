// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/musique : la bibliothèque. Le pivot albums, artistes, morceaux,
 * listes, et les pages d'un album, d'un artiste, d'une liste.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 * Maquette B23 « bibliothèque » (gen6.py, mus_biblio) ; étude Musique § 3.6.
 *
 * Les longues listes passent par la liste virtuelle du cœur (zmc_list) : des
 * milliers de morceaux ne coûtent que les rangées proches de l'écran. Les
 * albums sont une grille de vignettes (commun/zc-grille, 3 à 6 par ligne au
 * pincement), leurs pochettes servies par commun/zc-vignettes.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "musique.h"

#define RANG_H		64.0	/* une rangée de morceau, d'artiste, de liste */
#define TETE_H		RANG_H	/* une lettre : la liste du cœur veut une seule hauteur */
#define PASTILLE	48.0
#define GRIS		0x8A8A8A
#define ECART_GRILLE	10.0

static struct zc_grille grille = { .colonnes = ZC_GRILLE_MIN, .ecart = ECART_GRILLE, .action = A_ALBUM };

/* ---- petits dessins ---- */

/* L'en-tête du cœur, avec un titre qui ne se traduit pas (un nom d'album). */
double m_entete_brut(cairo_t *cr, const char *petit, const char *titre)
{
	cairo_set_source_rgb(cr, 1, 1, 1);
	zmc_text(cr, petit ? petit : zmc.app->caps, FONT_SEMIBOLD, 11.5, ZMC_MARGIN, 14, 0);
	zmc_text_line_raw(cr, titre, FONT_SEMILIGHT, 48, ZMC_MARGIN - 3, 24, m_l - ZMC_MARGIN + 3);
	zmc_add_hit(0, 0, m_l, 90, ZMC_ACT_BACK, 0);
	return 108;
}

/* Une ligne de sous-titre grise sous l'en-tête. */
double m_chapeau(cairo_t *cr, double y, const char *texte)
{
	zmc_set_rgb(cr, GRIS);
	zmc_text_line_raw(cr, texte, FONT_REGULAR, 14, ZMC_MARGIN, y, m_l - 2 * ZMC_MARGIN);
	return y + 24;
}

/* La pochette d'un album, ou sa couleur (tirée de son nom : la même à chaque fois) et une note. */
void m_pochette(cairo_t *cr, const char *chemin, const char *nom, double x, double y, double cote)
{
	cairo_surface_t *s = chemin && chemin[0] ? zc_vignette(chemin, 0) : NULL;
	if (s) {
		zmc_picture(cr, s, x, y, cote);
		return;
	}
	struct zc_couleur c;
	zc_couleur_tirer(&c, zc_graine_texte(nom));
	zc_couleur_peindre(cr, &c, x, y, cote, cote);
	cairo_set_source_rgba(cr, 1, 1, 1, 0.85);
	zc_picto(cr, "musique", x + cote * 0.3, y + cote * 0.3, cote * 0.4);
}

static void lettre_tete(cairo_t *cr, const char *l)
{
	cairo_set_source_rgb(cr, 0, 0, 0);
	cairo_rectangle(cr, 0, 0, m_l, TETE_H);
	cairo_fill(cr);
	zmc_accent(cr);
	cairo_rectangle(cr, ZMC_MARGIN, 10, 44, 44);
	cairo_fill(cr);
	cairo_set_source_rgb(cr, 1, 1, 1);
	zmc_text_raw(cr, l, FONT_LIGHT, 30, ZMC_MARGIN + 6, 10, 0);
}

/* Un morceau : titre, « artiste · album », durée à droite. */
void m_rang_morceau(cairo_t *cr, const struct m_morceau *m, bool courant, bool avec_piste)
{
	char d[16], sous[600];
	double x = ZMC_MARGIN, droite = m_l - ZMC_MARGIN;
	m_texte_duree(d, sizeof(d), m->duree_ms);
	double ld = m->duree_ms > 0 ? zmc_text_width_raw(d, FONT_REGULAR, 13) : 0;
	if (avec_piste && m->piste > 0) {
		char p[12];
		snprintf(p, sizeof(p), "%d", m->piste);
		zmc_set_rgb(cr, GRIS);
		zmc_text_raw(cr, p, FONT_SEMILIGHT, 17, x, 18, 0);
		x += 34;
	}
	if (courant)
		zmc_accent(cr);
	else
		cairo_set_source_rgb(cr, 1, 1, 1);
	zmc_text_line_raw(cr, m->titre, FONT_SEMILIGHT, 18, x, 10, droite - x - ld - 12);
	if (m->album && m->album[0] && !avec_piste)
		snprintf(sous, sizeof(sous), "%s · %s", m->artiste, m->album);
	else
		snprintf(sous, sizeof(sous), "%s", m->artiste ? m->artiste : "");
	zmc_set_rgb(cr, GRIS);
	zmc_text_line_raw(cr, sous, FONT_REGULAR, 13, x, 36, droite - x - ld - 12);
	if (ld > 0)
		zmc_text_raw(cr, d, FONT_REGULAR, 13, droite - ld, 20, 0);
}

/* ---- l'onglet « albums » : la grille ---- */

static void dessiner_album(cairo_t *cr, int i, double cote)
{
	if (i < 0 || i >= m_biblio.n_albums)
		return;
	const struct m_album *a = &m_biblio.albums[i];
	m_pochette(cr, a->pochette, a->titre, 0, 0, cote);
	/* le bandeau des albums (40 %, retenu par x13alx), titre et artiste */
	double h = cote < 120 ? 36 : 42;
	zc_bandeau(cr, 0, cote - h, cote, h);
	cairo_set_source_rgb(cr, 1, 1, 1);
	zmc_text_line_raw(cr, a->titre, FONT_SEMIBOLD, 12, 6, cote - h + 3, cote - 12);
	cairo_set_source_rgba(cr, 1, 1, 1, 0.75);
	zmc_text_line_raw(cr, a->artiste, FONT_REGULAR, 11, 6, cote - h + 19, cote - 12);
}

static double vide(cairo_t *cr, double y)
{
	cairo_set_source_rgb(cr, 1, 1, 1);
	if (m_balayage_en_cours) {
		y += zmc_text(cr, "Looking for music…", FONT_SEMILIGHT, 20, ZMC_MARGIN, y + 8, m_l - 2 * ZMC_MARGIN);
		return y + 24;
	}
	y += zmc_text(cr, "No music yet.", FONT_SEMILIGHT, 22, ZMC_MARGIN, y + 8, m_l - 2 * ZMC_MARGIN) + 12;
	zmc_set_rgb(cr, GRIS);
	y += zmc_text(cr, "Put songs in your Music folder or on the SD card, then refresh.", FONT_REGULAR, 15,
		      ZMC_MARGIN, y, m_l - 2 * ZMC_MARGIN) + 16;
	return zmc_button(cr, ZMC_MARGIN, y, 160, "refresh", A_REG_ACTUALISER, 0) + 16;
}

double m_page_albums(cairo_t *cr)
{
	zmc.pivot_after = "songs";
	double y = zmc_pivot_next(cr, "albums", "artists", ZMC_ACT_PIVOT, P_ARTISTES);
	if (!m_biblio.n_albums)
		return vide(cr, y);
	grille.n = m_biblio.n_albums;
	grille.dessiner = dessiner_album;
	grille.revision = m_revision;
	return zc_grille(cr, y + 4, &grille) + 8;
}

void m_vignette_prete(const char *chemin)
{
	(void)chemin;
	m_revision++;
	zmc_redraw();
}

bool m_pincer_albums(int phase, double rapport)
{
	if (zmc.page != P_ALBUMS)
		return false;
	if (zc_grille_pincer(&grille, phase, rapport)) {
		m_revision++;
		zmc_redraw();
	}
	return true;
}

/* ---- l'onglet « artistes » ---- */

static void dessiner_artiste(cairo_t *cr, int r)
{
	const struct m_rang *g = &m_biblio.rangs_artistes[r];
	if (g->lettre[0]) {
		lettre_tete(cr, g->lettre);
		return;
	}
	const struct m_artiste *a = &m_biblio.artistes[g->i];
	char lettres[16], sous[96];
	struct zc_couleur c;
	if (!zc_initiales(lettres, sizeof(lettres), a->nom, NULL))
		snprintf(lettres, sizeof(lettres), "?");
	zc_couleur_tirer(&c, zc_graine_texte(a->nom));	/* stable : on reconnaît un artiste à sa couleur */
	zc_pastille(cr, lettres, &c, ZMC_MARGIN, (RANG_H - PASTILLE) / 2, PASTILLE);
	cairo_set_source_rgb(cr, 1, 1, 1);
	zmc_text_line_raw(cr, a->nom, FONT_SEMILIGHT, 19, ZMC_MARGIN + PASTILLE + 14, 9,
			  m_l - 2 * ZMC_MARGIN - PASTILLE - 14);
	snprintf(sous, sizeof(sous), a->albums == 1 ? ZT_("%d album · %d songs") : ZT_("%d albums · %d songs"),
		 a->albums, a->morceaux);
	zmc_set_rgb(cr, GRIS);
	zmc_text_line_raw(cr, sous, FONT_REGULAR, 13, ZMC_MARGIN + PASTILLE + 14, 36, m_l);
}

static bool toucher_artiste(int r, double x, double y, struct zmc_hit *h)
{
	const struct m_rang *g = &m_biblio.rangs_artistes[r];
	if (g->lettre[0])
		return false;
	*h = (struct zmc_hit){ 0, 0, m_l, RANG_H, A_ARTISTE, g->i, false, false };
	return true;
}

static bool est_tete_artiste(int r)
{
	return m_biblio.rangs_artistes[r].lettre[0] != 0;
}

double m_page_artistes(cairo_t *cr)
{
	zmc.pivot_after = "playlists";
	double y = zmc_pivot_next(cr, "artists", "songs", ZMC_ACT_PIVOT, P_MORCEAUX);
	if (!m_biblio.n_artistes)
		return vide(cr, y);
	struct zmc_list l = {
		.count = m_biblio.n_rangs_artistes, .row_h = RANG_H, .revision = m_revision * 16 + P_ARTISTES,
		.draw_row = dessiner_artiste, .row_hit = toucher_artiste, .is_head = est_tete_artiste,
		.pin_w = m_l, .pin_h = TETE_H,
	};
	return zmc_list(cr, y, &l) + 8;
}

/* ---- l'onglet « morceaux » ---- */

static void dessiner_morceau(cairo_t *cr, int r)
{
	const struct m_rang *g = &m_biblio.rangs_morceaux[r];
	if (g->lettre[0]) {
		lettre_tete(cr, g->lettre);
		return;
	}
	const struct m_morceau *m = &m_biblio.morceaux[g->i];
	m_rang_morceau(cr, m, m_lec.morceau == m->id && m_a_un_morceau(), false);
}

static bool toucher_morceau(int r, double x, double y, struct zmc_hit *h)
{
	const struct m_rang *g = &m_biblio.rangs_morceaux[r];
	if (g->lettre[0])
		return false;
	*h = (struct zmc_hit){ 0, 0, m_l, RANG_H, A_MORCEAU, g->i, false, false };
	return true;
}

static bool est_tete_morceau(int r)
{
	return m_biblio.rangs_morceaux[r].lettre[0] != 0;
}

double m_page_morceaux(cairo_t *cr)
{
	char s[96], d[24];
	zmc.pivot_after = "albums";
	double y = zmc_pivot_next(cr, "songs", "playlists", ZMC_ACT_PIVOT, P_LISTES);
	if (!m_biblio.n_morceaux)
		return vide(cr, y);
	m_texte_duree(d, sizeof(d), m_biblio.duree_ms);
	snprintf(s, sizeof(s), ZT_("%d songs · %s"), m_biblio.n_morceaux, d);
	y = m_chapeau(cr, y, s);
	struct zc_cercle c[] = {
		{ .picto = "lecture", .etiquette = "play all", .action = A_TOUT_LIRE },
		{ .picto = "aleatoire", .etiquette = "shuffle", .action = A_TOUT_ALEA },
	};
	y += zc_cercles(cr, c, 2, m_l - ZMC_MARGIN, y) + 6;
	struct zmc_list l = {
		.count = m_biblio.n_rangs_morceaux, .row_h = RANG_H, .revision = m_revision * 16 + P_MORCEAUX,
		.draw_row = dessiner_morceau, .row_hit = toucher_morceau, .is_head = est_tete_morceau,
		.pin_w = m_l, .pin_h = TETE_H,
	};
	return zmc_list(cr, y, &l) + 8;
}

/* ---- l'onglet « listes » ---- */

double m_page_listes(cairo_t *cr)
{
	zmc.pivot_after = "artists";
	double y = zmc_pivot_next(cr, "playlists", "albums", ZMC_ACT_PIVOT, P_ALBUMS);
	struct zc_cercle c[] = { { .picto = "ajouter", .etiquette = "new playlist", .action = A_LISTE_NOUVELLE } };
	y += zc_cercles(cr, c, 1, m_l - ZMC_MARGIN, y) + 6;
	for (int i = 0; i < m_biblio.n_listes; i++) {
		const struct m_liste *l = &m_biblio.listes[i];
		char lettres[16], sous[64];
		struct zc_couleur c2;
		const char *nom = l->id ? l->nom : ZT_(l->nom);
		if (i == 3) {
			zmc_set_rgb(cr, GRIS);
			zmc_text(cr, "MY PLAYLISTS", FONT_SEMIBOLD, 11.5, ZMC_MARGIN, y + 12, 0);
			y += 36;
		}
		if (l->id) {
			if (!zc_initiales(lettres, sizeof(lettres), l->nom, NULL))
				snprintf(lettres, sizeof(lettres), "?");
			zc_couleur_tirer(&c2, zc_graine_texte(l->nom));
			zc_pastille(cr, lettres, &c2, ZMC_MARGIN, y + (RANG_H - PASTILLE) / 2, PASTILLE);
		} else {
			/* les listes calculées : un pictogramme sur la couleur d'accent */
			zmc_accent(cr);
			cairo_rectangle(cr, ZMC_MARGIN, y + (RANG_H - PASTILLE) / 2, PASTILLE, PASTILLE);
			cairo_fill(cr);
			cairo_set_source_rgb(cr, 1, 1, 1);
			zc_picto(cr, i == 0 ? "favori-plein" : i == 1 ? "telecharger" : "repeter",
				 ZMC_MARGIN + 12, y + (RANG_H - PASTILLE) / 2 + 12, 24);
		}
		cairo_set_source_rgb(cr, 1, 1, 1);
		zmc_text_line_raw(cr, nom, FONT_SEMILIGHT, 19, ZMC_MARGIN + PASTILLE + 14, y + 9,
				  m_l - 2 * ZMC_MARGIN - PASTILLE - 14);
		snprintf(sous, sizeof(sous), l->n == 1 ? ZT_("%d song") : ZT_("%d songs"), l->n);
		zmc_set_rgb(cr, GRIS);
		zmc_text_line_raw(cr, sous, FONT_REGULAR, 13, ZMC_MARGIN + PASTILLE + 14, y + 36, m_l);
		zmc_add_hit(0, y, m_l, RANG_H, A_LISTE, i);
		y += RANG_H;
	}
	return y + 8;
}

/* ---- les pages poussées ---- */

/* Les morceaux d'un détail, sous forme de liste virtuelle (une liste peut être longue). */
static void dessiner_detail(cairo_t *cr, int r)
{
	if (r < 0 || r >= m_detail.n)
		return;
	const struct m_morceau *m = &m_detail.morceaux[r];
	m_rang_morceau(cr, m, m_a_un_morceau() && m_lec.morceau == m->id && m->id,
		       !strncmp(m_detail.origine, "album:", 6));
}

static bool toucher_detail(int r, double x, double y, struct zmc_hit *h)
{
	*h = (struct zmc_hit){ 0, 0, m_l, RANG_H, A_LIGNE, r, false, false };
	return true;
}

static double liste_detail(cairo_t *cr, double y, int page)
{
	struct zmc_list l = {
		.count = m_detail.n, .row_h = RANG_H, .revision = m_revision * 16 + (uint64_t)page,
		.draw_row = dessiner_detail, .row_hit = toucher_detail,
	};
	return zmc_list(cr, y, &l) + 8;
}

static double cercles_lecture(cairo_t *cr, double y)
{
	struct zc_cercle c[] = {
		{ .picto = "lecture", .etiquette = "play", .action = A_TOUT_LIRE, .eteint = !m_detail.n },
		{ .picto = "aleatoire", .etiquette = "shuffle", .action = A_TOUT_ALEA, .eteint = !m_detail.n },
	};
	return y + zc_cercles(cr, c, 2, m_l - ZMC_MARGIN, y) + 6;
}

double m_page_album(cairo_t *cr)
{
	char s[96], d[24];
	double y = m_entete_brut(cr, NULL, m_detail.titre), cote = 120;
	m_pochette(cr, m_detail.pochette, m_detail.titre, ZMC_MARGIN, y, cote);
	cairo_set_source_rgb(cr, 1, 1, 1);
	zmc_text_raw(cr, m_detail.sous_titre, FONT_SEMILIGHT, 17, ZMC_MARGIN + cote + 14, y,
		     m_l - 2 * ZMC_MARGIN - cote - 14);
	m_texte_duree(d, sizeof(d), m_detail.duree_ms);
	snprintf(s, sizeof(s), m_detail.n == 1 ? ZT_("%d song · %s") : ZT_("%d songs · %s"), m_detail.n, d);
	zmc_set_rgb(cr, GRIS);
	zmc_text_raw(cr, s, FONT_REGULAR, 13, ZMC_MARGIN + cote + 14, y + 52, 0);
	y = cercles_lecture(cr, y + cote + 12);
	return liste_detail(cr, y, P_ALBUM);
}

double m_page_artiste(cairo_t *cr)
{
	double y = m_entete_brut(cr, NULL, m_detail.titre);
	/* ses albums sur une rangée qui défile avec la page : petits, nombre borné */
	double cote = (m_l - 2 * ZMC_MARGIN - 2 * ECART_GRILLE) / 3;
	for (int i = 0; i < m_detail.n_albums; i++) {
		double x = ZMC_MARGIN + (i % 3) * (cote + ECART_GRILLE);
		const struct m_album *a = &m_detail.albums[i];
		m_pochette(cr, a->pochette, a->titre, x, y, cote);
		zc_bandeau(cr, x, y + cote - 36, cote, 36);
		cairo_set_source_rgb(cr, 1, 1, 1);
		zmc_text_line_raw(cr, a->titre, FONT_SEMIBOLD, 12, x + 6, y + cote - 33, cote - 12);
		if (a->annee) {
			char an[8];
			snprintf(an, sizeof(an), "%d", a->annee);
			cairo_set_source_rgba(cr, 1, 1, 1, 0.75);
			zmc_text_raw(cr, an, FONT_REGULAR, 11, x + 6, y + cote - 17, 0);
		}
		zmc_add_hit(x, y, cote, cote, A_ARTISTE_ALBUM, i);
		if (i % 3 == 2 || i == m_detail.n_albums - 1)
			y += cote + ECART_GRILLE;
	}
	y = cercles_lecture(cr, y + 4);
	return liste_detail(cr, y, P_ARTISTE);
}

double m_page_liste(cairo_t *cr)
{
	char s[96], d[24];
	double y = m_entete_brut(cr, NULL, m_detail.titre);
	m_texte_duree(d, sizeof(d), m_detail.duree_ms);
	snprintf(s, sizeof(s), m_detail.n == 1 ? ZT_("%d song · %s") : ZT_("%d songs · %s"), m_detail.n, d);
	y = m_chapeau(cr, y, s);
	y = cercles_lecture(cr, y);
	if (!m_detail.n) {
		zmc_set_rgb(cr, GRIS);
		return y + zmc_text(cr, "Hold a song or an album to add it here.", FONT_REGULAR, 15, ZMC_MARGIN, y + 8,
				    m_l - 2 * ZMC_MARGIN) + 24;
	}
	return liste_detail(cr, y, P_LISTE);
}

double m_page_nouvelle_liste(cairo_t *cr)
{
	double y = zmc_header(cr, "new playlist");
	y = zmc_textbox(cr, y, "name", m_saisie, m_champ == A_NOM_CHAMP, A_NOM_CHAMP, 0);
	return zmc_button(cr, ZMC_MARGIN, y + 12, 160, "create", A_NOM_OK, 0) + 16;
}

/* ---- les actions ---- */

static void jouer(const char *origine, int rang)
{
	if (m_commande("jouer %s %d", origine, rang))
		zmc_haptic("tap");
}

void m_action_biblio(int action, int arg)
{
	switch (action) {
	case A_ALBUM:
		if (arg >= 0 && arg < m_biblio.n_albums) {
			m_detail_album(m_biblio.albums[arg].id);
			zmc_go(P_ALBUM, 1);
		}
		break;
	case A_ARTISTE_ALBUM:
		if (arg >= 0 && arg < m_detail.n_albums) {
			m_detail_album(m_detail.albums[arg].id);
			zmc_go(P_ALBUM, 1);
		}
		break;
	case A_ARTISTE:
		if (arg >= 0 && arg < m_biblio.n_artistes) {
			m_detail_artiste(m_biblio.artistes[arg].id);
			zmc_go(P_ARTISTE, 1);
		}
		break;
	case A_MORCEAU:
		/* la file devient la bibliothèque entière, à partir de ce morceau */
		jouer("tout", arg);
		break;
	case A_LISTE:
		if (arg >= 0 && arg < m_biblio.n_listes) {
			m_detail_liste(&m_biblio.listes[arg]);
			zmc_go(P_LISTE, 1);
		}
		break;
	case A_LISTE_NOUVELLE:
		m_nouvelle_liste(NULL);
		break;
	case A_NOM_CHAMP:
		m_champ = A_NOM_CHAMP;
		zmc_keyboard(true);
		break;
	case A_NOM_OK: {
		int64_t id = m_liste_creer(m_saisie);
		if (id) {
			if (m_a_ajouter[0])
				m_liste_ajouter(id, m_a_ajouter);
			m_a_ajouter[0] = 0;
			m_champ = 0;
			zmc_keyboard(false);
			m_biblio_charger();
			zmc_go(m_retour, -1);
		}
		break;
	}
	case A_TOUT_LIRE:
	case A_TOUT_ALEA:
		if (zmc.page == P_MORCEAUX) {
			m_commande("aleatoire %d", action == A_TOUT_ALEA);
			jouer("tout", action == A_TOUT_ALEA ? -1 : 0);
		} else if (m_detail.n) {
			m_commande("aleatoire %d", action == A_TOUT_ALEA);
			jouer(m_detail.origine, action == A_TOUT_ALEA ? -1 : 0);
		}
		break;
	case A_LIGNE:
		if (arg >= 0 && arg < m_detail.n)
			jouer(m_detail.origine, arg);
		break;
	default:
		break;
	}
}

bool m_tenir_biblio(int action, int arg)
{
	char o[1100];
	if (action == A_MORCEAU && arg >= 0 && arg < m_biblio.n_morceaux) {
		snprintf(o, sizeof(o), "morceaux:%lld", (long long)m_biblio.morceaux[arg].id);
		m_menu_ouvrir_morceau(o, m_biblio.morceaux[arg].chemin, 0, arg);
		return true;
	}
	if (action == A_LIGNE && arg >= 0 && arg < m_detail.n) {
		const struct m_morceau *m = &m_detail.morceaux[arg];
		snprintf(o, sizeof(o), "morceaux:%lld", (long long)m->id);
		m_menu_ouvrir_morceau(o, m->chemin, zmc.page == P_LISTE ? m_detail.id : 0, arg);
		return true;
	}
	if (action == A_ALBUM && arg >= 0 && arg < m_biblio.n_albums) {
		m_menu_ouvrir_album(m_biblio.albums[arg].id);
		return true;
	}
	return false;
}

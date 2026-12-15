// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/musique : la recherche et les paramètres.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 * Étude Musique § 3.5 (recherche sans FTS5 : LIKE sur les clés de tri, 2 ms
 * pour 10 000 morceaux au banc) et § 3.6 (paramètres : dossiers, actualiser,
 * ReplayGain).
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "musique.h"

#define GRIS 0x8A8A8A
#define RANG_H 64.0

/* ---- la recherche : tapée, cherchée à chaque lettre ---- */

static double section(cairo_t *cr, double y, const char *titre)
{
	zmc_set_rgb(cr, GRIS);
	zmc_text(cr, titre, FONT_SEMIBOLD, 11.5, ZMC_MARGIN, y + 10, 0);
	return y + 32;
}

double m_page_recherche(cairo_t *cr)
{
	double y = zmc_header(cr, "search");
	y = zmc_textbox(cr, y, "song, album or artist", m_saisie, m_champ == A_RECH_CHAMP, A_RECH_CHAMP, 0);
	if (!m_saisie[0])
		return y + 16;
	if (!m_detail.n && !m_detail.n_albums && !m_detail.n_artistes) {
		zmc_set_rgb(cr, GRIS);
		return y + zmc_text(cr, "Nothing found.", FONT_REGULAR, 15, ZMC_MARGIN, y + 12, m_l) + 24;
	}
	if (m_detail.n_artistes) {
		y = section(cr, y, "ARTISTS");
		for (int i = 0; i < m_detail.n_artistes; i++) {
			cairo_set_source_rgb(cr, 1, 1, 1);
			zmc_text_line_raw(cr, m_detail.artistes[i].nom, FONT_SEMILIGHT, 19, ZMC_MARGIN, y + 16,
					  m_l - 2 * ZMC_MARGIN);
			zmc_add_hit(0, y, m_l, 52, A_RECH_ARTISTE, i);
			y += 52;
		}
	}
	if (m_detail.n_albums) {
		y = section(cr, y, "ALBUMS");
		for (int i = 0; i < m_detail.n_albums; i++) {
			const struct m_album *a = &m_detail.albums[i];
			m_pochette(cr, a->pochette, a->titre, ZMC_MARGIN, y + 6, 52);
			cairo_set_source_rgb(cr, 1, 1, 1);
			zmc_text_line_raw(cr, a->titre, FONT_SEMILIGHT, 18, ZMC_MARGIN + 66, y + 10, m_l - 2 * ZMC_MARGIN - 66);
			zmc_set_rgb(cr, GRIS);
			zmc_text_line_raw(cr, a->artiste, FONT_REGULAR, 13, ZMC_MARGIN + 66, y + 36, m_l - 2 * ZMC_MARGIN - 66);
			zmc_add_hit(0, y, m_l, RANG_H, A_RECH_ALBUM, i);
			y += RANG_H;
		}
	}
	if (m_detail.n) {
		y = section(cr, y, "SONGS");
		for (int i = 0; i < m_detail.n; i++) {
			cairo_save(cr);
			cairo_translate(cr, 0, y);
			m_rang_morceau(cr, &m_detail.morceaux[i], m_a_un_morceau() && m_lec.morceau == m_detail.morceaux[i].id,
				       false);
			cairo_restore(cr);
			zmc_add_hit(0, y, m_l, RANG_H, A_RECH_MORCEAU, i);
			y += RANG_H;
		}
	}
	return y + 8;
}

/* Les morceaux trouvés deviennent la file, à partir de celui touché. */
static void jouer_resultats(int rang)
{
	char o[1400];
	size_t n = (size_t)snprintf(o, sizeof(o), "morceaux:");
	for (int i = 0; i < m_detail.n && n + 24 < sizeof(o); i++)
		n += (size_t)snprintf(o + n, sizeof(o) - n, "%s%lld", i ? "," : "", (long long)m_detail.morceaux[i].id);
	m_commande("jouer %s %d", o, rang);
}

void m_taper(const char *t)
{
	size_t n = strlen(m_saisie);
	if (!strcmp(t, "\b")) {
		while (n > 0 && ((unsigned char)m_saisie[n - 1] & 0xC0) == 0x80)
			n--;
		if (n > 0)
			n--;
		m_saisie[n] = 0;
	} else if (!strcmp(t, "\n")) {
		if (m_champ == A_NOM_CHAMP) {
			m_action_biblio(A_NOM_OK, 0);
			return;
		}
		m_champ = 0;
		zmc_keyboard(false);
	} else if (n + strlen(t) < sizeof(m_saisie)) {
		memcpy(m_saisie + n, t, strlen(t) + 1);
	}
	if (zmc.page == P_RECHERCHE)
		m_detail_recherche(m_saisie);	/* 2 ms pour 10 000 morceaux : à chaque lettre */
}

/* ---- les paramètres ---- */

static bool choix_gain_ouvert;

double m_page_reglages(cairo_t *cr)
{
	char s[200], quand[64];
	double y = zmc_header(cr, "settings");
	int64_t balaye = 0;

	y = section(cr, y, "FOLDERS");
	sqlite3_stmt *q = NULL;
	if (m_base && sqlite3_prepare_v2(m_base, "SELECT d.chemin, (SELECT count(*) FROM morceau WHERE dossier_id = d.id)"
						 " FROM dossier d ORDER BY d.chemin", -1, &q, NULL) == SQLITE_OK) {
		int i = 0;
		while (sqlite3_step(q) == SQLITE_ROW) {
			cairo_set_source_rgb(cr, 1, 1, 1);
			zmc_text_line_raw(cr, (const char *)sqlite3_column_text(q, 0), FONT_SEMILIGHT, 16, ZMC_MARGIN, y + 6,
					  m_l - 2 * ZMC_MARGIN - 50);
			snprintf(s, sizeof(s), sqlite3_column_int(q, 1) == 1 ? ZT_("%d song") : ZT_("%d songs"),
				 sqlite3_column_int(q, 1));
			zmc_set_rgb(cr, GRIS);
			zmc_text_raw(cr, s, FONT_REGULAR, 13, ZMC_MARGIN, y + 30, 0);
			struct zc_cercle c = { .picto = "supprimer", .action = A_REG_DOSSIER_RETIRER, .arg = i };
			zc_cercle(cr, &c, m_l - ZMC_MARGIN - 18, y + 26, 36);
			y += 58;
			i++;
		}
		sqlite3_finalize(q);
	}
	zc_base_entier(m_base, "SELECT CAST(valeur AS INTEGER) FROM meta WHERE cle = 'balaye_le'", &balaye);
	if (balaye > 0) {
		zc_date_relative(quand, sizeof(quand), (time_t)balaye, time(NULL));
		snprintf(s, sizeof(s), "%s %s", ZT_("last looked:"), quand);
	} else {
		snprintf(s, sizeof(s), "%s", ZT_("not looked through yet"));
	}
	zmc_set_rgb(cr, GRIS);
	zmc_text_raw(cr, s, FONT_REGULAR, 13, ZMC_MARGIN, y + 4, 0);
	y += 28;
	y = zmc_button(cr, ZMC_MARGIN, y, 180, m_balayage_en_cours ? "looking…" : "refresh", A_REG_ACTUALISER, 0) + 20;

	y = section(cr, y, "PLAYBACK");
	static const char *const gains[] = { "off", "per song", "per album" };
	char *g = m_reglage("gain");
	int choisi = g && !strcmp(g, "morceau") ? 1 : g && !strcmp(g, "album") ? 2 : 0;
	free(g);
	y = zmc_picker(cr, y, "volume levelling (ReplayGain)", gains, 3, choisi, choix_gain_ouvert, A_REG_GAIN);
	zmc_set_rgb(cr, GRIS);
	y += zmc_text(cr, "Taken into account the next time playback starts.", FONT_REGULAR, 13, ZMC_MARGIN, y + 4,
		      m_l - 2 * ZMC_MARGIN) + 20;

	y = section(cr, y, "ABOUT");
	zmc_set_rgb(cr, GRIS);
	y += zmc_text(cr, "Music keeps playing when the app is closed. The player stops by itself a minute after the music stops.",
		      FONT_REGULAR, 13, ZMC_MARGIN, y, m_l - 2 * ZMC_MARGIN) + 16;
	return y;
}

/* Retire un dossier : la liste des dossiers devient explicite (réglage « dossiers »), sans lui. */
static void retirer_dossier(int rang)
{
	sqlite3_stmt *q = NULL;
	char *liste = NULL;
	size_t n = 0;
	FILE *f = open_memstream(&liste, &n);
	if (!f || !m_base)
		return;
	if (sqlite3_prepare_v2(m_base, "SELECT chemin FROM dossier ORDER BY chemin", -1, &q, NULL) == SQLITE_OK) {
		for (int i = 0; sqlite3_step(q) == SQLITE_ROW; i++)
			if (i != rang)
				fprintf(f, "%s\n", (const char *)sqlite3_column_text(q, 0));
		sqlite3_finalize(q);
	}
	fclose(f);
	/* plus aucun dossier : le réglage s'efface, le dossier Musique revient d'office */
	m_reglage_ecrire("dossiers", liste && liste[0] ? liste : NULL);
	free(liste);
	m_balayer();
}

void m_action_autres(int action, int arg)
{
	switch (action) {
	case A_RECH_CHAMP:
		m_champ = A_RECH_CHAMP;
		zmc_keyboard(true);
		break;
	case A_RECH_MORCEAU:
		if (arg >= 0 && arg < m_detail.n)
			jouer_resultats(arg);
		break;
	case A_RECH_ALBUM:
		if (arg >= 0 && arg < m_detail.n_albums) {
			m_champ = 0;
			zmc_keyboard(false);
			m_detail_album(m_detail.albums[arg].id);
			zmc_go(P_ALBUM, 1);
		}
		break;
	case A_RECH_ARTISTE:
		if (arg >= 0 && arg < m_detail.n_artistes) {
			m_champ = 0;
			zmc_keyboard(false);
			m_detail_artiste(m_detail.artistes[arg].id);
			zmc_go(P_ARTISTE, 1);
		}
		break;
	case A_REG_ACTUALISER:
		m_balayer();
		break;
	case A_REG_GAIN:
		if (arg < 0) {
			choix_gain_ouvert = !choix_gain_ouvert;
		} else {
			static const char *const valeurs[] = { "non", "morceau", "album" };
			m_reglage_ecrire("gain", arg < 3 ? valeurs[arg] : "non");
			choix_gain_ouvert = false;
		}
		break;
	case A_REG_DOSSIER_RETIRER:
		retirer_dossier(arg);
		break;
	default:
		break;
	}
}

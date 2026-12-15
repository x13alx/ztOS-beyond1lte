// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/horloge : l'onglet des minuteurs et la fiche d'un minuteur.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Les minuteurs sont à zalarmd (CLOCK_BOOTTIME : justes malgré un saut
 * d'heure et la veille). La page montre le restant, calculé ici depuis
 * l'échéance (fin_boot_ms), et l'heure de fin ; elle ne se redessine qu'une
 * fois par seconde, seulement si un minuteur tourne et qu'elle est devant.
 * Plusieurs minuteurs (question 4), préréglages 1, 5, 10, 15, 30 min, 1 h.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "horloge.h"

static long long menu_pour = -1;
static struct h_minuteur fiche;
static bool fiche_neuve;

static const int prereglages[] = { 60, 300, 600, 900, 1800, 3600 };
static const char *const prereglages_aff[] = { "1 min", "5 min", "10 min", "15 min", "30 min", "1 h" };

static long long restant(const struct h_minuteur *m)
{
	if (m->etat == 1)
		return h_exemple ? m->restant_ms : m->fin_boot_ms - h_boot_ms();
	if (m->etat == 2)
		return m->restant_ms;
	if (m->etat == 3)
		return 0;
	return m->duree * 1000LL;
}

static double ligne(cairo_t *cr, double y, const struct h_minuteur *m, double *menu_y)
{
	long long r = restant(m);
	char t[32], sous[160], duree[32];
	double barre = zmc.width - 2 * ZMC_MARGIN;

	h_duree_minuteur(t, sizeof(t), r);
	if (m->etat == 3)
		zmc_accent(cr);
	else if (m->etat == 0)
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
	else
		cairo_set_source_rgb(cr, 1, 1, 1);
	zmc_text_raw(cr, t, FONT_LIGHT, 44, ZMC_MARGIN - 2, y - 4, 0);
	h_duree_minuteur(duree, sizeof(duree), m->duree * 1000LL);
	if (m->etat == 1) {
		time_t fin = (time_t)(h_maintenant() + (r + 999) / 1000);
		struct tm tm;
		char quand[32];

		localtime_r(&fin, &tm);
		zt_time(quand, sizeof(quand), &tm, 1);
		snprintf(sous, sizeof(sous), ZT_("ends at %s"), quand);
	} else if (m->etat == 2) {
		snprintf(sous, sizeof(sous), "%s · %s", ZT_("paused"), duree);
	} else if (m->etat == 3) {
		snprintf(sous, sizeof(sous), "%s", ZT_("time is up"));
	} else {
		snprintf(sous, sizeof(sous), "%s", duree);
	}
	if (m->libelle[0]) {
		char tout[260];

		snprintf(tout, sizeof(tout), "%s · %s", m->libelle, sous);
		snprintf(sous, sizeof(sous), "%.159s", tout);
	}
	cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
	zmc_text_line_raw(cr, sous, FONT_REGULAR, 13, ZMC_MARGIN, y + 52, zmc.width - 2 * ZMC_MARGIN - 150);
	/* la barre du temps passé, fine, sous la ligne */
	if (m->etat == 1 || m->etat == 2) {
		double part = m->duree ? 1.0 - (double)r / (m->duree * 1000.0) : 0;

		if (part < 0)
			part = 0;
		if (part > 1)
			part = 1;
		cairo_set_source_rgb(cr, 0.22, 0.22, 0.22);
		cairo_rectangle(cr, ZMC_MARGIN, y + 74, barre, 3);
		cairo_fill(cr);
		zmc_accent(cr);
		cairo_rectangle(cr, ZMC_MARGIN, y + 74, barre * part, 3);
		cairo_fill(cr);
	}
	/* lecture ou pause, remise à zéro, une minute de plus */
	{
		double x = zmc.width - ZMC_MARGIN - 22;

		cairo_set_source_rgb(cr, 1, 1, 1);
		h_glyphe(cr, m->etat == 1 ? "pause" : "lecture", x, y + 26, 20);
		zmc_add_hit(x - 26, y, 52, 60, A_MIN_LECTURE, (int)m->id);
		if (m->etat != 0) {
			h_glyphe(cr, "zero", x - 52, y + 26, 20);
			zmc_add_hit(x - 78, y, 52, 60, A_MIN_ZERO, (int)m->id);
		}
		if (m->etat == 1 || m->etat == 2) {
			cairo_set_source_rgb(cr, 1, 1, 1);
			zmc_text_centred(cr, "+1:00", FONT_SEMIBOLD, 13, x - 104, y + 18);
			zmc_add_hit(x - 130, y, 52, 60, A_MIN_PLUS, (int)m->id);
		}
	}
	zmc_add_hit(0, y - 2, zmc.width - 150, 80, A_MIN_OUVRE, (int)m->id);
	if (m->id == menu_pour)
		*menu_y = y + 76;
	return y + 92;
}

double h_page_minuteurs(cairo_t *cr)
{
	double y, menu_y = -1;

	zmc.pivot_after = "alarms";
	y = zmc_pivot_next(cr, "timer", "stopwatch", ZMC_ACT_PIVOT, P_CHRONO);
	if (h_note_texte[0]) {
		zmc_accent(cr);
		y += zmc_text_raw(cr, h_note_texte, FONT_REGULAR, 14, ZMC_MARGIN, y, zmc.width - 2 * ZMC_MARGIN) + 10;
	}
	if (!h_etat.joint) {
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		return y + zmc_text(cr, "The alarm service does not answer: timers cannot be started for now.",
				    FONT_REGULAR, 14, ZMC_MARGIN, y, zmc.width - 2 * ZMC_MARGIN) + 20;
	}
	if (!h_n_minuteurs) {
		/* aucun minuteur : les préréglages, un toucher en lance un */
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		y += zmc_text(cr, "Tap a duration to start a timer.", FONT_REGULAR, 14, ZMC_MARGIN, y,
			      zmc.width - 2 * ZMC_MARGIN) + 14;
	}
	for (int i = 0; i < h_n_minuteurs; i++)
		y = ligne(cr, y, &h_minuteurs[i], &menu_y);
	if (!h_n_minuteurs) {
		double w = (zmc.width - 2 * ZMC_MARGIN - 2 * 8) / 3;

		for (int i = 0; i < 6; i++) {
			double x = ZMC_MARGIN + (i % 3) * (w + 8), ty = y + (i / 3) * (w * 0.6 + 8);

			zmc_accent(cr);
			cairo_rectangle(cr, x, ty, w, w * 0.6);
			cairo_fill(cr);
			cairo_set_source_rgb(cr, 1, 1, 1);
			zmc_text_raw(cr, prereglages_aff[i], FONT_SEMILIGHT, 20, x + 10, ty + w * 0.6 - 34, 0);
			zmc_add_hit(x, ty, w, w * 0.6, A_MFICHE_PRESET, -1 - i);
		}
		y += 2 * (w * 0.6 + 8) + 10;
	}
	if (menu_y >= 0) {
		static const char *const items[] = { "edit", "delete" };

		zmc_menu(cr, menu_y, items, 2, A_MIN_MENU, A_MIN_MENU_FERME);
	}
	return y + 20;
}

bool h_minuteurs_tient(int action, int arg)
{
	(void)action;
	menu_pour = arg;
	zmc_redraw();
	return true;
}

/* ---- la fiche ------------------------------------------------------------- */

void h_minuteur_nouveau(void)
{
	memset(&fiche, 0, sizeof(fiche));
	fiche.duree = 300;
	fiche_neuve = true;
	zmc_go(P_MINUTEUR, 1);
}

void h_minuteur_edite(long long id)
{
	struct h_minuteur *m = h_minuteur_par_id(id);

	if (!m)
		return;
	fiche = *m;
	fiche_neuve = false;
	if (!h_rendu)
		zmc_go(P_MINUTEUR, 1);
}

void h_minuteur_tape(const char *t)
{
	if (h_saisie != A_MFICHE_LIBELLE)
		return;
	if (!strcmp(t, "\n")) {
		h_saisie = 0;
		zmc_keyboard(false);
	} else if ((unsigned char)t[0] >= 0x20 || !strcmp(t, "\b")) {
		zmc_edit(fiche.libelle, sizeof(fiche.libelle), t);	/* au curseur (correctif 0315) */
	}
	zmc_redraw();
}

double h_page_minuteur(cairo_t *cr)
{
	double y = zmc_header(cr, fiche_neuve ? "new timer" : "edit timer");
	double w3 = (zmc.width - 2 * ZMC_MARGIN) / 3;
	const char *legendes[] = { "hours", "minutes", "seconds" };
	int v[3] = { fiche.duree / 3600, fiche.duree / 60 % 60, fiche.duree % 60 };

	/* la durée : trois nombres ; un toucher ouvre les roues (roues.c) */
	for (int i = 0; i < 3; i++) {
		char t[8];
		double x = ZMC_MARGIN + w3 * i + w3 / 2;

		snprintf(t, sizeof(t), "%02d", v[i]);
		cairo_set_source_rgb(cr, 1, 1, 1);
		zmc_text_centred(cr, t, FONT_LIGHT, 64, x, y - 6);
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		zmc_text_centred(cr, legendes[i], FONT_REGULAR, 12, x, y + 74);
		zmc_add_hit(x - w3 / 2, y - 6, w3, 100, A_MFICHE_H + i, 0);
	}
	y += 112;
	/* les préréglages */
	{
		double w = (zmc.width - 2 * ZMC_MARGIN - 5 * 6) / 6;

		for (int i = 0; i < 6; i++) {
			double x = ZMC_MARGIN + i * (w + 6);
			bool on = fiche.duree == prereglages[i];

			if (on)
				zmc_accent(cr);
			else
				cairo_set_source_rgb(cr, 0.16, 0.16, 0.16);
			cairo_rectangle(cr, x, y, w, 40);
			cairo_fill(cr);
			cairo_set_source_rgb(cr, 1, 1, 1);
			zmc_text_centred(cr, prereglages_aff[i], FONT_REGULAR, 12, x + w / 2, y + 11);
			zmc_add_hit(x, y, w, 40, A_MFICHE_PRESET, i);
		}
		y += 64;
	}
	y = zmc_textbox(cr, y, "label", fiche.libelle, h_saisie == A_MFICHE_LIBELLE, A_MFICHE_LIBELLE, 0);
	/* « démarrer » ou « enregistrer », « supprimer » : dans le pied fixe (h_pied) */
	return y + 16;
}

bool h_minuteur_fiche_neuve(void)
{
	return fiche_neuve;
}

/* crée (et lance) ou enregistre la fiche ; un minuteur en marche garde sa durée */
static void enregistre(void)
{
	char lib[300], rep[160];
	long long id = fiche.id;

	if (fiche.duree < 1) {
		h_note(ZT_("A timer needs a duration."));
		return;
	}
	h_echappe(fiche.libelle, lib, sizeof(lib));
	if (fiche_neuve || fiche.etat == 0) {
		if (!h_service_demande(rep, sizeof(rep), "timer set id=%lld|duree=%d|libelle=%s", id, fiche.duree, lib))
			goto faute;
	} else if (!h_service_demande(rep, sizeof(rep), "timer set id=%lld|libelle=%s", id, lib)) {
		goto faute;
	}
	if (fiche_neuve) {
		const char *p = strstr(rep, "id=");

		id = p ? atoll(p + 3) : 0;
		if (id)
			h_service_demande(rep, sizeof(rep), "timer start id=%lld", id);
	}
	h_service_charge();
	zmc_go(P_MINUTEURS, -1);
	return;
faute:
	{
		char t[200];

		snprintf(t, sizeof(t), "%s (%s)", ZT_("The timer was not saved"), rep);
		h_note(t);
	}
}

void h_minuteurs_action(int action, int arg)
{
	struct h_minuteur *m = action >= A_MIN_LECTURE && action <= A_MIN_OUVRE ? h_minuteur_par_id(arg) : NULL;
	char rep[160];

	switch (action) {
	case A_MIN_LECTURE:
		if (m)
			h_service_demande(rep, sizeof(rep), "timer %s id=%d", m->etat == 1 ? "pause" : "start", arg);
		h_service_charge();
		break;
	case A_MIN_ZERO:
		h_service_demande(rep, sizeof(rep), "timer reset id=%d", arg);
		h_service_charge();
		break;
	case A_MIN_PLUS:
		h_service_demande(rep, sizeof(rep), "timer add id=%d|s=60", arg);
		h_service_charge();
		break;
	case A_MIN_OUVRE:
		h_minuteur_edite(arg);
		break;
	case A_MIN_AJOUTE:
		h_minuteur_nouveau();
		break;
	case A_MIN_MENU: {
		long long id = menu_pour;

		menu_pour = -1;
		if (arg == 0)
			h_minuteur_edite(id);
		else if (h_service_demande(rep, sizeof(rep), "timer delete id=%lld", id))
			h_service_charge();
		break;
	}
	case A_MIN_MENU_FERME:
		menu_pour = -1;
		break;
	case A_MFICHE_H:
	case A_MFICHE_M:
	case A_MFICHE_S:
		h_planche(PL_MH + (action - A_MFICHE_H));
		break;
	case A_MFICHE_PRESET:
		if (arg < 0) {
			/* depuis l'onglet vide : un préréglage lance tout de suite un minuteur */
			memset(&fiche, 0, sizeof(fiche));
			fiche.duree = prereglages[-1 - arg];
			fiche_neuve = true;
			enregistre();
		} else {
			fiche.duree = prereglages[arg];
		}
		break;
	case A_MFICHE_LIBELLE:
		h_saisie = A_MFICHE_LIBELLE;
		zmc_keyboard(true);
		break;
	case A_MFICHE_ENREGISTRE:
		if (h_saisie) {
			h_saisie = 0;
			zmc_keyboard(false);
		}
		enregistre();
		break;
	case A_MFICHE_SUPPRIME:
		if (h_service_demande(rep, sizeof(rep), "timer delete id=%lld", fiche.id)) {
			h_service_charge();
			zmc_go(P_MINUTEURS, -1);
		}
		break;
	}
}

struct h_minuteur *h_fiche_minuteur(void)
{
	return &fiche;
}

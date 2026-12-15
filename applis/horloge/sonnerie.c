// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/horloge : la page de sonnerie (« zthorloge --sonnerie »),
 * montrée par ztMETRO au-dessus du verrouillage quand zalarmd envoie
 * « alarm_screen ».
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Très simple, comme celle de KClock : l'heure en très grand, ce qui sonne,
 * deux grands boutons. Rien d'autre ne la ferme (décision de x13alx : Power et
 * volume coupent seulement le son). Elle ne bouge qu'une fois par minute.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "horloge.h"

/* ce qui sonne en premier : 'a' ou 'm' et son id, d'après « a3,m1 » ; faux si rien */
static bool premier(char *type, long long *id)
{
	const char *s = h_etat.sonne;

	if ((s[0] != 'a' && s[0] != 'm') || !s[1])
		return false;
	*type = s[0];
	*id = atoll(s + 1);
	return *id > 0;
}

static int combien(void)
{
	int n = 0;

	for (const char *p = h_etat.sonne; *p; p++)
		n += *p == 'a' || *p == 'm';
	return n;
}

double h_page_sonnerie(cairo_t *cr)
{
	time_t t = h_maintenant();
	struct tm tm;
	char heure[32], ampm[8], quoi[160] = "", type = 0;
	long long id = 0;
	double cx = zmc.width / 2, y = 120, bas = zmc.height - zmc.safe_bottom - 40;
	double bw = zmc.width - 2 * ZMC_MARGIN;
	const struct h_alarme *a = NULL;
	const struct h_minuteur *m = NULL;

	localtime_r(&t, &tm);
	zt_time(heure, sizeof(heure), &tm, 0);
	snprintf(ampm, sizeof(ampm), "%s", zt_ampm_of(&tm));
	if (premier(&type, &id)) {
		if (type == 'a')
			a = h_alarme_par_id(id);
		else
			m = h_minuteur_par_id(id);
	}
	cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
	zmc_text_centred(cr, a ? "ALARM" : m ? "TIMER" : "CLOCK", FONT_SEMIBOLD, 13, cx, y - 40);
	cairo_set_source_rgb(cr, 1, 1, 1);
	zmc_text_centred(cr, heure, FONT_LIGHT, 110, cx, y);
	if (ampm[0])
		zmc_text_centred(cr, ampm, FONT_SEMILIGHT, 28, cx, y + 140);
	y += ampm[0] ? 190 : 160;
	if (a)
		snprintf(quoi, sizeof(quoi), "%s", a->libelle[0] ? a->libelle : ZT_("Alarm"));
	else if (m)
		snprintf(quoi, sizeof(quoi), "%s", m->libelle[0] ? m->libelle : ZT_("Time is up"));
	zmc_accent(cr);
	zmc_text_centred(cr, quoi, FONT_SEMILIGHT, 30, cx, y);
	y += 46;
	if (combien() > 1) {
		char t2[64];

		snprintf(t2, sizeof(t2), ZT_("and %d more"), combien() - 1);
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		zmc_text_centred(cr, t2, FONT_REGULAR, 14, cx, y);
	}
	/* les deux boutons, en bas, larges : faciles à toucher au réveil */
	if (a && a->report)
		zmc_button(cr, ZMC_MARGIN, bas - 140, bw, "snooze", A_SON_REPETE, 0);
	else if (m)
		zmc_button(cr, ZMC_MARGIN, bas - 140, bw, "restart", A_SON_RELANCE, 0);
	zmc_button(cr, ZMC_MARGIN, bas - 70, bw, "stop", A_SON_ARRETE, 0);
	return zmc.height;
}

void h_sonnerie_action(int action, int arg)
{
	char type = 0, rep[160];
	long long id = 0;

	(void)arg;
	if (!premier(&type, &id))
		return;
	if (action == A_SON_ARRETE)
		h_service_demande(rep, sizeof(rep), type == 'a' ? "stop id=%lld" : "timer stop id=%lld", id);
	else if (action == A_SON_REPETE && type == 'a')
		h_service_demande(rep, sizeof(rep), "snooze id=%lld", id);
	else if (action == A_SON_RELANCE && type == 'm')
		h_service_demande(rep, sizeof(rep), "timer start id=%lld", id);
	h_rafraichit();
}

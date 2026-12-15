// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zalarmd, calcul des échéances à heure murale. Aucun état, aucune horloge
 * lue ici : « maintenant » est donné par l'appelant, le fuseau est celui du
 * processus (tzset). C'est ce qui rend ce fichier essayable au banc.
 *
 * Écarts voulus avec KClock (alarm.cpp l.389-421) : l'heure d'été est
 * traitée (heure qui n'existe pas, heure doublée), et le report est une
 * échéance absolue.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <time.h>

#include "zalarmd.h"

/* ce que l'horloge locale affiche à l'instant t, compté comme si c'était de l'UTC */
static long long affiche(time_t t)
{
	struct tm tm;

	localtime_r(&t, &tm);
	return (long long)timegm(&tm);
}

/*
 * L'instant UTC où l'horloge locale affiche cette date et cette heure.
 * - Heure qui n'existe pas (passage à l'heure d'été) : la même heure
 *   décalée après le saut (02:30 devient 03:30).
 * - Heure doublée (retour à l'heure d'hiver) : la première des deux.
 * Rend 0 si la date ne se calcule pas.
 */
long long za_instant_local(int an, int mois, int jour, int heure, int minute)
{
	static const int pas[] = { 7200, 3600, 1800 };
	struct tm tm = {
		.tm_year = an - 1900, .tm_mon = mois - 1, .tm_mday = jour,
		.tm_hour = heure, .tm_min = minute, .tm_isdst = -1,
	};
	struct tm brut = tm;
	long long voulu, ecart;
	time_t t;

	brut.tm_isdst = 0;
	voulu = (long long)timegm(&brut);
	t = mktime(&tm);
	if (t == (time_t)-1)
		return 0;
	/* mktime a pu choisir le côté d'avant le saut : on prend celui d'après */
	ecart = voulu - affiche(t);
	if (ecart > 0)
		t += ecart;
	if (affiche(t) != voulu)
		return (long long)t;	/* heure qui n'existe pas */
	for (unsigned i = 0; i < sizeof(pas) / sizeof(pas[0]); i++)
		if (affiche(t - pas[i]) == voulu)
			return (long long)t - pas[i];
	return (long long)t;
}

bool za_date_valide(int date)
{
	struct tm tm = {
		.tm_year = date / 10000 - 1900, .tm_mon = date / 100 % 100 - 1,
		.tm_mday = date % 100, .tm_hour = 12, .tm_isdst = -1,
	};

	if (date < 19700101 || date > 99991231)
		return false;
	if (mktime(&tm) == (time_t)-1)
		return false;
	return tm.tm_year == date / 10000 - 1900 && tm.tm_mon == date / 100 % 100 - 1
		&& tm.tm_mday == date % 100;
}

/*
 * La première occurrence strictement après « base », ou 0.
 * date non nulle : ce jour-là seulement. Sinon les jours du masque (bit 0 =
 * lundi), ou tous les jours si le masque est nul.
 */
long long za_occurrence_apres(int heure, int minute, int jours, int date, long long base)
{
	time_t tb = (time_t)base;
	struct tm depart;
	long long t;

	if (date) {
		t = za_instant_local(date / 10000, date / 100 % 100, date % 100, heure, minute);
		return t > base ? t : 0;
	}
	localtime_r(&tb, &depart);
	for (int k = 0; k <= 8; k++) {
		struct tm j = {
			.tm_year = depart.tm_year, .tm_mon = depart.tm_mon,
			.tm_mday = depart.tm_mday + k, .tm_hour = 12, .tm_isdst = -1,
		};

		if (mktime(&j) == (time_t)-1)
			continue;
		if (jours && !(jours & (1 << ((j.tm_wday + 6) % 7))))
			continue;
		t = za_instant_local(j.tm_year + 1900, j.tm_mon + 1, j.tm_mday, heure, minute);
		if (t > base)
			return t;
	}
	return 0;
}

/*
 * L'heure a reculé : les repères d'une alarme restés dans le futur sont
 * ramenés à « maintenant », pour que les occurrences redevenues futures ne
 * soient pas sautées. Un recul de moins de 10 min (une synchronisation qui
 * corrige l'heure juste après la sonnerie) ne fait pas resonner l'alarme.
 * Rend vrai si l'alarme a changé (à écrire en base).
 */
bool za_recale(struct za_alarme *a, long long maintenant)
{
	bool change = false;

	if (a->arme_le > maintenant) {
		a->arme_le = maintenant;
		change = true;
	}
	if (a->traite_le - maintenant >= ZA_MANQUE_S) {
		a->traite_le = maintenant;
		change = true;
	}
	return change;
}

/*
 * La prochaine occurrence régulière (hors report) qui reste à traiter, ou 0.
 * - Alarme d'une fois : la première occurrence après l'armement, tant
 *   qu'elle n'a pas été traitée.
 * - Alarme répétée : la première après la dernière traitée.
 */
long long za_occurrence_reguliere(const struct za_alarme *a)
{
	long long base, p;

	if (!a->active)
		return 0;
	if (!a->jours) {
		p = za_occurrence_apres(a->heure, a->minute, 0, a->date, a->arme_le);
		return (p && a->traite_le >= p) ? 0 : p;
	}
	base = a->arme_le > a->traite_le ? a->arme_le : a->traite_le;
	return za_occurrence_apres(a->heure, a->minute, a->jours, 0, base);
}

/* La prochaine sonnerie, report compris, ou 0. */
long long za_prochaine(const struct za_alarme *a)
{
	long long p = za_occurrence_reguliere(a);

	if (!a->active)
		return 0;
	if (a->report_le && (!p || a->report_le < p))
		p = a->report_le;
	return p;
}

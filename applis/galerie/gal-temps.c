// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Galerie : dates. La base range une heure « vécue » : celle de la montre au
 * moment de la prise de vue, en secondes comme si elle était en UTC. Une
 * photo de voyage reste ainsi à l'heure où elle a été prise.
 *
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "gal.h"

#include <string.h>
#include <time.h>

/* Jours depuis 1970-01-01 d'une date du calendrier grégorien. */
static int64_t jours(int an, int mois, int jour)
{
	int64_t a = an - (mois <= 2);
	int64_t ere = (a >= 0 ? a : a - 399) / 400;
	int64_t ae = a - ere * 400;
	int64_t ja = (153 * (mois + (mois > 2 ? -3 : 9)) + 2) / 5 + jour - 1;
	int64_t je = ae * 365 + ae / 4 - ae / 100 + ja;

	return ere * 146097 + je - 719468;
}

int64_t gal_civil(int an, int mois, int jour, int h, int mi, int s)
{
	return jours(an, mois, jour) * 86400 + h * 3600 + mi * 60 + s;
}

void gal_civil_inverse(int64_t t, int *an, int *mois, int *jour, int *h, int *mi, int *s)
{
	int64_t j = t / 86400, r = t % 86400;
	int64_t ere, je, ae, a, ja, mp;

	if (r < 0) {
		r += 86400;
		j--;
	}
	j += 719468;
	ere = (j >= 0 ? j : j - 146096) / 146097;
	je = j - ere * 146097;
	ae = (je - je / 1460 + je / 36524 - je / 146096) / 365;
	a = ae + ere * 400;
	ja = je - (365 * ae + ae / 4 - ae / 100);
	mp = (5 * ja + 2) / 153;
	if (jour)
		*jour = (int)(ja - (153 * mp + 2) / 5 + 1);
	if (mois)
		*mois = (int)(mp < 10 ? mp + 3 : mp - 9);
	if (an)
		*an = (int)(a + (mp >= 10));
	if (h)
		*h = (int)(r / 3600);
	if (mi)
		*mi = (int)(r % 3600 / 60);
	if (s)
		*s = (int)(r % 60);
}

int64_t gal_local(int64_t utc)
{
	time_t t = (time_t)utc;
	struct tm tm;

	if (!localtime_r(&t, &tm))
		return utc;
	return gal_civil(tm.tm_year + 1900, tm.tm_mon + 1, tm.tm_mday, tm.tm_hour, tm.tm_min,
		tm.tm_sec);
}

int gal_mois(int64_t vecu)
{
	int an, mois;

	gal_civil_inverse(vecu, &an, &mois, NULL, NULL, NULL, NULL);
	return an * 100 + mois;
}

static int chiffres(const char *p, int n)
{
	int v = 0;

	for (int i = 0; i < n; i++) {
		if (p[i] < '0' || p[i] > '9')
			return -1;
		v = v * 10 + (p[i] - '0');
	}
	return v;
}

static bool est_chiffre(char c)
{
	return c >= '0' && c <= '9';
}

/* Un groupe de 8 chiffres (AAAAMMJJ) ou de 6 (AAMMJJ, ztCamera), puis un
 * séparateur, puis 6 chiffres (HHMMSS) ; le tout bordé de non-chiffres. */
int64_t gal_date_du_nom(const char *nom, size_t n)
{
	for (size_t i = 0; i < n; i++) {
		size_t j = i;
		int an, mois, jour, h, mi, s, long_date;

		if (!est_chiffre(nom[i]) || (i > 0 && est_chiffre(nom[i - 1])))
			continue;
		while (j < n && est_chiffre(nom[j]))
			j++;
		long_date = (int)(j - i);
		if ((long_date != 8 && long_date != 6) || j + 7 > n)
			continue;
		if (nom[j] != '_' && nom[j] != '-' && nom[j] != ' ')
			continue;
		if (j + 7 < n && est_chiffre(nom[j + 7]))
			continue;
		if (long_date == 8) {
			an = chiffres(nom + i, 4);
			mois = chiffres(nom + i + 4, 2);
			jour = chiffres(nom + i + 6, 2);
		} else {
			an = 2000 + chiffres(nom + i, 2);
			mois = chiffres(nom + i + 2, 2);
			jour = chiffres(nom + i + 4, 2);
		}
		h = chiffres(nom + j + 1, 2);
		mi = chiffres(nom + j + 3, 2);
		s = chiffres(nom + j + 5, 2);
		if (h < 0 || mi < 0 || s < 0 || an < 1990 || an > 2099 || mois < 1 || mois > 12
				|| jour < 1 || jour > 31 || h > 23 || mi > 59 || s > 60)
			continue;
		return gal_civil(an, mois, jour, h, mi, s);
	}
	return 0;
}

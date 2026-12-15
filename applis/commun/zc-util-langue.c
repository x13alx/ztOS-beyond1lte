// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : les petits utilitaires qui parlent la langue (voir
 * zc-util.h) : taille lisible, date relative, durée. Ils passent par ztlang,
 * qui est dans le cœur : un démon lié sans le cœur ne les appelle pas (le
 * reste de zc-util.h est dans zc-util.c, sans le cœur).
 * Clés anglaises nouvelles : "just now", "%d min ago", "yesterday" (leur
 * traduction est demandée au shell 3, dans commun/langue-*.h).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <string.h>
#include "ztlang.h"
#include "zc-util.h"

/* Le séparateur décimal : la virgule, sauf en anglais */
static char virgule(void)
{
	return zt_lang_english() ? '.' : ',';
}

/* Unités en base 1024, comme les tailles de Windows Phone ; « o » en
 * français, « B » ailleurs. Une décimale sous 100, aucune au-dessus ; une
 * décimale nulle ne s'écrit pas (« 2 Mo »). */
void zc_taille_lisible(char *sortie, size_t n, uint64_t octets)
{
	static const char *const fr[] = { "o", "Ko", "Mo", "Go", "To" };
	static const char *const autre[] = { "B", "KB", "MB", "GB", "TB" };
	if (!sortie || n == 0)
		return;
	const char *const *u = zt_lang() == ZT_FR ? fr : autre;
	if (octets < 1024) {
		snprintf(sortie, n, "%u %s", (unsigned)octets, u[0]);
		return;
	}
	/* jamais quatre chiffres : 1000 Ko et plus s'écrivent en Mo (« 1 Mo ») */
	int rang = 1;
	uint64_t div = 1024;
	while (rang < 4 && octets / div >= 1000) {
		div *= 1024;
		rang++;
	}
	/* en dixièmes, arrondis, sans flottant ni débordement */
	uint64_t dixiemes = octets / div * 10 + ((octets % div) * 10 + div / 2) / div;
	if (dixiemes >= 1000)
		snprintf(sortie, n, "%llu %s", (unsigned long long)((dixiemes + 5) / 10), u[rang]);
	else if (dixiemes % 10 == 0)
		snprintf(sortie, n, "%llu %s", (unsigned long long)(dixiemes / 10), u[rang]);
	else
		snprintf(sortie, n, "%llu%c%u %s", (unsigned long long)(dixiemes / 10), virgule(),
			(unsigned)(dixiemes % 10), u[rang]);
}

void zc_duree(char *sortie, size_t n, int64_t secondes)
{
	if (!sortie || n == 0)
		return;
	if (secondes < 0)
		secondes = 0;
	long long h = secondes / 3600, m = secondes / 60 % 60, s = secondes % 60;
	if (h)
		snprintf(sortie, n, "%lld:%02lld:%02lld", h, m, s);
	else
		snprintf(sortie, n, "%lld:%02lld", m, s);
}

/* jours entre deux dates du calendrier local (b - a) */
static long jours_entre(const struct tm *a, const struct tm *b)
{
	struct tm x = *a, y = *b;
	x.tm_hour = y.tm_hour = 12;
	x.tm_min = y.tm_min = x.tm_sec = y.tm_sec = 0;
	x.tm_isdst = y.tm_isdst = -1;
	double d = difftime(mktime(&y), mktime(&x));
	return (long)(d / 86400.0 + (d < 0 ? -0.5 : 0.5));
}

void zc_date_relative(char *sortie, size_t n, time_t quand, time_t maintenant)
{
	if (!sortie || n == 0)
		return;
	sortie[0] = '\0';
	struct tm q, m;
	if (!localtime_r(&quand, &q) || !localtime_r(&maintenant, &m))
		return;
	double ecart = difftime(maintenant, quand);
	long jours = jours_entre(&q, &m);

	if (ecart >= -60 && ecart < 60) {
		snprintf(sortie, n, "%s", ZT_("just now"));
		return;
	}
	if (ecart > 0 && ecart < 3600) {
		snprintf(sortie, n, ZT_("%d min ago"), (int)(ecart / 60));
		return;
	}
	if (jours == 0) {               /* aujourd'hui (passé ou à venir) : l'heure */
		zt_time(sortie, n, &q, 1);
		return;
	}
	if (jours == 1) {
		snprintf(sortie, n, "%s", ZT_("yesterday"));
		return;
	}
	if (jours > 1 && jours < 7) {
		zt_strftime(sortie, n, "%A", &q);
		return;
	}
	/* « 3 déc. », « Dec 3 », « 3. Dez. » ; l'année si ce n'est pas celle-ci */
	const char *f;
	bool annee = q.tm_year != m.tm_year;
	switch (zt_lang()) {
	case ZT_EN: f = annee ? "%b %-d, %Y" : "%b %-d"; break;
	case ZT_DE: f = annee ? "%-d. %b %Y" : "%-d. %b"; break;
	default:    f = annee ? "%-d %b %Y" : "%-d %b"; break;
	}
	zt_strftime(sortie, n, f, &q);
}

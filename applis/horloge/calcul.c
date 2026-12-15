// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/horloge : les calculs, sans écran (essayés au banc).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Chronomètre : le principe de KClock (aucun processus appli fermée : un
 * cumul et un instant de départ gardés), corrigé par CLOCK_BOOTTIME et le
 * boot_id (etude-06-horloge.md 3.4) : juste malgré un saut d'heure et la
 * veille ; l'heure murale ne sert qu'après un redémarrage du téléphone.
 */
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "horloge.h"

long long h_chrono_ms(const struct h_chrono *c, long long boot_ms, const char *boot_id, long long utc_ms)
{
	long long en_cours = 0;

	if (c->etat != 1)
		return c->cumul_ms;
	if (boot_id[0] && !strcmp(boot_id, c->demarrage))
		en_cours = boot_ms - c->depart_boot_ms;
	else
		en_cours = utc_ms - c->depart_utc_ms;	/* le téléphone a redémarré */
	return c->cumul_ms + (en_cours > 0 ? en_cours : 0);
}

void h_duree_chrono(char *out, size_t n, long long ms)
{
	long long cs = ms / 10, s = cs / 100, min = s / 60, h = min / 60;

	if (ms < 0)
		cs = s = min = h = 0;
	if (h)
		snprintf(out, n, "%lld:%02lld:%02lld,%02lld", h, min % 60, s % 60, cs % 100);
	else
		snprintf(out, n, "%02lld:%02lld,%02lld", min, s % 60, cs % 100);
}

void h_duree_minuteur(char *out, size_t n, long long ms)
{
	long long s = ms <= 0 ? 0 : (ms + 999) / 1000;

	if (s >= 3600)
		snprintf(out, n, "%lld:%02lld:%02lld", s / 3600, s / 60 % 60, s % 60);
	else
		snprintf(out, n, "%lld:%02lld", s / 60, s % 60);
}

void h_dans(char *out, size_t n, long long secondes)
{
	long long min = (secondes + 59) / 60, h = min / 60, j = h / 24;

	if (secondes < 60)
		snprintf(out, n, "%s", ZT_("in less than a minute"));
	else if (j >= 1)
		snprintf(out, n, ZT_("in %lld d %lld h"), j, h % 24);
	else if (h >= 1)
		snprintf(out, n, ZT_("in %lld h %lld min"), h, min % 60);
	else
		snprintf(out, n, ZT_("in %lld min"), min);
}

void h_jours_texte(char *out, size_t n, int jours, int date)
{
	static const char *const courts[] = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" };
	size_t l = 0;

	out[0] = 0;
	if (date) {
		snprintf(out, n, "%02d/%02d/%04d", date % 100, date / 100 % 100, date / 10000);
		return;
	}
	if (jours == 0) {
		snprintf(out, n, "%s", ZT_("only once"));
		return;
	}
	if (jours == 127) {
		snprintf(out, n, "%s", ZT_("every day"));
		return;
	}
	if (jours == 31) {
		snprintf(out, n, "%s", ZT_("weekdays"));
		return;
	}
	if (jours == 96) {
		snprintf(out, n, "%s", ZT_("weekends"));
		return;
	}
	for (int i = 0; i < 7 && l + 8 < n; i++)
		if (jours & (1 << i))
			l += (size_t)snprintf(out + l, n - l, "%s%s", l ? ", " : "", ZT_(courts[i]));
}

/* le jour (an, jour de l'année) comparé : -1 hier, 0, 1 demain */
static int jour_relatif(const struct tm *la, const struct tm *ici)
{
	if (la->tm_year != ici->tm_year)
		return la->tm_year < ici->tm_year ? -1 : 1;
	return la->tm_yday < ici->tm_yday ? -1 : la->tm_yday > ici->tm_yday ? 1 : 0;
}

/*
 * L'heure à `tz` pour l'instant t. Le fuseau du processus est changé le temps
 * du calcul puis remis : à n'appeler que du fil principal (aucune liste du
 * cœur ne dessine ces lignes sur son fil).
 */
bool h_fuseau_heure(const char *tz, time_t t, int *h, int *m, int *ecart_min, int *jour)
{
	const char *avant = getenv("TZ");
	char garde[128] = "";
	struct tm la, ici;
	char chemin[160];
	FILE *f;

	if (!tz[0] || strstr(tz, "..") || tz[0] == '/')
		return false;
	snprintf(chemin, sizeof(chemin), "/usr/share/zoneinfo/%s", tz);
	f = fopen(chemin, "r");
	if (!f)
		return false;
	fclose(f);
	localtime_r(&t, &ici);
	if (avant)
		snprintf(garde, sizeof(garde), "%s", avant);
	setenv("TZ", tz, 1);
	tzset();
	localtime_r(&t, &la);
	if (avant)
		setenv("TZ", garde, 1);
	else
		unsetenv("TZ");
	tzset();
	*h = la.tm_hour;
	*m = la.tm_min;
	*ecart_min = (int)((la.tm_gmtoff - ici.tm_gmtoff) / 60);
	*jour = jour_relatif(&la, &ici);
	return true;
}

void h_ecart_texte(char *out, size_t n, int ecart_min, int jour)
{
	const char *quand = jour < 0 ? ZT_("yesterday") : jour > 0 ? ZT_("tomorrow") : ZT_("today");
	int a = abs(ecart_min);

	if (!ecart_min)
		snprintf(out, n, "%s, %s", quand, ZT_("same time"));
	else if (a % 60)
		snprintf(out, n, "%s, %c%d h %02d", quand, ecart_min < 0 ? '-' : '+', a / 60, a % 60);
	else
		snprintf(out, n, "%s, %c%d h", quand, ecart_min < 0 ? '-' : '+', a / 60);
}

/* minuscules, sans accents courants : pour chercher une ville */
void h_plier(char *out, size_t n, const char *s)
{
	static const struct { const char *de, *vers; } table[] = {
		{ "à", "a" }, { "â", "a" }, { "ä", "a" }, { "á", "a" }, { "ã", "a" }, { "å", "a" },
		{ "ç", "c" }, { "é", "e" }, { "è", "e" }, { "ê", "e" }, { "ë", "e" }, { "í", "i" },
		{ "î", "i" }, { "ï", "i" }, { "ñ", "n" }, { "ó", "o" }, { "ô", "o" }, { "ö", "o" },
		{ "õ", "o" }, { "ú", "u" }, { "ù", "u" }, { "û", "u" }, { "ü", "u" }, { "ÿ", "y" },
		{ "É", "e" }, { "È", "e" }, { "Ê", "e" }, { "À", "a" }, { "Ç", "c" }, { "Ô", "o" },
		{ "œ", "oe" }, { "æ", "ae" }, { "ß", "ss" }, { "_", " " },
	};
	size_t o = 0;

	while (*s && o + 3 < n) {
		bool fait = false;

		for (size_t i = 0; i < sizeof(table) / sizeof(table[0]) && !fait; i++) {
			size_t l = strlen(table[i].de);

			if (!strncmp(s, table[i].de, l)) {
				o += (size_t)snprintf(out + o, n - o, "%s", table[i].vers);
				s += l;
				fait = true;
			}
		}
		if (!fait)
			out[o++] = (char)tolower((unsigned char)*s++);
	}
	out[o < n ? o : n - 1] = 0;
}

/* les tours le plus court et le plus long (-1 s'il y a moins de trois tours) */
void h_meilleur_pire(const struct h_chrono *c, int *meilleur, int *pire)
{
	long long mieux = -1, moins = -1;

	*meilleur = *pire = -1;
	if (c->n_tours < 3)
		return;
	for (int i = 0; i < c->n_tours; i++) {
		long long d = c->tours[i] - (i ? c->tours[i - 1] : 0);

		if (mieux < 0 || d < mieux) {
			mieux = d;
			*meilleur = i;
		}
		if (moins < 0 || d > moins) {
			moins = d;
			*pire = i;
		}
	}
}

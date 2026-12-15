// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zct : la forme normalisée d'un numéro (la « clé » des jointures), le pliage
 * d'un texte pour le tri et la recherche, et les petits outils de texte.
 * Calcul pur : aucun accès à la base ni au disque.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <ctype.h>
#include <string.h>
#include <strings.h>

#include "zct-interne.h"
#include "zc-util.h"

/* ---- UTF-8 ---------------------------------------------------------------- */

/* Longueur de la séquence valide qui commence en s (1 à 4), 0 si invalide. */
static int utf8_long(const unsigned char *s)
{
	if (s[0] < 0x80)
		return 1;
	if (s[0] >= 0xc2 && s[0] <= 0xdf)
		return (s[1] & 0xc0) == 0x80 ? 2 : 0;
	if (s[0] >= 0xe0 && s[0] <= 0xef) {
		if ((s[1] & 0xc0) != 0x80 || (s[2] & 0xc0) != 0x80)
			return 0;
		if (s[0] == 0xe0 && s[1] < 0xa0)
			return 0;	/* forme trop longue */
		if (s[0] == 0xed && s[1] > 0x9f)
			return 0;	/* demi-codets */
		return 3;
	}
	if (s[0] >= 0xf0 && s[0] <= 0xf4) {
		if ((s[1] & 0xc0) != 0x80 || (s[2] & 0xc0) != 0x80 || (s[3] & 0xc0) != 0x80)
			return 0;
		if (s[0] == 0xf0 && s[1] < 0x90)
			return 0;
		if (s[0] == 0xf4 && s[1] > 0x8f)
			return 0;
		return 4;
	}
	return 0;
}

bool zct_utf8_valide(const char *s)
{
	const unsigned char *p = (const unsigned char *)s;
	while (*p) {
		int n = utf8_long(p);
		if (!n)
			return false;
		p += n;
	}
	return true;
}

int zct_utf8_reparer(char *out, size_t n, const char *s)
{
	const unsigned char *p = (const unsigned char *)s;
	size_t o = 0;
	int remplaces = 0;
	if (!n)
		return 0;
	while (*p) {
		int l = utf8_long(p);
		if (l) {
			if (o + (size_t)l >= n)
				break;
			memcpy(out + o, p, (size_t)l);
			o += (size_t)l;
			p += l;
		} else {
			if (o + 3 >= n)
				break;
			memcpy(out + o, "\xef\xbf\xbd", 3);	/* U+FFFD */
			o += 3;
			p++;
			remplaces++;
		}
	}
	out[o] = 0;
	return remplaces;
}

/* ---- indicatifs ----------------------------------------------------------- */

/* pays, MCC, indicatif, et si un numéro national commence par un « 0 » qui
 * tombe à l'international. Les pays que le projet peut rencontrer ; un pays
 * absent donne "", donc le repli sur les neuf derniers chiffres. */
static const struct { const char *pays, *mcc, *indicatif; bool zero; } pays[] = {
	{ "FR", "208", "33", true },  { "BE", "206", "32", true },  { "CH", "228", "41", true },
	{ "LU", "270", "352", false }, { "DE", "262", "49", true },  { "GB", "234", "44", true },
	{ "GB", "235", "44", true },  { "IE", "272", "353", true }, { "NL", "204", "31", true },
	{ "ES", "214", "34", false }, { "PT", "268", "351", false }, { "IT", "222", "39", false },
	{ "AT", "232", "43", true },  { "DK", "238", "45", false }, { "SE", "240", "46", true },
	{ "NO", "242", "47", false }, { "FI", "244", "358", true }, { "PL", "260", "48", false },
	{ "CZ", "230", "420", false }, { "GR", "202", "30", false }, { "RO", "226", "40", true },
	{ "HU", "216", "36", false }, { "UA", "255", "380", true }, { "TR", "286", "90", true },
	{ "US", "310", "1", false },  { "US", "311", "1", false },  { "CA", "302", "1", false },
	{ "MX", "334", "52", false }, { "BR", "724", "55", true },  { "MA", "604", "212", true },
	{ "DZ", "603", "213", true }, { "TN", "605", "216", false }, { "SN", "608", "221", false },
	{ "CI", "612", "225", false }, { "JP", "440", "81", true },  { "CN", "460", "86", true },
	{ "IN", "404", "91", true },  { "AU", "505", "61", true },  { "NZ", "530", "64", true },
	{ "LK", "413", "94", true },  { "UZ", "434", "998", false }, { "MC", "212", "377", false },
};
#define N_PAYS (sizeof(pays) / sizeof(pays[0]))

const char *zct_indicatif_de(const char *s)
{
	char iso[3] = "";
	if (!s || !s[0])
		return "";
	if (strlen(s) >= 3 && isdigit((unsigned char)s[0]) && isdigit((unsigned char)s[1]) &&
			isdigit((unsigned char)s[2])) {
		for (size_t i = 0; i < N_PAYS; i++)
			if (!strncmp(pays[i].mcc, s, 3))
				return pays[i].indicatif;
		return "";
	}
	const char *bas = strchr(s, '_');	/* « fr_FR.UTF-8 » : le pays est après le tiret bas */
	const char *d = bas ? bas + 1 : s;
	if (!isalpha((unsigned char)d[0]) || !isalpha((unsigned char)d[1]) || isalpha((unsigned char)d[2]))
		return "";
	iso[0] = (char)toupper((unsigned char)d[0]);
	iso[1] = (char)toupper((unsigned char)d[1]);
	for (size_t i = 0; i < N_PAYS; i++)
		if (!strcmp(pays[i].pays, iso))
			return pays[i].indicatif;
	return "";
}

static bool zero_national(const char *indicatif)
{
	for (size_t i = 0; i < N_PAYS; i++)
		if (!strcmp(pays[i].indicatif, indicatif))
			return pays[i].zero;
	return false;
}

/* ---- la clé ---------------------------------------------------------------- */

static bool de_numero(unsigned char c)
{
	return isdigit(c) || c == '+' || c == '*' || c == '#' || c == ' ' || c == '(' || c == ')' ||
		c == '-' || c == '.' || c == '/' || c == '\t';
}

void zct_cle(char out[ZCT_CLE], const char *numero, const char *indicatif)
{
	char d[40];
	size_t nd = 0;
	bool inter = false, service = false, vu = false;
	const char *p;

	out[0] = 0;
	if (!numero)
		return;
	if (!indicatif)
		indicatif = "";
	/* 1. un expéditeur en lettres (« Banque ») est son nom entier, plié */
	for (p = numero; *p; p++) {
		if (!de_numero((unsigned char)*p)) {
			/* préfixe « a: », que rien d'autre ne produit : un expéditeur nommé
			 * « C:17 » ou « 9:612345678 » ne prend jamais la clé d'un numéro (revue
			 * du shell 2, défaut 1 : usurpation d'une fiche) */
			char plie[ZCT_CLE - 2];
			zc_plier(plie, sizeof(plie), numero);
			snprintf(out, ZCT_CLE, "a:%s", plie);
			return;
		}
		if (*p == '*' || *p == '#')
			service = true;
	}
	/* un code de service (*123#) : tel quel, à part */
	if (service) {
		size_t o = 0;
		out[o++] = 's';
		out[o++] = ':';
		for (p = numero; *p && o + 1 < ZCT_CLE; p++)
			if (isdigit((unsigned char)*p) || *p == '*' || *p == '#' || *p == '+')
				out[o++] = *p;
		out[o] = 0;
		return;
	}
	/* 2. les chiffres ; « + » ou « 00 » en tête : international */
	for (p = numero; *p && nd + 1 < sizeof(d); p++) {
		if (*p == '+' && !vu) {
			inter = true;
			vu = true;
		} else if (isdigit((unsigned char)*p)) {
			/* « +33 (0)6… » : ce zéro-là ne se compose pas */
			if (inter && *p == '0' && p > numero && p[-1] == '(' && p[1] == ')')
				continue;
			d[nd++] = *p;
			vu = true;
		}
	}
	d[nd] = 0;
	const char *c = d;
	if (!inter && nd > 2 && d[0] == '0' && d[1] == '0') {
		inter = true;
		c = d + 2;
		nd -= 2;
	}
	if (!nd)
		return;
	/* 4. un numéro court (15, 112, 3xxx) ne se confond avec la fin d'aucun autre */
	if (nd < 7 && !inter) {
		snprintf(out, ZCT_CLE, "c:%s", c);
		return;
	}
	/* pays inconnu : la règle de la 0.5, les neuf derniers chiffres */
	if (!indicatif[0]) {
		if (nd >= 9)
			snprintf(out, ZCT_CLE, "9:%s", c + nd - 9);
		else
			snprintf(out, ZCT_CLE, "%s", c);
		return;
	}
	if (inter) {
		snprintf(out, ZCT_CLE, "%s", c);
		return;
	}
	/* 3. un numéro national prend l'indicatif du pays */
	bool zero = zero_national(indicatif);
	size_t li = strlen(indicatif);
	if (zero && c[0] == '0')
		snprintf(out, ZCT_CLE, "%s%s", indicatif, c + 1);
	else if (!strncmp(c, indicatif, li) && nd >= (zero ? 10u : 11u))
		snprintf(out, ZCT_CLE, "%s", c);	/* international écrit sans « + » */
	else
		snprintf(out, ZCT_CLE, "%s%s", indicatif, c);
}

bool zct_composable(const char *numero)
{
	bool un = false;
	if (!numero)
		return false;
	for (const char *p = numero; *p; p++) {
		unsigned char c = (unsigned char)*p;
		if (isdigit(c) || c == '*' || c == '#')
			un = true;
		else if (c == '+') {
			if (un)
				return false;
		} else if (c != ' ' && c != '-' && c != '.' && c != '(' && c != ')')
			return false;
	}
	return un;
}

/* ---- échappement des fichiers à tabulations -------------------------------- */

void zct_desechapper(char *out, size_t n, const char *in)
{
	size_t o = 0;
	if (!n)
		return;
	for (; *in && o + 1 < n; in++) {
		if (in[0] == '\\' && in[1] == 'n') {
			out[o++] = '\n';
			in++;
		} else if (in[0] == '\\' && in[1] == 't') {
			out[o++] = '\t';
			in++;
		} else if (in[0] == '\\' && in[1] == '\\') {
			out[o++] = '\\';
			in++;
		} else {
			out[o++] = *in;
		}
	}
	out[o] = 0;
}

void zct_echapper(char *out, size_t n, const char *in)
{
	size_t o = 0;
	if (!n)
		return;
	for (; *in && o + 3 < n; in++) {
		if (*in == '\r')
			continue;
		if (*in == '\n' || *in == '\t' || *in == '\\') {
			out[o++] = '\\';
			out[o++] = *in == '\n' ? 'n' : *in == '\t' ? 't' : '\\';
		} else if ((unsigned char)*in < 0x20 || *in == 0x7f) {
			out[o++] = ' ';
		} else {
			out[o++] = *in;
		}
	}
	out[o] = 0;
}

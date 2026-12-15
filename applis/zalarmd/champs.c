// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zalarmd, les champs du protocole : « clé=valeur|clé=valeur ». Même forme
 * que la commande « signal » de ztMETRO (TILE-SIGNALS.md). Dans une valeur,
 * « | », « % » et les caractères de contrôle sont écrits %XX.
 * Partagé par le service et par la commande zalarm.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <errno.h>
#include <stdlib.h>
#include <string.h>

#include "zalarmd.h"

static int hexa(char c)
{
	if (c >= '0' && c <= '9')
		return c - '0';
	if (c >= 'a' && c <= 'f')
		return c - 'a' + 10;
	if (c >= 'A' && c <= 'F')
		return c - 'A' + 10;
	return -1;
}

/* défait les %XX sur place ; faux si un % est mal formé */
static bool deschappe(char *s)
{
	char *d = s;

	for (; *s; s++) {
		if (*s != '%') {
			*d++ = *s;
			continue;
		}
		int h = hexa(s[1]), l = h < 0 ? -1 : hexa(s[2]);

		if (l < 0 || (h == 0 && l == 0))
			return false;
		*d++ = (char)(h * 16 + l);
		s += 2;
	}
	*d = 0;
	return true;
}

/*
 * Découpe « texte » sur place. Rend 0, ou -1 si un champ n'a pas de « = »,
 * si une clé est vide ou répétée, s'il y a trop de champs ou un %XX faux.
 * Un texte vide donne zéro champ.
 */
int za_champs_lit(char *texte, struct za_champs *c)
{
	c->n = 0;
	while (texte && *texte) {
		char *suite = strchr(texte, '|');
		char *egal;

		if (suite)
			*suite++ = 0;
		egal = strchr(texte, '=');
		if (!egal || egal == texte || c->n == ZA_MAX_CHAMPS)
			return -1;
		*egal = 0;
		if (za_champ(c, texte) || !deschappe(egal + 1))
			return -1;
		c->cle[c->n] = texte;
		c->val[c->n] = egal + 1;
		c->n++;
		texte = suite;
	}
	return 0;
}

const char *za_champ(const struct za_champs *c, const char *cle)
{
	for (int i = 0; i < c->n; i++)
		if (!strcmp(c->cle[i], cle))
			return c->val[i];
	return NULL;
}

/* 1 : présent et valable (*v rempli) ; 0 : absent ; -1 : faux ou hors bornes */
int za_champ_entier(const struct za_champs *c, const char *cle, long long min, long long max, long long *v)
{
	const char *s = za_champ(c, cle);
	char *fin;
	long long n;

	if (!s)
		return 0;
	if (!*s || strlen(s) > 18)
		return -1;
	errno = 0;
	n = strtoll(s, &fin, 10);
	if (errno || *fin || n < min || n > max)
		return -1;
	*v = n;
	return 1;
}

/* écrit src dans dst avec les %XX ; rend la longueur écrite (tronquée à taille-1) */
size_t za_echappe(const char *src, char *dst, size_t taille)
{
	static const char chiffres[] = "0123456789ABCDEF";
	size_t n = 0;

	if (!taille)
		return 0;
	for (; *src; src++) {
		unsigned char ch = (unsigned char)*src;

		if (ch == '|' || ch == '%' || ch < 0x20 || ch == 0x7f) {
			if (n + 3 >= taille)
				break;
			dst[n++] = '%';
			dst[n++] = chiffres[ch >> 4];
			dst[n++] = chiffres[ch & 15];
		} else {
			if (n + 1 >= taille)
				break;
			dst[n++] = (char)ch;
		}
	}
	dst[n] = 0;
	return n;
}

/* un texte gardé en base : pas de caractère de contrôle */
bool za_texte_propre(const char *s)
{
	for (; *s; s++)
		if ((unsigned char)*s < 0x20 || *s == 0x7f)
			return false;
	return true;
}

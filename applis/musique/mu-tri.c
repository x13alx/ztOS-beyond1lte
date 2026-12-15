// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/musique : clé de tri, types de fichiers audio, empreinte.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * La clé sert à ranger sous une lettre, à reconnaître deux écritures du même
 * artiste (« Édith Piaf », « EDITH PIAF ») et à chercher par LIKE. Elle part
 * du pliage commun de ztOS (zc_plier : minuscules, sans accents ni ligatures,
 * espaces réduits), le seul de toutes les applis ; Musique y ajoute le retrait
 * de l'article de tête, propre au rangement des disques.
 */
#include "mu.h"

#include <ctype.h>
#include <string.h>

/* Articles retirés en tête, quand autre chose suit (« La » seul reste « la »).
 * L'apostrophe droite et la typographique (U+2019). */
static const char *const articles[] = {
	"the ", "les ", "le ", "la ", "l'", "l\xE2\x80\x99", "un ", "une ", "des ", NULL
};

size_t mu_cle_tri(char *sortie, size_t n, const char *texte)
{
	if (!sortie || !n)
		return 0;
	zc_plier(sortie, n, texte);
	size_t o = strlen(sortie);
	for (int i = 0; articles[i]; i++) {
		size_t la = strlen(articles[i]);
		if (o > la && !strncmp(sortie, articles[i], la)) {
			memmove(sortie, sortie + la, o - la + 1);
			o -= la;
			break;
		}
	}
	return o;
}

/* Ce que le balayage retient. Les listes (.m3u…) et les feuilles CUE n'en sont pas. */
static const char *const extensions[] = {
	"mp3", "m4a", "m4b", "aac", "mp4", "flac", "ogg", "oga", "opus", "wav", "aif", "aiff",
	"wma", "ape", "wv", "mpc", "tta", "ac3", "dts", "dsf", "dff", "amr", "spx", "mka", NULL
};

const char *mu_extension(const char *nom)
{
	static char e[12];
	const char *point = nom ? strrchr(nom, '.') : NULL, *barre = nom ? strrchr(nom, '/') : NULL;
	e[0] = 0;
	if (!point || (barre && point < barre) || !point[1] || strlen(point + 1) >= sizeof(e))
		return e;
	for (size_t i = 0; point[1 + i]; i++) {
		e[i] = (char)tolower((unsigned char)point[1 + i]);
		e[i + 1] = 0;
	}
	return e;
}

bool mu_est_audio(const char *nom)
{
	const char *e = mu_extension(nom);
	if (!e[0])
		return false;
	for (int i = 0; extensions[i]; i++)
		if (!strcmp(e, extensions[i]))
			return true;
	return false;
}

uint64_t mu_fnv1a(const void *octets, size_t n)
{
	const unsigned char *p = octets;
	uint64_t h = 0xcbf29ce484222325ull;
	for (size_t i = 0; i < n; i++) {
		h ^= p[i];
		h *= 0x100000001b3ull;
	}
	return h;
}

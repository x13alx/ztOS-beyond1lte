// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Fichiers : texte propre aux noms de fichiers (extension, nom sans
// extension, « nom (2).ext »). Le pliage et l'ordre des noms sont ceux de
// ztOS, dans la pièce commune zc-util (shell 6) : Fichiers n'a plus les
// siens (suite 1). Voir zf-texte.h.
#include "zf-texte.h"

#include <stdio.h>
#include <string.h>

const char *zf_extension(const char *nom) {
	const char *fin = nom + strlen(nom);
	const char *point = strrchr(nom, '.');
	if (!point || point == nom || !point[1]) return fin;
	return point + 1;
}

size_t zf_longueur_sans_extension(const char *nom) {
	const char *ext = zf_extension(nom);
	if (!*ext) return strlen(nom);
	return (size_t)(ext - nom) - 1;
}

bool zf_nom_numero(char *sortie, size_t taille, const char *nom, int numero, bool dossier) {
	int n;
	if (numero < 2) n = snprintf(sortie, taille, "%s", nom);
	else {
		size_t base = dossier ? strlen(nom) : zf_longueur_sans_extension(nom);
		/* « archive.tar.gz » : le numéro va avant « .tar.gz » */
		if (!dossier && base > 4 && !strncmp(nom + base - 4, ".tar", 4)) base -= 4;
		n = snprintf(sortie, taille, "%.*s (%d)%s", (int)base, nom, numero, nom + base);
	}
	return n > 0 && (size_t)n < taille;
}

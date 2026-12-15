// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/appareil : le nom et l'enregistrement d'une photo.
 * ~/Pictures/ztCamera/IMG_AAMMJJ_hhmmss_N.png : le dossier et la forme de nom
 * que la Galerie reconnaît déjà (gal-base.c « Pictures/ztCamera », gal-temps.c
 * l.100 : six chiffres de date), N pour deux photos de la même seconde.
 * Écrit à côté puis lié sous son nom : jamais une photo à moitié écrite, ni
 * une photo écrasée.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <dirent.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include "appareil.h"

bool photo_nom(char *sortie, size_t n, time_t quand, int rang) {
	struct tm t;
	if (!localtime_r(&quand, &t)) return false;
	int k = snprintf(sortie, n, "IMG_%02d%02d%02d_%02d%02d%02d_%d.png", t.tm_year % 100,
		t.tm_mon + 1, t.tm_mday, t.tm_hour, t.tm_min, t.tm_sec, rang);
	return k > 0 && (size_t)k < n;
}

static bool dossier(char *d, size_t n) {
	const char *home = getenv("HOME");
	if (!home || home[0] != '/') return false;
	int k = snprintf(d, n, "%s/Pictures", home);
	if (k <= 0 || (size_t)k >= n || !zc_creer_dossier(d)) return false;
	k = snprintf(d, n, "%s/Pictures/ztCamera", home);
	return k > 0 && (size_t)k < n && zc_creer_dossier(d);
}

/* la plus récente d'après le nom : IMG_AAMMJJ_hhmmss_N.png (le rang comparé
 * en nombre) ; fichiers cachés et autres ignorés */
static bool plus_recente(const char *a, const char *b) {
	int c = strncmp(a, b, 17);	/* « IMG_AAMMJJ_hhmmss » */
	if (c) return c > 0;
	return atoi(a + 18) > atoi(b + 18);
}

bool photo_derniere(char *chemin, size_t n) {
	char d[1024], meilleur[256] = "";
	const char *home = getenv("HOME");
	if (!home || home[0] != '/') return false;
	snprintf(d, sizeof(d), "%s/Pictures/ztCamera", home);
	DIR *r = opendir(d);
	if (!r) return false;
	struct dirent *e;
	while ((e = readdir(r))) {
		size_t l = strlen(e->d_name);
		if (l < 23 || l >= sizeof(meilleur)	/* « IMG_AAMMJJ_hhmmss_N.png » : 23 au moins */ || strncmp(e->d_name, "IMG_", 4) || strcmp(e->d_name + l - 4, ".png"))
			continue;
		if (!meilleur[0] || plus_recente(e->d_name, meilleur))
			snprintf(meilleur, sizeof(meilleur), "%s", e->d_name);
	}
	closedir(r);
	if (!meilleur[0]) return false;
	int k = snprintf(chemin, n, "%s/%s", d, meilleur);
	return k > 0 && (size_t)k < n;
}

bool photo_enregistrer(cairo_surface_t *image, char *chemin, size_t n) {
	char d[1024], nom[64], tmp[1200];
	if (!image || !dossier(d, sizeof(d))) return false;
	time_t maintenant = time(NULL);
	for (int rang = 0; rang < 100; rang++) {
		if (!photo_nom(nom, sizeof(nom), maintenant, rang)) return false;
		int k = snprintf(chemin, n, "%s/%s", d, nom);
		if (k <= 0 || (size_t)k >= n) return false;
		if (access(chemin, F_OK) == 0) continue;	/* déjà une photo de cette seconde */
		snprintf(tmp, sizeof(tmp), "%s/.%s.tmp", d, nom);
		if (cairo_surface_write_to_png(image, tmp) != CAIRO_STATUS_SUCCESS) {
			unlink(tmp);
			return false;
		}
		/* link : jamais par-dessus une photo arrivée entre-temps */
		int r = link(tmp, chemin), e = errno;
		unlink(tmp);
		if (r == 0) return true;
		if (e != EEXIST) return false;
	}
	return false;
}

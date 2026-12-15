// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Galerie de ztOS : renommer un média, et le poser comme fond d'écran.
 *
 * Renommer : dans son dossier, jamais par-dessus un autre fichier ; la vidéo
 * d'une photo animée suit sa photo (même nom, son extension), sinon elles
 * ne se retrouveraient plus.
 *
 * Fond d'écran : par le même chemin que Paramètres, pas un second (étude,
 * 3.13) : la ligne « start_wallpaper » ou « lock_wallpaper » de
 * ~/.config/ztmetro/config est remplacée (ou ajoutée), le reste du fichier
 * gardé tel quel ; l'appli prévient ensuite le shell (SIGHUP), comme
 * Paramètres. Le shell lit des lignes de 4 096 octets au plus (0415 du
 * shell 4 ; 256 avant) : un chemin plus long est refusé plutôt que coupé.
 *
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>
#include "gal.h"

bool gal_nom_valide(const char *nom) {
	size_t n = nom ? strlen(nom) : 0;
	return n > 0 && n < 250 && nom[0] != '.' && !strchr(nom, '/') && strcmp(nom, "..") != 0;
}

static int ligne(struct gal *g, int64_t id, int64_t *dossier, char *nom, size_t n, int64_t *paire) {
	sqlite3_stmt *st;
	int r = -1;
	if (sqlite3_prepare_v2(g->db, "SELECT dossier_id, nom, paire_id FROM media WHERE id = ?"
			" AND corbeille_le IS NULL", -1, &st, NULL) != SQLITE_OK) return -1;
	sqlite3_bind_int64(st, 1, id);
	if (sqlite3_step(st) == SQLITE_ROW && (size_t)sqlite3_column_bytes(st, 1) < n) {
		*dossier = sqlite3_column_int64(st, 0);
		memcpy(nom, sqlite3_column_blob(st, 1), (size_t)sqlite3_column_bytes(st, 1));
		nom[sqlite3_column_bytes(st, 1)] = 0;
		*paire = sqlite3_column_type(st, 2) == SQLITE_NULL ? 0 : sqlite3_column_int64(st, 2);
		r = 0;
	}
	sqlite3_finalize(st);
	return r;
}

static int poser_nom(struct gal *g, int64_t id, const char *nom) {
	sqlite3_stmt *st;
	if (sqlite3_prepare_v2(g->db, "UPDATE media SET nom = ? WHERE id = ?", -1, &st, NULL) != SQLITE_OK) return -1;
	sqlite3_bind_blob(st, 1, nom, (int)strlen(nom), SQLITE_TRANSIENT);
	sqlite3_bind_int64(st, 2, id);
	int r = sqlite3_step(st) == SQLITE_DONE ? 0 : -1;
	sqlite3_finalize(st);
	return r;
}

int gal_renommer(struct gal *g, int64_t id, const char *nouveau) {
	char ancien[1024], rel[4400], dossier[8800], vnom[1024], vneuf[1100];
	int64_t did, paire = 0, vdid;
	if (g->lecture_seule || !gal_nom_valide(nouveau) || ligne(g, id, &did, ancien, sizeof(ancien), &paire) < 0)
		return -1;
	if (!strcmp(ancien, nouveau)) return 0;
	int n = gal_chemin(g, id, rel, sizeof(rel));
	if (n < 0) return -1;
	*strrchr(rel, '/') = 0;
	snprintf(dossier, sizeof(dossier), "%s/%s", g->l.maison, rel);
	int dfd = open(dossier, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
	if (dfd < 0) return -1;
	int r = -1;
	if (renameat2(dfd, ancien, dfd, nouveau, RENAME_NOREPLACE) < 0) {
		r = errno == EEXIST ? -2 : -1;
		close(dfd);
		return r;
	}
	int64_t rien;
	r = gal_exec(g, "BEGIN") < 0 ? -1 : poser_nom(g, id, nouveau);
	/* la vidéo jumelle : le nouveau nom, son extension */
	if (r == 0 && paire && ligne(g, paire, &vdid, vnom, sizeof(vnom), &rien) == 0 && vdid == did) {
		const char *pt = strrchr(nouveau, '.'), *vpt = strrchr(vnom, '.');
		snprintf(vneuf, sizeof(vneuf), "%.*s%s", (int)(pt ? (size_t)(pt - nouveau) : strlen(nouveau)), nouveau,
			vpt ? vpt : "");
		if (gal_nom_valide(vneuf) && renameat2(dfd, vnom, dfd, vneuf, RENAME_NOREPLACE) == 0 &&
				poser_nom(g, paire, vneuf) < 0) {
			renameat2(dfd, vneuf, dfd, vnom, RENAME_NOREPLACE);
		}
	}
	gal_exec(g, r == 0 ? "COMMIT" : "ROLLBACK");
	if (r < 0) renameat2(dfd, nouveau, dfd, ancien, RENAME_NOREPLACE);	/* le fichier comme la base */
	close(dfd);
	return r;
}

int gal_fond_poser(const char *maison, bool verrouillage, const char *chemin) {
	char conf[4200], prov[4300], l[4400];
	const char *cle = verrouillage ? "lock_wallpaper" : "start_wallpaper";
	size_t lc = strlen(cle);
	/* le shell lit des lignes de 4 096 octets (0415, shell 4 ; 256 avant) :
	 * « cle = chemin\n » doit y tenir en entier */
	if (!chemin || chemin[0] != '/' || strchr(chemin, '\n') || lc + 3 + strlen(chemin) + 1 >= 4096) return -1;
	snprintf(conf, sizeof(conf), "%s/.config/ztmetro", maison);
	if (gal_mkdir_p(conf, 0755) < 0) return -1;
	snprintf(conf, sizeof(conf), "%s/.config/ztmetro/config", maison);
	snprintf(prov, sizeof(prov), "%s.galerie.%d", conf, (int)getpid());
	FILE *in = fopen(conf, "r"), *out = fopen(prov, "w");
	if (!out) {
		if (in) fclose(in);
		return -1;
	}
	while (in && fgets(l, sizeof(l), in)) {
		const char *p = l + strspn(l, " \t");
		if (!strncmp(p, cle, lc) && (p[lc] == ' ' || p[lc] == '\t' || p[lc] == '=')) continue;
		fputs(l, out);
	}
	if (in) fclose(in);
	fprintf(out, "%s = %s\n", cle, chemin);
	int r = fflush(out) == 0 && fsync(fileno(out)) == 0 ? 0 : -1;
	fclose(out);
	if (r == 0 && rename(prov, conf) < 0) r = -1;
	if (r < 0) unlink(prov);
	return r;
}

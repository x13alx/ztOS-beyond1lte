// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : les icônes des types de fichiers (maquette B21,
 * gen6.py : G, TYPES, icone_type). Quarante extensions, vingt-quatre dessins
 * tracés en cairo, plus le dossier et le type inconnu.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef ZC_TYPES_H
#define ZC_TYPES_H

#include <stdint.h>
#include <cairo.h>

enum zc_famille {	/* pour trier, filtrer, choisir l'appli qui ouvre */
	ZC_F_AUTRE, ZC_F_IMAGE, ZC_F_VIDEO, ZC_F_SON, ZC_F_TEXTE, ZC_F_DOCUMENT,
	ZC_F_ARCHIVE, ZC_F_PAQUET, ZC_F_CODE, ZC_F_WEB,
};

struct zc_type {
	const char *ext;	/* en minuscules, sans le point */
	uint32_t fond;		/* 0xRRGGBB */
	int dessin;		/* rang dans les dessins de la pièce */
	float zoom, dx, dy;
	enum zc_famille famille;
	const char *mime;	/* type MIME usuel, ou NULL */
};

/* D'après la dernière extension du nom, sans tenir compte de la casse.
 * NULL : pas d'extension, ou extension inconnue. */
const struct zc_type *zc_type_de(const char *nom_de_fichier);
const struct zc_type *zc_types(int *n);	/* la table entière, pour la planche */

/* L'icône carrée : fond, dessin coupé par le bord, extension en gras en bas
 * à gauche. t NULL : le type inconnu (dessin neutre, sans extension). */
void zc_icone_type(cairo_t *cr, const struct zc_type *t, double x, double y, double cote);
void zc_icone_dossier(cairo_t *cr, double x, double y, double cote);

#endif

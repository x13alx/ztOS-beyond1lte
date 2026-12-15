// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Galerie : lecteur TIFF/EXIF à nous, pour la quinzaine de champs utiles
 * (date, orientation, position, appareil, exposition). Le bloc vient d'un
 * fichier quelconque : chaque lecture est bornée, rien n'est cru sur parole.
 *
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include "gal.h"

#include <math.h>
#include <string.h>

struct tiff {
	const uint8_t *p;
	size_t n;
	bool gros;	/* « MM » : octets de poids fort d'abord */
};

static uint32_t u16(const struct tiff *t, size_t o)
{
	if (o + 2 > t->n)
		return 0;
	return t->gros ? (uint32_t)t->p[o] << 8 | t->p[o + 1]
		: (uint32_t)t->p[o + 1] << 8 | t->p[o];
}

static uint32_t u32(const struct tiff *t, size_t o)
{
	if (o + 4 > t->n)
		return 0;
	return t->gros
		? (uint32_t)t->p[o] << 24 | (uint32_t)t->p[o + 1] << 16
			| (uint32_t)t->p[o + 2] << 8 | t->p[o + 3]
		: (uint32_t)t->p[o + 3] << 24 | (uint32_t)t->p[o + 2] << 16
			| (uint32_t)t->p[o + 1] << 8 | t->p[o];
}

struct champ {
	uint32_t etiquette, type, nombre;
	size_t ou;	/* où sont les valeurs dans le bloc */
};

static const int largeur_type[] = { 0, 1, 1, 2, 4, 8, 1, 1, 2, 4, 8, 4, 8 };

/* Le champ numéro `i` du répertoire à `rep`. Faux s'il sort du bloc. */
static bool champ_lire(const struct tiff *t, size_t rep, int i, struct champ *c)
{
	size_t o = rep + 2 + (size_t)i * 12;
	uint64_t octets;

	if (o + 12 > t->n)
		return false;
	c->etiquette = u16(t, o);
	c->type = u16(t, o + 2);
	c->nombre = u32(t, o + 4);
	if (c->type == 0 || c->type > 12)
		return false;
	octets = (uint64_t)c->nombre * largeur_type[c->type];
	c->ou = octets <= 4 ? o + 8 : u32(t, o + 8);
	return octets <= t->n && c->ou <= t->n - octets;
}

static uint32_t champ_entier(const struct tiff *t, const struct champ *c)
{
	if (c->nombre < 1)
		return 0;
	switch (c->type) {
	case 1: case 7: return t->p[c->ou];
	case 3: return u16(t, c->ou);
	case 4: return u32(t, c->ou);
	default: return 0;
	}
}

/* Le rationnel numéro `i` du champ ; NAN si le dénominateur est nul. */
static double champ_rationnel(const struct tiff *t, const struct champ *c, uint32_t i)
{
	uint32_t num, den;

	if ((c->type != 5 && c->type != 10) || i >= c->nombre)
		return NAN;
	num = u32(t, c->ou + (size_t)i * 8);
	den = u32(t, c->ou + (size_t)i * 8 + 4);
	if (den == 0)
		return NAN;
	return c->type == 10 ? (double)(int32_t)num / (int32_t)den : (double)num / den;
}

static void champ_texte(const struct tiff *t, const struct champ *c, char *sortie, size_t n)
{
	size_t l = c->nombre;

	sortie[0] = 0;
	if (c->type != 2 || n == 0)
		return;
	if (l >= n)
		l = n - 1;
	memcpy(sortie, t->p + c->ou, l);
	sortie[l] = 0;
	l = strlen(sortie);
	while (l > 0 && (sortie[l - 1] == ' ' || (unsigned char)sortie[l - 1] < 0x20))
		sortie[--l] = 0;
	for (char *p = sortie; *p; p++)
		if ((unsigned char)*p < 0x20 || (unsigned char)*p >= 0x7f)
			*p = '?';	/* l'EXIF promet de l'ASCII */
}

static int deux(const char *p)
{
	if (p[0] < '0' || p[0] > '9' || p[1] < '0' || p[1] > '9')
		return -1;
	return (p[0] - '0') * 10 + (p[1] - '0');
}

/* « AAAA:MM:JJ HH:MM:SS » en secondes vécues ; 0 si ce n'est pas une date. */
static int64_t date_exif(const struct tiff *t, const struct champ *c)
{
	char d[20];
	int an, mois, jour, h, mi, s;

	if (c->type != 2 || c->nombre < 19)
		return 0;
	memcpy(d, t->p + c->ou, 19);
	d[19] = 0;
	if (deux(d) < 0 || deux(d + 2) < 0)
		return 0;
	an = deux(d) * 100 + deux(d + 2);
	mois = deux(d + 5);
	jour = deux(d + 8);
	h = deux(d + 11);
	mi = deux(d + 14);
	s = deux(d + 17);
	if (an < 1900 || mois < 1 || mois > 12 || jour < 1 || jour > 31 || h < 0 || h > 23
			|| mi < 0 || mi > 59 || s < 0 || s > 60)
		return 0;
	return gal_civil(an, mois, jour, h, mi, s);
}

/* Degrés, minutes, secondes en trois rationnels. NAN si illisible. */
static double angle(const struct tiff *t, const struct champ *c)
{
	double d, m = 0, s = 0;

	if (c->nombre < 1)
		return NAN;
	d = champ_rationnel(t, c, 0);
	if (c->nombre >= 2)
		m = champ_rationnel(t, c, 1);
	if (c->nombre >= 3)
		s = champ_rationnel(t, c, 2);
	if (isnan(m))
		m = 0;
	if (isnan(s))
		s = 0;
	return d + m / 60 + s / 3600;
}

static void position(const struct tiff *t, size_t rep, struct gal_meta *m)
{
	int n = (int)u16(t, rep);
	double lat = NAN, lon = NAN;
	int signe_lat = 0, signe_lon = 0;
	struct champ c;

	for (int i = 0; i < n && i < 64; i++) {
		if (!champ_lire(t, rep, i, &c))
			continue;
		switch (c.etiquette) {
		case 1:
			if (c.type == 2 && c.nombre >= 1)
				signe_lat = (t->p[c.ou] | 0x20) == 'n' ? 1
					: (t->p[c.ou] | 0x20) == 's' ? -1 : 0;
			break;
		case 2: lat = angle(t, &c); break;
		case 3:
			if (c.type == 2 && c.nombre >= 1)
				signe_lon = (t->p[c.ou] | 0x20) == 'e' ? 1
					: (t->p[c.ou] | 0x20) == 'w' ? -1 : 0;
			break;
		case 4: lon = angle(t, &c); break;
		}
	}
	if (!signe_lat || !signe_lon || isnan(lat) || isnan(lon) || lat < 0 || lat > 90
			|| lon < 0 || lon > 180)
		return;
	if (lat == 0 && lon == 0)	/* appareil sans position : il écrit 0, 0 */
		return;
	m->a_lieu = true;
	m->lat = signe_lat * lat;
	m->lon = signe_lon * lon;
}

static void prise_de_vue(const struct tiff *t, size_t rep, struct gal_meta *m, int64_t *originale,
		int64_t *numerisee)
{
	int n = (int)u16(t, rep);
	struct champ c;
	double v;

	for (int i = 0; i < n && i < 256; i++) {
		if (!champ_lire(t, rep, i, &c))
			continue;
		switch (c.etiquette) {
		case 0x829a:
			v = champ_rationnel(t, &c, 0);
			if (!isnan(v) && v > 0)
				m->pose = v;
			break;
		case 0x829d:
			v = champ_rationnel(t, &c, 0);
			if (!isnan(v) && v > 0)
				m->ouverture = v;
			break;
		case 0x8827: m->iso = (int)champ_entier(t, &c); break;
		case 0x9003: *originale = date_exif(t, &c); break;
		case 0x9004: *numerisee = date_exif(t, &c); break;
		case 0x920a:
			v = champ_rationnel(t, &c, 0);
			if (!isnan(v) && v > 0)
				m->focale = v;
			break;
		case 0xa002:
			if (!m->largeur)
				m->largeur = (int)champ_entier(t, &c);
			break;
		case 0xa003:
			if (!m->hauteur)
				m->hauteur = (int)champ_entier(t, &c);
			break;
		case 0xa434: champ_texte(t, &c, m->objectif, sizeof m->objectif); break;
		}
	}
}

void gal_exif_lire(const uint8_t *bloc, size_t n, struct gal_meta *m)
{
	struct tiff t = { bloc, n, false };
	int64_t originale = 0, numerisee = 0, modifiee = 0, date;
	size_t rep, exif = 0, gps = 0;
	struct champ c;
	int nb;

	if (n < 8)
		return;
	if (bloc[0] == 'M' && bloc[1] == 'M')
		t.gros = true;
	else if (bloc[0] != 'I' || bloc[1] != 'I')
		return;
	if (u16(&t, 2) != 42)
		return;
	rep = u32(&t, 4);
	if (rep + 2 > n)
		return;
	nb = (int)u16(&t, rep);
	for (int i = 0; i < nb && i < 256; i++) {
		uint32_t v;

		if (!champ_lire(&t, rep, i, &c))
			continue;
		switch (c.etiquette) {
		case 0x100:
			if (!m->largeur)
				m->largeur = (int)champ_entier(&t, &c);
			break;
		case 0x101:
			if (!m->hauteur)
				m->hauteur = (int)champ_entier(&t, &c);
			break;
		case 0x10f: champ_texte(&t, &c, m->marque, sizeof m->marque); break;
		case 0x110: champ_texte(&t, &c, m->modele, sizeof m->modele); break;
		case 0x112:
			v = champ_entier(&t, &c);
			if (v >= 1 && v <= 8)
				m->orientation = (int)v;
			break;
		case 0x132: modifiee = date_exif(&t, &c); break;
		case 0x8769: exif = champ_entier(&t, &c); break;
		case 0x8825: gps = champ_entier(&t, &c); break;
		}
	}
	if (exif && exif + 2 <= n)
		prise_de_vue(&t, exif, m, &originale, &numerisee);
	if (gps && gps + 2 <= n)
		position(&t, gps, m);
	date = originale ? originale : numerisee ? numerisee : modifiee;
	if (date) {
		m->date = date;
		m->date_source = GAL_DATE_EXIF;
	}
}

void gal_mercator(double lat, double lon, int64_t *mx, int64_t *my)
{
	/* une coordonnée non finie n'a pas de place sur la carte (revue du shell 6, défaut 4) */
	if (!isfinite(lat) || !isfinite(lon)) {
		*mx = *my = 0;
		return;
	}
	const double pi = 3.14159265358979323846, plein = 1073741824.0;	/* 2^30 */
	double x, y, r;

	if (lat > 85.05112878)
		lat = 85.05112878;
	if (lat < -85.05112878)
		lat = -85.05112878;
	r = lat * pi / 180;
	x = (lon + 180) / 360 * plein;
	y = (1 - log(tan(r) + 1 / cos(r)) / pi) / 2 * plein;
	if (x < 0)
		x = 0;
	if (x > plein - 1)
		x = plein - 1;
	if (y < 0)
		y = 0;
	if (y > plein - 1)
		y = plein - 1;
	*mx = (int64_t)x;
	*my = (int64_t)y;
}

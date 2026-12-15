// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zct : export des fiches en vCard 3.0 (RFC 2426), pour ne jamais enfermer
 * les contacts dans la base : N, FN, NICKNAME, ORG, TEL, EMAIL, ADR, NOTE, UID.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "zct-interne.h"

/* Une valeur : « \ », « , », « ; » et la fin de ligne échappés. */
static void valeur(char *out, size_t n, const char *in)
{
	size_t o = 0;
	for (; in && *in && o + 3 < n; in++) {
		if (*in == '\r')
			continue;
		if (*in == '\n') {
			out[o++] = '\\';
			out[o++] = 'n';
		} else if (*in == '\\' || *in == ',' || *in == ';') {
			out[o++] = '\\';
			out[o++] = *in;
		} else {
			out[o++] = *in;
		}
	}
	out[o] = 0;
}

/* Une ligne, repliée à 75 octets sans couper un caractère (RFC 2426, 2.6). */
static bool ligne(FILE *f, const char *nom, const char *contenu)
{
	char tout[2600];
	size_t l, debut = 0, max = 75;
	snprintf(tout, sizeof(tout), "%s:%s", nom, contenu);
	l = strlen(tout);
	while (l - debut > max) {
		size_t fin = debut + max;
		while (fin > debut && ((unsigned char)tout[fin] & 0xc0) == 0x80)
			fin--;
		if (fwrite(tout + debut, 1, fin - debut, f) != fin - debut || fputs("\r\n ", f) < 0)
			return false;
		debut = fin;
		max = 74;	/* l'espace de continuation compte */
	}
	return fprintf(f, "%s\r\n", tout + debut) > 0;
}

static const char *tel_type(const char *type)
{
	if (!strcmp(type, "mobile"))
		return "TEL;TYPE=CELL";
	if (!strcmp(type, "domicile"))
		return "TEL;TYPE=HOME";
	if (!strcmp(type, "travail"))
		return "TEL;TYPE=WORK";
	return "TEL;TYPE=VOICE";
}

static bool fiche(FILE *f, const struct zct_contact *c)
{
	char a[420], b[420], d[420], e[200], g[200], v[2400];
	bool ok = fputs("BEGIN:VCARD\r\nVERSION:3.0\r\n", f) >= 0;
	valeur(a, sizeof(a), c->nom);
	valeur(b, sizeof(b), c->prenom);
	snprintf(v, sizeof(v), "%s;%s;;;", a, b);
	ok = ok && ligne(f, "N", v);
	valeur(v, sizeof(v), c->affichage);
	ok = ok && ligne(f, "FN", v);
	if (c->surnom[0]) {
		valeur(v, sizeof(v), c->surnom);
		ok = ok && ligne(f, "NICKNAME", v);
	}
	if (c->societe[0]) {
		valeur(v, sizeof(v), c->societe);
		ok = ok && ligne(f, "ORG", v);
	}
	for (int i = 0; i < c->n_numeros; i++) {
		valeur(v, sizeof(v), c->numeros[i].numero);
		ok = ok && ligne(f, tel_type(c->numeros[i].type), v);
	}
	for (int i = 0; i < c->n_courriels; i++) {
		valeur(v, sizeof(v), c->courriels[i].adresse);
		ok = ok && ligne(f, !strcmp(c->courriels[i].type, "travail") ? "EMAIL;TYPE=INTERNET,WORK" :
				"EMAIL;TYPE=INTERNET", v);
	}
	for (int i = 0; i < c->n_adresses; i++) {
		const struct zct_adresse *x = &c->adresses[i];
		/* boîte postale ; complément ; rue ; ville ; région ; code postal ; pays.
		 * Une adresse tapée en une ligne va dans la rue : rien n'est deviné. */
		valeur(a, sizeof(a), x->rue[0] ? x->rue : x->libre);
		valeur(d, sizeof(d), x->ville);
		valeur(e, sizeof(e), x->code_postal);
		valeur(g, sizeof(g), x->pays);
		snprintf(v, sizeof(v), ";;%s;%s;;%s;%s", a, d, e, g);
		ok = ok && ligne(f, !strcmp(x->type, "travail") ? "ADR;TYPE=WORK" : "ADR;TYPE=HOME", v);
	}
	if (c->note[0]) {
		valeur(v, sizeof(v), c->note);
		ok = ok && ligne(f, "NOTE", v);
	}
	valeur(v, sizeof(v), c->uid);
	ok = ok && ligne(f, "UID", v);
	return ok && fputs("END:VCARD\r\n", f) >= 0;
}

int zct_vcard_ecrire(zct *t, FILE *f, int64_t contact_id)
{
	int64_t *ids = NULL;
	int n = 0, cap = 0, ecrites = 0;
	if (contact_id) {
		ids = malloc(sizeof(*ids));
		if (!ids)
			return ZCT_ERREUR;
		ids[n++] = contact_id;
	} else {
		sqlite3_stmt *s = zct__prep(t, "SELECT id FROM contact WHERE supprime_le IS NULL ORDER BY tri, id");
		if (!s)
			return ZCT_ERREUR;
		while (sqlite3_step(s) == SQLITE_ROW) {
			if (n == cap) {
				int64_t *q = realloc(ids, (size_t)(cap = cap ? cap * 2 : 128) * sizeof(*ids));
				if (!q)
					break;
				ids = q;
			}
			ids[n++] = sqlite3_column_int64(s, 0);
		}
		sqlite3_finalize(s);
	}
	for (int i = 0; i < n; i++) {
		struct zct_contact c;
		if (zct_contact_lire(t, ids[i], &c) != ZCT_OK)
			continue;
		bool ok = fiche(f, &c);
		zct_contact_liberer(&c);
		if (!ok) {
			free(ids);
			return ZCT_ERREUR;
		}
		ecrites++;
	}
	free(ids);
	return ecrites;
}

int zct_vcard_fichier(zct *t, const char *chemin, int64_t contact_id)
{
	char tmp[520];
	int n, fd;
	FILE *f;
	snprintf(tmp, sizeof(tmp), "%s.neuf", chemin);
	/* des noms et des numéros : jamais lisible par d'autres, même un instant */
	fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC | O_NOFOLLOW, 0600);
	f = fd >= 0 ? fdopen(fd, "w") : NULL;
	if (!f) {
		if (fd >= 0)
			close(fd);
		return ZCT_ERREUR;
	}
	n = zct_vcard_ecrire(t, f, contact_id);
	bool ok = n >= 0 && fflush(f) == 0 && fsync(fd) == 0;
	ok = fclose(f) == 0 && ok;
	if (!ok || rename(tmp, chemin) != 0) {
		unlink(tmp);
		return ZCT_ERREUR;
	}
	return n;
}

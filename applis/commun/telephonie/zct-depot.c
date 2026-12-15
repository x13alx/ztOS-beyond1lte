// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zct : rangement des dépôts de zmodemd. zmodemd écrit ses deux fichiers
 * (appels, SMS reçus et verdicts d'envoi) comme en 0.5 : ligne ajoutée,
 * synchronisée, relue, avant l'accusé au réseau. Ici, les lignes nouvelles
 * entrent dans la base en une transaction, avec le décalage déjà rangé :
 * deux applis ouvertes ne rangent jamais deux fois la même ligne.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#include "zct-interne.h"

/* ---- lecture ligne par ligne, sans limite de longueur ---------------------- */

bool zct__lignes_ouvrir(struct zct__lignes *l, const char *chemin, long depuis)
{
	struct stat st;
	memset(l, 0, sizeof(*l));
	if (!chemin || !chemin[0])
		return false;
	l->f = fopen(chemin, "re");
	if (!l->f)
		return false;
	if (fstat(fileno(l->f), &st) != 0 || !S_ISREG(st.st_mode)) {
		fclose(l->f);
		l->f = NULL;
		return false;
	}
	l->inode = (uint64_t)st.st_ino;
	if (depuis > 0 && fseek(l->f, depuis, SEEK_SET) != 0)
		depuis = 0;
	l->fin = depuis > 0 ? depuis : 0;
	return true;
}

char *zct__ligne(struct zct__lignes *l, bool entieres)
{
	ssize_t n;
	if (!l->f)
		return NULL;
	n = getline(&l->ligne, &l->cap, l->f);
	if (n <= 0)
		return NULL;
	if (l->ligne[n - 1] != '\n') {
		/* la fin du fichier sans fin de ligne : une écriture en cours, peut-être */
		if (entieres)
			return NULL;
	} else {
		l->ligne[--n] = 0;
	}
	if (n > 0 && l->ligne[n - 1] == '\r')
		l->ligne[--n] = 0;
	l->fin = ftell(l->f);
	/* un octet nul couperait le texte là, sans trace : U+FFFD à sa place, la
	 * marque de ce qui n'a pas pu être lu, et la ligne est dite réparée
	 * (revues du shell 2, défaut 5, et du shell 15, M3) */
	l->reparee = false;
	ssize_t nuls = 0;
	for (ssize_t i = 0; i < n; i++)
		nuls += !l->ligne[i];
	if (nuls) {
		size_t besoin = (size_t)(n + 2 * nuls + 1);
		if (besoin > l->cap) {
			char *p = realloc(l->ligne, besoin);
			if (!p)
				return NULL;
			l->ligne = p;
			l->cap = besoin;
		}
		/* de la fin vers le début : chaque nul devient trois octets */
		ssize_t o = n + 2 * nuls;
		l->ligne[o] = 0;
		for (ssize_t i = n - 1; i >= 0; i--) {
			if (l->ligne[i]) {
				l->ligne[--o] = l->ligne[i];
			} else {
				l->ligne[--o] = (char)0xbd;
				l->ligne[--o] = (char)0xbf;
				l->ligne[--o] = (char)0xef;
			}
		}
		l->reparee = true;
	}
	return l->ligne;
}

void zct__lignes_fermer(struct zct__lignes *l)
{
	if (l->f)
		fclose(l->f);
	free(l->ligne);
	memset(l, 0, sizeof(*l));
}

char *zct__champ(char **curseur)
{
	static char vide[1];	/* inscriptible : un appelant peut y travailler sur place */
	char *debut = *curseur;
	if (!debut) {
		vide[0] = 0;
		return vide;
	}
	char *tab = strchr(debut, '\t');
	if (tab) {
		*tab = 0;
		*curseur = tab + 1;
	} else {
		*curseur = NULL;
	}
	return debut;
}

/* ---- la table depot --------------------------------------------------------- */

/* L'empreinte (FNV-1a 64) des premiers octets d'un dépôt, au plus 64, sur la
 * longueur déjà rangée : un dépôt raccourci sur place puis regrandi n'a plus la
 * même tête (revue du shell 2, défaut 4). */
#define TETE_MAX 64
static uint64_t tete_de(const char *chemin, long longueur)
{
	unsigned char b[TETE_MAX];
	uint64_t h = 0xcbf29ce484222325ULL;
	size_t n = longueur < TETE_MAX ? (size_t)(longueur > 0 ? longueur : 0) : TETE_MAX;
	FILE *f = n ? fopen(chemin, "re") : NULL;
	size_t lus = f ? fread(b, 1, n, f) : 0;
	if (f)
		fclose(f);
	for (size_t i = 0; i < lus; i++)
		h = (h ^ b[i]) * 0x100000001b3ULL;
	return lus == n ? h ^ n : 0;
}

int zct__depot_lire(zct *t, const char *nom, uint64_t *inode, long *decalage, uint64_t *tete)
{
	int rc = ZCT_ABSENT;
	sqlite3_stmt *s = zct__prep(t, "SELECT inode, decalage, tete FROM depot WHERE nom = ?");
	*inode = 0;
	*decalage = 0;
	*tete = 0;
	if (!s)
		return ZCT_ERREUR;
	ZCT__TXT(s, 1, nom);
	if (sqlite3_step(s) == SQLITE_ROW) {
		*inode = (uint64_t)sqlite3_column_int64(s, 0);
		*decalage = (long)sqlite3_column_int64(s, 1);
		*tete = (uint64_t)sqlite3_column_int64(s, 2);
		rc = ZCT_OK;
	}
	sqlite3_finalize(s);
	return rc;
}

int zct__depot_ecrire(zct *t, const char *nom, const char *chemin, uint64_t inode, long decalage)
{
	sqlite3_stmt *s = zct__prep(t, "INSERT INTO depot(nom, inode, decalage, tete) VALUES(?, ?, ?, ?)"
			" ON CONFLICT(nom) DO UPDATE SET inode = excluded.inode, decalage = excluded.decalage, tete = excluded.tete");
	if (!s)
		return ZCT_ERREUR;
	ZCT__TXT(s, 1, nom);
	sqlite3_bind_int64(s, 2, (sqlite3_int64)inode);
	sqlite3_bind_int64(s, 3, decalage);
	sqlite3_bind_int64(s, 4, (sqlite3_int64)tete_de(chemin, decalage));
	return zct__faire(t, s);
}

/* ---- une ligne de chaque dépôt ---------------------------------------------- */

/* Rend ZCT_OK (rangée), ZCT_ABSENT (déjà là), ZCT_REFUS (ligne à écarter), ZCT_ERREUR. */
int zct__ligne_appel(zct *t, char *ligne, bool prudent);
int zct__ligne_appel(zct *t, char *ligne, bool prudent)
{
	char propre[64], *c = ligne;
	const char *type = zct__champ(&c), *sens;
	char *fin_nombre;
	const char *quand = zct__champ(&c);
	long debut = strtol(quand, &fin_nombre, 10);
	const char *numero = zct__champ(&c);
	long duree = atol(zct__champ(&c));
	const char *fin = zct__champ(&c);	/* cinquième champ : zmodemd de la 0.6 */

	if (!strcmp(type, "in"))
		sens = "entrant";
	else if (!strcmp(type, "out"))
		sens = "sortant";
	else if (!strcmp(type, "missed"))
		sens = "manque";
	else
		return ZCT_REFUS;
	if (fin_nombre == quand || debut <= 0)
		return ZCT_REFUS;
	zct_utf8_reparer(propre, sizeof(propre), numero);
	return zct__appel_inserer(t, sens, debut, duree, propre, fin, prudent);
}

int zct__verdict_jeton(zct *t, const char *jeton, bool envoye);

/* *quoi : 1 un message reçu, 2 un verdict. */
int zct__ligne_sms(zct *t, char *ligne, bool prudent, int *quoi);
int zct__ligne_sms(zct *t, char *ligne, bool prudent, int *quoi)
{
	char *c = ligne, *fin_nombre;
	const char *sens = zct__champ(&c);
	const char *quand_txt = zct__champ(&c);
	long quand = strtol(quand_txt, &fin_nombre, 10);
	const char *numero = zct__champ(&c);
	char *texte = zct__champ(&c);
	int rc;

	*quoi = 0;
	if (fin_nombre == quand_txt || quand <= 0)
		return ZCT_REFUS;
	if (!strcmp(sens, "in") && c)
		c[-1] = '\t';	/* tout le reste de la ligne est le texte : une tabulation brute ne le coupe pas */
	if (!strcmp(sens, "in")) {
		char adresse[64];
		int64_t fil;
		size_t cap = strlen(texte) * 3 + 4;
		char *propre = malloc(cap), *clair = malloc(cap);
		if (!propre || !clair) {
			free(propre);
			free(clair);
			return ZCT_ERREUR;
		}
		*quoi = 1;
		zct_utf8_reparer(adresse, sizeof(adresse), numero);
		zct_utf8_reparer(propre, cap, texte);
		zct_desechapper(clair, cap, propre);
		rc = zct__fil(t, adresse, true, &fil);
		if (rc == ZCT_OK && prudent) {
			sqlite3_stmt *s = zct__prep(t, "SELECT 1 FROM message WHERE fil_id = ? AND sens = 'recu'"
					" AND quand = ? AND texte = ?");
			if (s) {
				sqlite3_bind_int64(s, 1, fil);
				sqlite3_bind_int64(s, 2, quand);
				ZCT__TXT(s, 3, clair);
				if (sqlite3_step(s) == SQLITE_ROW)
					rc = ZCT_ABSENT;
				sqlite3_finalize(s);
			}
		}
		if (rc == ZCT_OK)
			rc = zct__message_inserer(t, fil, "recu", "recu", quand, clair, NULL);
		free(propre);
		free(clair);
		return rc;
	}
	if (!strcmp(sens, "out")) {
		const char *jeton = zct__champ(&c);	/* cinquième champ : zmodemd de la 0.6 */
		bool ok = !strcmp(texte, "ok");
		*quoi = 2;
		if (strcmp(texte, "ok") && strcmp(texte, "failed"))
			return ZCT_REFUS;
		rc = jeton[0] ? zct__verdict_jeton(t, jeton, ok) : zct__verdict_ancien(t, numero, quand, ok);
		return rc == ZCT_ERREUR ? rc : ZCT_OK;	/* un verdict sans message : rien à faire, rien de perdu */
	}
	return ZCT_REFUS;
}

/* ---- le rangement ----------------------------------------------------------- */

/* Ce qui est rangé sort du dépôt : « range NOM OCTETS INODE » à zmodemd (shell
 * 15), qui le garde dans <dépôt>.range (jamais effacé) et remet un dépôt court
 * par rename. L'inode est celui du fichier lu : une demande en retard sur un
 * dépôt déjà remplacé est refusée par zmodemd. Seulement pour les vrais
 * dépôts (un banc qui veut l'essayer pose ZT_CELL_CTL). */
static void demander_range(zct *t, const char *nom, const char *chemin, uint64_t inode, long octets)
{
	const char *vrai = !strcmp(nom, "calls") ? ZCT_DEPOT_APPELS : ZCT_DEPOT_SMS;
	const char *banc = getenv("ZT_CELL_CTL");
	if (t->lecture_seule || octets <= 0 || !inode)
		return;
	if (strcmp(chemin, vrai) && !(banc && banc[0]))
		return;
	zct_modem_dire(NULL, "range %s %ld %llu", nom, octets, (unsigned long long)inode);
}

static int ranger_un(zct *t, const char *nom, const char *chemin, bool sms, struct zct_rangement *r)
{
	struct zct__lignes l;
	struct stat st;
	uint64_t inode, tete;
	long decalage;
	bool prudent = false;
	char *ligne;
	int rc;

	if (!chemin[0] || stat(chemin, &st) != 0)
		return ZCT_OK;		/* pas de dépôt : rien à ranger */
	/* un coup d'œil sans verrou : le plus souvent, il n'y a rien de neuf */
	rc = zct__depot_lire(t, nom, &inode, &decalage, &tete);
	if (rc == ZCT_ERREUR)
		return rc;
	if (rc == ZCT_OK && inode == (uint64_t)st.st_ino && decalage == (long)st.st_size && tete == tete_de(chemin, decalage)) {
		demander_range(t, nom, chemin, inode, decalage);	/* rangé mais pas encore sorti du dépôt */
		return ZCT_OK;
	}
	rc = zct__debut(t);
	if (rc != ZCT_OK)
		return rc == ZCT_REFUS ? ZCT_OK : rc;
	/* relu sous le verrou : une autre appli a pu ranger entre-temps */
	rc = zct__depot_lire(t, nom, &inode, &decalage, &tete);
	if (rc == ZCT_ERREUR)
		return zct__fin(t, rc);
	if (!zct__lignes_ouvrir(&l, chemin, 0))
		return zct__fin(t, ZCT_OK);	/* illisible pour nous (droits) : pas une erreur de la base */
	if (rc == ZCT_ABSENT) {
		decalage = 0;
	} else if (inode != l.inode || fstat(fileno(l.f), &st) != 0 || decalage > (long)st.st_size ||
			(tete && tete != tete_de(chemin, decalage))) {
		/* fichier remplacé, raccourci, ou raccourci sur place puis regrandi (la
		 * tête n'est plus la même) : on repart de zéro, sans rien ranger deux fois */
		decalage = 0;
		prudent = true;
	}
	if (decalage > 0 && fseek(l.f, decalage, SEEK_SET) != 0) {
		zct__lignes_fermer(&l);
		return zct__fin(t, ZCT_OK);
	}
	l.fin = decalage;
	rc = ZCT_OK;
	while (rc != ZCT_ERREUR && (ligne = zct__ligne(&l, true))) {
		int quoi = 0;
		rc = sms ? zct__ligne_sms(t, ligne, prudent, &quoi) : zct__ligne_appel(t, ligne, prudent);
		if (rc == ZCT_REFUS)
			r->ecartees++;
		else if (rc == ZCT_OK && !sms)
			r->appels++;
		else if (rc == ZCT_OK && quoi == 1)
			r->recus++;
		else if (rc == ZCT_OK && quoi == 2)
			r->verdicts++;
		if (l.reparee)
			r->reparees++;
	}
	if (rc != ZCT_ERREUR)
		rc = zct__depot_ecrire(t, nom, chemin, l.inode, l.fin);
	uint64_t lu = l.inode;
	long fin = l.fin;
	zct__lignes_fermer(&l);
	rc = zct__fin(t, rc == ZCT_ERREUR ? rc : ZCT_OK);
	if (rc == ZCT_OK)
		demander_range(t, nom, chemin, lu, fin);	/* seulement une fois rangé pour de bon */
	return rc;
}

int zct_ranger(zct *t, struct zct_rangement *r)
{
	struct zct_rangement ici;
	int rc;
	if (!r)
		r = &ici;
	memset(r, 0, sizeof(*r));
	if (t->lecture_seule)
		return ZCT_REFUS;
	rc = ranger_un(t, "calls", t->depot_appels, false, r);
	if (rc == ZCT_OK)
		rc = ranger_un(t, "sms", t->depot_sms, true, r);
	return rc;
}

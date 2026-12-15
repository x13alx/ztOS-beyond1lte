// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Banc de la bibliothèque de téléphonie, sans téléphone ni écran. Tout se
 * joue dans un dossier temporaire, sur des fichiers inventés (aucun vrai
 * nom, aucun vrai numéro). Usage : test-zct [--volume]
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <errno.h>
#include <fcntl.h>
#include <ftw.h>
#include <poll.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include "../zct.h"
#include "zc-util.h"

static int n_ok, n_echec;
static char racine[200];

#define OK(cond, ...) do { \
	if (cond) { n_ok++; } else { n_echec++; printf("ECHEC %s:%d : ", __FILE__, __LINE__); printf(__VA_ARGS__); printf("\n"); } \
} while (0)

static int oter(const char *p, const struct stat *st, int type, struct FTW *f)
{
	(void)st;
	(void)type;
	(void)f;
	return remove(p);
}

static double chrono(void)
{
	struct timespec ts;
	clock_gettime(CLOCK_MONOTONIC, &ts);
	return (double)ts.tv_sec + (double)ts.tv_nsec / 1e9;
}

static const char *chemin(const char *fmt, ...)
{
	static char tampons[8][600];
	static int tour;
	char *out = tampons[tour++ % 8], suite[300];
	va_list ap;
	va_start(ap, fmt);
	vsnprintf(suite, sizeof(suite), fmt, ap);
	va_end(ap);
	snprintf(out, 600, "%s/%s", racine, suite);
	return out;
}

static void ecrire(const char *fichier, const char *mode, const char *fmt, ...)
{
	FILE *f = fopen(fichier, mode);
	va_list ap;
	if (!f) {
		printf("ECHEC : impossible d'écrire %s (%s)\n", fichier, strerror(errno));
		n_echec++;
		return;
	}
	va_start(ap, fmt);
	vfprintf(f, fmt, ap);
	va_end(ap);
	fclose(f);
}

static int64_t sql_entier(zct *t, const char *fmt, ...)
{
	char sql[600];
	sqlite3_stmt *s;
	int64_t v = -1;
	va_list ap;
	va_start(ap, fmt);
	vsnprintf(sql, sizeof(sql), fmt, ap);
	va_end(ap);
	if (sqlite3_prepare_v2(zct_sqlite(t), sql, -1, &s, NULL) != SQLITE_OK) {
		printf("ECHEC sql : %s : %s\n", sql, sqlite3_errmsg(zct_sqlite(t)));
		n_echec++;
		return -1;
	}
	if (sqlite3_step(s) == SQLITE_ROW)
		v = sqlite3_column_int64(s, 0);
	sqlite3_finalize(s);
	return v;
}

static void sql_texte(zct *t, char *out, size_t n, const char *fmt, ...)
{
	char sql[600];
	sqlite3_stmt *s;
	va_list ap;
	out[0] = 0;
	va_start(ap, fmt);
	vsnprintf(sql, sizeof(sql), fmt, ap);
	va_end(ap);
	if (sqlite3_prepare_v2(zct_sqlite(t), sql, -1, &s, NULL) != SQLITE_OK) {
		printf("ECHEC sql : %s : %s\n", sql, sqlite3_errmsg(zct_sqlite(t)));
		n_echec++;
		return;
	}
	if (sqlite3_step(s) == SQLITE_ROW && sqlite3_column_text(s, 0))
		snprintf(out, n, "%s", (const char *)sqlite3_column_text(s, 0));
	sqlite3_finalize(s);
}

static int droits(const char *fichier)
{
	struct stat st;
	return stat(fichier, &st) == 0 ? (int)(st.st_mode & 0777) : -1;
}

/* Un monde neuf : dossier de la base, dépôts, anciens fichiers. */
struct monde {
	char nom[40];
	struct zct_options o;
	char dossier[300], appels[300], sms[300], ancien[300];
};

static void monde(struct monde *m, const char *nom)
{
	memset(m, 0, sizeof(*m));
	snprintf(m->nom, sizeof(m->nom), "%s", nom);
	mkdir(chemin("%s", nom), 0755);
	snprintf(m->dossier, sizeof(m->dossier), "%s", chemin("%s/donnees/ztos/telephonie", nom));
	mkdir(chemin("%s/depot", nom), 0755);
	mkdir(chemin("%s/depot/sms", nom), 0755);
	snprintf(m->appels, sizeof(m->appels), "%s", chemin("%s/depot/calls", nom));
	snprintf(m->sms, sizeof(m->sms), "%s", chemin("%s/depot/sms/log", nom));
	snprintf(m->ancien, sizeof(m->ancien), "%s", chemin("%s/ancien", nom));
	mkdir(m->ancien, 0755);
	m->o.dossier = m->dossier;
	m->o.depot_appels = m->appels;
	m->o.depot_sms = m->sms;
	m->o.ancien = m->ancien;
	m->o.indicatif = "33";
	m->o.maintenant = 1800000000;
}

/* ---- 1. clés, pliage, texte --------------------------------------------- */

static void essai_cle(void)
{
	static const struct { const char *numero, *indicatif, *attendu; } cas[] = {
		{ "0612345678", "33", "33612345678" },
		{ "+33612345678", "33", "33612345678" },
		{ "+33 6 12 34 56 78", "33", "33612345678" },
		{ "06 12 34 56 78", "33", "33612345678" },
		{ "06.12.34.56.78", "33", "33612345678" },
		{ "0033612345678", "33", "33612345678" },
		{ "+33 (0)6 12 34 56 78", "33", "33612345678" },
		{ "33612345678", "33", "33612345678" },
		{ "612345678", "33", "33612345678" },
		{ "+44 7700 900123", "33", "447700900123" },
		{ "15", "33", "c:15" },
		{ "112", "33", "c:112" },
		{ "3900", "33", "c:3900" },
		{ "Banque", "33", "a:banque" },
		{ "FREE Mobile", "33", "a:free mobile" },
		{ "Élodie", "33", "a:elodie" },
		{ "*123#", "33", "s:*123#" },
		{ "#31#0612345678", "33", "s:#31#0612345678" },
		{ "", "33", "" },
		{ "  ", "33", "" },
		/* pays inconnu : la règle de la 0.5, les neuf derniers chiffres */
		{ "0612345678", "", "9:612345678" },
		{ "+33612345678", "", "9:612345678" },
		{ "12345678", "", "12345678" },
		{ "15", "", "c:15" },
		/* pays sans zéro national */
		{ "612345678", "34", "34612345678" },
		{ "+34612345678", "34", "34612345678" },
		{ "5551234567", "1", "15551234567" },
		{ "15551234567", "1", "15551234567" },
		{ "+1 555 123 4567", "1", "15551234567" },
		{ "0612345678", "39", "390612345678" },
	};
	for (size_t i = 0; i < sizeof(cas) / sizeof(cas[0]); i++) {
		char cle[ZCT_CLE];
		zct_cle(cle, cas[i].numero, cas[i].indicatif);
		OK(!strcmp(cle, cas[i].attendu), "clé de « %s » (%s) : « %s », attendu « %s »",
				cas[i].numero, cas[i].indicatif, cle, cas[i].attendu);
	}
	/* deux numéros de pays différents qui finissent pareil ne se confondent plus */
	char a[ZCT_CLE], b[ZCT_CLE];
	zct_cle(a, "+33612345678", "33");
	zct_cle(b, "+49612345678", "33");
	OK(strcmp(a, b), "pays différents confondus");
	/* un numéro court n'est égal à la fin d'aucun autre */
	zct_cle(a, "3900", "33");
	zct_cle(b, "0612343900", "33");
	OK(strcmp(a, b), "numéro court confondu");

	static const struct { const char *in, *out; } plis[] = {
		{ "Élodie", "elodie" }, { "ZOÉ", "zoe" }, { "François Œuvrard", "francois oeuvrard" },
		{ "Jean-Noël", "jean-noel" }, { "Müller", "muller" }, { "Søren", "soren" }, { "Łukasz", "lukasz" },
		{ "Straße", "strasse" }, { "abc 123", "abc 123" }, { "日本", "日本" }, { "e\xcc\x81t\xc3\xa9", "ete" },
		{ "", "" },
	};
	for (size_t i = 0; i < sizeof(plis) / sizeof(plis[0]); i++) {
		char out[100];
		zc_plier(out, sizeof(out), plis[i].in);
		OK(!strcmp(out, plis[i].out), "pliage de « %s » : « %s »", plis[i].in, out);
	}
	char court[5];
	zc_plier(court, sizeof(court), "Œœœœœœ");
	OK(strlen(court) <= 4, "pliage : tampon dépassé");

	OK(zct_utf8_valide("été 日本 😀"), "UTF-8 valide refusé");
	OK(!zct_utf8_valide("caf\xe9"), "latin-1 pris pour de l'UTF-8");
	OK(!zct_utf8_valide("\xc0\x80"), "forme trop longue acceptée");
	OK(!zct_utf8_valide("\xed\xa0\x80"), "demi-codet accepté");
	char rep[40];
	OK(zct_utf8_reparer(rep, sizeof(rep), "caf\xe9 !") == 1 && !strcmp(rep, "caf\xef\xbf\xbd !"), "réparation : « %s »", rep);
	OK(zct_utf8_valide(rep), "réparé mais invalide");

	OK(!strcmp(zct_indicatif_de("fr_FR.UTF-8"), "33"), "indicatif de fr_FR");
	OK(!strcmp(zct_indicatif_de("FR"), "33"), "indicatif de FR");
	OK(!strcmp(zct_indicatif_de("208"), "33"), "indicatif du MCC 208");
	OK(!strcmp(zct_indicatif_de("20815"), "33"), "indicatif du réseau 20815");
	OK(!strcmp(zct_indicatif_de("en_US.UTF-8"), "1"), "indicatif de en_US");
	OK(!strcmp(zct_indicatif_de("C"), ""), "indicatif de C");
	OK(!strcmp(zct_indicatif_de("C.UTF-8"), ""), "indicatif de C.UTF-8");
	OK(!strcmp(zct_indicatif_de(NULL), ""), "indicatif de rien");

	{
		struct zct_modem mc;
		memset(&mc, 0, sizeof(mc));
		snprintf(mc.ecc, sizeof(mc.ecc), "999,08");
		OK(zct_urgence_carte("999", &mc) && zct_urgence_carte("08", &mc) && zct_urgence_carte("112", &mc) && !zct_urgence_carte("99", &mc) && !zct_urgence_carte("9999", &mc) && !zct_urgence_carte("999", NULL), "numéros d'urgence de la carte (ecc)");
		int n = 0;
		for (const char *const *u = zct_urgences(); *u; u++)
			n++;
		OK(n == 11, "onze numéros fixes");
	}
	OK(zct_urgence("112") && zct_urgence("15") && zct_urgence("1 1 2") && !zct_urgence("1120") && !zct_urgence("0612345678") && !zct_urgence(NULL), "numéros d'urgence");
	OK(zct_composable("+33 6 12 34 56 78"), "composable refusé");
	OK(zct_composable("*123#"), "code refusé");
	OK(!zct_composable("Banque"), "lettres composables");
	OK(!zct_composable("06'; rm"), "apostrophe composable");
	OK(!zct_composable(""), "vide composable");
	OK(!zct_composable("06+12"), "plus au milieu");

	char e[60], d[60];
	zct_echapper(e, sizeof(e), "a\nb\tc\\d\re");
	OK(!strcmp(e, "a\\nb\\tc\\\\de"), "échappement : « %s »", e);
	zct_desechapper(d, sizeof(d), e);
	OK(!strcmp(d, "a\nb\tc\\de"), "aller et retour");
	snprintf(d, sizeof(d), "x\\ny");
	zct_desechapper(d, sizeof(d), d);
	OK(!strcmp(d, "x\ny"), "sur place");
}

/* ---- 2. base : création, droits, versions -------------------------------- */

static void essai_base(void)
{
	struct monde m;
	zct *t, *u;
	monde(&m, "base");
	OK(zct_ouvrir(&t, &m.o) == ZCT_OK, "ouverture");
	if (!t)
		return;
	OK(droits(m.dossier) == 0700, "dossier en %o", droits(m.dossier));
	OK(droits(chemin("base/donnees/ztos/telephonie/telephonie.db")) == 0600, "base en %o",
			droits(chemin("base/donnees/ztos/telephonie/telephonie.db")));
	OK(sql_entier(t, "PRAGMA user_version") == ZCT_VERSION, "user_version");
	OK(sql_entier(t, "PRAGMA application_id") == ZCT_APPLICATION_ID, "application_id");
	OK(sql_entier(t, "PRAGMA foreign_keys") == 1, "foreign_keys");
	OK(sql_entier(t, "PRAGMA synchronous") == 2, "synchronous FULL");
	char mode[20];
	sql_texte(t, mode, sizeof(mode), "PRAGMA journal_mode");
	OK(!strcmp(mode, "wal"), "journal %s", mode);
	OK(sql_entier(t, "SELECT count(*) FROM sqlite_master WHERE type = 'table'") == 10, "dix tables");
	OK(!strcmp(zct_indicatif(t), "33"), "indicatif");
	OK(zct_reprise_faite(t), "reprise marquée");
	/* une fiche, pour que le WAL existe */
	struct zct_contact c;
	zct_contact_init(&c);
	snprintf(c.prenom, sizeof(c.prenom), "Ada");
	OK(zct_contact_enregistrer(t, &c) == ZCT_OK, "fiche");
	zct_contact_liberer(&c);
	int wal = droits(chemin("base/donnees/ztos/telephonie/telephonie.db-wal"));
	OK(wal == 0600, "WAL en %o", wal);
	/* seconde connexion, même version */
	OK(zct_ouvrir(&u, &m.o) == ZCT_OK, "seconde connexion");
	OK(u && zct_contact_compter(u) == 1, "la seconde voit la fiche");
	zct_fermer(u);
	zct_fermer(t);

	/* base plus récente que le programme : lecture seule, jamais d'écriture */
	sqlite3 *brut;
	sqlite3_open(chemin("base/donnees/ztos/telephonie/telephonie.db"), &brut);
	sqlite3_exec(brut, "PRAGMA user_version = 99", NULL, NULL, NULL);
	sqlite3_close(brut);
	int rc = zct_ouvrir(&t, &m.o);
	OK(rc == ZCT_TROP_RECENTE && t && zct_lecture_seule(t), "base trop récente : %d", rc);
	if (t) {
		OK(zct_contact_compter(t) == 1, "lecture possible");
		zct_contact_init(&c);
		snprintf(c.prenom, sizeof(c.prenom), "Bob");
		OK(zct_contact_enregistrer(t, &c) == ZCT_REFUS, "écriture refusée");
		OK(zct_ranger(t, NULL) == ZCT_REFUS, "rangement refusé");
		OK(sql_entier(t, "PRAGMA user_version") == 99, "version intacte");
		zct_fermer(t);
	}
	/* un fichier SQLite qui n'est pas à nous */
	struct monde e;
	monde(&e, "etranger");
	char cmd[700];
	snprintf(cmd, sizeof(cmd), "mkdir -p '%s'", e.dossier);
	if (system(cmd) != 0)
		n_echec++;
	sqlite3_open(chemin("etranger/donnees/ztos/telephonie/telephonie.db"), &brut);
	sqlite3_exec(brut, "PRAGMA application_id = 12345; CREATE TABLE x(a)", NULL, NULL, NULL);
	sqlite3_close(brut);
	fflush(stdout);
	/* le refus s'écrit sur la sortie d'erreur : tu le temps de cet essai */
	fflush(stderr);
	int err = dup(2), nul = open("/dev/null", O_WRONLY);
	dup2(nul, 2);
	rc = zct_ouvrir(&t, &e.o);
	fflush(stderr);
	dup2(err, 2);
	close(err);
	close(nul);
	OK(rc == ZCT_ERREUR && !t, "base étrangère ouverte");
}

/* ---- 3. fiches ------------------------------------------------------------ */

struct recolte { int n; char noms[40][200]; int64_t ids[40]; char numeros[40][48]; };

static bool recolter(const struct zct_ligne *l, void *arg)
{
	struct recolte *r = arg;
	if (r->n < 40) {
		snprintf(r->noms[r->n], 200, "%s", l->affichage);
		snprintf(r->numeros[r->n], 48, "%s", l->numero);
		r->ids[r->n] = l->id;
		r->n++;
	}
	return true;
}

static int64_t fiche(zct *t, const char *prenom, const char *nom, const char *numero)
{
	struct zct_contact c;
	zct_contact_init(&c);
	snprintf(c.prenom, sizeof(c.prenom), "%s", prenom);
	snprintf(c.nom, sizeof(c.nom), "%s", nom);
	if (numero)
		zct_contact_ajouter_numero(&c, "mobile", numero);
	int rc = zct_contact_enregistrer(t, &c);
	OK(rc == ZCT_OK, "fiche %s %s : %d (%s)", prenom, nom, rc, zct_erreur(t));
	int64_t id = c.id;
	zct_contact_liberer(&c);
	return id;
}

static void essai_contacts(void)
{
	struct monde m;
	struct zct_contact c, d;
	struct recolte r;
	struct zct_ligne l;
	zct *t;
	monde(&m, "contacts");
	if (zct_ouvrir(&t, &m.o) != ZCT_OK) {
		OK(0, "ouverture");
		return;
	}
	zct_contact_init(&c);
	snprintf(c.prenom, sizeof(c.prenom), "Élodie");
	snprintf(c.nom, sizeof(c.nom), "Martin");
	snprintf(c.surnom, sizeof(c.surnom), "Lolo");
	snprintf(c.note, sizeof(c.note), "ligne 1\nligne 2");
	zct_contact_ajouter_numero(&c, "mobile", "06 00 00 01 01");
	zct_contact_ajouter_numero(&c, "travail", "+33 1 00 00 01 02");
	zct_contact_ajouter_numero(&c, "domicile", "0100000103");
	zct_contact_ajouter_courriel(&c, "personnel", "elodie@exemple.invalid");
	struct zct_adresse *a = zct_contact_ajouter_adresse(&c, "domicile", "1 rue de l'Essai, 75000 Paris");
	snprintf(a->ville, sizeof(a->ville), "Paris");
	OK(zct_contact_enregistrer(t, &c) == ZCT_OK, "création : %s", zct_erreur(t));
	OK(c.id > 0 && !strncmp(c.uid, "l:", 2) && strlen(c.uid) == 18, "uid local « %s »", c.uid);
	OK(!strcmp(c.affichage, "Élodie Martin"), "affichage « %s »", c.affichage);
	OK(c.numeros[0].id && c.numeros[1].id && c.numeros[2].id, "identifiants des numéros");
	int64_t id = c.id, n_travail = c.numeros[1].id;

	OK(zct_contact_lire(t, id, &d) == ZCT_OK, "relecture");
	OK(d.n_numeros == 3 && d.n_courriels == 1 && d.n_adresses == 1, "sous-lignes %d %d %d", d.n_numeros, d.n_courriels, d.n_adresses);
	OK(!strcmp(d.numeros[1].type, "travail") && !strcmp(d.numeros[1].numero, "+33 1 00 00 01 02"), "numéro tel que tapé");
	OK(!strcmp(d.note, "ligne 1\nligne 2") && !strcmp(d.surnom, "Lolo"), "note et surnom");
	OK(!strcmp(d.adresses[0].ville, "Paris") && strstr(d.adresses[0].libre, "Essai"), "adresse");
	zct_contact_liberer(&d);

	/* appel rapide relié à un numéro de la fiche */
	int rang = zct_rapide_poser(t, 0, n_travail, NULL);
	OK(rang == 2, "premier rang libre : %d", rang);
	OK(zct_rapide_rang_de(t, n_travail) == 2, "rang du numéro");
	struct zct_rapide rp;
	OK(zct_rapide_lire(t, 2, &rp) == ZCT_OK && !strcmp(rp.affichage, "Élodie Martin") && rp.contact_id == id, "tuile reliée");

	/* modifier la fiche garde les identifiants des numéros, donc la tuile */
	snprintf(c.nom, sizeof(c.nom), "Durand");
	c.affichage[0] = 0;
	zct_contact_retirer_numero(&c, 0);
	zct_contact_ajouter_numero(&c, "mobile", "0600000199");
	OK(zct_contact_enregistrer(t, &c) == ZCT_OK, "mise à jour");
	OK(zct_contact_lire(t, id, &d) == ZCT_OK && d.n_numeros == 3, "trois numéros après échange");
	OK(d.numeros[0].id == n_travail, "identifiant gardé");
	OK(!strcmp(d.affichage, "Élodie Durand"), "affichage recalculé « %s »", d.affichage);
	zct_contact_liberer(&d);
	OK(zct_rapide_lire(t, 2, &rp) == ZCT_OK && !strcmp(rp.affichage, "Élodie Durand"), "la tuile suit le renommage");
	OK(sql_entier(t, "SELECT count(*) FROM numero") == 3, "pas de numéro orphelin");

	/* retirer le numéro retire sa tuile */
	zct_contact_retirer_numero(&c, 0);
	OK(zct_contact_enregistrer(t, &c) == ZCT_OK, "numéro retiré");
	OK(zct_rapide_lire(t, 2, &rp) == ZCT_ABSENT, "tuile partie avec le numéro");
	zct_contact_liberer(&c);

	/* liste : ordre plié, « Élodie » sous e, « Zoé » sous z */
	fiche(t, "Zoé", "Petit", "0600000201");
	fiche(t, "alice", "Bernard", "0600000202");
	fiche(t, "Émile", "Zola", "0600000203");
	fiche(t, "Jean-Pierre", "Dupont", "+33600000204");
	int64_t bob = fiche(t, "Bob", "", "0600000205");
	memset(&r, 0, sizeof(r));
	OK(zct_contact_lister(t, NULL, 0, 0, 0, recolter, &r) == 6, "six fiches");
	OK(!strcmp(r.noms[0], "alice Bernard") && !strcmp(r.noms[1], "Bob") && !strcmp(r.noms[2], "Élodie Durand") &&
			!strcmp(r.noms[3], "Émile Zola") && !strcmp(r.noms[5], "Zoé Petit"), "ordre : %s, %s, %s, %s, %s, %s",
			r.noms[0], r.noms[1], r.noms[2], r.noms[3], r.noms[4], r.noms[5]);
	/* par tranches */
	memset(&r, 0, sizeof(r));
	OK(zct_contact_lister(t, NULL, 0, 2, 2, recolter, &r) == 2 && !strcmp(r.noms[0], "Élodie Durand"), "tranche");
	/* recherche sans accents, dans les deux sens */
	memset(&r, 0, sizeof(r));
	OK(zct_contact_lister(t, "elodie", 0, 0, 0, recolter, &r) == 1, "« elodie » trouve Élodie");
	memset(&r, 0, sizeof(r));
	OK(zct_contact_lister(t, "ÉMILE", 0, 0, 0, recolter, &r) == 1, "« ÉMILE » trouve Émile");
	memset(&r, 0, sizeof(r));
	OK(zct_contact_lister(t, "lolo", 0, 0, 0, recolter, &r) == 1, "par le surnom");
	memset(&r, 0, sizeof(r));
	OK(zct_contact_lister(t, "0600000204", 0, 0, 0, recolter, &r) == 1 && !strcmp(r.noms[0], "Jean-Pierre Dupont"),
			"« 06… » trouve un numéro tapé en +33");
	memset(&r, 0, sizeof(r));
	OK(zct_contact_lister(t, "06 00 00 02", 0, 0, 0, recolter, &r) == 5, "morceau de numéro : %d", r.n);
	memset(&r, 0, sizeof(r));
	OK(zct_contact_lister(t, "100%_", 0, 0, 0, recolter, &r) == 0, "jokers neutralisés");

	/* à qui est ce numéro */
	OK(zct_contact_du_numero(t, "+33 6 00 00 02 01", &l) == ZCT_OK && !strcmp(l.affichage, "Zoé Petit"), "du numéro (+33)");
	OK(zct_contact_du_numero(t, "0600000204", &l) == ZCT_OK && !strcmp(l.affichage, "Jean-Pierre Dupont"), "du numéro (06)");
	OK(zct_contact_du_numero(t, "0600009999", &l) == ZCT_ABSENT, "numéro inconnu");
	OK(zct_contact_du_numero(t, "", &l) == ZCT_ABSENT, "numéro vide");

	/* suggestions du clavier : 5326 = « jean », 387 = « dup… » ; chiffres d'un numéro */
	memset(&r, 0, sizeof(r));
	OK(zct_contact_suggerer(t, "5326", 10, recolter, &r) == 1 && !strcmp(r.noms[0], "Jean-Pierre Dupont"), "touches 5326 : %d", r.n);
	memset(&r, 0, sizeof(r));
	OK(zct_contact_suggerer(t, "3876", 10, recolter, &r) == 1, "touches 3876 (second mot) : %d", r.n);
	memset(&r, 0, sizeof(r));
	OK(zct_contact_suggerer(t, "743773", 10, recolter, &r) == 1, "touches du second prénom : %d", r.n);
	memset(&r, 0, sizeof(r));
	OK(zct_contact_suggerer(t, "060000020", 10, recolter, &r) == 5, "début de numéro : %d", r.n);

	/* favoris */
	OK(zct_contact_favori(t, bob, true) == ZCT_OK, "favori");
	memset(&r, 0, sizeof(r));
	OK(zct_contact_lister(t, NULL, 1, 0, 0, recolter, &r) == 1 && !strcmp(r.noms[0], "Bob"), "liste des favoris");
	OK(zct_contact_favori(t, 99999, true) == ZCT_ABSENT, "favori d'une fiche absente");

	/* appel rapide d'un numéro sans fiche, puis une fiche le reçoit */
	OK(zct_rapide_poser(t, 5, 0, "0600000300") == 5, "numéro seul au rang 5");
	OK(zct_rapide_poser(t, 0, 0, "0600000301") == 2, "rang libre suivant");
	OK(zct_rapide_poser(t, 0, 0, "Banque") == ZCT_REFUS, "tuile non composable");
	OK(zct_rapide_lire(t, 5, &rp) == ZCT_OK && !rp.contact_id && !strcmp(rp.numero, "0600000300"), "tuile seule");
	fiche(t, "Carla", "Neuve", "+33 6 00 00 03 00");
	OK(zct_rapide_lire(t, 5, &rp) == ZCT_OK && !strcmp(rp.affichage, "Carla Neuve"), "la tuile seule trouve sa fiche");
	/* un numéro n'a qu'une tuile */
	OK(zct_rapide_poser(t, 7, 0, "0600000300") == 7 && zct_rapide_lire(t, 5, &rp) == ZCT_ABSENT, "tuile déplacée");
	OK(zct_rapide_retirer(t, 7) == ZCT_OK && zct_rapide_lire(t, 7, &rp) == ZCT_ABSENT, "tuile retirée");

	/* suppression : locale effacée ; Google marquée, et elle ne se montre plus */
	OK(zct_contact_supprimer(t, bob) == ZCT_OK && sql_entier(t, "SELECT count(*) FROM contact WHERE id = %lld", (long long)bob) == 0,
			"fiche locale effacée");
	OK(sql_entier(t, "SELECT count(*) FROM numero WHERE contact_id = %lld", (long long)bob) == 0, "ses numéros aussi");
	zct_contact_init(&c);
	snprintf(c.prenom, sizeof(c.prenom), "Gina");
	snprintf(c.uid, sizeof(c.uid), "g:people/c1");
	snprintf(c.source, sizeof(c.source), "google");
	zct_contact_ajouter_numero(&c, "mobile", "0600000400");
	OK(zct_contact_enregistrer(t, &c) == ZCT_OK, "fiche Google");
	OK(zct_rapide_poser(t, 9, c.numeros[0].id, NULL) == 9, "sa tuile");
	OK(zct_contact_supprimer(t, c.id) == ZCT_OK, "suppression Google");
	OK(sql_entier(t, "SELECT count(*) FROM contact WHERE uid = 'g:people/c1' AND supprime_le IS NOT NULL") == 1, "gardée, marquée");
	OK(zct_contact_du_numero(t, "0600000400", &l) == ZCT_ABSENT, "plus montrée");
	OK(zct_rapide_lire(t, 9, &rp) == ZCT_ABSENT, "sa tuile est partie");
	OK(zct_contact_lire(t, c.id, &d) == ZCT_ABSENT, "plus lisible");
	zct_contact_liberer(&c);

	/* une fiche vide est refusée ; une fiche sans nom prend son numéro */
	zct_contact_init(&c);
	OK(zct_contact_enregistrer(t, &c) == ZCT_REFUS, "fiche vide");
	zct_contact_ajouter_numero(&c, "mobile", "0600000500");
	OK(zct_contact_enregistrer(t, &c) == ZCT_OK && !strcmp(c.affichage, "0600000500"), "fiche sans nom");
	zct_contact_liberer(&c);

	/* vCard */
	FILE *f = fopen(chemin("contacts/tous.vcf"), "w+");
	int n = zct_vcard_ecrire(t, f, 0);
	OK(n == zct_contact_compter(t), "vCard : %d fiches", n);
	fclose(f);
	OK(zct_vcard_fichier(t, chemin("contacts/une.vcf"), id) == 1, "vCard d'une fiche");
	OK(droits(chemin("contacts/une.vcf")) == 0600, "vCard en 0600");
	char *texte = NULL;
	size_t cap = 0;
	f = fopen(chemin("contacts/une.vcf"), "r");
	ssize_t lu = getdelim(&texte, &cap, 0, f);
	fclose(f);
	OK(lu > 0 && strstr(texte, "BEGIN:VCARD\r\nVERSION:3.0\r\n") == texte, "en-tête vCard");
	OK(lu > 0 && strstr(texte, "N:Durand;Élodie;;;\r\n"), "N");
	OK(lu > 0 && strstr(texte, "FN:Élodie Durand\r\n"), "FN");
	OK(lu > 0 && strstr(texte, "NICKNAME:Lolo\r\n"), "NICKNAME");
	OK(lu > 0 && strstr(texte, "TEL;TYPE=HOME:0100000103\r\n"), "TEL");
	OK(lu > 0 && strstr(texte, "EMAIL;TYPE=INTERNET:elodie@exemple.invalid\r\n"), "EMAIL");
	OK(lu > 0 && strstr(texte, "NOTE:ligne 1\\nligne 2\r\n"), "NOTE échappée");
	OK(lu > 0 && strstr(texte, "ADR;TYPE=HOME:;;1 rue de l'Essai\\, 75000 Paris;Paris;;;\r\n"), "ADR");
	OK(lu > 0 && strstr(texte, "END:VCARD\r\n"), "fin vCard");
	bool replie = true;
	for (char *p = texte, *q; lu > 0 && (q = strstr(p, "\r\n")); p = q + 2)
		if (q - p > 75)
			replie = false;
	OK(replie, "lignes de 75 octets au plus");
	free(texte);
	zct_fermer(t);
}

/* ---- 4. dépôts de zmodemd -------------------------------------------------- */

struct appels { int n; struct zct_appel a[20]; };
static bool recolter_appel(const struct zct_appel *a, void *arg)
{
	struct appels *r = arg;
	if (r->n < 20)
		r->a[r->n++] = *a;
	return true;
}

struct messages { int n; char texte[20][200]; char etat[20][10]; char sens[20][8]; };
static bool recolter_message(const struct zct_message *m, void *arg)
{
	struct messages *r = arg;
	if (r->n < 20) {
		snprintf(r->texte[r->n], 200, "%s", m->texte);
		snprintf(r->etat[r->n], 10, "%s", m->etat);
		snprintf(r->sens[r->n], 8, "%s", m->sens);
		r->n++;
	}
	return true;
}

struct fils { int n; struct zct_fil f[20]; };
static bool recolter_fil(const struct zct_fil *f, void *arg)
{
	struct fils *r = arg;
	if (r->n < 20)
		r->f[r->n++] = *f;
	return true;
}

static void essai_depots(void)
{
	struct monde m;
	struct zct_rangement r;
	struct appels ap;
	struct messages ms;
	struct fils fl;
	zct *t, *u;
	monde(&m, "depots");
	m.o.ancien = "";
	OK(zct_ouvrir(&t, &m.o) == ZCT_OK, "ouverture sans dépôt");
	if (!t)
		return;
	OK(zct_ranger(t, &r) == ZCT_OK && !r.appels && !r.recus, "rien à ranger");
	int64_t zoe = fiche(t, "Zoé", "Petit", "06 00 00 02 01");

	ecrire(m.appels, "a", "in\t1799990000\t+33600000201\t42\n");
	ecrire(m.appels, "a", "missed\t1799990100\t0600000777\t0\n");
	ecrire(m.appels, "a", "out\t1799990200\t0600000201\t7\tbusy\n");	/* cinquième champ : la 0.6 */
	ecrire(m.appels, "a", "out\t1799990250\t0600000201\t0\tnoanswer\n");
	ecrire(m.appels, "a", "out\t1799990260\t0600000201\t0\tinventé\n");
	ecrire(m.appels, "a", "missed\t1799990300\t\t0\n");			/* masqué : la 0.6 */
	ecrire(m.appels, "a", "n'importe quoi\n");
	ecrire(m.appels, "a", "in\t1799990400\t0600000");			/* ligne en cours d'écriture */
	OK(zct_ranger(t, &r) == ZCT_OK && r.appels == 6 && r.ecartees == 1, "appels rangés : %d, écartées %d", r.appels, r.ecartees);
	OK(zct_ranger(t, &r) == ZCT_OK && r.appels == 0, "pas deux fois");
	ecrire(m.appels, "a", "201\t3\n");	/* la ligne se finit */
	OK(zct_ranger(t, &r) == ZCT_OK && r.appels == 1, "la ligne finie est rangée : %d", r.appels);
	memset(&ap, 0, sizeof(ap));
	OK(zct_appel_lister(t, 0, 0, recolter_appel, &ap) == 7, "sept appels");
	OK(sql_entier(t, "SELECT count(*) FROM appel WHERE fin = 'noanswer'") == 1 && sql_entier(t, "SELECT count(*) FROM appel WHERE debut = 1799990260 AND fin = ''") == 1, "causes de fin de la 0.6, mot inconnu lu comme rien");
	OK(ap.a[0].debut == 1799990400 && !strcmp(ap.a[0].sens, "entrant") && ap.a[0].duree == 3, "le plus récent d'abord");
	OK(ap.a[0].contact_id == zoe && !strcmp(ap.a[0].affichage, "Zoé Petit"), "joint à la fiche (06 contre +33)");
	OK(!strcmp(ap.a[1].sens, "manque") && !ap.a[1].numero[0] && !ap.a[1].contact_id, "appel masqué au journal");
	OK(!strcmp(ap.a[4].sens, "sortant") && !strcmp(ap.a[4].fin, "busy"), "cause de fin");
	OK(!strcmp(ap.a[5].sens, "manque") && !ap.a[5].vu && !ap.a[5].contact_id, "manqué, non vu, sans fiche");
	OK(zct_appel_manques_non_vus(t) == 2, "deux manqués non vus");
	OK(zct_appel_tout_vu(t) == ZCT_OK && zct_appel_manques_non_vus(t) == 0, "tout vu");
	memset(&ap, 0, sizeof(ap));
	OK(zct_appel_du_numero(t, "+33 6 00 00 02 01", 0, recolter_appel, &ap) == 5, "appels d'un numéro : %d", ap.n);
	memset(&ap, 0, sizeof(ap));
	OK(zct_appel_lister(t, 5, 10, recolter_appel, &ap) == 2 && ap.a[0].debut == 1799990100, "tranche du journal");

	/* SMS : reçus, verdicts sans jeton (0.5) et avec (0.6) */
	ecrire(m.sms, "a", "in\t1799991000\t+33600000201\tBonjour\\nça va ? \\\\o/\n");
	ecrire(m.sms, "a", "in\t1799991001\tBanque\tVotre code est 000000\n");
	OK(zct_ranger(t, &r) == ZCT_OK && r.recus == 2, "SMS reçus : %d", r.recus);
	int64_t fil;
	OK(zct_fil_de(t, "06 00 00 02 01", false, &fil) == ZCT_OK, "fil par le numéro national");
	memset(&ms, 0, sizeof(ms));
	OK(zct_fil_messages(t, fil, 0, 0, recolter_message, &ms) == 1 && !strcmp(ms.texte[0], "Bonjour\nça va ? \\o/"), "texte rendu : « %s »", ms.texte[0]);
	OK(zct_message_non_lus(t) == 2, "deux non lus");
	OK(zct_fil_marquer_lu(t, fil) == ZCT_OK && zct_message_non_lus(t) == 1, "fil lu");

	char jeton[24], jeton2[24];
	int64_t mid;
	OK(zct_message_preparer(t, "0600000201", "réponse 1", jeton, &mid) == ZCT_OK && jeton[0] == 'j' && strlen(jeton) == 17, "message préparé, jeton « %s »", jeton);
	OK(zct_message_preparer(t, "0600000201", "réponse 2", jeton2, NULL) == ZCT_OK && strcmp(jeton, jeton2), "second jeton");
	/* le verdict du second arrive d'abord : avec le jeton, pas d'erreur de rapprochement */
	ecrire(m.sms, "a", "out\t1800000001\t0600000201\tfailed\t%s\n", jeton2);
	ecrire(m.sms, "a", "out\t1800000002\t0600000201\tok\t%s\n", jeton);
	OK(zct_ranger(t, &r) == ZCT_OK && r.verdicts == 2, "verdicts : %d", r.verdicts);
	memset(&ms, 0, sizeof(ms));
	zct_fil_messages(t, fil, 0, 0, recolter_message, &ms);
	OK(ms.n == 3 && !strcmp(ms.etat[1], "envoye") && !strcmp(ms.etat[2], "echec"), "états par jeton : %s, %s", ms.etat[1], ms.etat[2]);
	/* un verdict de la 0.5, sans jeton, ne touche pas un message qui a un jeton */
	OK(zct_message_preparer(t, "0600000201", "réponse 3", jeton, NULL) == ZCT_OK, "troisième");
	ecrire(m.sms, "a", "out\t1800000003\t0600000201\tok\n");
	zct_ranger(t, &r);
	OK(sql_entier(t, "SELECT count(*) FROM message WHERE etat = 'attente'") == 1, "le verdict sans jeton ne se trompe pas de message");
	int64_t sans;
	OK(zct_message_preparer(t, "0600000201", "sans jeton", NULL, &sans) == ZCT_OK && sql_entier(t, "SELECT count(*) FROM message WHERE id = %lld AND jeton IS NULL", (long long)sans) == 1, "envoi sans jeton (zmodemd de la 0.5)");
	ecrire(m.sms, "a", "out\t1800000004\t0600000201\tok\n");
	zct_ranger(t, &r);
	OK(sql_entier(t, "SELECT etat FROM message WHERE id = %lld", (long long)sans) >= 0 && sql_entier(t, "SELECT count(*) FROM message WHERE id = %lld AND etat = 'envoye'", (long long)sans) == 1, "son verdict sans jeton le rejoint");
	OK(zct_message_perimer(t, 900) == 0, "rien de périmé à l'instant");
	zct_fermer(t);
	m.o.maintenant += 1000;
	OK(zct_ouvrir(&t, &m.o) == ZCT_OK, "réouverture");
	OK(zct_message_perimer(t, 900) == 1 && sql_entier(t, "SELECT count(*) FROM message WHERE etat = 'attente'") == 0, "en attente depuis 1 000 s : échec");

	/* renvoi : le même message, pas un second (demande du shell 2) */
	{
		char j1[24], j2[24], texte[64];
		int64_t idr, f;
		struct zct_message mr;
		int n0 = zct_message_compter(t);
		OK(zct_message_preparer(t, "0600000301", "à renvoyer", j1, &idr) == ZCT_OK, "message à renvoyer");
		OK(zct_message_renvoyer(t, idr, j2) == ZCT_REFUS, "en attente : pas de renvoi");
		zct_message_verdict(t, j1, false);
		OK(zct_message_renvoyer(t, idr, j2) == ZCT_OK && strcmp(j1, j2), "en échec : renvoyé, jeton neuf");
		OK(zct_message_compter(t) == n0 + 1, "pas de second message");
		OK(zct_message_lire(t, idr, &mr, texte, sizeof(texte)) == ZCT_OK && !strcmp(mr.etat, "attente") && !strcmp(mr.jeton, j2) && !strcmp(texte, "à renvoyer"), "relu : en attente, jeton neuf");
		OK(sql_entier(t, "SELECT essais FROM message WHERE id = %lld", (long long)idr) == 1, "un essai de plus");
		ecrire(m.sms, "a", "out\t1800000500\t0600000301\tok\t%s\n", j1);
		zct_ranger(t, &r);
		zct_message_lire(t, idr, &mr, texte, sizeof(texte));
		OK(!strcmp(mr.etat, "attente"), "le verdict de l'ancien jeton ne compte plus");
		ecrire(m.sms, "a", "out\t1800000501\t0600000301\tok\t%s\n", j2);
		zct_ranger(t, &r);
		zct_message_lire(t, idr, &mr, texte, sizeof(texte));
		OK(!strcmp(mr.etat, "envoye"), "le verdict du jeton neuf le rejoint");
		OK(zct_message_renvoyer(t, 999999, j2) == ZCT_ABSENT, "identifiant inconnu");
		OK(zct_message_lire(t, 999999, &mr, texte, sizeof(texte)) == ZCT_ABSENT, "lire : inconnu");
		/* la place dans le fil : trois de plus, le premier a deux plus récents */
		int64_t a1, a2, a3;
		zct_message_preparer(t, "0600000302", "un", NULL, &a1);
		zct_message_preparer(t, "0600000302", "deux", NULL, &a2);
		zct_message_preparer(t, "0600000302", "trois", NULL, &a3);
		OK(zct_message_place(t, a1, &f) == 2 && zct_message_place(t, a3, NULL) == 0, "place dans le fil");
		struct messages tr;
		memset(&tr, 0, sizeof(tr));
		zct_fil_messages(t, f, zct_message_place(t, a2, NULL), 1, recolter_message, &tr);
		OK(tr.n == 1 && !strcmp(tr.texte[0], "deux"), "la place donne la tranche qui commence par lui");
		OK(zct_message_place(t, 999999, NULL) == ZCT_ABSENT, "place : inconnu");
		zct_fil_supprimer(t, f);
		int64_t f3;
		zct_fil_de(t, "0600000301", false, &f3);
		zct_fil_supprimer(t, f3);
	}
	/* la liste des fils : le plus récent d'abord, nom de la fiche, non lus, aperçu */
	memset(&fl, 0, sizeof(fl));
	OK(zct_fil_lister(t, 0, 0, recolter_fil, &fl) == 2, "deux fils");
	OK(fl.f[0].contact_id == zoe && !strcmp(fl.f[0].affichage, "Zoé Petit") && !strcmp(fl.f[0].apercu, "sans jeton") && !strcmp(fl.f[0].etat, "envoye"), "premier fil : %s, « %s », %s", fl.f[0].affichage, fl.f[0].apercu, fl.f[0].etat);
	OK(!strcmp(fl.f[1].adresse, "Banque") && fl.f[1].non_lus == 1 && !fl.f[1].contact_id, "fil d'un expéditeur en lettres");
	/* brouillon */
	OK(zct_fil_brouillon(t, fl.f[1].id, "à finir") == ZCT_OK, "brouillon");
	char br[40];
	OK(zct_fil_brouillon_lire(t, fl.f[1].id, br, sizeof(br)) == ZCT_OK && !strcmp(br, "à finir"), "brouillon relu");
	memset(&fl, 0, sizeof(fl));
	zct_fil_lister(t, 0, 0, recolter_fil, &fl);
	OK(fl.f[0].brouillon && !strcmp(fl.f[0].apercu, "à finir"), "le brouillon remonte son fil et s'y montre");
	/* un fil supprimé l'est vraiment */
	int avant = zct_message_compter(t);
	OK(zct_fil_supprimer(t, fil) == ZCT_OK && zct_message_compter(t) == avant - 5, "fil supprimé, ses messages aussi");

	/* deux connexions : la même ligne n'est jamais rangée deux fois */
	OK(zct_ouvrir(&u, &m.o) == ZCT_OK, "seconde connexion");
	ecrire(m.appels, "a", "in\t1799995000\t0600000888\t5\n");
	struct zct_rangement r2;
	zct_ranger(t, &r);
	zct_ranger(u, &r2);
	OK(r.appels + r2.appels == 1, "rangée une fois : %d + %d", r.appels, r2.appels);
	OK(zct_appel_compter(u) == 8, "huit appels vus des deux");

	/* le dépôt est remplacé (autre inode) avec des lignes déjà rangées : pas de doublon */
	char cmd[1400];
	snprintf(cmd, sizeof(cmd), "cp '%s' '%s.copie' && mv '%s.copie' '%s'", m.appels, m.appels, m.appels, m.appels);
	if (system(cmd) != 0)
		n_echec++;
	ecrire(m.appels, "a", "out\t1799996000\t0600000999\t9\n");
	OK(zct_ranger(t, &r) == ZCT_OK && r.appels == 1 && zct_appel_compter(t) == 9, "fichier remplacé : %d rangé, %d au total", r.appels, zct_appel_compter(t));
	/* le dépôt est raccourci par le début (commande « range » de la 0.6) */
	ecrire(m.sms, "w", "in\t1799997000\t0600000201\tAprès le ménage\n");
	OK(zct_ranger(t, &r) == ZCT_OK && r.recus == 1, "dépôt raccourci : %d reçu", r.recus);
	/* un dépôt illisible n'est pas une erreur de la base */
	chmod(m.sms, 0);
	ecrire(m.appels, "a", "in\t1799998000\t0600000201\t1\n");
	OK(zct_ranger(t, &r) == ZCT_OK && r.appels == 1, "dépôt illisible ignoré, l'autre rangé");
	chmod(m.sms, 0644);
	zct_fermer(u);
	zct_fermer(t);
}

/* ---- 5. reprise des fichiers de la 0.5 ------------------------------------- */

#define R_CONTACTS 2150		/* plus que les 2 000 de la 0.5 */
#define R_APPELS 400		/* plus que les 150 */
#define R_RECUS 700		/* plus que les 250 lus */
#define R_ENVOIS 600

/* L'état d'un envoi selon la 0.5 (ztmessages.c, load), refait ici sans la base. */
static int etat_05[R_ENVOIS];	/* 0 attente, 1 envoyé, 2 échec */

static long taille(const char *fichier)
{
	struct stat st;
	return stat(fichier, &st) == 0 ? (long)st.st_size : -1;
}

static long date(const char *fichier)
{
	struct stat st;
	return stat(fichier, &st) == 0 ? (long)st.st_mtime : -1;
}

static void essai_reprise(void)
{
	struct monde m;
	struct zct_reprise r;
	struct zct_ligne l;
	FILE *f;
	zct *t;
	monde(&m, "reprise");

	/* contacts : nom, mobile, autre, e-mail, note, uid */
	f = fopen(chemin("reprise/ancien/contacts"), "w");
	for (int i = 0; i < R_CONTACTS; i++)
		fprintf(f, "Prénom%d Nom%d\t06%08d\t%s\t%s\tnote %d\t%s\n", i, i, 10000000 + i,
				i % 3 == 0 ? "+33100000000" : "", i % 2 ? "p@exemple.invalid" : "", i,
				i % 5 == 0 ? "" : i % 5 == 1 ? "g:people/c" : "");
	fprintf(f, "Jean Pierre de La Tour\t0700000001\t\t\t\t\n");		/* dernier mot = nom */
	fprintf(f, "Cher\t0700000002\n");					/* un mot, champs manquants */
	fprintf(f, "\t0700000003\t\t\t\t\n");					/* sans nom, mais un numéro */
	fprintf(f, "\t\t\t\t\t\n");						/* vide : écartée */
	fprintf(f, "Ren\xe9 Latin\t0700000004\t\t\t\t\n");			/* octet invalide */
	fprintf(f, "Photo Graphe\t0700000005\t\t\t\tg:people/photo\n");
	fprintf(f, "Double Uid\t0700000006\t\t\t\tg:people/photo\n");	/* uid déjà pris */
	char longue[401];
	memset(longue, 'x', sizeof(longue) - 1);
	longue[sizeof(longue) - 1] = 0;
	fprintf(f, "Longue Note\t0700000007\t\t\t%s\t\n", longue);		/* plus que les 512 octets de la 0.5 */
	fprintf(f, "Sans Fin\t0700000008\t\t\t\t");				/* dernière ligne sans fin de ligne */
	fclose(f);
	int contacts_attendus = R_CONTACTS + 8;
	/* la photo que la synchronisation avait laissée : FNV-1a 64 de l'uid */
	mkdir(chemin("reprise/ancien/contact-photos"), 0700);
	uint64_t h = 0xcbf29ce484222325ULL;
	for (const char *p = "g:people/photo"; *p; p++)
		h = (h ^ (unsigned char)*p) * 0x100000001b3ULL;
	char photo[40];
	snprintf(photo, sizeof(photo), "%016llx.jpg", (unsigned long long)h);
	ecrire(chemin("reprise/ancien/contact-photos/%s", photo), "w", "pas un vrai JPEG");

	ecrire(chemin("reprise/ancien/speeddial"), "w",
			"0610000007\tVieux Nom\n+33700000001\tJP\n0799999999\tSans fiche\n\tvide\nsans tabulation\n");

	f = fopen(m.appels, "w");
	for (int i = 0; i < R_APPELS; i++)
		fprintf(f, "%s\t%d\t06%08d\t%d\n", i % 3 == 0 ? "in" : i % 3 == 1 ? "out" : "missed", 1700000000 + i * 60, 10000000 + i % 50, i % 3 == 2 ? 0 : i);
	fclose(f);

	/* messages envoyés (fichier de l'utilisateur) et journal de zmodemd */
	f = fopen(chemin("reprise/ancien/messages"), "w");
	for (int i = 0; i < R_ENVOIS; i++)
		fprintf(f, "out\t%d\t06%08d\tenvoi %d\\nligne 2\\\\fin\n", 1750000000 + i * 100, 10000000 + i % 20, i);
	fprintf(f, "out\t1750900000\t\torphelin\n");	/* sans numéro : écartée, comme en 0.5 */
	fclose(f);
	f = fopen(m.sms, "w");
	for (int i = 0; i < R_RECUS; i++)
		fprintf(f, "in\t%d\t%s%08d\treçu %d\\nsuite\n", 1750000000 + i * 90, i % 2 ? "+336" : "06", 10000000 + i % 20, i);
	/* verdicts : deux envois sur trois ; un sur neuf « failed » */
	for (int i = 0; i < R_ENVOIS; i++) {
		etat_05[i] = 0;
		if (i % 3 == 2)
			continue;
		fprintf(f, "out\t%d\t+336%08d\t%s\n", 1750000000 + i * 100 + 1, 10000000 + i % 20, i % 9 == 0 ? "failed" : "ok");
	}
	fprintf(f, "in\t1750999999\tBanque\tcode\n");
	fprintf(f, "in\t1750999998\t0612345\tcoup");	/* ligne en cours d'écriture : attendra */
	fclose(f);
	/* l'état selon la 0.5 : chaque verdict va au plus ancien envoi encore en attente
	 * vers ce numéro, parti au plus 2 s après */
	for (int v = 0; v < R_ENVOIS; v++) {
		if (v % 3 == 2)
			continue;
		long quand = 1750000000 + v * 100 + 1;
		for (int i = 0; i < R_ENVOIS; i++)
			if (etat_05[i] == 0 && i % 20 == v % 20 && 1750000000 + i * 100 <= quand + 2) {
				etat_05[i] = v % 9 == 0 ? 2 : 1;
				break;
			}
	}
	int attendus[3] = { 0, 0, 0 };
	for (int i = 0; i < R_ENVOIS; i++) {
		if (etat_05[i] == 0)
			etat_05[i] = 2;		/* plus de 900 s sans verdict : « non envoyé » */
		attendus[etat_05[i]]++;
	}

	/* un fil supprimé (numéro 3) à mi-parcours, des marques de lecture, des brouillons */
	ecrire(chemin("reprise/ancien/messages.hidden"), "w", "0610000003\t1750030000\n+33610000003\t1750020000\n");
	ecrire(chemin("reprise/ancien/messages.read"), "w", "0610000004\t1750010000\n0610000004\t1750040000\nBanque\t1750999999\n");
	ecrire(chemin("reprise/ancien/messages.drafts"), "w", "0610000005\t1751000000\tpremier jet\n0610000005\t1751000100\tbrouillon\\nfinal\n0788888888\t1751000200\tsans fil\n");

	long t_contacts = taille(chemin("reprise/ancien/contacts")), d_contacts = date(chemin("reprise/ancien/contacts"));
	long t_sms = taille(m.sms), t_appels = taille(m.appels), t_msg = taille(chemin("reprise/ancien/messages"));

	double debut = chrono();
	OK(zct_ouvrir(&t, &m.o) == ZCT_OK, "ouverture avec reprise");
	if (!t)
		return;
	printf("  reprise : %.2f s (%d contacts, %d appels, %d reçus, %d envois)\n", chrono() - debut, contacts_attendus, R_APPELS, R_RECUS + 1, R_ENVOIS);

	/* les anciens fichiers sont intacts */
	OK(taille(chemin("reprise/ancien/contacts")) == t_contacts && date(chemin("reprise/ancien/contacts")) == d_contacts, "contacts intact");
	OK(taille(m.sms) == t_sms && taille(m.appels) == t_appels && taille(chemin("reprise/ancien/messages")) == t_msg, "dépôts et messages intacts");
	OK(access(chemin("reprise/ancien/contact-photos/%s", photo), R_OK) == 0, "photo d'origine intacte");

	/* contacts : tous, au-delà des 2 000 */
	OK(zct_contact_compter(t) == contacts_attendus, "contacts : %d, attendu %d", zct_contact_compter(t), contacts_attendus);
	int trouves = 0;
	for (int i = 0; i < R_CONTACTS; i++) {
		char num[20], nom[60];
		snprintf(num, sizeof(num), "06%08d", 10000000 + i);
		snprintf(nom, sizeof(nom), "Prénom%d Nom%d", i, i);
		if (zct_contact_du_numero(t, num, &l) == ZCT_OK && !strcmp(l.affichage, nom))
			trouves++;
	}
	OK(trouves == R_CONTACTS, "chaque contact retrouvé par son numéro : %d", trouves);
	OK(sql_entier(t, "SELECT count(*) FROM numero") == R_CONTACTS + 8 + (R_CONTACTS + 2) / 3, "numéros : %lld", (long long)sql_entier(t, "SELECT count(*) FROM numero"));
	OK(sql_entier(t, "SELECT count(*) FROM courriel") == R_CONTACTS / 2, "e-mails");
	OK(sql_entier(t, "SELECT count(*) FROM contact WHERE note = 'note 1234' AND prenom = 'Prénom1234' AND nom = 'Nom1234'") == 1, "note et découpe");
	OK(sql_entier(t, "SELECT count(*) FROM contact WHERE source = 'google'") == 2, "sources : %lld Google",
			(long long)sql_entier(t, "SELECT count(*) FROM contact WHERE source = 'google'"));
	OK(sql_entier(t, "SELECT count(*) FROM contact WHERE prenom = 'Jean Pierre de La' AND nom = 'Tour' AND affichage = 'Jean Pierre de La Tour'") == 1, "dernier mot = nom, affichage inchangé");
	OK(sql_entier(t, "SELECT count(*) FROM contact WHERE prenom = 'Cher' AND nom = ''") == 1, "un seul mot = prénom");
	OK(sql_entier(t, "SELECT count(*) FROM contact WHERE affichage = '0700000003'") == 1, "ligne sans nom gardée par son numéro");
	OK(sql_entier(t, "SELECT count(*) FROM contact WHERE affichage = 'Ren\xef\xbf\xbd Latin'") == 1, "octet invalide remplacé, fiche gardée");
	OK(sql_entier(t, "SELECT length(note) FROM contact WHERE affichage = 'Longue Note'") == 400, "note plus longue que les 96 octets de la 0.5, entière");
	OK(sql_entier(t, "SELECT count(*) FROM contact WHERE affichage = 'Sans Fin'") == 1, "dernière ligne sans fin de ligne");
	OK(sql_entier(t, "SELECT count(*) FROM contact WHERE uid = 'g:people/photo' AND photo = '%s' AND photo_source = 'google' AND affichage = 'Photo Graphe'", photo) == 1, "photo reprise");
	OK(access(chemin("reprise/donnees/ztos/telephonie/photos/%s", photo), R_OK) == 0 && droits(chemin("reprise/donnees/ztos/telephonie/photos/%s", photo)) == 0600, "photo copiée en 0600");
	OK(sql_entier(t, "SELECT count(*) FROM contact WHERE affichage = 'Double Uid' AND source = 'local' AND uid LIKE 'l:%%'") == 1, "uid en double : fiche gardée, uid local");
	OK(sql_entier(t, "SELECT count(*) FROM contact WHERE uid = ''") == 0, "aucun uid vide");

	/* appel rapide : relié à la fiche quand le numéro y est */
	struct zct_rapide rp;
	OK(zct_rapide_lire(t, 2, &rp) == ZCT_OK && rp.numero_id && !strcmp(rp.affichage, "Prénom7 Nom7"), "tuile 2 reliée, au nom d'aujourd'hui : « %s »", rp.affichage);
	OK(zct_rapide_lire(t, 3, &rp) == ZCT_OK && rp.numero_id && !strcmp(rp.affichage, "Jean Pierre de La Tour"), "tuile 3 reliée malgré +33");
	OK(zct_rapide_lire(t, 4, &rp) == ZCT_OK && !rp.numero_id && !strcmp(rp.numero, "0799999999"), "tuile 4 : numéro sans fiche, gardé seul");
	OK(sql_entier(t, "SELECT count(*) FROM appel_rapide") == 3, "trois tuiles");

	/* appels : tous, au-delà des 150 */
	OK(zct_appel_compter(t) == R_APPELS, "appels : %d", zct_appel_compter(t));
	OK(sql_entier(t, "SELECT count(*) FROM appel WHERE sens = 'manque'") == R_APPELS / 3, "manqués");
	OK(sql_entier(t, "SELECT duree FROM appel WHERE debut = %d", 1700000000 + 399 * 60) == 399, "durée du dernier");

	/* messages reçus : tous sauf ceux du fil supprimé, antérieurs à sa marque */
	int caches_recus = 0, caches_envois = 0;
	for (int i = 0; i < R_RECUS; i++)
		if (i % 20 == 3 && 1750000000 + i * 90 <= 1750030000)
			caches_recus++;
	for (int i = 0; i < R_ENVOIS; i++)
		if (i % 20 == 3 && 1750000000 + i * 100 <= 1750030000)
			caches_envois++;
	OK(sql_entier(t, "SELECT count(*) FROM message WHERE sens = 'recu'") == R_RECUS + 1 - caches_recus, "reçus : %lld, attendu %d",
			(long long)sql_entier(t, "SELECT count(*) FROM message WHERE sens = 'recu'"), R_RECUS + 1 - caches_recus);
	OK(sql_entier(t, "SELECT count(*) FROM message WHERE sens = 'envoye'") == R_ENVOIS - caches_envois, "envoyés : %lld, attendu %d",
			(long long)sql_entier(t, "SELECT count(*) FROM message WHERE sens = 'envoye'"), R_ENVOIS - caches_envois);
	OK(sql_entier(t, "SELECT count(*) FROM message WHERE texte = 'reçu 699' || char(10) || 'suite'") == 1, "texte reçu rendu");
	OK(sql_entier(t, "SELECT count(*) FROM message WHERE texte = 'envoi 599' || char(10) || 'ligne 2\\fin'") == 1, "texte envoyé rendu");
	/* 06… et +336… sont le même fil : vingt numéros, vingt fils, plus Banque et le brouillon sans fil */
	OK(sql_entier(t, "SELECT count(*) FROM fil") == 22, "fils : %lld", (long long)sql_entier(t, "SELECT count(*) FROM fil"));
	/* les états des envois sont ceux que la 0.5 montrait */
	int faux = 0;
	for (int i = 0; i < R_ENVOIS; i++) {
		char etat[12];
		if (i % 20 == 3 && 1750000000 + i * 100 <= 1750030000)
			continue;
		sql_texte(t, etat, sizeof(etat), "SELECT etat FROM message WHERE sens = 'envoye' AND quand = %d", 1750000000 + i * 100);
		if (strcmp(etat, etat_05[i] == 1 ? "envoye" : "echec"))
			faux++;
	}
	OK(faux == 0, "états des envois comme en 0.5 : %d différents (attendus %d envoyés, %d échecs)", faux, attendus[1], attendus[2]);
	OK(sql_entier(t, "SELECT count(*) FROM message WHERE etat = 'attente'") == 0, "plus rien en attente après 900 s");
	/* marques de lecture et brouillons */
	OK(sql_entier(t, "SELECT lu_jusqu FROM fil WHERE cle = '33610000004'") == 1750040000, "lu jusqu'à la plus grande marque");
	OK(sql_entier(t, "SELECT lu_jusqu FROM fil WHERE cle = 'a:banque'") == 1750999999, "marque d'un expéditeur en lettres");
	char br[60];
	sql_texte(t, br, sizeof(br), "SELECT brouillon FROM fil WHERE cle = '33610000005'");
	OK(!strcmp(br, "brouillon\nfinal"), "le dernier brouillon vaut : « %s »", br);
	OK(sql_entier(t, "SELECT count(*) FROM fil WHERE cle = '33788888888' AND brouillon = 'sans fil' AND dernier = 1751000200") == 1, "brouillon sans message : son fil existe");
	OK(sql_entier(t, "SELECT count(*) FROM message m JOIN fil f ON f.id = m.fil_id WHERE f.cle = '33610000003' AND m.quand <= 1750030000") == 0, "la suppression du fil est respectée");
	OK(sql_entier(t, "SELECT count(*) FROM message m JOIN fil f ON f.id = m.fil_id WHERE f.cle = '33610000003'") > 0, "ses messages plus récents sont là");

	/* la ligne en cours d'écriture du dépôt n'est pas perdue : elle entre quand elle se finit */
	OK(sql_entier(t, "SELECT count(*) FROM message WHERE texte LIKE 'coup%%'") == 0, "ligne inachevée pas encore rangée");
	ecrire(m.sms, "a", "é\n");
	struct zct_rangement rg;
	OK(zct_ranger(t, &rg) == ZCT_OK && rg.recus == 1 && rg.verdicts == 0, "après la reprise, seule la ligne nouvelle : %d reçu, %d verdicts", rg.recus, rg.verdicts);
	OK(sql_entier(t, "SELECT count(*) FROM message WHERE texte = 'coupé'") == 1, "ligne finie rangée");

	char comptes[240];
	OK(zct_meta_lire(t, "reprise_comptes", comptes, sizeof(comptes)) == ZCT_OK && strstr(comptes, "contacts=2158"), "comptes : %s", comptes);
	OK(strstr(comptes, "reparees=1") != NULL, "une ligne réparée");
	zct_fermer(t);

	/* une seconde ouverture ne reprend rien */
	OK(zct_ouvrir(&t, &m.o) == ZCT_OK && zct_contact_compter(t) == contacts_attendus && zct_appel_compter(t) == R_APPELS, "pas de seconde reprise");
	OK(zct_reprendre(t, &r) == ZCT_OK && r.contacts == 0, "reprise demandée deux fois : rien");
	zct_fermer(t);

	/* sans aucun ancien fichier : une base vide, reprise marquée */
	struct monde v;
	monde(&v, "vide");
	OK(zct_ouvrir(&t, &v.o) == ZCT_OK && zct_contact_compter(t) == 0 && zct_reprise_faite(t), "rien à reprendre");
	zct_fermer(t);
}

/* ---- 6. changement d'indicatif ---------------------------------------------- */

static void essai_indicatif(void)
{
	struct monde m;
	struct zct_ligne l;
	zct *t;
	monde(&m, "indicatif");
	m.o.indicatif = "";		/* pays inconnu au départ */
	m.o.ancien = "";
	ecrire(m.sms, "w", "in\t1799990000\t0612345678\tun\nin\t1799990001\t+33612345678\tdeux\nin\t1799990002\t+49612345678\ttrois\n");
	OK(zct_ouvrir(&t, &m.o) == ZCT_OK, "ouverture");
	if (!t)
		return;
	fiche(t, "Ida", "Test", "06 12 34 56 78");
	/* règle de la 0.5 : les neuf derniers chiffres ; l'Allemand est confondu */
	OK(sql_entier(t, "SELECT count(*) FROM fil") == 1, "sans pays : un seul fil (%lld)", (long long)sql_entier(t, "SELECT count(*) FROM fil"));
	OK(zct_indicatif_poser(t, "33") == ZCT_OK, "pays connu");
	OK(sql_entier(t, "SELECT count(*) FROM fil") == 1 && sql_entier(t, "SELECT count(*) FROM message") == 3, "rien de perdu");
	char cle[60];
	sql_texte(t, cle, sizeof(cle), "SELECT cle FROM numero");
	OK(!strcmp(cle, "33612345678"), "clé de la fiche refaite : %s", cle);
	OK(zct_contact_du_numero(t, "+33612345678", &l) == ZCT_OK, "jointure après le changement");
	zct_fermer(t);
	/* l'indicatif est gardé dans la base : une ouverture sans rien demander le retrouve */
	m.o.indicatif = NULL;
	OK(zct_ouvrir(&t, &m.o) == ZCT_OK && !strcmp(zct_indicatif(t), "33"), "indicatif retrouvé");
	/* l'inverse : deux fils distincts fusionnent quand le pays disparaît */
	ecrire(m.sms, "a", "in\t1799990010\t0611111111\tquatre\nin\t1799990011\t+44611111111\tcinq\n");
	zct_ranger(t, NULL);
	OK(sql_entier(t, "SELECT count(*) FROM fil") == 3, "trois fils avec le pays");
	int64_t f2 = sql_entier(t, "SELECT id FROM fil WHERE cle = '44611111111'");
	zct_fil_brouillon(t, f2, "gardé");
	OK(zct_indicatif_poser(t, "") == ZCT_OK, "pays oublié");
	OK(sql_entier(t, "SELECT count(*) FROM fil") == 2 && sql_entier(t, "SELECT count(*) FROM message") == 5, "fils fusionnés, messages gardés : %lld fils", (long long)sql_entier(t, "SELECT count(*) FROM fil"));
	OK(sql_entier(t, "SELECT count(*) FROM fil WHERE brouillon = 'gardé'") == 1, "brouillon gardé dans la fusion");
	OK(zct_indicatif_poser(t, "abc") == ZCT_REFUS, "indicatif invalide refusé");
	zct_fermer(t);
}

/* ---- 7. se prévenir sans boucle ---------------------------------------------- */

static bool lisible(int fd, int ms)
{
	struct pollfd p = { .fd = fd, .events = POLLIN };
	return poll(&p, 1, ms) > 0;
}

static void essai_notification(void)
{
	struct monde m;
	zct *a, *b;
	monde(&m, "notification");
	m.o.ancien = "";
	OK(zct_ouvrir(&a, &m.o) == ZCT_OK && zct_ouvrir(&b, &m.o) == ZCT_OK, "deux connexions");
	if (!a || !b)
		return;
	OK(zct_fd(a) >= 0 && zct_fd(b) >= 0, "descripteurs");
	zct_evenements(a);
	zct_evenements(b);
	OK(!lisible(zct_fd(a), 300) && !lisible(zct_fd(b), 0), "au repos, rien ne réveille");
	/* A écrit : B est prévenu, A ne se réveille pas pour une vraie nouveauté */
	fiche(a, "Nina", "Neuve", "0600000001");
	OK(lisible(zct_fd(b), 1000), "B réveillé par l'écriture de A");
	OK(zct_evenements(b) & ZCT_EV_BASE, "B : la base a changé");
	OK(zct_contact_compter(b) == 1, "B voit la fiche");
	OK(!(zct_evenements(a) & ZCT_EV_BASE), "A n'est pas prévenu de sa propre écriture");
	OK(zct_evenements(b) == 0, "B : plus rien de neuf");
	/* une lecture ne prévient personne */
	zct_contact_compter(a);
	OK(!(zct_evenements(b) & ZCT_EV_BASE), "une lecture ne prévient pas");
	/* zmodemd dépose : les deux sont prévenus, une seule range */
	ecrire(m.appels, "a", "missed\t1799990000\t0600000001\t0\n");
	OK(lisible(zct_fd(a), 1000) && lisible(zct_fd(b), 1000), "dépôt : les deux réveillées");
	int ea = zct_evenements(a), eb = zct_evenements(b);
	OK((ea & ZCT_EV_DEPOT) && (eb & ZCT_EV_DEPOT), "dépôt signalé aux deux");
	struct zct_rangement ra, rb;
	zct_ranger(a, &ra);
	zct_ranger(b, &rb);
	OK(ra.appels == 1 && rb.appels == 0, "une seule range");
	OK(zct_evenements(b) & ZCT_EV_BASE, "B prévenue du rangement fait par A");
	OK(zct_appel_manques_non_vus(b) == 1, "B voit l'appel manqué");
	/* un autre fichier du dossier des dépôts ne compte pas */
	ecrire(chemin("notification/depot/autre"), "w", "x\n");
	usleep(50000);
	OK(!(zct_evenements(a) & ZCT_EV_DEPOT), "fichier voisin ignoré");
	zct_fermer(a);
	zct_fermer(b);
}

/* ---- 8. modem : état, tube, PIN --------------------------------------------- */

static void essai_modem(void)
{
	struct zct_modem e;
	char ligne[300];
	mkdir(chemin("modem"), 0755);
	const char *etat = chemin("modem/status"), *tube = chemin("modem/ctl"), *pin = chemin("modem/pin");
	zct_modem_lire(&e, chemin("modem/absent"));
	OK(!e.present && !strcmp(e.appel, "idle") && e.sim_essais == -1, "sans état");
	ecrire(etat, "w", "modem=online\nsim=pin\noperator=Opérateur Essai\nbars=3\nregistered=1\ntech=lte\nairplane=0\n"
			"call=incoming\ncall_number=+33600000001\ncall_result=\nsim_retries=3\nsim_pin=faux\nsim_country=FR\ninconnue=1\n");
	zct_modem_lire(&e, etat);
	OK(e.present && !strcmp(e.sim, "pin") && !strcmp(e.operateur, "Opérateur Essai") && e.barres == 3 && e.enregistre && !e.avion, "état lu");
	OK(!strcmp(e.appel, "incoming") && !strcmp(e.appel_numero, "+33600000001") && e.sim_essais == 3 && !strcmp(e.sim_pin, "faux"), "appel et carte");
	OK(!strcmp(zct_indicatif_de(e.pays), "33"), "pays de la carte");

	/* l'état est remplacé par rename : inotify, pas de relecture périodique */
	int fd = zct_modem_fd(etat);
	OK(fd >= 0 && !lisible(fd, 200), "au repos, rien");
	ecrire(chemin("modem/status.neuf"), "w", "call=active\n");
	rename(chemin("modem/status.neuf"), etat);
	OK(lisible(fd, 1000) && zct_modem_change(fd), "remplacement vu");
	OK(!zct_modem_change(fd), "une fois");
	zct_modem_lire(&e, etat);
	OK(!strcmp(e.appel, "active"), "nouvel état lu");
	close(fd);

	/* commandes : une ligne sur le tube, sans attendre */
	OK(!zct_modem_dire(tube, "hangup"), "sans tube : faux");
	mkfifo(tube, 0600);
	OK(!zct_modem_dire(tube, "hangup"), "sans lecteur : faux, sans bloquer");
	int lecteur = open(tube, O_RDONLY | O_NONBLOCK);
	OK(zct_modem_appeler(tube, "+33 6 00 00 00 01"), "appel");
	ssize_t n = read(lecteur, ligne, sizeof(ligne) - 1);
	ligne[n > 0 ? n : 0] = 0;
	OK(!strcmp(ligne, "call +33600000001\n"), "commande d'appel : « %s »", ligne);
	OK(!zct_modem_appeler(tube, "06'; reboot"), "numéro non composable refusé");
	OK(!zct_modem_appeler(tube, "Banque"), "lettres refusées");
	OK(zct_modem_sms(tube, "0600000001", "ligne 1\nligne 2\t\\", NULL), "SMS de la 0.5");
	n = read(lecteur, ligne, sizeof(ligne) - 1);
	ligne[n > 0 ? n : 0] = 0;
	OK(!strcmp(ligne, "smse 0600000001 ligne 1\\nligne 2\\t\\\\\n"), "smse : « %s »", ligne);
	OK(zct_modem_sms(tube, "0600000001", "oui", "jabc123"), "SMS avec jeton");
	n = read(lecteur, ligne, sizeof(ligne) - 1);
	ligne[n > 0 ? n : 0] = 0;
	OK(!strcmp(ligne, "smsj jabc123 0600000001 oui\n"), "smsj : « %s »", ligne);
	OK(!zct_modem_dire(tube, "dtmf %s", "1\n2"), "caractère de contrôle refusé");
	char *long_texte = malloc(5000);
	memset(long_texte, 'a', 4999);
	long_texte[4999] = 0;
	OK(!zct_modem_sms(tube, "0600000001", long_texte, NULL), "ligne de plus de 4 096 octets refusée, pas coupée");
	free(long_texte);
	OK(read(lecteur, ligne, sizeof(ligne)) <= 0, "rien d'autre n'est parti");
	close(lecteur);

	/* PIN de la carte : 4 à 8 chiffres, son tube à part */
	mkfifo(pin, 0600);
	lecteur = open(pin, O_RDONLY | O_NONBLOCK);
	OK(!zct_modem_pin(pin, "123"), "trois chiffres refusés");
	OK(!zct_modem_pin(pin, "123456789"), "neuf chiffres refusés");
	OK(!zct_modem_pin(pin, "12a4"), "lettre refusée");
	OK(read(lecteur, ligne, sizeof(ligne)) <= 0, "rien n'est parti");
	OK(zct_modem_pin(pin, "0000"), "quatre chiffres");
	n = read(lecteur, ligne, sizeof(ligne) - 1);
	ligne[n > 0 ? n : 0] = 0;
	OK(!strcmp(ligne, "pin 0000\n"), "ligne du PIN");
	OK(zct_modem_pin(pin, "00000000"), "huit chiffres");
	close(lecteur);
}

/* ---- 8 bis. quatre programmes ouvrent en même temps une base qui n'existe pas encore -- */

static void essai_concurrence(void)
{
	struct monde m;
	FILE *f;
	pid_t fils[4];
	zct *t;
	monde(&m, "concurrence");
	f = fopen(chemin("concurrence/ancien/contacts"), "w");
	for (int i = 0; i < 500; i++)
		fprintf(f, "Prénom%d Nom%d\t06%08d\t\t\t\t\n", i, i, 20000000 + i);
	fclose(f);
	f = fopen(m.appels, "w");
	for (int i = 0; i < 500; i++)
		fprintf(f, "in\t%d\t06%08d\t%d\n", 1700000000 + i, 20000000 + i, i);
	fclose(f);
	fflush(stdout);
	for (int i = 0; i < 4; i++) {
		fils[i] = fork();
		if (fils[i] == 0) {
			zct *u;
			int rc = zct_ouvrir(&u, &m.o);
			if (rc == ZCT_OK) {
				zct_ranger(u, NULL);
				zct_fermer(u);
			}
			if (rc != ZCT_OK)
				printf("  enfant : ouverture %d\n", rc);
			fflush(stdout);
			_exit(rc == ZCT_OK ? 0 : 1);
		}
	}
	int rates = 0;
	for (int i = 0; i < 4; i++) {
		int etat = 0;
		waitpid(fils[i], &etat, 0);
		if (!WIFEXITED(etat) || WEXITSTATUS(etat)) {
			rates++;
			printf("  enfant %d : état %#x\n", i, etat);
		}
	}
	OK(rates == 0, "%d ouvertures simultanées ratées", rates);
	OK(zct_ouvrir(&t, &m.o) == ZCT_OK, "ouverture après la course");
	if (!t)
		return;
	OK(zct_contact_compter(t) == 500 && zct_appel_compter(t) == 500, "reprise faite une seule fois : %d fiches, %d appels", zct_contact_compter(t), zct_appel_compter(t));
	OK(sql_entier(t, "PRAGMA user_version") == ZCT_VERSION && sql_entier(t, "SELECT count(*) FROM sqlite_master WHERE type = 'table'") == 10, "schéma créé une seule fois");
	zct_fermer(t);
}

/* ---- 8 ter. la revue du shell 2 (vague 2) : un cas par défaut corrigé ---------- */

static void essai_revue(void)
{
	struct monde m;
	zct *t;
	char a[ZCT_CLE], b[ZCT_CLE];
	FILE *f;

	/* 1. un expéditeur en lettres ne prend jamais la clé d'un numéro */
	zct_cle(a, "C:17", "33");
	zct_cle(b, "17", "33");
	OK(strcmp(a, b) && !strcmp(a, "a:c:17"), "« C:17 » : clé « %s », pas celle du 17", a);
	zct_cle(a, "9:612345678", "");
	zct_cle(b, "0612345678", "");
	OK(strcmp(a, b), "pays inconnu : « 9:612345678 » n'est pas 06 12 34 56 78");
	zct_cle(a, "S:*123#", "33");
	zct_cle(b, "*123#", "33");
	OK(strcmp(a, b), "« S:*123# » n'est pas le code *123#");
	monde(&m, "revue1");
	m.o.ancien = "";
	OK(zct_ouvrir(&t, &m.o) == ZCT_OK, "ouverture");
	if (!t)
		return;
	fiche(t, "Police", "Secours", "17");
	int64_t f17 = 0, fx = 0;
	zct_fil_de(t, "17", true, &f17);
	zct_fil_de(t, "C:17", true, &fx);
	struct zct_ligne l;
	OK(f17 && fx && f17 != fx && zct_contact_du_numero(t, "C:17", &l) == ZCT_ABSENT, "« C:17 » : son propre fil, pas la fiche du 17");
	/* une base d'avant (clé d'un expéditeur sans « a: ») : refaite à l'ouverture */
	sqlite3_exec(zct_sqlite(t), "UPDATE fil SET cle = 'c:17' WHERE id = 99999; INSERT INTO fil(cle, adresse, dernier) VALUES('banque', 'Banque', 1);"
		"DELETE FROM meta WHERE cle = 'cles'", NULL, NULL, NULL);
	zct_fermer(t);
	OK(zct_ouvrir(&t, &m.o) == ZCT_OK && sql_entier(t, "SELECT count(*) FROM fil WHERE cle = 'a:banque'") == 1, "clés d'avant refaites à l'ouverture");
	zct_fermer(t);

	/* 2. base abîmée : mise de côté telle quelle, base neuve, reprise refaite, dit une fois */
	monde(&m, "revue2");
	char cmd[700];
	snprintf(cmd, sizeof(cmd), "mkdir -p '%s'", m.dossier);
	if (system(cmd) != 0)
		n_echec++;
	ecrire(chemin("revue2/donnees/ztos/telephonie/telephonie.db"), "w", "ceci n'est pas une base SQLite, abîmée pour le banc\n");
	ecrire(chemin("revue2/ancien/contacts"), "w", "Reprise Refaite\t0600000901\t\t\t\t\n");
	ecrire(m.sms, "w", "in\t1799990000\t0600000902\tgardé dans le dépôt\n");
	OK(zct_ouvrir(&t, &m.o) == ZCT_OK, "base abîmée : la bibliothèque s'ouvre quand même");
	if (t) {
		char nom[96];
		OK(zct_base_abimee(t, nom, sizeof(nom)) && !strncmp(nom, "telephonie.db.abimee-", 21), "mise de côté sous « %s »", nom);
		f = fopen(chemin("revue2/donnees/ztos/telephonie/%s", nom), "r");
		char lu[80] = "";
		if (f) {
			if (!fgets(lu, sizeof(lu), f))
				lu[0] = 0;
			fclose(f);
		}
		OK(!strncmp(lu, "ceci n'est pas une base", 23), "le fichier abîmé est gardé tel quel");
		OK(zct_contact_compter(t) == 1 && zct_message_compter(t) == 1, "reprise des fichiers de la 0.5 et du dépôt refaite");
		OK(zct_base_abimee_vue(t) == ZCT_OK && !zct_base_abimee(t, NULL, 0), "dit une fois");
		zct_fermer(t);
	}

	/* 3. base pas inscriptible, un SMS à ranger : ouverte en lecture */
	monde(&m, "revue3");
	m.o.ancien = "";
	OK(zct_ouvrir(&t, &m.o) == ZCT_OK, "ouverture");
	if (t) {
		fiche(t, "Lue", "Seulement", "0600000903");
		zct_fermer(t);
	}
	ecrire(m.sms, "w", "in\t1799990000\t0600000904\tà ranger\n");
	chmod(chemin("revue3/donnees/ztos/telephonie/telephonie.db"), 0400);
	if (getuid() != 0) {
		OK(zct_ouvrir(&t, &m.o) == ZCT_OK && t && zct_lecture_seule(t) && zct_contact_compter(t) == 1,
			"base pas inscriptible : lue quand même, fiches visibles");
		if (t)
			zct_fermer(t);
	}
	chmod(chemin("revue3/donnees/ztos/telephonie/telephonie.db"), 0600);

	/* 4. dépôt raccourci sur place puis regrandi au-delà de l'ancien décalage */
	monde(&m, "revue4");
	m.o.ancien = "";
	ecrire(m.sms, "w", "in\t1799990001\t0600000905\tun\nin\t1799990002\t0600000905\tdeux\n");
	OK(zct_ouvrir(&t, &m.o) == ZCT_OK && zct_message_compter(t) == 2, "deux rangés");
	if (t) {
		f = fopen(m.sms, "r+");	/* même inode : raccourci puis réécrit sur place */
		if (f) {
			if (ftruncate(fileno(f), 0) != 0)
				n_echec++;
			fprintf(f, "in\t1799990003\t0600000906\ttrois, plus long que les deux d'avant ensemble\nin\t1799990004\t0600000906\tquatre\n");
			fclose(f);
		}
		struct zct_rangement r;
		zct_ranger(t, &r);
		OK(r.recus == 2 && zct_message_compter(t) == 4, "raccourci sur place puis regrandi : les deux nouveaux rangés (%d)", r.recus);
		zct_fermer(t);
	}

	/* 5. octet nul et tabulation brute dans un SMS : le texte entier, la ligne comptée */
	monde(&m, "revue5");
	m.o.ancien = "";
	f = fopen(m.sms, "w");
	if (f) {
		fwrite("in\t1799990005\t0600000907\tavant\0apres\n", 1, 37, f);
		fputs("in\t1799990006\t0600000908\tune\ttabulation brute\n", f);
		fclose(f);
	}
	OK(zct_ouvrir(&t, &m.o) == ZCT_OK, "ouverture");
	if (t) {
		OK(sql_entier(t, "SELECT count(*) FROM message WHERE texte = 'avant' || char(65533) || 'apres'") == 1,
			"octet nul : U+FFFD à sa place, la suite gardée");
		OK(sql_entier(t, "SELECT count(*) FROM message WHERE texte = 'une' || char(9) || 'tabulation brute'") == 1, "tabulation brute : texte entier");
		zct_fermer(t);
	}
}

/* ---- 8 quater. suite 1 : range, .range, verdict définitif, pays de la carte ---- */

static void essai_suite1(void)
{
	struct monde m;
	zct *t;
	char ligne[300];
	struct stat st;

	/* range : après un rangement, « range NOM OCTETS INODE » part sur le tube */
	monde(&m, "suite1");
	m.o.ancien = "";
	const char *tube = chemin("suite1/ctl");
	mkfifo(tube, 0600);
	int lecteur = open(tube, O_RDONLY | O_NONBLOCK);
	setenv("ZT_CELL_CTL", tube, 1);
	ecrire(m.sms, "w", "in\t1799990010\t0600000910\tun\nin\t1799990011\t0600000910\tdeux\n");
	stat(m.sms, &st);
	OK(zct_ouvrir(&t, &m.o) == ZCT_OK && zct_message_compter(t) == 2, "deux rangés");
	ssize_t n = read(lecteur, ligne, sizeof(ligne) - 1);
	ligne[n > 0 ? n : 0] = 0;
	char attendu[120];
	snprintf(attendu, sizeof(attendu), "range sms %ld %llu\n", (long)st.st_size, (unsigned long long)st.st_ino);
	OK(strstr(ligne, attendu) != NULL, "range avec l'inode lu : « %s »", ligne);
	/* zmodemd coupe : ce qui sort va dans <dépôt>.range, le dépôt est remplacé (rename) */
	char range[400], neuf[400];
	snprintf(range, sizeof(range), "%s.range", m.sms);
	snprintf(neuf, sizeof(neuf), "%s.neuf", m.sms);
	rename(m.sms, range);
	ecrire(neuf, "w", "in\t1799990012\t0600000910\ttrois\n");
	rename(neuf, m.sms);
	struct zct_rangement r;
	if (t) {
		zct_ranger(t, &r);
		OK(r.recus == 1 && zct_message_compter(t) == 3, "après la coupure : le nouveau seul, sans doublon");
		zct_fermer(t);
	}
	unsetenv("ZT_CELL_CTL");
	close(lecteur);
	/* base perdue : la reprise relit <dépôt>.range puis le dépôt, rien ne manque */
	char base[500];
	static const char *const suffixes[] = { "", "-wal", "-shm" };
	for (int i = 0; i < 3; i++) {
		snprintf(base, sizeof(base), "%s/telephonie.db%s", m.dossier, suffixes[i]);
		unlink(base);
	}
	m.o.ancien = chemin("suite1/ancien");
	OK(zct_ouvrir(&t, &m.o) == ZCT_OK && zct_message_compter(t) == 3, "reprise depuis .range et le dépôt : les trois (%d)",
		t ? zct_message_compter(t) : -1);
	if (t)
		zct_fermer(t);

	/* M2 (revue du shell 15) : « envoyé » est définitif */
	monde(&m, "suite1b");
	m.o.ancien = "";
	OK(zct_ouvrir(&t, &m.o) == ZCT_OK, "ouverture");
	if (t) {
		char j[24];
		int64_t id = 0;
		zct_message_preparer(t, "0600000911", "parti", j, &id);
		ecrire(m.sms, "w", "out\t1800000001\t0600000911\tok\t%s\nout\t1800000002\t0600000911\tfailed\t%s\n", j, j);
		zct_ranger(t, &r);
		OK(sql_entier(t, "SELECT count(*) FROM message WHERE id = %lld AND etat = 'envoye'", (long long)id) == 1,
			"un « failed » après « ok » pour le même jeton ne le fait pas mentir");
		zct_fermer(t);
	}

	/* pays de la carte : sim_country donne l'indicatif, et remplace celui de la région */
	monde(&m, "suite1c");
	m.o.ancien = "";
	m.o.indicatif = NULL;
	setenv("LANG", "en_US.UTF-8", 1);
	OK(zct_ouvrir(&t, &m.o) == ZCT_OK && !strcmp(zct_indicatif(t), "1"), "sans carte : la région (%s)", t ? zct_indicatif(t) : "");
	if (t)
		zct_fermer(t);
	const char *etat = chemin("suite1c/status");
	ecrire(etat, "w", "modem=en ligne\nsim=ready\nsim_country=FR\nmcc=208\n");
	setenv("ZT_CELL_STATUS", etat, 1);
	OK(zct_ouvrir(&t, &m.o) == ZCT_OK && !strcmp(zct_indicatif(t), "33"), "la carte (FR) remplace la région (%s)",
		t ? zct_indicatif(t) : "");
	if (t) {
		char src[16];
		zct_meta_lire(t, "indicatif_source", src, sizeof(src));
		OK(!strcmp(src, "carte"), "source gardée : %s", src);
		zct_fermer(t);
	}
	unsetenv("ZT_CELL_STATUS");
	OK(zct_ouvrir(&t, &m.o) == ZCT_OK && !strcmp(zct_indicatif(t), "33"), "carte absente ensuite : l'indicatif de la carte reste");
	if (t)
		zct_fermer(t);
	setenv("LANG", "C", 1);
}

/* ---- 9. volume ---------------------------------------------------------------- */

static bool compter_ligne(const struct zct_ligne *l, void *arg)
{
	(void)l;
	(*(int *)arg)++;
	return true;
}

static void essai_volume(void)
{
	struct monde m;
	FILE *f;
	zct *t;
	int n = 0;
	monde(&m, "volume");
	f = fopen(chemin("volume/ancien/contacts"), "w");
	for (int i = 0; i < 20000; i++)
		fprintf(f, "Prénom%d Nom%d\t06%08d\t\t\t\t\n", i, i, 10000000 + i);
	fclose(f);
	f = fopen(m.appels, "w");
	for (int i = 0; i < 20000; i++)
		fprintf(f, "in\t%d\t06%08d\t%d\n", 1700000000 + i * 60, 10000000 + i % 5000, i % 600);
	fclose(f);
	f = fopen(chemin("volume/ancien/messages"), "w");
	for (int i = 0; i < 20000; i++)
		fprintf(f, "out\t%d\t06%08d\tenvoi %d\n", 1750000000 + i * 100, 10000000 + i % 300, i);
	fclose(f);
	f = fopen(m.sms, "w");
	for (int i = 0; i < 30000; i++)
		fprintf(f, "in\t%d\t06%08d\tmessage reçu numéro %d, un peu de texte pour faire le poids\n", 1750000000 + i * 90, 10000000 + i % 300, i);
	for (int i = 0; i < 20000; i++)
		fprintf(f, "out\t%d\t06%08d\tok\n", 1750000000 + i * 100 + 1, 10000000 + i % 300);
	fclose(f);
	double d = chrono();
	OK(zct_ouvrir(&t, &m.o) == ZCT_OK, "ouverture");
	if (!t)
		return;
	printf("  volume : reprise de 20 000 contacts, 20 000 appels, 50 000 messages en %.2f s\n", chrono() - d);
	OK(zct_contact_compter(t) == 20000 && zct_appel_compter(t) == 20000 && zct_message_compter(t) == 50000, "tout y est : %d, %d, %d",
			zct_contact_compter(t), zct_appel_compter(t), zct_message_compter(t));
	OK(sql_entier(t, "SELECT count(*) FROM message WHERE etat = 'envoye'") == 20000, "tous les verdicts rapprochés");
	d = chrono();
	zct_contact_lister(t, NULL, 0, 10000, 30, compter_ligne, &n);
	double t_liste = chrono() - d;
	d = chrono();
	struct appels ap;
	memset(&ap, 0, sizeof(ap));
	zct_appel_lister(t, 0, 20, recolter_appel, &ap);
	double t_journal = chrono() - d;
	d = chrono();
	struct fils fl;
	memset(&fl, 0, sizeof(fl));
	zct_fil_lister(t, 0, 20, recolter_fil, &fl);
	double t_fils = chrono() - d;
	d = chrono();
	struct zct_ligne l;
	for (int i = 0; i < 1000; i++)
		zct_contact_du_numero(t, "+33 6 10 01 23 45", &l);
	double t_nom = (chrono() - d) / 1000;
	d = chrono();
	n = 0;
	zct_contact_lister(t, "nom1999", 0, 0, 50, compter_ligne, &n);
	double t_cherche = chrono() - d;
	printf("  volume : tranche de 30 fiches %.1f ms, 20 appels joints %.1f ms, 20 fils %.1f ms, nom d'un numéro %.3f ms, recherche %.1f ms\n",
			t_liste * 1e3, t_journal * 1e3, t_fils * 1e3, t_nom * 1e3, t_cherche * 1e3);
	OK(n == 11, "recherche : %d fiches", n);
	OK(t_liste < 0.2 && t_journal < 0.2 && t_fils < 0.5 && t_nom < 0.005 && t_cherche < 0.5, "lectures trop lentes");
	OK(ap.n == 20 && ap.a[0].contact_id, "journal joint");
	zct_fermer(t);
	d = chrono();
	OK(zct_ouvrir(&t, &m.o) == ZCT_OK, "réouverture");
	printf("  volume : réouverture (rien à ranger) %.1f ms\n", (chrono() - d) * 1e3);
	zct_fermer(t);
}

int main(int argc, char **argv)
{
	char modele[] = "/tmp/test-zct-XXXXXX";
	bool volume = argc > 1 && !strcmp(argv[1], "--volume");
	if (!mkdtemp(modele))
		return 2;
	snprintf(racine, sizeof(racine), "%s", modele);
	umask(022);
	setenv("LANG", "C", 1);
	unsetenv("LC_ALL");
	unsetenv("ZT_CELL_STATUS");
	unsetenv("ZT_CELL_CTL");
	unsetenv("ZT_CELL_PIN");
	printf("SQLite %s\n", sqlite3_libversion());
	essai_cle();
	essai_base();
	essai_contacts();
	essai_depots();
	essai_reprise();
	essai_indicatif();
	essai_notification();
	essai_modem();
	essai_concurrence();
	essai_revue();
	essai_suite1();
	if (volume)
		essai_volume();
	/* le dossier créé par mkdtemp ci-dessus, et lui seul */
	if (n_echec == 0 && !strncmp(racine, "/tmp/test-zct-", sizeof("/tmp/test-zct-") - 1))
		nftw(racine, oter, 16, FTW_DEPTH | FTW_PHYS);
	else
		printf("dossier d'essai gardé : %s\n", racine);
	printf("%d OK, %d ECHEC\n", n_ok, n_echec);
	return n_echec ? 1 : 0;
}

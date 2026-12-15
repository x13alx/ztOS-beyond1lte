// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Revue croisée du shell 15 sur applis/messages (shell 2), vague 2 de la 0.6.
 * Ce fichier n'est PAS dans applis/messages : scripts/revue-s02-messages.sh
 * le copie dans un export de la branche du shell 2 (sous le nom
 * tests/test-revue-s15.c), à côté de son banc, et le lance avec lui. Aucun
 * fichier du shell 2 n'est modifié.
 *
 * Ce qui est cherché (consigne vague2/s15.md, lot 5) : un SMS hostile (très
 * long, octets nuls, « | », sauts de ligne), un envoi en double, un message
 * perdu entre le dépôt et la base, la recherche avec des caractères
 * spéciaux. Chaque contrôle dit OK (sain) ou DEFAUT (défaut montré) ; les
 * erreurs du banc lui-même sont KO.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include "messages.h"
#include "exemples.h"

static int ok, ko, defauts;

static void verifie(bool vrai, const char *quoi) {
	printf("%s %s\n", vrai ? "OK" : "KO", quoi);
	if (vrai) ok++; else ko++;
}

/* sain : OK ; sinon le défaut est montré (DEFAUT), ce n'est pas une panne du banc */
static void sain(bool vrai, const char *quoi) {
	printf("%s %s\n", vrai ? "OK" : "DEFAUT", quoi);
	if (vrai) ok++; else defauts++;
}

static char dossier[] = "/tmp/revue-s15-messages.XXXXXX";
static char log_sms[600];

static double secondes(void) {
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}

/* Une ligne « in » dans le dépôt, telle quelle (octets bruts, longueur donnée). */
static bool deposer(const char *ligne, size_t n) {
	FILE *f = fopen(log_sms, "ab");
	if (!f) return false;
	bool bon = fwrite(ligne, 1, n, f) == n;
	return fclose(f) == 0 && bon;
}

static int fil_de_adresse(const char *a) {
	for (int i = 0; i < msg.n_fils; i++)
		if (!strcmp(msg.fils[i].adresse, a)) return i;
	return -1;
}

static int compte(const char *tape) {
	return msg_recherche(tape, 0, 0, NULL, NULL);
}

int main(void) {
	if (!mkdtemp(dossier)) return 1;
	verifie(exemples_creer(dossier, true), "base d'exemple créée (celle du banc du shell 2)");
	char tampons[4][512], index_chemin[600];
	struct zct_options o;
	exemples_options(&o, dossier, tampons);
	snprintf(log_sms, sizeof(log_sms), "%s/depot/sms/log", dossier);
	snprintf(index_chemin, sizeof(index_chemin), "%s/recherche.db", dossier);
	verifie(messages_init(&o, index_chemin), "messages_init");
	long t0 = (long)time(NULL) - 1000;

	/* ---- 1. SMS hostiles, par le dépôt (la forme que zmodemd écrit) ---- */
	/* a) très long : 255 parties de 153 septets, un seul « mot » de 39 015 octets */
	size_t lg = 255 * 153;
	char *gros = malloc(lg + 64);
	int n0 = snprintf(gros, 64, "in\t%ld\t0639980001\t", t0);
	memset(gros + n0, 'A', lg);
	memcpy(gros + n0 + lg, "\n", 2);
	verifie(deposer(gros, (size_t)n0 + lg + 1), "dépôt : SMS de 39 015 octets sans espace");
	free(gros);
	/* b) « | », sauts de ligne échappés, tabulation échappée, texte « = » */
	char l2[300];
	int n2 = snprintf(l2, sizeof(l2), "in\t%ld\t0639980002\tline=faux|count=99\\ncount=999\\ttab|\n", t0 + 1);
	verifie(deposer(l2, (size_t)n2), "dépôt : SMS avec « | », « \\n » et « = »");
	/* c) un octet nul au milieu du texte (zmodemd n'en écrit jamais : défense en profondeur) */
	char l3[100];
	int n3 = snprintf(l3, sizeof(l3), "in\t%ld\t0639980003\tavant", t0 + 2);
	l3[n3++] = 0;
	n3 += snprintf(l3 + n3, sizeof(l3) - (size_t)n3, "apres\n");
	verifie(deposer(l3, (size_t)n3), "dépôt : SMS avec un octet nul");
	/* d) expéditeur en lettres avec des caractères de contrôle (GSM 7 bits : ESC, saut de page) */
	char l4[100];
	int n4 = snprintf(l4, sizeof(l4), "in\t%ld\tBan\x1bque\x0c|X\tBonjour\n", t0 + 3);
	verifie(deposer(l4, (size_t)n4), "dépôt : expéditeur en lettres avec ESC, saut de page et « | »");
	/* e) un aperçu qui se coupe au milieu d'un caractère : 199 octets puis « é » */
	char l5[400];
	int n5 = snprintf(l5, sizeof(l5), "in\t%ld\t0639980005\t", t0 + 4);
	memset(l5 + n5, 'b', 198);
	n5 += 198;
	n5 += snprintf(l5 + n5, sizeof(l5) - (size_t)n5, "ééé\n");
	verifie(deposer(l5, (size_t)n5), "dépôt : aperçu coupé au milieu d'un « é »");

	struct zct_rangement r = { 0 };
	verifie(zct_ranger(msg.t, &r) == ZCT_OK, "rangement des SMS hostiles");
	sain(r.recus == 5, "les cinq SMS hostiles entrent dans la base (aucun perdu)");
	msg_fils_charger();
	int fg = fil_de_adresse("0639980001");
	sain(fg >= 0, "le très long SMS a sa conversation");
	if (fg >= 0) {
		double a = secondes();
		bool ouvert = msg_fil_ouvrir(msg.fils[fg].id, false);
		cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 1440, 3040);
		cairo_t *cr = cairo_create(s);
		zmc.width = 664;
		zmc.height = 1400;
		char chemin[700];
		snprintf(chemin, sizeof(chemin), "%s/long.png", dossier);
		int rc = zmc_render_png(&messages_appli, P_FIL, 664, chemin);
		double d = secondes() - a;
		cairo_destroy(cr);
		cairo_surface_destroy(s);
		char quoi[200];
		snprintf(quoi, sizeof(quoi), "très long SMS : le fil se dessine en moins de 2 s (mesuré %.2f s)", d);
		sain(ouvert && rc == 0 && d < 2.0, quoi);
		msg_fil_fermer();
	}
	int fn = fil_de_adresse("0639980003");
	if (fn >= 0 && msg_fil_ouvrir(msg.fils[fn].id, false) && msg.n_bulles == 1) {
		char quoi[200];
		snprintf(quoi, sizeof(quoi), "octet nul : le texte est gardé jusqu'au bout (lu « %s »)", msg.bulles[0].texte);
		sain(strstr(msg.bulles[0].texte, "apres") != NULL, quoi);
		msg_fil_fermer();
	} else {
		sain(false, "octet nul : le SMS a sa conversation et son message");
	}
	bool utf8 = true;
	for (int i = 0; i < msg.n_fils; i++)
		utf8 = utf8 && zct_utf8_valide(msg.fils[i].apercu) && zct_utf8_valide(msg.fils[i].nom);
	sain(utf8, "liste : aperçus et noms en UTF-8 valide (rien de coupé au milieu d'un caractère)");

	/* la tuile : le premier non lu est le plus récent (l'expéditeur en lettres ou l'aperçu coupé) */
	char tuile[600];
	msg_tuile_contenu(tuile, sizeof(tuile));
	int lignes = 0, comptes = 0;
	bool barre = false, controle = false;
	for (char *c = tuile; *c; c++) {
		if (*c == '\n') lignes++;
		else if (*c == '|') barre = true;
		else if ((unsigned char)*c < 0x20) controle = true;
	}
	for (char *c = tuile; (c = strstr(c, "count=")); c++) comptes++;
	sain(lignes <= 4 && comptes == 1 && !barre, "tuile : quatre lignes au plus, un seul count=, aucun « | »");
	sain(!controle, "tuile : aucun caractère de contrôle (ESC, saut de page) dans les lignes");
	/* le SMS « line=faux|count=99\ncount=999 » en tête de tuile */
	{
		int fb = fil_de_adresse("0639980002");
		bool bon = true;
		if (fb >= 0) {
			struct msg_fil garde = msg.fils[0];
			msg.fils[0] = msg.fils[fb];
			msg.fils[fb] = garde;
			msg_tuile_contenu(tuile, sizeof(tuile));
			int c2 = 0;
			for (char *c = tuile; (c = strstr(c, "count=")); c++) c2++;
			bon = c2 == 1 || strncmp(tuile, "count=", 6) == 0;
			/* une ligne qui commence par « count= » ne doit venir que du démon */
			for (char *c = strchr(tuile, '\n'); c && c[1]; c = strchr(c + 1, '\n'))
				if (!strncmp(c + 1, "count=", 6)) bon = false;
			msg_fils_charger();
		}
		sain(bon, "tuile : un SMS « …\\ncount=999 » ne forge pas une ligne count=");
	}

	/* ---- 2. recherche avec des caractères spéciaux ---- */
	verifie(msg_recherche_suivre() >= 0, "index suivi");
	const char *speciaux[] = { "-", "*", "\"", "\"\"", "(", ")", ":", "^", "+", "NOT", "AND", "OR", "NEAR",
		"!!!", "%", "'", "a:b", "col:mot", "{x}", "[", "\\", "€", "😀", "line=faux|count=99", "…", "-x",
		"AAAA", "\x7f", "é*", "\"a\" OR \"b\"" };
	int erreurs = 0;
	char liste[400] = "";
	for (size_t i = 0; i < sizeof(speciaux) / sizeof(speciaux[0]); i++) {
		if (compte(speciaux[i]) < 0) {
			erreurs++;
			size_t l = strlen(liste);
			snprintf(liste + l, sizeof(liste) - l, "%s« %s »", l ? " " : "", speciaux[i]);
		}
	}
	char quoi[600];
	snprintf(quoi, sizeof(quoi), "recherche : %zu requêtes spéciales sans erreur de FTS5%s%s",
		sizeof(speciaux) / sizeof(speciaux[0]), erreurs ? " ; en erreur : " : "", liste);
	sain(!erreurs, quoi);
	sain(compte("AAAA") >= 1, "recherche : le très long SMS se trouve par son début");
	sain(compte("count") >= 1 && compte("faux") >= 1, "recherche : le texte du SMS à « | » se trouve");

	/* ---- 3. envoi en double ---- */
	char *tube = getenv("ZT_CELL_CTL");
	if (tube && truncate(tube, 0) != 0) verifie(false, "faux tube vidé");
	/* le faux tube est un fichier ordinaire, réécrit depuis le début à chaque
	 * commande (le vrai est un tube) : lu après chaque envoi */
	int64_t f1 = 0;
	char j1[24] = "", j2[24] = "";
	verifie(msg_envoyer("0639980009", "Un", &f1) == MSG_ENVOYE, "envoi 1");
	char *c = zc_lire_fichier(tube, 1 << 16, NULL);
	if (c) sscanf(c, "smsj %23s", j1);
	free(c);
	verifie(msg_envoyer("0639980009", "Un", NULL) == MSG_ENVOYE, "envoi 2 (même texte, autre envoi voulu)");
	c = zc_lire_fichier(tube, 1 << 16, NULL);
	if (c) sscanf(c, "smsj %23s", j2);
	free(c);
	sain(j1[0] && j2[0] && strcmp(j1, j2), "deux envois : deux jetons différents (verdicts jamais mêlés)");
	/* un verdict qui revient deux fois (zmodemd relancé, ligne recopiée) */
	if (j1[0]) {
		char v[200];
		int nv = snprintf(v, sizeof(v), "out\t%ld\t0639980009\tok\t%s\nout\t%ld\t0639980009\tfailed\t%s\n",
			(long)time(NULL), j1, (long)time(NULL), j1);
		deposer(v, (size_t)nv);
		zct_ranger(msg.t, &r);
		msg_fil_ouvrir(f1, false);
		int envoyes = 0, echecs = 0;
		for (int i = 0; i < msg.n_bulles; i++) {
			if (!strcmp(msg.bulles[i].etat, "envoye")) envoyes++;
			if (!strcmp(msg.bulles[i].etat, "echec")) echecs++;
		}
		sain(envoyes == 1 && echecs == 0, "verdict « ok » puis « failed » du même jeton : le message reste envoyé");
		msg_fil_fermer();
	}
	/* renvoi d'un message en échec, deux fois de suite */
	{
		setenv("ZT_CELL_CTL", "/nonexistent-ztos/tube", 1);
		int64_t f3 = 0;
		msg_envoyer("0639980010", "Raté", &f3);
		setenv("ZT_CELL_CTL", tube, 1);
		msg_fil_ouvrir(f3, false);
		int64_t id = msg.n_bulles ? msg.bulles[msg.n_bulles - 1].id : 0;
		if (truncate(tube, 0) != 0) verifie(false, "faux tube vidé");
		enum msg_envoi a = msg_renvoyer(id);
		msg_fil_relire();
		enum msg_envoi b = msg_renvoyer(id);
		sain(a == MSG_ENVOYE && b == MSG_VIDE, "renvoi touché deux fois : le second ne renvoie rien (une seule commande)");
		msg_fil_fermer();
	}

	/* ---- 4. message perdu entre le dépôt et la base ---- */
	{
		/* une ligne écrite en deux fois (zmodemd au milieu de son write) */
		char a[100];
		int na = snprintf(a, sizeof(a), "in\t%ld\t0639980011\tmoitié", t0 + 9);
		deposer(a, (size_t)na);
		zct_ranger(msg.t, &r);
		int avant = r.recus;
		deposer(" et fin\n", 8);
		zct_ranger(msg.t, &r);
		msg_fils_charger();
		int ff = fil_de_adresse("0639980011");
		bool entier = false;
		if (ff >= 0 && msg_fil_ouvrir(msg.fils[ff].id, false) && msg.n_bulles == 1)
			entier = !strcmp(msg.bulles[0].texte, "moitié et fin");
		msg_fil_fermer();
		sain(avant == 0 && r.recus == 1 && entier, "ligne à moitié écrite : attendue, puis rangée entière, une fois");
	}
	{
		/* Messages en lecture seule (base plus récente) : le dépôt n'est pas rangé, rien n'est perdu */
		char d2[600];
		snprintf(d2, sizeof(d2), "in\t%ld\t0639980012\tgardé\n", t0 + 10);
		deposer(d2, strlen(d2));
		bool ro = msg.lecture_seule;
		msg.lecture_seule = true;
		bool change = msg_evenements();
		msg.lecture_seule = ro;
		size_t taille = 0;
		char *dep = zc_lire_fichier(log_sms, 1 << 20, &taille);
		/* le dépôt contient l'octet nul du cas 1 c : memmem, pas strstr */
		sain(dep && memmem(dep, taille, "gardé", strlen("gardé")), "lecture seule : la ligne reste dans le dépôt (rangée plus tard)");
		(void)change;
		free(dep);
	}

	msg_recherche_fermer();
	msg_fermer();
	char cmd[700];
	snprintf(cmd, sizeof(cmd), "rm -rf -- '%s'", dossier);
	if (system(cmd) != 0) verifie(false, "dossier jetable retiré");
	printf("== %d OK, %d KO, %d DEFAUT\n", ok, ko, defauts);
	return ko ? 1 : 0;
}

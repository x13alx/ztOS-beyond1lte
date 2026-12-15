// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Revue croisée du shell 2 (vague 2) sur la bibliothèque de téléphonie du
 * shell 21 (applis/commun/telephonie, zct). Ce banc ne modifie aucun de ses
 * fichiers : il s'y lie et montre des cas. Une ligne « DEFAUT » est un défaut
 * encore là ; « OK » un point vérifié sain. Tout se passe dans un dossier
 * jetable de /tmp, sur des numéros et noms inventés.
 * Lancé par scripts/revue-s21.sh. Écrit pour ztOS (Galaxy S10) par x13alx,
 * avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#include "telephonie/zct.h"

static int ok, defauts;
static void sain(bool vrai, const char *quoi) {
	printf("%s %s\n", vrai ? "OK" : "DEFAUT", quoi);
	if (vrai) ok++; else defauts++;
}

static char dossier[] = "/tmp/revue-s21.XXXXXX";
static char premier[64];

static bool garder(const struct zct_message *m, void *a) {
	(void)a;
	snprintf(premier, sizeof(premier), "%s", m->texte);
	return false;
}

static zct *ouvrir(const char *sous, const char *indicatif, const char *sms) {
	static char d[4][600];
	static int k;
	char *b = d[k++ % 4];
	snprintf(b, 600, "%s/%s", dossier, sous);
	struct zct_options o = { .dossier = b, .depot_appels = "", .depot_sms = sms ? sms : "", .ancien = "", .indicatif = indicatif };
	zct *t = NULL;
	return zct_ouvrir(&t, &o) == ZCT_OK ? t : NULL;
}

static bool contact(zct *t, const char *prenom, const char *numero) {
	struct zct_contact c;
	zct_contact_init(&c);
	snprintf(c.prenom, sizeof(c.prenom), "%s", prenom);
	zct_contact_ajouter_numero(&c, "mobile", numero);
	bool r = zct_contact_enregistrer(t, &c) == ZCT_OK;
	zct_contact_liberer(&c);
	return r;
}

static void ecrire(const char *chemin, const char *octets, size_t n) {
	FILE *f = fopen(chemin, "ab");
	if (f) { fwrite(octets, 1, n, f); fclose(f); }
}

int main(void) {
	char cle1[ZCT_CLE], cle2[ZCT_CLE], sms[700], ligne[300];
	if (!mkdtemp(dossier)) return 2;

	/* 1. Un expéditeur alphanumérique (lettres) dont le nom plié a la forme d'une
	 *    clé de numéro court : « C:17 » prend la clé « c:17 » du numéro 17. */
	zct_cle(cle1, "C:17", "33");
	zct_cle(cle2, "17", "33");
	sain(strcmp(cle1, cle2) != 0, "clé : l'expéditeur en lettres « C:17 » ne prend pas la clé du numéro court 17");
	zct *t = ouvrir("a", "33", NULL);
	int64_t f17 = 0, fspam = 0;
	if (t && contact(t, "Police secours", "17")) {
		zct_fil_de(t, "17", true, &f17);
		zct_fil_de(t, "C:17", true, &fspam);
		sain(f17 && fspam && f17 != fspam, "fil : un SMS de « C:17 » n'entre pas dans le fil du 17");
		struct zct_ligne l;
		memset(&l, 0, sizeof(l));
		bool joint = zct_contact_du_numero(t, "C:17", &l) == ZCT_OK && l.id;
		sain(!joint, "fiche : « C:17 » n'est pas montré sous le nom de la fiche du 17 (usurpation)");
		zct_fermer(t);
	} else {
		sain(false, "base a ouverte");
	}

	/* 2. Pays inconnu (indicatif vide) : la clé d'un numéro est « 9: » et ses neuf
	 *    derniers chiffres ; un expéditeur alphanumérique de 11 caractères
	 *    « 9:612345678 » prend la même. */
	zct_cle(cle1, "9:612345678", "");
	zct_cle(cle2, "0612345678", "");
	sain(strcmp(cle1, cle2) != 0, "clé, pays inconnu : l'expéditeur « 9:612345678 » ne prend pas la clé de 06 12 34 56 78");

	/* 3. Service : « S:*123# » (lettres) contre le code *123#. */
	zct_cle(cle1, "S:*123#", "33");
	zct_cle(cle2, "*123#", "33");
	sain(strcmp(cle1, cle2) != 0, "clé : l'expéditeur « S:*123# » ne prend pas la clé du code de service *123#");

	/* 4. SMS hostiles dans le dépôt de zmodemd : octet nul, très long, UTF-8 invalide,
	 *    tabulation et retour non échappés. Rangement : ne doit ni planter ni perdre. */
	snprintf(sms, sizeof(sms), "%s/depot-sms", dossier);
	long q = (long)time(NULL);
	int n = snprintf(ligne, sizeof(ligne), "in\t%ld\t0611111111\tavant", q);
	ecrire(sms, ligne, (size_t)n);
	ecrire(sms, "\0apres le nul\n", 14);
	char *long_txt = malloc(200000);
	memset(long_txt, 'x', 199999);
	long_txt[199999] = 0;
	n = snprintf(ligne, sizeof(ligne), "in\t%ld\t0622222222\t", q + 1);
	ecrire(sms, ligne, (size_t)n);
	ecrire(sms, long_txt, strlen(long_txt));
	ecrire(sms, "\n", 1);
	n = snprintf(ligne, sizeof(ligne), "in\t%ld\t0633333333\tbad \xff\xfe utf8\n", q + 2);
	ecrire(sms, ligne, (size_t)n);
	/* cinquième champ (zmodemd, shell 15, 29264c3) : le type du SMS ; une
	 * tabulation du texte est déjà changée en espace par zmodemd (echappe_sms) :
	 * le texte est le quatrième champ seul (le cas « tabulation brute » de la
	 * première revue est retiré : il contredit ce contrat) */
	n = snprintf(ligne, sizeof(ligne), "in\t%ld\t0644444444\tune ligne avec son type\ttexte\n", q + 3);
	ecrire(sms, ligne, (size_t)n);
	t = ouvrir("b", "33", sms);
	if (t) {
		struct zct_rangement r;
		zct_ranger(t, &r);
		sain(zct_message_compter(t) == 4, "dépôt hostile : les quatre SMS rangés, sans plantage");
		int64_t f = 0;
		if (zct_fil_de(t, "0611111111", false, &f) == ZCT_OK) {
			premier[0] = 0;
			zct_fil_messages(t, f, 0, 1, garder, NULL);
			sain(strstr(premier, "apres") != NULL, "octet nul dans un SMS : la suite du texte est gardée (aujourd'hui coupée au nul, sans trace)");
		}
		if (zct_fil_de(t, "0644444444", false, &f) == ZCT_OK) {
			premier[0] = 0;
			zct_fil_messages(t, f, 0, 1, garder, NULL);
			sain(!strcmp(premier, "une ligne avec son type"),
				"cinquième champ de zmodemd (type « texte ») : il n'entre pas dans le texte du SMS");
		}
		zct_fermer(t);
	}
	free(long_txt);

	/* 5. Base abîmée : zct_ouvrir refuse, et le fichier reste tel quel (rien de perdu) ;
	 *    mais aucune appli ne peut plus rien montrer, et rien ne le dit à la personne. */
	char base[700];
	snprintf(base, sizeof(base), "%s/c", dossier);
	mkdir(base, 0700);
	snprintf(base, sizeof(base), "%s/c/telephonie.db", dossier);
	ecrire(base, "ceci n'est pas une base SQLite, abimee pour le banc................................................................................................", 140);
	/* le fichier abîmé doit rester intact : à sa place, ou mis de côté sous
	 * telephonie.db.abimee-AAAAMMJJ-HHMMSS (correction du shell 21, lot 10) */
	t = ouvrir("c", "33", NULL);
	char garde[800] = "", cmd_g[900];
	snprintf(cmd_g, sizeof(cmd_g), "ls -1 '%s/c/' | grep -m1 '^telephonie.db.abimee-'", dossier);
	FILE *pg = popen(cmd_g, "r");
	if (pg && fgets(garde, sizeof(garde), pg)) garde[strcspn(garde, "\n")] = 0;
	if (pg) pclose(pg);
	char cherche[900];
	snprintf(cherche, sizeof(cherche), "%s/c/%s", dossier, garde[0] ? garde : "telephonie.db");
	FILE *fg = fopen(cherche, "rb");
	char lu[200] = "";
	size_t nlu = fg ? fread(lu, 1, sizeof(lu) - 1, fg) : 0;
	if (fg) fclose(fg);
	sain(nlu == 140 && !strncmp(lu, "ceci n'est pas une base SQLite", 30),
		"base abîmée : le fichier abîmé est gardé intact (à sa place ou mis de côté)");
	sain(t != NULL, "base abîmée : la bibliothèque s'ouvre quand même (base mise de côté, neuve recréée et reprise des dépôts) ; aujourd'hui elle refuse");
	if (t) zct_fermer(t);

	/* 6. Disque plein ou dépôt en erreur : une erreur SQL au rangement empêche toute
	 *    ouverture (zct_ouvrir : « if (zct_ranger(...) == ZCT_ERREUR) goto rate »).
	 *    Montré avec une base en lecture seule par ses droits. */
	t = ouvrir("d", "33", NULL);
	if (t) zct_fermer(t);
	snprintf(base, sizeof(base), "%s/d/telephonie.db", dossier);
	snprintf(sms, sizeof(sms), "%s/depot-d", dossier);
	n = snprintf(ligne, sizeof(ligne), "in\t%ld\t0655555555\tbonjour\n", q);
	ecrire(sms, ligne, (size_t)n);
	chmod(base, 0400);
	t = ouvrir("d", "33", sms);
	sain(t != NULL || getuid() == 0, "base non inscriptible et dépôt à ranger : la base s'ouvre au moins en lecture (aujourd'hui : refus, rien ne s'affiche)");
	if (t) zct_fermer(t);
	chmod(base, 0600);

	printf("== %d OK, %d DEFAUT\n", ok, defauts);
	char cmd[200];
	snprintf(cmd, sizeof(cmd), "rm -rf -- '%s'", dossier);
	if (system(cmd) != 0) fprintf(stderr, "dossier laissé : %s\n", dossier);
	return 0;
}

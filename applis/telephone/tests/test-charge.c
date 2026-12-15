// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/telephone/tests : l'essai de charge de Téléphone. 5 000
 * contacts et 20 000 appels (ZT_CHARGE=1 ; sans lui, dix fois moins) :
 * ouverture de l'appli (journal chargé par tranche de 300, joint aux fiches),
 * rendu du journal, tranches de défilement du journal (début, milieu, fin),
 * suggestions du clavier, fiche d'un numéro avec ses appels. Temps et pic de
 * mémoire écrits ; des seuils larges cassent l'essai.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <time.h>
#include "telephone.h"
#include "telephonie/tests/charge-temps.h"

static int ko;

static void verifie(bool vrai, const char *quoi)
{
	printf("%s %s\n", vrai ? "OK" : "KO", quoi);
	ko += !vrai;
}

static double maintenant(void)
{
	struct timespec ts;
	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ts.tv_sec + ts.tv_nsec / 1e9;
}

static bool compter(const struct zct_appel *a, void *arg)
{
	(void)a;
	++*(int *)arg;
	return true;
}

int main(void)
{
	const bool plein = getenv("ZT_CHARGE") && !strcmp(getenv("ZT_CHARGE"), "1");
	const int N_CONTACTS = plein ? 5000 : 500, N_APPELS = plein ? 20000 : 2000;
	char dossier[600], base[700], ancien[700], depot[700], chemin[800], t[200];
	const char *home = getenv("HOME");
	snprintf(dossier, sizeof(dossier), "%s/charge-XXXXXX", home ? home : "/tmp");
	if (!mkdtemp(dossier))
		return 2;
	snprintf(base, sizeof(base), "%s/base", dossier);
	snprintf(ancien, sizeof(ancien), "%s/ancien", dossier);
	mkdir(ancien, 0700);
	snprintf(depot, sizeof(depot), "%s/calls", dossier);
	snprintf(chemin, sizeof(chemin), "%s/contacts", ancien);
	FILE *f = fopen(chemin, "w");
	for (int i = 0; f && i < N_CONTACTS; i++)
		fprintf(f, "Prénom%d Nom%04d\t06%08d\t\t\t\t\n", i, i, 30000000 + i);
	if (f)
		fclose(f);
	f = fopen(depot, "w");
	for (int i = 0; f && i < N_APPELS; i++)
		fprintf(f, "%s\t%d\t06%08d\t%d\n", i % 3 == 0 ? "in" : i % 3 == 1 ? "out" : "missed",
			1700000000 + i * 60, 30000000 + i % N_CONTACTS, i % 3 == 2 ? 0 : i % 700);
	if (f)
		fclose(f);
	printf("charge : %d contacts, %d appels (%s)\n", N_CONTACTS, N_APPELS, plein ? "ZT_CHARGE=1" : "réduite");

	/* la base faite une fois (la reprise est mesurée par test-charge de Contacts) */
	struct zct_options o = { .dossier = base, .ancien = ancien, .depot_appels = depot, .depot_sms = "", .indicatif = "33" };
	zct *z;
	verifie(zct_ouvrir(&z, &o) == ZCT_OK && zct_appel_compter(z) == N_APPELS, "base faite");
	zct_fermer(z);
	setenv("ZT_CELL_STATUS", "/nonexistent", 1);

	double d = maintenant();
	verifie(telephone_init(base), "Téléphone s'ouvre");
	double t_ouvrir = maintenant() - d;
	tel.rendu = true;
	snprintf(t, sizeof(t), "ouverture de Téléphone, journal chargé (%d appels joints) en %.0f ms (seuil 1 000 ms)",
		tel.n_journal, t_ouvrir * 1e3);
	verifie(tel.n_journal == 300, "journal chargé : 300 appels joints");
	TEMPS(verifie, t_ouvrir < 1.0, t);

	const char *sortie = getenv("ZC_TEST_SORTIE");
	snprintf(chemin, sizeof(chemin), "%s/charge-journal.png", sortie ? sortie : ".");
	d = maintenant();
	verifie(zmc_render_png(&telephone_appli, P_JOURNAL, 760, chemin) == 0, "journal rendu");
	double t_rendu = maintenant() - d;
	snprintf(t, sizeof(t), "rendu du journal (300 lignes) en %.0f ms (seuil 2 000 ms)", t_rendu * 1e3);
	TEMPS(verifie, t_rendu < 2.0, t);

	static const double parts[] = { 0, 0.5, 0.99 };
	double pire = 0;
	for (int i = 0; i < 3; i++) {
		int n = 0;
		d = maintenant();
		zct_appel_lister(tel.t, (int)(N_APPELS * parts[i]), 30, compter, &n);
		double e = maintenant() - d;
		if (e > pire)
			pire = e;
	}
	snprintf(t, sizeof(t), "tranche de 30 appels joints, pire des trois places : %.1f ms (seuil 100 ms)", pire * 1e3);
	TEMPS(verifie, pire < 0.1, t);

	snprintf(tel.chiffres, sizeof(tel.chiffres), "06300001");	/* 0630000120 à 129 : dans les deux tailles */
	d = maintenant();
	telephone_activer(ACT_TOUCHE, '2');
	double t_sugg = maintenant() - d;
	snprintf(t, sizeof(t), "suggestions du clavier (%d) en %.1f ms (seuil 100 ms)", tel.n_suggestions, t_sugg * 1e3);
	verifie(tel.n_suggestions > 0, "suggestions trouvées");
	TEMPS(verifie, t_sugg < 0.1, t);

	snprintf(tel.numero, sizeof(tel.numero), "0630000007");
	snprintf(chemin, sizeof(chemin), "%s/charge-numero.png", sortie ? sortie : ".");
	d = maintenant();
	verifie(zmc_render_png(&telephone_appli, P_NUMERO, 760, chemin) == 0, "fiche d'un numéro rendue");
	double t_num = maintenant() - d;
	snprintf(t, sizeof(t), "fiche d'un numéro et ses appels en %.0f ms (seuil 500 ms)", t_num * 1e3);
	TEMPS(verifie, t_num < 0.5, t);

	struct rusage r;
	getrusage(RUSAGE_SELF, &r);
	printf("mesures : pic mémoire du processus %.1f Mio\n", r.ru_maxrss / 1024.0);
	snprintf(t, sizeof(t), "pic mémoire %.0f Mio (seuil 200 Mio)", r.ru_maxrss / 1024.0);
	TEMPS(verifie, r.ru_maxrss < 200 * 1024, t);	/* sous qemu, le pic compte aussi l'émulateur */

	printf("%s test-charge (%d KO)\n", ko ? "ECHEC" : "REUSSI", ko);
	return ko != 0;
}

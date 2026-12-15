// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/contacts/tests : l'essai de charge de Contacts et de la base
 * de téléphonie. 5 000 contacts et 20 000 appels (ZT_CHARGE=1 ; sans lui, dix
 * fois moins, pour que « make check » reste court) : reprise des fichiers de
 * la 0.5, réouverture, liste chargée, rendu de la liste, recherche, tranches
 * de défilement (début, milieu, fin), fiche. Temps et mémoire (pic du
 * processus, getrusage) écrits ; des seuils larges cassent l'essai.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <time.h>
#include "contacts.h"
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

static long pic_ko(void)
{
	struct rusage r;
	getrusage(RUSAGE_SELF, &r);
	return r.ru_maxrss;	/* Linux : en Kio */
}

static int compter(const struct zct_ligne *l, void *arg)
{
	(void)l;
	return ++*(int *)arg, 1;
}

static bool compter_b(const struct zct_ligne *l, void *arg)
{
	return compter(l, arg);
}

int main(void)
{
	const bool plein = getenv("ZT_CHARGE") && !strcmp(getenv("ZT_CHARGE"), "1");
	const int N_CONTACTS = plein ? 5000 : 500, N_APPELS = plein ? 20000 : 2000;
	char dossier[600], ancien[700], depot[700], chemin[800], t[200];
	const char *home = getenv("HOME");
	snprintf(dossier, sizeof(dossier), "%s/charge-XXXXXX", home ? home : "/tmp");
	if (!mkdtemp(dossier))
		return 2;
	snprintf(ancien, sizeof(ancien), "%s/ancien", dossier);
	mkdir(ancien, 0700);
	snprintf(depot, sizeof(depot), "%s/calls", dossier);

	/* les fichiers de la 0.5, inventés */
	snprintf(chemin, sizeof(chemin), "%s/contacts", ancien);
	FILE *f = fopen(chemin, "w");
	for (int i = 0; f && i < N_CONTACTS; i++)
		fprintf(f, "Prénom%d Nom%04d\t06%08d\t%s\t\tnote %d\t\n", i, i, 30000000 + i,
			i % 4 ? "" : "+33100000000", i);
	if (f)
		fclose(f);
	f = fopen(depot, "w");
	for (int i = 0; f && i < N_APPELS; i++)
		fprintf(f, "%s\t%d\t06%08d\t%d\n", i % 3 == 0 ? "in" : i % 3 == 1 ? "out" : "missed",
			1700000000 + i * 60, 30000000 + i % N_CONTACTS, i % 3 == 2 ? 0 : i % 700);
	if (f)
		fclose(f);
	long pic0 = pic_ko();
	printf("charge : %d contacts, %d appels (%s)\n", N_CONTACTS, N_APPELS, plein ? "ZT_CHARGE=1" : "réduite");

	/* 1. première ouverture : reprise de tout, en une transaction */
	struct zct_options o = { .dossier = dossier, .ancien = ancien, .depot_appels = depot, .depot_sms = "",
		.indicatif = "33" };
	zct *z;
	double d = maintenant();
	int rc = zct_ouvrir(&z, &o);
	double t_reprise = maintenant() - d;
	verifie(rc == ZCT_OK && zct_contact_compter(z) == N_CONTACTS && zct_appel_compter(z) == N_APPELS,
		"reprise : tout y est");
	zct_fermer(z);
	snprintf(t, sizeof(t), "reprise en %.2f s (seuil %d s)", t_reprise, plein ? 10 : 3);
	TEMPS(verifie, t_reprise < (plein ? 10 : 3), t);

	/* 2. Contacts : ouverture (base déjà faite) et liste chargée */
	d = maintenant();
	verifie(contacts_init(dossier), "Contacts s'ouvre");
	double t_ouvrir = maintenant() - d;
	ct.rendu = true;
	snprintf(t, sizeof(t), "ouverture de Contacts et liste chargée en %.0f ms, %d lignes (seuil 1 500 ms)",
		t_ouvrir * 1e3, ct.n_lignes);
	verifie(ct.n_lignes == N_CONTACTS, "liste chargée en entier");
	TEMPS(verifie, t_ouvrir < 1.5, t);

	/* 3. rendu de la liste (le haut ; zmc_list ne dessine que les rangées à l'écran) */
	const char *sortie = getenv("ZC_TEST_SORTIE");
	snprintf(chemin, sizeof(chemin), "%s/charge-liste.png", sortie ? sortie : ".");
	d = maintenant();
	verifie(zmc_render_png(&contacts_appli, P_LISTE, 760, chemin) == 0, "liste rendue");
	double t_rendu = maintenant() - d;
	snprintf(t, sizeof(t), "rendu de la liste en %.0f ms (seuil 1 500 ms)", t_rendu * 1e3);
	TEMPS(verifie, t_rendu < 1.5, t);

	/* 4. recherche : un nom, un morceau de numéro, sans accents */
	static const char *const cherches[] = { "nom4321", "prenom12", "06 3000", "+33630000" };
	for (int i = 0; i < 4; i++) {
		snprintf(ct.requete, sizeof(ct.requete), "%s", cherches[i]);
		ct.n_trouves = 0;
		d = maintenant();
		int n = 0;
		zct_contact_lister(ct.t, ct.requete, 0, 0, 50, compter_b, &n);
		double t_cherche = maintenant() - d;
		snprintf(t, sizeof(t), "recherche « %s » : %d trouvés en %.1f ms (seuil 200 ms)", cherches[i], n, t_cherche * 1e3);
		TEMPS(verifie, t_cherche < 0.2, t);
	}

	/* 5. défilement : les tranches de 30 au début, au milieu, à la fin */
	static const double parts[] = { 0, 0.5, 0.99 };
	double pire = 0;
	for (int i = 0; i < 3; i++) {
		int n = 0;
		d = maintenant();
		zct_contact_lister(ct.t, NULL, 0, (int)(N_CONTACTS * parts[i]), 30, compter_b, &n);
		double e = maintenant() - d;
		if (e > pire)
			pire = e;
	}
	snprintf(t, sizeof(t), "tranche de 30 fiches, pire des trois places : %.1f ms (seuil 100 ms)", pire * 1e3);
	TEMPS(verifie, pire < 0.1, t);

	/* 6. une fiche au milieu, avec ses appels */
	d = maintenant();
	verifie(contacts_ouvrir_fiche(ct.lignes[N_CONTACTS / 2].id, P_LISTE), "fiche du milieu ouverte");
	snprintf(chemin, sizeof(chemin), "%s/charge-fiche.png", sortie ? sortie : ".");
	verifie(zmc_render_png(&contacts_appli, P_FICHE, 760, chemin) == 0, "fiche rendue");
	double t_fiche = maintenant() - d;
	snprintf(t, sizeof(t), "fiche ouverte et rendue en %.0f ms (seuil 500 ms)", t_fiche * 1e3);
	TEMPS(verifie, t_fiche < 0.5, t);

	/* 7. réouverture de la base, rien à ranger */
	d = maintenant();
	verifie(zct_ouvrir(&z, &o) == ZCT_OK, "réouverture");
	double t_re = maintenant() - d;
	zct_fermer(z);
	snprintf(t, sizeof(t), "réouverture en %.1f ms (seuil 200 ms)", t_re * 1e3);
	TEMPS(verifie, t_re < 0.2, t);

	long pic = pic_ko();
	struct stat st;
	snprintf(chemin, sizeof(chemin), "%s/telephonie.db", dossier);
	stat(chemin, &st);
	printf("mesures : base %.1f Mio ; pic mémoire du processus %.1f Mio (au départ %.1f Mio)\n",
		st.st_size / 1048576.0, pic / 1024.0, pic0 / 1024.0);
	snprintf(t, sizeof(t), "pic mémoire %.0f Mio (seuil 200 Mio)", pic / 1024.0);
	TEMPS(verifie, pic < 200 * 1024, t);	/* sous qemu, le pic compte aussi l'émulateur */

	printf("%s test-charge (%d KO)\n", ko ? "ECHEC" : "REUSSI", ko);
	return ko != 0;
}

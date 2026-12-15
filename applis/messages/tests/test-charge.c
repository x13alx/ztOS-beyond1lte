// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/messages/tests : essai de charge de Messages. 2 000
 * conversations, 50 000 messages (reçus par le dépôt de zmodemd, comme pour
 * de vrai), puis : première ouverture (rangement et index de recherche),
 * ouverture suivante, liste, défilement, fil ouvert et remonté jusqu'au
 * premier message, recherche (mot fréquent, mot rare, début de mot). Temps et
 * mémoire (pic du processus, VmHWM) notés ; quelques bornes vérifiées.
 * Ne tourne que si MESSAGES_CHARGE=1 (sinon il dit qu'il saute) : lancé par
 * scripts/charge-messages-s02.sh. Données inventées, numéros des tranches de
 * fiction de l'ARCEP (06 39 98 xx xx), dossier jetable.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include "messages.h"
#include "exemples.h"

#define FILS 2000
#define PAR_FIL 25

static int ko, ok;
static void verifie(bool vrai, const char *quoi) {
	printf("%s %s\n", vrai ? "OK" : "KO", quoi);
	if (vrai) ok++; else ko++;
}

/* une durée ne se juge qu'au banc natif x86-64, jamais sous émulation (ZT_EMULE) */
static bool duree_jugee(void) {
#if defined(__x86_64__)
	return !getenv("ZT_EMULE");
#else
	return false;
#endif
}

static double maintenant(void) {
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return (double)t.tv_sec + t.tv_nsec / 1e9;
}

/* « VmRSS » ou « VmHWM » de /proc/self/status, en Mio. */
static double memoire(const char *cle) {
	char ligne[200];
	double kio = 0;
	FILE *f = fopen("/proc/self/status", "r");
	while (f && fgets(ligne, sizeof(ligne), f)) {
		if (!strncmp(ligne, cle, strlen(cle))) kio = atof(ligne + strlen(cle) + 1);
	}
	if (f) fclose(f);
	return kio / 1024.0;
}

static void mesure(const char *quoi, double debut) {
	printf("   %-58s %8.3f s   RSS %6.1f Mio   pic %6.1f Mio\n", quoi, maintenant() - debut,
		memoire("VmRSS:"), memoire("VmHWM:"));
}

static bool rendu(int page, const char *nom) {
	char chemin[1024];
	const char *sortie = getenv("ZC_TEST_SORTIE");
	snprintf(chemin, sizeof(chemin), "%s/%s", sortie ? sortie : ".", nom);
	return zmc_render_png(&messages_appli, page, 664, chemin) == 0;
}

static int compter(const char *tape) { return msg_recherche(tape, 0, 0, NULL, NULL); }

int main(void) {
	if (!getenv("MESSAGES_CHARGE")) {
		printf("essai de charge sauté (MESSAGES_CHARGE=1 pour le lancer)\n== 0 OK, 0 KO\n");
		return 0;
	}
	char dossier[] = "/tmp/charge-messages.XXXXXX", sms[700], index[700], tampons[4][512];
	if (!mkdtemp(dossier)) return 1;
	/* une base d'exemple pour les réglages, puis le dépôt rempli */
	verifie(exemples_creer(dossier, false), "base d'exemple créée");
	snprintf(sms, sizeof(sms), "%s/depot/sms/log", dossier);
	snprintf(index, sizeof(index), "%s/recherche.db", dossier);
	static const char *const mots[] = { "rendez-vous", "boulangerie", "réunion", "gare", "anniversaire",
		"vacances", "facture", "cinéma", "piscine", "marché" };
	double t0 = maintenant();
	FILE *f = fopen(sms, "a");
	long base = (long)time(NULL) - 90L * 86400;
	for (int i = 0; f && i < FILS * PAR_FIL; i++) {
		int fil = i % FILS;
		fprintf(f, "in\t%ld\t063998%04d\tBonjour, message %d au sujet de %s, %s le %d.\n",
			base + i * 150L, fil + 2000, i, mots[i % 10], mots[(i / 10) % 10], i % 28 + 1);
	}
	/* un mot rare, une seule fois */
	if (f) fprintf(f, "in\t%ld\t0639982000\tLe mot rare est hippocampe.\n", base + 80000L * 150);
	if (f) fclose(f);
	mesure("dépôt de 50 001 lignes écrit", t0);

	struct zct_options o;
	exemples_options(&o, dossier, tampons);
	t0 = maintenant();
	verifie(messages_init(&o, index), "première ouverture : rangement des 50 001 SMS et index de recherche");
	double premiere = maintenant() - t0;
	mesure("première ouverture (rangement, index FTS5, liste)", t0);
	verifie(msg.n_fils >= FILS, "2 000 conversations dans la liste (et celles de l'exemple)");
	verifie(zct_message_compter(msg.t) >= FILS * PAR_FIL, "50 000 messages dans la base");
	verifie(msg_recherche_compter() == zct_message_compter(msg.t), "l'index compte autant que la base");
	if (duree_jugee())
		verifie(premiere < 60, "première ouverture en moins d'une minute au banc");
	msg_recherche_fermer();
	msg_fermer();

	t0 = maintenant();
	verifie(messages_init(&o, index), "ouverture suivante");
	double suivante = maintenant() - t0;
	mesure("ouverture suivante (rien à ranger, index à jour)", t0);
	if (duree_jugee())
		verifie(suivante < 2, "ouverture suivante en moins de 2 s au banc");

	t0 = maintenant();
	msg_fils_charger();
	mesure("liste des 2 000 conversations relue", t0);

	t0 = maintenant();
	verifie(rendu(P_FILS, "charge-liste.png"), "liste dessinée");
	mesure("liste dessinée (premier écran)", t0);
	setenv("ZMC_RENDER_SCROLL", "100000", 1);
	t0 = maintenant();
	verifie(rendu(P_FILS, "charge-liste-bas.png"), "liste dessinée tout en bas (défilement)");
	mesure("liste dessinée au bout du défilement", t0);
	unsetenv("ZMC_RENDER_SCROLL");

	int64_t f1 = msg.fils[0].id;
	t0 = maintenant();
	verifie(msg_fil_ouvrir(f1, false) && msg.n_bulles > 0, "un fil ouvert (dernière tranche)");
	mesure("fil ouvert (40 derniers messages)", t0);
	t0 = maintenant();
	int tours = 0;
	while (msg_fil_plus() > 0 && tours < 100) tours++;
	mesure("fil remonté jusqu'au premier message", t0);
	verifie(msg.debut_atteint, "le premier message du fil atteint");
	t0 = maintenant();
	verifie(rendu(P_FIL, "charge-fil.png"), "fil entier dessiné");
	mesure("fil entier dessiné", t0);
	msg_fil_fermer();

	t0 = maintenant();
	int n = compter("boulangerie");
	mesure("recherche d'un mot fréquent (« boulangerie »)", t0);
	verifie(n >= 9000, "mot fréquent : des milliers de résultats");
	t0 = maintenant();
	n = msg_recherche("boulangerie", 0, 60, NULL, NULL);
	mesure("recherche d'un mot fréquent, première page (60)", t0);
	t0 = maintenant();
	n = compter("hippocampe");
	mesure("recherche d'un mot rare (« hippocampe »)", t0);
	verifie(n == 1, "mot rare : un résultat");
	t0 = maintenant();
	n = compter("anniv rendez");
	mesure("recherche par début de deux mots (« anniv rendez »)", t0);
	verifie(n > 0, "début de deux mots : des résultats");
	t0 = maintenant();
	messages_rendu_texte(P_RECHERCHE, "réunion piscine", false);
	verifie(rendu(P_RECHERCHE, "charge-recherche.png"), "page de recherche dessinée");
	mesure("page de recherche (« réunion piscine ») dessinée", t0);

	printf("   pic de mémoire du processus : %.1f Mio\n", memoire("VmHWM:"));
	msg_recherche_fermer();
	msg_fermer();
	exemples_effacer(dossier);
	printf("== %d OK, %d KO\n", ok, ko);
	return ko != 0;
}

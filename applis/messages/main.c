// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/messages : main() seul. Les tests se lient à tout le dossier
 * sauf à ce fichier.
 *
 *	ztmessages			les conversations
 *	ztmessages NUMÉRO		cette conversation, prête à écrire (Téléphone,
 *					Contacts, « répondre par SMS »)
 *	ztmessages --tuile		range les dépôts, écrit la tuile vivante, s'arrête
 *	ztmessages --exemples DOSSIER	la base d'exemple dans DOSSIER/telephonie (rendus)
 *	ztmessages --render PAGE FICHIER
 *		une page dans un PNG, sans écran, sur des conversations inventées
 *		(dans un dossier jetable, jamais la vraie base) : fils, choisir,
 *		fil, brouillon, trouve (le fil ouvert sur un message trouvé),
 *		nouveau, recherche
 *
 * Le programme garde le nom de celui de l'amont (ztmessages) : le shell,
 * Téléphone et Contacts le lancent par ce nom.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "messages.h"
#include "exemples.h"

static int rendre(const char *page, const char *fichier) {
	char dossier[] = "/tmp/ztmessages-rendu.XXXXXX", index[600];
	if (!mkdtemp(dossier)) return 1;
	int rc = 1;
	if (exemples_creer(dossier, true)) {
		char tampons[4][512];
		struct zct_options o;
		exemples_options(&o, dossier, tampons);
		snprintf(index, sizeof(index), "%s/recherche.db", dossier);
		if (messages_init(&o, index)) {
			int p = P_FILS;
			if (!strcmp(page, "choisir")) {
				messages_rendu_texte(P_FILS, "choisir", false);
			} else if (!strcmp(page, "fil") || !strcmp(page, "brouillon")) {
				p = P_FIL;
				messages_ouvrir_pour_rendu(exemples_fil(dossier, exemples_lea()));
				if (!strcmp(page, "brouillon"))
					messages_rendu_texte(P_FIL, "Celui-ci est assez long pour demander plus d'un seul "
						"message, alors la case grandit et le compteur montre les parties : deux ici, "
						"et il continue encore un bon moment, au-delà de quatre lignes de la case, pour "
						"qu'on n'en voie plus que la fin.", true);
			} else if (!strcmp(page, "trouve")) {
				/* le fil ouvert depuis la recherche, sur le message trouvé */
				p = P_FIL;
				messages_rendu_texte(P_RECHERCHE, "baguette", false);
				struct msg_trouve t;
				if (messages_premier_trouve(&t)) messages_ouvrir_sur_pour_rendu(t.fil, t.message);
			} else if (!strcmp(page, "nouveau")) {
				p = P_NOUVEAU;
				messages_rendu_texte(P_NOUVEAU, "Moreau", true);
			} else if (!strcmp(page, "recherche")) {
				p = P_RECHERCHE;
				messages_rendu_texte(P_RECHERCHE, "baguette", false);
			} else if (strcmp(page, "fils")) {
				fprintf(stderr, "ztmessages : page inconnue (fils, choisir, fil, brouillon, trouve, nouveau, recherche)\n");
				p = -1;
			}
			if (p >= 0) rc = zmc_render_png(&messages_appli, p, 664, fichier);
		}
		msg_recherche_fermer();
		msg_fermer();
	}
	exemples_effacer(dossier);
	return rc;
}

/* « ztmessages --tuile » : range les dépôts de zmodemd dans la base, écrit
 * (ou retire) le signal de la tuile, et s'arrête. Lancé par l'unité de
 * l'utilisateur ztmessages-tuile.path quand un SMS arrive et que Messages
 * est fermé, et une fois à l'ouverture de la session. Pas de fenêtre, pas
 * d'index de recherche. */
static int tuile(void) {
	zc_init("messages");
	if (!msg_ouvrir(NULL)) return 1;
	if (!msg.lecture_seule) {
		struct zct_rangement r = { 0 };
		zct_ranger(msg.t, &r);
	}
	msg_fils_charger();
	int rc = msg_tuile_ecrire();
	msg_fermer();
	return rc < 0;
}

int main(int argc, char **argv) {
	if (argc == 4 && !strcmp(argv[1], "--render")) return rendre(argv[2], argv[3]);
	if (argc == 2 && !strcmp(argv[1], "--tuile")) return tuile();
	/* « --exemples DOSSIER » : la base d'exemple (personnes, messages, appels
	 * inventés) dans DOSSIER/telephonie, pour les rendus des autres applis
	 * (scripts/visuels-vitrine.sh). Jamais dans un dossier qui existe déjà avec
	 * une base : refusé. */
	if (argc == 3 && !strcmp(argv[1], "--exemples")) {
		char base[600];
		snprintf(base, sizeof(base), "%s/telephonie/telephonie.db", argv[2]);
		if (access(base, F_OK) == 0) { fprintf(stderr, "ztmessages : %s existe déjà, rien n'est écrit\n", base); return 1; }
		zc_creer_dossier(argv[2]);
		return exemples_creer(argv[2], true) ? 0 : 1;
	}
	if (!messages_init(NULL, NULL)) fprintf(stderr, "ztmessages : la base de téléphonie ne s'ouvre pas (%s)\n",
		msg.t ? zct_erreur(msg.t) : "?");
	int premiere = P_FILS;
	if (argc == 2 && argv[1][0] != '-') premiere = messages_adresse(argv[1]);
	zc_travail_init();
	messages_surveiller();
	return zmc_run(&messages_appli, premiere);
}

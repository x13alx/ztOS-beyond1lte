// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/telephone/tests : Téléphone sans écran ni modem. Un état du
 * modem et un tube d'essai (ZT_CELL_STATUS, ZT_CELL_CTL), une base d'essai :
 * composer, codes de service, urgences, appel entrant (fiche trouvée sous
 * l'autre forme du numéro), répondre, un appel composé qui ne sonne jamais,
 * fin d'appel, répondre par SMS (avec et sans jeton), appel rapide sur les
 * touches, « répondre par SMS » toujours visible, et les pages en PNG.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include "telephone.h"

static int ko, lecteur = -1;
static char etat[700], tube[700];

static void verifie(bool vrai, const char *quoi)
{
	printf("%s %s\n", vrai ? "OK" : "KO", quoi);
	ko += !vrai;
}

static void ecrire_etat(const char *texte)
{
	FILE *f = fopen(etat, "w");
	if (f) {
		fputs(texte, f);
		fclose(f);
	}
}

static void lire_tube(char *out, size_t n)
{
	ssize_t r = read(lecteur, out, n - 1);
	out[r > 0 ? r : 0] = 0;
}

static bool rendu(int page, const char *nom)
{
	char chemin[1024];
	const char *sortie = getenv("ZC_TEST_SORTIE");
	snprintf(chemin, sizeof(chemin), "%s/%s", sortie ? sortie : ".", nom);
	remove(chemin);
	if (zmc_render_png(&telephone_appli, page, 760, chemin) != 0)
		return false;
	cairo_surface_t *s = cairo_image_surface_create_from_png(chemin);
	bool bon = cairo_surface_status(s) == CAIRO_STATUS_SUCCESS && cairo_image_surface_get_width(s) > 0;
	cairo_surface_destroy(s);
	return bon;
}

static void raz(void)
{
	char t[256];
	memset(&tel.a, 0, sizeof(tel.a));
	snprintf(tel.a.etat, sizeof(tel.a.etat), "idle");
	tel.chiffres[0] = 0;
	tel.note = NULL;
	tel.urgence_seule = false;
	while (read(lecteur, t, sizeof(t)) > 0) {
	}
}

int main(void)
{
	char dossier[600], ligne[256];
	const char *home = getenv("HOME");
	snprintf(dossier, sizeof(dossier), "%s/base-XXXXXX", home ? home : "/tmp");
	if (!mkdtemp(dossier))
		return 2;
	snprintf(etat, sizeof(etat), "%s/status", dossier);
	snprintf(tube, sizeof(tube), "%s/ctl", dossier);
	mkfifo(tube, 0600);
	lecteur = open(tube, O_RDONLY | O_NONBLOCK);
	setenv("ZT_CELL_STATUS", etat, 1);
	setenv("ZT_CELL_CTL", tube, 1);
	setenv("XDG_RUNTIME_DIR", dossier, 1);
	ecrire_etat("modem=en ligne\nsim=ready\noperator=Opérateur\ncall=idle\n");

	char base[700];
	snprintf(base, sizeof(base), "%s/donnees", dossier);
	verifie(telephone_init(base), "la base s'ouvre");
	tel.rendu = true;	/* pas de son, pas de lancement, pas de changement de page */
	zct_indicatif_poser(tel.t, "33");

	/* une fiche, enregistrée en 06 */
	struct zct_contact c;
	zct_contact_init(&c);
	snprintf(c.prenom, sizeof(c.prenom), "Camille");
	snprintf(c.nom, sizeof(c.nom), "Martin");
	zct_contact_ajouter_numero(&c, "mobile", "06 39 98 01 01");
	zct_contact_enregistrer(tel.t, &c);
	int64_t numero_id = c.numeros[0].id;
	zct_contact_liberer(&c);
	zct_rapide_poser(tel.t, 2, numero_id, NULL);
	telephone_recharger();

	/* la zone de B4 : un nom sur trois lignes la réduit, les boutons ne bougent pas */
	double z1 = appel_zone_h(760, 1, 0), z3 = appel_zone_h(760, 3, 0);
	verifie(z1 > z3 && z3 > 0 && z1 - z3 == 2 * 48, "trois lignes de nom : la zone perd deux lignes, rien d'autre");
	verifie(appel_zone_h(420, 3, 0) == 0, "petite fenêtre : plus de zone, le nom et les boutons restent");

	/* composer */
	verifie(telephone_composer("06 39 98 01 01"), "composer");
	lire_tube(ligne, sizeof(ligne));
	verifie(!strcmp(ligne, "call 0639980101\n"), "« call 0639980101 » sur le tube");
	verifie(!strcmp(tel.a.etat, "dialing") && tel.a.fiche.id, "appel en cours de numérotation, fiche trouvée");
	verifie(rendu(P_APPEL, "tel-compose.png"), "écran d'appel rendu (numérotation)");
	/* l'état dit « incoming » pour un appel composé ici : il ne sonne jamais */
	ecrire_etat("modem=en ligne\nsim=ready\ncall=incoming\ncall_number=0639980101\n");
	appel_suivre();
	verifie(!strcmp(tel.a.etat, "active"), "un appel composé ici n'est jamais à décrocher");
	ecrire_etat("modem=en ligne\nsim=ready\noperator=Opérateur\ncall=active\ncall_number=0639980101\n");
	appel_suivre();
	tel.a.decroche = time(NULL) - 83;
	verifie(tel.a.en_cours && rendu(P_APPEL, "tel-en-cours.png"), "appel en cours rendu (B2)");
	telephone_activer(ACT_TOUCHE, '5');
	lire_tube(ligne, sizeof(ligne));
	verifie(!strcmp(ligne, "dtmf 5\n"), "une touche pendant l'appel : « dtmf 5 »");
	telephone_activer(ACT_MUET, 0);
	lire_tube(ligne, sizeof(ligne));
	verifie(tel.a.muet && !strcmp(ligne, "mute on\n"), "muet");
	telephone_activer(ACT_PAVE_APPEL, 0);
	verifie(rendu(P_APPEL, "tel-en-cours-pave.png"), "appel en cours, clavier ouvert");
	telephone_activer(ACT_RACCROCHER, 0);
	lire_tube(ligne, sizeof(ligne));
	verifie(tel.a.fini && strstr(ligne, "hangup\n"), "raccrocher : « hangup », appel terminé");
	verifie(strstr(ligne, "mute off\n") != NULL, "le muet est rendu au modem pour l'appel suivant");
	verifie(rendu(P_APPEL, "tel-fini.png"), "« appel terminé » rendu");

	/* codes de service, urgences */
	raz();
	verifie(!telephone_composer("*123#") && !strcmp(tel.chiffres, "*123#"), "un code de service ne part pas en appel");
	lire_tube(ligne, sizeof(ligne));
	verifie(!ligne[0], "rien sur le tube");
	raz();
	ecrire_etat("modem=en ligne\nsim=pin\ncall=idle\n");
	tel.urgence_seule = true;
	verifie(!telephone_composer("0639980101"), "clavier d'urgence : un numéro ordinaire refusé");
	tel.chiffres[0] = 0;
	telephone_activer(ACT_TOUCHE, '1');
	telephone_activer(ACT_TOUCHE, '1');
	telephone_activer(ACT_TOUCHE, '2');
	verifie(rendu(P_CLAVIER, "tel-clavier-urgence.png"), "clavier d'urgence rendu");
	verifie(telephone_composer("112") && tel.a.urgence, "112 part, carte verrouillée");
	lire_tube(ligne, sizeof(ligne));
	verifie(!strcmp(ligne, "call 112\n"), "« call 112 »");
	raz();
	ecrire_etat("modem=arrete\nsim=ready\ncall=idle\n");
	verifie(!telephone_composer("0639980101") && tel.note, "modem arrêté : le clavier le dit");

	/* appel entrant, numéro sous l'autre forme */
	raz();
	ecrire_etat("modem=en ligne\nsim=ready\noperator=Opérateur\ncall=incoming\ncall_number=+33639980101\n");
	appel_suivre();
	verifie(!strcmp(tel.a.etat, "incoming") && tel.a.fiche.id, "appel entrant : la fiche en 06 trouvée pour +33");
	verifie(rendu(P_APPEL, "tel-entrant.png"), "appel entrant rendu (B4)");
	telephone_activer(ACT_REPONDRE, 0);
	lire_tube(ligne, sizeof(ligne));
	verifie(!strcmp(ligne, "answer\n") && !strcmp(tel.a.etat, "active"), "répondre : « answer », à l'écran tout de suite");
	appel_suivre();	/* l'état dit encore incoming : la grâce de la réponse */
	verifie(!strcmp(tel.a.etat, "active"), "la réponse pas encore suivie ne resonne pas");
	ecrire_etat("modem=en ligne\nsim=ready\ncall=idle\ncall_result=busy\n");
	appel_suivre();
	verifie(tel.a.fini && !strcmp(tel.a.resultat, "busy"), "fin d'appel lue (busy)");
	verifie(!strcmp(ZT_(appel_fin_phrase("busy")), "occupé"), "busy : « occupé »");
	verifie(rendu(P_APPEL, "tel-fin-occupe.png"), "fin « occupé » rendue");

	/* les quatre mots de call_result du shell 15 : une phrase chacun (et un mot inconnu : une fin ordinaire) */
	static const struct { const char *mot, *phrase; } fins[] = {
		{ "noanswer", "pas de réponse" }, { "unassigned", "numéro non attribué" },
		{ "rejected", "appel refusé" }, { "drop", "appel coupé" },
		{ "ended", "appel terminé" }, { "inventé", "appel terminé" },
	};
	for (size_t i = 0; i < sizeof(fins) / sizeof(fins[0]); i++) {
		char t[120];
		snprintf(t, sizeof(t), "%s : « %s »", fins[i].mot, fins[i].phrase);
		verifie(!strcmp(ZT_(appel_fin_phrase(fins[i].mot)), fins[i].phrase), t);
	}
	raz();
	ecrire_etat("modem=en ligne\nsim=ready\ncall=idle\n");
	telephone_composer("0639980555");
	ecrire_etat("modem=en ligne\nsim=ready\ncall=dialing\ncall_number=0639980555\n");
	appel_suivre();
	ecrire_etat("modem=en ligne\nsim=ready\ncall=idle\ncall_result=unassigned\n");
	appel_suivre();
	verifie(tel.a.fini && !strcmp(tel.a.resultat, "unassigned"), "appel composé, numéro non attribué : lu");
	verifie(rendu(P_APPEL, "tel-fin-non-attribue.png"), "fin « numéro non attribué » rendue");

	/* revue de l'appel d'urgence (suite 3) : une urgence pendant « appel terminé »
	 * et pendant un appel en cours part quand même (zmodemd lâche l'autre) */
	verifie(tel.a.fini, "« appel terminé » à l'écran");
	verifie(!telephone_composer("0639980556"), "pendant « appel terminé » : un numéro ordinaire attend");
	lire_tube(ligne, sizeof(ligne));
	verifie(telephone_composer("112") && tel.a.urgence && !tel.a.fini, "pendant « appel terminé » : 112 part");
	lire_tube(ligne, sizeof(ligne));
	verifie(!strcmp(ligne, "call 112\n"), "« call 112 » sur le tube");
	raz();
	ecrire_etat("modem=en ligne\nsim=ready\ncall=active\ncall_number=0639980101\n");
	appel_suivre();
	verifie(appel_en_cours() && !tel.a.urgence, "un appel ordinaire en cours");
	verifie(!telephone_composer("0639980557"), "pendant un appel : un autre numéro ne part pas");
	verifie(telephone_composer("17") && tel.a.urgence && !strcmp(tel.a.numero, "17"), "pendant un appel : 17 part");
	lire_tube(ligne, sizeof(ligne));
	verifie(!strcmp(ligne, "call 17\n"), "« call 17 » sur le tube");

	/* zmodemd redémarre le modem pour l'urgence et publie call=idle (défaut au
	 * shell 15) : l'écran d'urgence reste, l'appel n'est pas « terminé » */
	raz();
	ecrire_etat("modem=en ligne\nsim=ready\ncall=idle\n");
	verifie(telephone_composer("112"), "112 composé");
	ecrire_etat("modem=en ligne\nsim=ready\ncall=dialing\ncall_number=112\ncall_path=modem-urgence\n");
	appel_suivre();
	ecrire_etat("modem=demarrage\nsim=inconnu\ncall=idle\n");
	appel_suivre();
	verifie(!tel.a.fini && appel_en_cours(), "modem en redémarrage, call=idle : l'urgence n'est pas finie");
	ecrire_etat("modem=en ligne\nsim=ready\ncall=dialing\ncall_number=112\ncall_path=modem-urgence\n");
	appel_suivre();
	verifie(appel_en_cours() && !tel.a.fini, "l'appel d'urgence repart à l'écran");

	/* --urgence : l'appel fini, le clavier se ferme ; rien de la personne ne se montre */
	raz();
	tel.urgence_seule = true;
	tel.quitte = false;
	ecrire_etat("modem=en ligne\nsim=pin\ncall=idle\n");
	verifie(telephone_composer("112"), "--urgence : 112 part, carte verrouillée");
	ecrire_etat("modem=en ligne\nsim=pin\ncall=active\ncall_number=112\n");
	appel_suivre();
	ecrire_etat("modem=en ligne\nsim=pin\ncall=idle\ncall_result=ended\n");
	appel_suivre();
	verifie(tel.a.fini && !tel.quitte, "« appel terminé » d'abord");
	tel.a.fini_ms -= 5000;
	appel_suivre();
	verifie(tel.quitte, "--urgence : l'appel fini, le clavier d'urgence se ferme (le verrouillage revient)");
	raz();
	tel.urgence_seule = true;
	tel.chiffres[0] = 0;
	telephone_activer(ACT_TOUCHE, '0');
	telephone_activer(ACT_TOUCHE, '6');
	verifie(rendu(P_CLAVIER, "tel-urgence-clavier.png") && rendu(P_JOURNAL, "tel-urgence-journal.png"),
		"--urgence : clavier rendu ; le journal demandé donne le clavier");
	tel.urgence_seule = false;

	/* répondre par SMS, sans puis avec jeton */
	raz();
	ecrire_etat("modem=en ligne\nsim=ready\ncall=incoming\ncall_number=0639980777\n");
	appel_suivre();
	verifie(rendu(P_REPONSES, "tel-reponses.png"), "réponses toutes faites rendues");
	telephone_activer(ACT_PAR_SMS, 0);
	telephone_activer(ACT_REPONSE, 2);
	lire_tube(ligne, sizeof(ligne));
	verifie(!strncmp(ligne, "smse 0639980777 J'arrive.\nhangup\n", 34), "réponse sans jeton : « smse », puis « hangup »");
	verifie(zct_message_compter(tel.t) == 1, "le message est dans la base");
	raz();
	ecrire_etat("modem=en ligne\nsim=ready\nsms_jeton=1\ncall=incoming\ncall_number=0639980777\n");
	appel_suivre();
	telephone_activer(ACT_REPONSE, 1);
	lire_tube(ligne, sizeof(ligne));
	verifie(!strncmp(ligne, "smsj j", 6) && strstr(ligne, " 0639980777 Je suis en réunion.\n"), "avec sms_jeton=1 : « smsj JETON »");
	/* numéro masqué : la ligne SMS reste visible et ne fait rien */
	raz();
	ecrire_etat("modem=en ligne\nsim=ready\ncall=incoming\ncall_number=\n");
	appel_suivre();
	verifie(rendu(P_APPEL, "tel-entrant-masque.png"), "appel masqué rendu");
	/* un nom long : trois lignes au plus, les boutons en place */
	zct_contact_init(&c);
	snprintf(c.prenom, sizeof(c.prenom), "Marie-Laure Bénédicte Anne-Sophie");
	snprintf(c.nom, sizeof(c.nom), "de La Tour du Pin Chambly de La Charce");
	zct_contact_ajouter_numero(&c, "travail", "0639980888");
	zct_contact_enregistrer(tel.t, &c);
	zct_contact_liberer(&c);
	raz();
	ecrire_etat("modem=en ligne\nsim=ready\ncall=incoming\ncall_number=0639980888\n");
	appel_suivre();
	verifie(rendu(P_APPEL, "tel-entrant-long.png"), "appel entrant, nom sur trois lignes, rendu");

	/* le journal (zmodemd dépose, la base range) et l'appel rapide */
	raz();
	ecrire_etat("modem=en ligne\nsim=ready\ncall=idle\n");
	verifie(rendu(P_RAPIDE, "tel-rapide.png") && tel.n_rapides == 1 && !strcmp(tel.rapides[0].affichage, "Camille Martin"),
		"appel rapide relié à la fiche");
	zmc.page = P_CLAVIER;
	verifie(telephone_tenir(ACT_TOUCHE, '2'), "touche 2 tenue");
	lire_tube(ligne, sizeof(ligne));
	verifie(!strcmp(ligne, "call 06 39 98 01 01\n") || !strcmp(ligne, "call 0639980101\n"), "touche 2 tenue : son appel rapide part");
	raz();
	zmc.page = P_CLAVIER;
	telephone_tenir(ACT_TOUCHE, '7');
	verifie(tel.note != NULL, "touche 7 sans appel rapide : le clavier le dit");
	raz();
	telephone_activer(ACT_TOUCHE, '0');
	telephone_activer(ACT_TOUCHE, '6');
	verifie(tel.n_suggestions >= 1, "suggestions dès deux chiffres");
	verifie(rendu(P_CLAVIER, "tel-clavier.png"), "clavier rendu");
	verifie(rendu(P_JOURNAL, "tel-journal.png"), "journal rendu");
	snprintf(tel.numero, sizeof(tel.numero), "0639980101");
	verifie(rendu(P_NUMERO, "tel-numero.png"), "fiche d'un numéro rendue");

	/* toutes les pages, à 600 points (tablette) ; quelques appels au journal pour le voir en deux volets */
	sqlite3_exec(zct_sqlite(tel.t),
		"INSERT INTO appel(sens, debut, duree, numero, cle) VALUES"
		" ('entrant', strftime('%s','now') - 600, 83, '0639980101', '33639980101'),"
		" ('manque', strftime('%s','now') - 3600, 0, '0639980888', '33639980888'),"
		" ('sortant', strftime('%s','now') - 90000, 12, '0639980555', '33639980555')", NULL, NULL, NULL);
	telephone_recharger();
	tel.numero[0] = 0;
	setenv("ZMC_RENDER_WIDTH", "600", 1);
	verifie(tel.n_journal >= 3, "trois appels au journal");
	telephone_activer(ACT_OUVRIR, 1);
	verifie(!strcmp(tel.numero, tel.journal[1].numero), "en deux volets, toucher un appel l'ouvre à droite");
	verifie(rendu(P_JOURNAL, "tel-journal-600.png") && rendu(P_RAPIDE, "tel-rapide-600.png") &&
		rendu(P_CLAVIER, "tel-clavier-600.png") && rendu(P_NUMERO, "tel-numero-600.png") &&
		rendu(P_REPONSES, "tel-reponses-600.png"), "journal, appel rapide, clavier, numéro, réponses à 600 points");
	raz();
	ecrire_etat("modem=en ligne\nsim=ready\noperator=Opérateur\ncall=incoming\ncall_number=0639980101\n");
	appel_suivre();
	verifie(rendu(P_APPEL, "tel-entrant-600.png"), "appel entrant à 600 points");
	telephone_activer(ACT_REPONDRE, 0);
	tel.a.decroche = time(NULL) - 42;
	verifie(rendu(P_APPEL, "tel-en-cours-600.png"), "appel en cours à 600 points");
	unsetenv("ZMC_RENDER_WIDTH");

	printf("%s test-telephone (%d KO)\n", ko ? "ECHEC" : "REUSSI", ko);
	return ko != 0;
}

// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/messages/tests : Messages sans écran ni modem. Une base
 * d'exemple dans un dossier jetable (jamais la vraie), un faux tube de
 * zmodemd (un fichier), puis : la liste et ses initiales, un fil lu par
 * tranches sans plafond (1 500 messages), l'envoi (commande au tube, état
 * « en attente »), le tube absent (échec, brouillon gardé et relu), le
 * renvoi, les refus, les envois périmés, les brouillons, la suppression, la
 * recherche plein texte (sans accents, début de mot, mots tapés jamais lus
 * comme des opérateurs, index qui suit la base et se refait), la taille d'un
 * SMS, et les six pages rendues en PNG.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include "messages.h"
#include "exemples.h"

static int ko, ok;

static void verifie(bool vrai, const char *quoi) {
	printf("%s %s\n", vrai ? "OK" : "KO", quoi);
	if (vrai) ok++; else ko++;
}

/* Une durée ne se juge qu'au banc natif (x86-64, scripts/banc-natif.sh) :
 * dans la racine arm64 émulée par qemu (essais de l'image) tout est des
 * dizaines de fois plus lent, et ZT_EMULE le dit aussi. Là, seul le résultat
 * compte (même règle que les shells 21 et 25, suite 4). */
static bool duree_jugee(void) {
#if defined(__x86_64__)
	return !getenv("ZT_EMULE");
#else
	return false;
#endif
}

static char dossier[] = "/tmp/test-messages.XXXXXX";
static char tube[600], index_chemin[600], log_sms[600];

static int fil_de_nom(const char *nom) {
	for (int i = 0; i < msg.n_fils; i++) {
		if (!strcmp(msg.fils[i].nom, nom)) return i;
	}
	return -1;
}

static char *lire(const char *chemin) {
	return zc_lire_fichier(chemin, 1 << 20, NULL);
}

static int compter_trouves(const char *tape) {
	return msg_recherche(tape, 0, 0, NULL, NULL);
}

static struct msg_trouve tous[3];
static int n_tous;

static bool garder(const struct msg_trouve *t, void *a) {
	(void)a;
	if (n_tous < 3) tous[n_tous++] = *t;
	return n_tous < 3;
}

static bool rendu_l(int page, const char *nom, int largeur_px) {
	char chemin[1024];
	const char *sortie = getenv("ZC_TEST_SORTIE");
	snprintf(chemin, sizeof(chemin), "%s/%s", sortie ? sortie : ".", nom);
	remove(chemin);
	if (zmc_render_png(&messages_appli, page, 664, chemin) != 0) return false;
	cairo_surface_t *s = cairo_image_surface_create_from_png(chemin);
	bool bon = cairo_surface_status(s) == CAIRO_STATUS_SUCCESS && cairo_image_surface_get_width(s) == largeur_px;
	cairo_surface_destroy(s);
	return bon;
}

static bool rendu(int page, const char *nom) { return rendu_l(page, nom, 1440); }

int main(void) {
	if (!mkdtemp(dossier)) return 1;
	verifie(exemples_creer(dossier, true), "base d'exemple créée (dépôt, envois, verdicts, brouillon)");
	snprintf(tube, sizeof(tube), "%s/tube", dossier);
	snprintf(index_chemin, sizeof(index_chemin), "%s/recherche.db", dossier);
	snprintf(log_sms, sizeof(log_sms), "%s/depot/sms/log", dossier);
	verifie(getenv("ZT_CELL_CTL") && !strcmp(getenv("ZT_CELL_CTL"), tube), "le faux tube est posé (jamais le vrai)");
	char tampons[4][512];
	struct zct_options o;
	exemples_options(&o, dossier, tampons);
	verifie(messages_init(&o, index_chemin), "messages_init : base et index ouverts");
	verifie(!msg.lecture_seule, "base en écriture");

	/* ---- la liste ---- */
	verifie(msg.n_fils == 6, "six conversations");
	verifie(msg.n_fils && !strcmp(msg.fils[0].nom, "Antoine Girard"), "la plus récente en haut (nom de la fiche)");
	int lea = fil_de_nom("Léa Moreau"), forfait = fil_de_nom("Forfait"), inconnu = fil_de_nom("0639985566");
	verifie(lea >= 0 && forfait >= 0 && inconnu >= 0, "fiche, expéditeur en lettres et numéro inconnu listés");
	verifie(lea >= 0 && !strcmp(msg.fils[lea].lettres, "LM"), "initiales de la fiche : LM");
	verifie(forfait >= 0 && !strcmp(msg.fils[forfait].lettres, "F") && msg.fils[forfait].lettres_seules,
		"expéditeur en lettres : une initiale, pas de réponse");
	verifie(inconnu >= 0 && !msg.fils[inconnu].lettres[0] && msg.fils[inconnu].brouillon &&
		!strcmp(msg.fils[inconnu].apercu, "Je te rappelle ce soir"), "numéro inconnu : « # », le brouillon en aperçu");
	verifie(msg.fils[0].non_lus == 1 && lea >= 0 && msg.fils[lea].non_lus == 0, "non lus comptés (Antoine 1, Léa 0)");
	verifie(lea >= 0 && inconnu >= 0 && msg.fils[lea].graine != msg.fils[inconnu].graine && msg.fils[lea].graine != msg.fils[0].graine,
		"couleur stable et propre à chaque personne");

	/* ---- un fil ---- */
	int64_t id_lea = lea >= 0 ? msg.fils[lea].id : 0;
	verifie(msg_fil_ouvrir(id_lea, true) && msg.n_bulles == 6 && msg.debut_atteint, "le fil de Léa : 6 messages, tout lu");
	verifie(msg.n_bulles == 6 && msg.bulles[0].recu && !strcmp(msg.bulles[5].etat, "attente") &&
		!strcmp(msg.bulles[4].etat, "echec") && !strcmp(msg.bulles[1].etat, "envoye") && !msg.bulles[1].recu,
		"ordre et états : reçu, envoyé, échec, en attente");
	verifie(msg.n_bulles == 6 && !strcmp(msg.bulles[0].texte, "Tu passes au bureau aujourd'hui ?"),
		"le texte reçu tel quel (jamais traduit)");

	/* ---- envoyer ---- */
	if (truncate(tube, 0) != 0) verifie(false, "faux tube vidé");
	int64_t fil = 0;
	verifie(msg_envoyer(exemples_lea(), "Ça marche, à tout de suite", &fil) == MSG_ENVOYE && fil == id_lea,
		"envoi : remis au tube, dans le fil de Léa");
	char *c = lire(tube);
	verifie(c && strstr(c, "0639981201") && strstr(c, "Ça marche, à tout de suite") &&
		(!strncmp(c, "smsj j", 6) || !strncmp(c, "smse ", 5)), "commande au tube : smsj (jeton) ou smse, numéro et texte");
	free(c);
	msg_fil_relire();
	verifie(msg.n_bulles == 7 && !strcmp(msg.bulles[6].etat, "attente"), "le message est « en attente » dans le fil");
	verifie(msg_envoyer("Forfait", "Merci", NULL) == MSG_SANS_REPONSE, "refus : expéditeur en lettres");
	verifie(msg_envoyer("12", "Bonjour", NULL) == MSG_ADRESSE, "refus : pas un numéro");
	verifie(msg_envoyer(exemples_lea(), "", NULL) == MSG_VIDE, "refus : rien à envoyer");
	char long_texte[MSG_TEXTE_MAX + 10];
	memset(long_texte, 'a', sizeof(long_texte) - 1);
	long_texte[sizeof(long_texte) - 1] = 0;
	verifie(msg_envoyer(exemples_lea(), long_texte, NULL) == MSG_TROP_LONG, "refus : plus de 1 800 octets");

	/* ---- le tube ne répond pas ---- */
	setenv("ZT_CELL_CTL", "/nonexistent-ztos/tube", 1);
	verifie(msg_envoyer(exemples_lea(), "Le modem dort", &fil) == MSG_MODEM, "tube absent : échec dit tout de suite");
	char relu[MSG_TEXTE_MAX + 8];
	verifie(msg_brouillon_lire(id_lea, relu, sizeof(relu)) && !strcmp(relu, "Le modem dort"),
		"tube absent : le texte gardé en brouillon, relu");
	msg_fil_relire();
	verifie(msg.n_bulles == 8 && !strcmp(msg.bulles[7].etat, "echec"), "tube absent : message en échec dans le fil");
	setenv("ZT_CELL_CTL", tube, 1);
	/* 0.6, fusion du shell 1 (2026-12-14) : zct_message_renvoyer est livrée par le shell 21 ;
	 * le renvoi passe par elle, le même message repasse « en attente » (plus de second message). */
	verifie(msg_renvoi_sans_double(), "zct_message_renvoyer présente : renvoi du même message");
	verifie(msg_renvoyer(msg.bulles[7].id) == MSG_ENVOYE, "renvoi d'un message en échec");
	verifie(msg_brouillon_lire(id_lea, relu, sizeof(relu)) && !strcmp(relu, "Le modem dort"),
		"le renvoi ne touche pas au brouillon de la personne");
	msg_fil_relire();
	verifie(msg.n_bulles == 8 && !strcmp(msg.bulles[7].etat, "attente"), "renvoi : le même message repasse « en attente », pas de second");
	verifie(msg_brouillon(id_lea, "") && msg_brouillon_lire(id_lea, relu, sizeof(relu)) && !relu[0], "brouillon effacé");

	/* ---- envois périmés ---- */
	{
		struct zct_options vieux = o;
		vieux.maintenant = (long)time(NULL) - 2000;
		zct *t = NULL;
		char jeton[24];
		int64_t mid;
		bool fait = zct_ouvrir(&t, &vieux) == ZCT_OK &&
			zct_message_preparer(t, "0639981277", "Parti il y a longtemps", jeton, &mid) == ZCT_OK;
		if (t) zct_fermer(t);
		verifie(fait && msg_perimer(), "un envoi sans verdict depuis 900 s passe en échec");
	}

	/* ---- un long fil, sans plafond ---- */
	{
		FILE *f = fopen(log_sms, "a");
		long t0 = (long)time(NULL) - 900000;
		for (int i = 0; f && i < 1500; i++) fprintf(f, "in\t%ld\t0639984455\tMessage numéro %d du long fil\n", t0 + i, i);
		if (f) fclose(f);
		struct zct_rangement r = { 0 };
		verifie(zct_ranger(msg.t, &r) == ZCT_OK && r.recus == 1500, "1 500 messages rangés depuis le dépôt");
		msg_fils_charger();
		int64_t long_fil = msg_fil_de("0639984455", false);
		verifie(msg_fil_ouvrir(long_fil, false) && msg.n_bulles == MSG_TRANCHE && !msg.debut_atteint,
			"un long fil s'ouvre sur sa dernière tranche (40)");
		verifie(msg.n_bulles && !strcmp(msg.bulles[msg.n_bulles - 1].texte, "Message numéro 1499 du long fil"),
			"le plus récent en bas");
		int tours = 0;
		while (msg_fil_plus() > 0 && tours < 100) tours++;
		verifie(msg.n_bulles == 1500 && msg.debut_atteint && !strcmp(msg.bulles[0].texte, "Message numéro 0 du long fil"),
			"« messages précédents » va jusqu'au premier : plus de plafond à 500");
		msg_fil_fermer();
		/* ouvrir le fil sur un message trouvé (lot 10) : rang compté par tranches */
		msg_recherche_suivre();
		n_tous = 0;
		int64_t m700 = 0;
		msg_recherche("numéro 700", 0, 3, garder, NULL);
		for (int i = 0; i < n_tous; i++) {
			if (strstr(tous[i].extrait, "700")) m700 = tous[i].message;
		}
		verifie(m700 && msg_message_rang(long_fil, m700) == 799, "rang d'un message : 799 plus récents que le n° 700");
		verifie(msg_fil_ouvrir_sur(long_fil, m700, false) && msg.cible == m700 && msg.n_bulles == 802 &&
			!strcmp(msg.bulles[2].texte, "Message numéro 700 du long fil"),
			"fil ouvert sur le message trouvé : chargé jusqu'à lui, deux avant lui pour le contexte");
		verifie(msg_message_rang(long_fil, 999999) == -1, "message absent du fil : rang -1 (le fil s'ouvre sur sa fin)");
		msg_fil_fermer();
		verifie(!msg.cible, "fermer le fil oublie la cible");
	}

	/* ---- recherche plein texte ---- */
	char q[200];
	msg_recherche_requete(q, sizeof(q), "  pa\"in  NEAR(x ");
	verifie(!strcmp(q, "\"pa\"\"in\"* \"NEAR(x\"*"), "mots tapés : guillemets doublés, jamais des opérateurs");
	msg_recherche_requete(q, sizeof(q), "   ");
	verifie(!q[0], "rien de tapé : rien à chercher");
	verifie(msg_recherche_suivre() >= 0 && msg_recherche_compter() == zct_message_compter(msg.t),
		"l'index compte autant de messages que la base");
	verifie(compter_trouves("baguette") == 1, "un mot entier trouvé");
	verifie(compter_trouves("BAGUE") == 1, "début de mot, sans casse");
	verifie(compter_trouves("creme") == 1 && compter_trouves("pates") == 1, "sans accents : creme trouve crèmerie, pates trouve pâtés");
	verifie(compter_trouves("baguette reste") == 1 && compter_trouves("baguette gare") == 0, "tous les mots doivent y être");
	verifie(compter_trouves("NEAR(") >= 0 && compter_trouves("\"") == 0 && compter_trouves("*") >= 0,
		"opérateurs tapés : pas d'erreur");
	verifie(compter_trouves("long fil") == 1500, "les 1 500 messages du long fil sont dans l'index");
	/* le plus récent d'abord, avec les mots marqués */
	n_tous = 0;
	msg_recherche("long fil", 0, 3, garder, NULL);
	int n = n_tous;
	verifie(n == 3 && tous[0].quand >= tous[1].quand && strstr(tous[0].extrait, "\x01long\x02"),
		"résultats du plus récent au plus ancien, mots trouvés marqués");

	/* ---- supprimer ---- */
	verifie(msg_supprimer(id_lea) && compter_trouves("baguette") == 0, "fil supprimé : retiré de l'index tout de suite");
	msg_fils_charger();
	verifie(fil_de_nom("Léa Moreau") < 0, "fil supprimé : hors de la liste");
	{
		/* supprimé par une autre connexion : l'index se refait */
		zct *t = NULL;
		int64_t f2 = 0;
		bool fait = zct_ouvrir(&t, &o) == ZCT_OK && zct_fil_de(t, "Banque1", false, &f2) == ZCT_OK &&
			zct_fil_supprimer(t, f2) == ZCT_OK;
		if (t) zct_fermer(t);
		verifie(fait && msg_recherche_suivre() >= 0 && compter_trouves("releve") == 0 &&
			msg_recherche_compter() == zct_message_compter(msg.t), "fil supprimé ailleurs : l'index suit");
	}

	/* ---- taille d'un SMS ---- */
	int u, s, p;
	msg_taille_sms("abc", &u, &s, &p);
	verifie(u == 3 && s == 160 && p == 1, "SMS : 3/160");
	char cent61[162];
	memset(cent61, 'a', 161);
	cent61[161] = 0;
	msg_taille_sms(cent61, &u, &s, &p);
	verifie(p == 2 && s == 153 && u == 8, "SMS : 161 caractères, deux parties (8/153)");
	msg_taille_sms("é à ü", &u, &s, &p);
	verifie(s == 160 && u == 5, "SMS : accents de l'alphabet GSM, sept bits");
	msg_taille_sms("œuf", &u, &s, &p);
	verifie(s == 70 && u == 3, "SMS : « œ » hors de l'alphabet GSM, UTF-16");
	msg_taille_sms("5 €", &u, &s, &p);
	verifie(s == 160 && u == 4, "SMS : l'euro compte deux septets");

	/* ---- ce que zmodemd dépose à la place d'un texte (suite 1, 2) ---- */
	{
		long o = -1;
		char ph[300];
		verifie(msg_special("(message de 140 octets, pas du texte)", &o) == MSG_DONNEES && o == 140,
			"lisible : SMS de données (MMS) reconnu, taille lue");
		verifie(msg_special("(message de 134 octets, pas du texte)(message de 98 octets, pas du texte)", &o) == MSG_DONNEES
			&& o == 232, "lisible : données en deux parties, tailles additionnées");
		verifie(msg_special("(SMS illisible, garde pour l examen)", NULL) == MSG_ILLISIBLE, "lisible : PDU illisible reconnu");
		verifie(msg_special("Bonjour [\xe2\x80\xa6] à demain", NULL) == MSG_INCOMPLET, "lisible : parties manquantes reconnues");
		verifie(msg_special("(message de 140 octets, pas du texte) ou presque", NULL) == MSG_TEXTE,
			"lisible : un texte qui commence pareil reste un texte");
		verifie(msg_special("(message de beaucoup octets, pas du texte)", NULL) == MSG_TEXTE
			&& msg_special("(SMS illisible, garde pour l examen) !", NULL) == MSG_TEXTE
			&& msg_special("", NULL) == MSG_TEXTE && msg_special(NULL, NULL) == MSG_TEXTE,
			"lisible : les ressemblances restent des textes");
		verifie(msg_special_phrase(MSG_DONNEES, 140, ph, sizeof(ph)) && strstr(ph, "140")
			&& strstr(ph, "MMS"), "lisible : la phrase dit la taille et MMS");
		verifie(!msg_special_phrase(MSG_TEXTE, 0, ph, sizeof(ph)) && !msg_special_phrase(MSG_INCOMPLET, 0, ph, sizeof(ph)),
			"lisible : un texte se montre tel quel");

		/* les lignes exactes de zmodemd, par le dépôt : fils dessinés, jamais cassés */
		FILE *f = fopen(log_sms, "a");
		long q = (long)time(NULL) - 200;
		if (f) {
			fprintf(f, "in\t%ld\t0639981888\t(message de 134 octets, pas du texte)(message de 98 octets, pas du texte)\n", q);
			fprintf(f, "in\t%ld\t0639981888\tBonjour, voici l'adresse : 12 rue [\xe2\x80\xa6] à demain\n", q + 1);
			fprintf(f, "in\t%ld\t?\t(SMS illisible, garde pour l examen)\n", q + 2);
			fclose(f);
		}
		struct zct_rangement r = { 0 };
		zct_ranger(msg.t, &r);
		msg_fils_charger();
		verifie(rendu(P_FILS, "messages-illisibles-liste.png"), "lisible : liste dessinée avec un MMS et un illisible");
		int64_t fm = msg_fil_de("0639981888", false);
		messages_ouvrir_pour_rendu(fm);
		verifie(fm && msg.n_bulles == 2 && rendu(P_FIL, "messages-illisibles-mms.png"),
			"lisible : fil d'un MMS et d'un SMS incomplet dessiné");
		zct_fil_marquer_lu(msg.t, fm);
		msg_fil_fermer();
		int64_t fi = 0;
		for (int i = 0; i < msg.n_fils; i++)
			if (msg_special(msg.fils[i].apercu, NULL) == MSG_ILLISIBLE) fi = msg.fils[i].id;
		verifie(fi != 0, "lisible : le SMS illisible a sa conversation");
		for (int i = 0; i < msg.n_fils; i++)
			if (msg.fils[i].id == fi) verifie(strcmp(msg.fils[i].nom, "?") != 0, "lisible : l'expéditeur « ? » est dit inconnu");
		messages_ouvrir_pour_rendu(fi);
		verifie(fi && msg.n_bulles == 1 && rendu(P_FIL, "messages-illisibles-pdu.png"), "lisible : fil du SMS illisible dessiné");
		if (fi) zct_fil_marquer_lu(msg.t, fi);
		msg_fil_fermer();
		msg_fils_charger();
	}

	/* ---- un SMS concaténé de 255 parties sans espace (revue du shell 15, M1) ---- */
	{
		FILE *f = fopen(log_sms, "a");
		char *geant = malloc(39016);
		memset(geant, 'w', 39015);
		geant[39015] = 0;
		if (f && geant) { fprintf(f, "in\t%ld\t0639981999\t%s\n", (long)time(NULL) - 100, geant); fclose(f); }
		free(geant);
		struct zct_rangement r = { 0 };
		zct_ranger(msg.t, &r);
		msg_fils_charger();
		int64_t fg = msg_fil_de("0639981999", false);
		messages_ouvrir_pour_rendu(fg);
		struct timespec t0, t1;
		clock_gettime(CLOCK_MONOTONIC, &t0);
		bool dessine = rendu(P_FIL, "messages-geant.png");
		clock_gettime(CLOCK_MONOTONIC, &t1);
		double s = (double)(t1.tv_sec - t0.tv_sec) + (t1.tv_nsec - t0.tv_nsec) / 1e9;
		printf("   (fil d'un SMS de 39 015 octets dessiné en %.2f s)\n", s);
		if (duree_jugee())
			verifie(dessine && s < 1.0, "SMS de 39 015 octets sans espace : le fil se dessine en moins d'une seconde (7,2 s avant)");
		else
			verifie(dessine, "SMS de 39 015 octets sans espace : le fil se dessine (durée non jugée : émulation)");
		verifie(msg.n_bulles == 1 && strlen(msg.bulles[0].texte) == 39015, "le texte entier reste dans la bulle (seul l'affichage est raccourci)");
		messages_deplier(msg.bulles[0].id);
		verifie(rendu(P_FIL, "messages-geant-deplie.png"), "déplié d'un toucher : dessiné en entier");
		messages_deplier(0);
		zct_fil_marquer_lu(msg.t, fg);
		msg_fil_fermer();
	}

	/* ---- la tuile vivante (lot 11) ---- */
	{
		char run[sizeof(dossier) + 8], chemin[700], contenu[600];
		snprintf(run, sizeof(run), "%s/run", dossier);
		zc_creer_dossier(run);
		setenv("XDG_RUNTIME_DIR", run, 1);
		/* le long fil (1 500 reçus) a été ouvert sans être lu : lu maintenant */
		zct_fil_marquer_lu(msg.t, msg_fil_de("0639984455", false));
		msg_fils_charger();
		verifie(msg_tuile_chemin(chemin, sizeof(chemin)) && strstr(chemin, "/run/ztos-live/ztmessages"),
			"tuile : $XDG_RUNTIME_DIR/ztos-live/ztmessages (contrat des signaux de tuile)");
		msg_tuile_contenu(contenu, sizeof(contenu));
		verifie(!strncmp(contenu, "count=1\ntitle=", 14) && strstr(contenu, "line=Antoine Girard\n") &&
			strstr(contenu, "line=On se retrouve devant la gare ?\n"), "tuile : 1 non lu, dernier expéditeur et début de son message");
		verifie(msg_tuile_ecrire() == 1, "tuile : écrite");
		char *lu = zc_lire_fichier(chemin, 4096, NULL);
		verifie(lu && !strcmp(lu, contenu), "tuile : le fichier dit ce qui est calculé");
		free(lu);
		verifie(msg_tuile_ecrire() == 0, "tuile : rien de changé, rien de réécrit (pas de dessin pour rien)");
		/* un « | » ou une fin de ligne dans le texte des gens : une espace */
		FILE *f = fopen(log_sms, "a");
		if (f) { fprintf(f, "in\t%ld\t0639981277\tAvec | une barre\\net une ligne\n", (long)time(NULL) + 5); fclose(f); }
		struct zct_rangement r = { 0 };
		zct_ranger(msg.t, &r);
		msg_fils_charger();
		msg_tuile_contenu(contenu, sizeof(contenu));
		verifie(!strncmp(contenu, "count=2\n", 8) && strstr(contenu, "line=Avec   une barre et une ligne\n") &&
			!strchr(strstr(contenu, "line=Avec"), '|'), "tuile : 2 non lus ; « | » et fin de ligne retirés du texte");
		verifie(msg_tuile_ecrire() == 1, "tuile : réécrite quand elle change");
		int64_t a = msg_fil_de("0639981277", false);
		zct_fil_marquer_lu(msg.t, a);
		msg_fils_charger();
		msg_tuile_contenu(contenu, sizeof(contenu));
		verifie(!contenu[0] && msg_tuile_ecrire() == 1 && access(chemin, F_OK) != 0,
			"tuile : plus rien de non lu, le signal est retiré");
		verifie(msg_tuile_ecrire() == 0, "tuile : déjà retirée, rien à faire");
		unlink(chemin);
		snprintf(chemin, sizeof(chemin), "%s/ztos-live", run);
		rmdir(chemin);
		rmdir(run);
		unsetenv("XDG_RUNTIME_DIR");
	}

	/* ---- les pages ---- */
	msg_fils_charger();
	verifie(rendu(P_FILS, "messages-fils.png"), "page des conversations rendue");
	int64_t f_antoine = msg_fil_de("0639981277", false);
	messages_ouvrir_pour_rendu(f_antoine);
	verifie(rendu(P_FIL, "messages-fil.png"), "page d'une conversation rendue");
	messages_rendu_texte(P_FIL, "Un brouillon dans la case", true);
	verifie(rendu(P_FIL, "messages-fil-case.png"), "page d'une conversation, case remplie");
	messages_rendu_texte(P_NOUVEAU, "Girard", true);
	verifie(rendu(P_NOUVEAU, "messages-nouveau.png"), "page « nouveau » avec une proposition");
	messages_rendu_texte(P_RECHERCHE, "gare", false);
	verifie(rendu(P_RECHERCHE, "messages-recherche.png"), "page de recherche rendue");
	setenv("ZMC_RENDER_WIDTH", "600", 1);
	verifie(rendu_l(P_FILS, "messages-fils-600.png", 2400), "conversations à 600 points (tablette) : dessinées");
	verifie(rendu_l(P_RECHERCHE, "messages-recherche-600.png", 2400), "recherche à 600 points : dessinée");
	messages_rendu_texte(P_NOUVEAU, "Girard", true);
	verifie(rendu_l(P_NOUVEAU, "messages-nouveau-600.png", 2400), "nouveau à 600 points : dessiné");
	messages_ouvrir_pour_rendu(f_antoine);
	verifie(rendu_l(P_FIL, "messages-fil-600.png", 2400), "conversation à 600 points : dessinée");
	/* tablette (lot 12) : liste et fil côte à côte, un toucher sur la liste ouvre le fil sans changer de page */
	verifie(messages_deux_colonnes(), "600 points : deux colonnes");
	msg_fil_fermer();
	verifie(rendu_l(P_FILS, "messages-deux-sans-fil-600.png", 2400), "tablette, aucun fil ouvert : dessinée");
	zmc.page = P_FILS;
	zmc_test_touch(0, 1, 60, ZMC_HEADER_H + 30, 1000);
	zmc_test_touch(2, 1, 0, 0, 1060);
	verifie(msg.fil == msg.fils[0].id && zmc.page == P_FILS, "tablette : toucher la première conversation l'ouvre à droite, la page reste");
	verifie(rendu_l(P_FILS, "messages-deux-600.png", 2400), "tablette, fil ouvert à droite : dessinée");
	setenv("ZMC_RENDER_WIDTH", "900", 1);
	verifie(rendu_l(P_FIL, "messages-deux-900.png", 3600), "900 points : la page d'un fil montre aussi les deux colonnes");
	setenv("ZMC_RENDER_WIDTH", "360", 1);
	verifie(!messages_deux_colonnes() || zmc.width != 360, "360 points : une colonne");
	unsetenv("ZMC_RENDER_WIDTH");

	msg_recherche_fermer();
	msg_fermer();
	exemples_effacer(dossier);
	verifie(access(dossier, F_OK) != 0, "dossier jetable retiré");
	printf("== %d OK, %d KO\n", ok, ko);
	printf("%s test-messages (%d KO)\n", ko ? "ECHEC" : "REUSSI", ko);
	return ko != 0;
}

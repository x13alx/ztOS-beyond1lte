// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/pin/tests : l'écran du code PIN sans écran ni modem. Un état
 * du modem et un tube d'essai (ZT_CELL_STATUS, ZT_CELL_PIN) : ce qui part sur
 * le tube, ce que l'écran devient à chaque réponse de la carte, et la page
 * rendue en PNG dans chaque état.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include "pin.h"

static int ko;
static char dossier[600], etat[700], tube[700];
static int lecteur = -1;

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

static struct zct_modem lu(const char *texte)
{
	struct zct_modem m;
	ecrire_etat(texte);
	zct_modem_lire(&m, NULL);
	return m;
}

static void lire_tube(char *out, size_t n)
{
	ssize_t r = read(lecteur, out, n - 1);
	out[r > 0 ? r : 0] = 0;
}

static void taper(const char *chiffres)
{
	for (; *chiffres; chiffres++)
		pin_activer(ACT_PIN, *chiffres - '0');
}

static bool rendu(const char *nom)
{
	char chemin[1024];
	const char *sortie = getenv("ZC_TEST_SORTIE");
	snprintf(chemin, sizeof(chemin), "%s/%s", sortie ? sortie : ".", nom);
	remove(chemin);
	if (zmc_render_png(&pin_appli, PAGE_PIN, 760, chemin) != 0)
		return false;
	cairo_surface_t *s = cairo_image_surface_create_from_png(chemin);
	bool bon = cairo_surface_status(s) == CAIRO_STATUS_SUCCESS && cairo_image_surface_get_width(s) == (getenv("ZMC_RENDER_WIDTH") ? 2400 : 1440);
	cairo_surface_destroy(s);
	return bon;
}

/* Les emplacements vus sur la page rendue : le pixel au centre de chaque
 * place possible (un astérisque a toujours son centre plein). Mesures de
 * commun/zc-pin.c : côté 34, écart 10, à partir de la marge. Rend le nombre
 * d'emplacements dessinés, et dans *blancs ceux qui sont remplis. */
static int emplacements_vus(const char *nom, int *blancs)
{
	char chemin[1024];
	const char *sortie = getenv("ZC_TEST_SORTIE");
	snprintf(chemin, sizeof(chemin), "%s/%s", sortie ? sortie : ".", nom);
	remove(chemin);
	if (zmc_render_png(&pin_appli, PAGE_PIN, 760, chemin) != 0)
		return -1;
	cairo_surface_t *s = cairo_image_surface_create_from_png(chemin);
	if (cairo_surface_status(s) != CAIRO_STATUS_SUCCESS) {
		cairo_surface_destroy(s);
		return -1;
	}
	cairo_surface_flush(s);
	double e = cairo_image_surface_get_width(s) / (double)zmc.width;
	int stride = cairo_image_surface_get_stride(s), h = cairo_image_surface_get_height(s);
	const unsigned char *px = cairo_image_surface_get_data(s);
	int vus = 0;
	*blancs = 0;
	for (int i = 0; i < ZC_PIN_MAX; i++) {
		int x = (int)((ZMC_MARGIN + i * 44.0 + 17) * e), y = (int)((pin_pave.asterisques_y + 17) * e);
		if (y < 0 || y >= h || x >= cairo_image_surface_get_width(s))
			break;
		uint32_t c = *(const uint32_t *)(px + y * stride + x * 4) & 0xffffff;
		int lum = (int)(((c >> 16) & 255) + ((c >> 8) & 255) + (c & 255)) / 3;
		if (lum > 40)
			vus++;
		if (lum > 200)
			(*blancs)++;
	}
	cairo_surface_destroy(s);
	return vus;
}

/* tape des chiffres puis attend la fin du saut (200 ms) : le rendu est figé */
static void taper_et_poser(const char *chiffres)
{
	for (; *chiffres; chiffres++)
		pin_activer(ACT_PIN, *chiffres - '0');
	usleep(260000);
}

static bool code_en_memoire(void)
{
	for (int i = 0; i < (int)sizeof(pin_pave.code); i++)
		if (pin_pave.code[i] >= '0' && pin_pave.code[i] <= '9')
			return true;
	return false;
}

int main(void)
{
	char ligne[64];
	const char *home = getenv("HOME");
	snprintf(dossier, sizeof(dossier), "%s/modem", home ? home : "/tmp");
	mkdir(dossier, 0700);
	snprintf(etat, sizeof(etat), "%s/status", dossier);
	snprintf(tube, sizeof(tube), "%s/pin", dossier);
	unlink(tube);
	mkfifo(tube, 0600);
	lecteur = open(tube, O_RDONLY | O_NONBLOCK);
	setenv("ZT_CELL_STATUS", etat, 1);
	setenv("ZT_CELL_PIN", tube, 1);

	/* la carte demande son code */
	ecrire_etat("modem=en ligne\nsim=pin\noperator=Opérateur\nsim_retries=3\nsim_pin=\n");
	pin_init();
	verifie(pin_ecran.etat == PIN_SAISIE, "la carte demande : le pavé");
	verifie(!strcmp(pin_ecran.note, "Opérateur · 3 essais restants"), "« Opérateur · 3 essais restants »");
	verifie(rendu("pin-saisie.png"), "page rendue (saisie)");

	/* les emplacements (décision de x13alx, 20 h 05) : quatre gris au repos, puis
	 * un de plus par chiffre du 5e au 8e, jamais plus de huit ; lus sur la page */
	int blancs, vus = emplacements_vus("pin-vide.png", &blancs);
	verifie(vus == 4 && blancs == 0, "au repos : quatre emplacements gris");
	taper_et_poser("123");
	vus = emplacements_vus("pin-trois-places.png", &blancs);
	verifie(vus == 4 && blancs == 3, "trois chiffres : quatre emplacements, trois remplis");
	taper_et_poser("4");
	vus = emplacements_vus("pin-quatre.png", &blancs);
	verifie(vus == 4 && blancs == 4, "quatre chiffres : quatre emplacements, pas de cinquième vide");
	taper_et_poser("5");
	vus = emplacements_vus("pin-cinq.png", &blancs);
	verifie(vus == 5 && blancs == 5, "le cinquième chiffre ajoute un emplacement");
	taper_et_poser("678");
	vus = emplacements_vus("pin-huit.png", &blancs);
	verifie(vus == 8 && blancs == 8, "huit chiffres : huit emplacements");
	taper_et_poser("9");
	vus = emplacements_vus("pin-neuf.png", &blancs);
	verifie(vus == 8 && pin_pave.n == 8, "un neuvième chiffre : rien, jamais plus de huit");
	pin_activer(ACT_PIN, ZC_PIN_EFFACER);
	pin_activer(ACT_PIN, ZC_PIN_EFFACER);
	usleep(150000);
	vus = emplacements_vus("pin-six.png", &blancs);
	verifie(vus == 6 && blancs == 6, "effacer deux chiffres : six emplacements");
	for (int i = 0; i < 6; i++)
		pin_activer(ACT_PIN, ZC_PIN_EFFACER);
	usleep(150000);
	vus = emplacements_vus("pin-efface.png", &blancs);
	verifie(vus == 4 && blancs == 0, "tout effacé : de nouveau quatre gris");
	/* le clavier matériel suit la même règle */
	pin_appli.text("12345\b6");
	usleep(260000);
	vus = emplacements_vus("pin-clavier.png", &blancs);
	verifie(vus == 5 && pin_pave.n == 5, "clavier : cinq chiffres, cinq emplacements");
	pin_appli.text("78");
	verifie(pin_pave.n == 7, "clavier : jusqu'à sept, sans envoi");
	zc_pin_effacer(&pin_pave);
	usleep(150000);
	vus = emplacements_vus("pin-apres-effacer.png", &blancs);
	verifie(vus == 4, "code effacé par l'écran : quatre emplacements");
	lire_tube(ligne, sizeof(ligne));
	verifie(ligne[0] == 0, "rien n'est parti pendant ces essais");

	/* trois chiffres : rien ne part, la touche reste éteinte */
	taper("123");
	pin_activer(ACT_PIN, ZC_PIN_VALIDER);
	lire_tube(ligne, sizeof(ligne));
	verifie(ligne[0] == 0 && pin_ecran.etat == PIN_SAISIE, "trois chiffres : rien n'est envoyé");
	verifie(rendu("pin-trois.png"), "page rendue (trois chiffres)");

	/* jamais d'envoi tout seul : six chiffres ne partent pas sans la touche */
	taper("456");
	lire_tube(ligne, sizeof(ligne));
	verifie(ligne[0] == 0, "six chiffres : rien ne part sans la touche");
	pin_activer(ACT_PIN, ZC_PIN_VALIDER);
	lire_tube(ligne, sizeof(ligne));
	verifie(!strcmp(ligne, "pin 123456\n"), "la touche : « pin 123456 » sur le tube");
	verifie(pin_ecran.etat == PIN_ATTENTE, "vérification en cours");
	verifie(!code_en_memoire() && pin_pave.n == 6, "le code est effacé, les six astérisques restent pleins");
	verifie(rendu("pin-attente.png"), "page rendue (vérification)");
	/* rien ne se tape pendant la vérification */
	taper("7");
	verifie(pin_pave.n == 6, "pendant la vérification, le pavé ne répond pas");

	/* un ancien « faux » dans l'état ne vaut pas réponse : il faut « envoye » ou un essai de moins */
	struct zct_modem m = lu("modem=en ligne\nsim=pin\noperator=Opérateur\nsim_retries=3\nsim_pin=faux\n");
	verifie(pin_appliquer(&m) == 0 && pin_ecran.etat == PIN_ATTENTE, "un vieux « faux » ne compte pas");
	m = lu("modem=en ligne\nsim=pin\noperator=Opérateur\nsim_retries=3\nsim_pin=envoye\n");
	verifie(pin_appliquer(&m) == 0 && pin_ecran.vu_envoye, "« envoye » : on attend la carte");
	m = lu("modem=en ligne\nsim=pin\noperator=Opérateur\nsim_retries=2\nsim_pin=faux\n");
	int r = pin_appliquer(&m);
	verifie((r & PIN_REFUSER) && pin_ecran.etat == PIN_SAISIE && pin_ecran.note_erreur, "code faux : la rangée tremble");
	verifie(!strcmp(pin_ecran.note, "code incorrect · 2 essais restants"), "« code incorrect · 2 essais restants »");
	verifie(pin_ecran.avertir, "l'avertissement du PUK paraît");
	zc_pin_refuser(&pin_pave);
	verifie(rendu("pin-faux.png"), "page rendue (code faux)");
	usleep(450000);	/* le tremblement (300 ms) et le fondu (90 ms) passent */
	taper("5");
	verifie(pin_pave.n == 1, "après le tremblement, le pavé répond");
	pin_activer(ACT_PIN, ZC_PIN_EFFACER);
	usleep(150000);

	/* un essai de moins suffit, même sans « envoye » vu */
	taper("0000");
	verifie(!strcmp(pin_ecran.note, "Opérateur · 2 essais restants") && !pin_ecran.note_erreur,
		"un nouveau code efface la note rouge");
	pin_activer(ACT_PIN, ZC_PIN_VALIDER);
	lire_tube(ligne, sizeof(ligne));
	verifie(!strcmp(ligne, "pin 0000\n"), "quatre chiffres suffisent");
	m = lu("modem=en ligne\nsim=pin\noperator=Opérateur\nsim_retries=1\nsim_pin=faux\n");
	verifie((pin_appliquer(&m) & PIN_REFUSER) && !strcmp(pin_ecran.note, "code incorrect · 1 essai restant"),
		"un essai de moins : faux, au singulier");

	/* zmodemd refuse (rien donné à la carte) */
	zc_pin_effacer(&pin_pave);
	taper("11112222");
	taper("3");
	verifie(pin_pave.n == 8, "huit chiffres au plus");
	pin_activer(ACT_PIN, ZC_PIN_VALIDER);
	lire_tube(ligne, sizeof(ligne));
	verifie(!strcmp(ligne, "pin 11112222\n"), "huit chiffres partent");
	m = lu("modem=en ligne\nsim=pin\noperator=Opérateur\nsim_retries=1\nsim_pin=envoye\n");
	pin_appliquer(&m);
	m = lu("modem=en ligne\nsim=pin\noperator=Opérateur\nsim_retries=1\nsim_pin=refuse\n");
	r = pin_appliquer(&m);
	verifie(!(r & PIN_REFUSER) && pin_ecran.etat == PIN_SAISIE && pin_pave.n == 0, "refusé par zmodemd : pas de tremblement, pavé vide");

	/* sans réponse en 15 s */
	taper("4321");
	pin_activer(ACT_PIN, ZC_PIN_VALIDER);
	lire_tube(ligne, sizeof(ligne));
	pin_delai_ecoule();
	verifie(pin_ecran.etat == PIN_SAISIE && pin_ecran.note_erreur && pin_pave.n == 0, "15 s sans réponse : on peut réessayer");

	/* le bon code */
	taper("2468");
	pin_activer(ACT_PIN, ZC_PIN_VALIDER);
	lire_tube(ligne, sizeof(ligne));
	m = lu("modem=en ligne\nsim=ready\noperator=Opérateur\nsim_retries=3\nsim_pin=\n");
	r = pin_appliquer(&m);
	verifie(pin_ecran.etat == PIN_OUVERTE && !strcmp(pin_ecran.note, "carte déverrouillée"), "carte déverrouillée");
	verifie(rendu("pin-ouverte.png"), "page rendue (déverrouillée)");

	/* le tube est absent : rien n'est gardé, l'écran le dit */
	pin_init();
	ecrire_etat("modem=en ligne\nsim=pin\nsim_retries=3\n");
	pin_init();
	close(lecteur);
	unlink(tube);
	taper("1234");
	pin_activer(ACT_PIN, ZC_PIN_VALIDER);
	verifie(pin_ecran.etat == PIN_SAISIE && pin_ecran.note_erreur && !code_en_memoire() && pin_pave.n == 0,
		"sans tube : non envoyé, code effacé");

	/* la carte ne demande plus (code tapé ailleurs) : l'écran s'en va */
	pin_init();
	m = lu("modem=en ligne\nsim=ready\n");
	verifie(pin_appliquer(&m) & PIN_PARTIR, "la carte ne demande plus : l'écran part");

	/* PUK, sans modem, rien à demander */
	ecrire_etat("modem=en ligne\nsim=puk\nsim_retries=0\n");
	pin_init();
	verifie(pin_ecran.etat == PIN_PUK, "carte bloquée : PUK");
	verifie(rendu("pin-puk.png"), "page rendue (PUK)");
	taper("1234");
	verifie(pin_pave.n == 0, "PUK : le pavé ne répond pas");
	unlink(etat);
	pin_init();
	verifie(pin_ecran.etat == PIN_SANS_MODEM, "sans état : le démon n'est pas là");
	verifie(rendu("pin-sans-modem.png"), "page rendue (sans modem)");
	ecrire_etat("modem=en ligne\nsim=ready\n");
	pin_init();
	verifie(pin_ecran.etat == PIN_AUTRE, "ouverte au lancement : rien à taper, l'écran reste");

	/* « plus tard » : le code tapé part avec l'écran */
	ecrire_etat("modem=en ligne\nsim=pin\nsim_retries=3\n");
	pin_init();
	taper("98");
	pin_activer(ACT_PLUS_TARD, 0);
	verifie(pin_ecran.parti && pin_pave.n == 0 && !code_en_memoire(), "« plus tard » : parti, code effacé");

	/* appel d'urgence depuis la page du PIN : lance « ztphone --urgence » (un faux
	 * ztphone dans le PATH écrit ses arguments ; jamais de vrai appel). Dans tous
	 * les états de la carte : PIN demandé, PUK, sans modem. */
	char bin[700], faux[800], trace[800], chemin_path[1500];
	snprintf(bin, sizeof(bin), "%s/bin", dossier);
	mkdir(bin, 0700);
	snprintf(faux, sizeof(faux), "%s/ztphone", bin);
	snprintf(trace, sizeof(trace), "%s/lance", dossier);
	FILE *f = fopen(faux, "w");
	if (f) {
		fprintf(f, "#!/bin/sh\necho \"$@\" >> '%s'\n", trace);
		fclose(f);
	}
	chmod(faux, 0700);
	snprintf(chemin_path, sizeof(chemin_path), "%s:%s", bin, getenv("PATH") ? getenv("PATH") : "/usr/bin:/bin");
	setenv("PATH", chemin_path, 1);
	static const char *const etats[] = { "modem=en ligne\nsim=pin\nsim_retries=3\n", "modem=en ligne\nsim=puk\n", NULL };
	for (int i = 0; i < 3; i++) {
		unlink(trace);
		if (etats[i])
			ecrire_etat(etats[i]);
		else
			unlink(etat);
		pin_init();
		pin_activer(ACT_URGENCE, 0);
		char lu[64] = "";
		for (int essai = 0; essai < 50 && !lu[0]; essai++) {	/* le lancement est détaché : il peut tarder */
			FILE *t = fopen(trace, "r");
			if (t) {
				if (!fgets(lu, sizeof(lu), t))
					lu[0] = 0;
				fclose(t);
			}
			if (!lu[0])
				usleep(20000);
		}
		char quoi[120];
		snprintf(quoi, sizeof(quoi), "appel d'urgence (%s) : « ztphone --urgence » lancé",
			i == 0 ? "PIN demandé" : i == 1 ? "PUK" : "sans modem");
		verifie(!strcmp(lu, "--urgence\n"), quoi);
		verifie(!pin_ecran.parti, "l'écran du PIN reste derrière");
	}
	ecrire_etat("modem=en ligne\nsim=pin\nsim_retries=3\n");
	pin_init();

	/* chaque état, à 600 points (tablette) */
	setenv("ZMC_RENDER_WIDTH", "600", 1);
	pin_init();
	taper("12");
	verifie(rendu("pin-saisie-600.png"), "saisie rendue à 600 points");
	taper_et_poser("34");
	verifie(emplacements_vus("pin-4-chiffres-600.png", &blancs) == 4, "4 chiffres, 4 emplacements, à 600 points");
	taper_et_poser("5");
	verifie(emplacements_vus("pin-5-chiffres-600.png", &blancs) == 5, "5 chiffres, 5 emplacements, à 600 points");
	taper_et_poser("678");
	verifie(emplacements_vus("pin-8-chiffres-600.png", &blancs) == 8, "8 chiffres, 8 emplacements, à 600 points");
	zc_pin_effacer(&pin_pave);
	pin_ecran.avertir = true;
	pin_ecran.note_erreur = true;
	verifie(rendu("pin-faux-600.png"), "code faux rendu à 600 points");
	ecrire_etat("modem=en ligne\nsim=puk\n");
	pin_init();
	verifie(rendu("pin-puk-600.png"), "PUK rendu à 600 points");
	unlink(etat);
	pin_init();
	verifie(rendu("pin-sans-modem-600.png"), "sans modem rendu à 600 points");

	printf("%s test-ecran-pin (%d KO)\n", ko ? "ECHEC" : "REUSSI", ko);
	return ko != 0;
}

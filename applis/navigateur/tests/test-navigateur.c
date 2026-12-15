// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/navigateur/tests : l'interface avec le moteur factice. Les
 * pages rendues en PNG (360 points ; la tablette au lot suivant), la barre
 * et ses suggestions, les onglets vivants, la navigation privée qui ne
 * laisse rien, la langue.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdlib.h>
#include <string.h>

#include "nav-ui.h"
#include "essai.h"

/* Construit contre WPE WebKit (l'image : appli.mk le prend dès qu'il est
 * installé), ce test, écrit pour le moteur factice, se met de côté : la couche
 * WPE a son propre essai (essais/wpe/essai-vueweb-wpe.c). */
#if defined(__has_include)
#if __has_include(<wpe/webkit.h>)
#define NAV_SOUS_WPE 1
#endif
#endif

#ifdef NAV_SOUS_WPE
int main(void)
{
	printf("AV  test-navigateur : construit contre WPE WebKit, mis de côté (l'interface s'essaie au banc natif, "
	       "la couche WPE par scripts/navigateur-wpe-arm64.sh)\n");
	return essai_fin("test-navigateur");
}
#else

extern int vueweb_factice_vivantes;
void vueweb_factice_champ(struct vueweb *v, bool actif, double bas, int genre);

static int rendu(int page, const char *nom, int largeur_px)
{
	char chemin[1024];
	const char *sortie = getenv("ZC_TEST_SORTIE");
	snprintf(chemin, sizeof(chemin), "%s/%s", sortie ? sortie : ".", nom);
	remove(chemin);
	zmc.page = page;
	if (zmc_render_png(&nav_appli, page, 760, chemin) != 0)
		return 0;
	cairo_surface_t *s = cairo_image_surface_create_from_png(chemin);
	int bon = cairo_surface_status(s) == CAIRO_STATUS_SUCCESS && cairo_image_surface_get_width(s) == largeur_px;
	cairo_surface_destroy(s);
	return bon;
}

/* la page à 360 points, barre en haut par le réglage */
static int rendu_largeur_garde(void)
{
	return rendu(P_PAGE, "navigateur-page-barre-haut.png", 1440);
}

static int touche(const char *t)
{
	nav_appli.text(t);
	return 1;
}

int main(void)
{
	char quoi[200];
	/* le domicile d'essai reste d'un passage à l'autre : base effacée d'abord */
	const char *home = getenv("HOME");
	static const char *const fins[] = { "", "-wal", "-shm" };
	for (int i = 0; i < 3; i++) {
		char p[1024];
		snprintf(p, sizeof(p), "%s/.local/share/ztos/navigateur/navigateur.db%s", home ? home : ".", fins[i]);
		remove(p);
	}
	nav.rendu = true;
	nav_init(NULL);
	verifie(!strcmp(zc_appli(), "navigateur"), "zc_init : données dans ~/.local/share/ztos/navigateur");
	verifie(!strcmp(ZT_("block trackers"), "bloquer les pisteurs"), "une phrase de l'appli est traduite");
	verifie(nav_stock_ouvert(), "la base s'ouvre dans le domicile d'essai");
	nav_demarrer(NULL);
	verifie(nav.o.n == 1 && nav_courant() && !nav_courant()->adresse[0], "premier lancement : un onglet neuf, rien de chargé");
	verifie(vueweb_factice_vivantes == 1, "l'onglet courant est vivant");

	/* ---- toutes les pages, au téléphone ---- */
	nav_exemple();
	static const char *const pages[] = { "page", "onglets", "prives", "reglages", "moteurs", "favoris", "historique", "telechargements" };
	for (size_t i = 0; i < sizeof(pages) / sizeof(pages[0]); i++) {
		char png[64];
		int p = nav_page_par_nom(pages[i]);
		if (p == P_FAVORIS || p == P_HISTORIQUE)
			nav.n_liste = p == P_FAVORIS ? nav_stock_favoris(nav.liste, NAV_LISTE_MAX) : nav_stock_historique(nav.liste, NAV_LISTE_MAX);
		snprintf(png, sizeof(png), "navigateur-%s.png", pages[i]);
		snprintf(quoi, sizeof(quoi), "page %s rendue (360 points, 1440 px)", pages[i]);
		verifie(p >= 0 && rendu(p, png, 1440), quoi);
	}
	nav.menu = M_PAGE;
	verifie(rendu(P_PAGE, "navigateur-menu.png", 1440), "menu « … » rendu sur la page");
	nav.menu = M_AUCUN;

	/* ---- la barre : saisie, sélection, suggestions ---- */
	zmc.page = P_PAGE;
	nav_saisie_debut();
	verifie(nav.saisie && nav.tout_choisi && !strcmp(nav.texte, "https://ztos.online/"), "toucher la barre : toute l'adresse choisie");
	touche("w");
	verifie(!nav.tout_choisi && !strcmp(nav.texte, "w"), "taper remplace l'adresse choisie");
	touche("i");
	verifie(nav.n_sugg >= 1 && nav.sugg[0].favori, "suggestions locales : le favori Wikipédia d'abord");
	verifie(rendu(P_PAGE, "navigateur-saisie.png", 1440), "barre en saisie et suggestions rendues");
	touche("\b");
	touche("\b");
	verifie(nav.texte[0] == 0 && nav.n_sugg == 0, "effacer : plus de texte, plus de suggestions");
	touche("é");
	touche("\b");
	verifie(nav.texte[0] == 0, "retour arrière : un caractère UTF-8 entier");
	for (const char *c = "meteo.example"; *c; c++) {
		char s[2] = { *c, 0 };
		touche(s);
	}
	touche("\n");
	verifie(!nav.saisie && !strcmp(nav_courant()->adresse, "https://meteo.example"), "entrée : l'adresse est ouverte dans l'onglet courant");

	/* ---- onglets vivants : jamais plus de trois ---- */
	for (int i = 0; i < 4; i++) {
		nav_onglet_neuf(false);
		nav_aller("ztos.online");
	}
	int vivants = 0;
	for (int i = 0; i < nav.o.n; i++)
		vivants += nav.o.t[i].vue != NULL;
	snprintf(quoi, sizeof(quoi), "%d onglets, %d vivants : trois au plus", nav.o.n, vivants);
	verifie(nav.o.n == 7 && vivants == NAV_VIVANTS && vueweb_factice_vivantes == NAV_VIVANTS, quoi);
	int dormant = -1;
	for (int i = 0; i < nav.o.n && dormant < 0; i++)
		if (!nav.o.t[i].vue && nav.o.t[i].etat)
			dormant = i;
	verifie(dormant >= 0, "un onglet déchargé garde son état de session");
	if (dormant >= 0) {
		char adresse[NAV_ADRESSE_MAX];
		snprintf(adresse, sizeof(adresse), "%s", nav.o.t[dormant].adresse);
		nav_montrer_onglet(dormant);
		verifie(nav_courant()->vue && !strcmp(vueweb_adresse(nav_courant()->vue), adresse), "revenir à un onglet déchargé : il revit sur la même page");
	}

	/* ---- la tablette : barre en haut, bande d'onglets ---- */
	nav_montrer_onglet(0);
	static const struct { int largeur; const char *page; } tablette[] = {
		{ 600, "page" }, { 600, "saisie" }, { 600, "onglets" }, { 600, "menu" }, { 600, "reglages" },
		{ 900, "page" }, { 900, "onglets" }, { 900, "accueil" },
	};
	for (size_t i = 0; i < sizeof(tablette) / sizeof(tablette[0]); i++) {
		char l[8], png[64];
		snprintf(l, sizeof(l), "%d", tablette[i].largeur);
		setenv("ZMC_RENDER_WIDTH", l, 1);
		const char *nom = tablette[i].page;
		int p = !strcmp(nom, "saisie") || !strcmp(nom, "menu") || !strcmp(nom, "accueil") ? P_PAGE : nav_page_par_nom(nom);
		if (!strcmp(nom, "saisie")) {
			nav_saisie_debut();
			snprintf(nav.texte, sizeof(nav.texte), "wi");
			nav.tout_choisi = false;
			nav_suggestions();
		}
		if (!strcmp(nom, "menu"))
			nav.menu = M_PAGE;
		if (!strcmp(nom, "accueil"))
			nav_onglet_neuf(false);
		snprintf(png, sizeof(png), "navigateur-%s-%d.png", nom, tablette[i].largeur);
		snprintf(quoi, sizeof(quoi), "%s à %d points (tablette) rendue", nom, tablette[i].largeur);
		verifie(rendu(p, png, tablette[i].largeur * 4), quoi);
		if (!strcmp(nom, "saisie"))
			nav_saisie_fin();
		nav.menu = M_AUCUN;
		if (!strcmp(nom, "accueil"))
			nav_fermer_onglet(nav.o.courant);
	}
	unsetenv("ZMC_RENDER_WIDTH");
	{
		double x, y, l, h, largeur = zmc.width, hauteur = zmc.height;
		zmc.width = 600;
		zmc.height = 960;
		nav_zone_web(&x, &y, &l, &h);
		verifie(nav_barre_en_haut() && nav_bande_onglets() && y == nav_barre_h() + 40 && nav_appli.footer(NULL, P_PAGE) == 0,
			"600 points, réglage automatique : bande et barre en haut, plus de pied");
		nav.r.barre = NAV_BARRE_BAS;
		nav_zone_web(&x, &y, &l, &h);
		verifie(!nav_barre_en_haut() && y == 0 && nav_appli.footer(NULL, P_PAGE) == nav_barre_h(),
			"600 points, réglage « en bas » : la barre reste en bas");
		zmc.width = 360;
		nav.r.barre = NAV_BARRE_HAUT;
		nav_zone_web(&x, &y, &l, &h);
		verifie(nav_barre_en_haut() && !nav_bande_onglets() && y == nav_barre_h() && h == 960 - nav_barre_h(),
			"360 points, réglage « en haut » : barre en haut, sans bande");
		verifie(rendu_largeur_garde(), "rendu à 360 points avec la barre en haut");
		zmc.width = 360;	/* le rendu a posé sa propre taille */
		zmc.height = 960;
		nav.r.barre = NAV_BARRE_AUTO;
		nav_zone_web(&x, &y, &l, &h);
		verifie(!nav_barre_en_haut() && y == 0 && h == 960 - nav_barre_h(), "360 points, automatique : barre en bas");
		(void)largeur;
		zmc.width = 360;	/* la suite rend au téléphone */
		zmc.height = hauteur;
	}

	/* ---- tel: et sms: : à Téléphone et à Messages, jamais chargés ---- */
	{
		int n_avant = nav.o.n;
		char adresse_avant[NAV_ADRESSE_MAX];
		snprintf(adresse_avant, sizeof(adresse_avant), "%s", nav_courant()->adresse);
		nav.externe[0] = 0;
		nav_aller("tel:+33 6 00 00 00 00");
		verifie(!strcmp(nav.externe, "ztphone +33600000000"), "« tel: » tapé : le clavier de Téléphone, numéro nettoyé (pas --call)");
		verifie(nav.o.n == n_avant && !strcmp(nav_courant()->adresse, adresse_avant), "« tel: » : rien de chargé, l'onglet garde sa page");
		nav.externe[0] = 0;
		vueweb_charger(nav_courant()->vue, "sms:0600000000?body=Achetez");
		verifie(!strcmp(nav.externe, "ztmessages 0600000000"), "lien « sms: » suivi : Messages, sans le texte proposé par la page");
		nav.externe[0] = 0;
		nav_aller("tel:--call 112");
		verifie(nav.externe[0] == 0, "« tel: » avec une option glissée : rien n'est lancé");
	}

	/* ---- vingt onglets : trois vivants, tous rouvrables ---- */
	{
		for (int i = nav.o.n - 1; i >= 0; i--)
			nav_fermer_onglet(i);
		char a[64];
		for (int i = 0; i < 20; i++) {
			snprintf(a, sizeof(a), "page%d.example", i);
			nav_onglet_neuf(false);
			nav_aller(a);
		}
		int vivants = 0, etats = 0;
		for (int i = 0; i < nav.o.n; i++) {
			vivants += nav.o.t[i].vue != NULL;
			etats += !nav.o.t[i].vue && nav.o.t[i].etat;
		}
		snprintf(quoi, sizeof(quoi), "20 onglets : %d vivants, %d déchargés avec leur état", vivants, etats);
		verifie(nav.o.n == 20 && vivants == NAV_VIVANTS && etats == 20 - NAV_VIVANTS && vueweb_factice_vivantes == NAV_VIVANTS, quoi);
		bool tous = true;
		for (int i = 0; i < 20; i++) {
			nav_montrer_onglet(i);
			snprintf(a, sizeof(a), "https://page%d.example", i);
			tous &= nav_courant()->vue && !strcmp(vueweb_adresse(nav_courant()->vue), a);
		}
		verifie(tous, "les vingt revivent chacun sur sa page, trois vivants à la fois");
		verifie(vueweb_factice_vivantes == NAV_VIVANTS, "jamais plus de trois vues vivantes");
		verifie(rendu(P_ONGLETS, "navigateur-onglets-20.png", 1440), "page des onglets avec vingt onglets rendue");
		nav_onglet_neuf(false);
		verifie(nav.o.n == 21 && vueweb_factice_vivantes == NAV_VIVANTS, "un 21e onglet s'ouvre, toujours trois vivants");
	}

	/* ---- suite de 21 h 05 : un champ de la page, et les pages d'erreur ---- */
	{
		nav_onglet_neuf(false);
		nav_aller("formulaire.example");
		vueweb_factice_champ(nav_courant()->vue, true, 220, VW_SAISIE_TEXTE);
		verifie(nav.champ_web, "un champ de la page prend le focus : le navigateur le sait (clavier demandé)");
		nav.externe[0] = 0;
		vueweb_factice_champ(nav_courant()->vue, false, -1, VW_SAISIE_TEXTE);
		verifie(!nav.champ_web, "le champ rend le focus : le clavier est rendu");
		nav_saisie_debut();
		vueweb_factice_champ(nav_courant()->vue, true, 220, VW_SAISIE_TEXTE);
		verifie(!nav.champ_web, "la barre d'adresse a le clavier : un champ de la page ne le lui prend pas");
		nav_saisie_fin();
		nav_aller("lent.example");
		verifie(vueweb_erreur(nav_courant()->vue) == VW_ERREUR_DELAI, "une page qui ne répond pas : erreur « délai »");
		verifie(vueweb_avancement(nav_courant()->vue) >= 1, "et plus de barre qui tourne");
		verifie(rendu(P_PAGE, "navigateur-erreur-delai.png", 1440), "page d'erreur (délai) rendue");
		nav_aller("injoignable.example");
		verifie(vueweb_erreur(nav_courant()->vue) == VW_ERREUR_RESEAU, "une page injoignable : erreur « réseau »");
		verifie(rendu(P_PAGE, "navigateur-erreur-reseau.png", 1440), "page d'erreur (réseau) rendue");
		nav_aller("ztos.online");
		verifie(vueweb_erreur(nav_courant()->vue) == VW_ERREUR_AUCUNE, "la page suivante charge : plus d'erreur");
		struct nav_ligne hl[50];
		int n = nav_stock_historique(hl, 50), mauvaises = 0;
		for (int i = 0; i < n; i++)
			mauvaises += strstr(hl[i].adresse, "lent.example") || strstr(hl[i].adresse, "injoignable.example");
		verifie(mauvaises == 0, "une page en erreur n'entre pas dans l'historique");
	}

	/* ---- la page des téléchargements ---- */
	{
		int64_t a = nav_stock_telech_debut("https://x.example/rapport.pdf", "/home/u/Downloads/rapport.pdf", 1000);
		nav_stock_telech_maj(a, 2400000, 2400000, 1, 1010);
		int64_t b = nav_stock_telech_debut("https://x.example/carte.zip", "/home/u/Downloads/carte.zip", 1100);
		nav_stock_telech_maj(b, 3000000, 12000000, 0, 0);
		int64_t c = nav_stock_telech_debut("https://x.example/coupe.iso", "/home/u/Downloads/coupe.iso", 1200);
		nav_stock_telech_maj(c, 500000, 9000000, 2, 1210);
		nav_telechargements_relire();
		verifie(nav.n_telech == 3 && nav.telech[0].etat == 2 && nav.telech[1].etat == 0, "téléchargements relus, plus récent d'abord");
		verifie(rendu(P_TELECH, "navigateur-telechargements-3.png", 1440), "page des téléchargements rendue (fini, en cours, échec)");
		nav_stock_telech_interrompus();
		nav_telechargements_relire();
		verifie(nav.telech[1].etat == 2, "au lancement suivant, un téléchargement resté en cours est noté en échec");
	}

	/* ---- navigation privée : rien dans la base ---- */
	struct nav_ligne l[50];
	int avant = nav_stock_historique(l, 50);
	nav.rendu = false;	/* les visites s'écrivent pour de vrai, désormais */
	nav_onglet_neuf(true);
	nav_aller("secret.example/page");
	verifie(nav_courant()->prive, "onglet privé ouvert");
	int apres = nav_stock_historique(l, 50);
	verifie(apres == avant, "une visite privée n'entre pas dans l'historique");
	nav_onglet_neuf(false);
	nav_aller("public.example");
	verifie(nav_stock_historique(l, 50) == avant + 1, "une visite ordinaire, si");
	nav.o.courant = nav_onglet_de_sorte(&nav.o, true, 0);
	verifie(rendu(P_PRIVES, "navigateur-prives-un.png", 1440), "onglets privés rendus avec un onglet");
	nav_fin();
	nav.rendu = true;
	nav_onglets_init(&nav.o);
	nav_stock_ouvrir(NULL);
	nav_stock_session_lire(&nav.o);
	int prives = nav_onglets_compte(&nav.o, true);
	verifie(nav.o.n > 0 && prives == 0, "session relue : aucun onglet privé");
	int trouve = 0;
	for (int i = 0; i < nav.o.n; i++)
		trouve |= strstr(nav.o.t[i].adresse, "secret") != NULL;
	verifie(!trouve, "l'adresse privée n'est nulle part dans la session");
	verifie(vueweb_factice_vivantes == 0, "à la fin, toutes les vues sont détruites");
	return essai_fin("test-navigateur");
}
#endif /* NAV_SOUS_WPE */

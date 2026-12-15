// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/navigateur : le cycle de vie, les onglets vivants ou
 * déchargés, les actions, le doigt et le clavier.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Un onglet est « vivant » quand il a une vue du moteur. Le courant l'est
 * toujours ; NAV_VIVANTS au plus le sont en tout ; les autres gardent leur
 * adresse, leur titre, leur état de session et leur vignette, et revivent
 * quand on y revient (étude, 3.9). Au lancement, seul le courant charge.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "nav-ui.h"

struct nav_ui nav;

static const struct zt_pair FR[] = {
#include "langue-fr.h"
};

static const struct zt_pair DE[] = {
#include "langue-de.h"
};

/* ---------------- les rappels du moteur ---------------- */

static struct nav_onglet *onglet_de(void *donnee)
{
	int r = nav_onglet_par_id(&nav.o, (int)(intptr_t)donnee);
	return r >= 0 ? &nav.o.t[r] : NULL;
}

static void session_ecrire(void)
{
	if (!nav.rendu)
		nav_stock_session_ecrire(&nav.o);
}

static void vw_change(struct vueweb *v, void *donnee)
{
	struct nav_onglet *t = onglet_de(donnee);
	if (!t)
		return;
	nav_nettoyer(t->adresse, sizeof(t->adresse), vueweb_adresse(v));
	nav_nettoyer(t->titre, sizeof(t->titre), vueweb_titre(v));
	/* WebKit donne souvent le titre après la fin du chargement : l'historique
	 * le reçoit alors ici (jamais pour un onglet privé) */
	if (!t->prive && !nav.rendu && t->titre[0] && nav.r.historique_jours > 0)
		nav_stock_titre(t->adresse, t->titre);
	if (t == nav_courant() && zmc.page == P_PAGE && !nav.rendu)
		zmc_redraw();
}

static void vw_image(struct vueweb *v, void *donnee)
{
	struct nav_onglet *t = onglet_de(donnee);
	(void)v;
	if (t && t->vignette) {
		cairo_surface_destroy(t->vignette);	/* refaite à la prochaine page des onglets */
		t->vignette = NULL;
	}
	if (t == nav_courant() && zmc.page == P_PAGE && !nav.rendu)
		zmc_redraw();
}

static void vw_fini(struct vueweb *v, bool reussi, void *donnee)
{
	struct nav_onglet *t = onglet_de(donnee);
	if (!t)
		return;
	if (reussi && !t->prive && !nav.rendu && nav.r.historique_jours > 0)
		nav_stock_visite(vueweb_adresse(v), vueweb_titre(v), (int64_t)time(NULL));
	if (!t->prive)
		session_ecrire();
}

/* tel: et sms: : au clavier de Téléphone (le numéro tapé, jamais composé)
 * ou à Messages ; le numéro est nettoyé avant d'être passé en argument */
static void vw_externe(struct vueweb *v, const char *adresse, void *donnee)
{
	char num[48];
	(void)v;
	(void)donnee;
	int sorte = nav_lien_externe(adresse, num, sizeof(num));
	if (sorte == NAV_LIEN_AUCUN)
		return;
	snprintf(nav.externe, sizeof(nav.externe), "%s %s", sorte == NAV_LIEN_TEL ? "ztphone" : "ztmessages", num);
	if (nav.rendu)
		return;	/* essais et rendus : noté, rien de lancé */
	const char *argv[] = { sorte == NAV_LIEN_TEL ? "ztphone" : "ztmessages", num, NULL };
	zc_lancer(argv);
}

/* un champ de la page prend le clavier, ou le rend (suite de 21 h 05,
 * point 1) : le clavier de ztMETRO, du genre que le champ attend, et la
 * fenêtre soulevée pour que le champ reste au-dessus de lui */
static void vw_saisie(struct vueweb *v, bool actif, double bas, int genre, void *donnee)
{
	struct nav_onglet *t = onglet_de(donnee);
	(void)v;
	if (!t || t != nav_courant() || nav.saisie || nav.recherche)
		return;	/* (la barre d'adresse a le clavier : elle le garde) */
	nav.champ_web = actif;
	if (nav.rendu)
		return;
	if (!actif) {
		zmc_keyboard(false);
		return;
	}
	double x, y, l, h;
	nav_zone_web(&x, &y, &l, &h);
	zmc_keyboard_kind(genre == VW_SAISIE_CHIFFRES ? ZMC_KIND_DIGITS : genre == VW_SAISIE_TELEPHONE ? ZMC_KIND_PHONE : ZMC_KIND_TEXT);
	zmc_keyboard(true);
	zmc_osk_box((int)(y + (bas >= 0 ? bas + 8 : h)));
}

static const struct vueweb_rappels rappels = {
	.change = vw_change, .image = vw_image, .fini = vw_fini, .externe = vw_externe, .saisie = vw_saisie,
};

/* les téléchargements : la base les suit (jamais ceux d'un onglet privé) ;
 * la page des téléchargements se relit */
#define SUIVIS_MAX	16
static struct { int id; int64_t ligne; } suivis[SUIVIS_MAX];

static void vw_telech(const struct vueweb_telech *e)
{
	int k = -1;
	for (int i = 0; i < SUIVIS_MAX && k < 0; i++)
		if (suivis[i].id == e->id)
			k = i;
	if (k < 0 && !e->prive && e->chemin[0]) {
		for (int i = 0; i < SUIVIS_MAX && k < 0; i++)
			if (!suivis[i].id)
				k = i;
		if (k >= 0) {
			suivis[k].id = e->id;
			suivis[k].ligne = nav.rendu ? 0 : nav_stock_telech_debut(e->adresse, e->chemin, (int64_t)time(NULL));
		}
	}
	if (k >= 0) {
		nav_stock_telech_maj(suivis[k].ligne, e->recu, e->total, e->etat,
				     e->etat == VW_TELECH_EN_COURS ? 0 : (int64_t)time(NULL));
		if (e->etat != VW_TELECH_EN_COURS)
			suivis[k].id = 0;
	}
	if (e->etat == VW_TELECH_FINI)
		zmc_haptic("tap");
	nav.telech_change = true;
	if (zmc.page == P_TELECH && !nav.rendu)
		zmc_redraw();
}

/* ---------------- onglets vivants ---------------- */

static void decharger(struct nav_onglet *t)
{
	if (!t->vue)
		return;
	/* une image de la page avant de la quitter : la page des onglets la montre */
	if (!t->prive && !t->vignette) {
		int e = zmc.scale > 0 ? zmc.scale : 4;
		t->vignette = vueweb_vignette(t->vue, 160 * e, 184 * e);
	}
	free(t->etat);
	t->etat = NULL;
	t->n_etat = 0;
	if (!vueweb_etat(t->vue, &t->etat, &t->n_etat)) {
		t->etat = NULL;
		t->n_etat = 0;
	}
	vueweb_detruire(t->vue);
	t->vue = NULL;
}

static void faire_vivre(int rang)
{
	struct nav_onglet *t = &nav.o.t[rang];
	if (!t->vue) {
		t->vue = vueweb_creer(t->prive, &rappels, (void *)(intptr_t)t->id);
		if (!t->vue)
			return;
		double x, y, l, h;
		nav_zone_web(&x, &y, &l, &h);
		vueweb_placer(t->vue, x, y, l, h);	/* sa taille, avant toute vignette */
		if (nav.ordinateur)
			vueweb_version_ordinateur(t->vue, true);
		if (!(t->etat && vueweb_restaurer(t->vue, t->etat, t->n_etat)) && t->adresse[0])
			vueweb_charger(t->vue, t->adresse);
		free(t->etat);
		t->etat = NULL;
		t->n_etat = 0;
	}
	int rangs[NAV_MAX_ONGLETS];
	int n = nav_onglets_a_decharger(&nav.o, NAV_VIVANTS, rangs, NAV_MAX_ONGLETS);
	for (int i = 0; i < n; i++)
		decharger(&nav.o.t[rangs[i]]);
	for (int i = 0; i < nav.o.n; i++)
		if (nav.o.t[i].vue)
			vueweb_visible(nav.o.t[i].vue, i == nav.o.courant && zmc.page == P_PAGE);
}

struct nav_onglet *nav_courant(void)
{
	return nav.o.courant >= 0 && nav.o.courant < nav.o.n ? &nav.o.t[nav.o.courant] : NULL;
}

void nav_montrer_onglet(int rang)
{
	nav_onglet_montrer(&nav.o, rang);
	faire_vivre(rang);
}

void nav_onglet_neuf(bool prive)
{
	int r = nav_onglet_ouvrir(&nav.o, prive, "");
	if (r < 0)
		return;	/* plein : on reste où l'on est */
	nav_montrer_onglet(r);
	session_ecrire();
}

static void liberer(struct nav_onglet *t)
{
	if (t->vue)
		vueweb_detruire(t->vue);
	t->vue = NULL;
	free(t->etat);
	t->etat = NULL;
	if (t->vignette)
		cairo_surface_destroy(t->vignette);
	t->vignette = NULL;
}

void nav_fermer_onglet(int rang)
{
	if (rang < 0 || rang >= nav.o.n)
		return;
	liberer(&nav.o.t[rang]);
	nav_onglet_fermer(&nav.o, rang);
	if (nav.o.courant >= 0)
		faire_vivre(nav.o.courant);
	session_ecrire();
}

static void fermer_tous(bool prives)
{
	for (int i = nav.o.n - 1; i >= 0; i--)
		if (nav.o.t[i].prive == prives) {
			liberer(&nav.o.t[i]);
			nav_onglet_fermer(&nav.o, i);
		}
	if (nav.o.courant >= 0)
		faire_vivre(nav.o.courant);
	session_ecrire();
}

void nav_aller(const char *saisie)
{
	char a[NAV_ADRESSE_MAX], num[48];
	if (nav_lien_externe(saisie, num, sizeof(num)) != NAV_LIEN_AUCUN) {
		vw_externe(NULL, saisie, NULL);	/* « tel:… » tapé : à l'appli, rien de chargé */
		return;
	}
	if (!nav_adresse_de_saisie(saisie, nav.r.moteur, a, sizeof(a)))
		return;
	if (!nav_courant())
		nav_onglet_neuf(false);
	struct nav_onglet *t = nav_courant();
	if (!t)
		return;
	nav_nettoyer(t->adresse, sizeof(t->adresse), a);
	faire_vivre(nav.o.courant);
	if (t->vue)
		vueweb_charger(t->vue, a);
}

/* ---------------- la barre d'adresse ---------------- */

void nav_suggestions(void)
{
	struct nav_onglet *t = nav_courant();
	nav.n_sugg = 0;
	if (!nav.texte[0] || nav.tout_choisi)
		return;
	/* privé : les favoris et l'historique se consultent (rien ne sort du
	 * téléphone) ; les suggestions du moteur, jamais (étude, 3.4) */
	nav.n_sugg = nav_stock_suggestions(nav.texte, nav.sugg, NAV_SUGGESTIONS - 1);
	(void)t;
}

/* où finit le champ qu'on tape, pour que le shell soulève la fenêtre au
 * besoin : en bas, le bas de la fenêtre ; en haut, rien à soulever */
static double bas_de_la_barre(void)
{
	double x, y, l, h;
	nav_zone_web(&x, &y, &l, &h);
	return nav_barre_en_haut() ? y : zmc.height;
}

void nav_saisie_debut(void)
{
	struct nav_onglet *t = nav_courant();
	nav.saisie = true;
	nav.recherche = false;
	nav.menu = M_AUCUN;
	snprintf(nav.texte, sizeof(nav.texte), "%s", t && t->vue ? vueweb_adresse(t->vue) : "");
	nav.tout_choisi = nav.texte[0] != 0;
	nav.n_sugg = 0;
	if (!nav.rendu) {
		zmc_keyboard_kind(ZMC_KIND_TEXT);
		zmc_keyboard(true);
		zmc_osk_box((int)bas_de_la_barre());
	}
}

void nav_saisie_fin(void)
{
	nav.saisie = false;
	nav.tout_choisi = false;
	nav.n_sugg = 0;
	if (!nav.rendu)
		zmc_keyboard(false);
}

/* retire le dernier caractère UTF-8 */
static void reculer(char *s)
{
	size_t l = strlen(s);
	while (l > 0) {
		l--;
		if (((unsigned char)s[l] & 0xc0) != 0x80)
			break;
	}
	s[l] = 0;
}

static void ajouter(char *s, size_t n, const char *c)
{
	size_t l = strlen(s), k = strlen(c);
	if (l + k < n) {
		memcpy(s + l, c, k + 1);
	}
}

static void taper(const char *c)
{
	if (nav.saisie) {
		if (!strcmp(c, "\n")) {
			char a[NAV_ADRESSE_MAX];
			snprintf(a, sizeof(a), "%s", nav.texte);
			nav_saisie_fin();
			nav_aller(a);
		} else if (!strcmp(c, "\b")) {
			if (nav.tout_choisi)
				nav.texte[0] = 0;
			else
				reculer(nav.texte);
			nav.tout_choisi = false;
			nav_suggestions();
		} else {
			if (nav.tout_choisi)
				nav.texte[0] = 0;	/* taper remplace l'adresse choisie */
			nav.tout_choisi = false;
			ajouter(nav.texte, sizeof(nav.texte), c);
			nav_suggestions();
		}
		zmc_redraw();
		return;
	}
	if (nav.recherche) {
		struct nav_onglet *t = nav_courant();
		if (!strcmp(c, "\n")) {
			if (t && t->vue)
				nav.trouves = vueweb_chercher(t->vue, nav.mots, false);
		} else {
			if (!strcmp(c, "\b"))
				reculer(nav.mots);
			else
				ajouter(nav.mots, sizeof(nav.mots), c);
			nav.trouves = t && t->vue && nav.mots[0] ? vueweb_chercher(t->vue, nav.mots, false) : 0;
		}
		zmc_redraw();
		return;
	}
	struct nav_onglet *t = nav_courant();
	if (t && t->vue)
		vueweb_taper(t->vue, c);
}

/* ---------------- les listes ---------------- */

static void charger_liste(int page)
{
	nav.n_liste = page == P_FAVORIS ? nav_stock_favoris(nav.liste, NAV_LISTE_MAX)
		    : page == P_HISTORIQUE ? nav_stock_historique(nav.liste, NAV_LISTE_MAX) : 0;
	if (page == P_TELECH) {
		nav.n_telech = nav_stock_telechargements(nav.telech, (int)(sizeof(nav.telech) / sizeof(nav.telech[0])));
		nav.telech_change = false;
	}
}

void nav_telechargements_relire(void)
{
	charger_liste(P_TELECH);
}

static void aller_liste(int page)
{
	nav.menu = M_AUCUN;
	charger_liste(page);
	zmc_go(page, 1);
}

/* ---------------- les menus ---------------- */

void nav_menu_cercle(int rang)
{
	struct nav_onglet *t = nav_courant();
	nav.menu = M_AUCUN;
	switch (rang) {
	case 0:
		zmc_go(t && t->prive ? P_PRIVES : P_ONGLETS, 1);
		break;
	case 1:
		if (t && t->vue && !t->prive) {
			nav_stock_favori_basculer(vueweb_adresse(t->vue), vueweb_titre(t->vue), (int64_t)time(NULL));
			zmc_haptic("tap");
		}
		break;
	case 3:
		if (t && t->vue)
			vueweb_recharger(t->vue);
		break;
	default:
		break;
	}
	zmc_redraw();
}

void nav_menu_choisir(int ligne)
{
	int menu = nav.menu;
	nav.menu = M_AUCUN;
	if (menu == M_PAGE || menu == M_ONGLETS) {
		static const int page_vers[] = { 0, 1, 2, 3, 4, 5, 6, 7 }, onglets_vers[] = { 2, 3, 4, 7 };
		int choix = menu == M_PAGE ? page_vers[ligne & 7] : onglets_vers[ligne & 3];
		struct nav_onglet *t = nav_courant();
		switch (choix) {
		case 0: nav_onglet_neuf(false); if (zmc.page != P_PAGE) zmc_go(P_PAGE, -1); break;
		case 1: nav_onglet_neuf(true); if (zmc.page != P_PAGE) zmc_go(P_PAGE, -1); break;
		case 2: aller_liste(P_FAVORIS); break;
		case 3: aller_liste(P_HISTORIQUE); break;
		case 4: aller_liste(P_TELECH); break;
		case 5:
			nav.recherche = true;
			nav.mots[0] = 0;
			nav.trouves = 0;
			if (!nav.rendu) {
				zmc_keyboard_kind(ZMC_KIND_TEXT);
				zmc_keyboard(true);
				zmc_osk_box((int)bas_de_la_barre());
			}
			break;
		case 6:
			nav.ordinateur = !nav.ordinateur;
			if (t && t->vue) {
				vueweb_version_ordinateur(t->vue, nav.ordinateur);
				vueweb_recharger(t->vue);
			}
			break;
		case 7: zmc_go(P_REGLAGES, 1); break;
		}
	} else if (menu == M_EFFACER) {
		if (ligne == 0 || ligne == 2)
			nav_stock_effacer_historique();
		if (ligne == 1 || ligne == 2)
			vueweb_effacer_donnees();
		zmc_haptic("tap");
	} else if (menu == M_LIGNE && nav.ligne_tenue >= 0 && nav.ligne_tenue < nav.n_liste) {
		const struct nav_ligne *e = &nav.liste[nav.ligne_tenue];
		if (ligne == 0) {
			char a[NAV_ADRESSE_MAX];
			snprintf(a, sizeof(a), "%s", e->adresse);
			nav_onglet_neuf(false);
			nav_aller(a);
			zmc_go(P_PAGE, -1);
		} else {
			if (zmc.page == P_FAVORIS)
				nav_stock_favori_basculer(e->adresse, e->titre, 0);	/* il y est : retiré */
			else
				nav_stock_retirer_page(e->adresse);
			charger_liste(zmc.page);
		}
	}
	zmc_redraw();
}

/* ---------------- struct zmc_app ---------------- */

static double render(cairo_t *cr, int page)
{
	double h;
	switch (page) {
	case P_PAGE: h = nav_page_web(cr); break;
	case P_ONGLETS: h = nav_page_onglets(cr, false); break;
	case P_PRIVES: h = nav_page_onglets(cr, true); break;
	case P_REGLAGES: h = nav_page_reglages(cr); break;
	case P_MOTEURS: h = nav_page_moteurs(cr); break;
	default: h = nav_page_liste(cr, page); break;
	}
	if (nav.menu != M_AUCUN && page == zmc.page)
		nav_menu_dessiner(cr, page);
	return h;
}

static void activate(int action, int arg)
{
	struct nav_onglet *t = nav_courant();
	int r;
	switch (action) {
	case A_BARRE_ADRESSE: nav_saisie_debut(); break;
	case A_BARRE_EFFACER:
		if (nav.tout_choisi) {
			nav.tout_choisi = false;	/* second toucher : le curseur au bout */
			nav_suggestions();
		}
		break;
	case A_BARRE_ANNULER: nav_saisie_fin(); break;
	case A_BARRE_ONGLETS:
		nav_saisie_fin();
		zmc_go(t && t->prive ? P_PRIVES : P_ONGLETS, 1);
		break;
	case A_BARRE_PLUS:
		nav.menu = M_PAGE;
		zc_menu_monter();
		break;
	case A_SUGGESTION: {
		char a[NAV_ADRESSE_MAX];
		snprintf(a, sizeof(a), "%s", arg >= 0 && arg < nav.n_sugg ? nav.sugg[arg].adresse : nav.texte);
		nav_saisie_fin();
		nav_aller(a);
		break;
	}
	case A_FAVORI_ACCUEIL: {
		struct nav_ligne f[6];
		if (arg >= 0 && arg < nav_stock_favoris(f, 6))
			nav_aller(f[arg].adresse);
		break;
	}
	case A_PRECEDENT: if (t && t->vue) vueweb_precedent(t->vue); break;
	case A_SUIVANT: if (t && t->vue) vueweb_suivant(t->vue); break;
	case A_RECHARGER: if (t && t->vue) vueweb_recharger(t->vue); break;
	case A_MENU_CERCLE: nav_menu_cercle(arg); break;
	case A_MENU_LIGNE: nav_menu_choisir(arg); break;
	case A_MENU_FERMER: nav.menu = M_AUCUN; break;
	case A_CHERCHE_PRECEDENT:
	case A_CHERCHE_SUIVANT:
		if (t && t->vue && nav.mots[0])
			nav.trouves = vueweb_chercher(t->vue, nav.mots, action == A_CHERCHE_PRECEDENT);
		break;
	case A_CHERCHE_FIN:
		nav.recherche = false;
		if (t && t->vue)
			vueweb_chercher_fin(t->vue);
		if (!nav.rendu)
			zmc_keyboard(false);
		break;
	case A_ONGLET_MONTRER:
		if ((r = nav_onglet_par_id(&nav.o, arg)) >= 0) {
			if (nav.champ_web && !nav.rendu)
				zmc_keyboard(false);	/* le champ reste dans l'onglet quitté */
			nav.champ_web = false;
			nav_montrer_onglet(r);
			if (zmc.page != P_PAGE)
				zmc_go(P_PAGE, -1);	/* la bande de la tablette est sur la page même */
		}
		break;
	case A_ONGLET_FERMER:
		if ((r = nav_onglet_par_id(&nav.o, arg)) >= 0)
			nav_fermer_onglet(r);
		break;
	case A_ONGLET_NOUVEAU:
	case A_ONGLET_PRIVE:
		nav_onglet_neuf(action == A_ONGLET_PRIVE);
		if (zmc.page != P_PAGE)
			zmc_go(P_PAGE, -1);
		nav_saisie_debut();	/* un onglet neuf attend une adresse */
		break;
	case A_ONGLETS_TOUS: fermer_tous(zmc.page == P_PRIVES); break;
	case A_ONGLETS_PLUS:
		nav.menu = M_ONGLETS;
		zc_menu_monter();
		break;
	case A_LIGNE_OUVRIR:
		if (arg >= 0 && arg < nav.n_liste) {
			char a[NAV_ADRESSE_MAX];
			snprintf(a, sizeof(a), "%s", nav.liste[arg].adresse);
			if (!nav_courant() || nav_courant()->prive)
				nav_onglet_neuf(false);	/* jamais une page de l'historique dans un onglet privé */
			nav_aller(a);
			zmc_go(P_PAGE, -1);
		}
		break;
	case A_TELECH_TOUCHE:
		/* un fichier fini : dans l'appli qui convient (Fichiers, Galerie…) */
		if (arg >= 0 && arg < nav.n_telech && nav.telech[arg].etat == VW_TELECH_FINI && !nav.rendu)
			zc_ouvrir(nav.telech[arg].chemin);
		break;
	default:
		if (action >= A_REG_MOTEUR)
			nav_action_reglage(action, arg);
		return;
	}
	zmc_redraw();
}

static bool hold(int action, int arg)
{
	if (action != A_LIGNE_OUVRIR || arg < 0 || arg >= nav.n_liste)
		return false;
	nav.ligne_tenue = arg;
	nav.menu = M_LIGNE;
	zc_menu_monter();
	zmc_redraw();
	return true;
}

static bool back(void)
{
	struct nav_onglet *t = nav_courant();
	if (nav.menu != M_AUCUN) {
		nav.menu = M_AUCUN;
		zmc_redraw();
		return true;
	}
	switch (zmc.page) {
	case P_PAGE:
		if (nav.saisie || nav.recherche) {
			activate(nav.saisie ? A_BARRE_ANNULER : A_CHERCHE_FIN, 0);
			return true;
		}
		if (t && t->vue && vueweb_peut_reculer(t->vue)) {
			vueweb_precedent(t->vue);
			return true;
		}
		return false;
	case P_MOTEURS:
		zmc_go(P_REGLAGES, -1);
		return true;
	default:
		zmc_go(P_PAGE, -1);
		return true;
	}
}

static void arrived(int page)
{
	if (page == P_PAGE && nav.o.courant >= 0)
		faire_vivre(nav.o.courant);
	else
		for (int i = 0; i < nav.o.n; i++)
			if (nav.o.t[i].vue)
				vueweb_visible(nav.o.t[i].vue, false);
}

static void overlay(int page)
{
	struct nav_onglet *t = nav_courant();
	/* la page par le GPU, sauf quand l'interface est par-dessus (suggestions,
	 * menu) ou que la page d'erreur est à sa place */
	if (page == P_PAGE && t && t->vue && nav.menu == M_AUCUN && !nav.saisie &&
	    vueweb_erreur(t->vue) == VW_ERREUR_AUCUNE)
		vueweb_presenter(t->vue);
}

static bool touch(int phase, int id, double x, double y, uint32_t temps)
{
	struct nav_onglet *t = nav_courant();
	double zx, zy, zl, zh;
	if (zmc.page != P_PAGE || nav.menu != M_AUCUN || nav.saisie || !t || !t->vue || !t->adresse[0] ||
	    vueweb_erreur(t->vue) != VW_ERREUR_AUCUNE)
		return false;	/* (la page d'erreur est à nous : ses boutons au cœur) */
	nav_zone_web(&zx, &zy, &zl, &zh);
	if (phase == 0 && (y < zy || y >= zy + zh))
		return false;	/* la barre : au cœur */
	return vueweb_toucher(t->vue, phase, id, x, y, temps);
}

static void resized(void)
{
	nav_vignettes_oublier();
}

const struct zmc_app nav_appli = {
	.app_id = "ztnavigateur", .title = "Browser", .caps = "BROWSER",
	.render = render, .activate = activate, .back = back, .hold = hold, .text = taper,
	.arrived = arrived, .overlay = overlay, .touch = touch, .footer = nav_pied,
	.resized = resized, .safe_area = false,
};

/* ---------------- lancement ---------------- */

void nav_init(const char *base)
{
	zc_init(NAV_APPLI);
	zt_lang_add(ZT_FR, FR, sizeof(FR) / sizeof(FR[0]));
	zt_lang_add(ZT_DE, DE, sizeof(DE) / sizeof(DE[0]));
	nav_onglets_init(&nav.o);
	nav.ligne_tenue = -1;
	nav_stock_ouvrir(base);
	nav_stock_reglages_lire(&nav.r);
	vueweb_appliquer(&nav.r);
	vueweb_suivre_telechargements(vw_telech);
	nav_stock_telech_interrompus();	/* ceux d'une session précédente ne reprendront pas */
	if (nav.r.historique_jours > 0)
		nav_stock_purger((int64_t)time(NULL) - (int64_t)nav.r.historique_jours * 86400);
	else
		nav_stock_effacer_historique();
}

void nav_demarrer(const char *adresse)
{
	if (nav.r.demarrage == NAV_DEMARRAGE_SESSION)
		nav_stock_session_lire(&nav.o);
	if (adresse && adresse[0]) {
		nav_onglet_neuf(false);
		nav_aller(adresse);
	} else if (nav.o.n == 0) {
		nav_onglet_neuf(false);
	} else {
		faire_vivre(nav.o.courant >= 0 ? nav.o.courant : 0);
	}
}

void nav_fin(void)
{
	for (int i = 0; i < nav.o.n; i++)
		if (nav.o.t[i].vue && !nav.o.t[i].prive)
			decharger(&nav.o.t[i]);	/* l'état de chaque onglet va dans la session */
	session_ecrire();
	for (int i = 0; i < nav.o.n; i++)
		liberer(&nav.o.t[i]);
	nav.o.n = 0;
	nav_stock_fermer();
}

int nav_page_par_nom(const char *nom)
{
	static const char *const noms[P_NOMBRE] = {
		"page", "onglets", "prives", "reglages", "moteurs", "favoris", "historique", "telechargements",
	};
	for (int i = 0; i < P_NOMBRE; i++)
		if (!strcmp(nom, noms[i]))
			return i;
	return -1;
}

/* les données d'exemple des rendus : trois onglets, des favoris, un historique */
void nav_exemple(void)
{
	static const char *const pages[][2] = {
		{ "https://ztos.online/", "ztOS" },
		{ "https://meteo.example/laval", "Météo · Laval" },
		{ "https://fr.wikipedia.org/wiki/Windows_Phone", "Wikipédia" },
		{ "http://192.168.1.1/", "Box" },
	};
	int64_t t = (int64_t)time(NULL);
	for (int i = 0; i < 4; i++)
		nav_stock_visite(pages[i][0], pages[i][1], t - 3600 * (i * 9 + 1));
	if (!nav_stock_est_favori(pages[0][0]))
		nav_stock_favori_basculer(pages[0][0], pages[0][1], t);
	if (!nav_stock_est_favori(pages[2][0]))
		nav_stock_favori_basculer(pages[2][0], pages[2][1], t);
	for (int i = nav.o.n - 1; i >= 0; i--)
		nav_fermer_onglet(i);
	for (int i = 0; i < 3; i++) {
		nav_onglet_neuf(false);
		nav_aller(pages[i][0]);
	}
	nav_montrer_onglet(0);
	nav.menu = M_AUCUN;
	nav.saisie = false;
	nav.recherche = false;
}

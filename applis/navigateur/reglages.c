// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/navigateur : les paramètres (maquette B24) et le choix du
 * moteur de recherche. Chaque changement est écrit dans la base et donné au
 * moteur web aussitôt.
 * Valeurs par défaut : recommandations de l'étude (questions 1 à 9), prises
 * en attendant la réponse de x13alx (fichier « prêt » du shell 26).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>

#include "nav-ui.h"

static const char *demarrage(int d) { return d == NAV_DEMARRAGE_VIERGE ? "new tab" : "last session"; }

static const char *barre(int b)
{
	return b == NAV_BARRE_HAUT ? "at the top" : b == NAV_BARRE_BAS ? "at the bottom" : "automatic";
}

double nav_page_reglages(cairo_t *cr)
{
	char texte[16];
	double y = zmc_header(cr, "settings");
	y = zmc_choice(cr, y, "search engine", nav_moteurs[nav.r.moteur].nom, A_REG_MOTEUR);
	y = zmc_switch(cr, y, "suggestions from the search engine", nav.r.suggestions_moteur, A_REG_SUGGESTIONS);
	y = zmc_choice(cr, y, "start page", demarrage(nav.r.demarrage), A_REG_DEMARRAGE);
	y = zmc_choice(cr, y, "address bar", barre(nav.r.barre), A_REG_BARRE);
	y = zmc_switch(cr, y, "block trackers", nav.r.pisteurs, A_REG_PISTEURS);
	y = zmc_switch(cr, y, "block ads", nav.r.publicites, A_REG_PUBS);
	y = zmc_switch(cr, y, "JavaScript", nav.r.javascript, A_REG_JAVASCRIPT);
	y = zmc_switch(cr, y, "ask for the mobile version", nav.r.mobile, A_REG_MOBILE);
	snprintf(texte, sizeof(texte), "%d %%", nav.r.texte);
	y = zmc_choice(cr, y, "text size", texte, A_REG_TEXTE);
	y = zmc_field(cr, y, "downloads", "Personal › Downloads");
	y = zmc_entry(cr, y, "clear history and cookies", NULL, A_REG_EFFACER, 0);
	return y + 16;
}

double nav_page_moteurs(cairo_t *cr)
{
	double y = zmc_header(cr, "search engine");
	for (int i = 0; i < nav_n_moteurs; i++)
		y = zmc_entry(cr, y, nav_moteurs[i].nom, i == nav.r.moteur ? "in use" : NULL, A_REG_MOTEUR_CHOIX, i);
	return y + 16;
}

void nav_action_reglage(int action, int arg)
{
	struct nav_reglages *r = &nav.r;
	switch (action) {
	case A_REG_MOTEUR:
		zmc_go(P_MOTEURS, 1);
		return;
	case A_REG_MOTEUR_CHOIX:
		if (arg >= 0 && arg < nav_n_moteurs)
			r->moteur = arg;
		zmc_go(P_REGLAGES, -1);
		break;
	case A_REG_SUGGESTIONS: r->suggestions_moteur = !r->suggestions_moteur; break;
	case A_REG_DEMARRAGE: r->demarrage = !r->demarrage; break;
	case A_REG_BARRE: r->barre = (r->barre + 1) % 3; break;
	case A_REG_PISTEURS: r->pisteurs = !r->pisteurs; break;
	case A_REG_PUBS: r->publicites = !r->publicites; break;
	case A_REG_JAVASCRIPT: r->javascript = !r->javascript; break;
	case A_REG_MOBILE: r->mobile = !r->mobile; break;
	case A_REG_TEXTE: r->texte = nav_texte_suivant(r->texte); break;
	case A_REG_EFFACER:
		nav.menu = M_EFFACER;
		zc_menu_monter();
		zmc_redraw();
		return;
	default:
		return;
	}
	if (!nav.rendu)
		nav_stock_reglages_ecrire(r);
	vueweb_appliquer(r);
	zmc_redraw();
}

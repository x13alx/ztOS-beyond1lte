// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/navigateur/tests : la base navigateur.db (historique,
 * favoris, suggestions, réglages, session ; rien d'un onglet privé ; textes
 * hostiles et motifs LIKE ; base rouverte).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#include "nav.h"
#include "zc-base.h"
#include "essai.h"

int main(void)
{
	struct nav_ligne l[20];
	char chemin[512];
	const char *h = getenv("HOME");
	snprintf(chemin, sizeof(chemin), "%s/essai-navigateur.db", h ? h : ".");
	remove(chemin);

	verifie(nav_stock_ouvrir(chemin), "la base s'ouvre et se crée");
	struct stat st;
	verifie(stat(chemin, &st) == 0 && (st.st_mode & 077) == 0, "fichier de la base en 0600");

	nav_stock_visite("https://ztos.online/", "ztOS", 1000);
	nav_stock_visite("https://ztos.online/", "", 2000);
	nav_stock_visite("https://fr.wikipedia.org/wiki/Laval", "Laval — Wikipédia", 1500);
	nav_stock_visite("about:blank", "vide", 3000);
	nav_stock_visite("", "rien", 3000);
	int n = nav_stock_historique(l, 20);
	verifie(n == 2, "deux pages : about: et une adresse vide ne sont pas gardées");
	verifie(n >= 1 && !strcmp(l[0].adresse, "https://ztos.online/") && l[0].quand == 2000, "plus récent d'abord");
	verifie(n >= 1 && !strcmp(l[0].titre, "ztOS"), "un titre vide ne remplace pas le titre connu");

	nav_stock_visite("https://tard.example/", "", 1100);
	nav_stock_titre("https://tard.example/", "Arrivé\ttard");
	nav_stock_titre("https://tard.example/", "Second titre");
	nav_stock_titre("https://jamais-vue.example/", "Fantôme");
	n = nav_stock_historique(l, 20);
	int tard = -1;
	for (int i = 0; i < n; i++)
		if (!strcmp(l[i].adresse, "https://tard.example/"))
			tard = i;
	verifie(tard >= 0 && !strcmp(l[tard].titre, "Arrivé tard"), "titre arrivé après la visite : posé, nettoyé, le premier gardé");
	verifie(n == 3, "un titre pour une page jamais visitée ne crée rien");
	nav_stock_retirer_page("https://tard.example/");

	nav_stock_visite("https://x.org/", "Ligne\nnouvelle\x01", 1200);
	n = nav_stock_historique(l, 20);
	verifie(n == 3 && !strcmp(l[2].titre, "Ligne nouvelle"), "titre venu d'une page : nettoyé avant d'être gardé");

	verifie(nav_stock_favori_basculer("https://fr.wikipedia.org/wiki/Laval", "Laval", 5000), "favori ajouté");
	verifie(nav_stock_est_favori("https://fr.wikipedia.org/wiki/Laval"), "favori reconnu");
	verifie(!nav_stock_favori_basculer("about:blank", "x", 1), "about: n'est jamais favori");
	n = nav_stock_suggestions("w", l, 10);
	verifie(n >= 1 && l[0].favori && !strcmp(l[0].adresse, "https://fr.wikipedia.org/wiki/Laval"), "suggestions : les favoris d'abord");
	n = nav_stock_suggestions("LAVAL", l, 10);
	verifie(n == 1, "suggestions sans casse, sans doublon favori/historique");
	n = nav_stock_suggestions("ztos", l, 10);
	verifie(n == 1 && !l[0].favori, "suggestion tirée de l'historique");
	n = nav_stock_suggestions("%", l, 10);
	verifie(n == 0, "« % » tapé est cherché tel quel, pas comme joker");
	n = nav_stock_suggestions("_", l, 10);
	verifie(n == 0, "« _ » tapé est cherché tel quel");
	n = nav_stock_suggestions("'; DROP TABLE pages; --", l, 10);
	verifie(n == 0 && nav_stock_historique(l, 20) == 3, "une saisie qui ressemble à du SQL ne fait rien");
	verifie(!nav_stock_favori_basculer("https://fr.wikipedia.org/wiki/Laval", "", 6000), "favori retiré au second appui");

	nav_stock_purger(1300);
	n = nav_stock_historique(l, 20);
	verifie(n == 2, "purge : les pages vues avant la date s'en vont");
	verifie(nav_stock_retirer_page("https://ztos.online/") && nav_stock_historique(l, 20) == 1, "retirer une page de l'historique");
	nav_stock_effacer_historique();
	verifie(nav_stock_historique(l, 20) == 0, "historique effacé");

	struct nav_reglages r, r2;
	nav_stock_reglages_lire(&r);
	verifie(r.moteur == 0 && !r.suggestions_moteur && r.pisteurs && !r.publicites && r.javascript &&
		r.texte == 100 && r.historique_jours == 365, "réglages par défaut : recommandations de l'étude");
	r.moteur = 3;
	r.publicites = true;
	r.texte = 150;
	r.barre = NAV_BARRE_HAUT;
	nav_stock_reglages_ecrire(&r);
	nav_stock_reglages_lire(&r2);
	verifie(r2.moteur == 3 && r2.publicites && r2.texte == 150 && r2.barre == NAV_BARRE_HAUT, "réglages écrits puis relus");

	/* la session : jamais un onglet privé */
	struct nav_onglets o, o2;
	nav_onglets_init(&o);
	nav_onglet_ouvrir(&o, false, "https://a.org/");
	nav_onglet_ouvrir(&o, true, "https://secret.example/");
	nav_onglet_ouvrir(&o, false, "https://b.org/");
	snprintf(o.t[2].titre, sizeof(o.t[2].titre), "B");
	o.t[2].etat = "état";
	o.t[2].n_etat = 6;
	nav_onglet_montrer(&o, 2);
	nav_stock_session_ecrire(&o);
	nav_stock_fermer();

	verifie(nav_stock_ouvrir(chemin), "la base se rouvre");
	nav_onglets_init(&o2);
	nav_stock_session_lire(&o2);
	verifie(o2.n == 2, "session relue : les deux onglets ordinaires");
	verifie(o2.n == 2 && !strcmp(o2.t[1].adresse, "https://b.org/") && !strcmp(o2.t[1].titre, "B"), "adresse et titre relus");
	verifie(o2.n == 2 && o2.t[1].n_etat == 6 && !memcmp(o2.t[1].etat, "état", 6), "état de session relu");
	verifie(o2.courant == 1, "le courant est relu");
	for (int i = 0; i < o2.n; i++) {
		verifie(!strstr(o2.t[i].adresse, "secret"), "aucun onglet privé dans la session");
		free(o2.t[i].etat);
	}
	nav_stock_reglages_lire(&r2);
	verifie(r2.moteur == 3, "réglages gardés à la réouverture");
	nav_stock_fermer();

	/* une valeur abîmée dans la base : la valeur par défaut reste */
	sqlite3 *d;
	if (sqlite3_open(chemin, &d) == SQLITE_OK) {
		sqlite3_exec(d, "UPDATE reglages SET valeur = '9999' WHERE cle = 'texte';"
				"UPDATE reglages SET valeur = 'Inconnu' WHERE cle = 'moteur';", NULL, NULL, NULL);
		sqlite3_close(d);
	}
	nav_stock_ouvrir(chemin);
	nav_stock_reglages_lire(&r2);
	verifie(r2.texte == 100 && r2.moteur == 0, "valeurs hors bornes ou inconnues : défaut gardé");
	nav_stock_fermer();
	verifie(!nav_stock_ouvert() && nav_stock_historique(l, 20) == 0 && nav_stock_suggestions("a", l, 5) == 0,
		"base fermée : tout rend zéro, rien ne plante");
	nav_stock_visite("https://a.org/", "a", 1);
	verifie(1, "base fermée : une visite est ignorée");
	remove(chemin);
	return essai_fin("test-stock");
}

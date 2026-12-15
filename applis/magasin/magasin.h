// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Store : ce que main.c, magasin.c, ecran.c et les tests partagent.
// L'appli sur ZrnMetroCore, au-dessus du modèle (zm-catalogue) et des
// travaux par libflatpak (zm-travaux). Étude : etude-06-logiciels-magasin.md,
// 7.1 ; Q1 par utilisateur, Q3 liste à nous (le filtre), Q4 rien ne part seul.
#ifndef MAGASIN_H
#define MAGASIN_H

#include <cairo.h>
#include <stdbool.h>

#include "zc.h"
#include "zm-catalogue.h"
#include "zm-travaux.h"

/* Les pages : trois onglets, puis le détail d'une appli. */
enum { P_CATALOGUE, P_INSTALLEES, P_RECHERCHE, P_DETAIL, P_N };
#define N_ONGLETS 3

enum {
	A_ONGLET = 1, A_LIGNE, A_INSTALLER, A_OUVRIR, A_METTRE_A_JOUR, A_RETIRER, A_ACTUALISER,
	A_CHERCHER, A_ANNULER, A_SAISIE, A_MENU_LIGNE, A_MENU_FERMER,
};

#define MAJ_MAX ZM_MAJ_MAX
#define RESULTATS_MAX 64

struct magasin {
	/* où : l'installation (NULL : celle de l'utilisateur), le dépôt, les
	 * fichiers livrés par l'image (filtre, .flatpakrepo) */
	char *installation;
	char depot[64];
	char partage[1024];
	bool disponible;		/* le dépôt est là (Flatpak présent) */
	struct zm_filtre filtre;
	struct zm_catalogue cat;
	cairo_surface_t **icones;	/* une par appli du catalogue, ou NULL */
	char **installees;
	int n_installees;
	char maj[MAJ_MAX][256];		/* les applis qui ont une mise à jour */
	int n_maj;
	bool maj_cherchees;
	/* le travail en cours */
	struct zm_travaux *travaux;
	struct zm_avance avance;
	bool travail;
	char message[512];
	/* le garde-fou du réseau (catalogue, recherche des mises à jour) : la
	 * dernière avancée vue, et si le travail a été coupé faute de réponse */
	int64_t vu_ms;
	int vu_pourcent, vu_operation;
	unsigned vu_vie;
	bool sans_reponse;
	/* l'appli lancée depuis la fiche, le temps qu'elle s'ouvre (retour de
	 * x13alx : Brave met 22 s sans rien montrer) ; vide sinon */
	char demarre[256];
	int64_t demarre_ms;
	/* pages */
	int liste[RESULTATS_MAX * 8];	/* les indices montrés par la page de liste */
	int n_liste;
	int choisi;			/* l'appli du détail, indice dans cat */
	char mots[128];
	bool saisie;
	bool menu_retirer;
	unsigned revision;
};

extern struct magasin mg;
extern const struct zmc_app magasin_appli;

/* magasin.c */
void magasin_langues(void);		/* les tables du Store (une fois) */
const char *magasin_partage(void);	/* les fichiers livrés par l'image (ZM_PARTAGE pour les essais) */
const char *magasin_depot(void);	/* le dépôt du Store : flathub (ZM_DEPOT pour les essais) */
/* Recompose le filtre de `depot` (celui du système, plus les applis de
 * l'utilisateur, zm-liste.h) et l'applique au dépôt Flatpak de l'utilisateur,
 * en l'ajoutant s'il manque (sans réseau). `filtre` (facultatif) reçoit le
 * chemin du filtre mis en place. Rend 0, ENXIO (rien de livré) ou un errno. */
int magasin_applique_filtre(const char *installation, const char *depot, char *filtre, size_t n);
void magasin_init(void);		/* lit ZM_INSTALLATION, ZM_DEPOT, ZM_PARTAGE (essais) */
void magasin_fin(void);
/* Mode d'exemple pour les visuels (ztstore --render PAGE FICHIER --exemple) :
 * un catalogue inventé en mémoire, sans dépôt, sans Flatpak, sans travail. */
void magasin_exemple(void);
void magasin_recharge(void);		/* catalogue, icônes, installées */
void magasin_page(int page);		/* remplit mg.liste pour une page de liste */
bool magasin_installee(const char *id);
bool magasin_a_maj(const char *id);
void magasin_recolte(void);		/* le fil de travail a parlé */
/* Le garde-fou du réseau (retour de x13alx du 2026-12-14 : en 4G, « chargement
 * du catalogue 0 % » pendant des minutes). Pendant un chargement du catalogue
 * ou une recherche de mises à jour, sans aucune avancée depuis
 * MAGASIN_SANS_REPONSE_MS : le message dit la raison et propose de réessayer,
 * et le travail est annulé. Appelé chaque seconde avec l'heure monotone en
 * ms ; rend vrai s'il vient de couper. Jamais pour une installation, une mise
 * à jour ou un retrait (une installation lente n'est pas coupée). */
#define MAGASIN_SANS_REPONSE_MS 20000
bool magasin_veille_reseau(int64_t maintenant_ms);
/* « lancer » : le bouton dit « démarrage… » et un message dit que l'appli
 * démarre, jusqu'au premier toucher dans le Store ou MAGASIN_DEMARRAGE_MS
 * (le Store ne voit pas arriver la fenêtre d'une autre appli). Appelé chaque
 * seconde ; rend vrai s'il vient d'effacer l'état. */
#define MAGASIN_DEMARRAGE_MS 30000
bool magasin_veille_demarrage(int64_t maintenant_ms);
const char *magasin_titre(int page);

/* commande.c : « ztstore autoriser ID », « ztstore retirer ID », « ztstore
 * depot ajouter NOM ADRESSE », « ztstore depot retirer NOM », « ztstore
 * liste ». Rend le code de sortie, ou -1 si argv n'est pas une commande. */
int magasin_commande(int argc, char **argv);

/* ecran.c */
double magasin_render(cairo_t *cr, int page);
double magasin_footer(cairo_t *cr, int page);

#endif

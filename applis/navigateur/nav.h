// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/navigateur : ce que les fichiers du Navigateur partagent
 * (ligne 6.9 de la 0.6, maquette B24).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Découpage (étude etude-06-navigateur.md, section 3) :
 *   adresse.c   ce qu'on tape devient une adresse ou une recherche ; moteurs
 *   onglets.c   les onglets : ouverture, fermeture, lesquels garder vivants
 *   stock.c     la base navigateur.db : historique, favoris, session, réglages
 *   vueweb.h    l'interface étroite vers le moteur web (vueweb-*.c)
 *   pages.c     les pages : la page web et sa barre, onglets, menu, listes
 *   reglages.c  la page des paramètres
 *   navigateur.c le cycle de vie, les actions, le doigt, le clavier
 * Les trois premiers ne dépendent ni du cœur ni de cairo : essayés seuls.
 *
 * Rien ne tourne quand rien ne bouge : aucune minuterie à nous ; une page
 * inerte ne réveille rien (l'image vient du moteur, quand elle change).
 */
#ifndef NAV_H
#define NAV_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define NAV_APPLI	"navigateur"	/* ~/.local/share/ztos/navigateur/ */
#define NAV_MAX_ONGLETS	24		/* ouverts en tout, privés compris */
#define NAV_VIVANTS	3		/* gardés en mémoire (question 5 de l'étude) */
#define NAV_ADRESSE_MAX	2048
#define NAV_TITRE_MAX	256

/* ---------------- adresse.c ---------------- */

struct nav_moteur {
	const char *nom;		/* affiché tel quel (un nom propre) */
	const char *recherche;		/* « %s » : les mots, encodés */
	const char *suggestions;	/* idem ; NULL : pas de suggestions */
};
extern const struct nav_moteur nav_moteurs[];
extern const int nav_n_moteurs;
int nav_moteur_par_nom(const char *nom);	/* -1 si inconnu */

/* Ce qu'on a tapé dans la barre : une adresse (« ztos.online »,
 * « https://… », « localhost:8080 ») ou des mots à chercher. Écrit l'adresse
 * à ouvrir dans `sortie`. Faux : rien à ouvrir (vide, trop long). Les schémas
 * qui exécutent ou cachent du contenu (javascript:, data:, vbscript:, blob:)
 * ne sont jamais ouverts tels quels : ils deviennent une recherche. */
bool nav_adresse_de_saisie(const char *saisie, int moteur, char *sortie, size_t n);
/* Vrai si `saisie` serait ouverte comme une adresse (et non cherchée). */
bool nav_est_adresse(const char *saisie);
/* L'hôte à montrer dans la barre : « https://www.ztos.online/a?b » donne
 * « ztos.online ». Une adresse sans hôte (about:, file:) est rendue entière. */
void nav_hote(const char *adresse, char *sortie, size_t n);
bool nav_adresse_chiffree(const char *adresse);	/* https: */
/* Un lien que le navigateur ne charge pas, mais donne à une appli du
 * téléphone : « tel: » au clavier de Téléphone (jamais un appel direct),
 * « sms: » et « smsto: » à Messages. Écrit le numéro nettoyé dans `numero`
 * (chiffres, « + » en tête, « * » et « # » pour tel:, 3 à 21 chiffres) et
 * rend NAV_LIEN_TEL ou NAV_LIEN_SMS ; NAV_LIEN_AUCUN si ce n'en est pas un
 * ou si le numéro est illisible. */
enum { NAV_LIEN_AUCUN, NAV_LIEN_TEL, NAV_LIEN_SMS };
int nav_lien_externe(const char *adresse, char *numero, size_t n);
/* Le fichier où ranger un téléchargement : le nom proposé (par le site)
 * réduit à un nom de fichier sûr (pas de « / », pas de « . » en tête, pas de
 * caractère de contrôle, 200 octets au plus ; vide : « téléchargement »), dans
 * `dossier`, sans écraser un fichier existant (« nom (1).ext »). Faux si
 * aucun nom libre ne tient dans `sortie`. */
bool nav_chemin_telechargement(const char *dossier, const char *propose, char *sortie, size_t n);
/* Encode des mots pour une adresse de recherche (%XX, espace en +). */
bool nav_encoder(const char *mots, char *sortie, size_t n);
/* Un titre ou une adresse venus d'une page : caractères de contrôle et
 * retours à la ligne remplacés par une espace, UTF-8 invalide par « ? »,
 * coupé à `n` octets sans couper un caractère. */
void nav_nettoyer(char *sortie, size_t n, const char *texte);

/* ---------------- onglets.c ---------------- */

struct vueweb;
struct nav_onglet {
	int id;				/* stable tant que l'onglet est ouvert */
	bool prive;
	char adresse[NAV_ADRESSE_MAX];	/* "" : onglet neuf, notre page d'accueil */
	char titre[NAV_TITRE_MAX];
	struct vueweb *vue;		/* NULL : déchargé (restent l'adresse, le titre, l'état) */
	void *etat;			/* état de session du moteur, sérialisé */
	size_t n_etat;
	void *vignette;			/* cairo_surface_t, géré par pages.c */
	uint64_t vu;			/* dernière mise au premier plan (horloge logique) */
	bool son;			/* joue du son : jamais déchargé */
	bool telechargement;		/* télécharge : jamais déchargé */
};

struct nav_onglets {
	struct nav_onglet t[NAV_MAX_ONGLETS];
	int n;
	int courant;			/* -1 : aucun */
	uint64_t horloge;
	int prochain_id;
};

void nav_onglets_init(struct nav_onglets *o);
/* Ouvre un onglet à la fin et le rend courant ; rend son rang, -1 si plein. */
int nav_onglet_ouvrir(struct nav_onglets *o, bool prive, const char *adresse);
/* Ferme un onglet (rien n'est libéré ici : l'appelant a vidé vue, état et
 * vignette). Le courant passe au voisin de même sorte, à gauche d'abord. */
void nav_onglet_fermer(struct nav_onglets *o, int rang);
void nav_onglet_montrer(struct nav_onglets *o, int rang);
int nav_onglets_compte(const struct nav_onglets *o, bool prive);
/* Le rang du k-ième onglet de cette sorte, -1 s'il n'existe pas. */
int nav_onglet_de_sorte(const struct nav_onglets *o, bool prive, int k);
int nav_onglet_par_id(const struct nav_onglets *o, int id);
/* Ceux qu'il faut décharger pour n'en garder que `vivants` en mémoire : les
 * moins récemment vus, jamais le courant, jamais un qui joue ou télécharge.
 * Écrit leurs rangs dans `rangs` ; rend leur nombre. */
int nav_onglets_a_decharger(const struct nav_onglets *o, int vivants, int *rangs, int max);

/* ---------------- les réglages ---------------- */

enum { NAV_DEMARRAGE_SESSION, NAV_DEMARRAGE_VIERGE };
enum { NAV_BARRE_BAS, NAV_BARRE_HAUT, NAV_BARRE_AUTO };

struct nav_reglages {
	int moteur;			/* rang dans nav_moteurs */
	bool suggestions_moteur;	/* chaque frappe part chez le moteur (question 2 : non) */
	int demarrage;
	int barre;
	bool pisteurs;			/* bloquer les pisteurs (question 3 : oui) */
	bool publicites;		/* bloquer les publicités (question 3 : non) */
	bool javascript;
	bool mobile;			/* demander la version mobile */
	int texte;			/* taille du texte, en pour cent */
	int historique_jours;		/* 0 : ne rien garder (question 8 : 365) */
};
void nav_reglages_defaut(struct nav_reglages *r);
#define NAV_TEXTE_MIN	80
#define NAV_TEXTE_MAX	200
int nav_texte_suivant(int pour_cent);	/* 80, 90, 100, 110, 125, 150, 175, 200, puis 80 */

/* ---------------- stock.c ---------------- */

struct nav_ligne {
	char adresse[NAV_ADRESSE_MAX];
	char titre[NAV_TITRE_MAX];
	int64_t quand;			/* dernière visite, ou ajout d'un favori */
	bool favori;
};

/* NULL : ~/.local/share/ztos/navigateur/navigateur.db. Faux si la base ne
 * s'ouvre pas : le navigateur marche alors sans rien garder. */
bool nav_stock_ouvrir(const char *chemin);
void nav_stock_fermer(void);
bool nav_stock_ouvert(void);
/* Une visite finie (jamais pour un onglet privé : l'appelant le sait, et
 * nav_stock_visite refuse une adresse vide ou about:). */
void nav_stock_visite(const char *adresse, const char *titre, int64_t quand);
/* Le titre d'une page déjà visitée, arrivé après la fin du chargement (WebKit
 * le donne souvent après) : posé seulement s'il n'y en avait pas ; aucune
 * visite comptée. */
void nav_stock_titre(const char *adresse, const char *titre);
bool nav_stock_est_favori(const char *adresse);
/* Ajoute, ou retire s'il y est ; rend vrai s'il est favori après. */
bool nav_stock_favori_basculer(const char *adresse, const char *titre, int64_t quand);
/* Favoris puis historique, sans doublon, dont l'adresse ou le titre
 * contient `saisie` (sans casse) ; les plus visités d'abord. */
int nav_stock_suggestions(const char *saisie, struct nav_ligne *l, int max);
int nav_stock_historique(struct nav_ligne *l, int max);	/* plus récent d'abord */
int nav_stock_favoris(struct nav_ligne *l, int max);
bool nav_stock_retirer_page(const char *adresse);
/* Efface les visites plus anciennes que `avant` (secondes Unix). */
void nav_stock_purger(int64_t avant);
void nav_stock_effacer_historique(void);
void nav_stock_reglages_lire(struct nav_reglages *r);
void nav_stock_reglages_ecrire(const struct nav_reglages *r);
/* Les téléchargements (table « telechargements » ; jamais ceux d'un onglet
 * privé). etat : 0 en cours, 1 fini, 2 échec, 3 annulé. */
struct nav_telech {
	int64_t id;
	char adresse[NAV_ADRESSE_MAX];
	char chemin[1024];
	uint64_t recu, total;
	int etat;
	int64_t debut, fin;
};
int64_t nav_stock_telech_debut(const char *adresse, const char *chemin, int64_t quand);	/* 0 : pas noté */
void nav_stock_telech_maj(int64_t id, uint64_t recu, uint64_t total, int etat, int64_t fin);
int nav_stock_telechargements(struct nav_telech *t, int max);	/* plus récent d'abord */
void nav_stock_telech_interrompus(void);	/* au lancement : « en cours » d'avant -> échec */
/* La session : les onglets ordinaires seulement (adresse, titre, état). */
void nav_stock_session_ecrire(const struct nav_onglets *o);
void nav_stock_session_lire(struct nav_onglets *o);

#endif

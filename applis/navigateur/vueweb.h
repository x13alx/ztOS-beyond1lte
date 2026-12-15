// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/navigateur : l'interface étroite entre l'interface du
 * Navigateur et le moteur web (étude, 3.1 ; idée de l'amont : webview.h,
 * réécrite). Une struct vueweb par onglet vivant.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Deux réalisations, une seule liée au programme :
 *   vueweb-factice.c  sans moteur : pages inventées, dessinées par cairo ;
 *                     pour le banc, les rendus et les essais de l'interface ;
 *   vueweb-wpe.c      WPE WebKit 2.54 par WPEPlatform (lot N1 de l'étude),
 *                     écrit après le résultat de l'essai de faisabilité.
 * Le moteur ne parle à l'interface que par les rappels ci-dessous ; il ne
 * dessine ni barre ni menu, ne lit pas la base, n'arme aucune minuterie.
 */
#ifndef VUEWEB_H
#define VUEWEB_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <cairo.h>

#include "nav.h"

struct vueweb;

enum vueweb_surete {
	VW_SANS_CHIFFRE,	/* http:, ou rien de chargé */
	VW_CHIFFRE,		/* https:, certificat accepté, rien de mêlé */
	VW_MELANGE,		/* https:, mais du contenu en clair dans la page */
	VW_CERTIFICAT_REFUSE,	/* https:, certificat refusé : la page n'est pas montrée */
};

struct vueweb_rappels {
	/* titre, adresse, avancement ou sûreté ont changé : les relire */
	void (*change)(struct vueweb *v, void *donnee);
	/* une image neuve est prête (la page a changé à l'écran) */
	void (*image)(struct vueweb *v, void *donnee);
	/* un chargement est fini ; reussi faux : erreur réseau ou certificat */
	void (*fini)(struct vueweb *v, bool reussi, void *donnee);
	/* un lien que le moteur ne charge pas (tel:, sms:, smsto:), suivi par un
	 * geste de la personne : à donner à l'appli qui convient. Une page qui
	 * en ouvre un seule (sans toucher) n'arrive jamais ici. */
	void (*externe)(struct vueweb *v, const char *adresse, void *donnee);
	/* un champ de la page prend le clavier (actif) ou le rend ; `bas` : le
	 * bas de son curseur, en points depuis le haut de la vue (-1 : inconnu) ;
	 * `genre` : ce que le champ attend (VW_SAISIE_*). Rappelé aussi quand le
	 * curseur change de ligne. (Suite de 21 h 05, point 1 : la saisie dans
	 * une page.) */
	void (*saisie)(struct vueweb *v, bool actif, double bas, int genre, void *donnee);
};

/* ce qu'un champ attend, pour le clavier de ztMETRO */
enum { VW_SAISIE_TEXTE, VW_SAISIE_CHIFFRES, VW_SAISIE_TELEPHONE };

/* Une page qui n'a pas pu s'afficher (suite de 21 h 05, point 5) : l'appli
 * montre sa propre page d'erreur, avec « réessayer ». */
enum vueweb_erreur {
	VW_ERREUR_AUCUNE,
	VW_ERREUR_DELAI,	/* rien reçu en NAV_DELAI_S secondes : arrêtée */
	VW_ERREUR_RESEAU,	/* pas de réseau, hôte introuvable, connexion refusée */
	VW_ERREUR_CERTIFICAT,	/* certificat refusé */
	VW_ERREUR_PROCESSUS,	/* le processus de la page s'est arrêté */
};
#define NAV_DELAI_S	20	/* au-delà, une page qui ne répond pas est arrêtée */
enum vueweb_erreur vueweb_erreur(const struct vueweb *v);

/* Les téléchargements : un seul suivi pour toutes les vues (un
 * téléchargement survit à son onglet). */
enum { VW_TELECH_EN_COURS, VW_TELECH_FINI, VW_TELECH_ECHEC, VW_TELECH_ANNULE };
struct vueweb_telech {
	int id;			/* propre à ce lancement du navigateur */
	bool prive;		/* lancé depuis un onglet privé : rien dans la base */
	const char *adresse;	/* d'où il vient */
	const char *chemin;	/* où il va ("" tant qu'il n'est pas choisi) */
	uint64_t recu, total;	/* octets ; total 0 : inconnu */
	int etat;
};
void vueweb_suivre_telechargements(void (*suivi)(const struct vueweb_telech *t));
void vueweb_annuler_telechargement(int id);

/* `privee` : une session sans rien sur disque, commune aux onglets privés,
 * détruite avec la dernière vue privée (question 6 de l'étude). */
struct vueweb *vueweb_creer(bool privee, const struct vueweb_rappels *r, void *donnee);
void vueweb_detruire(struct vueweb *v);

void vueweb_charger(struct vueweb *v, const char *adresse);
void vueweb_recharger(struct vueweb *v);
void vueweb_arreter(struct vueweb *v);
void vueweb_precedent(struct vueweb *v);
void vueweb_suivant(struct vueweb *v);
bool vueweb_peut_reculer(const struct vueweb *v);
bool vueweb_peut_avancer(const struct vueweb *v);

const char *vueweb_adresse(const struct vueweb *v);	/* "" si rien */
const char *vueweb_titre(const struct vueweb *v);	/* "" si aucun */
double vueweb_avancement(const struct vueweb *v);	/* 0 à 1 ; 1 : rien ne charge */
enum vueweb_surete vueweb_surete(const struct vueweb *v);

/* La place de la page dans la fenêtre, en points. */
void vueweb_placer(struct vueweb *v, double x, double y, double l, double h);
/* Visible ou non (onglet caché, appli en arrière-plan) : une vue cachée ne
 * rend plus rien et rend ses tampons. */
void vueweb_visible(struct vueweb *v, bool visible);
/* Dessin par cairo dans .render : vrai si le moteur l'a fait (factice, ou
 * image copiée) ; faux si la page vient du GPU, par vueweb_presenter depuis
 * .overlay (tampon DMA-BUF de WebKit importé une fois, sans copie). */
bool vueweb_dessiner(struct vueweb *v, cairo_t *cr);
void vueweb_presenter(struct vueweb *v);
/* Une image réduite de la partie visible (vignette des onglets), ou NULL. */
cairo_surface_t *vueweb_vignette(struct vueweb *v, int l, int h);

/* Le doigt (phases de struct zmc_app .touch), en points de la fenêtre. */
bool vueweb_toucher(struct vueweb *v, int phase, int id, double x, double y, uint32_t temps);
/* Le clavier : un caractère UTF-8, « \b » ou « \n ». Le texte va au champ
 * qui a le focus (contexte de saisie), retour arrière et entrée en touches. */
void vueweb_taper(struct vueweb *v, const char *texte);
/* Un champ de la page a le clavier ; *bas reçoit le bas de son curseur. */
bool vueweb_saisie_active(const struct vueweb *v, double *bas);

/* Chercher dans la page ; rend le nombre de résultats (-1 : inconnu). */
int vueweb_chercher(struct vueweb *v, const char *mots, bool en_arriere);
void vueweb_chercher_fin(struct vueweb *v);
/* Version ordinateur pour cette vue (agent et largeur de bureau). */
void vueweb_version_ordinateur(struct vueweb *v, bool oui);

/* L'état de session (historique de l'onglet), pour décharger un onglet et
 * rouvrir la dernière session. octets : malloc, à libérer par l'appelant. */
bool vueweb_etat(const struct vueweb *v, void **octets, size_t *n);
bool vueweb_restaurer(struct vueweb *v, const void *octets, size_t n);

/* Réglages communes à toutes les vues (JavaScript, texte, bloqueurs…). */
void vueweb_appliquer(const struct nav_reglages *r);
/* Efface les données des sites (cookies, stockage, cache) du moteur. */
void vueweb_effacer_donnees(void);
/* Pour les essais, hors de la boucle du cœur : fait tourner le moteur
 * `ms` millisecondes (rien dans le moteur factice). */
void vueweb_attendre(int ms);

#endif

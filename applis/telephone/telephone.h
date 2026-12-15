// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/telephone : Téléphone (ztphone), ce que ses fichiers, main.c
 * et les tests partagent.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef TELEPHONE_H
#define TELEPHONE_H

#include "zc.h"
#include "telephonie/zct.h"
#include "telephonie/photo-contact.h"

enum { P_JOURNAL, P_RAPIDE, P_CLAVIER, P_APPEL, P_NUMERO, P_REPONSES };

enum {
	ACT_TOUCHE = 1,		/* arg : le caractère */
	ACT_EFFACER, ACT_COMPOSER, ACT_SMS_CLAVIER, ACT_ENREGISTRER, ACT_SUGGESTION,
	ACT_RAPPELER,		/* arg : rang dans le journal */
	ACT_OUVRIR,		/* arg : rang dans le journal */
	ACT_TUILE,		/* arg : rang de la tuile */
	ACT_TUILE_PLUS, ACT_MENU, ACT_MENU_FERMER, ACT_CONTACTS,
	ACT_NUM_APPELER, ACT_NUM_SMS, ACT_NUM_AJOUTER, ACT_NUM_RAPIDE,
	ACT_REPONDRE, ACT_IGNORER, ACT_RACCROCHER, ACT_PAR_SMS, ACT_REPONSE,
	ACT_HAUT_PARLEUR, ACT_MUET, ACT_PAVE_APPEL,
};

/* L'appel tel que la page le tient. L'état du modem n'y entre que par
 * appel_suivre() ; ce qui n'est pas une nouvelle pour la personne qui tient
 * le téléphone s'y arrête (un appel composé ici ne sonne jamais, etc.).
 * Machine à états reprise en idée de ztphone.c (0.5.3.3), réécrite. */
struct appel {
	char etat[12];		/* idle, dialing, ringing, incoming, active */
	char numero[48];
	bool compose_ici, en_cours, repondu_ici, vu_modem, modem_repos;
	bool fini;		/* « appel terminé », une seconde */
	bool muet, haut_parleur, pave, sms_verrouille;
	bool urgence;		/* numéro d'urgence */
	uint32_t fini_ms, compose_ms, repondu_ms;
	time_t decroche;	/* 0 : pas encore */
	struct zc_couleur couleur;	/* tirée une fois par appel (zone de B4) */
	struct zct_ligne fiche;		/* la fiche du numéro, id 0 : inconnu */
	char resultat[12];
	int depuis;		/* la page d'avant l'appel */
};

struct telephone {
	zct *t;
	struct zct_modem m;
	struct appel a;
	bool ecran_appel_seul;	/* --call-screen : lancé par le shell pour un appel */
	bool rendu;		/* dessin dans un PNG */
	bool quitte;		/* zmc_quit demandé (pour les essais) */
	/* le journal, par tranches */
	struct zct_appel *journal;
	int n_journal;
	int menu_pour, menu_rapide;
	/* l'appel rapide */
	struct zct_rapide *rapides;
	int n_rapides;
	/* le clavier */
	char chiffres[40];
	const char *note;	/* une ligne sous le numéro (clé de langue) */
	char note_brute[96];	/* ou un texte déjà fait (l'IMEI) */
	struct zct_ligne suggestions[8];
	int n_suggestions;
	bool urgence_seule;	/* --urgence : seuls les numéros d'urgence partent */
	/* la fiche d'un numéro */
	char numero[48];
	int numero_depuis;
	/* répondre par SMS */
	char reponses[6][120];
	int n_reponses;
	char envoi_note[120];
};

extern struct telephone tel;
extern const struct zmc_app telephone_appli;

bool telephone_init(const char *dossier);
void telephone_suivre(void);
void telephone_recharger(void);
void telephone_activer(int action, int arg);
bool telephone_tenir(int action, int arg);
void telephone_taper(const char *typed);
bool telephone_composer(const char *numero);

/* appel.c */
void appel_debut_etat(void);		/* l'état du modem au lancement */
void appel_suivre(void);		/* l'état a changé (inotify) ou la minuterie */
void appel_activer(int action, int arg);
double appel_dessiner(cairo_t *cr);
double reponses_dessiner(cairo_t *cr);
void appel_son_arreter(void);
bool appel_en_cours(void);
void appel_compose(const char *numero);
/* Hauteur de la zone colorée de B4 pour un nom sur `lignes` lignes, dans une
 * fenêtre de `h` points : ce qui reste entre le numéro et les barres, ancrées
 * en bas ; 0 en dessous de la hauteur minimale. */
double appel_zone_h(double h, int lignes, double bas_securite);
/* La phrase (clé de langue) d'une fin d'appel, d'après le mot de call_result. */
const char *appel_fin_phrase(const char *mot);

#endif

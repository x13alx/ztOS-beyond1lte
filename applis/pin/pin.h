// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/pin : l'écran du code PIN de la carte SIM (maquette B5), ce
 * que main.c et les tests partagent.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef PIN_H
#define PIN_H

#include "zc.h"
#include "telephonie/zct.h"

enum { PAGE_PIN };
enum { ACT_PIN = 1, ACT_PLUS_TARD, ACT_URGENCE };

enum pin_etat {
	PIN_SAISIE,	/* la carte demande son code : le pavé */
	PIN_ATTENTE,	/* un code est parti, la carte répond */
	PIN_OUVERTE,	/* la carte est déverrouillée : l'écran s'en va */
	PIN_PUK,	/* bloquée : le code PUK de l'opérateur (pas servi en 0.6) */
	PIN_SANS_MODEM,	/* pas d'état du modem : zmodemd n'est pas là */
	PIN_AUTRE,	/* la carte ne demande pas de code */
};

/* Ce que le suivi de l'état demande à l'écran. */
#define PIN_REDESSINER	1
#define PIN_REFUSER	2	/* code faux : la rangée tremble */
#define PIN_PARTIR	4	/* la carte ne demande plus rien : l'écran s'en va */

struct pin_ecran {
	enum pin_etat etat;
	struct zct_modem m;
	int essais_envoi;	/* sim_retries au moment de l'envoi, -1 : pas dit */
	bool vu_envoye;		/* zmodemd a dit « envoye » depuis l'envoi */
	char note[160];		/* sous le titre (texte déjà traduit) */
	bool note_erreur;	/* en rouge */
	bool avertir;		/* « après trois erreurs, le code PUK » */
	bool parti;		/* zmc_quit demandé (pour les tests) */
};

extern struct pin_ecran pin_ecran;
extern struct zc_pin pin_pave;
extern const struct zmc_app pin_appli;

void pin_init(void);			/* zc_init, langue, pavé, premier état lu */
void pin_suivre(void);			/* surveille l'état du modem (zmc_watch_fd) */
int pin_appliquer(const struct zct_modem *m);	/* un nouvel état : PIN_REDESSINER… */
void pin_activer(int action, int arg);	/* .activate, pour les tests */
void pin_delai_ecoule(void);		/* pas de réponse au bout de 15 s */

#endif

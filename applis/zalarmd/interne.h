// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zalarmd, l'état partagé du service (service.c, protocole.c, main.c).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef ZALARMD_INTERNE_H
#define ZALARMD_INTERNE_H

#include <stdbool.h>
#include <stddef.h>

#include "zalarmd.h"

#define MAX_CLIENTS	16
#define TAILLE_LIGNE	2048
#define SENTINELLE_S	(400LL * 86400)	/* voir recalcule */

enum { CH_ALARMES = 1, CH_MINUTEURS = 2, CH_SONNERIE = 4 };

struct client {
	int fd;			/* 0 : place libre */
	bool veille;		/* a demandé « watch » */
	bool remplace;		/* entre « replace » et « fin » */
	char proprio[32];
	struct za_alarme *lot;
	int n_lot, n_lignes;
	char motif[48];		/* première faute du lot */
	size_t len;
	char tampon[TAILLE_LIGNE];
};

/* état, tenu par service.c */
extern struct za_alarme alarmes[ZA_MAX_ALARMES];
extern int n_alarmes;
extern struct za_minuteur minuteurs[ZA_MAX_MINUTEURS];
extern int n_minuteurs;
extern struct client clients[MAX_CLIENTS];

extern int fd_mur, fd_boot;
extern bool reveil_mur, reveil_boot;
extern bool en_appel;		/* un appel en cours pendant une sonnerie : pas de son */
extern int fd_ino;		/* inotify : /etc (fuseau), et le modem pendant une sonnerie */
extern char boot_id[40];

/* la sonnerie en cours : phases de son, écran demandé au shell */
extern long long son_fin_ms, son_reprise_ms;
extern int n_auto;
extern bool ecran_alarme, nouvelle_sonnerie;
extern long long son_relance_ms;	/* relance du lecteur mort (revue Z1) */
extern int n_relances;
extern bool sans_son_dit;
extern bool attente_heure;	/* une échéance en retard attend l'heure sûre (revue Z2) */
extern bool base_en_retard;	/* une écriture en base a échoué : à refaire (revue Z5) */
void son_mort(void);		/* le lecteur s'est arrêté sur une faute : relance, puis secours */
/* durées des phases ; le banc les raccourcit (ZALARMD_BANC_SON_MS, _MINUTE_MS) */
extern long long phase_ms, minute_ms;

extern unsigned change;
extern long long annoncee;
extern char vide[1];

/* service.c */
struct za_alarme *alarme_par_id(long long id);
struct za_alarme *alarme_par_cle(const char *proprio, const char *cle);
struct za_minuteur *minuteur_par_id(long long id);
bool proprio_valable(const char *s);
bool cle_valable(const char *s);
bool son_valable(const char *s);
void sauve_alarme(struct za_alarme *a);
void sauve_minuteur(struct za_minuteur *m);
void heure_locale(long long t, int *h, int *m);
bool quelque_chose_sonne(void);
void refs_sonnerie(char *out, size_t taille);
const char *son_voulu(void);
int report_voulu(void);
void phase_debut(long long boot);
void phase_fin(long long boot);
void sonnerie_suit(long long boot);
void sonne_alarme(struct za_alarme *a, long long maintenant);
void fin_alarme(struct za_alarme *a);
void manquee(const struct za_alarme *a, long long quand);
void traite_alarmes(long long maintenant);
void traite_minuteurs(long long maintenant, long long boot);
long long fin_murale(const struct za_minuteur *m, long long maintenant, long long boot);
void tuile(long long maintenant, long long boot, long long prochaine);
void diffuse(void);
const char *reveil_suit(void);
void recalcule(void);
void saut_d_heure(void);
void reprise(void);

/* protocole.c */
void ferme_client(struct client *c);
void ecrit_client(struct client *c, const char *texte, size_t n);
void repond(struct client *c, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
void ligne_alarme(struct client *c, const struct za_alarme *a);
void ligne_minuteur(struct client *c, const struct za_minuteur *m, long long maintenant, long long boot);
const char *alarme_champs(const struct za_champs *c, struct za_alarme *a, bool creation);
void alarme_neuve(struct za_alarme *a, const char *proprio, const char *cle);
void arme(struct za_alarme *nv, const struct za_alarme *ex, long long maintenant);
int compte_proprio(const char *proprio);
void cmd_set(struct client *c, const struct za_champs *ch);
struct za_alarme *alarme_visee(struct client *c, const struct za_champs *ch);
void cmd_delete(struct client *c, const struct za_champs *ch);
void cmd_stop(struct client *c, const struct za_champs *ch, bool reporte);
void cmd_status(struct client *c);
void remplace_debut(struct client *c, const struct za_champs *ch);
void remplace_faute(struct client *c, const char *motif);
void remplace_applique(struct client *c);
void remplace_ligne(struct client *c, char *ligne);
void minuteur_lance(struct za_minuteur *m, long long duree_ms);
void minuteur_zero(struct za_minuteur *m);
void cmd_minuteur_set(struct client *c, const struct za_champs *ch);
void cmd_minuteur(struct client *c, const char *quoi, const struct za_champs *ch);
void traite_ligne(struct client *c, char *ligne);
void lit_client(struct client *c);
void accepte(int ecoute);

/* main.c */
int socket_de_systemd(void);
int socket_a_nous(void);
bool au_repos(void);
bool fuseau_change(int fd);

#endif

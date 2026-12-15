// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/horloge : ce que les fichiers de l'Horloge partagent.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * L'Horloge n'est qu'un réglage : les alarmes et les minuteurs sont tenus et
 * sonnés par zalarmd (applis/zalarmd/), à qui elle parle par son socket.
 * L'horloge mondiale et le chronomètre sont à elle (base horloge.db).
 *
 * Rien ne tourne quand rien ne bouge : un tic par minute calé sur la minute
 * (alarmes, monde, sonnerie), un par seconde seulement si un minuteur tourne
 * et que sa page est devant, une image par image pour le chronomètre en
 * marche devant ; tout s'arrête quand l'appli n'est plus devant.
 */
#ifndef HORLOGE_H
#define HORLOGE_H

#include <stdbool.h>
#include <stdint.h>
#include <time.h>

#include "zc.h"

/* les quatre onglets du pivot, puis les pages poussées */
enum {
	P_ALARMES, P_MONDE, P_MINUTEURS, P_CHRONO,
	P_ALARME, P_VILLE, P_MINUTEUR, P_SONNERIE, P_ROUES,
};

/* actions des pages (activate) */
enum {
	A_RIEN = 1,
	/* alarmes */
	A_ALARME_OUVRE, A_ALARME_BASCULE, A_ALARME_AJOUTE, A_ALARME_MENU, A_ALARME_MENU_FERME,
	A_FICHE_HEURE, A_FICHE_MINUTE, A_FICHE_JOUR, A_FICHE_LIBELLE, A_FICHE_SON, A_FICHE_VIB,
	A_FICHE_REPORT, A_FICHE_ENREGISTRE, A_FICHE_SUPPRIME, A_ROUES_OK, A_ROUES_NON,
	/* monde */
	A_VILLE_AJOUTE, A_VILLE_MENU, A_VILLE_RETIRE, A_VILLE_MENU_FERME, A_VILLE_CHERCHE, A_VILLE_CHOISIT,
	/* minuteurs */
	A_MIN_LECTURE, A_MIN_ZERO, A_MIN_PLUS, A_MIN_OUVRE, A_MIN_AJOUTE, A_MIN_MENU, A_MIN_MENU_FERME,
	A_MFICHE_H, A_MFICHE_M, A_MFICHE_S, A_MFICHE_PRESET, A_MFICHE_LIBELLE, A_MFICHE_ENREGISTRE,
	A_MFICHE_SUPPRIME,
	/* chronomètre */
	A_CHRONO_LECTURE, A_CHRONO_TOUR, A_CHRONO_ZERO,
	/* sonnerie */
	A_SON_ARRETE, A_SON_REPETE, A_SON_RELANCE,
};

/* ---- ce que zalarmd tient (service.c) ---- */
#define H_MAX_ALARMES	100
#define H_MAX_MINUTEURS	50

struct h_alarme {
	long long id;
	int h, m, jours, date;
	char libelle[96];
	char son[256];
	int vib, report, active, sonne;
	long long prochaine, reporte;
};

struct h_minuteur {
	long long id;
	char libelle[96];
	int duree, etat;	/* 0 arrêté, 1 en marche, 2 en pause, 3 sonne */
	long long restant_ms, fin_boot_ms, fin;
};

struct h_etat {
	bool joint;		/* zalarmd a répondu */
	bool heure_sure;
	long long prochaine;
	char sonne[128];	/* « a3,m1 », ou « 0 » */
	char reveil[24];	/* alarm, sans-droit, sans-rtc, rtc-sans-reveil (status de zalarmd) */
};

extern struct h_alarme h_alarmes[H_MAX_ALARMES];
extern int h_n_alarmes;
extern struct h_minuteur h_minuteurs[H_MAX_MINUTEURS];
extern int h_n_minuteurs;
extern struct h_etat h_etat;

bool h_service_charge(void);		/* status, list, timer list ; faux si zalarmd ne répond pas */
/* une demande ; « ok » : vrai. Dans `rep`, la première ligne de réponse. */
bool h_service_demande(char *rep, size_t taille, const char *fmt, ...) __attribute__((format(printf, 3, 4)));
void h_service_veille(bool oui);	/* la connexion « watch », suivie par zmc_watch_fd */
size_t h_echappe(const char *src, char *dst, size_t taille);
struct h_alarme *h_alarme_par_id(long long id);
struct h_minuteur *h_minuteur_par_id(long long id);
long long h_boot_ms(void);

/* ---- base de l'appli (base.c) : villes, chronomètre ---- */
#define H_MAX_VILLES	40
#define H_MAX_TOURS	200

struct h_ville {
	long long id;
	char tz[64];
	char nom[64];
};

struct h_chrono {
	int etat;		/* 0 à zéro, 1 en marche, 2 en pause */
	long long cumul_ms;	/* avant le dernier départ */
	long long depart_boot_ms;
	char demarrage[40];
	long long depart_utc_ms;
	long long tours[H_MAX_TOURS];	/* temps cumulé à chaque tour */
	int n_tours;
};

extern struct h_ville h_villes[H_MAX_VILLES];
extern int h_n_villes;
extern struct h_chrono h_chrono;

bool h_base_charge(void);
bool h_base_ville_ajoute(const char *tz, const char *nom);
bool h_base_ville_supprime(long long id);
bool h_base_chrono_ecrit(void);		/* l'état et tous les tours */

/* ---- calculs (calcul.c) : sans écran, essayés au banc ---- */
long long h_chrono_ms(const struct h_chrono *c, long long boot_ms, const char *boot_id, long long utc_ms);
void h_duree_chrono(char *out, size_t n, long long ms);	/* « 01:02,34 », « 1:01:02,34 » */
void h_duree_minuteur(char *out, size_t n, long long ms);	/* « 4:59 », « 1:00:00 » (arrondi au-dessus) */
void h_dans(char *out, size_t n, long long secondes);	/* « dans 7 h 12 min » */
void h_jours_texte(char *out, size_t n, int jours, int date);	/* « lun., mar. », « tous les jours »… */
/* l'heure d'un fuseau : heure, minute, écart en minutes avec l'heure locale, jour relatif (-1, 0, 1) */
bool h_fuseau_heure(const char *tz, time_t t, int *h, int *m, int *ecart_min, int *jour);
void h_ecart_texte(char *out, size_t n, int ecart_min, int jour);
void h_plier(char *out, size_t n, const char *s);
void h_meilleur_pire(const struct h_chrono *c, int *meilleur, int *pire);

/* ---- les pages ---- */
double h_page_alarmes(cairo_t *cr);
double h_page_alarme(cairo_t *cr);
double h_page_monde(cairo_t *cr);
double h_page_ville(cairo_t *cr);
double h_page_minuteurs(cairo_t *cr);
double h_page_minuteur(cairo_t *cr);
double h_page_chrono(cairo_t *cr);
double h_page_sonnerie(cairo_t *cr);
void h_alarmes_action(int action, int arg);
void h_monde_action(int action, int arg);
void h_minuteurs_action(int action, int arg);
void h_chrono_action(int action, int arg);
void h_sonnerie_action(int action, int arg);
bool h_alarmes_tient(int action, int arg);
bool h_monde_tient(int action, int arg);
bool h_minuteurs_tient(int action, int arg);
void h_alarme_nouvelle(void);
void h_alarme_edite(long long id);
void h_ville_tape(const char *t);
void h_ville_ouvre(void);
void h_minuteur_nouveau(void);
void h_minuteur_edite(long long id);
void h_minuteur_tape(const char *t);
void h_alarme_tape(const char *t);
void h_chrono_surcouche(void);
void h_chrono_suit(void);	/* l'image par image du chronomètre, s'il le faut */

/* ---- le choix d'une heure ou d'une durée (roues.c, zc-roues du shell 6) ---- */
enum { PL_HEURE = 1, PL_MINUTE, PL_MH, PL_MM, PL_MS };
void h_planche(int sorte);	/* PL_HEURE, PL_MINUTE : l'heure de l'alarme ; PL_M* : la durée du minuteur */
double h_page_roues(cairo_t *cr);
bool h_roues_touche(int phase, int id, double x, double y, uint32_t t);
void h_roues_surcouche(void);
void h_roues_action(int action);	/* A_ROUES_OK ou A_ROUES_NON */
int h_roues_valeur(void);
struct h_alarme *h_fiche_alarme(void);
bool h_alarme_fiche_neuve(void);
bool h_minuteur_fiche_neuve(void);
struct h_minuteur *h_fiche_minuteur(void);
extern char h_recherche[64];
int h_ville_cherche(const char *mot);	/* tests : chercher sans clavier ; le nombre trouvé */

/* ---- l'appli (horloge.c) ---- */
extern const struct zmc_app h_appli;
extern bool h_exemple;		/* --render et tests : données d'exemple, pas de service */
extern bool h_rendu;		/* dessin dans un PNG : pas de surcouche, tout est dans la page */
extern bool h_sonnerie_seule;	/* lancée par ztMETRO pour une sonnerie */
extern int h_saisie;		/* le champ qui a le clavier, 0 : aucun */
void h_langue(void);		/* zc_init et la table française de l'appli */
void h_init(void);		/* h_langue, puis la base et le service */
int h_page_par_nom(const char *nom);
void h_prepare_rendu(int page);
void h_exemple_remplit(time_t maintenant);
void h_rafraichit(void);	/* l'état a changé : relire, redessiner */
void h_tics(void);		/* armer ou couper les tics selon la page devant */
void h_note(const char *texte);	/* une ligne grise sous le titre, jusqu'au prochain changement */
extern char h_note_texte[160];
time_t h_maintenant(void);
bool h_format_12h(void);
void h_heure_texte(char *out, size_t n, int h, int m);	/* « 07:00 » ou « 7:00 » */
void h_glyphe(cairo_t *cr, const char *nom, double cx, double cy, double r);	/* lecture, pause, tour, zéro, plus */
void h_rond(cairo_t *cr, double cx, double cy, const char *glyphe, const char *legende, int action, int arg);

#endif

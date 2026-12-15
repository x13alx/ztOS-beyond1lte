// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zalarmd : le service des alarmes et des minuteurs de ztOS (ligne 6.8 de
 * la 0.6). D'après
 * docs/etudes/etude-06-horloge.md et etude-06-notes-calindori.md.
 *
 * Modèles lus, dont rien n'est repris : kclockd (KClock 8408709c), calindac
 * (Calindori a675b56), sound_play de phone/ztphone.c (ztMETRO 0.5.3.3).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef ZALARMD_H
#define ZALARMD_H

#include <stdbool.h>
#include <stddef.h>

#define ZA_PROTOCOLE		1
#define ZA_SCHEMA		1
#define ZA_APPLICATION_ID	0x5A414C4D	/* « ZALM » */
#define ZA_PROPRIO_DEFAUT	"zthorloge"

/* limites (annoncées par la commande « version ») */
#define ZA_MAX_ALARMES		200
#define ZA_MAX_PAR_PROPRIO	100
#define ZA_MAX_MINUTEURS	50
#define ZA_DUREE_MAX_S		359999	/* 99 h 59 min 59 s */

#define ZA_MANQUE_S		600	/* en retard de moins de 10 min : sonne quand même */
#define ZA_SON_S		300	/* durée d'une phase de son sans réponse */
#define ZA_AUTO_MAX		3	/* reprises automatiques du son, au plus */

enum { ZA_ARRETE = 0, ZA_EN_MARCHE = 1, ZA_EN_PAUSE = 2, ZA_SONNE = 3 };

/* Une échéance à heure murale : type « hebdo » (jours non nul), « local »
 * (jours nul ; date nulle : la prochaine fois que cette heure arrive). */
struct za_alarme {
	long long id;
	char proprio[32];	/* appli propriétaire : zthorloge, plus tard ztcalendrier */
	char cle[64];		/* choisie par le propriétaire ; unique avec lui */
	int heure, minute;
	int jours;		/* masque, bit 0 = lundi ; 0 = une fois */
	int date;		/* AAAAMMJJ, ou 0 */
	char libelle[96];
	char texte[192];
	char son[256];		/* "" = son par défaut ; nom nu ou chemin absolu */
	int active, vibration;
	int report_min;		/* 0 = pas de report permis */
	long long report_le;	/* sonnerie reportée à cet instant (UTC), 0 = aucune */
	long long origine_le;	/* occurrence d'origine de la sonnerie ou du report en cours */
	long long sonne_le;	/* début de la sonnerie en cours, 0 = ne sonne pas */
	long long arme_le;	/* dernier changement d'heure, de jours ou d'activation */
	long long traite_le;	/* dernière occurrence sonnée ou signalée manquée */
	long long modifie_le;
};

/* Une échéance à instant fixe : type « absolu ». */
struct za_minuteur {
	long long id;
	char proprio[32];
	char cle[64];
	char libelle[96];
	int duree_s;
	int etat;
	long long restant_ms;	/* valable en pause */
	long long fin_boot_ms;	/* échéance sur CLOCK_BOOTTIME, valable pour ce démarrage */
	char demarrage[40];	/* boot_id au lancement */
	long long fin_utc;	/* la même échéance en heure murale : repli après un redémarrage */
	long long sonne_le;
	int rang;
};

/* ---- echeance.c : calcul pur, sans état ---------------------------------- */
long long za_instant_local(int an, int mois, int jour, int heure, int minute);
bool za_date_valide(int date);
long long za_occurrence_apres(int heure, int minute, int jours, int date, long long base);
bool za_recale(struct za_alarme *a, long long maintenant);
long long za_occurrence_reguliere(const struct za_alarme *a);
long long za_prochaine(const struct za_alarme *a);

/* ---- champs.c : « clé=valeur|clé=valeur » -------------------------------- */
#define ZA_MAX_CHAMPS 24
struct za_champs {
	int n;
	char *cle[ZA_MAX_CHAMPS];
	char *val[ZA_MAX_CHAMPS];
};
int za_champs_lit(char *texte, struct za_champs *c);
const char *za_champ(const struct za_champs *c, const char *cle);
int za_champ_entier(const struct za_champs *c, const char *cle, long long min, long long max, long long *v);
size_t za_echappe(const char *src, char *dst, size_t taille);
bool za_texte_propre(const char *s);

/* ---- temps.c : horloges du noyau ----------------------------------------- */
long long za_maintenant(void);
long long za_boot_ms(void);
void za_boot_id(char *out, size_t taille);
int za_minuterie_ouvre(bool murale, bool *reveille);
const char *za_reveil_etat(bool horloges_alarme);
const char *za_reveil_etat_dans(const char *rtc, bool horloges_alarme);
const char *za_reveil_phrase(const char *etat);
const char *za_etat_modem(void);
bool za_appel_en_cours(void);
int za_minuterie_arme(int fd, bool murale, long long echeance);
bool za_heure_sure(void);
const char *za_dossier_fuseau(void);
void za_fuseau_relit(void);
void za_banc_relit(void);

/* ---- base.c : SQLite, ouverte le temps d'écrire --------------------------- */
int za_base_ouvre(void);
void za_base_ferme(void);
int za_base_charge(struct za_alarme *a, int max_a, int *n_a,
		   struct za_minuteur *m, int max_m, int *n_m);
int za_base_debut(void);
int za_base_fin(bool valide);
int za_base_ecrit_alarme(struct za_alarme *a);
int za_base_supprime_alarme(long long id);
int za_base_ecrit_minuteur(struct za_minuteur *m);
int za_base_supprime_minuteur(long long id);
const char *za_base_chemin(void);
int za_base_met_de_cote(char *mise, size_t taille);	/* base illisible renommée, jamais supprimée */

#endif

// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/zmusiqued : déclarations internes du démon de lecture de
 * Musique (bibliothèque, file d'attente, moteur, machine de lecture, clients,
 * MPRIS). Contrat du socket : PROTOCOLE.md.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef DEMON_H
#define DEMON_H

#include "../musique/mu.h"

/* ---- zmusiqued.c : les deux façons de tourner (main.c choisit) ---- */

int zmusiqued_serveur(void);		/* le démon : socket, MPRIS, lecture */
int zmusiqued_balayage(void);		/* --balayage : un passage sur la bibliothèque */

/* ---- appel.c : la pause à l'appel ---- */

int appel_init(void);			/* descripteur à surveiller, -1 : pas de pause à l'appel */
void appel_lisible(void);
bool appel_en_cours(void);
void appel_fin(void);

/* ---- etiquettes.c ---- */

struct mu_etiquettes {
	char titre[256], artiste[256], album[256], artiste_album[256], genre[96];
	char format[16];
	int piste, disque, annee;
	int64_t duree_ms;
	int debit, frequence, canaux;
	uint8_t *image;		/* pochette incluse, octets du fichier image ; à libérer */
	size_t taille_image;
};

/* Lit les étiquettes d'un fichier. 0 si c'est un fichier audio lisible. */
int mu_etiquettes_lire(const char *chemin, struct mu_etiquettes *e, bool avec_image);
void mu_etiquettes_liberer(struct mu_etiquettes *e);

/* ---- pochette.c ---- */

/* Réduit une image (octets JPEG ou PNG) à un carré d'au plus `cote` pixels et
 * l'écrit en JPEG dans le cache. Rend dans `nom` le nom du fichier (empreinte
 * du contenu d'origine). 0 si le fichier existe ou a été écrit. */
int mu_pochette_ecrire(const uint8_t *octets, size_t n, int cote, char *nom, size_t taille_nom);
int mu_pochette_depuis_fichier(const char *chemin, int cote, char *nom, size_t taille_nom);

/* ---- balayage.c ---- */

struct mu_bilan { int vus, lus, inchanges, retires, erreurs, dossiers; };
/* Balaye les dossiers voulus (réglage « dossiers », sinon le dossier Musique
 * et les supports amovibles). `progres` reçoit une ligne par dossier ; NULL permis. */
int mu_balayer(sqlite3 *db, struct mu_bilan *b, void (*progres)(const char *ligne));
/* Dossier Musique de l'utilisateur (user-dirs.dirs, sinon ~/Musique, ~/Music). */
const char *mu_dossier_musique(void);

/* ---- file.c : la file d'attente, en mémoire et dans la table `file` ---- */

struct entree {
	int64_t morceau_id;	/* 0 : fichier hors bibliothèque */
	char *chemin;
	char *titre;		/* seulement hors bibliothèque */
};

struct file {
	struct entree *e;	/* dans l'ordre choisi : l'indice est le rang */
	int n;
	int *ordre;		/* ordre de lecture : ordre[position] = rang */
	int courant;		/* position dans `ordre`, -1 : aucun */
	bool aleatoire;
	int64_t version;	/* augmente à chaque changement de contenu ou d'ordre */
	char origine[96];	/* « album:12 », « liste:3 », « tout »… pour l'en-tête de la file */
};

extern struct file file;

void file_liberer_entrees(struct entree *e, int n);
/* Développe une origine en morceaux, lus dans la base. Rend le nombre, ou -1. */
int file_origine(sqlite3 *db, const char *origine, struct entree **e);
/* Une entrée pour un fichier hors bibliothèque (ou dedans, si la base le connaît). */
int file_chemin(sqlite3 *db, const char *chemin, struct entree **e);
/* Remplace la file ; `rang` devient le morceau courant (-1 : tiré au hasard). Prend `e`. */
void file_remplacer(struct entree *e, int n, int rang, const char *origine);
/* Ajoute à la fin, ou juste après le morceau courant. Prend `e`. */
void file_ajouter(struct entree *e, int n, bool ensuite);
/* Retire un rang. Rend 1 si c'était le morceau courant, 0 sinon, -1 si le rang est faux. */
int file_retirer(int rang);
int file_deplacer(int de, int vers);
void file_vider(void);
void file_aleatoire(bool actif);
int file_rang(void);			/* rang du morceau courant, -1 */
struct entree *file_courante(void);
bool file_aller_rang(int rang);
/* Position suivante dans l'ordre de lecture, -1 : fin. `utilisateur` : le bouton, qui boucle toujours. */
int file_suivante(bool utilisateur, bool boucle);
int file_precedente(bool boucle);
int file_ecrire(sqlite3 *db);
int file_lire(sqlite3 *db, int rang_courant, bool aleatoire);

/* ---- moteur.c : le moteur de lecture ----
 * libmpv (moteur-mpv.c), ou, pour les bancs seulement, une horloge sans son
 * (moteur-faux.c) choisie par ZMUSIQUE_MOTEUR=faux : les bancs essaient ainsi
 * le binaire même qui part dans l'image. Les fonctions mo_* ci-dessous passent
 * au moteur choisi par mo_init. */

enum mo_type { MO_RIEN, MO_DEBUT, MO_PRET, MO_FIN, MO_PAUSE, MO_MORT };
enum mo_fin { MO_FIN_NATURELLE, MO_FIN_ERREUR, MO_FIN_AUTRE };

struct mo_evenement {
	enum mo_type type;
	uint64_t jeton;		/* MO_DEBUT, MO_FIN : le chargement concerné */
	enum mo_fin fin;
	bool pause;
	char texte[128];	/* MO_FIN en erreur : la raison */
};

int mo_init(void);		/* une fois ; rend le descripteur à surveiller */
int mo_ouvrir(const char *gain, double volume);	/* charge le moteur ; « no », « track », « album » */
bool mo_ouvert(void);
void mo_fermer(void);		/* libère le moteur ; le descripteur reste valable */
uint64_t mo_charger(const char *chemin, int64_t debut_ms);	/* remplace ; 0 : refus */
uint64_t mo_preparer(const char *chemin);	/* enchaîné sans blanc après le morceau en cours */
void mo_oublier(void);		/* oublie le morceau préparé */
void mo_passer(void);		/* saute au morceau préparé */
void mo_pause(bool pause);
void mo_aller(int64_t ms, bool relatif);
void mo_vitesse(double v);
void mo_muet(bool muet);
void mo_volume(double v);	/* 0..100 */
void mo_boucle(bool un_seul);
int64_t mo_position(void);	/* ms, -1 : inconnue */
int64_t mo_duree(void);		/* ms, 0 : inconnue */
bool mo_evenement(struct mo_evenement *e);	/* faux : plus rien à lire */

struct moteur {
	int (*init)(void);
	int (*ouvrir)(const char *gain, double volume);
	bool (*ouvert)(void);
	void (*fermer)(void);
	uint64_t (*charger)(const char *chemin, int64_t debut_ms);
	uint64_t (*preparer)(const char *chemin);
	void (*oublier)(void);
	void (*passer)(void);
	void (*pause)(bool pause);
	void (*aller)(int64_t ms, bool relatif);
	void (*vitesse)(double v);
	void (*muet)(bool muet);
	void (*volume)(double v);
	void (*boucle)(bool un_seul);
	int64_t (*position)(void);
	int64_t (*duree)(void);
	bool (*evenement)(struct mo_evenement *e);
};
extern const struct moteur moteur_libmpv, moteur_faux;

/* ---- lecture.c : la machine de lecture ---- */

enum etat { ET_ARRET, ET_CHARGEMENT, ET_LECTURE, ET_PAUSE };
enum repetition { REP_NON, REP_TOUT, REP_UN };

struct lecture {
	enum etat etat;
	enum repetition repetition;
	double volume;		/* 0..100, ce flux seulement */
	int vitesse;		/* 1, 2, 4 ; -2, -4 : recul */
	bool libere;		/* en pause depuis longtemps : moteur rendu, position gardée */
	int64_t duree_ms;	/* du morceau courant, d'après la base puis le moteur */
};

extern struct lecture lec;
extern sqlite3 *base;
extern bool base_lecture_seule;
extern int nb_clients;

void lec_init(void);
int64_t lec_position(void);
void lec_jouer(void);			/* lance le morceau courant de la file, depuis le début */
void lec_pause(bool pause);
void lec_bascule(void);
void lec_reprendre(void);
void lec_arret(void);
void lec_suivant(void);
void lec_precedent(void);
void lec_aller(int64_t ms, bool relatif);
void lec_vitesse(int v);
void lec_repetition(enum repetition r);
void lec_aleatoire(bool actif);
void lec_volume(double v);
void lec_file_changee(void);		/* la suite a changé : refaire l'enchaînement préparé */
void lec_moteur(void);			/* le descripteur du moteur est lisible */
int lec_delai_ms(void);			/* attente du poll : -1 sans échéance */
bool lec_echeances(void);		/* faux : il est temps de sortir */
void lec_repos(void);			/* un client est parti : l'attente de sortie repart */
void lec_appel(bool en_appel);		/* un appel commence (pause, retenue) ou finit (reprise) */
void lec_sauver(void);
void lec_fin(void);

/* ---- zmusiqued.c : ce que la machine annonce ---- */

void annoncer_etat(void);
void annoncer_file(void);
void annoncer_morceau(void);		/* le morceau courant a changé (MPRIS : Metadata) */
void annoncer_saut(void);		/* la position a sauté (MPRIS : Seeked) */
void annoncer_erreur(const char *chemin, const char *raison);

/* ---- mpris.c ---- */

int mpris_ouvrir(void);			/* rend le descripteur du bus, -1 sans bus */
int mpris_evenements(void);		/* masque pour poll */
void mpris_traiter(void);
void mpris_change(const char *propriete);
void mpris_saut(void);
void mpris_fermer(void);

#endif

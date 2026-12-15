// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/messages : ce que main.c, les pages, les données, la
 * recherche et les tests partagent.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Les données viennent de la bibliothèque de téléphonie du shell 21
 * (commun/telephonie/zct.h), seule à écrire dans la base : Messages s'en
 * sert, ne la modifie pas, et n'écrit jamais lui-même dans ses tables. La
 * recherche plein texte a son index à elle (recherche.c), dans le dossier de
 * Messages : ~/.local/share/ztos/messages/recherche.db.
 *
 * Le texte des gens (messages, noms, numéros, expéditeurs) n'est jamais
 * traduit : il passe par les fonctions _raw du cœur.
 */
#ifndef MESSAGES_H
#define MESSAGES_H

#include <stdbool.h>
#include <stdint.h>
#include "zc.h"
#include "telephonie/zct.h"

enum { P_FILS, P_FIL, P_NOUVEAU, P_RECHERCHE };

#define MSG_TEXTE_MAX	1800	/* octets UTF-8 ; zmodemd découpe les longs messages */
#define MSG_TRANCHE	40	/* messages d'un fil lus à la fois */
#define MSG_PERIME	900	/* s sans verdict : « non envoyé » (règle de la 0.5) */

/* ---- données (donnees.c) ---------------------------------------------------- */

/* Une conversation, telle que la liste la montre. */
struct msg_fil {
	int64_t id;
	char adresse[64];	/* numéro ou expéditeur, tel que reçu */
	char nom[200];		/* le nom de la fiche, sinon l'adresse */
	char lettres[16];	/* les initiales de la pastille, "" : « # » */
	uint64_t graine;	/* couleur de la pastille : stable par personne */
	char apercu[200];	/* le dernier message, ou le brouillon */
	char etat[10];		/* état du dernier message : recu, attente, envoye, echec */
	long dernier;
	int non_lus;
	bool brouillon;
	bool lettres_seules;	/* un expéditeur en lettres : on ne peut pas lui répondre */
};

/* Un message du fil ouvert. */
struct msg_bulle {
	int64_t id;
	bool recu;
	char etat[10];
	long quand;
	char *texte;		/* à nous (strdup) */
};

struct msg_donnees {
	zct *t;
	bool lecture_seule;	/* base d'une version plus récente : rien n'est écrit */
	struct msg_fil *fils;
	int n_fils, cap_fils;
	/* le fil ouvert : ses MSG_TRANCHE derniers messages, puis plus à la demande */
	int64_t fil;
	struct msg_bulle *bulles;	/* du plus ancien au plus récent */
	int n_bulles, cap_bulles;
	bool debut_atteint;	/* plus rien de plus ancien */
	int64_t cible;		/* le message trouvé par la recherche, montré en premier */
	const char *tube;	/* NULL : $ZT_CELL_CTL, sinon le vrai tube de zmodemd */
};
extern struct msg_donnees msg;

/* Ouvre la base (o NULL : réglages normaux) ; faux si elle ne s'ouvre pas. */
bool msg_ouvrir(const struct zct_options *o);
void msg_fermer(void);
/* Relit la liste des conversations (toutes : elles sont peu nombreuses). */
int msg_fils_charger(void);
/* Le rang d'un fil dans la liste, -1 s'il n'y est pas. */
int msg_fil_rang(int64_t id);
/* Ouvre un fil : ses MSG_TRANCHE derniers messages ; le marque lu si `lire`. */
bool msg_fil_ouvrir(int64_t id, bool lire);
/* Les MSG_TRANCHE précédents, ajoutés devant ; rend combien. */
int msg_fil_plus(void);
/* Relit le fil ouvert en gardant au moins autant de messages qu'avant. */
void msg_fil_relire(void);
/* Ouvre un fil chargé jusqu'au message `message` (et deux plus anciens), pour
 * le montrer en haut de la page ; msg.cible le désigne. */
bool msg_fil_ouvrir_sur(int64_t id, int64_t message, bool lire);
/* Combien de messages du fil sont plus récents que `message` ; -1 s'il n'y est pas. */
int msg_message_rang(int64_t fil, int64_t message);
/* Vrai quand la bibliothèque sait renvoyer le même message (zct_message_renvoyer). */
bool msg_renvoi_sans_double(void);
void msg_fil_fermer(void);
/* Le fil d'une adresse (créé si `creer`), 0 s'il n'y en a pas. */
int64_t msg_fil_de(const char *adresse, bool creer);
/* Ce que les événements de la base et des dépôts demandent : rangement,
 * relecture. Rend vrai si quelque chose a changé à l'écran. */
bool msg_evenements(void);
/* Les envois restés sans verdict depuis MSG_PERIME s passent en échec. */
bool msg_perimer(void);

/* Ce qu'un envoi a donné, pour la ligne sous la case. */
enum msg_envoi {
	MSG_ENVOYE,		/* commande remise à zmodemd, message « en attente » */
	MSG_VIDE,		/* rien à envoyer */
	MSG_SANS_REPONSE,	/* un expéditeur en lettres */
	MSG_ADRESSE,		/* pas un numéro */
	MSG_TROP_LONG,
	MSG_MODEM,		/* le tube ne répond pas : message en échec, brouillon gardé */
	MSG_MODEM_PERDU,	/* le même, et le brouillon n'a pas pu être gardé */
	MSG_BASE,		/* la base refuse (lecture seule, erreur) */
};
/* Envoie `texte` à `adresse` ; *fil reçoit son fil. */
enum msg_envoi msg_envoyer(const char *adresse, const char *texte, int64_t *fil);
/* Renvoie le texte d'un message en échec (un nouveau message, le même texte). */
enum msg_envoi msg_renvoyer(int64_t message);
/* Le numéro à composer pour une adresse tapée ou choisie ("" : aucun). */
void msg_numero(char *sortie, size_t n, const char *adresse);
bool msg_lettres_seules(const char *adresse);
/* Brouillon d'un fil : gardé (texte non vide) ou effacé. */
bool msg_brouillon(int64_t fil, const char *texte);
bool msg_brouillon_lire(int64_t fil, char *texte, size_t n);
bool msg_supprimer(int64_t fil);
/* ---- ce qui n'est pas du texte (lisible.c) ------------------------------------ */

enum msg_special {
	MSG_TEXTE,	/* du texte, montré tel quel */
	MSG_DONNEES,	/* SMS de données en 8 bits (MMS, service) : pas montrable */
	MSG_ILLISIBLE,	/* PDU illisible, gardé par zmodemd pour l'examen */
	MSG_INCOMPLET,	/* plusieurs parties, certaines jamais arrivées (« […] ») */
};
/* Reconnaît les phrases exactes que zmodemd écrit à la place du texte ;
 * *octets : la taille d'un message de données. */
enum msg_special msg_special(const char *texte, long *octets);
/* La phrase à montrer à la place (traduite), ou NULL pour le texte tel quel. */
const char *msg_special_phrase(enum msg_special s, long octets, char *out, size_t n);

/* Taille d'un SMS comme zmodemd le découpera : unités utilisées de la partie
 * en cours, sur combien, et le nombre de parties. */
void msg_taille_sms(const char *texte, int *utilise, int *sur, int *parties);

/* ---- recherche plein texte (recherche.c) ------------------------------------ */

/* Un résultat : le message, son fil, un extrait autour des mots trouvés. */
struct msg_trouve {
	int64_t message, fil;
	long quand;
	bool recu;
	char extrait[240];	/* les mots trouvés entre \x01 et \x02 */
};
typedef bool (*msg_trouve_f)(const struct msg_trouve *r, void *arg);

/* Ouvre (crée) l'index ; chemin NULL : ~/.local/share/ztos/messages/recherche.db. */
bool msg_recherche_ouvrir(const char *chemin);
void msg_recherche_fermer(void);
/* Met l'index à jour : les messages nouveaux, et tout refait s'il ne compte
 * plus autant de messages que la base. Rend le nombre de messages ajoutés
 * (-1 : erreur). */
int msg_recherche_suivre(void);
/* Retire d'un coup les messages d'un fil supprimé. */
void msg_recherche_oublier(int64_t fil);
/* Les messages qui contiennent tous les mots tapés (début de mot, sans
 * accents ni casse), les plus récents d'abord. Rend combien. */
int msg_recherche(const char *tape, int decalage, int limite, msg_trouve_f f, void *arg);
/* La requête FTS5 tirée d'un texte tapé : chaque mot entre guillemets, en
 * préfixe. "" si rien à chercher. (Exposée pour les tests.) */
void msg_recherche_requete(char *sortie, size_t n, const char *tape);
int msg_recherche_compter(void);

/* ---- tuile vivante (tuile.c) ------------------------------------------------- */

/* $XDG_RUNTIME_DIR/ztos-live/ztmessages ; faux sans XDG_RUNTIME_DIR. */
bool msg_tuile_chemin(char *out, size_t n);
/* Le signal de tuile (count, title, line, line), "" s'il n'y a rien de non lu. */
void msg_tuile_contenu(char *out, size_t n);
/* Écrit le signal s'il a changé, le retire s'il n'y a plus rien de non lu.
 * Rend 1 si le fichier a changé, 0 sinon, -1 en cas d'erreur. */
int msg_tuile_ecrire(void);

/* ---- l'appli (pages.c) ------------------------------------------------------ */

extern const struct zmc_app messages_appli;
/* zc_init, tables de langue, ouverture de la base et de l'index. */
bool messages_init(const struct zct_options *o, const char *index);
/* Ouvre une conversation par son adresse (« ztmessages NUMÉRO ») : la page à montrer. */
int messages_adresse(const char *adresse);
/* À appeler avant zmc_run : surveillance des fichiers (rien ne tourne au repos). */
void messages_surveiller(void);
/* Pour les rendus : une page avec un texte tapé (case du fil ou recherche). */
void messages_rendu_texte(int page, const char *texte, bool focus);
/* Pour les rendus et les tests : ouvrir un fil sans le marquer lu. */
void messages_ouvrir_pour_rendu(int64_t id);
void messages_ouvrir_sur_pour_rendu(int64_t id, int64_t message);
bool messages_premier_trouve(struct msg_trouve *t);
bool messages_deux_colonnes(void);
void messages_deplier(int64_t message);
/* Pour les tests et les rendus : le fil ouvert, ou 0. */
int64_t messages_fil_ouvert(void);

#endif

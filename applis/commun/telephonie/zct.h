// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zct : la bibliothèque de téléphonie de ztOS (contacts, appels, messages).
 * Une base SQLite, un seul écrivain : cette bibliothèque. zmodemd dépose ses
 * lignes dans ses deux fichiers, la bibliothèque les range dans la base.
 * Ne dépend que de la libc et de SQLite : ni cairo, ni le cœur de ztMETRO.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef ZCT_H
#define ZCT_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <sqlite3.h>

#define ZCT_VERSION		2		/* PRAGMA user_version */
#define ZCT_APPLICATION_ID	0x7A74454C	/* « ztEL » */

/* Fichiers de zmodemd (kernel/beyond1lte/modem/zmodemd/zmodemd.py) */
#define ZCT_DEPOT_APPELS	"/var/lib/ztoscorenetworking/calls"
#define ZCT_DEPOT_SMS		"/var/lib/ztoscorenetworking/sms/log"
#define ZCT_MODEM_ETAT		"/run/ztoscorenetworking/status"
#define ZCT_MODEM_TUBE		"/run/ztoscorenetworking.ctl"
#define ZCT_MODEM_TUBE_PIN	"/run/zmodemd/pin"

enum {
	ZCT_OK = 0,
	ZCT_ERREUR = -1,	/* SQLite ou le système : zct_erreur() dit quoi */
	ZCT_TROP_RECENTE = -2,	/* base d'une version plus récente : lecture seule */
	ZCT_ABSENT = -3,	/* rien de ce nom */
	ZCT_REFUS = -4,		/* demande invalide, ou base en lecture seule */
};

typedef struct zct zct;

struct zct_options {
	const char *dossier;		/* NULL : $XDG_DATA_HOME/ztos/telephonie */
	const char *depot_appels;	/* NULL : ZCT_DEPOT_APPELS ; "" : aucun */
	const char *depot_sms;		/* NULL : ZCT_DEPOT_SMS ; "" : aucun */
	const char *ancien;		/* NULL : $HOME/.local/share/ztmetro ; "" : pas de reprise */
	const char *indicatif;		/* NULL : celui de la base, sinon la région du système */
	long maintenant;		/* 0 : time(NULL) ; le banc fixe l'heure */
};

/* ---- la base (zct-base.c) ------------------------------------------------- */

/* Ouvre (et crée) la base. Rend ZCT_OK (zct_lecture_seule() dit si elle n'a pu
 * s'ouvrir qu'en lecture : droits, système de fichiers), ou ZCT_TROP_RECENTE
 * (ouverte, en lecture seule), ou ZCT_ERREUR (*t est NULL). Une base abîmée est
 * mise de côté et refaite (zct_base_abimee). Une écriture ratée à l'ouverture
 * (reprise, rangement) ne l'empêche pas : zct_erreur() la dit. La première
 * ouverture reprend les fichiers de la 0.5 (zct_reprendre) puis range les
 * dépôts. */
int zct_ouvrir(zct **t, const struct zct_options *o);
void zct_fermer(zct *t);
sqlite3 *zct_sqlite(zct *t);
bool zct_lecture_seule(const zct *t);
const char *zct_erreur(const zct *t);
const char *zct_dossier(const zct *t);
long zct_maintenant(const zct *t);
int zct_meta_lire(zct *t, const char *cle, char *valeur, size_t n);
int zct_meta_ecrire(zct *t, const char *cle, const char *valeur);
/* La base était abîmée à l'ouverture : mise de côté sous `nom` (jamais effacée),
 * une neuve refaite depuis les fichiers de la 0.5 et les dépôts. À dire une fois
 * à la personne, puis zct_base_abimee_vue. */
bool zct_base_abimee(zct *t, char *nom, size_t n);
int zct_base_abimee_vue(zct *t);

/* Se prévenir sans boucle : un descripteur inotify à donner à poll() (ou à
 * zmc_watch_fd). Quand il est lisible, zct_evenements() le vide et dit ce
 * qui a changé. Une écriture faite par cette connexion ne compte pas. */
#define ZCT_EV_BASE	1	/* une autre connexion a écrit dans la base */
#define ZCT_EV_DEPOT	2	/* un dépôt de zmodemd a grandi : zct_ranger() */
int zct_fd(zct *t);
int zct_evenements(zct *t);

/* ---- numéros et texte (zct-cle.c) ----------------------------------------- */

#define ZCT_CLE 48

/* Forme normalisée d'un numéro, pour la jointure. indicatif : "33", ou ""
 * s'il n'est pas connu (repli sur les neuf derniers chiffres). */
void zct_cle(char out[ZCT_CLE], const char *numero, const char *indicatif);
/* Le pliage (tri, recherche, clé d'un expéditeur en lettres) : zc_plier de
 * applis/commun/zc-util.h, le même pour toutes les applis. */
/* Vrai si le texte est de l'UTF-8 valide. */
bool zct_utf8_valide(const char *s);
/* Copie s en remplaçant chaque octet invalide par U+FFFD ; rend leur nombre. */
int zct_utf8_reparer(char *out, size_t n, const char *s);
/* Indicatif d'après le pays ("FR", "fr_FR.UTF-8") ou le MCC ("208") ; "" si inconnu. */
const char *zct_indicatif_de(const char *pays_ou_mcc);
/* Un numéro qu'on peut composer : chiffres, +, *, # (espaces et tirets tolérés). */
bool zct_composable(const char *numero);
const char *zct_indicatif(zct *t);
/* Change l'indicatif par défaut et recalcule toutes les clés. */
int zct_indicatif_poser(zct *t, const char *indicatif);
/* Texte d'une ligne de fichier : \n, \t et \\ rendus (in et out peuvent être le même tampon). */
void zct_desechapper(char *out, size_t n, const char *in);
void zct_echapper(char *out, size_t n, const char *in);

/* ---- contacts (zct-contact.c) --------------------------------------------- */

struct zct_numero {
	int64_t id;		/* 0 : à créer */
	char type[12];		/* mobile, domicile, travail, autre */
	char numero[48];
};

struct zct_courriel {
	int64_t id;
	char type[12];		/* personnel, travail, autre */
	char adresse[160];
};

struct zct_adresse {
	int64_t id;
	char type[12];		/* domicile, travail, autre */
	char rue[160], code_postal[16], ville[96], pays[64];
	char libre[320];	/* l'adresse en une ligne, telle que tapée */
};

struct zct_contact {
	int64_t id;		/* 0 : à créer */
	char uid[96];		/* vide à la création : tiré au hasard */
	char source[8];		/* local, google */
	char etag[96];
	char prenom[96], nom[96], surnom[96], societe[96];
	char affichage[200];	/* vide : calculé */
	char note[512];
	bool favori;
	char photo[80];		/* nom du fichier dans photos/, vide : monogramme */
	char photo_source[8];
	long cree_le, modifie_le;
	struct zct_numero *numeros;
	int n_numeros;
	struct zct_courriel *courriels;
	int n_courriels;
	struct zct_adresse *adresses;
	int n_adresses;
};

/* Une ligne de liste : ce qu'il faut pour la dessiner, rien de plus. */
struct zct_ligne {
	int64_t id;
	char affichage[200], tri[200];
	char prenom[96], nom[96];
	char photo[80];
	bool favori;
	char numero[48], type[12];	/* le numéro principal, s'il y en a un */
	int64_t numero_id;
};
typedef bool (*zct_ligne_f)(const struct zct_ligne *l, void *arg);	/* faux : arrêter */

void zct_contact_init(struct zct_contact *c);
void zct_contact_liberer(struct zct_contact *c);
struct zct_numero *zct_contact_ajouter_numero(struct zct_contact *c, const char *type, const char *numero);
struct zct_courriel *zct_contact_ajouter_courriel(struct zct_contact *c, const char *type, const char *adresse);
struct zct_adresse *zct_contact_ajouter_adresse(struct zct_contact *c, const char *type, const char *libre);
void zct_contact_retirer_numero(struct zct_contact *c, int i);
void zct_contact_retirer_courriel(struct zct_contact *c, int i);
void zct_contact_retirer_adresse(struct zct_contact *c, int i);
/* Ce que les listes montrent : prénom et nom, sinon surnom, société, numéro. */
void zct_affichage(char *out, size_t n, const struct zct_contact *c);

int zct_contact_lire(zct *t, int64_t id, struct zct_contact *c);
/* Crée (id 0) ou met à jour. Les numéros gardent leur identifiant : une tuile
 * d'appel rapide posée sur l'un d'eux reste. c->id et les id sont remplis. */
int zct_contact_enregistrer(zct *t, struct zct_contact *c);
/* Fiche locale : effacée. Fiche Google : marquée supprimée (elle ne revient pas). */
int zct_contact_supprimer(zct *t, int64_t id);
int zct_contact_favori(zct *t, int64_t id, bool favori);
int zct_contact_photo(zct *t, int64_t id, const char *fichier, const char *source);
int zct_contact_compter(zct *t);
/* filtre : NULL ou texte tapé (plié ici ; chiffres : cherchés dans les numéros).
 * Ordre : tri. favoris : 1 seulement eux, 0 tous. */
int zct_contact_lister(zct *t, const char *filtre, int favoris, int decalage, int limite,
		zct_ligne_f f, void *arg);
/* La fiche à qui est ce numéro (la plus anciennement créée s'il y en a deux). */
int zct_contact_du_numero(zct *t, const char *numero, struct zct_ligne *l);
/* Suggestions du clavier de Téléphone : les chiffres tapés, lus comme un
 * morceau de numéro ou comme les lettres des touches (2 = abc…). */
int zct_contact_suggerer(zct *t, const char *chiffres, int limite, zct_ligne_f f, void *arg);

/* Appel rapide : rangs 1 à 9 = touches du clavier (1 : messagerie vocale, 2 à
 * 9 : appui long), puis les tuiles suivantes. */
struct zct_rapide {
	int rang;
	int64_t numero_id, contact_id;	/* 0 : numéro sans fiche */
	char numero[48], type[12];
	char affichage[200], prenom[96], nom[96], photo[80];
};
typedef bool (*zct_rapide_f)(const struct zct_rapide *r, void *arg);
int zct_rapide_lister(zct *t, zct_rapide_f f, void *arg);
int zct_rapide_lire(zct *t, int rang, struct zct_rapide *r);
/* rang 0 : le premier rang libre à partir de 2. numero_id ou numero, pas les deux. */
int zct_rapide_poser(zct *t, int rang, int64_t numero_id, const char *numero);
int zct_rapide_retirer(zct *t, int rang);
/* Le rang d'un numéro de fiche, 0 s'il n'en a pas. */
int zct_rapide_rang_de(zct *t, int64_t numero_id);

/* ---- appels (zct-appel.c) -------------------------------------------------- */

struct zct_appel {
	int64_t id;
	char sens[10];		/* entrant, sortant, manque */
	long debut, duree;
	char numero[48];	/* vide : numéro masqué */
	char fin[12];		/* "", ended, busy, drop, noanswer, unassigned, rejected */
	bool vu;
	int64_t contact_id;	/* 0 : pas de fiche */
	char affichage[200], prenom[96], nom[96], photo[80], type[12];
};
typedef bool (*zct_appel_f)(const struct zct_appel *a, void *arg);
/* Du plus récent au plus ancien, par tranches (decalage, limite). */
int zct_appel_lister(zct *t, int decalage, int limite, zct_appel_f f, void *arg);
int zct_appel_du_numero(zct *t, const char *numero, int limite, zct_appel_f f, void *arg);
int zct_appel_manques_non_vus(zct *t);
int zct_appel_tout_vu(zct *t);
int zct_appel_supprimer(zct *t, int64_t id);
int zct_appel_compter(zct *t);

/* ---- messages (zct-message.c) --------------------------------------------- */

struct zct_fil {
	int64_t id;
	char adresse[64];
	long dernier, lu_jusqu;
	int non_lus;
	char apercu[200];	/* début du dernier message */
	char etat[10];		/* état du dernier message */
	bool brouillon;
	int64_t contact_id;
	char affichage[200], prenom[96], nom[96], photo[80];
};
typedef bool (*zct_fil_f)(const struct zct_fil *f, void *arg);
struct zct_message {
	int64_t id, fil_id;
	char sens[8];		/* recu, envoye */
	char etat[10];		/* recu, attente, envoye, echec */
	long quand;
	const char *texte;	/* valable pendant le rappel */
	char jeton[24];
};
typedef bool (*zct_message_f)(const struct zct_message *m, void *arg);

int zct_fil_lister(zct *t, int decalage, int limite, zct_fil_f f, void *arg);
int zct_fil_de(zct *t, const char *adresse, bool creer, int64_t *fil_id);
int zct_fil_lire(zct *t, int64_t fil_id, struct zct_fil *f);
/* Les `limite` messages les plus récents après en avoir passé `decalage`, rendus du plus ancien au plus récent. */
int zct_fil_messages(zct *t, int64_t fil_id, int decalage, int limite, zct_message_f f, void *arg);
int zct_fil_marquer_lu(zct *t, int64_t fil_id);
int zct_fil_supprimer(zct *t, int64_t fil_id);
int zct_fil_brouillon(zct *t, int64_t fil_id, const char *texte);	/* "" : l'effacer */
int zct_fil_brouillon_lire(zct *t, int64_t fil_id, char *texte, size_t n);
int zct_message_non_lus(zct *t);
int zct_message_compter(zct *t);
/* jeton NULL : zmodemd ne sert pas les jetons (clé sms_jeton absente), le
 * message est rapproché de son verdict par la règle de la 0.5. */
/* Écrit le message « en attente » avec un jeton neuf (rendu dans jeton). La
 * commande au modem reste à envoyer : zct_modem_sms(). */
int zct_message_preparer(zct *t, const char *adresse, const char *texte, char jeton[24], int64_t *id);
int zct_message_verdict(zct *t, const char *jeton, bool envoye);
/* Renvoie le même message après un échec (pas un second message) : il
 * repasse « en attente » à l'heure d'aujourd'hui, avec un jeton neuf écrit
 * dans `jeton` (NULL : zmodemd sans jetons), un essai de plus. ZCT_OK ;
 * ZCT_ABSENT (pas de message envoyé de cet identifiant) ; ZCT_REFUS (il n'est
 * pas en échec). La commande au modem reste à envoyer : zct_modem_sms(). */
int zct_message_renvoyer(zct *t, int64_t id, char jeton[24]);
/* Un message par son identifiant ; son texte copié dans `texte` (m->texte y
 * pointe). ZCT_OK ou ZCT_ABSENT. */
int zct_message_lire(zct *t, int64_t id, struct zct_message *m, char *texte, size_t n);
/* Sa place dans le fil : combien de messages du même fil sont plus récents
 * (le `decalage` à donner à zct_fil_messages pour l'avoir en tête de
 * tranche) ; *fil_id reçoit son fil. >= 0, ou ZCT_ABSENT. */
int zct_message_place(zct *t, int64_t id, int64_t *fil_id);
/* Passé un délai sans verdict (900 s), « en attente » devient « échec ». */
int zct_message_perimer(zct *t, long delai);

/* ---- dépôts de zmodemd et reprise (zct-depot.c, zct-reprise.c) ------------ */

struct zct_rangement {
	int appels, recus, verdicts, ecartees;
	int reparees;		/* lignes à octet nul (remplacé par une espace) */
};
/* Range dans la base les lignes nouvelles des deux dépôts. */
int zct_ranger(zct *t, struct zct_rangement *r);

struct zct_reprise {
	int contacts, numeros, courriels, rapides, appels;
	int recus, envoyes, caches, fils, brouillons;
	int ecartees;		/* lignes sans nom ni numéro, comme la 0.5 les écartait */
	int reparees;		/* lignes dont des octets invalides ont été remplacés */
};
/* Reprend les fichiers de la 0.5 (dossier `ancien` et les deux dépôts), une
 * seule fois, en une transaction ; ils ne sont ni modifiés ni supprimés. */
int zct_reprendre(zct *t, struct zct_reprise *r);
bool zct_reprise_faite(zct *t);

/* ---- fiches de Google (zct-google.c) : pour l'outil zct-google seulement ---- */

struct zct_google_compte { int ajoutes, modifies, retires, inchanges; };
/* Une synchronisation : une transaction, ouverte par _debut, fermée par _fin. */
int zct_google_debut(zct *t);
int zct_google_fin(zct *t, bool valider);
/* Une fiche telle que Google la donne (uid « g:… », etag). complete : synchro
 * complète (une fiche d'etag connu n'est pas touchée) ; rebase : seule la
 * question a changé, prendre le nouvel etag sans toucher la fiche. */
int zct_google_fiche(zct *t, struct zct_contact *c, bool complete, bool rebase, struct zct_google_compte *k);
int zct_google_retirer(zct *t, const char *uid, struct zct_google_compte *k);
/* Synchro complète : retire les fiches Google qu'elle n'a pas citées. */
int zct_google_absents(zct *t, struct zct_google_compte *k);
int zct_google_connus(zct *t);
/* Reprise de state.json de la 0.5 : l'etag d'une fiche qui n'en a pas. */
int zct_google_etag(zct *t, const char *uid, const char *etag);
/* La photo Google d'une fiche (nom dans photos/, NULL : aucune) ; ZCT_REFUS
 * si la fiche a une photo choisie ici. */
int zct_google_photo(zct *t, const char *uid, const char *nom);
/* Déconnexion : les fiches Google deviennent locales, photos comprises. */
int zct_google_deconnexion(zct *t);

/* ---- vCard (zct-vcard.c) ---------------------------------------------------- */

/* vCard 3.0 ; contact_id 0 : toutes les fiches. Rend le nombre de fiches écrites. */
int zct_vcard_ecrire(zct *t, FILE *f, int64_t contact_id);
int zct_vcard_fichier(zct *t, const char *chemin, int64_t contact_id);

/* ---- modem (zct-modem.c) --------------------------------------------------- */

struct zct_modem {
	bool present;		/* le fichier d'état existe */
	char modem[16], sim[16], operateur[48], tech[12];
	int barres;
	bool enregistre, avion;
	char appel[12];		/* idle, dialing, ringing, incoming, active */
	char appel_numero[48];
	char appel_resultat[12];	/* ended, busy, drop */
	int sim_essais;		/* -1 : pas dit */
	char sim_pin[12];	/* "", envoye, faux, refuse */
	char pays[8];		/* sim_country ou MCC, si zmodemd le publie */
	char chemin_appel[16];	/* call_path : modem, volte, modem-urgence */
	bool sms_jeton;		/* zmodemd sert « smsj » (clé sms_jeton=1) */
	char ecc[64];		/* numéros d'urgence de la carte (EF_ECC), « 112,999 », si zmodemd les publie */
};
/* chemin NULL : $ZT_CELL_STATUS, sinon ZCT_MODEM_ETAT. */
void zct_modem_lire(struct zct_modem *m, const char *chemin);
/* Un numéro d'urgence (ceux que zmodemd connaît, docs/materiel/contrat-reseau.md) :
 * accepté par zmodemd dans tous les états de la carte. */
bool zct_urgence(const char *numero);
/* La même, plus les numéros d'urgence de la carte (clé ecc de l'état). */
bool zct_urgence_carte(const char *numero, const struct zct_modem *m);
/* La liste fixe, terminée par NULL (pour les essais). */
const char *const *zct_urgences(void);
/* Une ligne sur le tube de commande, sans attendre. tube NULL : $ZT_CELL_CTL, sinon ZCT_MODEM_TUBE. */
bool zct_modem_dire(const char *tube, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
bool zct_modem_appeler(const char *tube, const char *numero);
/* avec_jeton : « smsj JETON NUMÉRO TEXTE » (zmodemd de la 0.6) ; sinon « smse ». */
bool zct_modem_sms(const char *tube, const char *numero, const char *texte, const char *jeton);
/* Le code PIN de la carte : 4 à 8 chiffres, sur son tube à part ; jamais gardé. */
bool zct_modem_pin(const char *tube, const char *code);
/* Lancer un autre programme : zc_lancer (applis/commun/zc-util.h). */
/* inotify sur le dossier de l'état (remplacé par rename) ; -1 si impossible. */
int zct_modem_fd(const char *chemin);
/* Vide le descripteur ; vrai si l'état a été remplacé. */
bool zct_modem_change(int fd);

#endif

/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * zbt : le client Bluetooth de ztOS.
 *
 * Parle à bluetoothd par D-Bus (sd-bus, libsystemd), sans lancer aucun
 * programme et sans interroger périodiquement : tout arrive par les signaux
 * de bluetoothd (InterfacesAdded, InterfacesRemoved, PropertiesChanged).
 *
 * Deux clients prévus : la page Bluetooth des Paramètres et le shell
 * (tuile, barre d'état). Chacun ouvre son propre zbt.
 *
 * Boucle : zbt ne crée ni fil ni boucle. L'appelant surveille zbt_fd()
 * (avec zbt_evenements()), se réveille au plus tard après zbt_delai_ms(),
 * et appelle zbt_traiter(). Les rappels ne sont appelés que depuis
 * zbt_traiter() (jamais depuis une demande).
 *
 * Étude : docs/etudes/etude-06-bluetooth.md, section 6.
 *
 * Written for ztOS by x13alx, with Claude (Anthropic), 2026-12-14.
 */
#ifndef ZTOS_APPLIS_COMMUN_BT_H
#define ZTOS_APPLIS_COMMUN_BT_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

struct zbt;
struct sd_bus;

/* Issue d'une demande. ZBT_OK seulement si bluetoothd a répondu sans erreur. */
enum zbt_issue {
	ZBT_OK = 0,
	ZBT_E_SERVICE,       /* bluetoothd absent, ou pas d'adaptateur */
	ZBT_E_OCCUPE,        /* une opération est déjà en cours */
	ZBT_E_PAS_PRET,      /* adaptateur éteint */
	ZBT_E_DEJA,          /* déjà appairé, déjà connecté */
	ZBT_E_INCONNU,       /* appareil inconnu de bluetoothd */
	ZBT_E_AUTH_ANNULEE,  /* appairage annulé (chez nous ou en face) */
	ZBT_E_AUTH_REFUSEE,  /* refusé en face, ou pas d'agent pour répondre */
	ZBT_E_AUTH_ECHEC,    /* code faux, clé refusée */
	ZBT_E_AUTH_DELAI,    /* personne n'a répondu à temps */
	ZBT_E_INJOIGNABLE,   /* l'appareil ne répond pas (éteint, trop loin) */
	ZBT_E_PROFIL,        /* aucun service commun à connecter */
	ZBT_E_NON_CONNECTE,
	ZBT_E_DELAI,         /* bluetoothd n'a pas répondu */
	ZBT_E_AUTRE,         /* voir le nom d'erreur donné au rappel */
};

/* Ce qui a été demandé (pour le rappel d'issue). */
enum zbt_op {
	ZBT_OP_ALIMENTER,
	ZBT_OP_RECHERCHER,
	ZBT_OP_VISIBLE,
	ZBT_OP_APPAIRER,
	ZBT_OP_CONFIANCE,
	ZBT_OP_CONNECTER,
	ZBT_OP_DECONNECTER,
	ZBT_OP_OUBLIER,
	ZBT_OP_AGENT,        /* enregistrement de notre agent */
	ZBT_OP_APPELS,       /* zbt_connecter_appels */
	ZBT_OP_APPELS_FIN,   /* zbt_deconnecter_appels */
};

enum zbt_evenement {
	ZBT_EV_AJOUT,
	ZBT_EV_CHANGE,
	ZBT_EV_RETRAIT,      /* l'appareil n'est plus valable après le rappel */
};

/* Type d'appareil, déduit de la classe (classique) ou de l'apparence (LE). */
enum zbt_type {
	ZBT_T_INCONNU = 0,
	ZBT_T_TELEPHONE,
	ZBT_T_ORDINATEUR,
	ZBT_T_TABLETTE,
	ZBT_T_CASQUE,        /* avec micro */
	ZBT_T_ECOUTEURS,
	ZBT_T_ENCEINTE,
	ZBT_T_CLAVIER,
	ZBT_T_SOURIS,
	ZBT_T_MANETTE,
	ZBT_T_MONTRE,
	ZBT_T_CAPTEUR,
	ZBT_T_TELEVISION,
	ZBT_T_VOITURE,
	ZBT_T_IMPRIMANTE,
	ZBT_T_AUTRE,         /* type donné, mais hors de nos catégories */
	ZBT_T_NB
};

/* Ce que l'appareil sait faire (d'après ses UUID). */
#define ZBT_S_AUDIO       (1u << 0)  /* reçoit du son (A2DP) */
#define ZBT_S_SOURCE      (1u << 1)  /* envoie du son (A2DP) */
#define ZBT_S_MAINS_LIBRES (1u << 2) /* appels (HFP, HSP) */
#define ZBT_S_COMMANDES   (1u << 3)  /* lecture, pause (AVRCP) */
#define ZBT_S_SAISIE      (1u << 4)  /* clavier, souris, manette (HID, HoG) */
#define ZBT_S_FICHIERS    (1u << 5)  /* envoi de fichiers (OPP) */
#define ZBT_S_RESEAU      (1u << 6)  /* partage de connexion (PAN) */
#define ZBT_S_BATTERIE    (1u << 7)
#define ZBT_S_CONTACTS    (1u << 8)  /* répertoire, messages (PBAP, MAP) */
/* Précisent ZBT_S_MAINS_LIBRES côté appareil distant (casque, voiture) :
 * mains libres (HFP, 0x111e) et micro-casque (HSP, 0x1108). Servent à
 * zbt_connecter_appels ; les rôles « passerelle » (0x111f, 0x1112, un
 * autre téléphone) n'en posent aucun. */
#define ZBT_S_HFP         (1u << 9)
#define ZBT_S_HSP         (1u << 10)

struct zbt_appareil {
	char chemin[128];        /* chemin D-Bus, identifiant de l'appareil */
	char adresse[18];
	bool adresse_aleatoire;  /* AddressType « random » */
	bool a_nom;              /* false : l'appareil ne donne aucun nom */
	char nom[96];
	char alias[96];          /* toujours rempli (l'adresse, faute de nom) */
	char icone[40];          /* Icon de bluetoothd, repli pour le type */
	bool a_classe, a_apparence, a_rssi, a_puissance, a_fabricant;
	uint32_t classe;
	uint16_t apparence;
	int16_t rssi;
	int16_t puissance;       /* TxPower */
	uint16_t fabricant;      /* premier numéro de ManufacturerData */
	char modalias[48];
	uint32_t services;       /* ZBT_S_* */
	bool appaire, lie, confiance, bloque, connecte, services_resolus;
	int batterie;            /* pourcentage, -1 si inconnu */
	enum zbt_type type;
	void *client;            /* libre pour l'appelant */
};

struct zbt_etat {
	bool service;            /* bluetoothd présent sur le bus */
	bool adaptateur;
	bool allume;
	bool recherche;
	bool visible;
	char nom[96];            /* nom du téléphone vu par les autres */
	unsigned connus;         /* appareils connus de bluetoothd */
	unsigned connectes;
	char nom_connecte[96];   /* alias du premier appareil connecté */
	int batterie_connecte;   /* sa batterie, -1 si inconnue */
};

/* Demande de l'agent : ce que la personne doit voir ou saisir. */
enum zbt_demande_type {
	ZBT_D_CONFIRMER,     /* « ce code est-il affiché en face ? » oui / non */
	ZBT_D_SAISIR_CODE,   /* saisir le code à six chiffres affiché en face */
	ZBT_D_SAISIR_PIN,    /* saisir un code PIN (anciens appareils) */
	ZBT_D_AFFICHER,      /* afficher le code, à taper en face ; pas de réponse */
	ZBT_D_AUTORISER,     /* accepter l'appairage demandé par l'appareil */
	ZBT_D_SERVICE,       /* accepter qu'un appareil non approuvé se connecte */
	ZBT_D_FIN,           /* la demande en cours n'a plus lieu d'être */
};

struct zbt_demande {
	enum zbt_demande_type type;
	const struct zbt_appareil *appareil; /* NULL si inconnu */
	char code[17];       /* à afficher (CONFIRMER, AFFICHER), six chiffres */
	unsigned saisis;     /* AFFICHER : chiffres déjà tapés en face */
	uint32_t services;   /* SERVICE : ZBT_S_* du service demandé */
};

struct zbt_rappels {
	/* L'adaptateur ou le service a changé : relire zbt_etat(). */
	void (*etat)(void *u);
	void (*appareil)(void *u, const struct zbt_appareil *a,
			 enum zbt_evenement ev);
	/* Fin d'une demande. erreur : nom D-Bus rendu par bluetoothd, ou NULL. */
	void (*issue)(void *u, enum zbt_op op, const char *chemin,
		      enum zbt_issue issue, const char *erreur);
	/* Répondre par zbt_repondre(), sauf ZBT_D_AFFICHER et ZBT_D_FIN. */
	void (*demande)(void *u, const struct zbt_demande *d);
};

/* Options de zbt_ouvrir. */
#define ZBT_AGENT        (1u << 0)  /* enregistrer notre agent d'appairage */
#define ZBT_AGENT_DEFAUT (1u << 1)  /* et répondre aussi aux appairages demandés
				       par les autres appareils */

/* Ouvre sur le bus système. NULL en cas d'échec (errno posé). */
struct zbt *zbt_ouvrir(const struct zbt_rappels *r, void *u, unsigned options);
/* Ouvre sur un bus donné (banc d'essai) ; zbt prend une référence. */
struct zbt *zbt_ouvrir_sur(struct sd_bus *bus, const struct zbt_rappels *r,
			   void *u, unsigned options);
/* Depuis un rappel : plus aucun rappel, la fermeture se fait à la sortie de
 * zbt_traiter(), qui rend alors -ECANCELED ; z n'est plus à utiliser. */
void zbt_fermer(struct zbt *z);

int zbt_fd(struct zbt *z);
int zbt_evenements(struct zbt *z);  /* POLLIN, POLLOUT */
int zbt_delai_ms(struct zbt *z);    /* -1 : aucun */
/* < 0 : le bus est perdu ; -ECANCELED : zbt_fermer() appelé depuis un rappel,
 * z est libéré. Une demande de l'agent sans réponse de la personne est
 * refusée après ZBT_DELAI_AGENT_MS (60 s), avec un rappel ZBT_D_FIN. Les noms
 * d'appareils sont rendus sans caractère de contrôle ni marque de direction,
 * et toujours en UTF-8 entier. */
int zbt_traiter(struct zbt *z);

void zbt_etat(struct zbt *z, struct zbt_etat *e);

/*
 * Liste triée : connectés, puis appairés, puis les autres par signal
 * décroissant, puis par alias. Rend le nombre total d'appareils retenus
 * (qui peut dépasser max : aucun plafond interne).
 */
#define ZBT_L_SANS_NOM   (1u << 0)  /* inclure ceux qui ne donnent aucun nom */
#define ZBT_L_APPAIRES   (1u << 1)  /* seulement les appairés */
size_t zbt_liste(struct zbt *z, const struct zbt_appareil **t, size_t max,
		 unsigned filtre);
const struct zbt_appareil *zbt_trouver(struct zbt *z, const char *chemin);
/* Appareils sans nom écartés par zbt_liste sans ZBT_L_SANS_NOM. */
size_t zbt_sans_nom(struct zbt *z);
void zbt_poser_client(struct zbt *z, const char *chemin, void *client);

/* Demandes : rendent ZBT_OK si la demande est partie ; l'issue arrive par le
 * rappel. Toute autre valeur : rien n'est parti, aucun rappel. */
enum zbt_issue zbt_alimenter(struct zbt *z, bool marche);
enum zbt_issue zbt_rechercher(struct zbt *z, bool marche);
/* Visible des autres pendant « secondes » (0 : plus visible). */
enum zbt_issue zbt_visible(struct zbt *z, unsigned secondes);
/*
 * Appairage en trois étapes aux issues distinctes :
 *   ZBT_OP_APPAIRER  (sautée si l'appareil est déjà appairé),
 *   ZBT_OP_CONFIANCE (dite seulement si elle échoue),
 *   ZBT_OP_CONNECTER (après la découverte des services).
 * « Appairé, connexion impossible » n'est donc pas « appairage impossible ».
 */
enum zbt_issue zbt_appairer(struct zbt *z, const char *chemin);
enum zbt_issue zbt_annuler_appairage(struct zbt *z);
enum zbt_issue zbt_connecter(struct zbt *z, const char *chemin);
enum zbt_issue zbt_deconnecter(struct zbt *z, const char *chemin);
/*
 * Le profil des appels seul (HFP, sinon HSP), pour un casque relié en
 * musique seulement, ou pour le rendre au téléphone après un appel :
 * ConnectProfile / DisconnectProfile de bluetoothd, UUID distant 0x111e
 * (HFP) de préférence, 0x1108 (HSP) sinon. Rend ZBT_E_PROFIL sans rien
 * envoyer si l'appareil n'annonce ni l'un ni l'autre. Le côté téléphone
 * du profil (passerelle, hfp_ag) est celui de PipeWire ; sans lui,
 * bluetoothd répond NotAvailable : ZBT_E_PROFIL aussi.
 */
enum zbt_issue zbt_connecter_appels(struct zbt *z, const char *chemin);
enum zbt_issue zbt_deconnecter_appels(struct zbt *z, const char *chemin);
/* Retire l'appareil et sa clé ; vaut pour tout appareil connu, appairé ou non. */
enum zbt_issue zbt_oublier(struct zbt *z, const char *chemin);
/* Réponse à une demande de l'agent. saisie : le code tapé, ou NULL. */
void zbt_repondre(struct zbt *z, bool accepte, const char *saisie);

/* Fabricant, d'après la base de systemd (hwdb) : registre de l'IEEE pour une
 * adresse publique, numéro de fabricant du Bluetooth SIG sinon. Rend false si
 * rien n'est connu. sur : true si le nom vient de l'adresse (le constructeur
 * de la puce radio), false s'il vient des données annoncées (souvent l'auteur
 * du protocole : Apple, Google, Microsoft). */
bool zbt_fabricant(const struct zbt_appareil *a, char *nom, size_t taille,
		   bool *sur);

/* Clés de texte stables, à traduire par l'appelant (« bt_type_casque »…). */
const char *zbt_type_cle(enum zbt_type t);
const char *zbt_issue_cle(enum zbt_issue i);
enum zbt_type zbt_type_de(bool a_classe, uint32_t classe, bool a_apparence,
			  uint16_t apparence, const char *icone);
uint32_t zbt_service_de(const char *uuid);
/* Adresse masquée pour un journal (« XX:XX:XX:XX:XX:XX ») : règle 3. */
void zbt_masquer(const char *adresse, char *sortie, size_t taille);

#ifdef __cplusplus
}
#endif

#endif

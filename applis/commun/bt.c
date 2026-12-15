// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zbt : le client Bluetooth de ztOS. Voir bt.h.
 *
 * Écrit pour ztOS d'après l'interface D-Bus documentée de BlueZ 5.88
 * (doc/org.bluez.Adapter.rst, Device.rst, Agent.rst, AgentManager.rst) et
 * après lecture de son client (client/main.c, client/agent.c) et de son
 * gestionnaire d'objets (gdbus/client.c). Aucun code n'en est repris :
 * BlueZ s'appuie sur libdbus et GLib, zbt sur sd-bus.
 *
 * Ce que zbt fait autrement que « bluetoothctl » lancé par l'interface :
 *  - l'agent est vraiment enregistré (bluetoothctl ne l'enregistre pas quand
 *    la commande est passée en argument) ;
 *  - appairage, confiance et connexion ont chacun leur issue ;
 *  - la connexion attend la découverte des services ;
 *  - aucun plafond sur le nombre d'appareils ; les appairés d'abord ;
 *  - « sans nom » se lit sur l'absence de la propriété Name.
 *
 * Written for ztOS by x13alx, with Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "bt.h"

#include <ctype.h>
#include <errno.h>
#include <poll.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <time.h>

#include <systemd/sd-bus.h>
#include <systemd/sd-hwdb.h>

#define BLUEZ          "org.bluez"
#define I_ADAPTATEUR   "org.bluez.Adapter1"
#define I_APPAREIL     "org.bluez.Device1"
#define I_BATTERIE     "org.bluez.Battery1"
#define I_AGENTS       "org.bluez.AgentManager1"
#define I_AGENT        "org.bluez.Agent1"
#define I_PROPS        "org.freedesktop.DBus.Properties"
#define I_OBJETS       "org.freedesktop.DBus.ObjectManager"
#define CHEMIN_AGENT   "/org/zrn/zbt/agent"
#define E_REFUS        "org.bluez.Error.Rejected"

#define USEC           1000000ULL
#define DELAI_APPEL    (25 * USEC)
/* Un appairage attend la personne (code à comparer, à saisir). */
#define DELAI_APPAIRAGE (90 * USEC)
/* Attente de ServicesResolved entre l'appairage et la connexion. */
#ifndef ZBT_DELAI_SERVICES_MS
#define ZBT_DELAI_SERVICES_MS 8000
#endif
#define DELAI_SERVICES (ZBT_DELAI_SERVICES_MS * 1000ULL)
/* Une demande de l'agent sans réponse de la personne : refusée après ce délai
 * (revue du shell 5, R3 ; bluetoothd en a un, mais une demande qu'il ne
 * rappelle pas, ou un Cancel perdu, garderait l'agent occupé pour toujours). */
#ifndef ZBT_DELAI_AGENT_MS
#define ZBT_DELAI_AGENT_MS 60000
#endif

enum {
	SEQ_AUCUNE = 0,
	SEQ_ARRET_RECHERCHE,
	SEQ_APPAIRAGE,
	SEQ_SERVICES,
	SEQ_CONNEXION,
};

/* Drapeaux d'un appel en cours. */
#define AP_SEQ      (1u << 0)  /* fait partie de la séquence d'appairage */
#define AP_MUET     (1u << 1)  /* pas de rappel d'issue en cas de succès */
#define AP_MUET_TOUT (1u << 2) /* pas de rappel du tout */

struct appel {
	struct appel *suivant;
	struct zbt *z;
	sd_bus_slot *slot;
	enum zbt_op op;
	unsigned drapeaux;
	int valeur;            /* ce qui était demandé (marche / arrêt) */
	unsigned seq_num;      /* AP_SEQ : la séquence qui l'a lancé (revue R4) */
	char chemin[128];
};

struct zbt {
	sd_bus *bus;
	struct zbt_rappels r;
	void *u;
	unsigned options;

	sd_bus_slot *s_ajout, *s_retrait, *s_props, *s_nom, *s_agent;
	struct appel *appels;

	bool service;
	char proprietaire[72];   /* nom unique de bluetoothd sur le bus */
	bool a_adaptateur;
	char adaptateur[128];
	bool allume, recherche, visible;
	bool recherche_a_nous;
	char nom[96];

	struct zbt_appareil **app;
	size_t nb, place;

	bool agent_objet, agent_demande, agent_inscrit;
	sd_bus_message *attente;
	enum zbt_demande_type attente_type;
	uint64_t attente_echeance;

	int seq;
	unsigned seq_num;        /* numéro de la séquence en cours (revue R4) */
	char seq_chemin[128];
	uint64_t seq_echeance;

	/* zbt_fermer depuis un rappel : la fermeture attend la fin de zbt_traiter (R5) */
	bool dans_traiter, fermer_apres;
};

static uint64_t maintenant(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return (uint64_t)t.tv_sec * USEC + (uint64_t)t.tv_nsec / 1000;
}

/* Copie bornée, coupée sur une limite de caractère UTF-8 : un nom trop long
 * ne finit jamais par un caractère à moitié (revue du shell 5, R1 : Pango le
 * signale, sd-bus refuse de le renvoyer). */
static void copier(char *d, size_t n, const char *s)
{
	size_t l;

	if (!n)
		return;
	if (!s)
		s = "";
	l = strlen(s);
	if (l >= n) {
		l = n - 1;
		/* recule jusqu'au début d'un caractère : jamais un octet 10xxxxxx */
		while (l > 0 && ((unsigned char)s[l] & 0xC0) == 0x80)
			l--;
	}
	memcpy(d, s, l);
	d[l] = 0;
}

/*
 * Un nom venu d'un appareil, rendu sans danger à l'affichage (revue R2) :
 * caractères de contrôle remplacés par une espace ; marques de direction
 * retirées (U+200E, U+200F, U+202A à U+202E, U+2066 à U+2069, U+061C), qui
 * font lire « txt.exe » comme « exe.txt ». Sur place ; le texte ne grandit pas.
 */
static void nettoyer_nom(char *s)
{
	unsigned char *l = (unsigned char *)s, *e = l;

	while (*l) {
		if (*l < 0x20 || *l == 0x7f) {
			*e++ = ' ';
			l++;
		} else if (l[0] == 0xE2 && l[1] == 0x80
			   && (l[2] == 0x8E || l[2] == 0x8F || (l[2] >= 0xAA && l[2] <= 0xAE))) {
			l += 3;
		} else if (l[0] == 0xE2 && l[1] == 0x81 && l[2] >= 0xA6 && l[2] <= 0xA9) {
			l += 3;
		} else if (l[0] == 0xD8 && l[1] == 0x9C) {
			l += 2;
		} else {
			*e++ = *l++;
		}
	}
	*e = 0;
}

/* ------------------------------------------------------------------ */
/* Tables : types, services, issues                                    */
/* ------------------------------------------------------------------ */

/*
 * Classe d'un appareil classique (« Class of Device », Assigned Numbers du
 * Bluetooth SIG, section 2.8) : bits 12 à 8, la famille ; bits 7 à 2, le
 * détail. La première ligne qui convient l'emporte.
 */
static const struct {
	uint32_t masque, valeur;
	enum zbt_type type;
} t_classe[] = {
	{ 0x1ffc, 0x011c, ZBT_T_TABLETTE },    /* ordinateur, tablette */
	{ 0x1ffc, 0x0118, ZBT_T_MONTRE },      /* ordinateur porté */
	{ 0x1f00, 0x0100, ZBT_T_ORDINATEUR },
	{ 0x1f00, 0x0200, ZBT_T_TELEPHONE },
	{ 0x1ffc, 0x0404, ZBT_T_CASQUE },      /* micro-casque */
	{ 0x1ffc, 0x0408, ZBT_T_CASQUE },      /* mains libres */
	{ 0x1ffc, 0x0414, ZBT_T_ENCEINTE },    /* haut-parleur */
	{ 0x1ffc, 0x0418, ZBT_T_ECOUTEURS },
	{ 0x1ffc, 0x041c, ZBT_T_ENCEINTE },    /* audio portable */
	{ 0x1ffc, 0x0420, ZBT_T_VOITURE },     /* autoradio */
	{ 0x1ffc, 0x0424, ZBT_T_TELEVISION },  /* décodeur */
	{ 0x1ffc, 0x0428, ZBT_T_ENCEINTE },    /* chaîne hi-fi */
	{ 0x1ffc, 0x0438, ZBT_T_TELEVISION },  /* écran */
	{ 0x1ffc, 0x043c, ZBT_T_TELEVISION },  /* écran avec haut-parleurs */
	{ 0x1fc0, 0x0540, ZBT_T_CLAVIER },
	{ 0x1fc0, 0x0580, ZBT_T_SOURIS },
	{ 0x1fc0, 0x05c0, ZBT_T_CLAVIER },     /* clavier et pointeur */
	{ 0x1ffc, 0x0504, ZBT_T_MANETTE },     /* manche */
	{ 0x1ffc, 0x0508, ZBT_T_MANETTE },
	{ 0x1f80, 0x0680, ZBT_T_IMPRIMANTE },
	{ 0x1ffc, 0x0704, ZBT_T_MONTRE },
	{ 0x1f00, 0x0900, ZBT_T_CAPTEUR },     /* santé */
};

/*
 * Apparence d'un appareil basse consommation (Assigned Numbers, section
 * 2.6) : bits 15 à 6, la catégorie ; bits 5 à 0, le détail (0xff : tous).
 * Valeurs recoupées avec la table de BlueZ (src/shared/util.c).
 */
static const struct {
	uint16_t categorie;
	uint8_t detail;
	enum zbt_type type;
} t_apparence[] = {
	{ 0x01, 0xff, ZBT_T_TELEPHONE },
	{ 0x02, 0x07, ZBT_T_TABLETTE },
	{ 0x02, 0x06, ZBT_T_MONTRE },
	{ 0x02, 0xff, ZBT_T_ORDINATEUR },
	{ 0x03, 0xff, ZBT_T_MONTRE },
	{ 0x0c, 0xff, ZBT_T_CAPTEUR },     /* thermomètre */
	{ 0x0d, 0xff, ZBT_T_CAPTEUR },     /* cardiofréquencemètre */
	{ 0x0e, 0xff, ZBT_T_CAPTEUR },     /* tensiomètre */
	{ 0x0f, 0x01, ZBT_T_CLAVIER },
	{ 0x0f, 0x02, ZBT_T_SOURIS },
	{ 0x0f, 0x03, ZBT_T_MANETTE },
	{ 0x0f, 0x04, ZBT_T_MANETTE },
	{ 0x11, 0xff, ZBT_T_CAPTEUR },     /* course */
	{ 0x12, 0xff, ZBT_T_CAPTEUR },     /* vélo */
	{ 0x15, 0xff, ZBT_T_CAPTEUR },
	{ 0x21, 0xff, ZBT_T_ENCEINTE },    /* sortie audio */
	{ 0x23, 0xff, ZBT_T_VOITURE },     /* véhicule à moteur */
	{ 0x25, 0x02, ZBT_T_CASQUE },      /* audio porté : micro-casque */
	{ 0x25, 0xff, ZBT_T_ECOUTEURS },   /* audio porté : le reste */
	{ 0x28, 0xff, ZBT_T_TELEVISION },  /* écran */
};

/* Repli : l'icône calculée par bluetoothd (src/dbus-common.c). */
static const struct {
	const char *icone;
	enum zbt_type type;
} t_icone[] = {
	{ "audio-headset", ZBT_T_CASQUE },
	{ "audio-headphones", ZBT_T_ECOUTEURS },
	{ "audio-card", ZBT_T_ENCEINTE },
	{ "phone", ZBT_T_TELEPHONE },
	{ "computer", ZBT_T_ORDINATEUR },
	{ "input-keyboard", ZBT_T_CLAVIER },
	{ "input-mouse", ZBT_T_SOURIS },
	{ "input-gaming", ZBT_T_MANETTE },
	{ "printer", ZBT_T_IMPRIMANTE },
	{ "video-display", ZBT_T_TELEVISION },
};

enum zbt_type zbt_type_de(bool a_classe, uint32_t classe, bool a_apparence,
			  uint16_t apparence, const char *icone)
{
	size_t i;

	if (a_classe && (classe & 0x1f00)) {
		for (i = 0; i < sizeof(t_classe) / sizeof(t_classe[0]); i++)
			if ((classe & t_classe[i].masque) == t_classe[i].valeur)
				return t_classe[i].type;
		if ((classe & 0x1f00) != 0x1f00)
			return ZBT_T_AUTRE;
	}
	if (a_apparence && apparence) {
		uint16_t c = apparence >> 6;
		uint8_t d = apparence & 0x3f;

		for (i = 0; i < sizeof(t_apparence) / sizeof(t_apparence[0]); i++)
			if (t_apparence[i].categorie == c &&
			    (t_apparence[i].detail == 0xff ||
			     t_apparence[i].detail == d))
				return t_apparence[i].type;
		return ZBT_T_AUTRE;
	}
	if (icone && *icone) {
		for (i = 0; i < sizeof(t_icone) / sizeof(t_icone[0]); i++)
			if (!strcmp(icone, t_icone[i].icone))
				return t_icone[i].type;
		return ZBT_T_AUTRE;
	}
	return ZBT_T_INCONNU;
}

const char *zbt_type_cle(enum zbt_type t)
{
	static const char *const cles[ZBT_T_NB] = {
		[ZBT_T_INCONNU] = "bt_type_inconnu",
		[ZBT_T_TELEPHONE] = "bt_type_telephone",
		[ZBT_T_ORDINATEUR] = "bt_type_ordinateur",
		[ZBT_T_TABLETTE] = "bt_type_tablette",
		[ZBT_T_CASQUE] = "bt_type_casque",
		[ZBT_T_ECOUTEURS] = "bt_type_ecouteurs",
		[ZBT_T_ENCEINTE] = "bt_type_enceinte",
		[ZBT_T_CLAVIER] = "bt_type_clavier",
		[ZBT_T_SOURIS] = "bt_type_souris",
		[ZBT_T_MANETTE] = "bt_type_manette",
		[ZBT_T_MONTRE] = "bt_type_montre",
		[ZBT_T_CAPTEUR] = "bt_type_capteur",
		[ZBT_T_TELEVISION] = "bt_type_television",
		[ZBT_T_VOITURE] = "bt_type_voiture",
		[ZBT_T_IMPRIMANTE] = "bt_type_imprimante",
		[ZBT_T_AUTRE] = "bt_type_autre",
	};

	if ((unsigned)t >= ZBT_T_NB)
		t = ZBT_T_INCONNU;
	return cles[t];
}

const char *zbt_issue_cle(enum zbt_issue i)
{
	switch (i) {
	case ZBT_OK: return "bt_issue_ok";
	case ZBT_E_SERVICE: return "bt_issue_service";
	case ZBT_E_OCCUPE: return "bt_issue_occupe";
	case ZBT_E_PAS_PRET: return "bt_issue_pas_pret";
	case ZBT_E_DEJA: return "bt_issue_deja";
	case ZBT_E_INCONNU: return "bt_issue_inconnu";
	case ZBT_E_AUTH_ANNULEE: return "bt_issue_auth_annulee";
	case ZBT_E_AUTH_REFUSEE: return "bt_issue_auth_refusee";
	case ZBT_E_AUTH_ECHEC: return "bt_issue_auth_echec";
	case ZBT_E_AUTH_DELAI: return "bt_issue_auth_delai";
	case ZBT_E_INJOIGNABLE: return "bt_issue_injoignable";
	case ZBT_E_PROFIL: return "bt_issue_profil";
	case ZBT_E_NON_CONNECTE: return "bt_issue_non_connecte";
	case ZBT_E_DELAI: return "bt_issue_delai";
	case ZBT_E_AUTRE: break;
	}
	return "bt_issue_autre";
}

/* UUID de service sur 16 bits (Assigned Numbers, section 3). */
static const struct {
	uint16_t uuid;
	uint32_t service;
} t_service[] = {
	{ 0x110b, ZBT_S_AUDIO },         /* Audio Sink */
	{ 0x110a, ZBT_S_SOURCE },        /* Audio Source */
	{ 0x1108, ZBT_S_MAINS_LIBRES | ZBT_S_HSP },  /* Headset */
	{ 0x1112, ZBT_S_MAINS_LIBRES },  /* Headset AG */
	{ 0x111e, ZBT_S_MAINS_LIBRES | ZBT_S_HFP },  /* Handsfree */
	{ 0x111f, ZBT_S_MAINS_LIBRES },  /* Handsfree AG */
	{ 0x110c, ZBT_S_COMMANDES },     /* A/V Remote Control Target */
	{ 0x110e, ZBT_S_COMMANDES },     /* A/V Remote Control */
	{ 0x1124, ZBT_S_SAISIE },        /* HID */
	{ 0x1812, ZBT_S_SAISIE },        /* HID over GATT */
	{ 0x1105, ZBT_S_FICHIERS },      /* OBEX Object Push */
	{ 0x1115, ZBT_S_RESEAU },        /* PANU */
	{ 0x1116, ZBT_S_RESEAU },        /* NAP */
	{ 0x180f, ZBT_S_BATTERIE },
	{ 0x112f, ZBT_S_CONTACTS },      /* Phonebook Access Server */
	{ 0x1132, ZBT_S_CONTACTS },      /* Message Access Server */
};

uint32_t zbt_service_de(const char *uuid)
{
	unsigned long v;
	char *fin;
	size_t i;

	if (!uuid || strlen(uuid) != 36 ||
	    strcasecmp(uuid + 8, "-0000-1000-8000-00805f9b34fb"))
		return 0;
	v = strtoul(uuid, &fin, 16);
	if (fin != uuid + 8 || v > 0xffff)
		return 0;
	for (i = 0; i < sizeof(t_service) / sizeof(t_service[0]); i++)
		if (t_service[i].uuid == v)
			return t_service[i].service;
	return 0;
}

void zbt_masquer(const char *adresse, char *sortie, size_t taille)
{
	(void)adresse;
	copier(sortie, taille, "XX:XX:XX:XX:XX:XX");
}

static enum zbt_issue issue_de(const sd_bus_error *e)
{
	static const struct {
		const char *nom;
		enum zbt_issue issue;
	} t[] = {
		{ "org.bluez.Error.InProgress", ZBT_E_OCCUPE },
		{ "org.bluez.Error.NotReady", ZBT_E_PAS_PRET },
		{ "org.bluez.Error.AlreadyExists", ZBT_E_DEJA },
		{ "org.bluez.Error.AlreadyConnected", ZBT_E_DEJA },
		{ "org.bluez.Error.DoesNotExist", ZBT_E_INCONNU },
		{ "org.bluez.Error.AuthenticationCanceled", ZBT_E_AUTH_ANNULEE },
		{ "org.bluez.Error.AuthenticationRejected", ZBT_E_AUTH_REFUSEE },
		{ "org.bluez.Error.AuthenticationFailed", ZBT_E_AUTH_ECHEC },
		{ "org.bluez.Error.AuthenticationTimeout", ZBT_E_AUTH_DELAI },
		{ "org.bluez.Error.ConnectionAttemptFailed", ZBT_E_INJOIGNABLE },
		{ "org.bluez.Error.NotConnected", ZBT_E_NON_CONNECTE },
		{ "org.bluez.Error.NotAvailable", ZBT_E_PROFIL },
		{ "org.bluez.Error.BREDR.ProfileUnavailable", ZBT_E_PROFIL },
		{ "org.freedesktop.DBus.Error.NoReply", ZBT_E_DELAI },
		{ "org.freedesktop.DBus.Error.Timeout", ZBT_E_DELAI },
		{ "org.freedesktop.DBus.Error.TimedOut", ZBT_E_DELAI },
		{ "org.freedesktop.DBus.Error.ServiceUnknown", ZBT_E_SERVICE },
		{ "org.freedesktop.DBus.Error.NameHasNoOwner", ZBT_E_SERVICE },
		{ "org.freedesktop.DBus.Error.UnknownObject", ZBT_E_INCONNU },
	};
	size_t i;

	if (!e || !e->name)
		return ZBT_E_AUTRE;
	for (i = 0; i < sizeof(t) / sizeof(t[0]); i++)
		if (!strcmp(e->name, t[i].nom))
			return t[i].issue;
	/*
	 * « Failed » : bluetoothd met la cause dans le message
	 * (« br-connection-page-timeout », « br-connection-profile-unavailable »,
	 * « le-connection-abort-by-local »…, src/error.c).
	 */
	if (!strcmp(e->name, "org.bluez.Error.Failed") && e->message) {
		if (strstr(e->message, "page-timeout") ||
		    strstr(e->message, "connection-timeout") ||
		    strstr(e->message, "host-down") ||
		    strstr(e->message, "refused"))
			return ZBT_E_INJOIGNABLE;
		if (strstr(e->message, "profile-unavailable"))
			return ZBT_E_PROFIL;
		if (strstr(e->message, "busy") ||
		    strstr(e->message, "already-in-progress"))
			return ZBT_E_OCCUPE;
		if (strstr(e->message, "not-powered") ||
		    strstr(e->message, "adapter-not-powered"))
			return ZBT_E_PAS_PRET;
	}
	return ZBT_E_AUTRE;
}

/* ------------------------------------------------------------------ */
/* Appareils                                                           */
/* ------------------------------------------------------------------ */

static struct zbt_appareil *chercher(struct zbt *z, const char *chemin)
{
	size_t i;

	if (!chemin)
		return NULL;
	for (i = 0; i < z->nb; i++)
		if (!strcmp(z->app[i]->chemin, chemin))
			return z->app[i];
	return NULL;
}

static struct zbt_appareil *creer(struct zbt *z, const char *chemin)
{
	struct zbt_appareil *a;

	if (strlen(chemin) >= sizeof(a->chemin))
		return NULL;
	if (z->nb == z->place) {
		size_t p = z->place ? z->place * 2 : 32;
		struct zbt_appareil **t = realloc(z->app, p * sizeof(*t));

		if (!t)
			return NULL;
		z->app = t;
		z->place = p;
	}
	a = calloc(1, sizeof(*a));
	if (!a)
		return NULL;
	copier(a->chemin, sizeof(a->chemin), chemin);
	a->batterie = -1;
	z->app[z->nb++] = a;
	return a;
}

/* L'appareil dépend-il de notre adaptateur ? */
static bool a_nous(struct zbt *z, const struct zbt_appareil *a)
{
	size_t n;

	if (!z->a_adaptateur)
		return false;
	n = strlen(z->adaptateur);
	return !strncmp(a->chemin, z->adaptateur, n) && a->chemin[n] == '/';
}

static void dire_etat(struct zbt *z)
{
	if (z->r.etat)
		z->r.etat(z->u);
}

static void dire_appareil(struct zbt *z, const struct zbt_appareil *a,
			  enum zbt_evenement ev)
{
	if (z->r.appareil && a_nous(z, a) && a->adresse[0])
		z->r.appareil(z->u, a, ev);
}

static void dire_issue(struct zbt *z, enum zbt_op op, const char *chemin,
		       enum zbt_issue i, const char *erreur)
{
	if (z->r.issue)
		z->r.issue(z->u, op, chemin, i, erreur);
}

static void fin_demande(struct zbt *z, bool prevenir)
{
	struct zbt_demande d = { .type = ZBT_D_FIN };

	if (!z->attente)
		return;
	sd_bus_message_unref(z->attente);
	z->attente = NULL;
	if (prevenir && z->r.demande)
		z->r.demande(z->u, &d);
}

static void seq_avancer(struct zbt *z);

static void retirer(struct zbt *z, size_t i)
{
	struct zbt_appareil *a = z->app[i];

	z->app[i] = z->app[--z->nb];
	if (z->seq != SEQ_AUCUNE && !strcmp(z->seq_chemin, a->chemin) &&
	    z->seq == SEQ_SERVICES) {
		/* L'appareil a disparu entre l'appairage et la connexion. */
		z->seq = SEQ_AUCUNE;
		dire_issue(z, ZBT_OP_CONNECTER, a->chemin, ZBT_E_INCONNU, NULL);
	}
	dire_appareil(z, a, ZBT_EV_RETRAIT);
	free(a);
}

static void vider(struct zbt *z)
{
	while (z->nb)
		retirer(z, z->nb - 1);
}

/* ------------------------------------------------------------------ */
/* Lecture des propriétés                                              */
/* ------------------------------------------------------------------ */

/*
 * Parcourt un a{sv}. f lit la valeur (le message est placé sur le variant,
 * de signature sig) et rend 1 ; s'il rend 0, le variant est sauté.
 */
typedef int (*lecteur)(void *ctx, const char *cle, sd_bus_message *m,
		       const char *sig);

static int lire_dict(sd_bus_message *m, lecteur f, void *ctx)
{
	int r;

	r = sd_bus_message_enter_container(m, 'a', "{sv}");
	if (r < 0)
		return r;
	while ((r = sd_bus_message_enter_container(m, 'e', "sv")) > 0) {
		const char *cle, *sig = NULL;

		r = sd_bus_message_read_basic(m, 's', &cle);
		if (r < 0)
			return r;
		r = sd_bus_message_peek_type(m, NULL, &sig);
		if (r < 0)
			return r;
		r = f(ctx, cle, m, sig ? sig : "");
		if (r < 0)
			return r;
		if (r == 0) {
			r = sd_bus_message_skip(m, "v");
			if (r < 0)
				return r;
		}
		r = sd_bus_message_exit_container(m);
		if (r < 0)
			return r;
	}
	if (r < 0)
		return r;
	return sd_bus_message_exit_container(m);
}

static int lire_bool(sd_bus_message *m, const char *sig, bool *b)
{
	int v, r;

	if (strcmp(sig, "b"))
		return 0;
	r = sd_bus_message_read(m, "v", "b", &v);
	if (r < 0)
		return r;
	*b = !!v;
	return 1;
}

static int lire_chaine(sd_bus_message *m, const char *sig, char *d, size_t n)
{
	const char *s;
	int r;

	if (strcmp(sig, "s") && strcmp(sig, "o"))
		return 0;
	r = sd_bus_message_read(m, "v", sig, &s);
	if (r < 0)
		return r;
	copier(d, n, s);
	return 1;
}

struct ctx_adaptateur {
	struct zbt *z;
	bool change;
};

static int lire_adaptateur(void *ctx, const char *cle, sd_bus_message *m,
			   const char *sig)
{
	struct ctx_adaptateur *c = ctx;
	struct zbt *z = c->z;
	bool b;
	int r;

	if (!strcmp(cle, "Powered")) {
		r = lire_bool(m, sig, &b);
		if (r > 0 && b != z->allume) {
			z->allume = b;
			c->change = true;
			if (!b)
				z->recherche_a_nous = false;
		}
		return r;
	}
	if (!strcmp(cle, "Discovering")) {
		r = lire_bool(m, sig, &b);
		if (r > 0 && b != z->recherche) {
			z->recherche = b;
			c->change = true;
			if (!b)
				z->recherche_a_nous = false;
		}
		return r;
	}
	if (!strcmp(cle, "Discoverable")) {
		r = lire_bool(m, sig, &b);
		if (r > 0 && b != z->visible) {
			z->visible = b;
			c->change = true;
		}
		return r;
	}
	if (!strcmp(cle, "Alias")) {
		char nom[sizeof(z->nom)];

		r = lire_chaine(m, sig, nom, sizeof(nom));
		if (r > 0 && strcmp(nom, z->nom)) {
			copier(z->nom, sizeof(z->nom), nom);
			c->change = true;
		}
		return r;
	}
	return 0;
}

static int lire_uuids(sd_bus_message *m, const char *sig, uint32_t *services)
{
	const char *u;
	uint32_t s = 0;
	int r;

	if (strcmp(sig, "as"))
		return 0;
	r = sd_bus_message_enter_container(m, 'v', "as");
	if (r < 0)
		return r;
	r = sd_bus_message_enter_container(m, 'a', "s");
	if (r < 0)
		return r;
	while ((r = sd_bus_message_read_basic(m, 's', &u)) > 0)
		s |= zbt_service_de(u);
	if (r < 0)
		return r;
	r = sd_bus_message_exit_container(m);
	if (r < 0)
		return r;
	r = sd_bus_message_exit_container(m);
	if (r < 0)
		return r;
	*services = s;
	return 1;
}

/* ManufacturerData : a{qv}. On ne garde que le premier numéro. */
static int lire_fabricant(sd_bus_message *m, const char *sig, bool *a,
			  uint16_t *fabricant)
{
	bool vu = false;
	int r;

	if (strcmp(sig, "a{qv}"))
		return 0;
	r = sd_bus_message_enter_container(m, 'v', "a{qv}");
	if (r < 0)
		return r;
	r = sd_bus_message_enter_container(m, 'a', "{qv}");
	if (r < 0)
		return r;
	while ((r = sd_bus_message_enter_container(m, 'e', "qv")) > 0) {
		uint16_t q;

		r = sd_bus_message_read_basic(m, 'q', &q);
		if (r < 0)
			return r;
		if (!vu) {
			*fabricant = q;
			vu = true;
		}
		r = sd_bus_message_skip(m, "v");
		if (r < 0)
			return r;
		r = sd_bus_message_exit_container(m);
		if (r < 0)
			return r;
	}
	if (r < 0)
		return r;
	r = sd_bus_message_exit_container(m);
	if (r < 0)
		return r;
	r = sd_bus_message_exit_container(m);
	if (r < 0)
		return r;
	*a = vu;
	return 1;
}

static int lire_appareil(void *ctx, const char *cle, sd_bus_message *m,
			 const char *sig)
{
	struct zbt_appareil *a = ctx;
	int r;

	if (!strcmp(cle, "Address"))
		return lire_chaine(m, sig, a->adresse, sizeof(a->adresse));
	if (!strcmp(cle, "AddressType")) {
		char t[16];

		r = lire_chaine(m, sig, t, sizeof(t));
		if (r > 0)
			a->adresse_aleatoire = !strcmp(t, "random");
		return r;
	}
	if (!strcmp(cle, "Name")) {
		r = lire_chaine(m, sig, a->nom, sizeof(a->nom));
		if (r > 0) {
			nettoyer_nom(a->nom);
			a->a_nom = a->nom[0] != 0;
		}
		return r;
	}
	if (!strcmp(cle, "Alias")) {
		r = lire_chaine(m, sig, a->alias, sizeof(a->alias));
		if (r > 0)
			nettoyer_nom(a->alias);
		return r;
	}
	if (!strcmp(cle, "Icon"))
		return lire_chaine(m, sig, a->icone, sizeof(a->icone));
	if (!strcmp(cle, "Modalias"))
		return lire_chaine(m, sig, a->modalias, sizeof(a->modalias));
	if (!strcmp(cle, "Class") && !strcmp(sig, "u")) {
		r = sd_bus_message_read(m, "v", "u", &a->classe);
		a->a_classe = r > 0;
		return r < 0 ? r : 1;
	}
	if (!strcmp(cle, "Appearance") && !strcmp(sig, "q")) {
		r = sd_bus_message_read(m, "v", "q", &a->apparence);
		a->a_apparence = r > 0;
		return r < 0 ? r : 1;
	}
	if (!strcmp(cle, "RSSI") && !strcmp(sig, "n")) {
		r = sd_bus_message_read(m, "v", "n", &a->rssi);
		a->a_rssi = r > 0;
		return r < 0 ? r : 1;
	}
	if (!strcmp(cle, "TxPower") && !strcmp(sig, "n")) {
		r = sd_bus_message_read(m, "v", "n", &a->puissance);
		a->a_puissance = r > 0;
		return r < 0 ? r : 1;
	}
	if (!strcmp(cle, "UUIDs"))
		return lire_uuids(m, sig, &a->services);
	if (!strcmp(cle, "ManufacturerData"))
		return lire_fabricant(m, sig, &a->a_fabricant, &a->fabricant);
	if (!strcmp(cle, "Paired"))
		return lire_bool(m, sig, &a->appaire);
	if (!strcmp(cle, "Bonded"))
		return lire_bool(m, sig, &a->lie);
	if (!strcmp(cle, "Trusted"))
		return lire_bool(m, sig, &a->confiance);
	if (!strcmp(cle, "Blocked"))
		return lire_bool(m, sig, &a->bloque);
	if (!strcmp(cle, "Connected"))
		return lire_bool(m, sig, &a->connecte);
	if (!strcmp(cle, "ServicesResolved"))
		return lire_bool(m, sig, &a->services_resolus);
	return 0;
}

static int lire_batterie(void *ctx, const char *cle, sd_bus_message *m,
			 const char *sig)
{
	struct zbt_appareil *a = ctx;
	uint8_t y;
	int r;

	if (strcmp(cle, "Percentage") || strcmp(sig, "y"))
		return 0;
	r = sd_bus_message_read(m, "v", "y", &y);
	if (r < 0)
		return r;
	a->batterie = y <= 100 ? y : -1;
	return 1;
}

/* Propriété retirée par bluetoothd (liste « invalidated »). */
static void oublier_propriete(struct zbt_appareil *a, const char *cle)
{
	if (!strcmp(cle, "RSSI"))
		a->a_rssi = false;
	else if (!strcmp(cle, "TxPower"))
		a->a_puissance = false;
	else if (!strcmp(cle, "Name")) {
		a->a_nom = false;
		a->nom[0] = 0;
	} else if (!strcmp(cle, "ManufacturerData"))
		a->a_fabricant = false;
	else if (!strcmp(cle, "Class"))
		a->a_classe = false;
	else if (!strcmp(cle, "Appearance"))
		a->a_apparence = false;
	else if (!strcmp(cle, "Icon"))
		a->icone[0] = 0;
	else if (!strcmp(cle, "Modalias"))
		a->modalias[0] = 0;
}

static void finir_appareil(struct zbt_appareil *a)
{
	if (!a->alias[0])
		copier(a->alias, sizeof(a->alias),
		       a->a_nom ? a->nom : a->adresse);
	a->type = zbt_type_de(a->a_classe, a->classe, a->a_apparence,
			      a->apparence, a->icone);
}

/* ------------------------------------------------------------------ */
/* Appels à bluetoothd                                                 */
/* ------------------------------------------------------------------ */

static void liberer_appel(struct appel *ap)
{
	struct appel **p;

	for (p = &ap->z->appels; *p; p = &(*p)->suivant)
		if (*p == ap) {
			*p = ap->suivant;
			break;
		}
	sd_bus_slot_unref(ap->slot);
	free(ap);
}

static void seq_reponse(struct zbt *z, struct appel *ap, enum zbt_issue i,
			const char *erreur);
static void inscrire_agent(struct zbt *z);

static int reponse(sd_bus_message *m, void *userdata, sd_bus_error *ret)
{
	struct appel *ap = userdata;
	struct zbt *z = ap->z;
	const sd_bus_error *e = sd_bus_message_get_error(m);
	enum zbt_issue i = e ? issue_de(e) : ZBT_OK;
	char texte[200];
	const char *erreur = NULL;

	(void)ret;
	if (e) {
		/* Pour « Failed », la cause est dans le message. */
		if (e->message && !strcmp(e->name, "org.bluez.Error.Failed")) {
			snprintf(texte, sizeof(texte), "%s: %s", e->name,
				 e->message);
			erreur = texte;
		} else {
			erreur = e->name;
		}
	}

	if (ap->drapeaux & AP_SEQ) {
		seq_reponse(z, ap, i, erreur);
	} else {
		if (ap->op == ZBT_OP_RECHERCHER && i == ZBT_OK)
			z->recherche_a_nous = ap->valeur;
		if (ap->op == ZBT_OP_AGENT) {
			if (i == ZBT_OK || i == ZBT_E_DEJA) {
				z->agent_inscrit = true;
				i = ZBT_OK;
			}
			z->agent_demande = false;
		}
		if (!(ap->drapeaux & AP_MUET_TOUT) &&
		    !(i == ZBT_OK && (ap->drapeaux & AP_MUET)))
			dire_issue(z, ap->op, ap->chemin[0] ? ap->chemin : NULL,
				   i, erreur);
	}
	liberer_appel(ap);
	return 1;
}

/*
 * Appel asynchrone. chemin : l'appareil visé (pour le rappel), ou NULL.
 * Rend ZBT_OK si le message est parti.
 */
static enum zbt_issue appeler(struct zbt *z, enum zbt_op op, unsigned drapeaux,
			      int valeur, const char *chemin, uint64_t delai,
			      const char *objet, const char *interface,
			      const char *methode, const char *types, ...)
{
	sd_bus_message *m = NULL;
	struct appel *ap;
	va_list va;
	int r;

	if (!z->service)
		return ZBT_E_SERVICE;
	ap = calloc(1, sizeof(*ap));
	if (!ap)
		return ZBT_E_AUTRE;
	ap->z = z;
	ap->op = op;
	ap->drapeaux = drapeaux;
	ap->valeur = valeur;
	ap->seq_num = z->seq_num;
	copier(ap->chemin, sizeof(ap->chemin), chemin);

	r = sd_bus_message_new_method_call(z->bus, &m, BLUEZ, objet, interface,
					   methode);
	if (r >= 0 && types && *types) {
		va_start(va, types);
		r = sd_bus_message_appendv(m, types, va);
		va_end(va);
	}
	/* Jamais de démarrage de bluetoothd par un de nos appels : c'est
	 * zbt-b1lte qui le met en service. */
	if (r >= 0)
		r = sd_bus_message_set_auto_start(m, 0);
	if (r >= 0)
		r = sd_bus_call_async(z->bus, &ap->slot, m, reponse, ap, delai);
	sd_bus_message_unref(m);
	if (r < 0) {
		free(ap);
		return ZBT_E_AUTRE;
	}
	ap->suivant = z->appels;
	z->appels = ap;
	return ZBT_OK;
}

static enum zbt_issue poser(struct zbt *z, enum zbt_op op, unsigned drapeaux,
			    const char *chemin, const char *objet,
			    const char *interface, const char *propriete,
			    const char *type, unsigned valeur)
{
	return appeler(z, op, drapeaux, (int)valeur, chemin, DELAI_APPEL, objet,
		       I_PROPS, "Set", "ssv", interface, propriete, type,
		       valeur);
}

/* ------------------------------------------------------------------ */
/* Séquence d'appairage                                                */
/* ------------------------------------------------------------------ */

static void seq_connecter(struct zbt *z)
{
	z->seq = SEQ_CONNEXION;
	if (appeler(z, ZBT_OP_CONNECTER, AP_SEQ, 0, z->seq_chemin, DELAI_APPEL,
		    z->seq_chemin, I_APPAREIL, "Connect", NULL) != ZBT_OK) {
		z->seq = SEQ_AUCUNE;
		dire_issue(z, ZBT_OP_CONNECTER, z->seq_chemin, ZBT_E_SERVICE,
			   NULL);
	}
}

/* Après l'appairage : confiance, puis attente des services, puis connexion. */
static void seq_apres_appairage(struct zbt *z)
{
	struct zbt_appareil *a = chercher(z, z->seq_chemin);

	if (!a) {
		z->seq = SEQ_AUCUNE;
		dire_issue(z, ZBT_OP_CONNECTER, z->seq_chemin, ZBT_E_INCONNU,
			   NULL);
		return;
	}
	if (!a->confiance)
		poser(z, ZBT_OP_CONFIANCE, AP_MUET, a->chemin, a->chemin,
		      I_APPAREIL, "Trusted", "b", 1);
	/*
	 * Lien ouvert mais services pas encore lus : bluetoothd les lit
	 * (src/device.c, device_bonding_complete). Une connexion demandée
	 * maintenant échouerait faute de profil connu.
	 */
	if (a->connecte && !a->services_resolus) {
		z->seq = SEQ_SERVICES;
		z->seq_echeance = maintenant() + DELAI_SERVICES;
		return;
	}
	seq_connecter(z);
}

static void seq_appairer(struct zbt *z)
{
	struct zbt_appareil *a = chercher(z, z->seq_chemin);

	if (a && a->appaire) {
		seq_apres_appairage(z);
		return;
	}
	z->seq = SEQ_APPAIRAGE;
	if (appeler(z, ZBT_OP_APPAIRER, AP_SEQ, 0, z->seq_chemin,
		    DELAI_APPAIRAGE, z->seq_chemin, I_APPAREIL, "Pair",
		    NULL) != ZBT_OK) {
		z->seq = SEQ_AUCUNE;
		dire_issue(z, ZBT_OP_APPAIRER, z->seq_chemin, ZBT_E_SERVICE,
			   NULL);
	}
}

static void seq_reponse(struct zbt *z, struct appel *ap, enum zbt_issue i,
			const char *erreur)
{
	/* Réponse d'une séquence abandonnée (appareil oublié entre-temps), ou
	 * d'une séquence d'avant pour le même appareil (bluetoothd relancé,
	 * appairage redemandé avant la réponse de l'ancien : revue R4). */
	if (z->seq == SEQ_AUCUNE || ap->seq_num != z->seq_num
	    || strcmp(z->seq_chemin, ap->chemin))
		return;

	switch (z->seq) {
	case SEQ_ARRET_RECHERCHE:
		/* Quelle que soit l'issue : la recherche n'était pas à nous. */
		if (i == ZBT_OK)
			z->recherche_a_nous = false;
		seq_appairer(z);
		break;
	case SEQ_APPAIRAGE:
		fin_demande(z, true);
		if (i == ZBT_E_DEJA)
			i = ZBT_OK;
		dire_issue(z, ZBT_OP_APPAIRER, ap->chemin, i,
			   i == ZBT_OK ? NULL : erreur);
		if (i != ZBT_OK) {
			z->seq = SEQ_AUCUNE;
			break;
		}
		seq_apres_appairage(z);
		break;
	case SEQ_CONNEXION:
		z->seq = SEQ_AUCUNE;
		if (i == ZBT_E_DEJA)
			i = ZBT_OK;
		dire_issue(z, ZBT_OP_CONNECTER, ap->chemin, i,
			   i == ZBT_OK ? NULL : erreur);
		break;
	default:
		break;
	}
}

/* Appelée quand une propriété de l'appareil de la séquence a changé. */
static void seq_avancer(struct zbt *z)
{
	struct zbt_appareil *a;

	if (z->seq != SEQ_SERVICES)
		return;
	a = chercher(z, z->seq_chemin);
	if (!a)
		return;
	if (a->services_resolus || !a->connecte)
		seq_connecter(z);
}

/* ------------------------------------------------------------------ */
/* Objets de bluetoothd                                                */
/* ------------------------------------------------------------------ */

static void adaptateur_perdu(struct zbt *z)
{
	z->a_adaptateur = false;
	z->adaptateur[0] = 0;
	z->allume = z->recherche = z->visible = z->recherche_a_nous = false;
	z->nom[0] = 0;
}

/* Lit le a{sa{sv}} d'un objet (GetManagedObjects, InterfacesAdded). */
static int lire_interfaces(struct zbt *z, const char *chemin, sd_bus_message *m)
{
	int r;

	r = sd_bus_message_enter_container(m, 'a', "{sa{sv}}");
	if (r < 0)
		return r;
	while ((r = sd_bus_message_enter_container(m, 'e', "sa{sv}")) > 0) {
		const char *interface;

		r = sd_bus_message_read_basic(m, 's', &interface);
		if (r < 0)
			return r;
		if (!strcmp(interface, I_ADAPTATEUR) &&
		    (!z->a_adaptateur || !strcmp(z->adaptateur, chemin)) &&
		    strlen(chemin) < sizeof(z->adaptateur)) {
			struct ctx_adaptateur c = { .z = z };
			bool neuf = !z->a_adaptateur;
			size_t i;

			/* Le premier adaptateur vu est le nôtre. */
			z->a_adaptateur = true;
			copier(z->adaptateur, sizeof(z->adaptateur), chemin);
			r = lire_dict(m, lire_adaptateur, &c);
			if (r < 0)
				return r;
			dire_etat(z);
			/* Appareils lus avant leur adaptateur. */
			for (i = 0; neuf && i < z->nb; i++)
				dire_appareil(z, z->app[i], ZBT_EV_AJOUT);
		} else if (!strcmp(interface, I_APPAREIL)) {
			struct zbt_appareil *a = chercher(z, chemin);
			/* Neuf aussi si seule sa batterie était connue. */
			bool neuf = !a || !a->adresse[0];

			if (!a)
				a = creer(z, chemin);
			if (!a) {
				r = sd_bus_message_skip(m, "a{sv}");
			} else {
				r = lire_dict(m, lire_appareil, a);
				if (r >= 0) {
					finir_appareil(a);
					dire_appareil(z, a, neuf ? ZBT_EV_AJOUT :
						      ZBT_EV_CHANGE);
				}
			}
			if (r < 0)
				return r;
		} else if (!strcmp(interface, I_BATTERIE)) {
			struct zbt_appareil *a = chercher(z, chemin);

			if (!a)
				a = creer(z, chemin);
			if (!a) {
				r = sd_bus_message_skip(m, "a{sv}");
			} else {
				r = lire_dict(m, lire_batterie, a);
				if (r >= 0 && a->adresse[0])
					dire_appareil(z, a, ZBT_EV_CHANGE);
			}
			if (r < 0)
				return r;
		} else {
			if (!strcmp(interface, I_AGENTS))
				inscrire_agent(z);
			r = sd_bus_message_skip(m, "a{sv}");
			if (r < 0)
				return r;
		}
		r = sd_bus_message_exit_container(m);
		if (r < 0)
			return r;
	}
	if (r < 0)
		return r;
	return sd_bus_message_exit_container(m);
}

static int sur_objets(sd_bus_message *m, void *userdata, sd_bus_error *ret)
{
	struct appel *ap = userdata;
	struct zbt *z = ap->z;
	const char *emetteur;
	int r;

	(void)ret;
	liberer_appel(ap);
	if (sd_bus_message_is_method_error(m, NULL)) {
		if (z->service) {
			z->service = false;
			dire_etat(z);
		}
		return 1;
	}
	emetteur = sd_bus_message_get_sender(m);
	copier(z->proprietaire, sizeof(z->proprietaire), emetteur);

	r = sd_bus_message_enter_container(m, 'a', "{oa{sa{sv}}}");
	if (r < 0)
		return 1;
	while ((r = sd_bus_message_enter_container(m, 'e', "oa{sa{sv}}")) > 0) {
		const char *chemin;

		if (sd_bus_message_read_basic(m, 'o', &chemin) < 0)
			break;
		if (lire_interfaces(z, chemin, m) < 0)
			break;
		if (sd_bus_message_exit_container(m) < 0)
			break;
	}
	dire_etat(z);
	return 1;
}

static void charger(struct zbt *z)
{
	struct appel *ap = calloc(1, sizeof(*ap));
	sd_bus_message *m = NULL;
	int r;

	if (!ap)
		return;
	ap->z = z;
	z->service = true;
	r = sd_bus_message_new_method_call(z->bus, &m, BLUEZ, "/", I_OBJETS,
					   "GetManagedObjects");
	if (r >= 0)
		r = sd_bus_message_set_auto_start(m, 0);
	if (r >= 0)
		r = sd_bus_call_async(z->bus, &ap->slot, m, sur_objets, ap, 0);
	sd_bus_message_unref(m);
	if (r < 0) {
		free(ap);
		z->service = false;
		return;
	}
	ap->suivant = z->appels;
	z->appels = ap;
}

static int sur_ajout(sd_bus_message *m, void *userdata, sd_bus_error *ret)
{
	struct zbt *z = userdata;
	const char *chemin;

	(void)ret;
	if (sd_bus_message_read_basic(m, 'o', &chemin) < 0)
		return 0;
	lire_interfaces(z, chemin, m);
	return 0;
}

static int sur_retrait(sd_bus_message *m, void *userdata, sd_bus_error *ret)
{
	struct zbt *z = userdata;
	const char *chemin, *interface;
	int r;

	(void)ret;
	if (sd_bus_message_read_basic(m, 'o', &chemin) < 0)
		return 0;
	r = sd_bus_message_enter_container(m, 'a', "s");
	if (r < 0)
		return 0;
	while (sd_bus_message_read_basic(m, 's', &interface) > 0) {
		if (!strcmp(interface, I_APPAREIL)) {
			size_t i;

			for (i = 0; i < z->nb; i++)
				if (!strcmp(z->app[i]->chemin, chemin)) {
					retirer(z, i);
					break;
				}
		} else if (!strcmp(interface, I_BATTERIE)) {
			struct zbt_appareil *a = chercher(z, chemin);

			if (a && a->batterie != -1) {
				a->batterie = -1;
				dire_appareil(z, a, ZBT_EV_CHANGE);
			}
		} else if (!strcmp(interface, I_ADAPTATEUR) &&
			   z->a_adaptateur && !strcmp(z->adaptateur, chemin)) {
			size_t i;

			/* Les appareils sont retirés par leurs propres
			 * signaux ; on prévient avant de perdre le chemin. */
			for (i = z->nb; i-- > 0;)
				if (a_nous(z, z->app[i]))
					retirer(z, i);
			adaptateur_perdu(z);
			dire_etat(z);
		} else if (!strcmp(interface, I_AGENTS)) {
			z->agent_inscrit = false;
		}
	}
	return 0;
}

static int sur_props(sd_bus_message *m, void *userdata, sd_bus_error *ret)
{
	struct zbt *z = userdata;
	const char *chemin = sd_bus_message_get_path(m);
	const char *interface, *cle;
	int r;

	(void)ret;
	if (!chemin || sd_bus_message_read_basic(m, 's', &interface) < 0)
		return 0;

	if (!strcmp(interface, I_ADAPTATEUR)) {
		struct ctx_adaptateur c = { .z = z };

		if (!z->a_adaptateur || strcmp(z->adaptateur, chemin))
			return 0;
		if (lire_dict(m, lire_adaptateur, &c) >= 0 && c.change)
			dire_etat(z);
		return 0;
	}
	if (!strcmp(interface, I_APPAREIL) || !strcmp(interface, I_BATTERIE)) {
		struct zbt_appareil *a = chercher(z, chemin);
		bool appareil = !strcmp(interface, I_APPAREIL);
		bool etait_connecte, etait_appaire;

		if (!a)
			return 0;
		etait_connecte = a->connecte;
		etait_appaire = a->appaire;
		if (lire_dict(m, appareil ? lire_appareil : lire_batterie, a) < 0)
			return 0;
		r = sd_bus_message_enter_container(m, 'a', "s");
		if (r >= 0 && appareil)
			while (sd_bus_message_read_basic(m, 's', &cle) > 0)
				oublier_propriete(a, cle);
		if (appareil) {
			/* L'alias suit le nom chez bluetoothd ; il est
			 * renvoyé avec lui. */
			finir_appareil(a);
		}
		dire_appareil(z, a, ZBT_EV_CHANGE);
		if (etait_connecte != a->connecte || etait_appaire != a->appaire)
			dire_etat(z);
		if (z->seq != SEQ_AUCUNE && !strcmp(z->seq_chemin, chemin))
			seq_avancer(z);
	}
	return 0;
}

/* bluetoothd apparaît ou disparaît du bus. */
static int sur_nom(sd_bus_message *m, void *userdata, sd_bus_error *ret)
{
	struct zbt *z = userdata;
	const char *nom, *ancien, *nouveau;

	(void)ret;
	if (sd_bus_message_read(m, "sss", &nom, &ancien, &nouveau) < 0 ||
	    strcmp(nom, BLUEZ))
		return 0;

	fin_demande(z, true);
	if (z->seq != SEQ_AUCUNE) {
		enum zbt_op op = z->seq == SEQ_APPAIRAGE ||
				 z->seq == SEQ_ARRET_RECHERCHE ?
				 ZBT_OP_APPAIRER : ZBT_OP_CONNECTER;

		z->seq = SEQ_AUCUNE;
		dire_issue(z, op, z->seq_chemin, ZBT_E_SERVICE, NULL);
	}
	vider(z);
	adaptateur_perdu(z);
	z->agent_inscrit = z->agent_demande = false;
	z->proprietaire[0] = 0;
	z->service = false;
	if (*nouveau)
		charger(z);
	dire_etat(z);
	return 0;
}

/* ------------------------------------------------------------------ */
/* Notre agent d'appairage                                             */
/* ------------------------------------------------------------------ */

/* Seul bluetoothd a le droit d'appeler notre agent. */
static bool de_bluetoothd(struct zbt *z, sd_bus_message *m)
{
	const char *e = sd_bus_message_get_sender(m);

	return e && z->proprietaire[0] && !strcmp(e, z->proprietaire);
}

/* Refus envoyé ; la valeur rendue dit à sd-bus que l'appel est traité. */
static int refuser(sd_bus_message *m, const char *nom, const char *texte)
{
	sd_bus_reply_method_errorf(m, nom, "%s", texte);
	return 1;
}

static int intrus(sd_bus_message *m)
{
	return refuser(m, "org.freedesktop.DBus.Error.AccessDenied",
		       "reserve a bluetoothd");
}

/*
 * Prépare une demande à la personne. Rend true si elle peut partir ; sinon
 * la réponse d'erreur est déjà envoyée et la méthode rend 1.
 */
static bool agent_entree(struct zbt *z, sd_bus_message *m, bool attend)
{
	if (!de_bluetoothd(z, m)) {
		intrus(m);
		return false;
	}
	if (!z->r.demande || (attend && z->attente)) {
		refuser(m, E_REFUS, "pas de reponse");
		return false;
	}
	return true;
}

static void agent_demander(struct zbt *z, sd_bus_message *m,
			   struct zbt_demande *d, const char *chemin,
			   bool attend)
{
	d->appareil = chercher(z, chemin);
	if (attend) {
		z->attente = sd_bus_message_ref(m);
		z->attente_type = d->type;
		z->attente_echeance = maintenant() + ZBT_DELAI_AGENT_MS * 1000ULL;
	}
	z->r.demande(z->u, d);
}

static int ag_liberer(sd_bus_message *m, void *userdata, sd_bus_error *ret)
{
	struct zbt *z = userdata;

	(void)ret;
	if (!de_bluetoothd(z, m))
		return intrus(m);
	z->agent_inscrit = false;
	fin_demande(z, true);
	sd_bus_reply_method_return(m, NULL);
	return 1;
}

static int ag_annuler(sd_bus_message *m, void *userdata, sd_bus_error *ret)
{
	struct zbt *z = userdata;
	struct zbt_demande d = { .type = ZBT_D_FIN };

	(void)ret;
	if (!de_bluetoothd(z, m))
		return intrus(m);
	if (z->attente)
		fin_demande(z, true);
	else if (z->r.demande)
		z->r.demande(z->u, &d);  /* fin d'un code affiché */
	sd_bus_reply_method_return(m, NULL);
	return 1;
}

static int ag_saisir_pin(sd_bus_message *m, void *userdata, sd_bus_error *ret)
{
	struct zbt *z = userdata;
	struct zbt_demande d = { .type = ZBT_D_SAISIR_PIN };
	const char *chemin;

	(void)ret;
	if (!agent_entree(z, m, true))
		return 1;
	if (sd_bus_message_read(m, "o", &chemin) < 0)
		return refuser(m, E_REFUS, "arguments");
	agent_demander(z, m, &d, chemin, true);
	return 1;
}

static int ag_afficher_pin(sd_bus_message *m, void *userdata, sd_bus_error *ret)
{
	struct zbt *z = userdata;
	struct zbt_demande d = { .type = ZBT_D_AFFICHER };
	const char *chemin, *code;

	(void)ret;
	if (!agent_entree(z, m, false))
		return 1;
	if (sd_bus_message_read(m, "os", &chemin, &code) < 0)
		return refuser(m, E_REFUS, "arguments");
	copier(d.code, sizeof(d.code), code);
	agent_demander(z, m, &d, chemin, false);
	sd_bus_reply_method_return(m, NULL);
	return 1;
}

static int ag_saisir_code(sd_bus_message *m, void *userdata, sd_bus_error *ret)
{
	struct zbt *z = userdata;
	struct zbt_demande d = { .type = ZBT_D_SAISIR_CODE };
	const char *chemin;

	(void)ret;
	if (!agent_entree(z, m, true))
		return 1;
	if (sd_bus_message_read(m, "o", &chemin) < 0)
		return refuser(m, E_REFUS, "arguments");
	agent_demander(z, m, &d, chemin, true);
	return 1;
}

static int ag_afficher_code(sd_bus_message *m, void *userdata,
			    sd_bus_error *ret)
{
	struct zbt *z = userdata;
	struct zbt_demande d = { .type = ZBT_D_AFFICHER };
	const char *chemin;
	uint32_t code;
	uint16_t saisis;

	(void)ret;
	if (!agent_entree(z, m, false))
		return 1;
	if (sd_bus_message_read(m, "ouq", &chemin, &code, &saisis) < 0)
		return refuser(m, E_REFUS, "arguments");
	snprintf(d.code, sizeof(d.code), "%06u", code % 1000000);
	d.saisis = saisis > 6 ? 6 : saisis;
	agent_demander(z, m, &d, chemin, false);
	sd_bus_reply_method_return(m, NULL);
	return 1;
}

static int ag_confirmer(sd_bus_message *m, void *userdata, sd_bus_error *ret)
{
	struct zbt *z = userdata;
	struct zbt_demande d = { .type = ZBT_D_CONFIRMER };
	const char *chemin;
	uint32_t code;

	(void)ret;
	if (!agent_entree(z, m, true))
		return 1;
	if (sd_bus_message_read(m, "ou", &chemin, &code) < 0)
		return refuser(m, E_REFUS, "arguments");
	snprintf(d.code, sizeof(d.code), "%06u", code % 1000000);
	agent_demander(z, m, &d, chemin, true);
	return 1;
}

static int ag_autoriser(sd_bus_message *m, void *userdata, sd_bus_error *ret)
{
	struct zbt *z = userdata;
	struct zbt_demande d = { .type = ZBT_D_AUTORISER };
	const char *chemin;

	(void)ret;
	if (!agent_entree(z, m, true))
		return 1;
	if (sd_bus_message_read(m, "o", &chemin) < 0)
		return refuser(m, E_REFUS, "arguments");
	agent_demander(z, m, &d, chemin, true);
	return 1;
}

static int ag_service(sd_bus_message *m, void *userdata, sd_bus_error *ret)
{
	struct zbt *z = userdata;
	struct zbt_demande d = { .type = ZBT_D_SERVICE };
	const char *chemin, *uuid;

	(void)ret;
	if (!agent_entree(z, m, true))
		return 1;
	if (sd_bus_message_read(m, "os", &chemin, &uuid) < 0)
		return refuser(m, E_REFUS, "arguments");
	d.services = zbt_service_de(uuid);
	agent_demander(z, m, &d, chemin, true);
	return 1;
}

static const sd_bus_vtable agent_vtable[] = {
	SD_BUS_VTABLE_START(0),
	SD_BUS_METHOD("Release", "", "", ag_liberer, SD_BUS_VTABLE_UNPRIVILEGED),
	SD_BUS_METHOD("RequestPinCode", "o", "s", ag_saisir_pin,
		      SD_BUS_VTABLE_UNPRIVILEGED),
	SD_BUS_METHOD("DisplayPinCode", "os", "", ag_afficher_pin,
		      SD_BUS_VTABLE_UNPRIVILEGED),
	SD_BUS_METHOD("RequestPasskey", "o", "u", ag_saisir_code,
		      SD_BUS_VTABLE_UNPRIVILEGED),
	SD_BUS_METHOD("DisplayPasskey", "ouq", "", ag_afficher_code,
		      SD_BUS_VTABLE_UNPRIVILEGED),
	SD_BUS_METHOD("RequestConfirmation", "ou", "", ag_confirmer,
		      SD_BUS_VTABLE_UNPRIVILEGED),
	SD_BUS_METHOD("RequestAuthorization", "o", "", ag_autoriser,
		      SD_BUS_VTABLE_UNPRIVILEGED),
	SD_BUS_METHOD("AuthorizeService", "os", "", ag_service,
		      SD_BUS_VTABLE_UNPRIVILEGED),
	SD_BUS_METHOD("Cancel", "", "", ag_annuler, SD_BUS_VTABLE_UNPRIVILEGED),
	SD_BUS_VTABLE_END
};

static void inscrire_agent(struct zbt *z)
{
	if (!(z->options & ZBT_AGENT) || z->agent_inscrit || z->agent_demande)
		return;
	if (!z->agent_objet) {
		if (sd_bus_add_object_vtable(z->bus, &z->s_agent, CHEMIN_AGENT,
					     I_AGENT, agent_vtable, z) < 0)
			return;
		z->agent_objet = true;
	}
	/*
	 * « KeyboardDisplay » : nous savons afficher un code et en saisir un.
	 * Une enceinte ou un casque (sans écran ni touche) s'appaire alors
	 * sans rien demander ; un téléphone ou un ordinateur fait comparer un
	 * code ; un clavier fait taper celui qu'on affiche.
	 */
	if (appeler(z, ZBT_OP_AGENT, AP_MUET, 0, NULL, DELAI_APPEL, "/org/bluez",
		    I_AGENTS, "RegisterAgent", "os", CHEMIN_AGENT,
		    "KeyboardDisplay") != ZBT_OK)
		return;
	z->agent_demande = true;
	if (z->options & ZBT_AGENT_DEFAUT)
		appeler(z, ZBT_OP_AGENT, AP_MUET, 0, NULL, DELAI_APPEL,
			"/org/bluez", I_AGENTS, "RequestDefaultAgent", "o",
			CHEMIN_AGENT);
}

void zbt_repondre(struct zbt *z, bool accepte, const char *saisie)
{
	sd_bus_message *m;

	if (!z || !z->attente)
		return;
	m = z->attente;
	z->attente = NULL;

	switch (z->attente_type) {
	case ZBT_D_SAISIR_PIN:
		if (accepte && saisie && *saisie && strlen(saisie) <= 16) {
			sd_bus_reply_method_return(m, "s", saisie);
			break;
		}
		sd_bus_reply_method_errorf(m, E_REFUS, "refuse");
		break;
	case ZBT_D_SAISIR_CODE: {
		const char *p = saisie;
		uint32_t v = 0;
		bool bon = accepte && saisie && *saisie && strlen(saisie) <= 6;

		for (; bon && *p; p++) {
			if (*p < '0' || *p > '9')
				bon = false;
			else
				v = v * 10 + (uint32_t)(*p - '0');
		}
		if (bon)
			sd_bus_reply_method_return(m, "u", v);
		else
			sd_bus_reply_method_errorf(m, E_REFUS, "refuse");
		break;
	}
	default:
		if (accepte)
			sd_bus_reply_method_return(m, NULL);
		else
			sd_bus_reply_method_errorf(m, E_REFUS, "refuse");
		break;
	}
	sd_bus_message_unref(m);
}

/* ------------------------------------------------------------------ */
/* Ouverture, boucle                                                   */
/* ------------------------------------------------------------------ */

struct zbt *zbt_ouvrir_sur(struct sd_bus *bus, const struct zbt_rappels *r,
			   void *u, unsigned options)
{
	struct zbt *z;
	int e;

	if (!bus) {
		errno = EINVAL;
		return NULL;
	}
	z = calloc(1, sizeof(*z));
	if (!z)
		return NULL;
	z->bus = sd_bus_ref(bus);
	if (r)
		z->r = *r;
	z->u = u;
	if (options & ZBT_AGENT_DEFAUT)
		options |= ZBT_AGENT;
	z->options = options;

	e = sd_bus_match_signal(bus, &z->s_ajout, BLUEZ, "/", I_OBJETS,
				"InterfacesAdded", sur_ajout, z);
	if (e >= 0)
		e = sd_bus_match_signal(bus, &z->s_retrait, BLUEZ, "/", I_OBJETS,
					"InterfacesRemoved", sur_retrait, z);
	if (e >= 0)
		e = sd_bus_match_signal(bus, &z->s_props, BLUEZ, NULL, I_PROPS,
					"PropertiesChanged", sur_props, z);
	if (e >= 0)
		/* filtré sur org.bluez : pas de réveil à chaque client du bus (revue R6) */
		e = sd_bus_add_match(bus, &z->s_nom,
				     "type='signal',sender='org.freedesktop.DBus',"
				     "path='/org/freedesktop/DBus',interface='org.freedesktop.DBus',"
				     "member='NameOwnerChanged',arg0='" BLUEZ "'", sur_nom, z);
	if (e < 0) {
		zbt_fermer(z);
		errno = -e;
		return NULL;
	}
	charger(z);
	return z;
}

struct zbt *zbt_ouvrir(const struct zbt_rappels *r, void *u, unsigned options)
{
	sd_bus *bus = NULL;
	struct zbt *z;
	int e;

	e = sd_bus_open_system(&bus);
	if (e < 0) {
		errno = -e;
		return NULL;
	}
	z = zbt_ouvrir_sur(bus, r, u, options);
	e = errno;
	sd_bus_unref(bus);
	errno = e;
	return z;
}

void zbt_fermer(struct zbt *z)
{
	size_t i;

	if (!z)
		return;
	/* Plus aucun rappel à partir d'ici. */
	memset(&z->r, 0, sizeof(z->r));
	if (z->dans_traiter) {
		/* depuis un rappel : l'appel en cours de traitement tient encore
		 * de la mémoire de z ; zbt_traiter ferme en sortant (revue R5) */
		z->fermer_apres = true;
		return;
	}
	if (z->attente) {
		sd_bus_reply_method_errorf(z->attente,
					   "org.bluez.Error.Canceled", "ferme");
		sd_bus_message_unref(z->attente);
		z->attente = NULL;
	}
	if (z->service && z->recherche_a_nous && z->a_adaptateur)
		sd_bus_call_method_async(z->bus, NULL, BLUEZ, z->adaptateur,
					 I_ADAPTATEUR, "StopDiscovery", NULL,
					 NULL, NULL);
	if (z->service && z->agent_inscrit)
		sd_bus_call_method_async(z->bus, NULL, BLUEZ, "/org/bluez",
					 I_AGENTS, "UnregisterAgent", NULL, NULL,
					 "o", CHEMIN_AGENT);
	while (z->appels)
		liberer_appel(z->appels);
	sd_bus_slot_unref(z->s_ajout);
	sd_bus_slot_unref(z->s_retrait);
	sd_bus_slot_unref(z->s_props);
	sd_bus_slot_unref(z->s_nom);
	sd_bus_slot_unref(z->s_agent);
	sd_bus_flush(z->bus);
	sd_bus_unref(z->bus);
	for (i = 0; i < z->nb; i++)
		free(z->app[i]);
	free(z->app);
	free(z);
}

int zbt_fd(struct zbt *z)
{
	return sd_bus_get_fd(z->bus);
}

int zbt_evenements(struct zbt *z)
{
	int e = sd_bus_get_events(z->bus);

	return e < 0 ? POLLIN : e;
}

int zbt_delai_ms(struct zbt *z)
{
	uint64_t t = UINT64_MAX, n;

	if (sd_bus_get_timeout(z->bus, &t) < 0)
		t = UINT64_MAX;
	if (z->seq == SEQ_SERVICES && z->seq_echeance < t)
		t = z->seq_echeance;
	if (z->attente && z->attente_echeance < t)
		t = z->attente_echeance;
	if (t == UINT64_MAX)
		return -1;
	n = maintenant();
	if (t <= n)
		return 0;
	t = (t - n + 999) / 1000;
	return t > 3600000 ? 3600000 : (int)t;
}

int zbt_traiter(struct zbt *z)
{
	int r;

	z->dans_traiter = true;
	do
		r = sd_bus_process(z->bus, NULL);
	while (r > 0 && !z->fermer_apres);
	if (r >= 0 && !z->fermer_apres) {
		if (z->seq == SEQ_SERVICES && maintenant() >= z->seq_echeance)
			seq_connecter(z);
		/* une demande restée sans réponse de la personne (revue R3) */
		if (z->attente && maintenant() >= z->attente_echeance) {
			sd_bus_reply_method_errorf(z->attente, E_REFUS, "pas de reponse");
			fin_demande(z, true);
		}
	}
	z->dans_traiter = false;
	if (z->fermer_apres) {
		/* zbt_fermer appelé depuis un rappel : fait maintenant (revue R5) */
		zbt_fermer(z);
		return -ECANCELED;
	}
	return r < 0 ? r : 0;
}

/* ------------------------------------------------------------------ */
/* État, liste                                                         */
/* ------------------------------------------------------------------ */

void zbt_etat(struct zbt *z, struct zbt_etat *e)
{
	size_t i;

	memset(e, 0, sizeof(*e));
	e->batterie_connecte = -1;
	e->service = z->service;
	e->adaptateur = z->a_adaptateur;
	e->allume = z->allume;
	e->recherche = z->recherche;
	e->visible = z->visible;
	copier(e->nom, sizeof(e->nom), z->nom);
	for (i = 0; i < z->nb; i++) {
		const struct zbt_appareil *a = z->app[i];

		if (!a_nous(z, a) || !a->adresse[0])
			continue;
		e->connus++;
		if (!a->connecte)
			continue;
		if (!e->connectes++) {
			copier(e->nom_connecte, sizeof(e->nom_connecte),
			       a->alias);
			e->batterie_connecte = a->batterie;
		}
	}
}

static bool sans_nom(const struct zbt_appareil *a)
{
	return !a->a_nom && !a->appaire && !a->connecte;
}

static int rang(const struct zbt_appareil *a)
{
	return a->connecte ? 0 : a->appaire ? 1 : 2;
}

static int comparer(const void *x, const void *y)
{
	const struct zbt_appareil *a = *(const struct zbt_appareil *const *)x;
	const struct zbt_appareil *b = *(const struct zbt_appareil *const *)y;
	int r = rang(a) - rang(b);

	if (r)
		return r;
	if (a->a_rssi != b->a_rssi)
		return a->a_rssi ? -1 : 1;
	if (a->a_rssi && a->rssi != b->rssi)
		return a->rssi > b->rssi ? -1 : 1;
	r = strcasecmp(a->alias, b->alias);
	return r ? r : strcmp(a->chemin, b->chemin);
}

static bool retenu(struct zbt *z, const struct zbt_appareil *a, unsigned filtre)
{
	if (!a_nous(z, a) || !a->adresse[0])
		return false;
	if ((filtre & ZBT_L_APPAIRES) && !a->appaire)
		return false;
	if (!(filtre & ZBT_L_SANS_NOM) && sans_nom(a))
		return false;
	return true;
}

size_t zbt_liste(struct zbt *z, const struct zbt_appareil **t, size_t max,
		 unsigned filtre)
{
	size_t i, n = 0;

	/* Le tri porte sur notre tableau entier : rien n'est coupé avant. */
	qsort(z->app, z->nb, sizeof(*z->app), comparer);
	for (i = 0; i < z->nb; i++) {
		if (!retenu(z, z->app[i], filtre))
			continue;
		if (t && n < max)
			t[n] = z->app[i];
		n++;
	}
	return n;
}

size_t zbt_sans_nom(struct zbt *z)
{
	size_t i, n = 0;

	for (i = 0; i < z->nb; i++)
		if (retenu(z, z->app[i], ZBT_L_SANS_NOM) && sans_nom(z->app[i]))
			n++;
	return n;
}

const struct zbt_appareil *zbt_trouver(struct zbt *z, const char *chemin)
{
	return chercher(z, chemin);
}

void zbt_poser_client(struct zbt *z, const char *chemin, void *client)
{
	struct zbt_appareil *a = chercher(z, chemin);

	if (a)
		a->client = client;
}

/* ------------------------------------------------------------------ */
/* Demandes                                                            */
/* ------------------------------------------------------------------ */

static enum zbt_issue pret(struct zbt *z)
{
	if (!z->service || !z->a_adaptateur)
		return ZBT_E_SERVICE;
	return ZBT_OK;
}

enum zbt_issue zbt_alimenter(struct zbt *z, bool marche)
{
	enum zbt_issue i = pret(z);

	if (i != ZBT_OK)
		return i;
	return poser(z, ZBT_OP_ALIMENTER, 0, NULL, z->adaptateur, I_ADAPTATEUR,
		     "Powered", "b", marche);
}

enum zbt_issue zbt_rechercher(struct zbt *z, bool marche)
{
	enum zbt_issue i = pret(z);

	if (i != ZBT_OK)
		return i;
	if (!z->allume)
		return ZBT_E_PAS_PRET;
	return appeler(z, ZBT_OP_RECHERCHER, 0, marche, NULL, DELAI_APPEL,
		       z->adaptateur, I_ADAPTATEUR,
		       marche ? "StartDiscovery" : "StopDiscovery", NULL);
}

enum zbt_issue zbt_visible(struct zbt *z, unsigned secondes)
{
	enum zbt_issue i = pret(z);

	if (i != ZBT_OK)
		return i;
	if (!z->allume)
		return ZBT_E_PAS_PRET;
	if (secondes) {
		/* La durée d'abord : jamais visible sans limite. */
		i = poser(z, ZBT_OP_VISIBLE, AP_MUET, NULL, z->adaptateur,
			  I_ADAPTATEUR, "DiscoverableTimeout", "u", secondes);
		if (i != ZBT_OK)
			return i;
	}
	return poser(z, ZBT_OP_VISIBLE, 0, NULL, z->adaptateur, I_ADAPTATEUR,
		     "Discoverable", "b", secondes != 0);
}

enum zbt_issue zbt_appairer(struct zbt *z, const char *chemin)
{
	enum zbt_issue i = pret(z);

	if (i != ZBT_OK)
		return i;
	if (!z->allume)
		return ZBT_E_PAS_PRET;
	if (z->seq != SEQ_AUCUNE)
		return ZBT_E_OCCUPE;
	if (!chercher(z, chemin))
		return ZBT_E_INCONNU;
	copier(z->seq_chemin, sizeof(z->seq_chemin), chemin);
	z->seq_num++;	/* les réponses d'une séquence d'avant ne comptent plus */

	/*
	 * La recherche est arrêtée avant l'appairage (elle se partage la radio
	 * avec lui). Seule une recherche lancée par nous peut l'être.
	 */
	if (z->recherche && z->recherche_a_nous) {
		z->seq = SEQ_ARRET_RECHERCHE;
		i = appeler(z, ZBT_OP_RECHERCHER, AP_SEQ, 0, chemin,
			    DELAI_APPEL, z->adaptateur, I_ADAPTATEUR,
			    "StopDiscovery", NULL);
		if (i != ZBT_OK)
			z->seq = SEQ_AUCUNE;
		return i;
	}
	if (chercher(z, chemin)->appaire) {
		/* Déjà appairé : il reste la confiance et la connexion. La
		 * suite ne doit pas appeler de rappel depuis la demande. */
		struct zbt_appareil *a = chercher(z, chemin);

		if (!a->confiance)
			poser(z, ZBT_OP_CONFIANCE, AP_MUET, chemin, chemin,
			      I_APPAREIL, "Trusted", "b", 1);
		z->seq = SEQ_CONNEXION;
		i = appeler(z, ZBT_OP_CONNECTER, AP_SEQ, 0, chemin, DELAI_APPEL,
			    chemin, I_APPAREIL, "Connect", NULL);
		if (i != ZBT_OK)
			z->seq = SEQ_AUCUNE;
		return i;
	}
	z->seq = SEQ_APPAIRAGE;
	i = appeler(z, ZBT_OP_APPAIRER, AP_SEQ, 0, chemin, DELAI_APPAIRAGE,
		    chemin, I_APPAREIL, "Pair", NULL);
	if (i != ZBT_OK)
		z->seq = SEQ_AUCUNE;
	return i;
}

enum zbt_issue zbt_annuler_appairage(struct zbt *z)
{
	if (z->seq == SEQ_AUCUNE)
		return ZBT_E_INCONNU;
	if (z->seq == SEQ_SERVICES) {
		z->seq = SEQ_AUCUNE;
		return ZBT_OK;
	}
	if (z->seq != SEQ_APPAIRAGE)
		return ZBT_E_OCCUPE;
	/* L'issue de l'appairage (annulé) arrive par la réponse de Pair. */
	return appeler(z, ZBT_OP_APPAIRER, AP_MUET_TOUT, 0, z->seq_chemin,
		       DELAI_APPEL, z->seq_chemin, I_APPAREIL, "CancelPairing",
		       NULL);
}

enum zbt_issue zbt_connecter(struct zbt *z, const char *chemin)
{
	enum zbt_issue i = pret(z);

	if (i != ZBT_OK)
		return i;
	if (!z->allume)
		return ZBT_E_PAS_PRET;
	if (!chercher(z, chemin))
		return ZBT_E_INCONNU;
	return appeler(z, ZBT_OP_CONNECTER, 0, 0, chemin, DELAI_APPEL, chemin,
		       I_APPAREIL, "Connect", NULL);
}

enum zbt_issue zbt_deconnecter(struct zbt *z, const char *chemin)
{
	enum zbt_issue i = pret(z);

	if (i != ZBT_OK)
		return i;
	if (!chercher(z, chemin))
		return ZBT_E_INCONNU;
	return appeler(z, ZBT_OP_DECONNECTER, 0, 0, chemin, DELAI_APPEL, chemin,
		       I_APPAREIL, "Disconnect", NULL);
}

/* UUID distant du profil des appels : HFP (mains libres) d'abord. */
static const char *uuid_appels(const struct zbt_appareil *a)
{
	if (a->services & ZBT_S_HFP)
		return "0000111e-0000-1000-8000-00805f9b34fb";
	if (a->services & ZBT_S_HSP)
		return "00001108-0000-1000-8000-00805f9b34fb";
	return NULL;
}

static enum zbt_issue profil_appels(struct zbt *z, const char *chemin,
				    bool connecter)
{
	enum zbt_issue i = pret(z);
	const struct zbt_appareil *a;
	const char *uuid;

	if (i != ZBT_OK)
		return i;
	if (connecter && !z->allume)
		return ZBT_E_PAS_PRET;
	a = chercher(z, chemin);
	if (!a)
		return ZBT_E_INCONNU;
	uuid = uuid_appels(a);
	if (!uuid)
		return ZBT_E_PROFIL;
	return appeler(z, connecter ? ZBT_OP_APPELS : ZBT_OP_APPELS_FIN, 0, 0,
		       chemin, DELAI_APPEL, chemin, I_APPAREIL,
		       connecter ? "ConnectProfile" : "DisconnectProfile", "s",
		       uuid);
}

enum zbt_issue zbt_connecter_appels(struct zbt *z, const char *chemin)
{
	return profil_appels(z, chemin, true);
}

enum zbt_issue zbt_deconnecter_appels(struct zbt *z, const char *chemin)
{
	return profil_appels(z, chemin, false);
}

enum zbt_issue zbt_oublier(struct zbt *z, const char *chemin)
{
	enum zbt_issue i = pret(z);

	if (i != ZBT_OK)
		return i;
	if (!chercher(z, chemin))
		return ZBT_E_INCONNU;
	/* Une séquence en attente sur cet appareil s'arrête là. */
	if (z->seq == SEQ_SERVICES && !strcmp(z->seq_chemin, chemin))
		z->seq = SEQ_AUCUNE;
	return appeler(z, ZBT_OP_OUBLIER, 0, 0, chemin, DELAI_APPEL,
		       z->adaptateur, I_ADAPTATEUR, "RemoveDevice", "o", chemin);
}

/* ------------------------------------------------------------------ */
/* Fabricant                                                           */
/* ------------------------------------------------------------------ */

static bool hwdb_lire(const char *modalias, const char *cle, char *nom,
		      size_t taille)
{
	static sd_hwdb *base;
	static bool essaye;
	const char *v;

	if (!essaye) {
		essaye = true;
		if (sd_hwdb_new(&base) < 0)
			base = NULL;
	}
	if (!base || sd_hwdb_get(base, modalias, cle, &v) < 0 || !v || !*v)
		return false;
	copier(nom, taille, v);
	return true;
}

bool zbt_fabricant(const struct zbt_appareil *a, char *nom, size_t taille,
		   bool *sur)
{
	char q[64];
	unsigned o[6];

	if (sur)
		*sur = false;
	if (!a || !nom || !taille)
		return false;
	nom[0] = 0;
	/*
	 * Adresse publique : les trois premiers octets sont attribués par
	 * l'IEEE. Le bit « administrée localement » (0x02 du premier octet)
	 * dit qu'elle ne l'est pas.
	 */
	if (!a->adresse_aleatoire &&
	    sscanf(a->adresse, "%2x:%2x:%2x:%2x:%2x:%2x", &o[0], &o[1], &o[2],
		   &o[3], &o[4], &o[5]) == 6 && !(o[0] & 0x02)) {
		snprintf(q, sizeof(q), "OUI:%02X%02X%02X%02X%02X%02X", o[0],
			 o[1], o[2], o[3], o[4], o[5]);
		if (hwdb_lire(q, "ID_OUI_FROM_DATABASE", nom, taille)) {
			if (sur)
				*sur = true;
			return true;
		}
	}
	if (a->a_fabricant) {
		snprintf(q, sizeof(q), "bluetooth:v%04X", a->fabricant);
		if (hwdb_lire(q, "ID_VENDOR_FROM_DATABASE", nom, taille))
			return true;
	}
	if (a->modalias[0] &&
	    hwdb_lire(a->modalias, "ID_VENDOR_FROM_DATABASE", nom, taille))
		return true;
	return false;
}

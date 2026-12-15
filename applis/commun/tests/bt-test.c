// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Banc de zbt (applis/commun/bt.c) : un faux bluetoothd et le client dans le
 * même programme, sur un bus privé (lancé par scripts/test-applis-bt.sh sous
 * dbus-run-session). Rien de matériel, rien sur le bus système.
 *
 *   bt-test            le banc
 *   bt-test --voir [s] lecture seule sur le vrai bus système pendant s
 *                      secondes : état et appareils, adresses masquées.
 *                      N'envoie que GetManagedObjects.
 *
 * Toutes les adresses de ce fichier sont inventées (préfixe 02: « administrée
 * localement », ou préfixe 00:00:00 du registre de l'IEEE suivi de 12:34:56).
 *
 * Written for ztOS by x13alx, with Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "../bt.h"

/* même défaut que bt.c (le banc le raccourcit par -D) : sans lui, la
 * compilation pour le téléphone (--voir, --faire) échouait */
#ifndef ZBT_DELAI_SERVICES_MS
#define ZBT_DELAI_SERVICES_MS 8000
#endif
#ifndef ZBT_DELAI_AGENT_MS
#define ZBT_DELAI_AGENT_MS 60000
#endif

#include <poll.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include <systemd/sd-bus.h>

#define I_PROPS "org.freedesktop.DBus.Properties"
#define HCI     "/org/bluez/hci0"

/* ------------------------------------------------------------------ */
/* Journaux et vérifications                                           */
/* ------------------------------------------------------------------ */

struct journal {
	char l[400][160];
	int n;
};

static struct journal jc;  /* ce que le client a reçu (rappels) */
static struct journal jf;  /* ce que le faux bluetoothd a reçu */
static int bons, mauvais;

static void noter(struct journal *j, const char *fmt, ...)
{
	va_list va;

	if (j->n >= 400)
		return;
	va_start(va, fmt);
	vsnprintf(j->l[j->n++], sizeof(j->l[0]), fmt, va);
	va_end(va);
}

static int rang_de(const struct journal *j, const char *texte)
{
	int i;

	for (i = 0; i < j->n; i++)
		if (!strcmp(j->l[i], texte))
			return i;
	return -1;
}

static int compter(const struct journal *j, const char *debut)
{
	int i, n = 0;

	for (i = 0; i < j->n; i++)
		if (!strncmp(j->l[i], debut, strlen(debut)))
			n++;
	return n;
}

static void montrer(const char *nom, const struct journal *j)
{
	int i;

	for (i = 0; i < j->n; i++)
		fprintf(stderr, "    %s[%d] %s\n", nom, i, j->l[i]);
}

static void ok(int cond, const char *fmt, ...)
{
	char t[200];
	va_list va;

	va_start(va, fmt);
	vsnprintf(t, sizeof(t), fmt, va);
	va_end(va);
	if (cond) {
		bons++;
		return;
	}
	mauvais++;
	fprintf(stderr, "ECHEC : %s\n", t);
	montrer("client", &jc);
	montrer("faux", &jf);
}

#define VU(j, t)       ok(rang_de(j, t) >= 0, "attendu : %s", t)
#define PAS_VU(j, t)   ok(rang_de(j, t) < 0, "inattendu : %s", t)
#define AVANT(j, a, b) ok(rang_de(j, a) >= 0 && rang_de(j, a) < rang_de(j, b), \
			  "ordre : %s avant %s", a, b)

/* ------------------------------------------------------------------ */
/* Faux bluetoothd                                                     */
/* ------------------------------------------------------------------ */

struct faux {
	bool present;
	char chemin[64];
	char adresse[18];
	bool aleatoire;
	bool a_nom, a_classe, a_apparence, a_rssi, a_fabricant;
	char nom[160];
	uint32_t classe;
	uint16_t apparence;
	int16_t rssi;
	uint16_t fabricant;
	const char *uuid[3];
	bool appaire, confiance, connecte, resolus;
	bool a_batterie;
	uint8_t batterie;
	/* comportement */
	const char *pair_erreur;      /* nom d'erreur rendu par Pair */
	bool pair_code;               /* Pair fait confirmer 012345 */
	bool resolus_tard;            /* ServicesResolved laissé à faux */
	const char *connect_erreur, *connect_message;
	const char *profil_erreur;    /* nom d'erreur rendu par ConnectProfile */
};

static sd_bus *bf;                 /* bus du faux bluetoothd */
static struct faux fa[64];
static int nfa;
static bool f_allume = true, f_recherche, f_visible;
static uint32_t f_duree_visible;
static char f_agent_qui[64], f_agent_chemin[64];
static bool f_agent_defaut;
static sd_bus_message *f_pair;     /* Pair en attente de l'agent */
static struct faux *f_pair_app;
static bool f_demarrage_auto_vu;
static const char *f_oubli_erreur;

static const char *court(const char *chemin)
{
	const char *p = strrchr(chemin, '/');

	return p ? p + 1 : chemin;
}

static struct faux *faux_de(const char *chemin)
{
	int i;

	for (i = 0; i < nfa; i++)
		if (fa[i].present && !strcmp(fa[i].chemin, chemin))
			return &fa[i];
	return NULL;
}

static void f_props_adaptateur(sd_bus_message *m)
{
	sd_bus_message_open_container(m, 'e', "sa{sv}");
	sd_bus_message_append(m, "s", "org.bluez.Adapter1");
	sd_bus_message_append(m, "a{sv}", 5,
			      "Address", "s", "02:00:00:00:00:01",
			      "Alias", "s", "banc",
			      "Powered", "b", f_allume,
			      "Discovering", "b", f_recherche,
			      "Discoverable", "b", f_visible);
	sd_bus_message_close_container(m);
}

static void f_props_appareil(sd_bus_message *m, const struct faux *f)
{
	int i;

	sd_bus_message_open_container(m, 'e', "sa{sv}");
	sd_bus_message_append(m, "s", "org.bluez.Device1");
	sd_bus_message_open_container(m, 'a', "{sv}");
	sd_bus_message_append(m, "{sv}", "Address", "s", f->adresse);
	sd_bus_message_append(m, "{sv}", "AddressType", "s",
			      f->aleatoire ? "random" : "public");
	if (f->a_nom)
		sd_bus_message_append(m, "{sv}", "Name", "s", f->nom);
	/* Sans nom, bluetoothd donne l'adresse avec des tirets pour alias. */
	sd_bus_message_append(m, "{sv}", "Alias", "s",
			      f->a_nom ? f->nom : "02-00-00-00-00-99");
	if (f->a_classe)
		sd_bus_message_append(m, "{sv}", "Class", "u", f->classe);
	if (f->a_apparence)
		sd_bus_message_append(m, "{sv}", "Appearance", "q",
				      f->apparence);
	if (f->a_rssi)
		sd_bus_message_append(m, "{sv}", "RSSI", "n", f->rssi);
	if (f->a_fabricant)
		sd_bus_message_append(m, "{sv}", "ManufacturerData", "a{qv}", 1,
				      f->fabricant, "ay", 2, 1, 2);
	sd_bus_message_open_container(m, 'e', "sv");
	sd_bus_message_append(m, "s", "UUIDs");
	sd_bus_message_open_container(m, 'v', "as");
	sd_bus_message_open_container(m, 'a', "s");
	for (i = 0; i < 3 && f->uuid[i]; i++)
		sd_bus_message_append(m, "s", f->uuid[i]);
	sd_bus_message_close_container(m);
	sd_bus_message_close_container(m);
	sd_bus_message_close_container(m);
	sd_bus_message_append(m, "{sv}", "Paired", "b", f->appaire);
	sd_bus_message_append(m, "{sv}", "Bonded", "b", f->appaire);
	sd_bus_message_append(m, "{sv}", "Trusted", "b", f->confiance);
	sd_bus_message_append(m, "{sv}", "Connected", "b", f->connecte);
	sd_bus_message_append(m, "{sv}", "ServicesResolved", "b", f->resolus);
	/* Une propriété d'un type inattendu doit être sautée sans dégât. */
	sd_bus_message_append(m, "{sv}", "AdvertisingFlags", "ay", 1, 6);
	sd_bus_message_append(m, "{sv}", "Adapter", "o", HCI);
	sd_bus_message_close_container(m);
	sd_bus_message_close_container(m);
	if (f->a_batterie) {
		sd_bus_message_open_container(m, 'e', "sa{sv}");
		sd_bus_message_append(m, "s", "org.bluez.Battery1");
		sd_bus_message_append(m, "a{sv}", 1, "Percentage", "y",
				      f->batterie);
		sd_bus_message_close_container(m);
	}
}

static void f_annoncer(const struct faux *f)
{
	sd_bus_message *m = NULL;

	sd_bus_message_new_signal(bf, &m, "/",
				  "org.freedesktop.DBus.ObjectManager",
				  "InterfacesAdded");
	sd_bus_message_append(m, "o", f->chemin);
	sd_bus_message_open_container(m, 'a', "{sa{sv}}");
	f_props_appareil(m, f);
	sd_bus_message_close_container(m);
	sd_bus_send(bf, m, NULL);
	sd_bus_message_unref(m);
}

static void f_retirer(struct faux *f)
{
	f->present = false;
	sd_bus_emit_signal(bf, "/", "org.freedesktop.DBus.ObjectManager",
			   "InterfacesRemoved", "oas", f->chemin, 1,
			   "org.bluez.Device1");
}

static void f_change_bool(const char *chemin, const char *interface,
			  const char *prop, int v)
{
	sd_bus_emit_signal(bf, chemin, I_PROPS, "PropertiesChanged",
			   "sa{sv}as", interface, 1, prop, "b", v, 0);
}

static struct faux *f_creer(const char *nom_court, const char *nom)
{
	struct faux *f = &fa[nfa];

	memset(f, 0, sizeof(*f));
	f->present = true;
	snprintf(f->chemin, sizeof(f->chemin), HCI "/%s", nom_court);
	snprintf(f->adresse, sizeof(f->adresse), "02:00:00:00:01:%02X",
		 nfa & 0xff);
	if (nom) {
		f->a_nom = true;
		snprintf(f->nom, sizeof(f->nom), "%s", nom);
	}
	nfa++;
	return f;
}

static int f_objets(sd_bus_message *m, void *u, sd_bus_error *e)
{
	sd_bus_message *r = NULL;
	int i;

	(void)u;
	(void)e;
	if (!sd_bus_message_is_method_call(m,
			"org.freedesktop.DBus.ObjectManager",
			"GetManagedObjects"))
		return 0;
	if (sd_bus_message_get_auto_start(m))
		f_demarrage_auto_vu = true;
	sd_bus_message_new_method_return(m, &r);
	sd_bus_message_open_container(r, 'a', "{oa{sa{sv}}}");

	/* Un appareil avant son adaptateur : l'ordre n'est pas garanti. */
	for (i = 0; i < nfa; i++) {
		if (!fa[i].present)
			continue;
		sd_bus_message_open_container(r, 'e', "oa{sa{sv}}");
		sd_bus_message_append(r, "o", fa[i].chemin);
		sd_bus_message_open_container(r, 'a', "{sa{sv}}");
		f_props_appareil(r, &fa[i]);
		sd_bus_message_close_container(r);
		sd_bus_message_close_container(r);
		if (i == 0) {
			sd_bus_message_open_container(r, 'e', "oa{sa{sv}}");
			sd_bus_message_append(r, "o", HCI);
			sd_bus_message_open_container(r, 'a', "{sa{sv}}");
			f_props_adaptateur(r);
			sd_bus_message_close_container(r);
			sd_bus_message_close_container(r);
		}
	}
	sd_bus_message_open_container(r, 'e', "oa{sa{sv}}");
	sd_bus_message_append(r, "o", "/org/bluez");
	sd_bus_message_open_container(r, 'a', "{sa{sv}}");
	sd_bus_message_open_container(r, 'e', "sa{sv}");
	sd_bus_message_append(r, "s", "org.bluez.AgentManager1");
	sd_bus_message_append(r, "a{sv}", 0);
	sd_bus_message_close_container(r);
	sd_bus_message_close_container(r);
	sd_bus_message_close_container(r);

	sd_bus_message_close_container(r);
	sd_bus_send(bf, r, NULL);
	sd_bus_message_unref(r);
	return 1;
}

static void f_pair_fini(struct faux *f, sd_bus_message *m)
{
	f->appaire = true;
	f->connecte = true;
	f_change_bool(f->chemin, "org.bluez.Device1", "Connected", 1);
	f_change_bool(f->chemin, "org.bluez.Device1", "Paired", 1);
	if (!f->resolus_tard) {
		f->resolus = true;
		f_change_bool(f->chemin, "org.bluez.Device1",
			      "ServicesResolved", 1);
	}
	sd_bus_reply_method_return(m, NULL);
}

static int f_reponse_agent(sd_bus_message *m, void *u, sd_bus_error *e)
{
	(void)u;
	(void)e;
	if (!f_pair)
		return 1;
	if (sd_bus_message_is_method_error(m, NULL)) {
		noter(&jf, "agent refuse %s",
		      sd_bus_message_get_error(m)->name);
		sd_bus_reply_method_errorf(f_pair,
			"org.bluez.Error.AuthenticationRejected", "refuse");
	} else {
		noter(&jf, "agent accepte");
		f_pair_fini(f_pair_app, f_pair);
	}
	sd_bus_message_unref(f_pair);
	f_pair = NULL;
	return 1;
}

static int f_poser(sd_bus_message *m, const char *chemin)
{
	const char *interface, *prop, *sig = NULL;
	struct faux *f = faux_de(chemin);
	int b = 0;
	uint32_t n = 0;

	sd_bus_message_read(m, "ss", &interface, &prop);
	sd_bus_message_peek_type(m, NULL, &sig);
	if (sig && !strcmp(sig, "b"))
		sd_bus_message_read(m, "v", "b", &b);
	else if (sig && !strcmp(sig, "u"))
		sd_bus_message_read(m, "v", "u", &n);
	noter(&jf, "Set %s %s %d", court(chemin), prop, b ? b : (int)n);

	if (!strcmp(chemin, HCI) && !strcmp(prop, "Powered")) {
		f_allume = b;
		f_change_bool(HCI, "org.bluez.Adapter1", "Powered", b);
	} else if (!strcmp(chemin, HCI) && !strcmp(prop, "Discoverable")) {
		f_visible = b;
		f_change_bool(HCI, "org.bluez.Adapter1", "Discoverable", b);
	} else if (!strcmp(chemin, HCI) &&
		   !strcmp(prop, "DiscoverableTimeout")) {
		f_duree_visible = n;
	} else if (f && !strcmp(prop, "Trusted")) {
		f->confiance = b;
		f_change_bool(chemin, "org.bluez.Device1", "Trusted", b);
	} else {
		return sd_bus_reply_method_errorf(m,
			"org.freedesktop.DBus.Error.UnknownProperty", "?");
	}
	return sd_bus_reply_method_return(m, NULL);
}

static int f_methode(sd_bus_message *m, void *u, sd_bus_error *e)
{
	const char *chemin = sd_bus_message_get_path(m);
	const char *membre = sd_bus_message_get_member(m);
	const char *interface = sd_bus_message_get_interface(m);
	struct faux *f = faux_de(chemin);

	(void)u;
	(void)e;
	if (sd_bus_message_get_auto_start(m))
		f_demarrage_auto_vu = true;
	if (!interface || !membre)
		return 0;
	if (!strcmp(interface, I_PROPS) && !strcmp(membre, "Set"))
		return f_poser(m, chemin) < 0 ? 0 : 1;

	if (!strcmp(interface, "org.bluez.AgentManager1")) {
		const char *objet, *capacite = "";

		if (!strcmp(membre, "RegisterAgent")) {
			sd_bus_message_read(m, "os", &objet, &capacite);
			snprintf(f_agent_qui, sizeof(f_agent_qui), "%s",
				 sd_bus_message_get_sender(m));
			snprintf(f_agent_chemin, sizeof(f_agent_chemin), "%s",
				 objet);
			noter(&jf, "RegisterAgent %s", capacite);
		} else if (!strcmp(membre, "RequestDefaultAgent")) {
			f_agent_defaut = true;
			noter(&jf, "RequestDefaultAgent");
		} else if (!strcmp(membre, "UnregisterAgent")) {
			f_agent_qui[0] = 0;
			noter(&jf, "UnregisterAgent");
		}
		sd_bus_reply_method_return(m, NULL);
		return 1;
	}

	if (!strcmp(interface, "org.bluez.Adapter1")) {
		if (!strcmp(membre, "StartDiscovery") ||
		    !strcmp(membre, "StopDiscovery")) {
			noter(&jf, "%s", membre);
			f_recherche = membre[2] == 'a';
			f_change_bool(HCI, "org.bluez.Adapter1", "Discovering",
				      f_recherche);
			sd_bus_reply_method_return(m, NULL);
			return 1;
		}
		if (!strcmp(membre, "RemoveDevice")) {
			const char *objet;
			struct faux *g;

			sd_bus_message_read(m, "o", &objet);
			g = faux_de(objet);
			noter(&jf, "RemoveDevice %s", court(objet));
			if (f_oubli_erreur || !g) {
				sd_bus_reply_method_errorf(m, f_oubli_erreur ?
					f_oubli_erreur :
					"org.bluez.Error.DoesNotExist", "non");
				return 1;
			}
			f_retirer(g);
			sd_bus_reply_method_return(m, NULL);
			return 1;
		}
	}

	if (f && !strcmp(interface, "org.bluez.Device1")) {
		noter(&jf, "%s %s", membre, court(chemin));
		if (!strcmp(membre, "Pair")) {
			if (f->pair_erreur) {
				sd_bus_reply_method_errorf(m, f->pair_erreur,
							   "non");
				return 1;
			}
			if (f->pair_code) {
				f_pair = sd_bus_message_ref(m);
				f_pair_app = f;
				sd_bus_call_method_async(bf, NULL, f_agent_qui,
					f_agent_chemin, "org.bluez.Agent1",
					"RequestConfirmation", f_reponse_agent,
					NULL, "ou", chemin, (uint32_t)12345);
				return 1;
			}
			f_pair_fini(f, m);
			return 1;
		}
		if (!strcmp(membre, "Connect")) {
			if (f->connect_erreur) {
				sd_bus_reply_method_errorf(m, f->connect_erreur,
					"%s", f->connect_message ?
					f->connect_message : "non");
				return 1;
			}
			if (!f->connecte) {
				f->connecte = true;
				f_change_bool(chemin, "org.bluez.Device1",
					      "Connected", 1);
			}
			sd_bus_reply_method_return(m, NULL);
			return 1;
		}
		if (!strcmp(membre, "Disconnect")) {
			f->connecte = false;
			f_change_bool(chemin, "org.bluez.Device1", "Connected",
				      0);
			sd_bus_reply_method_return(m, NULL);
			return 1;
		}
		if (!strcmp(membre, "ConnectProfile") ||
		    !strcmp(membre, "DisconnectProfile")) {
			const char *uuid = "";

			sd_bus_message_read(m, "s", &uuid);
			/* les 4 chiffres du court : « 111e », « 1108 » */
			noter(&jf, "%s %s %.4s", membre, court(chemin),
			      strlen(uuid) >= 8 ? uuid + 4 : uuid);
			if (f->profil_erreur && membre[0] == 'C') {
				sd_bus_reply_method_errorf(m, f->profil_erreur,
							   "non");
				return 1;
			}
			sd_bus_reply_method_return(m, NULL);
			return 1;
		}
	}
	return 0;
}

/* ------------------------------------------------------------------ */
/* Client                                                              */
/* ------------------------------------------------------------------ */

static sd_bus *bc;
static struct zbt *z;
static const char *nom_op[] = {
	"alimenter", "rechercher", "visible", "appairer", "confiance",
	"connecter", "deconnecter", "oublier", "agent", "appels", "appels_fin",
};
static const char *nom_dem[] = {
	"confirmer", "saisir-code", "saisir-pin", "afficher", "autoriser",
	"service", "fin",
};
static int repondre_auto;  /* 0 : rien, 1 : accepter, 2 : refuser */

static void c_etat(void *u)
{
	(void)u;
	noter(&jc, "etat");
}

static void c_appareil(void *u, const struct zbt_appareil *a,
		       enum zbt_evenement ev)
{
	static const char *n[] = { "ajout", "change", "retrait" };

	(void)u;
	noter(&jc, "%s %s", n[ev], court(a->chemin));
}

static void c_issue(void *u, enum zbt_op op, const char *chemin,
		    enum zbt_issue i, const char *erreur)
{
	(void)u;
	noter(&jc, "issue %s %s %s%s%s", nom_op[op],
	      chemin ? court(chemin) : "-", zbt_issue_cle(i),
	      erreur ? " " : "", erreur ? erreur : "");
}

static void c_demande(void *u, const struct zbt_demande *d)
{
	(void)u;
	noter(&jc, "demande %s %s %s", nom_dem[d->type],
	      d->appareil ? court(d->appareil->chemin) : "-", d->code);
	if (d->type == ZBT_D_CONFIRMER && repondre_auto)
		zbt_repondre(z, repondre_auto == 1, NULL);
}

static const struct zbt_rappels rappels = {
	.etat = c_etat,
	.appareil = c_appareil,
	.issue = c_issue,
	.demande = c_demande,
};

/* Fait tourner les deux bus jusqu'au calme (ou ms millisecondes de plus). */
static void pomper(int ms)
{
	struct timespec debut, t;
	int calme = 0;

	clock_gettime(CLOCK_MONOTONIC, &debut);
	for (;;) {
		struct pollfd p[2] = {
			{ .fd = sd_bus_get_fd(bf), .events = POLLIN },
			{ .fd = zbt_fd(z), .events = POLLIN },
		};
		int actif = 0, r;
		long ecoule;

		while ((r = sd_bus_process(bf, NULL)) > 0)
			actif = 1;
		sd_bus_flush(bf);
		zbt_traiter(z);
		sd_bus_flush(bc);
		clock_gettime(CLOCK_MONOTONIC, &t);
		ecoule = (t.tv_sec - debut.tv_sec) * 1000 +
			 (t.tv_nsec - debut.tv_nsec) / 1000000;
		if (poll(p, 2, 15) > 0)
			actif = 1;
		calme = actif ? 0 : calme + 1;
		if (calme >= 4 && ecoule >= ms)
			break;
		if (ecoule > ms + 5000)
			break;
	}
}

static void vider_journaux(void)
{
	jc.n = jf.n = 0;
}

static const struct zbt_appareil *app(const char *nom_court)
{
	char c[128];

	snprintf(c, sizeof(c), HCI "/%s", nom_court);
	return zbt_trouver(z, c);
}

static char *chemin(const char *nom_court)
{
	static char c[4][128];
	static int i;

	i = (i + 1) % 4;
	snprintf(c[i], sizeof(c[i]), HCI "/%s", nom_court);
	return c[i];
}

/* ------------------------------------------------------------------ */
/* Essais                                                              */
/* ------------------------------------------------------------------ */

static void essai_tables(void)
{
	char t[32];

	/* Classes relevées dans les Assigned Numbers (famille, détail). */
	ok(zbt_type_de(true, 0x240404, false, 0, "") == ZBT_T_CASQUE,
	   "classe micro-casque");
	ok(zbt_type_de(true, 0x240414, false, 0, "") == ZBT_T_ENCEINTE,
	   "classe haut-parleur");
	ok(zbt_type_de(true, 0x240418, false, 0, "") == ZBT_T_ECOUTEURS,
	   "classe ecouteurs");
	ok(zbt_type_de(true, 0x5a020c, false, 0, "") == ZBT_T_TELEPHONE,
	   "classe telephone");
	ok(zbt_type_de(true, 0x3e010c, false, 0, "") == ZBT_T_ORDINATEUR,
	   "classe ordinateur portable");
	ok(zbt_type_de(true, 0x00011c, false, 0, "") == ZBT_T_TABLETTE,
	   "classe tablette");
	ok(zbt_type_de(true, 0x002540, false, 0, "") == ZBT_T_CLAVIER,
	   "classe clavier");
	ok(zbt_type_de(true, 0x002580, false, 0, "") == ZBT_T_SOURIS,
	   "classe souris");
	ok(zbt_type_de(true, 0x002508, false, 0, "") == ZBT_T_MANETTE,
	   "classe manette");
	ok(zbt_type_de(true, 0x040680, false, 0, "") == ZBT_T_IMPRIMANTE,
	   "classe imprimante");
	ok(zbt_type_de(true, 0x08043c, false, 0, "") == ZBT_T_TELEVISION,
	   "classe television");
	ok(zbt_type_de(true, 0x200420, false, 0, "") == ZBT_T_VOITURE,
	   "classe autoradio");
	ok(zbt_type_de(true, 0x000704, false, 0, "") == ZBT_T_MONTRE,
	   "classe montre");
	ok(zbt_type_de(true, 0x000800, false, 0, "") == ZBT_T_AUTRE,
	   "classe jouet : autre");
	ok(zbt_type_de(true, 0x001f00, true, 0x03c1, "") == ZBT_T_CLAVIER,
	   "classe non rangee : l'apparence decide");
	ok(zbt_type_de(false, 0, true, 0x0041, "") == ZBT_T_TELEPHONE,
	   "apparence telephone");
	ok(zbt_type_de(false, 0, true, 0x00c1, "") == ZBT_T_MONTRE,
	   "apparence montre");
	ok(zbt_type_de(false, 0, true, 0x03c2, "") == ZBT_T_SOURIS,
	   "apparence souris");
	ok(zbt_type_de(false, 0, true, 0x03c4, "") == ZBT_T_MANETTE,
	   "apparence manette");
	ok(zbt_type_de(false, 0, true, 0x0841, "") == ZBT_T_ENCEINTE,
	   "apparence enceinte");
	ok(zbt_type_de(false, 0, true, 0x0941, "") == ZBT_T_ECOUTEURS,
	   "apparence oreillette");
	ok(zbt_type_de(false, 0, true, 0x0942, "") == ZBT_T_CASQUE,
	   "apparence micro-casque");
	ok(zbt_type_de(false, 0, true, 0x0a01, "") == ZBT_T_TELEVISION,
	   "apparence television");
	ok(zbt_type_de(false, 0, true, 0x0087, "") == ZBT_T_TABLETTE,
	   "apparence tablette");
	ok(zbt_type_de(false, 0, false, 0, "audio-card") == ZBT_T_ENCEINTE,
	   "icone audio-card");
	ok(zbt_type_de(false, 0, false, 0, "scanner") == ZBT_T_AUTRE,
	   "icone hors table");
	ok(zbt_type_de(false, 0, false, 0, "") == ZBT_T_INCONNU, "rien");
	ok(!strcmp(zbt_type_cle(ZBT_T_ENCEINTE), "bt_type_enceinte"),
	   "cle du type");
	ok(!strcmp(zbt_type_cle((enum zbt_type)99), "bt_type_inconnu"),
	   "cle hors bornes");

	ok(zbt_service_de("0000110b-0000-1000-8000-00805f9b34fb") ==
	   ZBT_S_AUDIO, "uuid a2dp");
	ok(zbt_service_de("0000111E-0000-1000-8000-00805F9B34FB") ==
	   (ZBT_S_MAINS_LIBRES | ZBT_S_HFP), "uuid hfp en majuscules");
	ok(zbt_service_de("00001108-0000-1000-8000-00805f9b34fb") ==
	   (ZBT_S_MAINS_LIBRES | ZBT_S_HSP), "uuid hsp");
	ok(zbt_service_de("0000111f-0000-1000-8000-00805f9b34fb") ==
	   ZBT_S_MAINS_LIBRES, "uuid passerelle hfp : ni HFP ni HSP");
	ok(zbt_service_de("00001812-0000-1000-8000-00805f9b34fb") ==
	   ZBT_S_SAISIE, "uuid hog");
	ok(zbt_service_de("0000110b-0000-1000-8000-00805f9b34fc") == 0,
	   "uuid hors base");
	ok(zbt_service_de("110b") == 0, "uuid court");
	ok(zbt_service_de(NULL) == 0, "uuid nul");

	zbt_masquer("12:34:56:78:9A:BC", t, sizeof(t));
	ok(!strcmp(t, "XX:XX:XX:XX:XX:XX"), "adresse masquee");
}

static void monter_faux(void)
{
	struct faux *f;
	char n[16];
	int i;

	/* 30 appareils nommés non appairés : plus que l'ancien plafond (24). */
	for (i = 0; i < 30; i++) {
		snprintf(n, sizeof(n), "d%02d", i);
		f = f_creer(n, n);
		f->a_rssi = true;
		f->rssi = (int16_t)(-40 - i);
	}
	/* 5 sans nom, signal fort. */
	for (i = 0; i < 5; i++) {
		snprintf(n, sizeof(n), "s%d", i);
		f = f_creer(n, NULL);
		f->aleatoire = true;
		f->a_rssi = true;
		f->rssi = -20;
	}
	/* Un sans nom mais appairé : jamais masqué. */
	f = f_creer("sp", NULL);
	f->appaire = true;
	/* L'enceinte : appairée plus tard. */
	f = f_creer("enceinte", "Enceinte");
	f->a_classe = true;
	f->classe = 0x240414;
	f->uuid[0] = "0000110b-0000-1000-8000-00805f9b34fb";
	f->uuid[1] = "0000110e-0000-1000-8000-00805f9b34fb";
	f->resolus_tard = true;
	/* Le casque : appairé, connecté, avec batterie ; créé en dernier. */
	f = f_creer("casque", "Casque");
	f->a_classe = true;
	f->classe = 0x240404;
	f->appaire = f->confiance = f->connecte = f->resolus = true;
	f->a_batterie = true;
	f->batterie = 80;
	f->uuid[0] = "0000111e-0000-1000-8000-00805f9b34fb";
	/* Un téléphone qui fait comparer un code. */
	f = f_creer("tel", "Telephone");
	f->a_classe = true;
	f->classe = 0x5a020c;
	f->pair_code = true;
	/* Un appareil qui refuse l'appairage. */
	f = f_creer("refus", "Refus");
	f->pair_erreur = "org.bluez.Error.AuthenticationFailed";
	/* Un appareil qui s'appaire mais n'a aucun profil à connecter. */
	f = f_creer("muet", "Muet");
	f->connect_erreur = "org.bluez.Error.Failed";
	f->connect_message = "br-connection-profile-unavailable";
	/* Un appareil LE annoncé par un fabricant. */
	f = f_creer("le", "Capteur");
	f->aleatoire = true;
	f->a_apparence = true;
	f->apparence = 0x0541;
	f->a_fabricant = true;
	f->fabricant = 0x004c;
}

static void essai_ouverture(void)
{
	struct zbt_etat e;
	const struct zbt_appareil *t[64];
	const struct zbt_appareil *a;
	size_t n;

	pomper(50);
	zbt_etat(z, &e);
	ok(e.service && e.adaptateur && e.allume && !e.recherche,
	   "etat a l'ouverture");
	ok(!strcmp(e.nom, "banc"), "nom de l'adaptateur");
	ok(e.connus == 42, "42 appareils connus (%u)", e.connus);
	ok(e.connectes == 1 && !strcmp(e.nom_connecte, "Casque"),
	   "un connecte : le casque");
	ok(e.batterie_connecte == 80, "batterie du casque");
	ok(!f_demarrage_auto_vu, "aucun appel ne demarre bluetoothd");
	VU(&jf, "RegisterAgent KeyboardDisplay");
	VU(&jf, "RequestDefaultAgent");
	ok(compter(&jc, "ajout ") == 42, "42 ajouts (%d)",
	   compter(&jc, "ajout "));
	/* d00 est lu avant l'adaptateur dans la réponse. */
	VU(&jc, "ajout d00");

	n = zbt_liste(z, t, 64, 0);
	ok(n == 37, "37 sans les sans-nom (%zu)", n);
	ok(zbt_sans_nom(z) == 5, "5 sans nom masques");
	ok(n > 2 && !strcmp(court(t[0]->chemin), "casque"),
	   "le connecte en tete");
	ok(n > 2 && !strcmp(court(t[1]->chemin), "sp"),
	   "l'appaire sans nom ensuite, jamais masque");
	ok(n > 2 && !strcmp(court(t[2]->chemin), "d00"),
	   "puis le signal le plus fort");
	n = zbt_liste(z, t, 64, ZBT_L_SANS_NOM);
	ok(n == 42, "42 avec les sans-nom (%zu)", n);
	ok(n > 2 && !strcmp(court(t[2]->chemin), "s0"),
	   "les sans-nom tries par signal");
	n = zbt_liste(z, t, 1, ZBT_L_APPAIRES);
	ok(n == 2, "2 appaires, meme si le tableau n'en tient qu'un (%zu)", n);
	n = zbt_liste(z, NULL, 0, 0);
	ok(n == 37, "compte sans tableau");

	a = app("casque");
	ok(a && a->type == ZBT_T_CASQUE && (a->services & ZBT_S_MAINS_LIBRES),
	   "casque : type et services");
	ok(a && a->appaire && a->confiance && a->connecte, "casque : etat");
	a = app("enceinte");
	ok(a && a->type == ZBT_T_ENCEINTE &&
	   a->services == (ZBT_S_AUDIO | ZBT_S_COMMANDES),
	   "enceinte : type et services");
	a = app("s0");
	ok(a && !a->a_nom && a->adresse_aleatoire &&
	   !strcmp(a->alias, "02-00-00-00-00-99"), "sans nom : Name absent");
	a = app("le");
	ok(a && a->type == ZBT_T_CAPTEUR && a->a_fabricant &&
	   a->fabricant == 0x004c, "le : apparence et fabricant");
	ok(zbt_trouver(z, "/org/bluez/hci0/absent") == NULL, "inconnu");
}

static void essai_adaptateur(void)
{
	struct zbt_etat e;

	vider_journaux();
	ok(zbt_alimenter(z, false) == ZBT_OK, "eteindre part");
	pomper(30);
	zbt_etat(z, &e);
	ok(!e.allume, "eteint");
	VU(&jc, "issue alimenter - bt_issue_ok");
	VU(&jc, "etat");
	ok(zbt_rechercher(z, true) == ZBT_E_PAS_PRET,
	   "pas de recherche eteint");
	ok(zbt_appairer(z, chemin("enceinte")) == ZBT_E_PAS_PRET,
	   "pas d'appairage eteint");
	ok(zbt_alimenter(z, true) == ZBT_OK, "allumer part");
	pomper(30);
	zbt_etat(z, &e);
	ok(e.allume, "allume");

	vider_journaux();
	ok(zbt_visible(z, 120) == ZBT_OK, "visible part");
	pomper(30);
	AVANT(&jf, "Set hci0 DiscoverableTimeout 120", "Set hci0 Discoverable 1");
	zbt_etat(z, &e);
	ok(e.visible, "visible");
	ok(compter(&jc, "issue visible") == 1, "une seule issue pour visible");
	zbt_visible(z, 0);
	pomper(30);
	zbt_etat(z, &e);
	ok(!e.visible, "plus visible");
}

static void essai_recherche(void)
{
	struct zbt_etat e;
	struct faux *f;
	const struct zbt_appareil *a;

	vider_journaux();
	ok(zbt_rechercher(z, true) == ZBT_OK, "recherche part");
	pomper(30);
	zbt_etat(z, &e);
	ok(e.recherche, "recherche en cours");
	VU(&jc, "issue rechercher - bt_issue_ok");

	f = f_creer("neuf", "Neuf");
	f->a_rssi = true;
	f->rssi = -30;
	f_annoncer(f);
	pomper(30);
	VU(&jc, "ajout neuf");
	a = app("neuf");
	ok(a && a->a_rssi && a->rssi == -30, "signal du nouveau");

	/* Le signal disparaît (liste « invalidated »). */
	sd_bus_emit_signal(bf, f->chemin, I_PROPS, "PropertiesChanged",
			   "sa{sv}as", "org.bluez.Device1", 0, 1, "RSSI");
	pomper(30);
	a = app("neuf");
	ok(a && !a->a_rssi, "signal retire");

	/* Un nom arrive pour un sans-nom : il n'est plus masqué. */
	sd_bus_emit_signal(bf, chemin("s4"), I_PROPS, "PropertiesChanged",
			   "sa{sv}as", "org.bluez.Device1", 2,
			   "Name", "s", "Baptise", "Alias", "s", "Baptise", 0);
	pomper(30);
	a = app("s4");
	ok(a && a->a_nom && !strcmp(a->alias, "Baptise"), "nom arrive");
	ok(zbt_sans_nom(z) == 4, "4 sans nom restants");
}

static void essai_appairage(void)
{
	const struct zbt_appareil *a;
	struct faux *f = faux_de(chemin("enceinte"));

	/* L'enceinte, recherche en cours, services lus avec retard. */
	vider_journaux();
	ok(zbt_appairer(z, chemin("enceinte")) == ZBT_OK, "appairage part");
	ok(zbt_appairer(z, chemin("tel")) == ZBT_E_OCCUPE,
	   "un seul appairage a la fois");
	ok(jc.n == 0, "aucun rappel depuis la demande");
	pomper(60);
	AVANT(&jf, "StopDiscovery", "Pair enceinte");
	VU(&jc, "issue appairer enceinte bt_issue_ok");
	VU(&jf, "Set enceinte Trusted 1");
	PAS_VU(&jf, "Connect enceinte");
	PAS_VU(&jc, "issue connecter enceinte bt_issue_ok");
	PAS_VU(&jc, "issue confiance enceinte bt_issue_ok");
	ok(zbt_delai_ms(z) >= 0, "une echeance est armee");
	/* Les services arrivent : la connexion part. */
	f->resolus = true;
	f_change_bool(f->chemin, "org.bluez.Device1", "ServicesResolved", 1);
	pomper(60);
	VU(&jf, "Connect enceinte");
	AVANT(&jc, "issue appairer enceinte bt_issue_ok",
	      "issue connecter enceinte bt_issue_ok");
	a = app("enceinte");
	ok(a && a->appaire && a->confiance && a->connecte, "enceinte prete");

	/* Appairé, mais rien à connecter : deux issues distinctes. */
	vider_journaux();
	ok(zbt_appairer(z, chemin("muet")) == ZBT_OK, "muet part");
	pomper(60);
	PAS_VU(&jf, "StopDiscovery");
	VU(&jc, "issue appairer muet bt_issue_ok");
	VU(&jc, "issue connecter muet bt_issue_profil "
	   "org.bluez.Error.Failed: br-connection-profile-unavailable");
	a = app("muet");
	ok(a && a->appaire, "muet reste appaire");

	/* Refus : pas de connexion tentée. */
	vider_journaux();
	ok(zbt_appairer(z, chemin("refus")) == ZBT_OK, "refus part");
	pomper(60);
	VU(&jc, "issue appairer refus bt_issue_auth_echec "
	   "org.bluez.Error.AuthenticationFailed");
	PAS_VU(&jf, "Connect refus");
	ok(compter(&jc, "issue connecter") == 0, "aucune issue de connexion");
	ok(zbt_appairer(z, chemin("absent")) == ZBT_E_INCONNU,
	   "appareil inconnu : rien ne part");

	/* Déjà appairé : droit à la connexion. */
	vider_journaux();
	ok(zbt_deconnecter(z, chemin("enceinte")) == ZBT_OK, "deconnexion");
	pomper(40);
	VU(&jc, "issue deconnecter enceinte bt_issue_ok");
	ok(zbt_appairer(z, chemin("enceinte")) == ZBT_OK, "reconnexion");
	pomper(40);
	ok(compter(&jf, "Pair enceinte") == 0, "pas de second Pair");
	VU(&jc, "issue connecter enceinte bt_issue_ok");
}

static void essai_delai_services(void)
{
	struct faux *f = f_creer("lent", "Lent");

	/* ServicesResolved n'arrive jamais : la connexion part à l'échéance. */
	f->resolus_tard = true;
	f_annoncer(f);
	pomper(30);
	vider_journaux();
	ok(zbt_appairer(z, f->chemin) == ZBT_OK, "lent part");
	pomper(60);
	PAS_VU(&jf, "Connect lent");
	ok(zbt_delai_ms(z) >= 0 && zbt_delai_ms(z) <= ZBT_DELAI_SERVICES_MS,
	   "echeance dans le delai (%d ms)", zbt_delai_ms(z));
	pomper(ZBT_DELAI_SERVICES_MS + 100);
	VU(&jf, "Connect lent");
	VU(&jc, "issue connecter lent bt_issue_ok");
}

static void essai_agent(void)
{
	sd_bus *intrus = NULL;
	sd_bus_error err = SD_BUS_ERROR_NULL;
	int r;

	/* Code accepté. */
	vider_journaux();
	repondre_auto = 1;
	ok(zbt_appairer(z, chemin("tel")) == ZBT_OK, "tel part");
	pomper(80);
	VU(&jc, "demande confirmer tel 012345");
	VU(&jf, "agent accepte");
	VU(&jc, "issue appairer tel bt_issue_ok");
	VU(&jc, "issue connecter tel bt_issue_ok");

	/* Code refusé. */
	ok(zbt_oublier(z, chemin("tel")) == ZBT_OK, "oubli du tel");
	pomper(40);
	{
		struct faux *f = f_creer("tel2", "Telephone 2");

		f->pair_code = true;
		f_annoncer(f);
	}
	pomper(30);
	vider_journaux();
	repondre_auto = 2;
	ok(zbt_appairer(z, chemin("tel2")) == ZBT_OK, "tel2 part");
	pomper(80);
	VU(&jc, "demande confirmer tel2 012345");
	VU(&jf, "agent refuse org.bluez.Error.Rejected");
	VU(&jc, "issue appairer tel2 bt_issue_auth_refusee "
	   "org.bluez.Error.AuthenticationRejected");
	repondre_auto = 0;

	/* Un autre programme du bus n'a pas le droit d'appeler notre agent. */
	vider_journaux();
	r = sd_bus_open_user(&intrus);
	ok(r >= 0, "troisieme connexion");
	if (r >= 0) {
		sd_bus_message *q = NULL;

		sd_bus_message_new_method_call(intrus, &q, f_agent_qui,
			f_agent_chemin, "org.bluez.Agent1",
			"RequestConfirmation");
		sd_bus_message_append(q, "ou", chemin("tel2"), 999999u);
		sd_bus_send(intrus, q, NULL);
		sd_bus_message_unref(q);
		sd_bus_flush(intrus);
		pomper(60);
		ok(compter(&jc, "demande") == 0,
		   "l'intrus n'obtient aucune demande a l'ecran");
		sd_bus_unref(intrus);
	}
	sd_bus_error_free(&err);
}

static void essai_oubli(void)
{
	const struct zbt_appareil *t[80];
	size_t n, i;
	bool present = false;

	/* Un appareil jamais appairé s'oublie aussi. */
	vider_journaux();
	ok(app("d05") && !app("d05")->appaire, "d05 non appaire");
	ok(zbt_oublier(z, chemin("d05")) == ZBT_OK, "oubli part");
	pomper(40);
	VU(&jf, "RemoveDevice d05");
	VU(&jc, "issue oublier d05 bt_issue_ok");
	VU(&jc, "retrait d05");
	ok(app("d05") == NULL, "d05 parti");

	/* Refus de bluetoothd : l'issue le dit, l'appareil reste. */
	vider_journaux();
	f_oubli_erreur = "org.bluez.Error.NotReady";
	ok(zbt_oublier(z, chemin("d06")) == ZBT_OK, "oubli refuse part");
	pomper(40);
	VU(&jc, "issue oublier d06 bt_issue_pas_pret org.bluez.Error.NotReady");
	PAS_VU(&jc, "retrait d06");
	f_oubli_erreur = NULL;
	n = zbt_liste(z, t, 80, 0);
	for (i = 0; i < n && i < 80; i++)
		if (!strcmp(court(t[i]->chemin), "d06"))
			present = true;
	ok(present, "d06 toujours dans la liste");
	ok(zbt_oublier(z, chemin("absent")) == ZBT_E_INCONNU, "oubli inconnu");

	/* L'appareil appairé s'oublie : sa clé part avec lui chez bluetoothd. */
	vider_journaux();
	ok(zbt_oublier(z, chemin("muet")) == ZBT_OK, "oubli d'un appaire");
	pomper(40);
	VU(&jc, "issue oublier muet bt_issue_ok");
	ok(app("muet") == NULL, "muet parti");
}

static void essai_batterie(void)
{
	const struct zbt_appareil *a;

	sd_bus_emit_signal(bf, chemin("casque"), I_PROPS, "PropertiesChanged",
			   "sa{sv}as", "org.bluez.Battery1", 1, "Percentage",
			   "y", 55, 0);
	pomper(30);
	a = app("casque");
	ok(a && a->batterie == 55, "batterie mise a jour");
	sd_bus_emit_signal(bf, "/", "org.freedesktop.DBus.ObjectManager",
			   "InterfacesRemoved", "oas", chemin("casque"), 1,
			   "org.bluez.Battery1");
	pomper(30);
	a = app("casque");
	ok(a && a->batterie == -1, "batterie retiree");
}

static void essai_fabricant(void)
{
	struct zbt_appareil a;
	char nom[128];
	bool sur = false, base;

	memset(&a, 0, sizeof(a));
	snprintf(a.adresse, sizeof(a.adresse), "00:00:00:12:34:56");
	base = zbt_fabricant(&a, nom, sizeof(nom), &sur);
	if (!base) {
		printf("  (pas de base hwdb sur ce poste : fabricant non "
		       "eprouve)\n");
		return;
	}
	ok(sur && strcasestr(nom, "xerox") != NULL,
	   "registre de l'IEEE : 00:00:00 = Xerox (%s)", nom);

	/* Adresse aléatoire : seul le numéro de fabricant compte. */
	memset(&a, 0, sizeof(a));
	snprintf(a.adresse, sizeof(a.adresse), "00:00:00:12:34:56");
	a.adresse_aleatoire = true;
	ok(!zbt_fabricant(&a, nom, sizeof(nom), &sur),
	   "adresse aleatoire sans donnee : rien");
	a.a_fabricant = true;
	a.fabricant = 0x004c;
	ok(zbt_fabricant(&a, nom, sizeof(nom), &sur) && !sur &&
	   strcasestr(nom, "apple") != NULL, "numero 0x004c = Apple (%s)", nom);

	/* Adresse administrée localement : pas dans le registre. */
	memset(&a, 0, sizeof(a));
	snprintf(a.adresse, sizeof(a.adresse), "02:00:00:12:34:56");
	ok(!zbt_fabricant(&a, nom, sizeof(nom), &sur),
	   "adresse locale : rien");
}

static void essai_service(void)
{
	struct zbt_etat e;

	/* bluetoothd quitte le bus. */
	vider_journaux();
	sd_bus_release_name(bf, "org.bluez");
	pomper(60);
	zbt_etat(z, &e);
	ok(!e.service && !e.adaptateur && !e.allume && e.connus == 0,
	   "service perdu : tout est vide");
	ok(compter(&jc, "retrait ") > 30, "les appareils sont retires");
	ok(zbt_alimenter(z, true) == ZBT_E_SERVICE, "rien ne part sans service");

	/* Il revient : tout est relu, l'agent est réinscrit. */
	vider_journaux();
	sd_bus_request_name(bf, "org.bluez", 0);
	pomper(80);
	zbt_etat(z, &e);
	ok(e.service && e.adaptateur && e.connus > 30, "service revenu (%u)",
	   e.connus);
	VU(&jf, "RegisterAgent KeyboardDisplay");
}

/* ------------------------------------------------------------------ */
/* Lecture seule sur le vrai bus                                       */
/* ------------------------------------------------------------------ */

static void v_etat(void *u)
{
	struct zbt_etat e;

	zbt_etat(*(struct zbt **)u, &e);
	printf("etat : service=%d adaptateur=%d allume=%d recherche=%d "
	       "visible=%d connus=%u connectes=%u\n", e.service, e.adaptateur,
	       e.allume, e.recherche, e.visible, e.connus, e.connectes);
}

static void v_appareil(void *u, const struct zbt_appareil *a,
		       enum zbt_evenement ev)
{
	static const char *n[] = { "ajout", "change", "retrait" };
	char fab[96] = "", masque[18];
	bool sur = false;

	(void)u;
	zbt_fabricant(a, fab, sizeof(fab), &sur);
	zbt_masquer(a->adresse, masque, sizeof(masque));
	printf("%-7s %s %s nom=%s type=%s services=0x%x appaire=%d "
	       "connecte=%d rssi=%s fabricant=\"%s\"%s\n", n[ev], masque,
	       a->adresse_aleatoire ? "aleatoire" : "publique",
	       a->a_nom ? "oui" : "non", zbt_type_cle(a->type), a->services,
	       a->appaire, a->connecte, a->a_rssi ? "oui" : "non", fab,
	       fab[0] ? (sur ? " (adresse)" : " (annonce)") : "");
}

static int voir(int secondes)
{
	static const struct zbt_rappels r = {
		.etat = v_etat,
		.appareil = v_appareil,
	};
	struct zbt *v;
	time_t fin = time(NULL) + secondes;

	v = zbt_ouvrir(&r, &v, 0);
	if (!v) {
		perror("zbt_ouvrir");
		return 1;
	}
	while (time(NULL) < fin) {
		struct pollfd p = { .fd = zbt_fd(v),
				    .events = (short)zbt_evenements(v) };

		if (zbt_traiter(v) < 0)
			break;
		poll(&p, 1, 500);
	}
	printf("sans nom masques : %zu ; retenus : %zu\n", zbt_sans_nom(v),
	       zbt_liste(v, NULL, 0, 0));
	zbt_fermer(v);
	return 0;
}

/* Revue du shell 5 (2026-12-14), R5 : zbt_fermer depuis un rappel. */
static struct zbt *z_ferme;
static int fermetures;
static void ferme_dans_rappel(void *u, enum zbt_op op, const char *chemin,
			      enum zbt_issue i, const char *erreur)
{
	(void)u; (void)op; (void)chemin; (void)i; (void)erreur;
	fermetures++;
	zbt_fermer(z_ferme);
}

static bool utf8_entier(const char *s)
{
	const unsigned char *p = (const unsigned char *)s;

	while (*p) {
		int n = *p < 0x80 ? 0 : (*p & 0xE0) == 0xC0 ? 1 : (*p & 0xF0) == 0xE0 ? 2
			: (*p & 0xF8) == 0xF0 ? 3 : -1;

		if (n < 0)
			return false;
		p++;
		while (n--) {
			if ((*p & 0xC0) != 0x80)
				return false;
			p++;
		}
	}
	return true;
}

static void essai_revue_s05(void)
{
	struct faux *f;
	const struct zbt_appareil *a;
	char nom[120];

	/* R1 : 94 octets ASCII puis « é » : rien de coupé au milieu d'un caractère */
	memset(nom, 'a', 94);
	snprintf(nom + 94, sizeof(nom) - 94, "\xc3\xa9" "fin");
	f = f_creer("long", nom);
	/* R2 : contrôle, retour à la ligne, U+202E (txt.exe lu exe.txt), U+2066 */
	f_annoncer(f);
	f = f_creer("piege", "fac\x01ture\n\xe2\x80\xaetxt.exe\xe2\x81\xa6x");
	f_annoncer(f);
	pomper(30);
	a = app("long");
	ok(a && utf8_entier(a->alias) && utf8_entier(a->nom),
	   "R1 nom long : alias et nom en UTF-8 entier");
	ok(a && strlen(a->alias) == 94 && a->alias[93] == 'a',
	   "R1 coupé avant le « é » (94 octets gardés)");
	a = app("piege");
	ok(a && !strcmp(a->alias, "fac ture txt.exex") && !strcmp(a->nom, a->alias),
	   "R2 contrôles en espace, marques de direction retirées (%s)",
	   a ? a->alias : "-");

	/* R3 : une demande de l'agent sans réponse est refusée à l'échéance */
	f = f_creer("muette", "Muette");
	f->pair_code = true;
	f_annoncer(f);
	pomper(30);
	vider_journaux();
	repondre_auto = 0;
	ok(zbt_appairer(z, chemin("muette")) == ZBT_OK, "R3 muette part");
	pomper(80);
	VU(&jc, "demande confirmer muette 012345");
	ok(zbt_delai_ms(z) >= 0 && zbt_delai_ms(z) <= ZBT_DELAI_AGENT_MS,
	   "R3 une échéance est armée pour la demande (%d ms)", zbt_delai_ms(z));
	pomper(ZBT_DELAI_AGENT_MS + 200);
	VU(&jc, "demande fin - ");	/* code vide : la ligne finit par une espace */
	VU(&jf, "agent refuse org.bluez.Error.Rejected");
	VU(&jc, "issue appairer muette bt_issue_auth_refusee "
	   "org.bluez.Error.AuthenticationRejected");

	/* R5 : zbt_fermer depuis un rappel, sans mémoire libérée relue (ASan) */
	{
		sd_bus *b2 = NULL;
		static const struct zbt_rappels r2 = { .issue = ferme_dans_rappel };
		int r = 0;

		sd_bus_open_user(&b2);
		z_ferme = zbt_ouvrir_sur(b2, &r2, NULL, 0);
		ok(z_ferme != NULL, "R5 seconde ouverture");
		for (int k = 0; k < 40 && z_ferme; k++) {
			pomper(10);
			r = zbt_traiter(z_ferme);
			if (r == -ECANCELED)
				break;
			if (k == 5)
				zbt_alimenter(z_ferme, true);
		}
		ok(r == -ECANCELED && fermetures == 1,
		   "R5 fermé depuis le rappel : zbt_traiter rend -ECANCELED, un seul rappel");
		sd_bus_unref(b2);
	}
}

/* Le profil des appels seul (lot 6, HFP) : HFP d'abord, HSP sinon, rien
 * sans l'un ou l'autre, erreurs de bluetoothd rendues. */
static void essai_appels(void)
{
	struct faux *hf = f_creer("hfp", "Casque HFP");
	struct faux *hs = f_creer("hsp", "Casque HSP");
	struct faux *mu = f_creer("musique", "Enceinte");
	struct faux *gw = f_creer("autretel", "Autre telephone");
	struct faux *na = f_creer("sansag", "Casque sans passerelle");
	const struct zbt_appareil *a;

	hf->uuid[0] = "0000110b-0000-1000-8000-00805f9b34fb";
	hf->uuid[1] = "0000111e-0000-1000-8000-00805f9b34fb";
	hf->uuid[2] = "00001108-0000-1000-8000-00805f9b34fb";
	hs->uuid[0] = "00001108-0000-1000-8000-00805f9b34fb";
	mu->uuid[0] = "0000110b-0000-1000-8000-00805f9b34fb";
	gw->uuid[0] = "0000111f-0000-1000-8000-00805f9b34fb";
	na->uuid[0] = "0000111e-0000-1000-8000-00805f9b34fb";
	na->profil_erreur = "org.bluez.Error.NotAvailable";
	f_annoncer(hf);
	f_annoncer(hs);
	f_annoncer(mu);
	f_annoncer(gw);
	f_annoncer(na);
	pomper(30);

	a = app("hfp");
	ok(a && (a->services & ZBT_S_HFP) && (a->services & ZBT_S_HSP) &&
	   (a->services & ZBT_S_MAINS_LIBRES), "casque HFP : bits HFP, HSP");
	a = app("autretel");
	ok(a && (a->services & ZBT_S_MAINS_LIBRES) &&
	   !(a->services & (ZBT_S_HFP | ZBT_S_HSP)),
	   "passerelle : mains libres, ni HFP ni HSP cote casque");

	vider_journaux();
	ok(zbt_connecter_appels(z, chemin("hfp")) == ZBT_OK, "appels hfp part");
	ok(zbt_connecter_appels(z, chemin("hsp")) == ZBT_OK, "appels hsp part");
	ok(zbt_connecter_appels(z, chemin("musique")) == ZBT_E_PROFIL,
	   "enceinte sans mains libres : refus immediat");
	ok(zbt_connecter_appels(z, chemin("autretel")) == ZBT_E_PROFIL,
	   "autre telephone : refus immediat");
	ok(zbt_connecter_appels(z, chemin("absent")) == ZBT_E_INCONNU,
	   "inconnu : refus");
	ok(zbt_connecter_appels(z, chemin("sansag")) == ZBT_OK,
	   "sans passerelle : la demande part");
	pomper(40);
	VU(&jf, "ConnectProfile hfp 111e");
	PAS_VU(&jf, "ConnectProfile hfp 1108");
	VU(&jf, "ConnectProfile hsp 1108");
	PAS_VU(&jf, "ConnectProfile musique");
	PAS_VU(&jf, "ConnectProfile autretel");
	VU(&jc, "issue appels hfp bt_issue_ok");
	VU(&jc, "issue appels hsp bt_issue_ok");
	VU(&jc, "issue appels sansag bt_issue_profil "
	   "org.bluez.Error.NotAvailable");
	ok(compter(&jf, "Connect ") == 0, "jamais Connect a la place");

	vider_journaux();
	ok(zbt_deconnecter_appels(z, chemin("hfp")) == ZBT_OK, "fin hfp part");
	pomper(40);
	VU(&jf, "DisconnectProfile hfp 111e");
	VU(&jc, "issue appels_fin hfp bt_issue_ok");
	PAS_VU(&jf, "Disconnect hfp");
}

/*
 * --faire OP [ARG] [--accepter] : UNE opération de zbt contre le vrai
 * bluetoothd (séance du lot 7, docs/versions/06-s16-seance-bt.md). L'appareil
 * est désigné par un morceau de son alias, jamais par son adresse ; les
 * adresses imprimées restent masquées. Opérations : alimenter 0|1,
 * rechercher SECONDES, appairer, connecter, deconnecter, appels,
 * appels_fin, oublier NOM. L'agent n'est enregistré que pour appairer ;
 * il refuse toute demande sauf avec --accepter (confirmer un code affiché
 * des deux côtés, autoriser), et refuse toujours une saisie de code.
 * Sortie : les lignes de --voir, puis « issue OP ALIAS CLE [ERREUR] » ;
 * code 0 si l'issue attendue est bt_issue_ok.
 */
static struct {
	struct zbt *z;
	enum zbt_op attendue;
	bool fini, accepter;
	enum zbt_issue issue;
} fx;

static void fx_issue(void *u, enum zbt_op op, const char *chemin,
		     enum zbt_issue i, const char *err)
{
	const struct zbt_appareil *a = chemin ? zbt_trouver(fx.z, chemin) : NULL;

	(void)u;
	printf("issue %s %s %s%s%s\n", nom_op[op], a ? a->alias : "-",
	       zbt_issue_cle(i), err ? " " : "", err ? err : "");
	/* appairer va jusqu'à la connexion ; un échec arrête tout */
	if (op == fx.attendue || i != ZBT_OK ||
	    (fx.attendue == ZBT_OP_APPAIRER && op == ZBT_OP_CONNECTER)) {
		if (op == fx.attendue && fx.attendue == ZBT_OP_APPAIRER && i == ZBT_OK)
			return;	/* la suite (confiance, connexion) vient */
		if (op == ZBT_OP_CONFIANCE && i != ZBT_OK)
			return;	/* dite, mais la connexion part quand même */
		fx.fini = true;
		fx.issue = i;
	}
}

static void fx_demande(void *u, const struct zbt_demande *d)
{
	static const char *n[] = { "confirmer", "saisir_code", "saisir_pin",
				   "afficher", "autoriser", "service", "fin" };
	bool oui = fx.accepter && (d->type == ZBT_D_CONFIRMER ||
				   d->type == ZBT_D_AUTORISER ||
				   d->type == ZBT_D_SERVICE);

	(void)u;
	printf("demande %s %s code=%s -> %s\n", n[d->type],
	       d->appareil ? d->appareil->alias : "-", d->code[0] ? d->code : "-",
	       d->type == ZBT_D_AFFICHER || d->type == ZBT_D_FIN ? "rien" :
	       oui ? "accepte" : "refuse");
	if (d->type != ZBT_D_AFFICHER && d->type != ZBT_D_FIN)
		zbt_repondre(fx.z, oui, NULL);
}

static void fx_pomper(int ms)
{
	struct timespec t0, t;

	clock_gettime(CLOCK_MONOTONIC, &t0);
	for (;;) {
		struct pollfd p = { .fd = zbt_fd(fx.z),
				    .events = (short)zbt_evenements(fx.z) };
		long ecoule;

		if (zbt_traiter(fx.z) < 0 || fx.fini)
			return;
		clock_gettime(CLOCK_MONOTONIC, &t);
		ecoule = (t.tv_sec - t0.tv_sec) * 1000 +
			 (t.tv_nsec - t0.tv_nsec) / 1000000;
		if (ecoule >= ms)
			return;
		poll(&p, 1, ms - ecoule < 200 ? (int)(ms - ecoule) : 200);
	}
}

static int faire(int argc, char **argv)
{
	static const struct { const char *nom; enum zbt_op op; } ops[] = {
		{ "alimenter", ZBT_OP_ALIMENTER }, { "rechercher", ZBT_OP_RECHERCHER },
		{ "appairer", ZBT_OP_APPAIRER }, { "connecter", ZBT_OP_CONNECTER },
		{ "deconnecter", ZBT_OP_DECONNECTER }, { "appels", ZBT_OP_APPELS },
		{ "appels_fin", ZBT_OP_APPELS_FIN }, { "oublier", ZBT_OP_OUBLIER },
	};
	static const struct zbt_rappels r = {
		.etat = v_etat, .appareil = v_appareil,
		.issue = fx_issue, .demande = fx_demande,
	};
	const struct zbt_appareil *t[256], *cible = NULL;
	const char *op = argc > 2 ? argv[2] : "", *arg = argc > 3 ? argv[3] : NULL;
	enum zbt_issue i = ZBT_E_AUTRE;
	size_t n, k, trouves = 0;
	int j, sec = 0;

	for (j = 4; j < argc; j++)
		fx.accepter |= !strcmp(argv[j], "--accepter");
	for (k = 0; k < sizeof(ops) / sizeof(ops[0]); k++)
		if (!strcmp(op, ops[k].nom))
			break;
	if (k == sizeof(ops) / sizeof(ops[0]) || !arg || !*arg) {
		fprintf(stderr, "usage : bt-test --faire alimenter 0|1 | rechercher SECONDES"
			" | appairer|connecter|deconnecter|appels|appels_fin|oublier NOM"
			" [--accepter]\n");
		return 2;
	}
	fx.attendue = ops[k].op;
	if (fx.attendue == ZBT_OP_RECHERCHER) {
		sec = atoi(arg);
		if (sec < 1 || sec > 120) {
			fprintf(stderr, "rechercher : 1 a 120 secondes\n");
			return 2;
		}
	}
	fx.z = zbt_ouvrir(&r, &fx.z, fx.attendue == ZBT_OP_APPAIRER ? ZBT_AGENT : 0);
	if (!fx.z) {
		perror("zbt_ouvrir");
		return 1;
	}
	/* état et appareils connus de bluetoothd : jusqu'à l'adaptateur, 2 s au plus */
	for (j = 0; j < 20; j++) {
		struct zbt_etat e;

		fx_pomper(100);
		zbt_etat(fx.z, &e);
		if (e.service && e.adaptateur) {
			fx_pomper(100);	/* la liste des appareils, du même envoi */
			break;
		}
	}
	if (fx.attendue != ZBT_OP_ALIMENTER && fx.attendue != ZBT_OP_RECHERCHER) {
		n = zbt_liste(fx.z, t, sizeof(t) / sizeof(t[0]), 0);
		for (k = 0; k < n; k++)
			if (strcasestr(t[k]->alias, arg)) {
				cible = t[k];
				trouves++;
			}
		if (trouves != 1) {
			printf("issue %s %s %s\n", op, arg, trouves ?
			       "plusieurs appareils de ce nom : preciser" :
			       "aucun appareil de ce nom (rechercher d'abord ?)");
			zbt_fermer(fx.z);
			return 1;
		}
		printf("cible : %s\n", cible->alias);
	}
	switch (fx.attendue) {
	case ZBT_OP_ALIMENTER: i = zbt_alimenter(fx.z, atoi(arg) != 0); break;
	case ZBT_OP_RECHERCHER: i = zbt_rechercher(fx.z, true); break;
	case ZBT_OP_APPAIRER: i = zbt_appairer(fx.z, cible->chemin); break;
	case ZBT_OP_CONNECTER: i = zbt_connecter(fx.z, cible->chemin); break;
	case ZBT_OP_DECONNECTER: i = zbt_deconnecter(fx.z, cible->chemin); break;
	case ZBT_OP_APPELS: i = zbt_connecter_appels(fx.z, cible->chemin); break;
	case ZBT_OP_APPELS_FIN: i = zbt_deconnecter_appels(fx.z, cible->chemin); break;
	case ZBT_OP_OUBLIER: i = zbt_oublier(fx.z, cible->chemin); break;
	default: break;
	}
	if (i != ZBT_OK) {	/* refusé avant d'envoyer quoi que ce soit */
		printf("issue %s %s %s (rien d'envoye)\n", op, cible ? cible->alias : "-",
		       zbt_issue_cle(i));
		zbt_fermer(fx.z);
		return 1;
	}
	if (fx.attendue == ZBT_OP_RECHERCHER) {
		/* l'issue « ok » du départ ne doit pas arrêter l'écoute ;
		 * un échec, si */
		fx.attendue = ZBT_OP_AGENT;
		fx_pomper(sec * 1000);
		if (fx.fini) {
			zbt_fermer(fx.z);
			return 1;
		}
		fx.fini = false;
		zbt_rechercher(fx.z, false);
		fx_pomper(2000);
		printf("sans nom masques : %zu ; retenus : %zu\n", zbt_sans_nom(fx.z),
		       zbt_liste(fx.z, NULL, 0, 0));
		zbt_fermer(fx.z);
		return 0;
	}
	fx_pomper(90000);	/* appairer : le temps de confirmer en face */
	if (!fx.fini)
		printf("issue %s %s pas de reponse en 90 s\n", op, cible ? cible->alias : "-");
	zbt_fermer(fx.z);
	return fx.fini && fx.issue == ZBT_OK ? 0 : 1;
}

int main(int argc, char **argv)
{
	if (argc > 1 && !strcmp(argv[1], "--voir"))
		return voir(argc > 2 ? atoi(argv[2]) : 5);
	if (argc > 1 && !strcmp(argv[1], "--faire"))
		return faire(argc, argv);
	if (argc > 2 && !strcmp(argv[1], "--faux")) {
		/* le faux bluetoothd seul, N secondes, sur le bus de session :
		 * pour éprouver --faire (scripts/test-applis-bt.sh) */
		time_t fin = time(NULL) + atoi(argv[2]);

		if (sd_bus_open_user(&bf) < 0 ||
		    sd_bus_request_name(bf, "org.bluez", 0) < 0) {
			fprintf(stderr, "--faux : pas de bus prive\n");
			return 2;
		}
		sd_bus_add_object(bf, NULL, "/", f_objets, NULL);
		sd_bus_add_fallback(bf, NULL, "/org/bluez", f_methode, NULL);
		monter_faux();
		printf("faux pret\n");
		fflush(stdout);
		while (time(NULL) < fin) {
			if (sd_bus_process(bf, NULL) > 0)
				continue;
			sd_bus_wait(bf, 200000);
		}
		return 0;
	}

	essai_tables();

	if (sd_bus_open_user(&bf) < 0 || sd_bus_open_user(&bc) < 0) {
		fprintf(stderr, "pas de bus prive (dbus-run-session)\n");
		return 2;
	}
	if (sd_bus_request_name(bf, "org.bluez", 0) < 0) {
		fprintf(stderr, "le nom org.bluez est pris : pas un bus prive\n");
		return 2;
	}
	sd_bus_add_object(bf, NULL, "/", f_objets, NULL);
	sd_bus_add_fallback(bf, NULL, "/org/bluez", f_methode, NULL);
	monter_faux();

	z = zbt_ouvrir_sur(bc, &rappels, NULL, ZBT_AGENT_DEFAUT);
	if (!z) {
		perror("zbt_ouvrir_sur");
		return 2;
	}
	essai_ouverture();
	essai_adaptateur();
	essai_recherche();
	essai_appairage();
	essai_delai_services();
	essai_agent();
	essai_oubli();
	essai_batterie();
	essai_fabricant();
	essai_service();
	essai_appels();
	essai_revue_s05();

	zbt_fermer(z);
	for (int i = 0; i < 20 && rang_de(&jf, "UnregisterAgent") < 0; i++) {
		struct pollfd p = { .fd = sd_bus_get_fd(bf), .events = POLLIN };

		while (sd_bus_process(bf, NULL) > 0)
			;
		poll(&p, 1, 20);
	}
	VU(&jf, "UnregisterAgent");
	sd_bus_unref(bc);
	sd_bus_unref(bf);

	printf("test-applis-bt : %d OK, %d echec(s)\n", bons, mauvais);
	return mauvais ? 1 : 0;
}

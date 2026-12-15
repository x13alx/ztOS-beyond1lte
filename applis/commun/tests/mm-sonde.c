/*
 * mm-sonde : ce que PipeWire attend d'un service « ModemManager » pour que
 * le bouton d'un casque Bluetooth décroche et raccroche (ztOS 0.6, shell 16,
 * vague 2, lot 3 ; docs/versions/06-s16-bouton-casque.md).
 *
 * PipeWire 1.6.12, côté téléphone (passerelle HFP), ne connaît les appels
 * que par ModemManager (spa/plugins/bluez5/modemmanager.c, lu en entier) :
 * ATA du casque -> Call.Accept, AT+CHUP -> Call.Hangup, l'état des appels
 * (+CIEV call / callsetup) <- Voice.CallAdded, Voice.CallDeleted,
 * Call.StateChanged. Cet outil fait les mêmes appels, avec les mêmes
 * signatures et le même choix d'appel, pour éprouver un service (celui de
 * zmodemd, shell 15) sans casque ni PipeWire. Notre code ; aucune ligne de
 * PipeWire reprise.
 *
 *   mm-sonde [--session] verifier      objets, interfaces, types des propriétés
 *   mm-sonde [--session] etat          les appels et les indicateurs du casque
 *   mm-sonde [--session] suivre N      les signaux, N secondes, comme PipeWire
 *   mm-sonde [--session] decrocher     Accept sur le premier appel qui sonne
 *   mm-sonde [--session] raccrocher    Hangup : l'appel en cours, sinon celui
 *                                      qui compose, sonne en face ou sonne ici
 *   mm-sonde --faux N [--appel]        un faux service (bus de session), N s ;
 *                                      --appel : un appel entrant au départ
 *
 * Bus système par défaut (celui de PipeWire et de bluetoothd). Les numéros
 * sont toujours masqués à l'affichage (règle 3). Code 0 : tout conforme ou
 * l'action a abouti.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <poll.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include <systemd/sd-bus.h>

#define MM_NOM        "org.freedesktop.ModemManager1"
#define MM_RACINE     "/org/freedesktop/ModemManager1"
#define I_MODEM       "org.freedesktop.ModemManager1.Modem"
#define I_3GPP        "org.freedesktop.ModemManager1.Modem.Modem3gpp"
#define I_VOIX        "org.freedesktop.ModemManager1.Modem.Voice"
#define I_APPEL       "org.freedesktop.ModemManager1.Call"
#define I_OM          "org.freedesktop.DBus.ObjectManager"
#define I_PROPS       "org.freedesktop.DBus.Properties"

/* MMCallState, MMCallDirection (ModemManager-enums.h) */
enum { ETAT_INCONNU, ETAT_COMPOSE, ETAT_SONNE_EN_FACE, ETAT_SONNE_ICI,
       ETAT_EN_COURS, ETAT_ATTENTE, ETAT_EN_ATTENTE2, ETAT_FINI };
#define DIR_ENTRANT 1
#define DIR_SORTANT 2
#define MM_ETAT_ENREGISTRE 8  /* MM_MODEM_STATE_REGISTERED */

static const char *nom_etat(int e)
{
	static const char *n[] = { "inconnu", "compose", "sonne_en_face",
				   "sonne_ici", "en_cours", "attente", "en_attente",
				   "fini" };
	return e >= 0 && e <= ETAT_FINI ? n[e] : "?";
}

static int ok_n, ko_n, av_n;
static void ok(bool c, const char *fmt, const char *texte)
{
	if (c) {
		ok_n++;
		printf("OK  ");
	} else {
		ko_n++;
		printf("KO  ");
	}
	printf(fmt, texte);
	printf("\n");
}

/* un numéro, chiffres masqués : « +33… » -> « +XX… » */
static void masquer(const char *n, char *out, size_t max)
{
	size_t i;

	for (i = 0; n && n[i] && i + 1 < max; i++)
		out[i] = (n[i] >= '0' && n[i] <= '9') ? 'X' : n[i];
	out[i] = 0;
}

/* ------------------------------------------------------------------ */
/* Lecture des a{sv} : le type de chaque propriété qui compte à PipeWire. */

struct attendu { const char *iface, *prop, *types; bool requis; };

/* types admis : PipeWire lit ces valeurs par dbus_message_iter_get_basic
 * dans un enum (4 octets : i ou u), une chaîne, un tableau, une structure */
static const struct attendu attendus[] = {
	{ I_MODEM, "State", "iu", true },
	{ I_MODEM, "SignalQuality", "(ub)", false },
	{ I_MODEM, "OwnNumbers", "as", false },
	{ I_3GPP, "RegistrationState", "ui", false },
	{ I_3GPP, "OperatorName", "s", false },
	{ I_VOIX, "Calls", "ao", true },
};

static bool type_admis(const char *types, const char *t)
{
	if (types[0] == '(' || types[0] == 'a')
		return !strcmp(types, t);
	return strlen(t) == 1 && strchr(types, t[0]);
}

struct trouve {
	char modem[256];
	bool voix, g3pp;
	bool vus[sizeof(attendus) / sizeof(attendus[0])];
	bool imei;
	int etat;
};

static int lire_props(sd_bus_message *m, const char *iface, struct trouve *t,
		      bool verifier)
{
	int r;

	r = sd_bus_message_enter_container(m, 'a', "{sv}");
	if (r < 0)
		return r;
	while ((r = sd_bus_message_enter_container(m, 'e', "sv")) > 0) {
		const char *cle, *sig = NULL;
		size_t k;

		sd_bus_message_read(m, "s", &cle);
		sd_bus_message_peek_type(m, NULL, &sig);
		for (k = 0; k < sizeof(attendus) / sizeof(attendus[0]); k++) {
			char ligne[160];

			if (strcmp(attendus[k].iface, iface) || strcmp(attendus[k].prop, cle))
				continue;
			t->vus[k] = true;
			if (verifier) {
				snprintf(ligne, sizeof(ligne), "%s.%s de type %s (admis : %s)",
					 strrchr(iface, '.') + 1, cle, sig ? sig : "?",
					 attendus[k].types);
				ok(sig && type_admis(attendus[k].types, sig), "%s", ligne);
			}
		}
		if (!strcmp(iface, I_MODEM) && !strcmp(cle, "EquipmentIdentifier"))
			t->imei = true;
		if (!strcmp(iface, I_MODEM) && !strcmp(cle, "State") && sig &&
		    (!strcmp(sig, "i") || !strcmp(sig, "u"))) {
			sd_bus_message_enter_container(m, 'v', sig);
			sd_bus_message_read_basic(m, sig[0], &t->etat);
			sd_bus_message_exit_container(m);
		} else {
			sd_bus_message_skip(m, "v");
		}
		sd_bus_message_exit_container(m);
	}
	return sd_bus_message_exit_container(m);
}

/* GetManagedObjects, comme mm_get_managed_objects (premier modem trouvé) */
static int objets(sd_bus *b, struct trouve *t, bool verifier)
{
	sd_bus_error e = SD_BUS_ERROR_NULL;
	sd_bus_message *rep = NULL, *m = NULL;
	int r;

	memset(t, 0, sizeof(*t));
	t->etat = -1;
	r = sd_bus_message_new_method_call(b, &m, MM_NOM, MM_RACINE, I_OM,
					   "GetManagedObjects");
	if (r >= 0)
		sd_bus_message_set_auto_start(m, 0);	/* comme PipeWire */
	if (r >= 0)
		r = sd_bus_call(b, m, 2000000, &e, &rep);
	sd_bus_message_unref(m);
	if (r < 0) {
		printf("KO  GetManagedObjects sur %s : %s\n", MM_RACINE,
		       e.name ? e.name : strerror(-r));
		ko_n++;
		sd_bus_error_free(&e);
		return r;
	}
	if (verifier)
		ok(!strcmp(sd_bus_message_get_signature(rep, true), "a{oa{sa{sv}}}"),
		   "%s", "GetManagedObjects : signature a{oa{sa{sv}}}");
	sd_bus_message_enter_container(rep, 'a', "{oa{sa{sv}}}");
	while (sd_bus_message_enter_container(rep, 'e', "oa{sa{sv}}") > 0) {
		const char *chemin;

		sd_bus_message_read(rep, "o", &chemin);
		sd_bus_message_enter_container(rep, 'a', "{sa{sv}}");
		while (sd_bus_message_enter_container(rep, 'e', "sa{sv}") > 0) {
			const char *iface;
			bool sien;

			sd_bus_message_read(rep, "s", &iface);
			if (!strcmp(iface, I_MODEM) && !t->modem[0])
				snprintf(t->modem, sizeof(t->modem), "%s", chemin);
			sien = t->modem[0] && !strcmp(t->modem, chemin);
			if (sien && !strcmp(iface, I_VOIX))
				t->voix = true;
			if (sien && !strcmp(iface, I_3GPP))
				t->g3pp = true;
			if (sien)
				lire_props(rep, iface, t, verifier);
			else
				sd_bus_message_skip(rep, "a{sv}");
			sd_bus_message_exit_container(rep);
		}
		sd_bus_message_exit_container(rep);
		sd_bus_message_exit_container(rep);
	}
	sd_bus_message_unref(rep);
	return 0;
}

/* ------------------------------------------------------------------ */
/* Les appels : Voice.Calls, puis Properties.GetAll(Call) sur chacun. */

struct appel {
	char chemin[256];
	int etat, direction;
	char numero[64];
};

static int lire_appel(sd_bus *b, const char *chemin, struct appel *a, bool verifier)
{
	sd_bus_error e = SD_BUS_ERROR_NULL;
	sd_bus_message *rep = NULL;
	int r;

	memset(a, 0, sizeof(*a));
	snprintf(a->chemin, sizeof(a->chemin), "%s", chemin);
	a->etat = -1;
	r = sd_bus_call_method(b, MM_NOM, chemin, I_PROPS, "GetAll", &e, &rep, "s", I_APPEL);
	if (r < 0) {
		printf("KO  GetAll(Call) sur %s : %s\n", chemin, e.name ? e.name : strerror(-r));
		ko_n++;
		sd_bus_error_free(&e);
		return r;
	}
	sd_bus_message_enter_container(rep, 'a', "{sv}");
	while (sd_bus_message_enter_container(rep, 'e', "sv") > 0) {
		const char *cle, *sig = NULL;

		sd_bus_message_read(rep, "s", &cle);
		sd_bus_message_peek_type(rep, NULL, &sig);
		if ((!strcmp(cle, "State") || !strcmp(cle, "Direction")) && sig &&
		    (!strcmp(sig, "i") || !strcmp(sig, "u"))) {
			int v = 0;

			sd_bus_message_enter_container(rep, 'v', sig);
			sd_bus_message_read_basic(rep, sig[0], &v);
			sd_bus_message_exit_container(rep);
			if (cle[0] == 'S')
				a->etat = v;
			else
				a->direction = v;
		} else if (!strcmp(cle, "Number") && sig && !strcmp(sig, "s")) {
			const char *n;

			sd_bus_message_read(rep, "v", "s", &n);
			masquer(n, a->numero, sizeof(a->numero));
		} else {
			if (verifier && (!strcmp(cle, "State") || !strcmp(cle, "Direction") ||
					 !strcmp(cle, "Number")))
				ok(false, "Call.%s de type attendu (i, u ou s)", cle);
			sd_bus_message_skip(rep, "v");
		}
		sd_bus_message_exit_container(rep);
	}
	sd_bus_message_unref(rep);
	return 0;
}

static int appels(sd_bus *b, const char *modem, struct appel *t, int max, bool verifier)
{
	sd_bus_error e = SD_BUS_ERROR_NULL;
	sd_bus_message *rep = NULL;
	const char *c;
	int n = 0, r;

	r = sd_bus_get_property(b, MM_NOM, modem, I_VOIX, "Calls", &e, &rep, "ao");
	if (r < 0) {
		printf("KO  Voice.Calls : %s\n", e.name ? e.name : strerror(-r));
		ko_n++;
		sd_bus_error_free(&e);
		return -1;
	}
	sd_bus_message_enter_container(rep, 'a', "o");
	while (n < max && sd_bus_message_read(rep, "o", &c) > 0)
		if (lire_appel(b, c, &t[n], verifier) == 0)
			n++;
	sd_bus_message_unref(rep);
	return n;
}

/* les indicateurs que PipeWire en tire (mm_call_state_changed) */
static void indicateurs(const struct appel *t, int n)
{
	int i, actif = 0, setup = 0;

	for (i = 0; i < n; i++) {
		actif |= t[i].etat == ETAT_EN_COURS;
		if (t[i].etat == ETAT_SONNE_ICI && setup < 1)
			setup = 1;
		else if (t[i].etat == ETAT_COMPOSE && setup < 2)
			setup = 2;
		else if (t[i].etat == ETAT_SONNE_EN_FACE && setup < 3)
			setup = 3;
	}
	printf("casque : call=%d callsetup=%d\n", actif, setup);
}

/* le choix de PipeWire : mm_answer_call, mm_hangup_call */
static int choisir(const struct appel *t, int n, bool decrocher)
{
	int i;

	for (i = 0; i < n; i++)
		if (t[i].etat == (decrocher ? ETAT_SONNE_ICI : ETAT_EN_COURS))
			return i;
	if (decrocher)
		return -1;
	for (i = 0; i < n; i++)
		if (t[i].etat == ETAT_COMPOSE || t[i].etat == ETAT_SONNE_EN_FACE ||
		    t[i].etat == ETAT_SONNE_ICI)
			return i;
	return -1;
}

/* ------------------------------------------------------------------ */

static int suivi_signal(sd_bus_message *m, void *u, sd_bus_error *e)
{
	const char *membre = sd_bus_message_get_member(m);
	const char *sig = sd_bus_message_get_signature(m, true);
	sd_bus *b = sd_bus_message_get_bus(m);

	(void)u;
	(void)e;
	if (!strcmp(membre, "CallAdded") || !strcmp(membre, "CallDeleted")) {
		const char *c = NULL;
		struct appel a;

		if (strcmp(sig, "o")) {
			printf("KO  %s de signature %s (attendu : o)\n", membre, sig);
			ko_n++;
			return 0;
		}
		sd_bus_message_read(m, "o", &c);
		printf("signal %s %s\n", membre, c);
		if (membre[4] == 'A' && lire_appel(b, c, &a, true) == 0)
			printf("appel %s direction=%s etat=%s numero=%s\n", a.chemin,
			       a.direction == DIR_ENTRANT ? "entrant" : "sortant",
			       nom_etat(a.etat), a.numero[0] ? a.numero : "-");
	} else if (!strcmp(membre, "StateChanged")) {
		int ancien, nouveau;
		unsigned raison;

		if (strcmp(sig, "iiu")) {
			printf("KO  Call.StateChanged de signature %s (attendu : iiu)\n", sig);
			ko_n++;
			return 0;
		}
		sd_bus_message_read(m, "iiu", &ancien, &nouveau, &raison);
		printf("signal StateChanged %s %s -> %s (raison %u)\n",
		       sd_bus_message_get_path(m), nom_etat(ancien), nom_etat(nouveau), raison);
	}
	fflush(stdout);
	return 0;
}

static int sonde(sd_bus *b, const char *ordre, int secondes)
{
	struct trouve t;
	struct appel ap[16];
	int n, i;

	if (objets(b, &t, !strcmp(ordre, "verifier")) < 0)
		return 1;
	if (!t.modem[0]) {
		printf("KO  aucun objet n'a l'interface %s : PipeWire ne verra pas de modem\n", I_MODEM);
		return 1;
	}
	if (!strcmp(ordre, "verifier")) {
		size_t k;

		printf("modem : %s\n", t.modem);
		ok(t.voix, "%s", "interface Voice sur le même objet que Modem (sans elle, aucun appel)");
		for (k = 0; k < sizeof(attendus) / sizeof(attendus[0]); k++)
			if (attendus[k].requis && !t.vus[k])
				ok(false, "propriété %s présente", attendus[k].prop);
		if (t.etat >= 0)
			printf("    State=%d : %s\n", t.etat, t.etat >= MM_ETAT_ENREGISTRE ?
			       "service pour le casque" : "pas de service annoncé au casque");
		if (t.imei) {
			av_n++;
			printf("AV  EquipmentIdentifier exposé : PipeWire l'écrit à son journal (debug) ; inutile au casque, à ne pas publier\n");
		}
		n = appels(b, t.modem, ap, 16, true);
		printf("appels : %d\n", n < 0 ? 0 : n);
		printf("== %d OK, %d KO, %d AV\n", ok_n, ko_n, av_n);
		return ko_n != 0;
	}
	if (!strcmp(ordre, "etat")) {
		n = appels(b, t.modem, ap, 16, false);
		for (i = 0; i < n; i++)
			printf("appel %s direction=%s etat=%s numero=%s\n", ap[i].chemin,
			       ap[i].direction == DIR_ENTRANT ? "entrant" : "sortant",
			       nom_etat(ap[i].etat), ap[i].numero[0] ? ap[i].numero : "-");
		indicateurs(ap, n < 0 ? 0 : n);
		return n < 0;
	}
	if (!strcmp(ordre, "decrocher") || !strcmp(ordre, "raccrocher")) {
		bool dec = ordre[0] == 'd';
		sd_bus_error e = SD_BUS_ERROR_NULL;
		int r;

		n = appels(b, t.modem, ap, 16, false);
		i = choisir(ap, n < 0 ? 0 : n, dec);
		if (i < 0) {
			/* PipeWire répond alors CME ERROR 3 (opération non permise) */
			printf("%s : aucun appel %s (le casque reçoit +CME ERROR: 3)\n", ordre,
			       dec ? "qui sonne" : "à raccrocher");
			return 1;
		}
		r = sd_bus_call_method(b, MM_NOM, ap[i].chemin, I_APPEL,
				       dec ? "Accept" : "Hangup", &e, NULL, "");
		printf("%s %s : %s\n", dec ? "Accept" : "Hangup", ap[i].chemin,
		       r < 0 ? (e.name ? e.name : strerror(-r)) : "ok");
		sd_bus_error_free(&e);
		return r < 0;
	}
	if (!strcmp(ordre, "suivre")) {
		time_t fin = time(NULL) + secondes;
		char regle[512];

		/* les mêmes abonnements que add_filters() de PipeWire */
		snprintf(regle, sizeof(regle), "type='signal',sender='%s',interface='%s'", MM_NOM, I_VOIX);
		sd_bus_add_match(b, NULL, regle, suivi_signal, NULL);
		snprintf(regle, sizeof(regle), "type='signal',sender='%s',interface='%s',member='StateChanged'", MM_NOM, I_APPEL);
		sd_bus_add_match(b, NULL, regle, suivi_signal, NULL);
		printf("suivi de %s, %d s\n", t.modem, secondes);
		fflush(stdout);
		while (time(NULL) < fin) {
			if (sd_bus_process(b, NULL) > 0)
				continue;
			sd_bus_wait(b, 200000);
		}
		return ko_n != 0;
	}
	fprintf(stderr, "ordre inconnu : %s\n", ordre);
	return 2;
}

/* ------------------------------------------------------------------ */
/* Le faux service : un modem, un appel entrant au plus. */

static struct {
	bool appel;            /* l'appel existe */
	int etat;
} fx;
static sd_bus *fb;
#define F_MODEM MM_RACINE "/Modem/0"
#define F_APPEL MM_RACINE "/Call/1"

static int f_changer(int nouveau)
{
	int ancien = fx.etat;

	fx.etat = nouveau;
	return sd_bus_emit_signal(fb, F_APPEL, I_APPEL, "StateChanged", "iiu",
				  ancien, nouveau, (unsigned)0);
}

static int f_methode(sd_bus_message *m, void *u, sd_bus_error *e)
{
	const char *chemin = sd_bus_message_get_path(m);
	const char *iface = sd_bus_message_get_interface(m);
	const char *membre = sd_bus_message_get_member(m);
	sd_bus_message *r = NULL;

	(void)u;
	(void)e;
	if (!strcmp(chemin, MM_RACINE) && !strcmp(iface, I_OM) &&
	    !strcmp(membre, "GetManagedObjects")) {
		sd_bus_message_new_method_return(m, &r);
		sd_bus_message_open_container(r, 'a', "{oa{sa{sv}}}");
		sd_bus_message_open_container(r, 'e', "oa{sa{sv}}");
		sd_bus_message_append(r, "o", F_MODEM);
		sd_bus_message_open_container(r, 'a', "{sa{sv}}");
		sd_bus_message_append(r, "{sa{sv}}", I_MODEM, 2,
				      "State", "i", 11,
				      "SignalQuality", "(ub)", 80, 1);
		sd_bus_message_append(r, "{sa{sv}}", I_3GPP, 2,
				      "RegistrationState", "u", 1,
				      "OperatorName", "s", "Essai");
		sd_bus_message_open_container(r, 'e', "sa{sv}");
		sd_bus_message_append(r, "s", I_VOIX);
		sd_bus_message_open_container(r, 'a', "{sv}");
		sd_bus_message_open_container(r, 'e', "sv");
		sd_bus_message_append(r, "s", "Calls");
		sd_bus_message_open_container(r, 'v', "ao");
		if (fx.appel)
			sd_bus_message_append(r, "ao", 1, F_APPEL);
		else
			sd_bus_message_append(r, "ao", 0);
		sd_bus_message_close_container(r);
		sd_bus_message_close_container(r);
		sd_bus_message_close_container(r);
		sd_bus_message_close_container(r);
		sd_bus_message_close_container(r);
		sd_bus_message_close_container(r);
		sd_bus_message_close_container(r);
		sd_bus_message_close_container(r);
		sd_bus_send(NULL, r, NULL);
		sd_bus_message_unref(r);
		return 1;
	}
	if (!strcmp(chemin, F_MODEM) && !strcmp(iface, I_PROPS) && !strcmp(membre, "Get")) {
		if (fx.appel)
			return sd_bus_reply_method_return(m, "v", "ao", 1, F_APPEL);
		return sd_bus_reply_method_return(m, "v", "ao", 0);
	}
	if (!strcmp(chemin, F_MODEM) && !strcmp(iface, I_VOIX) && !strcmp(membre, "CreateCall"))
		/* recommandé : pas de numérotation depuis un casque */
		return sd_bus_reply_method_errorf(m, "org.freedesktop.ModemManager1.Error.Core.Unsupported",
						  "pas de numerotation depuis un casque");
	if (fx.appel && !strcmp(chemin, F_APPEL)) {
		if (!strcmp(iface, I_PROPS) && !strcmp(membre, "GetAll"))
			return sd_bus_reply_method_return(m, "a{sv}", 3,
				"State", "i", fx.etat, "Direction", "i", DIR_ENTRANT,
				"Number", "s", "+33600000000");
		if (!strcmp(iface, I_APPEL) && !strcmp(membre, "Accept")) {
			if (fx.etat != ETAT_SONNE_ICI)
				return sd_bus_reply_method_errorf(m, "org.freedesktop.ModemManager1.Error.Core.WrongState", "ne sonne pas");
			f_changer(ETAT_EN_COURS);
			return sd_bus_reply_method_return(m, "");
		}
		if (!strcmp(iface, I_APPEL) && !strcmp(membre, "Hangup")) {
			sd_bus_reply_method_return(m, "");
			f_changer(ETAT_FINI);
			fx.appel = false;
			return sd_bus_emit_signal(fb, F_MODEM, I_VOIX, "CallDeleted", "o", F_APPEL);
		}
	}
	return sd_bus_reply_method_errorf(m, "org.freedesktop.DBus.Error.UnknownMethod", "%s.%s", iface, membre);
}

static int faux(int secondes, bool appel)
{
	time_t fin = time(NULL) + secondes;

	if (sd_bus_open_user(&fb) < 0 || sd_bus_request_name(fb, MM_NOM, 0) < 0) {
		fprintf(stderr, "--faux : pas de bus de session libre\n");
		return 2;
	}
	sd_bus_add_fallback(fb, NULL, MM_RACINE, f_methode, NULL);
	if (appel) {
		fx.appel = true;
		fx.etat = ETAT_SONNE_ICI;
	}
	printf("faux pret\n");
	fflush(stdout);
	while (time(NULL) < fin) {
		if (sd_bus_process(fb, NULL) > 0)
			continue;
		sd_bus_wait(fb, 200000);
	}
	return 0;
}

int main(int argc, char **argv)
{
	sd_bus *b = NULL;
	int i = 1, r;

	if (argc > 2 && !strcmp(argv[1], "--faux"))
		return faux(atoi(argv[2]), argc > 3 && !strcmp(argv[3], "--appel"));
	bool session = argc > 1 && !strcmp(argv[1], "--session");
	if (session)
		i++;
	if (i >= argc) {
		fprintf(stderr, "usage : mm-sonde [--session] verifier|etat|suivre N|decrocher|raccrocher"
			" | --faux N [--appel]\n");
		return 2;
	}
	r = session ? sd_bus_open_user(&b) : sd_bus_open_system(&b);
	if (r < 0) {
		fprintf(stderr, "bus : %s\n", strerror(-r));
		return 1;
	}
	r = sonde(b, argv[i], i + 1 < argc ? atoi(argv[i + 1]) : 5);
	sd_bus_unref(b);
	return r;
}

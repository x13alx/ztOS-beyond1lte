// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * faux-bluez : un bluetoothd pour rire, pour test-parametres-06.sh (shell 5,
 * ztOS 0.6, correctif 0503). Il prend le nom org.bluez sur le bus de la
 * séance (dbus-run-session), répond à GetManagedObjects avec un adaptateur
 * allumé, en recherche, et cinq appareils (deux sans nom), et dit oui à tout
 * le reste. Paramètres le joint par DBUS_SYSTEM_BUS_ADDRESS : la page
 * Bluetooth se dessine alors comme sur le téléphone, par zbt, sans radio.
 *
 * Les adresses sont fabriquées ici, octet par octet : aucune n'est celle d'un
 * vrai appareil (règle 3).
 *
 * FAUX_CAS (revue croisée de zbt par le shell 5, test-revue-zbt.sh) :
 *  - noms : quatre appareils de plus, aux noms hostiles (format printf,
 *    UTF-8 coupé juste à la taille du tampon de zbt, 300 octets, retour à la
 *    ligne et inversion de sens) ;
 *  - meurt : bluetoothd « meurt » (le programme sort) quand Pair arrive ;
 *  - silence : à Pair, une demande de code (RequestConfirmation) à l'agent,
 *    puis une seconde pour un autre appareil ; Pair attend la réponse de la
 *    première, qui peut ne jamais venir. Ce qui arrive est écrit sur stderr.
 *
 * Written for ztOS beyond1lte by x13alx, with Claude (Anthropic), 2026-12-14.
 */
#define _GNU_SOURCE
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <systemd/sd-bus.h>

#define UUID(x) "0000" x "-0000-1000-8000-00805f9b34fb"

struct dev {
	const char *id, *name;
	uint8_t a[6];
	bool random;
	const char *icon;
	uint32_t cls;
	uint16_t appearance;
	int16_t rssi;
	bool paired, connected;
	const char *uuids[3];
	int maker;		/* ManufacturerData's number, -1 : none */
	int battery;		/* -1 : no Battery1 */
};

static const struct dev DEVS[] = {
	{ "enceinte", "JBL Flip 5", { 0x00, 0x1D, 0xDF, 0x0A, 0x0B, 0x0C }, false, "audio-card", 0x240414, 0, -48,
	  true, true, { UUID("110b"), UUID("110e") }, -1, 80 },
	{ "ecouteurs", "Galaxy Buds", { 0x64, 0x03, 0x7F, 0x0A, 0x0B, 0x0D }, false, "audio-headset", 0x240404, 0, -70,
	  true, false, { UUID("111e"), UUID("110b") }, -1, -1 },
	{ "clavier", "Keyboard K380", { 0xC2, 0x10, 0x20, 0x30, 0x40, 0x50 }, true, "input-keyboard", 0, 0x03C1, -61,
	  false, false, { UUID("1812") }, 0x0046, -1 },
	{ "sansnom1", NULL, { 0x5A, 0x11, 0x22, 0x33, 0x44, 0x55 }, true, NULL, 0, 0, -82, false, false, { NULL },
	  0x004C, -1 },
	{ "sansnom2", NULL, { 0x71, 0x66, 0x77, 0x08, 0x09, 0x10 }, true, NULL, 0, 0, -90, false, false, { NULL },
	  0x0006, -1 },
};
#define N_DEVS (sizeof(DEVS) / sizeof(DEVS[0]))

/* FAUX_CAS=noms : les noms sont faits dans main() (octets choisis) */
static char nom_format[] = "%s%s%s%n%x%p", nom_coupe[200], nom_long[301], nom_sens[64];
static struct dev HOSTILES[] = {
	{ "h_format", nom_format, { 0xC4, 0x01, 0x01, 0x01, 0x01, 0x01 }, true, NULL, 0, 0, -50, false, false, { NULL }, -1, -1 },
	{ "h_coupe", nom_coupe, { 0xC4, 0x02, 0x02, 0x02, 0x02, 0x02 }, true, NULL, 0, 0, -51, false, false, { NULL }, -1, -1 },
	{ "h_long", nom_long, { 0xC4, 0x03, 0x03, 0x03, 0x03, 0x03 }, true, NULL, 0, 0, -52, false, false, { NULL }, -1, -1 },
	{ "h_sens", nom_sens, { 0xC4, 0x04, 0x04, 0x04, 0x04, 0x04 }, true, NULL, 0, 0, -53, false, false, { NULL }, -1, -1 },
};
static const char *cas = "";
static char agent_qui[64], agent_ou[128];	/* the agent registered (sender, path) */
static sd_bus_message *pair_en_attente;

#define T(r) do { int t_ = (r); if (t_ < 0) return t_; } while (0)

static int prop_s(sd_bus_message *m, const char *name, const char *value) {
	T(sd_bus_message_open_container(m, 'e', "sv"));
	T(sd_bus_message_append(m, "s", name));
	T(sd_bus_message_append(m, "v", "s", value));
	return sd_bus_message_close_container(m);
}

static int prop_b(sd_bus_message *m, const char *name, bool value) {
	return sd_bus_message_append(m, "{sv}", name, "b", (int)value);
}

static int iface_begin(sd_bus_message *m, const char *name) {
	T(sd_bus_message_open_container(m, 'e', "sa{sv}"));
	T(sd_bus_message_append(m, "s", name));
	return sd_bus_message_open_container(m, 'a', "{sv}");
}

static int iface_end(sd_bus_message *m) {
	T(sd_bus_message_close_container(m));
	return sd_bus_message_close_container(m);
}

static int add_adapter(sd_bus_message *m) {
	T(sd_bus_message_open_container(m, 'e', "oa{sa{sv}}"));
	T(sd_bus_message_append(m, "o", "/org/bluez/hci0"));
	T(sd_bus_message_open_container(m, 'a', "{sa{sv}}"));
	T(iface_begin(m, "org.bluez.Adapter1"));
	char address[18];
	snprintf(address, sizeof(address), "%02X:%02X:%02X:%02X:%02X:%02X", 0x02, 0x00, 0x00, 0x00, 0x00, 0x01);
	T(prop_s(m, "Address", address));
	T(prop_s(m, "AddressType", "public"));
	T(prop_s(m, "Name", "ztOS"));
	T(prop_s(m, "Alias", "ztOS"));
	T(prop_b(m, "Powered", true));
	T(prop_b(m, "Discoverable", false));
	T(prop_b(m, "Pairable", true));
	T(prop_b(m, "Discovering", true));
	T(iface_end(m));
	T(sd_bus_message_close_container(m));
	return sd_bus_message_close_container(m);
}

static int add_agents(sd_bus_message *m) {
	T(sd_bus_message_open_container(m, 'e', "oa{sa{sv}}"));
	T(sd_bus_message_append(m, "o", "/org/bluez"));
	T(sd_bus_message_open_container(m, 'a', "{sa{sv}}"));
	T(iface_begin(m, "org.bluez.AgentManager1"));
	T(iface_end(m));
	T(sd_bus_message_close_container(m));
	return sd_bus_message_close_container(m);
}

static int add_device(sd_bus_message *m, const struct dev *d) {
	char path[64], address[18], alias[18];
	snprintf(path, sizeof(path), "/org/bluez/hci0/dev_%s", d->id);
	snprintf(address, sizeof(address), "%02X:%02X:%02X:%02X:%02X:%02X", d->a[0], d->a[1], d->a[2], d->a[3], d->a[4], d->a[5]);
	snprintf(alias, sizeof(alias), "%02X-%02X-%02X-%02X-%02X-%02X", d->a[0], d->a[1], d->a[2], d->a[3], d->a[4], d->a[5]);
	T(sd_bus_message_open_container(m, 'e', "oa{sa{sv}}"));
	T(sd_bus_message_append(m, "o", path));
	T(sd_bus_message_open_container(m, 'a', "{sa{sv}}"));
	T(iface_begin(m, "org.bluez.Device1"));
	T(prop_s(m, "Address", address));
	T(prop_s(m, "AddressType", d->random ? "random" : "public"));
	if (d->name) T(prop_s(m, "Name", d->name));	/* no Name: the device gives none */
	T(prop_s(m, "Alias", d->name ? d->name : alias));	/* as bluetoothd: the address with dashes */
	if (d->icon) T(prop_s(m, "Icon", d->icon));
	if (d->cls) T(sd_bus_message_append(m, "{sv}", "Class", "u", d->cls));
	if (d->appearance) T(sd_bus_message_append(m, "{sv}", "Appearance", "q", d->appearance));
	T(sd_bus_message_append(m, "{sv}", "RSSI", "n", d->rssi));
	T(prop_b(m, "Paired", d->paired));
	T(prop_b(m, "Bonded", d->paired));
	T(prop_b(m, "Trusted", d->paired));
	T(prop_b(m, "Blocked", false));
	T(prop_b(m, "Connected", d->connected));
	T(prop_b(m, "ServicesResolved", d->connected));
	T(prop_b(m, "LegacyPairing", false));
	T(sd_bus_message_append(m, "{sv}", "Adapter", "o", "/org/bluez/hci0"));
	T(sd_bus_message_open_container(m, 'e', "sv"));
	T(sd_bus_message_append(m, "s", "UUIDs"));
	T(sd_bus_message_open_container(m, 'v', "as"));
	T(sd_bus_message_open_container(m, 'a', "s"));
	for (int i = 0; i < 3 && d->uuids[i]; i++) T(sd_bus_message_append(m, "s", d->uuids[i]));
	T(sd_bus_message_close_container(m));
	T(sd_bus_message_close_container(m));
	T(sd_bus_message_close_container(m));
	if (d->maker >= 0) {
		static const uint8_t data[] = { 0x01, 0x02 };
		T(sd_bus_message_open_container(m, 'e', "sv"));
		T(sd_bus_message_append(m, "s", "ManufacturerData"));
		T(sd_bus_message_open_container(m, 'v', "a{qv}"));
		T(sd_bus_message_open_container(m, 'a', "{qv}"));
		T(sd_bus_message_open_container(m, 'e', "qv"));
		T(sd_bus_message_append(m, "q", (uint16_t)d->maker));
		T(sd_bus_message_open_container(m, 'v', "ay"));
		T(sd_bus_message_append_array(m, 'y', data, sizeof(data)));
		T(sd_bus_message_close_container(m));
		T(sd_bus_message_close_container(m));
		T(sd_bus_message_close_container(m));
		T(sd_bus_message_close_container(m));
		T(sd_bus_message_close_container(m));
	}
	T(iface_end(m));
	if (d->battery >= 0) {
		T(iface_begin(m, "org.bluez.Battery1"));
		T(sd_bus_message_append(m, "{sv}", "Percentage", "y", (uint8_t)d->battery));
		T(iface_end(m));
	}
	T(sd_bus_message_close_container(m));
	return sd_bus_message_close_container(m);
}

/* FAUX_CAS=silence : la réponse de l'agent (ou son refus) */
static int sur_agent(sd_bus_message *m, void *userdata, sd_bus_error *error) {
	(void)error;
	const sd_bus_error *e = sd_bus_message_get_error(m);
	fprintf(stderr, "faux-bluez: agent, demande %s : %s\n", (const char *)userdata, e ? e->name : "acceptée");
	if (!strcmp(userdata, "1") && pair_en_attente) {
		if (e) sd_bus_reply_method_errorf(pair_en_attente, "org.bluez.Error.AuthenticationRejected", "refusé");
		else sd_bus_reply_method_return(pair_en_attente, NULL);
		sd_bus_message_unref(pair_en_attente);
		pair_en_attente = NULL;
	}
	return 1;
}

static int on_call(sd_bus_message *call, void *userdata, sd_bus_error *error) {
	(void)userdata;
	(void)error;
	if (!sd_bus_message_is_method_call(call, NULL, NULL)) return 0;
	if (sd_bus_message_is_method_call(call, "org.bluez.AgentManager1", "RegisterAgent")) {
		const char *ou = NULL;
		if (sd_bus_message_read(call, "o", &ou) >= 0 && ou) {
			snprintf(agent_qui, sizeof(agent_qui), "%s", sd_bus_message_get_sender(call));
			snprintf(agent_ou, sizeof(agent_ou), "%s", ou);
			fprintf(stderr, "faux-bluez: agent inscrit\n");
		}
		return sd_bus_reply_method_return(call, NULL);
	}
	if (sd_bus_message_is_method_call(call, "org.bluez.Device1", "Pair")) {
		fprintf(stderr, "faux-bluez: Pair reçu\n");
		if (!strcmp(cas, "meurt")) {
			fprintf(stderr, "faux-bluez: meurt pendant l'appairage\n");
			fflush(stderr);
			_exit(0);
		}
		if (!strcmp(cas, "silence") && agent_qui[0]) {
			pair_en_attente = sd_bus_message_ref(call);
			sd_bus *bus = sd_bus_message_get_bus(call);
			/* délai de 4 s par demande, comme bluetoothd a le sien (plus long) */
			sd_bus_message *q = NULL;
			const char *dev2 = "/org/bluez/hci0/dev_ecouteurs";
			for (int k = 0; k < 2; k++) {
				if (sd_bus_message_new_method_call(bus, &q, agent_qui, agent_ou, "org.bluez.Agent1",
						"RequestConfirmation") >= 0 &&
				    sd_bus_message_append(q, "ou", k ? dev2 : sd_bus_message_get_path(call), 123456u) >= 0)
					sd_bus_call_async(bus, NULL, q, sur_agent, (void *)(k ? "2" : "1"), 4000000);
				sd_bus_message_unref(q);
				q = NULL;
			}
			return 1;	/* Pair answered later, or never */
		}
		return sd_bus_reply_method_return(call, NULL);
	}
	if (!sd_bus_message_is_method_call(call, "org.freedesktop.DBus.ObjectManager", "GetManagedObjects")) {
		return sd_bus_reply_method_return(call, NULL);	/* power, search, agent, pair... : yes */
	}
	sd_bus_message *reply = NULL;
	T(sd_bus_message_new_method_return(call, &reply));
	int r = sd_bus_message_open_container(reply, 'a', "{oa{sa{sv}}}");
	if (r >= 0) r = add_agents(reply);
	if (r >= 0) r = add_adapter(reply);
	for (size_t i = 0; r >= 0 && i < N_DEVS; i++) r = add_device(reply, &DEVS[i]);
	for (size_t i = 0; r >= 0 && !strcmp(cas, "noms") && i < sizeof(HOSTILES) / sizeof(HOSTILES[0]); i++)
		r = add_device(reply, &HOSTILES[i]);
	if (r >= 0) r = sd_bus_message_close_container(reply);
	if (r >= 0) r = sd_bus_send(NULL, reply, NULL);
	sd_bus_message_unref(reply);
	if (r < 0) fprintf(stderr, "faux-bluez: GetManagedObjects: %s\n", strerror(-r));
	return r < 0 ? r : 1;
}

int main(void) {
	sd_bus *bus = NULL;
	cas = getenv("FAUX_CAS") ? getenv("FAUX_CAS") : "";
	/* 94 octets ASCII, puis « é » (2 octets) : zbt garde 95 octets (tampon de 96) */
	memset(nom_coupe, 'A', 94);
	strcpy(nom_coupe + 94, "\xc3\xa9" "fin");	/* (deux chaînes : \xa9f serait un seul échappement) */
	memset(nom_long, 'B', 300);
	nom_long[300] = 0;
	snprintf(nom_sens, sizeof(nom_sens), "Ligne 1\nLigne 2 \xe2\x80\xae%s", "txt.exe");
	int r = sd_bus_open_user(&bus);
	if (r >= 0) r = sd_bus_add_fallback(bus, NULL, "/", on_call, NULL);
	if (r >= 0) r = sd_bus_request_name(bus, "org.bluez", 0);
	if (r < 0) {
		fprintf(stderr, "faux-bluez: %s\n", strerror(-r));
		return 1;
	}
	fprintf(stderr, "faux-bluez: ready\n");
	for (;;) {
		r = sd_bus_process(bus, NULL);
		if (r < 0) break;
		if (r == 0 && sd_bus_wait(bus, UINT64_MAX) < 0) break;
	}
	sd_bus_unref(bus);
	return 0;
}

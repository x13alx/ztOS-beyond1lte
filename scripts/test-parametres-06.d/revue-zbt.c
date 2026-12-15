// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * revue-zbt : client de revue de zbt (applis/commun/bt.c, shell 16), par le
 * shell 5 (vague 2 de la 0.6, revue croisée). zbt est pris tel quel ; le
 * faux bluetoothd est test-parametres-06.d/faux-bluez.c (FAUX_CAS).
 *
 *   revue-zbt noms      les alias des appareils aux noms hostiles
 *   revue-zbt meurt     bluetoothd meurt pendant l'appairage
 *   revue-zbt silence   une demande de code reste sans réponse
 *
 * Chaque cas écrit des lignes « OK », « KO » ou « VU » (un fait relevé, ni
 * bon ni mauvais en soi), puis « == N OK, N KO ».
 *
 * Written for ztOS beyond1lte by x13alx, with Claude (Anthropic), 2026-12-14.
 */
#define _GNU_SOURCE
#include <poll.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <systemd/sd-bus.h>

#include "bt.h"

static int ok, ko;
static void verdict(bool bon, const char *quoi) {
	printf("%s  %s\n", bon ? "OK" : "KO", quoi);
	if (bon) ok++; else ko++;
}

static struct {
	int issues, demandes, fins;
	enum zbt_op derniere_op;
	enum zbt_issue derniere_issue;
	enum zbt_demande_type derniere_demande;
	bool etat;
} vu;

static void r_etat(void *u) { (void)u; vu.etat = true; }
static void r_appareil(void *u, const struct zbt_appareil *a, enum zbt_evenement ev) { (void)u; (void)a; (void)ev; }
static void r_issue(void *u, enum zbt_op op, const char *chemin, enum zbt_issue i, const char *erreur) {
	(void)u; (void)chemin;
	vu.issues++;
	vu.derniere_op = op;
	vu.derniere_issue = i;
	printf("    issue : op %d, %s%s%s\n", op, zbt_issue_cle(i), erreur ? ", " : "", erreur ? erreur : "");
}
static void r_demande(void *u, const struct zbt_demande *d) {
	(void)u;
	if (d->type == ZBT_D_FIN) vu.fins++;
	else vu.demandes++;
	vu.derniere_demande = d->type;
	printf("    demande : type %d, code %s\n", d->type, d->code);
	/* volontairement sans réponse (cas « silence ») */
}
static const struct zbt_rappels R = { r_etat, r_appareil, r_issue, r_demande };

static long ms(void) {
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000L + t.tv_nsec / 1000000;
}

/* fait tourner zbt pendant `duree` ms, comme une appli sur sa boucle */
static void tourner(struct zbt *z, long duree) {
	long fin = ms() + duree;
	while (ms() < fin) {
		struct pollfd p = { .fd = zbt_fd(z), .events = (short)zbt_evenements(z) };
		int d = zbt_delai_ms(z);
		long reste = fin - ms();
		poll(&p, 1, d >= 0 && d < reste ? d : (int)(reste > 50 ? 50 : reste));
		if (zbt_traiter(z) < 0) {
			printf("    (bus perdu)\n");
			return;
		}
	}
}

/* UTF-8 bien formé (sans contrôle des points de code au-delà) */
static bool utf8_valide(const char *s) {
	const unsigned char *p = (const unsigned char *)s;
	while (*p) {
		int n = *p < 0x80 ? 0 : (*p & 0xe0) == 0xc0 ? 1 : (*p & 0xf0) == 0xe0 ? 2 : (*p & 0xf8) == 0xf0 ? 3 : -1;
		if (n < 0) return false;
		p++;
		for (int i = 0; i < n; i++, p++) if ((*p & 0xc0) != 0x80) return false;
	}
	return true;
}

static const char *chemin_de(struct zbt *z, const char *alias) {
	const struct zbt_appareil *t[64];
	size_t n = zbt_liste(z, t, 64, ZBT_L_SANS_NOM);
	for (size_t i = 0; i < n && i < 64; i++) if (!strcmp(t[i]->alias, alias)) return t[i]->chemin;
	return NULL;
}

int main(int argc, char **argv) {
	const char *cas = argc > 1 ? argv[1] : "";
	sd_bus *bus = NULL;
	if (sd_bus_open_user(&bus) < 0) { printf("KO  pas de bus\n== 0 OK, 1 KO\n"); return 1; }
	struct zbt *z = zbt_ouvrir_sur(bus, &R, NULL, ZBT_AGENT);
	sd_bus_unref(bus);
	if (!z) { printf("KO  zbt_ouvrir_sur\n== 0 OK, 1 KO\n"); return 1; }
	tourner(z, 600);
	struct zbt_etat e;
	zbt_etat(z, &e);
	verdict(e.service && e.adaptateur, "le faux bluetoothd est lu (service et adaptateur)");

	if (!strcmp(cas, "noms")) {
		const struct zbt_appareil *t[64];
		size_t n = zbt_liste(z, t, 64, ZBT_L_SANS_NOM), invalides = 0;
		for (size_t i = 0; i < n && i < 64; i++) {
			bool bon = utf8_valide(t[i]->alias);
			if (!bon) invalides++;
			printf("    alias %zu octets, UTF-8 %s, retour à la ligne %s\n", strlen(t[i]->alias),
				bon ? "valide" : "COUPÉ", strchr(t[i]->alias, '\n') ? "oui" : "non");
		}
		verdict(n == 9, "les neuf appareils sont lus, noms hostiles compris (aucun plantage)");
		verdict(invalides == 0, "aucun alias en UTF-8 coupé (un nom long est tronqué à 95 octets par octets)");
	} else if (!strcmp(cas, "meurt")) {
		const char *c = chemin_de(z, "Keyboard K380");
		verdict(c && zbt_appairer(z, c) == ZBT_OK, "appairage demandé");
		tourner(z, 1500);
		zbt_etat(z, &e);
		verdict(vu.issues >= 1 && vu.derniere_op == ZBT_OP_APPAIRER && vu.derniere_issue == ZBT_E_SERVICE,
			"bluetoothd mort : l'appairage finit par une issue « Bluetooth indisponible »");
		verdict(!e.service && e.connus == 0, "plus de service, liste vidée (rien de périmé affiché)");
		const char *c2 = chemin_de(z, "Keyboard K380");
		verdict(!c2 && zbt_appairer(z, "/org/bluez/hci0/dev_clavier") == ZBT_E_SERVICE,
			"une nouvelle demande est refusée tout de suite, sans attente");
	} else if (!strcmp(cas, "silence")) {
		const char *c = chemin_de(z, "Keyboard K380");
		verdict(c && zbt_appairer(z, c) == ZBT_OK, "appairage demandé");
		tourner(z, 1500);
		verdict(vu.demandes == 1 && vu.derniere_demande == ZBT_D_CONFIRMER, "une demande de code arrive (comparer)");
		printf("VU  la seconde demande (autre appareil), pendant que la première attend : voir le journal du faux bluetoothd\n");
		/* personne ne répond ; bluetoothd (ici : 4 s) renonce de son côté */
		tourner(z, 5000);
		printf("VU  après 6,5 s sans réponse : %d fin(s) de demande dites, %d issue(s)\n", vu.fins, vu.issues);
		printf("VU  zbt_delai_ms() pendant l'attente : %d (aucune échéance propre à la demande)\n", zbt_delai_ms(z));
		/* la réponse arrive enfin, trop tard */
		zbt_repondre(z, true, NULL);
		tourner(z, 500);
		verdict(true, "zbt_repondre() trop tard : aucun plantage");
	} else {
		printf("KO  cas inconnu : %s\n", cas);
		ko++;
	}
	zbt_fermer(z);
	printf("== %d OK, %d KO\n", ok, ko);
	return ko != 0;
}

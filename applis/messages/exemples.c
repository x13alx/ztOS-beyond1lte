// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/messages : des conversations inventées, pour les rendus
 * (« ztmessages --render ») et les tests. Elles vont dans un dossier jetable,
 * jamais dans la vraie base : une base neuve, un faux dépôt de zmodemd, un
 * faux tube. Tout passe par la bibliothèque de téléphonie, comme pour de vrai
 * (les messages reçus par le dépôt et zct_ranger, les envois par
 * zct_message_preparer et leur verdict).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Personnes et numéros inventés, comme dans le correctif 0200 : numéros dans
 * les tranches que l'ARCEP réserve à la fiction (06 39 98, 01 99 00) ;
 * expéditeurs à lettres qui n'existent pas. Le texte des gens est en
 * français et n'est jamais traduit.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include "exemples.h"

#define LEA	"0639981201"
#define INCONNU	"0639985566"

static const struct exemple {
	const char *sens;	/* in : reçu (dépôt) ; ok, echec, attente : envoyé */
	long il_y_a;		/* secondes */
	const char *qui, *texte;
} exemples[] = {
	{ "in", 500000, "Boutique1", "Soldes d'été : \xe2\x88\x92" "20\xc2\xa0% sur le rayon crèmerie, œufs et pâtés compris" },
	{ "in", 400000, "Banque1", "Votre relevé de compte est disponible." },
	{ "echec", 200000, INCONNU, "Rappelle-moi quand tu peux" },
	{ "in", 90000, "Forfait", "Votre forfait est renouvelé : 100 Go jusqu'au 14 janvier." },
	{ "in", 7200, LEA, "Tu passes au bureau aujourd'hui ?" },
	{ "ok", 7000, LEA, "Oui, vers dix heures. Il te faut quelque chose à la boulangerie en passant ?" },
	{ "in", 6800, LEA, "Une baguette, s'il en reste" },
	{ "ok", 300, LEA, "C'est noté" },
	{ "echec", 60, LEA, "À tout à l'heure" },
	{ "attente", 20, LEA, "J'arrive" },
	{ "in", 10, "0639981277", "On se retrouve devant la gare ?" },
};

/* Les mêmes en anglais, pour les images anglaises de la vitrine (une seule
 * langue par jeu) : choisis seulement par ZT_EXEMPLES=en ; les essais et les
 * rendus ordinaires gardent les exemples français. Mêmes moments, mêmes
 * personnes, même nombre (exemples_nombre). */
static const struct exemple anglais[] = {
	{ "in", 500000, "Shop1", "Summer sale: \xe2\x88\x92" "20\xc2\xa0% on dairy, eggs and pâtés included" },
	{ "in", 400000, "Bank1", "Your account statement is available." },
	{ "echec", 200000, INCONNU, "Call me back when you can" },
	{ "in", 90000, "Plan", "Your plan is renewed: 100 GB until 14 January." },
	{ "in", 7200, LEA, "Are you coming to the office today?" },
	{ "ok", 7000, LEA, "Yes, around ten. Do you need anything from the bakery on my way?" },
	{ "in", 6800, LEA, "A baguette, if there are any left" },
	{ "ok", 300, LEA, "Got it" },
	{ "echec", 60, LEA, "See you later" },
	{ "attente", 20, LEA, "On my way" },
	{ "in", 10, "0639981277", "Shall we meet in front of the station?" },
};
_Static_assert(sizeof(anglais) == sizeof(exemples), "les exemples anglais suivent les français");

static const struct exemple *choisis(void) {
	const char *l = getenv("ZT_EXEMPLES");
	return l && !strcmp(l, "en") ? anglais : exemples;
}

static void chemin(char *out, size_t n, const char *dossier, const char *nom) {
	snprintf(out, n, "%s/%s", dossier, nom);
}

void exemples_options(struct zct_options *o, const char *dossier, char tampons[4][512]) {
	memset(o, 0, sizeof(*o));
	chemin(tampons[0], 512, dossier, "telephonie");
	chemin(tampons[1], 512, dossier, "depot/calls");
	chemin(tampons[2], 512, dossier, "depot/sms/log");
	o->dossier = tampons[0];
	o->depot_appels = tampons[1];
	o->depot_sms = tampons[2];
	o->ancien = "";
	o->indicatif = "33";
}

static zct *ouvrir_a(const char *dossier, long quand) {
	char tampons[4][512];
	struct zct_options o;
	exemples_options(&o, dossier, tampons);
	o.maintenant = quand;
	zct *t = NULL;
	if (zct_ouvrir(&t, &o) != ZCT_OK) return NULL;
	return t;
}

static bool contact(zct *t, const char *prenom, const char *nom, const char *numero) {
	struct zct_contact c;
	zct_contact_init(&c);
	snprintf(c.prenom, sizeof(c.prenom), "%s", prenom);
	snprintf(c.nom, sizeof(c.nom), "%s", nom);
	zct_contact_ajouter_numero(&c, "mobile", numero);
	bool ok = zct_contact_enregistrer(t, &c) == ZCT_OK;
	zct_contact_liberer(&c);
	return ok;
}

bool exemples_creer(const char *dossier, bool avec_brouillon) {
	char d[512], f[512];
	chemin(d, sizeof(d), dossier, "depot/sms");
	if (!zc_creer_dossier(d)) return false;
	chemin(f, sizeof(f), dossier, "depot/calls");
	FILE *c = fopen(f, "a");
	if (!c) return false;
	fclose(c);
	chemin(f, sizeof(f), dossier, "depot/sms/log");
	c = fopen(f, "a");
	if (!c) return false;
	fclose(c);
	chemin(f, sizeof(f), dossier, "tube");
	c = fopen(f, "a");
	if (!c) return false;
	fclose(c);
	setenv("ZT_CELL_CTL", f, 1);	/* jamais le vrai tube de zmodemd */
	long maintenant = (long)time(NULL);
	zct *t = ouvrir_a(dossier, maintenant - 600000);
	if (!t) return false;
	bool ok = contact(t, "Léa", "Moreau", LEA) && contact(t, "Antoine", "Girard", "0639981277");
	zct_fermer(t);
	for (size_t i = 0; ok && i < sizeof(exemples) / sizeof(exemples[0]); i++) {
		const struct exemple *e = &choisis()[i];
		long quand = maintenant - e->il_y_a;
		t = ouvrir_a(dossier, quand);
		if (!t) return false;
		if (!strcmp(e->sens, "in")) {
			char plat[600];
			zct_echapper(plat, sizeof(plat), e->texte);
			chemin(f, sizeof(f), dossier, "depot/sms/log");
			FILE *log = fopen(f, "a");
			ok = log && fprintf(log, "in\t%ld\t%s\t%s\n", quand, e->qui, plat) > 0;
			if (log) fclose(log);
			struct zct_rangement r = { 0 };
			ok = ok && zct_ranger(t, &r) == ZCT_OK && r.recus == 1;
		} else {
			char jeton[24];
			int64_t id;
			ok = zct_message_preparer(t, e->qui, e->texte, jeton, &id) == ZCT_OK;
			if (ok && strcmp(e->sens, "attente"))
				ok = zct_message_verdict(t, jeton, !strcmp(e->sens, "ok")) == ZCT_OK;
		}
		/* ce que Léa a écrit est lu, sauf le dernier message reçu (de la gare) */
		int64_t fil = 0;
		if (ok && !strcmp(e->qui, LEA) && zct_fil_de(t, LEA, false, &fil) == ZCT_OK)
			zct_fil_marquer_lu(t, fil);
		if (ok && i < 4 && strcmp(e->qui, LEA) && strcmp(e->qui, "0639981277") &&
				zct_fil_de(t, e->qui, false, &fil) == ZCT_OK)
			zct_fil_marquer_lu(t, fil);
		zct_fermer(t);
	}
	/* un journal d'appels inventé, par le dépôt comme zmodemd l'écrit */
	if (ok) {
		static const struct { const char *type; long il_y_a; const char *qui; long duree; } appels[] = {
			{ "out", 400000, "0199004567", 95 }, { "in", 250000, LEA, 312 }, { "missed", 90000, INCONNU, 0 },
			{ "out", 7100, LEA, 44 }, { "missed", 1800, "0639981277", 0 },
		};
		chemin(f, sizeof(f), dossier, "depot/calls");
		FILE *a = fopen(f, "a");
		for (size_t i = 0; a && i < sizeof(appels) / sizeof(appels[0]); i++)
			fprintf(a, "%s\t%ld\t%s\t%ld\n", appels[i].type, maintenant - appels[i].il_y_a, appels[i].qui, appels[i].duree);
		if (a) fclose(a);
		t = ouvrir_a(dossier, maintenant);
		struct zct_rangement r = { 0 };
		ok = a && t && zct_ranger(t, &r) == ZCT_OK && zct_appel_compter(t) == 5;	/* (l'ouverture a déjà rangé) */
		if (t) zct_fermer(t);
	}
	if (ok && avec_brouillon) {
		t = ouvrir_a(dossier, maintenant - 150000);
		int64_t fil = 0;
		ok = t && zct_fil_de(t, INCONNU, false, &fil) == ZCT_OK &&
			zct_fil_brouillon(t, fil, choisis() == anglais ? "I'll call you back tonight" : "Je te rappelle ce soir") == ZCT_OK;
		if (t) zct_fermer(t);
	}
	return ok;
}

int64_t exemples_fil(const char *dossier, const char *adresse) {
	zct *t = ouvrir_a(dossier, 0);
	int64_t fil = 0;
	if (t) {
		zct_fil_de(t, adresse, false, &fil);
		zct_fermer(t);
	}
	return fil;
}

const char *exemples_lea(void) { return LEA; }
int exemples_nombre(void) { return (int)(sizeof(exemples) / sizeof(exemples[0])); }

/* Le dossier jetable et tout ce qu'il contient (seulement ce que ce fichier
 * et zct y créent : des noms connus, jamais un rm -r). */
void exemples_effacer(const char *dossier) {
	static const char *const fichiers[] = {
		"telephonie/telephonie.db", "telephonie/telephonie.db-wal", "telephonie/telephonie.db-shm",
		"telephonie/telephonie.db-journal", "depot/calls", "depot/sms/log", "tube",
		"recherche.db", "recherche.db-wal", "recherche.db-shm", "recherche.db-journal",
	};
	static const char *const dossiers[] = { "telephonie/photos", "telephonie", "depot/sms/parties", "depot/sms", "depot", "" };
	char p[600];
	for (size_t i = 0; i < sizeof(fichiers) / sizeof(fichiers[0]); i++) {
		chemin(p, sizeof(p), dossier, fichiers[i]);
		unlink(p);
	}
	for (size_t i = 0; i < sizeof(dossiers) / sizeof(dossiers[0]); i++) {
		if (dossiers[i][0]) chemin(p, sizeof(p), dossier, dossiers[i]);
		else snprintf(p, sizeof(p), "%s", dossier);
		rmdir(p);
	}
}

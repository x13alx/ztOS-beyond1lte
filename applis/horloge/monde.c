// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/horloge : l'onglet de l'horloge mondiale et la page « ajouter
 * une ville ».
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Fonctionnement de KClock (etude-06-horloge.md 2.8) : la base tz du
 * système, la ville est le dernier segment de l'identifiant IANA, recherche
 * par sous-chaîne sans casse sur la ville et le pays ; l'écart avec l'heure
 * locale et « hier / demain ». Pas de base de villes à nous.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "horloge.h"

#define MAX_ZONES	600
#define MAX_TROUVES	40

struct zone {
	char tz[64];
	char ville[48];
	char pays[48];
	char plie[112];		/* ville et pays pliés, pour chercher */
};

static struct zone *zones;
static int n_zones;
static int trouves[MAX_TROUVES], n_trouves;
static long long menu_pour = -1;
char h_recherche[64];

/* ---- la base tz -------------------------------------------------------- */

static const char *dossier_tz(void)
{
	const char *d = getenv("ZTHORLOGE_ZONEINFO");	/* (bancs) */

	return d && d[0] == '/' ? d : "/usr/share/zoneinfo";
}

/* le nom du pays d'un code ISO (iso3166.tab) */
static void pays_de(const char *code, char *out, size_t n)
{
	char chemin[256], ligne[160];
	FILE *f;

	out[0] = 0;
	snprintf(chemin, sizeof(chemin), "%s/iso3166.tab", dossier_tz());
	f = fopen(chemin, "r");
	while (f && fgets(ligne, sizeof(ligne), f))
		if (ligne[0] != '#' && !strncmp(ligne, code, 2) && ligne[2] == '\t') {
			ligne[strcspn(ligne, "\r\n")] = 0;
			snprintf(out, n, "%.47s", ligne + 3);
			break;
		}
	if (f)
		fclose(f);
}

/* zone1970.tab : « codes  coordonnées  TZ  commentaire » ; lu une fois, à l'ouverture de la page */
static void zones_lit(void)
{
	char chemin[256], ligne[512];
	FILE *f;

	if (zones)
		return;
	zones = calloc(MAX_ZONES, sizeof(*zones));
	if (!zones)
		return;
	snprintf(chemin, sizeof(chemin), "%s/zone1970.tab", dossier_tz());
	f = fopen(chemin, "r");
	while (f && fgets(ligne, sizeof(ligne), f) && n_zones < MAX_ZONES) {
		char *codes, *coord, *tz, *fin, plie[112], brut[112];
		struct zone *z;

		if (ligne[0] == '#')
			continue;
		ligne[strcspn(ligne, "\r\n")] = 0;
		codes = strtok_r(ligne, "\t", &fin);
		coord = strtok_r(NULL, "\t", &fin);
		tz = strtok_r(NULL, "\t", &fin);
		if (!codes || !coord || !tz || strlen(tz) >= sizeof(z->tz))
			continue;
		z = &zones[n_zones++];
		snprintf(z->tz, sizeof(z->tz), "%s", tz);
		snprintf(z->ville, sizeof(z->ville), "%s", strrchr(tz, '/') ? strrchr(tz, '/') + 1 : tz);
		for (char *c = z->ville; *c; c++)
			if (*c == '_')
				*c = ' ';
		codes[2] = 0;
		pays_de(codes, z->pays, sizeof(z->pays));
		snprintf(brut, sizeof(brut), "%s %s", z->ville, z->pays);
		h_plier(plie, sizeof(plie), brut);
		snprintf(z->plie, sizeof(z->plie), "%s", plie);
	}
	if (f)
		fclose(f);
}

static void cherche(void)
{
	char mot[64];

	n_trouves = 0;
	h_plier(mot, sizeof(mot), h_recherche);
	if (!mot[0])
		return;
	for (int i = 0; i < n_zones && n_trouves < MAX_TROUVES; i++)
		if (strstr(zones[i].plie, mot))
			trouves[n_trouves++] = i;
}

/* ---- l'onglet ------------------------------------------------------------ */

double h_page_monde(cairo_t *cr)
{
	time_t t = h_maintenant();
	struct tm ici;
	char heure[32], date[64], ampm[8] = "";
	double y, menu_y = -1;

	zmc.pivot_after = "stopwatch";
	y = zmc_pivot_next(cr, "world", "timer", ZMC_ACT_PIVOT, P_MINUTEURS);
	/* l'heure d'ici, en grand */
	localtime_r(&t, &ici);
	zt_time(heure, sizeof(heure), &ici, 0);
	snprintf(ampm, sizeof(ampm), "%s", zt_ampm_of(&ici));
	cairo_set_source_rgb(cr, 1, 1, 1);
	zmc_text_raw(cr, heure, FONT_LIGHT, 72, ZMC_MARGIN - 4, y - 10, 0);
	if (ampm[0])
		zmc_text_raw(cr, ampm, FONT_SEMILIGHT, 24, ZMC_MARGIN + zmc_text_width_raw(heure, FONT_LIGHT, 72) + 6,
			     y + 40, 0);
	{
		static const char *const jours[] = { "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday",
			"Friday", "Saturday" };
		static const char *const mois[] = { "January", "February", "March", "April", "May", "June",
			"July", "August", "September", "October", "November", "December" };

		snprintf(date, sizeof(date), "%s %d %s", ZT_(jours[ici.tm_wday]), ici.tm_mday, ZT_(mois[ici.tm_mon]));
	}
	cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
	zmc_text_raw(cr, date, FONT_REGULAR, 15, ZMC_MARGIN, y + 84, 0);
	y += 124;
	if (!h_n_villes) {
		y += zmc_text(cr, "Add a city to see its time here.", FONT_REGULAR, 14, ZMC_MARGIN, y,
			      zmc.width - 2 * ZMC_MARGIN) + 16;
	}
	for (int i = 0; i < h_n_villes; i++) {
		struct h_ville *v = &h_villes[i];
		int h, m, ecart, jour;
		char ht[32], ec[64];

		if (!h_fuseau_heure(v->tz, t, &h, &m, &ecart, &jour)) {
			h = m = ecart = jour = 0;
			snprintf(ht, sizeof(ht), "--:--");
			snprintf(ec, sizeof(ec), "%s", ZT_("unknown time zone"));
		} else {
			h_heure_texte(ht, sizeof(ht), h, m);
			h_ecart_texte(ec, sizeof(ec), ecart, jour);
		}
		cairo_set_source_rgb(cr, 1, 1, 1);
		zmc_text_line_raw(cr, v->nom, FONT_SEMILIGHT, 24, ZMC_MARGIN, y, zmc.width * 0.6);
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		zmc_text_line_raw(cr, ec, FONT_REGULAR, 12.5, ZMC_MARGIN, y + 32, zmc.width * 0.6);
		{
			double w = zmc_text_width_raw(ht, FONT_LIGHT, 34);

			cairo_set_source_rgb(cr, 1, 1, 1);
			zmc_text_raw(cr, ht, FONT_LIGHT, 34, zmc.width - ZMC_MARGIN - w, y - 2, 0);
		}
		zmc_add_hit(0, y - 4, zmc.width, 60, A_VILLE_MENU, (int)v->id);
		if (v->id == menu_pour)
			menu_y = y + 56;
		y += 66;
	}
	if (menu_y >= 0) {
		static const char *const items[] = { "remove" };

		zmc_menu(cr, menu_y, items, 1, A_VILLE_RETIRE, A_VILLE_MENU_FERME);
	}
	return y + 20;
}

bool h_monde_tient(int action, int arg)
{
	(void)action;
	menu_pour = arg;
	zmc_redraw();
	return true;
}

/* ---- ajouter une ville ------------------------------------------------------ */

void h_ville_ouvre(void)
{
	zones_lit();
	h_recherche[0] = 0;
	n_trouves = 0;
	h_saisie = A_VILLE_CHERCHE;
	zmc_go(P_VILLE, 1);
	zmc_keyboard(true);
}

void h_ville_tape(const char *t)
{
	if (!strcmp(t, "\n")) {
		h_saisie = 0;
		zmc_keyboard(false);
	} else if ((unsigned char)t[0] >= 0x20 || !strcmp(t, "\b")) {
		zmc_edit(h_recherche, sizeof(h_recherche), t);	/* au curseur (correctif 0315) */
	}
	cherche();
	zmc_redraw();
}

double h_page_ville(cairo_t *cr)
{
	double y = zmc_header(cr, "city");

	y = zmc_textbox(cr, y, "search for a city or a country", h_recherche, h_saisie == A_VILLE_CHERCHE,
			A_VILLE_CHERCHE, 0);
	if (!n_zones) {
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		return y + zmc_text(cr, "The time zone list of the system cannot be read.", FONT_REGULAR, 14,
				    ZMC_MARGIN, y, zmc.width - 2 * ZMC_MARGIN) + 20;
	}
	if (h_recherche[0] && !n_trouves) {
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		y += zmc_text(cr, "No city found.", FONT_REGULAR, 14, ZMC_MARGIN, y, 0) + 10;
	}
	for (int k = 0; k < n_trouves; k++) {
		const struct zone *z = &zones[trouves[k]];

		cairo_set_source_rgb(cr, 1, 1, 1);
		zmc_text_line_raw(cr, z->ville, FONT_SEMILIGHT, 22, ZMC_MARGIN, y, zmc.width - 2 * ZMC_MARGIN);
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		zmc_text_line_raw(cr, z->pays[0] ? z->pays : z->tz, FONT_REGULAR, 12.5, ZMC_MARGIN, y + 29,
				  zmc.width - 2 * ZMC_MARGIN);
		zmc_add_hit(0, y - 4, zmc.width, 54, A_VILLE_CHOISIT, trouves[k]);
		y += 56;
	}
	return y + 20;
}

void h_monde_action(int action, int arg)
{
	switch (action) {
	case A_VILLE_AJOUTE:
		h_ville_ouvre();
		break;
	case A_VILLE_MENU:
		break;	/* un toucher bref ne fait rien ; l'appui long ouvre le menu */
	case A_VILLE_RETIRE:
		if (menu_pour >= 0 && !h_exemple) {
			h_base_ville_supprime(menu_pour);
			h_base_charge();
		}
		menu_pour = -1;
		break;
	case A_VILLE_MENU_FERME:
		menu_pour = -1;
		break;
	case A_VILLE_CHERCHE:
		h_saisie = A_VILLE_CHERCHE;
		zmc_keyboard(true);
		break;
	case A_VILLE_CHOISIT:
		if (arg >= 0 && arg < n_zones) {
			h_base_ville_ajoute(zones[arg].tz, zones[arg].ville);
			h_base_charge();
		}
		h_saisie = 0;
		zmc_keyboard(false);
		zmc_go(P_MONDE, -1);
		break;
	}
}

/* pour les tests : chercher sans clavier */
int h_ville_cherche(const char *mot)
{
	zones_lit();
	snprintf(h_recherche, sizeof(h_recherche), "%s", mot);
	cherche();
	return n_trouves;
}

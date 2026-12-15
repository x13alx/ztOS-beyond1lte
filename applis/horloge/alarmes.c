// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/horloge : l'onglet des alarmes et la fiche d'une alarme (le
 * choix de l'heure est dans roues.c).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Fonctionnement repris de KClock (etude-06-horloge.md 2.4, 2.10) : liste
 * avec interrupteur, « sonnera dans … » après l'enregistrement, alarme
 * d'une fois désactivée après usage (par zalarmd). Tout passe par zalarmd.
 */
#include <ctype.h>
#include <dirent.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "horloge.h"

#define LIGNE_H		86

static long long menu_pour = -1;	/* l'alarme dont le menu est ouvert */

/* la fiche en cours */
static struct h_alarme fiche;
static bool fiche_neuve;
static bool son_ouvert, report_ouvert;

/* les sons proposés : « par défaut », puis les fichiers des dossiers de sons */
#define MAX_SONS 40
static char sons[MAX_SONS][96];
static char sons_nom[MAX_SONS][96];
static const char *sons_aff[MAX_SONS];
static int n_sons;

/* les sons d'alarme du shell 14 (sounds/ztos/alarm/, faits par synthèse) :
 * leur nom d'affichage, clé anglaise des tables de langue de l'Horloge */
static const struct { const char *fichier, *nom; } noms_sons[] = {
	{ "ztos-alarme.wav", "Bells" },
	{ "ztos-alarme-douce.wav", "Gentle" },
	{ "ztos-alarme-vive.wav", "Brisk" },
};

/* le nom montré d'un son : celui de la table, sinon le fichier sans son extension */
static void nom_du_son(const char *fichier, char *out, size_t n)
{
	const char *pt;

	for (size_t i = 0; i < sizeof(noms_sons) / sizeof(noms_sons[0]); i++)
		if (!strcmp(fichier, noms_sons[i].fichier)) {
			snprintf(out, n, "%s", noms_sons[i].nom);
			return;
		}
	pt = strrchr(fichier, '.');
	snprintf(out, n, "%.*s", pt ? (int)(pt - fichier) : (int)strlen(fichier), fichier);
}

static const int reports[] = { 0, 5, 10, 15 };
static const char *const reports_aff[] = { "off", "5 minutes", "10 minutes", "15 minutes" };

/* ---- les sons --------------------------------------------------------------- */

static void sons_lit(void)
{
	static const char *const dossiers[] = {
		"/usr/local/share/sounds/ztos/alarm", "/usr/local/share/sounds/ztos/ring",
		"/usr/local/share/sounds/ztos/phone",
	};

	n_sons = 0;
	snprintf(sons[n_sons], sizeof(sons[0]), "%s", "");
	sons_aff[n_sons++] = "default";
	for (size_t d = 0; d < sizeof(dossiers) / sizeof(dossiers[0]); d++) {
		DIR *dir = opendir(dossiers[d]);
		struct dirent *e;

		while (dir && (e = readdir(dir)) && n_sons < MAX_SONS) {
			const char *pt = strrchr(e->d_name, '.');
			bool deja = false;

			if (e->d_name[0] == '.' || !pt || (strcmp(pt, ".wav") && strcmp(pt, ".ogg")))
				continue;
			for (int i = 1; i < n_sons; i++)
				deja |= !strcmp(sons[i], e->d_name);
			if (deja || strlen(e->d_name) >= sizeof(sons[0]))
				continue;
			snprintf(sons[n_sons], sizeof(sons[0]), "%s", e->d_name);
			nom_du_son(e->d_name, sons_nom[n_sons], sizeof(sons_nom[0]));
			sons_aff[n_sons] = sons_nom[n_sons];
			n_sons++;
		}
		if (dir)
			closedir(dir);
	}
}

static int son_index(const char *son)
{
	for (int i = 0; i < n_sons; i++)
		if (!strcmp(sons[i], son))
			return i;
	return 0;
}

/* ---- l'onglet ------------------------------------------------------------- */

/* « Réveil · jours ouvrés », ou les jours seuls */
static void sous_titre(const struct h_alarme *a, char *out, size_t n)
{
	char jours[96];

	h_jours_texte(jours, sizeof(jours), a->jours, a->date);
	if (a->libelle[0])
		snprintf(out, n, "%s · %s", a->libelle, jours);
	else
		snprintf(out, n, "%s", jours);
}

static double ligne_alarme(cairo_t *cr, double y, const struct h_alarme *a, double *menu_y)
{
	char heure[32], sous[200];
	double tx = zmc.width - ZMC_MARGIN - 50;

	h_heure_texte(heure, sizeof(heure), a->h, a->m);
	if (a->active)
		cairo_set_source_rgb(cr, 1, 1, 1);
	else
		cairo_set_source_rgb(cr, 0.45, 0.45, 0.45);
	zmc_text_raw(cr, heure, FONT_LIGHT, 40, ZMC_MARGIN - 2, y, 0);
	sous_titre(a, sous, sizeof(sous));
	if (a->sonne || a->reporte) {
		char quand[32], t[96];
		time_t r = (time_t)a->reporte;
		struct tm tm;

		localtime_r(&r, &tm);
		zt_time(quand, sizeof(quand), &tm, 1);
		if (a->sonne)
			snprintf(t, sizeof(t), "%s", ZT_("ringing now"));
		else
			snprintf(t, sizeof(t), ZT_("snoozed until %s"), quand);
		zmc_accent(cr);
		zmc_text_line_raw(cr, t, FONT_REGULAR, 13, ZMC_MARGIN, y + 52, tx - ZMC_MARGIN - 12);
	} else {
		if (a->active && a->libelle[0])
			zmc_accent(cr);
		else
			cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		zmc_text_line_raw(cr, sous, FONT_REGULAR, 13, ZMC_MARGIN, y + 52, tx - ZMC_MARGIN - 12);
	}
	zmc_toggle(cr, tx, y + 18, a->active);
	/* l'interrupteur d'abord : la ligne prendrait sa touche */
	zmc_add_hit(tx - 12, y, 50 + 12 + ZMC_MARGIN, LIGNE_H - 8, A_ALARME_BASCULE, (int)a->id);
	zmc_add_hit(0, y - 2, tx - 12, LIGNE_H - 6, A_ALARME_OUVRE, (int)a->id);
	if (a->id == menu_pour)
		*menu_y = y + LIGNE_H - 10;
	return y + LIGNE_H;
}

double h_page_alarmes(cairo_t *cr)
{
	double y, menu_y = -1;

	zmc.pivot_after = "timer";
	y = zmc_pivot_next(cr, "alarms", "world", ZMC_ACT_PIVOT, P_MONDE);
	if (h_note_texte[0]) {
		zmc_accent(cr);
		y += zmc_text_raw(cr, h_note_texte, FONT_REGULAR, 14, ZMC_MARGIN, y, zmc.width - 2 * ZMC_MARGIN) + 10;
	} else if (!h_etat.joint) {
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		y += zmc_text(cr, "The alarm service does not answer: alarms cannot be changed for now.",
			      FONT_REGULAR, 14, ZMC_MARGIN, y, zmc.width - 2 * ZMC_MARGIN) + 10;
	} else if (h_etat.prochaine) {
		char dans[64], t[128];

		h_dans(dans, sizeof(dans), h_etat.prochaine - (long long)h_maintenant());
		snprintf(t, sizeof(t), "%s %s", ZT_("next alarm"), dans);
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		y += zmc_text_raw(cr, t, FONT_REGULAR, 14, ZMC_MARGIN, y, zmc.width - 2 * ZMC_MARGIN) + 10;
	}
	if (h_etat.joint && !h_etat.heure_sure) {
		cairo_set_source_rgb(cr, 0.9, 0.6, 0.2);
		y += zmc_text(cr, "Time not synchronised: an alarm may ring late.", FONT_REGULAR, 13,
			      ZMC_MARGIN, y, zmc.width - 2 * ZMC_MARGIN) + 10;
	}
	/* zalarmd ne sait pas sortir le téléphone de la veille : on le dit, jamais de silence */
	if (h_etat.joint && h_n_alarmes && h_etat.reveil[0] && strcmp(h_etat.reveil, "alarm")) {
		cairo_set_source_rgb(cr, 0.9, 0.6, 0.2);
		y += zmc_text(cr, "This phone cannot wake itself up for an alarm: it rings only if the phone is awake.",
			      FONT_REGULAR, 13, ZMC_MARGIN, y, zmc.width - 2 * ZMC_MARGIN) + 10;
	}
	if (h_etat.joint && !h_n_alarmes) {
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		y += zmc_text(cr, "No alarm yet. Tap add to set one.", FONT_REGULAR, 14, ZMC_MARGIN, y + 6,
			      zmc.width - 2 * ZMC_MARGIN) + 16;
	}
	y += 6;
	for (int i = 0; i < h_n_alarmes; i++)
		y = ligne_alarme(cr, y, &h_alarmes[i], &menu_y);
	if (menu_y >= 0) {
		static const char *const items[] = { "edit", "delete" };

		zmc_menu(cr, menu_y, items, 2, A_ALARME_MENU, A_ALARME_MENU_FERME);
	}
	return y + 20;
}

bool h_alarmes_tient(int action, int arg)
{
	(void)action;
	menu_pour = arg;
	zmc_redraw();
	return true;
}

/* ---- la fiche ---------------------------------------------------------------- */

void h_alarme_nouvelle(void)
{
	memset(&fiche, 0, sizeof(fiche));
	fiche.h = 7;
	fiche.m = 0;
	fiche.vib = 1;
	fiche.report = 10;
	fiche.active = 1;
	fiche_neuve = true;
	son_ouvert = report_ouvert = false;
	sons_lit();
	if (!h_rendu)
		zmc_go(P_ALARME, 1);
}

void h_alarme_edite(long long id)
{
	struct h_alarme *a = h_alarme_par_id(id);

	if (!a)
		return;
	fiche = *a;
	fiche_neuve = false;
	son_ouvert = report_ouvert = false;
	sons_lit();
	if (!h_rendu)
		zmc_go(P_ALARME, 1);
}

void h_alarme_tape(const char *t)
{
	if (h_saisie != A_FICHE_LIBELLE)
		return;
	if (!strcmp(t, "\n")) {
		h_saisie = 0;
		zmc_keyboard(false);
	} else if ((unsigned char)t[0] >= 0x20 || !strcmp(t, "\b")) {
		/* au curseur du champ, tenu par le cœur (correctif 0315) */
		zmc_edit(fiche.libelle, sizeof(fiche.libelle), t);
	}
	zmc_redraw();
}

/* la prochaine fois que la fiche sonnerait, pour « sonnera dans … » */
static long long fiche_prochaine(void)
{
	time_t t = h_maintenant();

	for (int k = 0; k <= 7; k++) {
		struct tm tm;
		time_t x;

		localtime_r(&t, &tm);
		tm.tm_mday += k;
		tm.tm_hour = fiche.h;
		tm.tm_min = fiche.m;
		tm.tm_sec = 0;
		tm.tm_isdst = -1;
		x = mktime(&tm);
		if (x <= t)
			continue;
		localtime_r(&x, &tm);
		if (!fiche.jours || (fiche.jours & (1 << ((tm.tm_wday + 6) % 7))))
			return x;
	}
	return 0;
}

double h_page_alarme(cairo_t *cr)
{
	static const char *const courts[] = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" };
	char hh[8], mm[8], dans[64];
	double y = zmc_header(cr, fiche_neuve ? "new alarm" : "edit alarm");
	double cx = zmc.width / 2, wh, rond, pas;
	long long p = fiche_prochaine();
	int ri = 0;

	/* l'heure en très grand ; les heures et les minutes se touchent chacune */
	snprintf(hh, sizeof(hh), "%02d", fiche.h);
	snprintf(mm, sizeof(mm), "%02d", fiche.m);
	wh = zmc_text_width_raw(hh, FONT_LIGHT, 72);
	cairo_set_source_rgb(cr, 1, 1, 1);
	zmc_text_raw(cr, hh, FONT_LIGHT, 72, cx - 14 - wh, y - 8, 0);
	zmc_text_raw(cr, ":", FONT_LIGHT, 72, cx - 8, y - 12, 0);
	zmc_text_raw(cr, mm, FONT_LIGHT, 72, cx + 14, y - 8, 0);
	zmc_add_hit(cx - 14 - wh - 10, y - 8, wh + 20, 92, A_FICHE_HEURE, 0);
	zmc_add_hit(cx + 4, y - 8, wh + 30, 92, A_FICHE_MINUTE, 0);
	y += 92;
	if (p) {
		h_dans(dans, sizeof(dans), p - (long long)h_maintenant());
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		zmc_text_centred(cr, dans, FONT_REGULAR, 13, cx, y);
	}
	y += 30;
	/* les sept jours : rien de coché, elle sonne une fois */
	rond = 36;
	pas = (zmc.width - 2 * ZMC_MARGIN - rond) / 6;
	for (int i = 0; i < 7; i++) {
		double x = ZMC_MARGIN + rond / 2 + i * pas;
		bool on = fiche.jours & (1 << i);
		char lettre[8];
		const char *nom = ZT_(courts[i]);

		snprintf(lettre, sizeof(lettre), "%c", toupper((unsigned char)nom[0]));
		cairo_new_sub_path(cr);
		cairo_arc(cr, x, y + rond / 2, rond / 2, 0, 2 * M_PI);
		if (on) {
			zmc_accent(cr);
			cairo_fill(cr);
		} else {
			cairo_set_source_rgb(cr, 0.4, 0.4, 0.4);
			cairo_set_line_width(cr, 2);
			cairo_stroke(cr);
		}
		cairo_set_source_rgb(cr, 1, 1, 1);
		zmc_text_centred(cr, lettre, FONT_SEMIBOLD, 14, x, y + 8);
		zmc_add_hit(x - pas / 2, y - 6, pas, rond + 12, A_FICHE_JOUR, i);
	}
	y += rond + 8;
	{
		char jours[96];

		h_jours_texte(jours, sizeof(jours), fiche.jours, 0);
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		zmc_text_raw(cr, jours, FONT_REGULAR, 12.5, ZMC_MARGIN, y, 0);
	}
	y += 34;
	y = zmc_textbox(cr, y, "label", fiche.libelle, h_saisie == A_FICHE_LIBELLE, A_FICHE_LIBELLE, 0);
	y = zmc_picker(cr, y, "sound", sons_aff, n_sons, son_index(fiche.son), son_ouvert, A_FICHE_SON);
	y = zmc_switch(cr, y, "vibrate", fiche.vib, A_FICHE_VIB);
	for (int i = 0; i < 4; i++)
		if (reports[i] == fiche.report)
			ri = i;
	y = zmc_picker(cr, y, "snooze", reports_aff, 4, ri, report_ouvert, A_FICHE_REPORT);
	/* « enregistrer » et « supprimer » sont dans le pied fixe (h_pied) */
	return y + 16;
}

bool h_alarme_fiche_neuve(void)
{
	return fiche_neuve;
}

static void enregistre(void)
{
	char lib[300], son[800], rep[160], dans[64];
	long long prochaine;
	bool bon;

	h_echappe(fiche.libelle, lib, sizeof(lib));
	h_echappe(fiche.son, son, sizeof(son));
	bon = h_service_demande(rep, sizeof(rep),
				"set id=%lld|h=%d|m=%d|jours=%d|libelle=%s|son=%s|vib=%d|report=%d|active=1",
				fiche_neuve ? 0LL : fiche.id, fiche.h, fiche.m, fiche.jours, lib, son, fiche.vib,
				fiche.report);
	if (!bon) {
		char t[200];

		snprintf(t, sizeof(t), "%s (%s)", ZT_("The alarm was not saved"), rep);
		h_note(t);
		return;
	}
	/* « sonnera dans … », juste après la validation (KClock, AlarmForm.qml) */
	prochaine = 0;
	{
		const char *p = strstr(rep, "prochaine=");

		if (p)
			prochaine = atoll(p + 10);
	}
	if (prochaine) {
		char t[160];

		h_dans(dans, sizeof(dans), prochaine - (long long)h_maintenant());
		snprintf(t, sizeof(t), "%s %s", ZT_("The alarm will ring"), dans);
		h_note(t);
	}
	h_service_charge();
	zmc_go(P_ALARMES, -1);
}

void h_alarmes_action(int action, int arg)
{
	char rep[160];
	struct h_alarme *a;

	switch (action) {
	case A_ALARME_OUVRE:
		h_alarme_edite(arg);
		break;
	case A_ALARME_BASCULE:
		a = h_alarme_par_id(arg);
		if (a && h_service_demande(rep, sizeof(rep), "set id=%d|active=%d", arg, !a->active))
			a->active = !a->active;
		h_service_charge();
		break;
	case A_ALARME_AJOUTE:
		h_alarme_nouvelle();
		break;
	case A_ALARME_MENU: {
		long long id = menu_pour;

		menu_pour = -1;
		if (arg == 0)
			h_alarme_edite(id);
		else if (h_service_demande(rep, sizeof(rep), "delete id=%lld", id))
			h_service_charge();
		break;
	}
	case A_ALARME_MENU_FERME:
		menu_pour = -1;
		break;
	case A_FICHE_HEURE:
		h_planche(PL_HEURE);
		break;
	case A_FICHE_MINUTE:
		h_planche(PL_MINUTE);
		break;
	case A_ROUES_OK:
	case A_ROUES_NON:
		h_roues_action(action);
		break;
	case A_FICHE_JOUR:
		fiche.jours ^= 1 << arg;
		break;
	case A_FICHE_LIBELLE:
		h_saisie = A_FICHE_LIBELLE;
		zmc_keyboard(true);
		break;
	case A_FICHE_SON:
		if (arg < 0)
			son_ouvert = true;
		else {
			snprintf(fiche.son, sizeof(fiche.son), "%s", sons[arg]);
			son_ouvert = false;
		}
		break;
	case A_FICHE_VIB:
		fiche.vib = !fiche.vib;
		break;
	case A_FICHE_REPORT:
		if (arg < 0)
			report_ouvert = true;
		else {
			fiche.report = reports[arg];
			report_ouvert = false;
		}
		break;
	case A_FICHE_ENREGISTRE:
		if (h_saisie) {
			h_saisie = 0;
			zmc_keyboard(false);
		}
		enregistre();
		break;
	case A_FICHE_SUPPRIME:
		if (h_service_demande(rep, sizeof(rep), "delete id=%lld", fiche.id)) {
			h_service_charge();
			zmc_go(P_ALARMES, -1);
		}
		break;
	}
}

/* pour les tests : la fiche montrée */
struct h_alarme *h_fiche_alarme(void)
{
	return &fiche;
}

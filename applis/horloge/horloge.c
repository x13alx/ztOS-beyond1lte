// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/horloge : l'appli elle-même (pages, actions, tics), les
 * données d'exemple des rendus, les petits dessins communs aux pages.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Modèle de fonctionnement : KClock (etude-06-horloge.md § 2), lu par
 * l'étude ; dessin ztMETRO (pivot à quatre onglets, fond noir).
 */
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/timerfd.h>
#include <time.h>
#include <unistd.h>

#include "horloge.h"

static const struct zt_pair FR[] = {
#include "langue-fr.h"
};

static const struct zt_pair DE[] = {
#include "langue-de.h"
};

bool h_exemple, h_rendu, h_sonnerie_seule;
int h_saisie;
char h_note_texte[160];
static time_t exemple_t;	/* l'heure figée des rendus */
static int fd_minute = -1;
static bool minute_armee, tic_seconde;

time_t h_maintenant(void)
{
	return h_exemple ? exemple_t : time(NULL);
}

bool h_format_12h(void)
{
	return !zt_clock24();
}

void h_heure_texte(char *out, size_t n, int h, int m)
{
	struct tm tm = { .tm_hour = h, .tm_min = m };

	zt_time(out, n, &tm, 1);
}

void h_note(const char *texte)
{
	snprintf(h_note_texte, sizeof(h_note_texte), "%s", texte ? texte : "");
}

void h_langue(void)
{
	static bool fait;

	if (fait)
		return;
	fait = true;
	zc_init("zthorloge");
	zt_lang_add(ZT_FR, FR, sizeof(FR) / sizeof(FR[0]));
	zt_lang_add(ZT_DE, DE, sizeof(DE) / sizeof(DE[0]));
}

void h_init(void)
{
	h_langue();
	h_base_charge();
	h_service_charge();
}

int h_page_par_nom(const char *nom)
{
	static const char *const noms[] = { "alarmes", "monde", "minuteurs", "chrono", "alarme", "ville",
		"minuteur", "sonnerie", "roues" };

	for (int i = 0; i < (int)(sizeof(noms) / sizeof(noms[0])); i++)
		if (!strcmp(nom, noms[i]))
			return i;
	return -1;
}

/* ce que chaque page montre dans un rendu : une fiche remplie, une recherche, une sonnerie */
void h_prepare_rendu(int page)
{
	if (page == P_ALARME) {
		h_alarme_edite(1);
	} else if (page == P_MINUTEUR) {
		h_minuteur_edite(2);
	} else if (page == P_VILLE) {
		h_ville_cherche("par");
		h_saisie = A_VILLE_CHERCHE;
	} else if (page == P_SONNERIE) {
		snprintf(h_etat.sonne, sizeof(h_etat.sonne), "a1");
		h_alarmes[0].sonne = 1;
	} else if (page == P_ROUES) {
		h_alarme_edite(1);
		h_planche(PL_HEURE);
	} else if (page == P_ALARMES) {
		h_alarmes[0].reporte = 0;
	}
	zmc.page = page;
}

/* ---- petits dessins ---------------------------------------------------- */

/* un pictogramme blanc dans un cercle de rayon r : lecture, pause, tour, zero, plus, arret */
void h_glyphe(cairo_t *cr, const char *nom, double cx, double cy, double r)
{
	double k = r / 22.0;

	cairo_save(cr);
	cairo_set_line_width(cr, 2.0);
	cairo_new_path(cr);
	cairo_arc(cr, cx, cy, r, 0, 2 * M_PI);
	cairo_stroke(cr);
	if (!strcmp(nom, "lecture")) {
		cairo_move_to(cr, cx - 6 * k, cy - 9 * k);
		cairo_line_to(cr, cx + 9 * k, cy);
		cairo_line_to(cr, cx - 6 * k, cy + 9 * k);
		cairo_close_path(cr);
		cairo_fill(cr);
	} else if (!strcmp(nom, "pause")) {
		cairo_rectangle(cr, cx - 7 * k, cy - 9 * k, 5 * k, 18 * k);
		cairo_rectangle(cr, cx + 2 * k, cy - 9 * k, 5 * k, 18 * k);
		cairo_fill(cr);
	} else if (!strcmp(nom, "arret")) {
		cairo_rectangle(cr, cx - 7 * k, cy - 7 * k, 14 * k, 14 * k);
		cairo_fill(cr);
	} else if (!strcmp(nom, "tour")) {
		/* un fanion */
		cairo_move_to(cr, cx - 6 * k, cy + 10 * k);
		cairo_line_to(cr, cx - 6 * k, cy - 10 * k);
		cairo_stroke(cr);
		cairo_move_to(cr, cx - 6 * k, cy - 10 * k);
		cairo_line_to(cr, cx + 8 * k, cy - 5 * k);
		cairo_line_to(cr, cx - 6 * k, cy);
		cairo_close_path(cr);
		cairo_fill(cr);
	} else if (!strcmp(nom, "zero")) {
		/* une flèche qui revient */
		cairo_new_sub_path(cr);
		cairo_arc(cr, cx, cy, 8 * k, -M_PI * 0.15, M_PI * 1.45);
		cairo_stroke(cr);
		cairo_move_to(cr, cx + 8 * k, cy - 7 * k);
		cairo_line_to(cr, cx + 9 * k, cy + 1 * k);
		cairo_line_to(cr, cx + 2 * k, cy - 3 * k);
		cairo_close_path(cr);
		cairo_fill(cr);
	} else if (!strcmp(nom, "plus")) {
		cairo_move_to(cr, cx - 9 * k, cy);
		cairo_line_to(cr, cx + 9 * k, cy);
		cairo_move_to(cr, cx, cy - 9 * k);
		cairo_line_to(cr, cx, cy + 9 * k);
		cairo_stroke(cr);
	}
	cairo_restore(cr);
}

/* un bouton rond à nous (44 points, légende dessous), pour les glyphes que le cœur n'a pas */
void h_rond(cairo_t *cr, double cx, double y, const char *glyphe, const char *legende, int action, int arg)
{
	cairo_set_source_rgb(cr, 1, 1, 1);
	h_glyphe(cr, glyphe, cx, y + 22, 22);
	if (legende && legende[0]) {
		cairo_set_source_rgb(cr, 1, 1, 1);
		zmc_text_centred(cr, legende, FONT_REGULAR, 11, cx, y + 50);
	}
	zmc_add_hit(cx - 30, y - 4, 60, 72, action, arg);
}

/* ---- tics ------------------------------------------------------------------ */

static bool page_a_la_minute(int p)
{
	return p == P_ALARMES || p == P_MONDE || p == P_SONNERIE;
}

static bool un_minuteur_tourne(void)
{
	for (int i = 0; i < h_n_minuteurs; i++)
		if (h_minuteurs[i].etat == 1)
			return true;
	return false;
}

static void minute_lu(int fd, void *data)
{
	unsigned long long n;

	(void)data;
	(void)!read(fd, &n, sizeof(n));	/* ECANCELED : l'heure a sauté, on redessine aussi */
	minute_armee = false;
	h_tics();
	zmc_redraw();
}

/* arme le timerfd sur la prochaine minute pleine (heure murale), ou le coupe */
static void minute_arme(bool oui)
{
	struct itimerspec its = { 0 };

	if (oui == minute_armee)
		return;	/* (appelé à chaque image : rien à refaire) */
	minute_armee = oui;
	if (fd_minute < 0) {
		if (!oui)
			return;
		fd_minute = timerfd_create(CLOCK_REALTIME, TFD_NONBLOCK | TFD_CLOEXEC);
		if (fd_minute < 0)
			return;
		zmc_watch_fd(fd_minute, minute_lu, NULL);
	}
	if (oui)
		its.it_value.tv_sec = (time(NULL) / 60 + 1) * 60;
	timerfd_settime(fd_minute, TFD_TIMER_ABSTIME | TFD_TIMER_CANCEL_ON_SET, &its, NULL);
}

static void seconde(void)
{
	h_tics();
	if (tic_seconde)
		zmc_redraw();
}

/*
 * Ce qui doit tourner, selon la page devant. Appelé à chaque image dessinée
 * (surcouche), à chaque tic et à chaque action : l'appli qui n'est plus
 * devant arrête tout au premier tic suivant, et réarme à son retour, à la
 * première image.
 */
void h_tics(void)
{
	bool devant = zmc.active && !h_exemple && !h_rendu;
	bool sec = devant && zmc.page == P_MINUTEURS && un_minuteur_tourne();

	minute_arme(devant && page_a_la_minute(zmc.page));
	if (sec != tic_seconde) {
		tic_seconde = sec;
		zmc_every(sec ? 1000 : 0, seconde);
	}
	h_service_veille(devant);
	h_chrono_suit();
}

void h_rafraichit(void)
{
	h_service_charge();
	if (h_sonnerie_seule && h_etat.joint && !strcmp(h_etat.sonne, "0")) {
		zmc_quit();	/* plus rien ne sonne : l'écran de sonnerie s'en va */
		return;
	}
	if (zmc.page == P_SONNERIE && !strcmp(h_etat.sonne, "0") && !h_sonnerie_seule)
		zmc_go(P_ALARMES, -1);
	h_tics();
	zmc_redraw();
}

/* ---- l'appli -------------------------------------------------------------- */

static double render(cairo_t *cr, int page)
{
	switch (page) {
	case P_ALARMES: return h_page_alarmes(cr);
	case P_MONDE: return h_page_monde(cr);
	case P_MINUTEURS: return h_page_minuteurs(cr);
	case P_CHRONO: return h_page_chrono(cr);
	case P_ALARME: return h_page_alarme(cr);
	case P_VILLE: return h_page_ville(cr);
	case P_MINUTEUR: return h_page_minuteur(cr);
	case P_SONNERIE: return h_page_sonnerie(cr);
	case P_ROUES: return h_page_roues(cr);
	}
	return 0;
}

static void activate(int action, int arg)
{
	h_note(NULL);
	if (action >= A_ALARME_OUVRE && action <= A_ROUES_NON)
		h_alarmes_action(action, arg);
	else if (action >= A_VILLE_AJOUTE && action <= A_VILLE_CHOISIT)
		h_monde_action(action, arg);
	else if (action >= A_MIN_LECTURE && action <= A_MFICHE_SUPPRIME)
		h_minuteurs_action(action, arg);
	else if (action >= A_CHRONO_LECTURE && action <= A_CHRONO_ZERO)
		h_chrono_action(action, arg);
	else if (action >= A_SON_ARRETE && action <= A_SON_RELANCE)
		h_sonnerie_action(action, arg);
	h_tics();
}

static bool hold(int action, int arg)
{
	if (action == A_ALARME_OUVRE)
		return h_alarmes_tient(action, arg);
	if (action == A_VILLE_MENU)
		return h_monde_tient(action, arg);
	if (action == A_MIN_OUVRE)
		return h_minuteurs_tient(action, arg);
	return false;
}

static bool back(void)
{
	if (h_saisie) {
		h_saisie = 0;
		zmc_keyboard(false);
	}
	switch (zmc.page) {
	case P_ALARME:
		zmc_go(P_ALARMES, -1);
		return true;
	case P_VILLE:
		zmc_go(P_MONDE, -1);
		return true;
	case P_MINUTEUR:
		zmc_go(P_MINUTEURS, -1);
		return true;
	case P_SONNERIE:
		return false;	/* rien d'autre que « arrêter » ou « répéter » ne la ferme */
	case P_ROUES:
		h_roues_action(A_ROUES_NON);	/* retour : la fiche, sans rien changer */
		return true;
	}
	return false;
}

static void typed(const char *t)
{
	if (zmc.page == P_VILLE)
		h_ville_tape(t);
	else if (zmc.page == P_ALARME)
		h_alarme_tape(t);
	else if (zmc.page == P_MINUTEUR)
		h_minuteur_tape(t);
}

static void arrived(int page)
{
	if (page <= P_CHRONO)
		zmc_pivot_changed();	/* quatre onglets en rond : celui qu'on quitte n'est pas le suivant */
	h_tics();
}

/*
 * Le pied fixe (correctif 0302 du cœur) : la rangée de cercles des actions
 * de la page, qui reste en bas quand la page défile. Avec cr NULL, seulement
 * sa hauteur (appelé souvent, et d'un autre fil : rien d'autre).
 */
static double pied(cairo_t *cr, int page)
{
	struct zc_cercle c[2];
	int n = 0;

	switch (page) {
	case P_ALARMES:
		if (!h_etat.joint)
			return 0;
		c[n++] = (struct zc_cercle){ .picto = "ajouter", .etiquette = "add", .action = A_ALARME_AJOUTE };
		break;
	case P_MONDE:
		c[n++] = (struct zc_cercle){ .picto = "ajouter", .etiquette = "add city", .action = A_VILLE_AJOUTE };
		break;
	case P_MINUTEURS:
		if (!h_etat.joint)
			return 0;
		c[n++] = (struct zc_cercle){ .picto = "ajouter", .etiquette = "new timer", .action = A_MIN_AJOUTE };
		break;
	case P_ALARME:
		c[n++] = (struct zc_cercle){ .picto = "enregistrer", .etiquette = "save", .action = A_FICHE_ENREGISTRE };
		if (!h_alarme_fiche_neuve())
			c[n++] = (struct zc_cercle){ .picto = "supprimer", .etiquette = "delete",
				.action = A_FICHE_SUPPRIME };
		break;
	case P_MINUTEUR:
		if (h_minuteur_fiche_neuve()) {
			c[n++] = (struct zc_cercle){ .picto = "lecture", .etiquette = "start",
				.action = A_MFICHE_ENREGISTRE };
		} else {
			c[n++] = (struct zc_cercle){ .picto = "enregistrer", .etiquette = "save",
				.action = A_MFICHE_ENREGISTRE };
			c[n++] = (struct zc_cercle){ .picto = "supprimer", .etiquette = "delete",
				.action = A_MFICHE_SUPPRIME };
		}
		break;
	default:
		return 0;	/* chronomètre (ses boutons sont sous le temps), sonnerie, ville */
	}
	/* la rangée commune : depuis le lot V2-1 du shell 6, elle écarte les
	 * cercles selon leurs étiquettes (« enregistrer », « supprimer ») */
	if (cr)
		zc_cercles_centres(cr, c, n, zmc.width / 2, 8);
	return ZC_RANGEE_H + 16;
}

static void overlay(int page)
{
	h_tics();	/* une image dessinée : l'appli est devant, les tics reprennent s'il le faut */
	if (page == P_CHRONO)
		h_chrono_surcouche();
	else if (page == P_ROUES)
		h_roues_surcouche();
}

/* les doigts bruts : seulement pour les roues, qui défilent sous le doigt */
static bool touche(int phase, int id, double x, double y, uint32_t t)
{
	return zmc.page == P_ROUES && h_roues_touche(phase, id, x, y, t);
}

const struct zmc_app h_appli = {
	.app_id = "zthorloge", .title = "Clock", .caps = "CLOCK",
	.render = render, .activate = activate, .back = back, .hold = hold, .text = typed,
	.arrived = arrived, .overlay = overlay, .touch = touche, .footer = pied, .safe_area = true,
};

/* ---- données d'exemple : rendus et tests ----------------------------------- */

void h_exemple_remplit(time_t maintenant)
{
	static const struct { int h, m, jours, active; const char *libelle; int sonne; } a[] = {
		{ 6, 45, 31, 1, "Wake up", 0 },
		{ 8, 30, 96, 1, "", 0 },
		{ 13, 15, 0, 0, "Medicine", 0 },
	};
	static const struct { const char *libelle; int duree, etat, restant; } m[] = {
		{ "Pasta", 600, 1, 252000 },
		{ "Tea", 240, 2, 95000 },
		{ "", 1800, 0, 0 },
	};
	static const char *const villes[][2] = {
		{ "America/New_York", "New York" }, { "Asia/Tokyo", "Tokyo" },
		{ "Asia/Kolkata", "Kolkata" }, { "Australia/Sydney", "Sydney" },
	};
	long long boot = h_boot_ms();

	h_exemple = true;
	exemple_t = maintenant;
	h_etat.joint = true;
	h_etat.heure_sure = true;
	snprintf(h_etat.sonne, sizeof(h_etat.sonne), "0");
	snprintf(h_etat.reveil, sizeof(h_etat.reveil), "alarm");
	h_n_alarmes = 0;
	for (size_t i = 0; i < sizeof(a) / sizeof(a[0]); i++) {
		struct h_alarme *x = &h_alarmes[h_n_alarmes++];

		memset(x, 0, sizeof(*x));
		x->id = (long long)i + 1;
		x->h = a[i].h;
		x->m = a[i].m;
		x->jours = a[i].jours;
		x->active = a[i].active;
		x->vib = 1;
		x->report = 10;
		snprintf(x->libelle, sizeof(x->libelle), "%s", a[i].libelle[0] ? ZT_(a[i].libelle) : "");
	}
	/* la première sonne demain matin : 6:45 */
	{
		struct tm tm;

		localtime_r(&maintenant, &tm);
		tm.tm_mday += 1;
		tm.tm_hour = 6;
		tm.tm_min = 45;
		tm.tm_sec = 0;
		tm.tm_isdst = -1;
		h_alarmes[0].prochaine = mktime(&tm);
		h_etat.prochaine = h_alarmes[0].prochaine;
		tm.tm_mday += 4;	/* au plus tard dans la semaine */
		tm.tm_hour = 8;
		tm.tm_min = 30;
		h_alarmes[1].prochaine = mktime(&tm);
	}
	h_n_minuteurs = 0;
	for (size_t i = 0; i < sizeof(m) / sizeof(m[0]); i++) {
		struct h_minuteur *x = &h_minuteurs[h_n_minuteurs++];

		memset(x, 0, sizeof(*x));
		x->id = (long long)i + 1;
		snprintf(x->libelle, sizeof(x->libelle), "%s", m[i].libelle[0] ? ZT_(m[i].libelle) : "");
		x->duree = m[i].duree;
		x->etat = m[i].etat;
		x->restant_ms = m[i].restant;
		if (x->etat == 1) {
			x->fin_boot_ms = boot + m[i].restant;
			x->fin = maintenant + m[i].restant / 1000;
		}
	}
	h_n_villes = 0;
	for (size_t i = 0; i < sizeof(villes) / sizeof(villes[0]); i++) {
		struct h_ville *v = &h_villes[h_n_villes++];

		v->id = (long long)i + 1;
		snprintf(v->tz, sizeof(v->tz), "%s", villes[i][0]);
		snprintf(v->nom, sizeof(v->nom), "%s", villes[i][1]);
	}
	memset(&h_chrono, 0, sizeof(h_chrono));
	h_chrono.etat = 2;
	h_chrono.cumul_ms = 3 * 60000 + 27450;
	{
		static const long long tours[] = { 61230, 119870, 184020, 207450 };

		for (size_t i = 0; i < sizeof(tours) / sizeof(tours[0]); i++)
			h_chrono.tours[h_chrono.n_tours++] = tours[i];
	}
}

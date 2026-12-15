// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/horloge : l'onglet du chronomètre.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Le chronomètre est à l'appli, pas au service : appli fermée, il
 * « continue » sans aucun processus (un cumul et un instant de départ
 * gardés en base, comme KClock), sur CLOCK_BOOTTIME (calcul.c).
 * En marche et devant, le temps est dessiné en surcouche à chaque image
 * (la page n'est pas redessinée) ; arrêté ou en fond, rien ne tourne.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "horloge.h"

#define TEMPS_Y		(ZMC_HEADER_H + 18)	/* où le grand temps est dessiné, sur la page */
#define TEMPS_H		84

static bool image_par_image;
static cairo_surface_t *surface;
static unsigned revision;

static long long utc_ms(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_REALTIME, &ts);
	return (long long)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

static char boot_id[40];

static const char *ce_demarrage(void)
{
	if (!boot_id[0]) {
		FILE *f = fopen("/proc/sys/kernel/random/boot_id", "r");

		if (f) {
			if (fgets(boot_id, sizeof(boot_id), f))
				boot_id[strcspn(boot_id, "\r\n")] = 0;
			fclose(f);
		}
	}
	return boot_id;
}

static long long ecoule(void)
{
	return h_chrono_ms(&h_chrono, h_boot_ms(), ce_demarrage(), utc_ms());
}

static void temps_dessine(cairo_t *cr, double x, double y, long long ms)
{
	char t[32];

	h_duree_chrono(t, sizeof(t), ms);
	cairo_set_source_rgb(cr, 1, 1, 1);
	zmc_text_raw(cr, t, FONT_LIGHT, 64, x, y, 0);
}

double h_page_chrono(cairo_t *cr)
{
	double y, cx = zmc.width / 2;
	int meilleur, pire;
	bool marche = h_chrono.etat == 1;

	zmc.pivot_after = "world";
	y = zmc_pivot_next(cr, "stopwatch", "alarms", ZMC_ACT_PIVOT, P_ALARMES);
	/* en marche sur l'écran, le temps est en surcouche ; dans un PNG, il est dans la page */
	if (!marche || h_rendu)
		temps_dessine(cr, ZMC_MARGIN - 4, TEMPS_Y, h_rendu && marche ? ecoule() : h_chrono.cumul_ms);
	y = TEMPS_Y + TEMPS_H + 10;
	/* les trois boutons */
	if (marche) {
		h_rond(cr, cx - 70, y, "tour", ZT_("lap"), A_CHRONO_TOUR, 0);
		h_rond(cr, cx + 70, y, "pause", ZT_("pause"), A_CHRONO_LECTURE, 0);
	} else {
		h_rond(cr, cx - 70, y, "zero", ZT_("reset"), A_CHRONO_ZERO, 0);
		h_rond(cr, cx + 70, y, "lecture", h_chrono.etat == 2 ? ZT_("resume") : ZT_("start"),
		       A_CHRONO_LECTURE, 0);
	}
	y += 90;
	/* les tours, le dernier en haut ; le meilleur et le pire marqués */
	h_meilleur_pire(&h_chrono, &meilleur, &pire);
	for (int i = h_chrono.n_tours - 1; i >= 0; i--) {
		char n[16], tour[32], total[32];
		long long d = h_chrono.tours[i] - (i ? h_chrono.tours[i - 1] : 0);

		snprintf(n, sizeof(n), "%d", i + 1);
		h_duree_chrono(tour, sizeof(tour), d);
		h_duree_chrono(total, sizeof(total), h_chrono.tours[i]);
		if (i == meilleur)
			cairo_set_source_rgb(cr, 0.35, 0.8, 0.4);
		else if (i == pire)
			cairo_set_source_rgb(cr, 0.9, 0.35, 0.3);
		else
			cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		zmc_text_raw(cr, n, FONT_SEMILIGHT, 20, ZMC_MARGIN, y, 0);
		cairo_set_source_rgb(cr, 1, 1, 1);
		zmc_text_raw(cr, tour, FONT_SEMILIGHT, 20, ZMC_MARGIN + 60, y, 0);
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		{
			double w = zmc_text_width_raw(total, FONT_REGULAR, 15);

			zmc_text_raw(cr, total, FONT_REGULAR, 15, zmc.width - ZMC_MARGIN - w, y + 4, 0);
		}
		y += 40;
	}
	return y + 20;
}

/* chaque image, en marche, devant : le temps sur une petite surface, posée par le GPU */
void h_chrono_surcouche(void)
{
	double w = zmc.width, h = TEMPS_H, y;
	cairo_t *cr;
	int s = zmc.scale > 0 ? zmc.scale : 1;

	if (h_chrono.etat != 1)
		return;
	if (!surface || cairo_image_surface_get_width(surface) != (int)(w * s))
		surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, (int)(w * s), (int)(h * s));
	cr = cairo_create(surface);
	cairo_set_source_rgb(cr, 0, 0, 0);
	cairo_paint(cr);
	cairo_scale(cr, s, s);
	temps_dessine(cr, ZMC_MARGIN - 4, 0, ecoule());
	cairo_destroy(cr);
	cairo_surface_flush(surface);
	y = TEMPS_Y - (zmc.scroll > 0 ? zmc.scroll : 0);
	zmc_gpu_quad(surface, ++revision, (const double[4][3]){ { 0, y, 0 }, { w, y, 0 }, { 0, y + h, 0 },
		{ w, y + h, 0 } }, 1);
}

static void pas(void)
{
	if (!(h_chrono.etat == 1 && zmc.page == P_CHRONO && zmc.active)) {
		image_par_image = false;
		zmc_on_frame(NULL);	/* plus rien à animer : plus d'images */
		zmc_redraw();
	}
}

void h_chrono_suit(void)
{
	bool voulu = h_chrono.etat == 1 && zmc.page == P_CHRONO && zmc.active && !h_rendu && !h_exemple;

	if (voulu && !image_par_image) {
		image_par_image = true;
		zmc_on_frame(pas);
	}
}

void h_chrono_action(int action, int arg)
{
	long long t = ecoule();

	(void)arg;
	switch (action) {
	case A_CHRONO_LECTURE:
		if (h_chrono.etat == 1) {
			h_chrono.cumul_ms = t;
			h_chrono.etat = 2;
		} else {
			h_chrono.etat = 1;
			h_chrono.depart_boot_ms = h_boot_ms();
			h_chrono.depart_utc_ms = utc_ms();
			snprintf(h_chrono.demarrage, sizeof(h_chrono.demarrage), "%s", ce_demarrage());
		}
		break;
	case A_CHRONO_TOUR:
		if (h_chrono.etat == 1 && h_chrono.n_tours < H_MAX_TOURS)
			h_chrono.tours[h_chrono.n_tours++] = t;
		break;
	case A_CHRONO_ZERO:
		memset(&h_chrono, 0, sizeof(h_chrono));
		break;
	}
	h_base_chrono_ecrit();
	h_chrono_suit();
}

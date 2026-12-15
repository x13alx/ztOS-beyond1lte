// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Galerie de ztOS : une note passagère au bas de l'écran (« ajoutée à
 * l'album ZZA1 »), quelques secondes, comme la ligne de l'appareil photo de
 * ztMETRO (le « toast » du Lumia). Posée sur le GPU depuis .overlay, sur
 * n'importe quelle page : la page n'est pas redessinée pour elle. Sa fin a sa
 * minuterie à elle (un timerfd surveillé par la boucle du cœur) : zmc_every,
 * seule minuterie de l'appli, est au diaporama et à la vidéo.
 *
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <sys/timerfd.h>
#include "ecran.h"

#define NOTE_MS		3400
#define NOTE_H		46.0

static struct {
	bool on;
	char texte[200];
	cairo_surface_t *s;	/* faite à la première image d'écran qui la montre */
	unsigned rev;
	int fd;
	bool surveille;
} note = { .fd = -1 };

static void fin(int fd, void *data) {
	uint64_t n;
	(void)data;
	if (read(fd, &n, sizeof(n)) < 0) {
	}
	note.on = false;
	if (zmc.display) zmc_present();
}

void galerie_noter(const char *format, const char *arg) {
	snprintf(note.texte, sizeof(note.texte), ZT_(format), arg ? arg : "");
	note.on = true;
	if (note.s) cairo_surface_destroy(note.s);
	note.s = NULL;
	note.rev++;
	if (!zmc.display) return;	/* sans écran (essais) : la note reste, galerie_note la dit */
	if (note.fd < 0) note.fd = timerfd_create(CLOCK_MONOTONIC, TFD_CLOEXEC | TFD_NONBLOCK);
	if (note.fd >= 0) {
		struct itimerspec t = { .it_value = { NOTE_MS / 1000, (NOTE_MS % 1000) * 1000000L } };
		timerfd_settime(note.fd, 0, &t, NULL);
		if (!note.surveille) {
			zmc_watch_fd(note.fd, fin, NULL);
			note.surveille = true;
		}
	}
	zmc_present();
}

const char *galerie_note(void) {
	return note.on ? note.texte : NULL;
}

void galerie_note_effacer(void) {
	note.on = false;
}

/* Depuis .overlay, sur le fil de la boucle : la bande au bas de l'écran. */
void note_par_dessus(void) {
	if (!note.on) return;
	int e = zmc.scale > 0 ? zmc.scale : 1;
	if (!note.s) {
		note.s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, (int)(zmc.width * e), (int)(NOTE_H * e));
		cairo_t *cr = cairo_create(note.s);
		cairo_scale(cr, e, e);
		cairo_set_source_rgb(cr, 0x1f / 255.0, 0x1f / 255.0, 0x1f / 255.0);
		cairo_paint(cr);
		cairo_set_source_rgb(cr, 1, 1, 1);
		zmc_text_line_raw(cr, note.texte, FONT_REGULAR, 16, ZMC_MARGIN, 13, zmc.width - 2 * ZMC_MARGIN);
		cairo_destroy(cr);
	}
	double y = zmc.height - zmc.safe_bottom - NOTE_H;
	const double c[4][3] = { { 0, y, 0 }, { zmc.width, y, 0 }, { 0, y + NOTE_H, 0 }, { zmc.width, y + NOTE_H, 0 } };
	zmc_gpu_quad(note.s, note.rev, c, 1);
}

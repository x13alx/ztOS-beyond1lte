// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun/tests : la mesure du lot 8 du shell 6 (pas un essai : le
 * Makefile ne la construit pas). JPEG de qualité 82 contre PNG pour les
 * vignettes de 256 et 512 pixels : taille, temps d'écriture et de relecture.
 *   cc -O2 mesure-vignettes.c $(pkg-config --cflags --libs gdk-pixbuf-2.0)
 *   T=/tmp/x ./a.out photo1.jpg photo2.jpg ...
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <time.h>
#include <gdk-pixbuf/gdk-pixbuf.h>
static double ms(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1e3 + t.tv_nsec / 1e6; }
static long taille(const char *c) { struct stat s; return stat(c, &s) ? -1 : (long)s.st_size; }
int main(int argc, char **argv) {
	const char *tmp = getenv("T");
	int cotes[2] = { 256, 512 };
	double tot[2][2][3] = { 0 };   /* cote, format(0 jpeg 1 png), (octets, écrire ms, lire ms) */
	int n = 0;
	for (int a = 1; a < argc; a++) {
		int w, h;
		if (!gdk_pixbuf_get_file_info(argv[a], &w, &h)) continue;
		n++;
		for (int k = 0; k < 2; k++) {
			int c = cotes[k];
			GdkPixbuf *b = w < h ? gdk_pixbuf_new_from_file_at_scale(argv[a], c, -1, TRUE, NULL) : gdk_pixbuf_new_from_file_at_scale(argv[a], -1, c, TRUE, NULL);
			int bw = gdk_pixbuf_get_width(b), bh = gdk_pixbuf_get_height(b), q = bw < bh ? bw : bh;
			GdkPixbuf *sq = gdk_pixbuf_new_subpixbuf(b, (bw - q) / 2, (bh - q) / 2, q, q);
			for (int f = 0; f < 2; f++) {
				char chemin[512];
				snprintf(chemin, sizeof chemin, "%s/v.%s", tmp, f ? "png" : "jpg");
				double t0 = ms();
				for (int r = 0; r < 10; r++)
					if (f) gdk_pixbuf_save(sq, chemin, "png", NULL, "compression", "6", NULL);
					else gdk_pixbuf_save(sq, chemin, "jpeg", NULL, "quality", "82", NULL);
				double t1 = ms();
				for (int r = 0; r < 10; r++) { GdkPixbuf *l = gdk_pixbuf_new_from_file(chemin, NULL); g_object_unref(l); }
				double t2 = ms();
				tot[k][f][0] += taille(chemin);
				tot[k][f][1] += (t1 - t0) / 10;
				tot[k][f][2] += (t2 - t1) / 10;
			}
			g_object_unref(sq); g_object_unref(b);
		}
	}
	printf("%d photos ; moyennes par vignette\n", n);
	for (int k = 0; k < 2; k++)
		for (int f = 0; f < 2; f++)
			printf("%d px %s : %6.1f Ko, écrire %6.2f ms, relire %6.2f ms\n", cotes[k], f ? "PNG " : "JPEG", tot[k][f][0] / n / 1024, tot[k][f][1] / n, tot[k][f][2] / n);
	return 0;
}

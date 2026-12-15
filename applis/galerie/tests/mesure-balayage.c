// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Galerie : mesure du balayage sur une bibliothèque fabriquée de N petits
 * JPEG (200 par dossier), dans un dossier jetable. Donne le temps du premier
 * balayage, du balayage sans changement, de l'extraction, et de la lecture
 * de la liste. Usage : mesure-balayage N
 *
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "../gal.h"

#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

static double maintenant(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}

int main(int argc, char **argv)
{
	static const unsigned char jpeg[] = { 0xff, 0xd8, 0xff, 0xc0, 0, 0x11, 8, 0x0b, 0xd0, 0x0f,
		0xc0, 3, 1, 0x22, 0, 2, 0x11, 1, 3, 0x11, 1, 0xff, 0xda, 0, 2, 0xff, 0xd9 };
	int n = argc > 1 ? atoi(argv[1]) : 1000, lus, total = 0;
	struct gal_filtre f = { .type = GAL_F_TOUT };
	char maison[256], c[512];
	struct gal_lieux l;
	struct gal_liste liste;
	struct gal_bilan b;
	struct gal g;
	double t0, t1;

	snprintf(maison, sizeof maison, "%s/mesure-galerie-XXXXXX",
		getenv("TMPDIR") ? getenv("TMPDIR") : "/tmp");
	if (!mkdtemp(maison))
		return 2;
	setenv("HOME", maison, 1);
	unsetenv("XDG_DATA_HOME");
	unsetenv("XDG_CACHE_HOME");
	for (int i = 0; i < n; i++) {
		int fd;

		if (i % 200 == 0) {
			snprintf(c, sizeof c, "%s/Pictures/lot%03d", maison, i / 200);
			gal_mkdir_p(c, 0755);
		}
		snprintf(c, sizeof c, "%s/Pictures/lot%03d/IMG_%08d.jpg", maison, i / 200, i);
		fd = open(c, O_WRONLY | O_CREAT, 0644);
		if (fd < 0 || write(fd, jpeg, sizeof jpeg) != (ssize_t)sizeof jpeg)
			return 2;
		close(fd);
	}
	if (gal_lieux_defaut(&l) < 0 || gal_ouvrir(&g, &l) < 0)
		return 2;
	t0 = maintenant();
	if (gal_balayer(&g, &b, NULL) < 0)
		return 1;
	t1 = maintenant();
	printf("%d fichiers ; premier balayage : %.0f ms (%d nouveaux)\n", n, (t1 - t0) * 1e3,
		b.nouveaux);
	t0 = maintenant();
	if (gal_balayer(&g, &b, NULL) < 0)
		return 1;
	t1 = maintenant();
	printf("balayage sans changement : %.0f ms (%d inchangés)\n", (t1 - t0) * 1e3, b.inchanges);
	t0 = maintenant();
	while ((lus = gal_extraire(&g, 50, NULL)) > 0)
		total += lus;
	t1 = maintenant();
	printf("extraction par lots de 50 : %.0f ms (%d lus)\n", (t1 - t0) * 1e3, total);
	t0 = maintenant();
	if (gal_lister(&g, &f, &liste) < 0)
		return 1;
	t1 = maintenant();
	printf("liste de la chronologie : %.1f ms (%d médias, %zu Ko en mémoire)\n",
		(t1 - t0) * 1e3, liste.n, (size_t)liste.n * sizeof *liste.v / 1024);
	gal_liste_liberer(&liste);
	gal_fermer(&g);
	gal_lieux_liberer(&l);
	return 0;
}

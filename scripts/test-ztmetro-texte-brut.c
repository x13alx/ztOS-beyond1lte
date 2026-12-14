/*
 * test-ztmetro-texte-brut : le texte des personnes et du réseau n'est jamais
 * traduit (correctif 0124 de ztMETRO, ztOS 0.5.3.1 ; essai de x13alx du
 * 2026-12-13 : la bulle « test » lue « tester », « yes » lue « oui »).
 * Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-13.
 * Licence : GPL-2.0-or-later, comme le cœur (core/) avec lequel il est lié.
 *
 * Compilé par scripts/test-ztmetro-patches.sh dans la racine arm64, avec le
 * cœur. Argument : un dossier d'essai, qui sert de HOME ; il y écrit
 * .config/ztmetro/config « language = fr ». Puis, en français :
 *   - zt_tr traduit bien « test » et « yes » (la table n'a pas changé) ;
 *   - zmc_text_width (traduite) mesure « tester » et « oui » ;
 *   - zmc_text_width_raw mesure « test » et « yes », tels quels ;
 *   - zmc_text_raw et zmc_text_line_raw dessinent exactement les pixels du
 *     texte donné (comparés au dessin du même texte par la fonction traduite
 *     d'une chaîne absente de la table) ;
 *   - une chaîne absente de la table : les deux variantes donnent la même
 *     chose (rien ne change pour le reste).
 * Sortie : « OK … » ou « KO … », puis « == N OK, M KO » ; code 0 si tout est OK.
 */
#define _DEFAULT_SOURCE	/* setenv (le cœur se compile en -std=c11) */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <cairo.h>
#include "../zrnmetrocore.h"
#include "../ztlang.h"

static int ok, ko;
static void verdict(int good, const char *what) {
	printf("%s %s\n", good ? "OK" : "KO", what);
	good ? ok++ : ko++;
}

/* les pixels d'un dessin, pour comparer deux dessins */
static unsigned char *draw(int raw, int line, const char *s, size_t *n) {
	cairo_surface_t *sf = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 400, 60);
	cairo_t *cr = cairo_create(sf);
	cairo_set_source_rgb(cr, 1, 1, 1);
	if (line) {
		raw ? zmc_text_line_raw(cr, s, "Sans", 20, 2, 2, 390) : zmc_text_line(cr, s, "Sans", 20, 2, 2, 390);
	} else {
		raw ? zmc_text_raw(cr, s, "Sans", 20, 2, 2, 390) : zmc_text(cr, s, "Sans", 20, 2, 2, 390);
	}
	cairo_surface_flush(sf);
	*n = (size_t)cairo_image_surface_get_stride(sf) * 60;
	unsigned char *px = malloc(*n);
	memcpy(px, cairo_image_surface_get_data(sf), *n);
	cairo_destroy(cr);
	cairo_surface_destroy(sf);
	return px;
}

static int same(int raw_a, const char *a, int raw_b, const char *b, int line) {
	size_t na, nb;
	unsigned char *pa = draw(raw_a, line, a, &na), *pb = draw(raw_b, line, b, &nb);
	int r = na == nb && !memcmp(pa, pb, na);
	free(pa);
	free(pb);
	return r;
}

int main(int argc, char **argv) {
	if (argc != 2) {
		fprintf(stderr, "usage : %s DOSSIER\n", argv[0]);
		return 2;
	}
	char p[600];
	snprintf(p, sizeof(p), "%s/.config", argv[1]);
	mkdir(p, 0700);
	snprintf(p, sizeof(p), "%s/.config/ztmetro", argv[1]);
	mkdir(p, 0700);
	snprintf(p, sizeof(p), "%s/.config/ztmetro/config", argv[1]);
	FILE *f = fopen(p, "w");
	if (!f) {
		perror(p);
		return 2;
	}
	fputs("language = fr\n", f);
	fclose(f);
	setenv("HOME", argv[1], 1);

	verdict(!strcmp(zt_tr("test"), "tester") && !strcmp(zt_tr("yes"), "oui"),
		"en français, la table traduit toujours « test » et « yes » (zt_tr inchangé)");
	const char *mots[][2] = { { "test", "tester" }, { "yes", "oui" } };
	for (int i = 0; i < 2; i++) {
		char what[160];
		const char *en = mots[i][0], *fr = mots[i][1];
		snprintf(what, sizeof(what), "« %s » : zmc_text_width_raw mesure « %s » tel quel, zmc_text_width « %s »", en, en, fr);
		verdict(zmc_text_width_raw(en, "Sans", 20) != zmc_text_width_raw(fr, "Sans", 20) &&
			zmc_text_width(en, "Sans", 20) == zmc_text_width_raw(fr, "Sans", 20), what);
		snprintf(what, sizeof(what), "« %s » : zmc_text_raw dessine « %s », zmc_text « %s »", en, en, fr);
		verdict(!same(1, en, 1, fr, 0) && same(0, en, 1, fr, 0), what);
		snprintf(what, sizeof(what), "« %s » : zmc_text_line_raw dessine « %s », zmc_text_line « %s »", en, en, fr);
		verdict(!same(1, en, 1, fr, 1) && same(0, en, 1, fr, 1), what);
	}
	const char *autre = "Rdv 18h, quai 3";	/* absente de la table */
	verdict(!strcmp(zt_tr(autre), autre) && same(0, autre, 1, autre, 0) && same(0, autre, 1, autre, 1) &&
		zmc_text_width(autre, "Sans", 20) == zmc_text_width_raw(autre, "Sans", 20),
		"texte absent de la table : les deux variantes donnent le même dessin et la même largeur");
	printf("== %d OK, %d KO\n", ok, ko);
	return ko ? 1 : 0;
}

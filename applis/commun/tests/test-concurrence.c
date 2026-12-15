// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun/tests : la concurrence réelle des pièces communes,
 * faite pour ThreadSanitizer (lot V2-3) et lancée aussi sans lui. Deux fils
 * jouent le fil du cœur qui dessine les lignes de liste d'avance : sous
 * zmc_list_lock, ils demandent des vignettes (par chemin et par clé), lisent
 * leurs pixels et interrogent une sélection. Le fil principal fait arriver
 * les vignettes (donc les évictions, budget minuscule), change la
 * sélection, retire des clés, oublie les échecs.
 * Sous TSan : applis/commun/tests/tsan.supp fait taire glib, pango, glycin
 * (non instrumentés) ; ce qui reste passe par notre code.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include "s06-dossier.h"
#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <time.h>
#include "zc.h"
#include "zc-vignettes-cles.h"
#include "zc-selection.h"
#include "s06-essai.h"


#define N_IMAGES 8
#define DUREE_MS 1500
static char sources[N_IMAGES][600];
static struct zc_selection sel;
static atomic_int lus, finis;

static bool chemin_de(uint64_t cle, char *sortie, size_t n)
{
	if (cle >= N_IMAGES)
		return false;
	snprintf(sortie, n, "%s", sources[cle]);
	return true;
}

static void *rangees(void *graine)
{
	uint64_t x = (uintptr_t)graine * 2654435761u + 1;
	struct timespec t0, t;
	clock_gettime(CLOCK_MONOTONIC, &t0);
	for (;;) {
		clock_gettime(CLOCK_MONOTONIC, &t);
		if ((t.tv_sec - t0.tv_sec) * 1000 + (t.tv_nsec - t0.tv_nsec) / 1000000 > DUREE_MS)
			break;
		x ^= x << 13; x ^= x >> 7; x ^= x << 17;
		int k = (int)(x % (N_IMAGES + 2));     /* deux clés sans fichier */
		zmc_list_lock(true);                    /* comme le fil du cœur qui dessine */
		cairo_surface_t *s = zc_vignette_cle((uint64_t)k, 64, 1);
		if (s) {
			unsigned char *d = cairo_image_surface_get_data(s);
			volatile unsigned char v = d[(cairo_image_surface_get_height(s) / 2) * cairo_image_surface_get_stride(s)];
			(void)v;
			cairo_surface_destroy(s);
			atomic_fetch_add(&lus, 1);
		}
		cairo_surface_t *b = zc_vignette(sources[k % N_IMAGES], 1);   /* par chemin : empruntée */
		if (b) {
			volatile unsigned char v = cairo_image_surface_get_data(b)[0];
			(void)v;
			atomic_fetch_add(&lus, 1);
		}
		volatile bool c = zc_selection_contient(&sel, (uint64_t)k);
		(void)c;
		zmc_list_lock(false);
		sched_yield();                          /* laisser le fil principal prendre le verrou */
	}
	atomic_fetch_add(&finis, 1);
	return NULL;
}

int main(void)
{
	const char *d = dossier_essai();
	for (int i = 0; i < N_IMAGES; i++) {
		snprintf(sources[i], sizeof(sources[i]), "%s/image-%d.png", d, i);
		cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 160, 120);
		cairo_t *cr = cairo_create(s);
		cairo_set_source_rgb(cr, i / 8.0, 0.5, 1 - i / 8.0);
		cairo_paint(cr);
		cairo_destroy(cr);
		cairo_surface_write_to_png(s, sources[i]);
		cairo_surface_destroy(s);
	}
	VRAI(zc_init("essai-concurrence"), "zc_init");
	zc_travail_init();
	zc_vignettes_init(64, 3, NULL);
	zc_vignettes_cles_init(chemin_de, NULL, 2 * 64 * 64 * 4 + 100);   /* deux vignettes en mémoire */
	zc_selection_entrer(&sel);

	pthread_t f[2];
	for (int i = 0; i < 2; i++)
		pthread_create(&f[i], NULL, rangees, (void *)(uintptr_t)(i + 1));
	uint64_t x = 7;
	for (int tour = 0; atomic_load(&finis) < 2 && tour < 100000; tour++) {
		zc_travail_attendre(2);                 /* les arrivées : évictions sous zmc_list_lock */
		x ^= x << 13; x ^= x >> 7; x ^= x << 17;
		zc_selection_basculer(&sel, x % 12);
		if (tour % 50 == 0)
			zc_vignette_cle_retirer(x % N_IMAGES);
		if (tour % 80 == 0)
			zc_vignettes_echecs_oublier();
		if (tour % 120 == 0)
			zc_vignette_retirer(sources[x % N_IMAGES]);
	}
	for (int i = 0; i < 2; i++)
		pthread_join(f[i], NULL);
	for (int i = 0; i < 200 && zc_travail_en_attente(); i++)
		zc_travail_attendre(20);
	VRAI(atomic_load(&finis) == 2, "les deux fils ont fini");
	VRAI(atomic_load(&lus) > 0, "des vignettes lues pendant les évictions (%d)", atomic_load(&lus));
	VRAI(zc_travail_en_attente() == 0, "plus rien en attente");
	zc_selection_liberer(&sel);
	fin_dossier_essai();
	BILAN("test-concurrence");
}

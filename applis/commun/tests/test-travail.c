// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun/tests : le fil de travail. Cent tâches : `faire` sur
 * un autre fil, dans l'ordre, une à la fois ; `fini` sur le fil principal,
 * dans l'ordre, une fois chacune. Annulation (pas encore commencée, en
 * cours, déjà finie), compte des tâches restantes, `fini` NULL, travail sur
 * place sans fil. Sans la boucle du cœur : zc_travail_attendre fait sa part.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <pthread.h>
#include <stdatomic.h>
#include <time.h>
#include <unistd.h>
#include "zc.h"
#include "s06-essai.h"


static pthread_t principal;
static atomic_int en_meme_temps, pire_en_meme_temps, faits;
static int ordre_faire[200], n_faire;   /* écrit par le fil de travail seul */
static int ordre_fini[200], n_fini;     /* écrit par le fil principal seul */
static int sur_fil_principal_faire, ailleurs_fini;
static atomic_int abandons;

static void faire(void *arg)
{
	int i = (int)(intptr_t)arg;
	int n = atomic_fetch_add(&en_meme_temps, 1) + 1;
	if (n > atomic_load(&pire_en_meme_temps))
		atomic_store(&pire_en_meme_temps, n);
	if (pthread_equal(pthread_self(), principal))
		sur_fil_principal_faire++;
	if (i % 10 == 0)
		usleep(1000);
	if (n_faire < 200)
		ordre_faire[n_faire++] = i;
	atomic_fetch_sub(&en_meme_temps, 1);
	atomic_fetch_add(&faits, 1);
}

static void fini(void *arg)
{
	if (!pthread_equal(pthread_self(), principal))
		ailleurs_fini++;
	if (n_fini < 200)
		ordre_fini[n_fini++] = (int)(intptr_t)arg;
}

static void lent(void *arg)
{
	(void)arg;
	usleep(150000);
}

static void abandon(void *arg)
{
	(void)arg;
	atomic_fetch_add(&abandons, 1);
}

static uint32_t ms(void)
{
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return (uint32_t)(t.tv_sec * 1000 + t.tv_nsec / 1000000);
}

/* pomper jusqu'à ce qu'il ne reste rien, au plus 5 s */
static int vider(void)
{
	uint32_t debut = ms();
	int r;
	while ((r = zc_travail_attendre(50)) > 0 && ms() - debut < 5000) {
	}
	return r;
}

int main(void)
{
	principal = pthread_self();

	/* ---- 1. sans fil (init pas encore appelé) : sur place ---- */
	int t0 = zc_travail(faire, fini, (void *)(intptr_t)1000);
	VRAI(t0 > 0 && n_faire == 1 && n_fini == 1 && ordre_fini[0] == 1000, "sans fil : faire et fini sur place");
	VRAI(sur_fil_principal_faire == 1 && zc_travail_en_attente() == 0, "sans fil : rien en attente");
	n_faire = n_fini = 0;
	sur_fil_principal_faire = 0;

	/* ---- 2. cent tâches ---- */
	zc_travail_init();
	zc_travail_init();                  /* deux fois : sans effet */
	int numeros[100];
	for (int i = 0; i < 100; i++)
		numeros[i] = zc_travail(faire, fini, (void *)(intptr_t)i);
	int croissants = 1;
	for (int i = 1; i < 100; i++)
		croissants &= numeros[i] == numeros[i - 1] + 1;
	VRAI(numeros[0] > t0 && croissants, "numéros > 0, croissants");
	VRAI(zc_travail_en_attente() > 0, "des tâches en attente (%d)", zc_travail_en_attente());
	VRAI(vider() == 0, "tout fini en moins de 5 s");
	VRAI(atomic_load(&faits) == 101 && n_faire == 100 && n_fini == 100, "cent faire, cent fini (%d, %d)", n_faire, n_fini);
	int dans_l_ordre = 1;
	for (int i = 0; i < 100; i++)
		dans_l_ordre &= ordre_faire[i] == i && ordre_fini[i] == i;
	VRAI(dans_l_ordre, "dans l'ordre des demandes");
	VRAI(sur_fil_principal_faire == 0, "faire jamais sur le fil principal");
	VRAI(ailleurs_fini == 0, "fini toujours sur le fil principal");
	VRAI(atomic_load(&pire_en_meme_temps) == 1, "une seule tâche à la fois");
	VRAI(zc_travail_attendre(0) == 0, "plus rien en attente");

	/* ---- 3. annuler ---- */
	n_faire = n_fini = 0;
	int lente = zc_travail(lent, NULL, NULL);
	int a = zc_travail(faire, fini, (void *)(intptr_t)1);
	int b = zc_travail(faire, fini, (void *)(intptr_t)2);
	int c = zc_travail(faire, fini, (void *)(intptr_t)3);
	usleep(20000);                      /* la lente a commencé */
	VRAI(zc_travail_en_attente() == 4, "quatre en attente");
	VRAI(!zc_travail_annuler(lente, abandon), "la tâche en cours ne s'annule pas");
	VRAI(zc_travail_annuler(b, abandon) && atomic_load(&abandons) == 1, "une tâche pas commencée s'annule, abandon appelé");
	VRAI(!zc_travail_annuler(b, abandon) && atomic_load(&abandons) == 1, "pas deux fois");
	VRAI(zc_travail_annuler(c, NULL), "la dernière de la file s'annule (sans abandon)");
	VRAI(zc_travail_en_attente() == 2, "deux restent (%d)", zc_travail_en_attente());
	int d = zc_travail(faire, fini, (void *)(intptr_t)4);   /* la file se reforme bien après une annulation en queue */
	VRAI(vider() == 0, "le reste finit");
	VRAI(n_faire == 2 && ordre_faire[0] == 1 && ordre_faire[1] == 4, "faits : 1 et 4 (%d)", n_faire);
	VRAI(n_fini == 2 && ordre_fini[0] == 1 && ordre_fini[1] == 4, "finis : 1 et 4");
	VRAI(!zc_travail_annuler(a, abandon) && !zc_travail_annuler(d, abandon), "une tâche finie ne s'annule pas");
	VRAI(!zc_travail_annuler(0, abandon) && !zc_travail_annuler(-3, abandon) && !zc_travail_annuler(999999, abandon),
		"numéros inconnus");
	VRAI(atomic_load(&abandons) == 1, "abandon une seule fois en tout");

	/* ---- 4. fini NULL, faire NULL ---- */
	int e = zc_travail(lent, NULL, NULL);
	VRAI(e > 0 && vider() == 0, "fini NULL");
	VRAI(zc_travail(NULL, fini, (void *)(intptr_t)7) == 0 && ordre_fini[n_fini - 1] == 7, "faire NULL : fini sur place, numéro 0");

	/* ---- 5. le fil dort quand la file est vide ---- */
	clock_t avant = clock();
	usleep(200000);
	VRAI(clock() - avant < CLOCKS_PER_SEC / 50, "au repos, le fil ne consomme rien");

	BILAN("test-travail");
}

// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis : le jugement des temps des essais de charge (Contacts,
 * Téléphone). Un temps ne se juge qu'au banc natif : sous émulation (la racine
 * arm64 de la construction de l'image, qemu), il est écrit mais ne fait pas
 * échouer l'essai ; seuls les résultats y comptent. Émulé : ZT_EMULE=1, ou un
 * programme arm64 qui tourne sur un processeur x86 (/proc/cpuinfo de l'hôte,
 * vu à travers qemu-user). ZT_EMULE=0 force le jugement.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef CHARGE_TEMPS_H
#define CHARGE_TEMPS_H

#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static inline bool charge_emule(void)
{
	const char *e = getenv("ZT_EMULE");
	if (e && e[0])
		return strcmp(e, "0") != 0;
#if defined(__aarch64__) || defined(__arm__)
	FILE *f = fopen("/proc/cpuinfo", "r");
	char l[256];
	bool x86 = false;
	while (f && !x86 && fgets(l, sizeof(l), f))
		x86 = !strncmp(l, "vendor_id", 9) || strstr(l, "GenuineIntel") || strstr(l, "AuthenticAMD");
	if (f)
		fclose(f);
	return x86;
#else
	return false;
#endif
}

/* Un contrôle de temps : jugé au banc natif, seulement écrit sous émulation. */
#define TEMPS(verifie, vrai, quoi) do { \
	if (!charge_emule()) \
		verifie((vrai), (quoi)); \
	else \
		printf("INFO %s (émulé : temps non jugé)\n", (quoi)); \
} while (0)

#endif

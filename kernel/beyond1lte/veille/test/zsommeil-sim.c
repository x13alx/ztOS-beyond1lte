// SPDX-License-Identifier: GPL-2.0
/*
 * zsommeil-sim : rejoue zsommeil-seq.h sur des registres factices (règle 11,
 * simulation d'abord). Pour scripts/test-zsommeil-b1lte.sh. Écrit pour ztOS
 * beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12.
 *
 * Les alias de la PMU (|0xc000 pose, |0x8000 retire le bit dont on écrit le
 * numéro) et les registres d'effacement de PMU_INTR_GEN (écrire un masque
 * efface ces bits de l'attente) se comportent comme le matériel. Chaque
 * écriture est imprimée « E bloc décalage valeur », puis, avec « etat »,
 * chaque registre touché « R bloc décalage avant après ».
 *
 * zsommeil-sim CP_INT_EN [reel]
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../zsommeil-seq.h"

#define TAILLE 0x10000
static unsigned int reg[ZS_NB_BLOCS][TAILLE / 4], avant[ZS_NB_BLOCS][TAILLE / 4];
static unsigned char touche[ZS_NB_BLOCS][TAILLE / 4];
static const char *nom[] = { "PMU", "INTR", "CPUCL0", "CORE", "TOP" };

static unsigned int lire(void *p, enum zs_bloc b, unsigned int off)
{
	(void)p;
	return reg[b][off / 4];
}

static void ecrire(void *p, enum zs_bloc b, unsigned int off, unsigned int v)
{
	(void)p;
	printf("E %s %04x %08x\n", nom[b], off, v);
	if (b == ZS_PMU && (off & 0xc000) == 0xc000) {
		off &= 0x3fff;
		reg[b][off / 4] |= 1u << v;
	} else if (b == ZS_PMU && (off & 0xc000) == 0x8000) {
		off &= 0x3fff;
		reg[b][off / 4] &= ~(1u << v);
	} else if (b == ZS_INTR && (off & 0xff) == 0xc) {
		reg[b][(off - 4) / 4] &= ~v;	/* l'attente est à +0x8 */
		touche[b][(off - 4) / 4] = 1;
		return;
	} else {
		reg[b][off / 4] = v;
	}
	touche[b][off / 4] = 1;
}

int main(int argc, char **argv)
{
	struct zs_ops o = { .lire = lire, .ecrire = ecrire };
	struct zs_etat s = { .eint_reveil = ZS_EINT_PMIC | ZS_EINT_POWER, .porte_reveil = ZS_PORTE_EINT };
	int reel = argc > 2 && !strcmp(argv[2], "reel");

	/* valeurs de départ reconnaissables : bloc, décalage */
	for (int b = 0; b < ZS_NB_BLOCS; b++)
		for (int i = 0; i < TAILLE / 4; i++)
			reg[b][i] = 0xa5000000u | (unsigned)b << 20 | (unsigned)i;
	reg[ZS_PMU][ZS_CP_INT_EN / 4] = argc > 1 ? strtoul(argv[1], NULL, 0) : 0xf3;
	reg[ZS_PMU][ZS_CL0_CPU0_INT_EN / 4] &= ~(1u << 3);
	reg[ZS_PMU][ZS_SYSTEM_CTRL / 4] |= 1u << 14;
	reg[ZS_PMU][ZS_TOP_OUT / 4] &= ~0x000ffc00u;	/* plots retenus, comme au retour d'un sommeil */
	for (int g = 1; g <= 31; g++) {
		reg[ZS_INTR][ZS_GRP_ATTENTE(g) / 4] = 0xffffffff;	/* tout en attente */
		reg[ZS_INTR][ZS_GRP_EN(g) / 4] = 0;
	}
	reg[ZS_CPUCL0][0x30b4 / 4] = (reg[ZS_CPUCL0][0x30b4 / 4] & ~7u) | 6;
	memcpy(avant, reg, sizeof(reg));

	puts("== armer");
	zs_armer(&o, &s);
	printf("A INFORM %x PORTE %08x PORTE2 %08x MASQUE %08x MASQUE2 %08x STAT %08x %08x CP %08x CL0 %08x GRP2 %08x QCH0 %x\n",
	       reg[ZS_PMU][ZS_CPU_INFORM0 / 4], reg[ZS_PMU][ZS_WAKEUP_INT_EN / 4], reg[ZS_PMU][ZS_WAKEUP2_INT_EN / 4],
	       reg[ZS_PMU][ZS_EINT_MASK / 4], reg[ZS_PMU][ZS_EINT_MASK2 / 4], reg[ZS_PMU][ZS_WAKEUP_STAT / 4],
	       reg[ZS_PMU][ZS_WAKEUP2_STAT / 4], reg[ZS_PMU][ZS_CP_INT_EN / 4], reg[ZS_PMU][ZS_CL0_CPU0_INT_EN / 4],
	       reg[ZS_INTR][ZS_GRP_EN(2) / 4], reg[ZS_CPUCL0][0x30b4 / 4] & 7);
	printf("A QCH_CORE");
	for (unsigned i = 0; i < ZS_NB_QCH; i++)
		printf(" %x", reg[ZS_CORE][zs_qch_core[i] / 4] & 7);
	printf("\nA LPM");
	for (unsigned i = 0; i < ZS_NB_LPM; i++)
		printf(" %08x", reg[ZS_PMU][zs_lpm_regs[i] / 4]);
	puts("");
	puts(reel ? "== désarmer (après un sommeil)" : "== désarmer (réveil précoce, à blanc)");
	zs_desarmer(&o, &s, reel);
	if (reel) {
		puts("== plots (après un sommeil, une fois les bancs de pinctrl réécrits)");
		zs_lacher_plots(&o);
	}
	puts("== état");
	for (int b = 0; b < ZS_NB_BLOCS; b++)
		for (int i = 0; i < TAILLE / 4; i++)
			if (touche[b][i])
				printf("R %s %04x %08x %08x%s\n", nom[b], i * 4, avant[b][i], reg[b][i],
				       avant[b][i] == reg[b][i] ? "" : " CHANGE");
	return 0;
}

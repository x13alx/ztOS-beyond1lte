/* SPDX-License-Identifier: GPL-2.0 */
/*
 * zsommeil-seq.h : la séquence de veille profonde (SYS_SLEEP) de l'Exynos 9820,
 * sans accès direct au matériel : chaque lecture et écriture passe par
 * zs_ops. Le module zsommeil-b1lte.c lui donne les vrais registres ; le banc
 * scripts/test-zsommeil-b1lte.sh lui donne des registres factices et relit
 * chaque écriture (règle 11 : simulation d'abord).
 *
 * 0.6, ligne 11 (docs/versions/06-veille.md, section 3.2, marche P1). Écrit
 * pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12.
 * Valeurs : PMUCAL de Samsung (flexpmu_cal_system_exynos9820.h, enter_sleep,
 * exit_sleep, earlywkup_sleep ; pmucal_lpm_init), relevées dans
 * docs/etudes/etude-veille.md 2.2 et lues chez B0
 * (drivers/soc/samsung/exynos9820-sleep.c, afb7f3a2a), qui les a mises dans
 * son noyau sans les employer chaque jour. Le code est le nôtre.
 *
 * Sources de réveil retenues (comme B0, plus étroit que Samsung, 0x1f6f) :
 * la seule porte EINT (WAKEUP_INT_EN bit 12), et parmi les EINT la touche
 * Power (gpa2-4, bit 20) et le PMIC (gpa0-1, bit 1 : son alarme RTC).
 */
#ifndef ZSOMMEIL_SEQ_H
#define ZSOMMEIL_SEQ_H

enum zs_bloc { ZS_PMU, ZS_INTR, ZS_CPUCL0, ZS_CORE, ZS_TOP, ZS_NB_BLOCS };

/* adresses physiques des blocs (le module les projette) */
#define ZS_PMU_BASE		0x15860000u
#define ZS_INTR_BASE		0x15870000u	/* PMU_INTR_GEN, 8 Kio */
#define ZS_CPUCL0_BASE		0x1d020000u
#define ZS_CORE_BASE		0x1a030000u
#define ZS_TOP_BASE		0x1a240000u

/* PMU */
#define ZS_EINT_MASK		0x060c	/* gpa0..gpa3 : 1 = masqué */
#define ZS_EINT_MASK2		0x061c	/* gpa4 */
#define ZS_CPU_INFORM0		0x0860
#define ZS_CL0_CPU0_INT_EN	0x1044
#define ZS_CP_INT_EN		0x3044
#define ZS_WAKEUP_INT_EN	0x3944
#define ZS_WAKEUP_STAT		0x3950
#define ZS_WAKEUP2_STAT		0x3954
#define ZS_WAKEUP2_INT_EN	0x3964
#define ZS_SYSTEM_CTRL		0x3a10
#define ZS_TOP_OUT		0x3920	/* bits 10 à 19 : rétention des plots */
#define ZS_PLOT_PREMIER		10
#define ZS_PLOT_DERNIER		19
#define ZS_ALIAS_POSE(r)	((r) | 0xc000)	/* écrire le NUMÉRO du bit le pose */
#define ZS_ALIAS_ROMPT(r)	((r) | 0x8000)	/* … ou le retire */
#define ZS_INFORM_SOMMEIL	4
#define ZS_INFORM_RIEN		0
/* PMU_INTR_GEN : groupe n */
#define ZS_GRP_EN(n)		((n) * 0x100)
#define ZS_GRP_ATTENTE(n)	((n) * 0x100 + 0x8)
#define ZS_GRP_EFFACE(n)	((n) * 0x100 + 0xc)

#define ZS_EINT_PMIC		(1u << 1)
#define ZS_EINT_POWER		(1u << 20)
#define ZS_PORTE_EINT		(1u << 12)

struct zs_ops {
	unsigned int (*lire)(void *p, enum zs_bloc b, unsigned int off);
	void (*ecrire)(void *p, enum zs_bloc b, unsigned int off, unsigned int v);
	void *p;
};

/* durées de pmucal_lpm_init : registre, masque, valeur */
static const unsigned int zs_lpm[][3] = {
	{ 0x0a08, 0x00000003, 0x2 },	/* BURNIN_CTRL */
	{ 0x0a08, 0x00ff0000, 0x0 },
	{ 0x0e00, 0xffffffff, 0x7d0 },	/* EXT_REGULATOR_MAIN_DURATION */
	{ 0x0e04, 0xffffffff, 0x528 },	/* EXT_REGULATOR_SUB_DURATION */
	{ 0x0e08, 0xffffffff, 0x8c },	/* EXT_REGULATOR_CPUCL2_DURATION */
	{ 0x0e0c, 0xffffffff, 0x0 },	/* EXT_REGULATOR_G3D_DURATION */
	{ 0x0284, 0xffffffff, 0x66c },	/* TCXO_DURATION3 */
};
static const unsigned int zs_lpm_regs[] = { 0x0a08, 0x0e00, 0x0e04, 0x0e08, 0x0e0c, 0x0284 };
/* Q-channels : CMU_CPUCL0 SCLK à 2, CMU_CORE (PPC/PPMU des clusters) à 4 */
static const unsigned int zs_qch_core[] = { 0x30b4, 0x30b8, 0x30bc, 0x30c0, 0x30e0, 0x30e4, 0x30e8, 0x30ec };
#define ZS_NB_QCH	(sizeof(zs_qch_core) / sizeof(zs_qch_core[0]))
#define ZS_NB_LPM	(sizeof(zs_lpm_regs) / sizeof(zs_lpm_regs[0]))

struct zs_etat {
	unsigned int eint_reveil;	/* EINT qui réveillent (1 = réveille) */
	unsigned int porte_reveil;	/* WAKEUP_INT_EN pendant le sommeil */
	unsigned int lpm[ZS_NB_LPM], qch0, qch[ZS_NB_QCH], dpu[2], cp_int_en;
	unsigned int stat, stat2;	/* WAKEUP_STAT lus au retour */
};

static inline unsigned int zs_l(const struct zs_ops *o, enum zs_bloc b, unsigned int off)
{
	return o->lire(o->p, b, off);
}

static inline void zs_e(const struct zs_ops *o, enum zs_bloc b, unsigned int off, unsigned int v)
{
	o->ecrire(o->p, b, off, v);
}

static inline void zs_rmw(const struct zs_ops *o, enum zs_bloc b, unsigned int off, unsigned int m, unsigned int v)
{
	zs_e(o, b, off, (zs_l(o, b, off) & ~m) | (v & m));
}

/* CLEAR_PEND de la PMUCAL : efface ce qui attend (dans m) d'un groupe */
static inline void zs_efface(const struct zs_ops *o, unsigned int grp, unsigned int m)
{
	zs_e(o, ZS_INTR, ZS_GRP_EFFACE(grp), zs_l(o, ZS_INTR, ZS_GRP_ATTENTE(grp)) & m);
}

/* armer : ce que la PMUCAL fait avant l'appel au micrologiciel */
static inline void zs_armer(const struct zs_ops *o, struct zs_etat *s)
{
	unsigned int i;

	/* durées de reprise (pmucal_lpm_init), gardées pour être remises */
	for (i = 0; i < ZS_NB_LPM; i++)
		s->lpm[i] = zs_l(o, ZS_PMU, zs_lpm_regs[i]);
	for (i = 0; i < sizeof(zs_lpm) / sizeof(zs_lpm[0]); i++)
		zs_rmw(o, ZS_PMU, zs_lpm[i][0], zs_lpm[i][1], zs_lpm[i][2]);
	/* EARLY_WAKEUP_DPU CTRL et DEST, remis tels quels à la sortie */
	s->dpu[0] = zs_l(o, ZS_TOP, 0x0884);
	s->dpu[1] = zs_l(o, ZS_TOP, 0x08a0);
	/* sources de réveil, neuves à chaque sommeil */
	zs_e(o, ZS_PMU, ZS_WAKEUP_STAT, 0);
	zs_e(o, ZS_PMU, ZS_WAKEUP2_STAT, 0);
	zs_e(o, ZS_PMU, ZS_EINT_MASK, ~s->eint_reveil);
	zs_e(o, ZS_PMU, ZS_EINT_MASK2, ~0u);
	zs_e(o, ZS_PMU, ZS_WAKEUP_INT_EN, s->porte_reveil);
	zs_e(o, ZS_PMU, ZS_WAKEUP2_INT_EN, 0);
	/* l'indice SOMMEIL pour l'APM */
	zs_e(o, ZS_PMU, ZS_CPU_INFORM0, ZS_INFORM_SOMMEIL);
	/* enter_sleep */
	s->cp_int_en = zs_l(o, ZS_PMU, ZS_CP_INT_EN);
	zs_e(o, ZS_PMU, ZS_ALIAS_POSE(ZS_CP_INT_EN), 6);
	zs_rmw(o, ZS_INTR, ZS_GRP_EN(2), 1u, 1u);
	zs_efface(o, 1, 1u);
	zs_rmw(o, ZS_PMU, ZS_CL0_CPU0_INT_EN, 1u << 3, 1u << 3);
	s->qch0 = zs_l(o, ZS_CPUCL0, 0x30b4);
	zs_rmw(o, ZS_CPUCL0, 0x30b4, 0x7, 2);
	for (i = 0; i < ZS_NB_QCH; i++) {
		s->qch[i] = zs_l(o, ZS_CORE, zs_qch_core[i]);
		zs_rmw(o, ZS_CORE, zs_qch_core[i], 0x7, 4);
	}
}

/* désarmer : exit_sleep (reel = 1, la puce a dormi) ou earlywkup_sleep */
static inline void zs_desarmer(const struct zs_ops *o, struct zs_etat *s, int reel)
{
	unsigned int i;

	s->stat = zs_l(o, ZS_PMU, ZS_WAKEUP_STAT);
	s->stat2 = zs_l(o, ZS_PMU, ZS_WAKEUP2_STAT);
	if (!(s->cp_int_en & (1u << 6)))
		zs_e(o, ZS_PMU, ZS_ALIAS_ROMPT(ZS_CP_INT_EN), 6);
	zs_e(o, ZS_PMU, ZS_WAKEUP_INT_EN, 0);
	zs_e(o, ZS_PMU, ZS_WAKEUP2_INT_EN, 0);
	zs_efface(o, 26, 1u << 6);
	zs_efface(o, 27, ~0u);
	zs_efface(o, 31, ~0u);
	zs_rmw(o, ZS_INTR, ZS_GRP_EN(2), 1u, 0);
	zs_efface(o, reel ? 2 : 1, 1u);
	zs_rmw(o, ZS_PMU, ZS_CL0_CPU0_INT_EN, 1u << 3, 0);
	zs_e(o, ZS_CPUCL0, 0x30b4, s->qch0);
	for (i = 0; i < ZS_NB_QCH; i++)
		zs_e(o, ZS_CORE, zs_qch_core[i], s->qch[i]);
	zs_e(o, ZS_TOP, 0x0884, s->dpu[0]);
	zs_e(o, ZS_TOP, 0x08a0, s->dpu[1]);
	if (!reel) {
		zs_rmw(o, ZS_PMU, ZS_SYSTEM_CTRL, 1u << 14, 0);
		zs_efface(o, 4, 1u);
	}
	zs_e(o, ZS_PMU, ZS_CPU_INFORM0, ZS_INFORM_RIEN);
	for (i = 0; i < ZS_NB_LPM; i++)
		zs_e(o, ZS_PMU, zs_lpm_regs[i], s->lpm[i]);
}

/*
 * Après un VRAI sommeil seulement (dernières lignes d'exit_sleep de la
 * PMUCAL) : lâcher la rétention des plots, TOP_OUT bits 10 à 19, un bit à la
 * fois par l'alias. Tant que ce n'est pas fait, chaque plot d'un bloc qui a
 * perdu son alimentation garde le niveau qu'il avait à l'endormissement. À
 * faire APRÈS que pinctrl a réécrit ses bancs (chez B0 : dans ->finish, après
 * dpm_resume_early ; drivers/soc/samsung/exynos9820-sleep.c, sleep_finish),
 * jamais après un réveil précoce ni après s2idle. Relu chez B0 le 2026-12-14
 * (shell 12, lot 3) : cette étape manquait à notre séquence du 2026-12-12.
 */
static inline void zs_lacher_plots(const struct zs_ops *o)
{
	unsigned int bit;

	for (bit = ZS_PLOT_PREMIER; bit <= ZS_PLOT_DERNIER; bit++)
		zs_e(o, ZS_PMU, ZS_ALIAS_POSE(ZS_TOP_OUT), bit);
}

#endif

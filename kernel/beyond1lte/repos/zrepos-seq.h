/* SPDX-License-Identifier: GPL-2.0 */
/*
 * zrepos-seq.h: the register sequences of zrepos-b1lte (C2 only), shared by
 * the module and by scripts/test-repos-b1lte.sh, which compiles this very file
 * with the PC's gcc against a model of the registers. The includer provides:
 *
 *   u32  zr_rd(enum zr_blk b, u32 off);
 *   void zr_wr(enum zr_blk b, u32 off, u32 v);   checks zr_ecriture_permise
 *   int  zr_attend(enum zr_blk b, u32 off, u32 bit);  0 once the bit is set
 *
 * and the types u32, u64, s64 and ETIME.
 *
 * Values, all from Samsung Electronics' GPL kernel for the G97x (a412cfa):
 *   drivers/soc/samsung/cal-if/exynos9820/flexpmu_cal_cpu_exynos9820.h
 *     (the !ACPM_FRAMEWORK tables): core0N_off / core0N_on, PMU 0x15860000,
 *     BID 0x15870000, CLUSTERx_CPUy_INT_EN bit 3, GRP1/GRP2 offsets
 *   .../flexpmu_cal_powermode_exynos9820.h: CPU_INFORM 0x0860 + 4 * core
 *   .../flexpmu_cal_define_exynos9820.h: CPU_INFORM_C2 = 1
 * and from this phone's device tree (releves/06-live.dts l.7594-7611): MCT
 * at 0x10040000, size 0x800. MCT global registers as upstream's
 * exynos_mct.c and beyondx's zrn-idle-bx.c (b05e159) use them.
 *
 * Written for ztOS beyond1lte, 2026-12-06 (docs/etudes/etude-repos.md, section 5),
 * from beyondx's power/idle/beyondx/zrn-idle-bx.c (b05e159, GPL-2.0):
 * core_off, core_on, bid_guard, zrn_core, zrn_bc_set_next, without SICD,
 * CPD, hotplug or the G1 alarm.
 */
#ifndef ZREPOS_SEQ_H
#define ZREPOS_SEQ_H

enum zr_blk { ZR_PMU, ZR_BID, ZR_MCT };

static u32 zr_rd(enum zr_blk b, u32 off);
static void zr_wr(enum zr_blk b, u32 off, u32 v);
static int zr_attend(enum zr_blk b, u32 off, u32 bit);

#define ZR_PMU_PHYS		0x15860000UL
#define ZR_BID_PHYS		0x15870000UL
#define ZR_MCT_PHYS		0x10040000UL
#define ZR_PMU_TAILLE		0x2000	/* up to the last STATUS / INT_EN, 0x15c4 */
#define ZR_BID_TAILLE		0x1000
#define ZR_MCT_TAILLE		0x800

#define ZR_BIT(n)		(1U << (n))

/* PMU */
#define ZR_INFORM(c)		(0x0860 + 4 * (c))
#define ZR_INFORM_C2		1
#define ZR_INT_EN_BIT		ZR_BIT(3)
static const u32 zr_int_en[8] = { 0x1044, 0x10c4, 0x1144, 0x11c4, 0x1344, 0x13c4, 0x1544, 0x15c4 };
static const u32 zr_status[8] = { 0x1004, 0x1084, 0x1104, 0x1184, 0x1304, 0x1384, 0x1504, 0x1584 };
/* BID */
#define ZR_GRP1_PEND		0x0108
#define ZR_GRP1_CLEAR		0x010c
#define ZR_GRP2_ENABLE		0x0200
#define ZR_GRP2_PEND		0x0208
#define ZR_GRP2_CLEAR		0x020c
/* MCT, global timer */
#define ZR_MCT_G_CNT_L		0x100
#define ZR_MCT_G_CNT_U		0x104
#define ZR_MCT_G_COMP0_L	0x200
#define ZR_MCT_G_COMP0_U	0x204
#define ZR_MCT_G_TCON		0x240
#define ZR_MCT_G_INT_CSTAT	0x244
#define ZR_MCT_G_INT_ENB	0x248
#define ZR_MCT_G_WSTAT		0x24c
#define ZR_TCON_COMP0_EN	ZR_BIT(0)
#define ZR_TCON_START		ZR_BIT(8)
#define ZR_WSTAT_COMP0_L	ZR_BIT(0)
#define ZR_WSTAT_COMP0_U	ZR_BIT(1)
#define ZR_WSTAT_TCON		ZR_BIT(16)

/*
 * The only registers this module may ever write (docs/etudes/etude-repos.md 4, R0):
 * PMU CPU_INFORM 0x860-0x87c and the eight INT_EN; BID GRP1_CLEAR,
 * GRP2_ENABLE, GRP2_CLEAR; MCT COMP0_L/U, TCON, INT_CSTAT, INT_ENB, WSTAT.
 * Anything else is refused by zr_wr, in dry=1 as in dry=0.
 */
static int zr_ecriture_permise(enum zr_blk b, u32 off)
{
	unsigned int c;

	switch (b) {
	case ZR_PMU:
		for (c = 0; c < 8; c++)
			if (off == ZR_INFORM(c) || off == zr_int_en[c])
				return 1;
		return 0;
	case ZR_BID:
		return off == ZR_GRP1_CLEAR || off == ZR_GRP2_ENABLE || off == ZR_GRP2_CLEAR;
	case ZR_MCT:
		return off == ZR_MCT_G_COMP0_L || off == ZR_MCT_G_COMP0_U ||
		       off == ZR_MCT_G_TCON || off == ZR_MCT_G_INT_CSTAT ||
		       off == ZR_MCT_G_INT_ENB || off == ZR_MCT_G_WSTAT;
	}
	return 0;
}

/*
 * The PMU's core number from the MPIDR. The A55s and A75s share one DSU and
 * report MT=1 with the core in Aff1 (0..5); the M4s (MIDR implementer 0x53,
 * Samsung) report Aff1 1, Aff0 0..1 and are PMU cores 6 and 7
 * (zrn-idle-bx.c, zrn_core).
 */
static unsigned int zr_core(u64 mpidr, unsigned int implementer)
{
	if (implementer == 0x53)
		return 6 + (unsigned int)(mpidr & 0xff);
	return (unsigned int)((mpidr >> 8) & 0xff);
}

/* the read back makes the write land before the lock goes (BX, 2026-10-18) */
static void zr_rmw(enum zr_blk b, u32 off, u32 masque, u32 valeur)
{
	zr_wr(b, off, (zr_rd(b, off) & ~masque) | valeur);
	(void)zr_rd(b, off);
}

/*
 * GRP2 enable bits of the cores still down (bas), found cleared: put back.
 * Returns the bits put back (BX's bid_lost_bits).
 */
static u32 zr_bid_garde(u32 bas, u32 sauf)
{
	u32 veut = bas & 0xff & ~sauf;
	u32 en = zr_rd(ZR_BID, ZR_GRP2_ENABLE);

	if (veut & ~en) {
		zr_wr(ZR_BID, ZR_GRP2_ENABLE, en | veut);
		(void)zr_rd(ZR_BID, ZR_GRP2_ENABLE);
		return veut & ~en;
	}
	return 0;
}

/*
 * Before C2, Samsung's core0N_off with CPU_INFORM first (exynos-powermode's
 * order): INFORM = C2; GRP2_INTR_BID_ENABLE |= bit; GRP1 pending bit and
 * bit + 8 cleared only if pending; INT_EN bit 3 = 1. bas: the other cores
 * down in C2 now. Returns the GRP2 bits the guard put back.
 */
static u32 zr_coeur_eteint(unsigned int c, u32 bas)
{
	u32 bit = ZR_BIT(c), bit8 = ZR_BIT(c + 8);

	zr_wr(ZR_PMU, ZR_INFORM(c), ZR_INFORM_C2);
	(void)zr_rd(ZR_PMU, ZR_INFORM(c));
	zr_rmw(ZR_BID, ZR_GRP2_ENABLE, bit, bit);
	if (zr_rd(ZR_BID, ZR_GRP1_PEND) & bit)
		zr_wr(ZR_BID, ZR_GRP1_CLEAR, bit);
	if (zr_rd(ZR_BID, ZR_GRP1_PEND) & bit8)
		zr_wr(ZR_BID, ZR_GRP1_CLEAR, bit8);
	zr_rmw(ZR_PMU, zr_int_en[c], ZR_INT_EN_BIT, ZR_INT_EN_BIT);
	return zr_bid_garde(bas, bit);
}

/* After C2, core0N_on: INFORM = 0; GRP2 enable off; GRP2 pending cleared; INT_EN off */
static u32 zr_coeur_allume(unsigned int c, u32 bas)
{
	u32 bit = ZR_BIT(c);

	zr_wr(ZR_PMU, ZR_INFORM(c), 0);
	(void)zr_rd(ZR_PMU, ZR_INFORM(c));
	zr_rmw(ZR_BID, ZR_GRP2_ENABLE, bit, 0);
	if (zr_rd(ZR_BID, ZR_GRP2_PEND) & bit)
		zr_wr(ZR_BID, ZR_GRP2_CLEAR, bit);
	zr_rmw(ZR_PMU, zr_int_en[c], ZR_INT_EN_BIT, 0);
	return zr_bid_garde(bas, bit);
}

/* ---- MCT global comparator 0, the broadcast timer ---- */

/* the write status bit clears on a 1; -1 if it never came (100 us) */
static int zr_mct_wr(u32 v, u32 off, u32 wbit)
{
	int r;

	zr_wr(ZR_MCT, off, v);
	r = zr_attend(ZR_MCT, ZR_MCT_G_WSTAT, wbit);
	zr_wr(ZR_MCT, ZR_MCT_G_WSTAT, wbit);
	return r;
}

static u64 zr_mct_compte(void)
{
	u32 hi, hi2, lo;

	hi = zr_rd(ZR_MCT, ZR_MCT_G_CNT_U);
	for (;;) {
		lo = zr_rd(ZR_MCT, ZR_MCT_G_CNT_L);
		hi2 = zr_rd(ZR_MCT, ZR_MCT_G_CNT_U);
		if (hi == hi2)
			return ((u64)hi << 32) | lo;
		hi = hi2;
	}
}

static int zr_mct_arret(void)
{
	u32 tcon = zr_rd(ZR_MCT, ZR_MCT_G_TCON);

	zr_wr(ZR_MCT, ZR_MCT_G_INT_ENB, zr_rd(ZR_MCT, ZR_MCT_G_INT_ENB) & ~1U);
	return zr_mct_wr(tcon & ~ZR_TCON_COMP0_EN, ZR_MCT_G_TCON, ZR_WSTAT_TCON);
}

/*
 * Arm comparator 0 cycles from now. The MCT compares for equality: if the
 * count is already past the target once armed, the event never comes, so
 * stop the comparator and return -ETIME (the clockevent core retries with a
 * bigger delta). *ecrit_mal: number of writes whose status never came.
 */
static int zr_mct_arme(u64 cycles, unsigned int *ecrit_mal)
{
	u64 cible = zr_mct_compte() + cycles;
	u32 tcon = zr_rd(ZR_MCT, ZR_MCT_G_TCON);
	int m = 0;

	zr_wr(ZR_MCT, ZR_MCT_G_INT_CSTAT, 1);
	tcon &= ~ZR_TCON_COMP0_EN;
	m += !!zr_mct_wr(tcon, ZR_MCT_G_TCON, ZR_WSTAT_TCON);
	m += !!zr_mct_wr((u32)cible, ZR_MCT_G_COMP0_L, ZR_WSTAT_COMP0_L);
	m += !!zr_mct_wr((u32)(cible >> 32), ZR_MCT_G_COMP0_U, ZR_WSTAT_COMP0_U);
	zr_wr(ZR_MCT, ZR_MCT_G_INT_ENB, zr_rd(ZR_MCT, ZR_MCT_G_INT_ENB) | 1U);
	tcon |= ZR_TCON_COMP0_EN;
	m += !!zr_mct_wr(tcon, ZR_MCT_G_TCON, ZR_WSTAT_TCON);
	if (ecrit_mal)
		*ecrit_mal += m;
	if ((s64)(zr_mct_compte() - cible) >= 0) {
		zr_mct_arret();
		return -ETIME;
	}
	return 0;
}

#endif

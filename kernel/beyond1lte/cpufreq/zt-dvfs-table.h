/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * Galaxy S10 (beyond1lte), ztOS 0.6: the DVFS tables of the Exynos 9820, as
 * the APM firmware publishes them, and the PLL rate. Pure functions, no
 * kernel API: the same file runs in our cpufreq driver
 * (zt_cpufreq_exynos9820.c) and on the PC in scripts/sim-socle-w8.sh, like
 * kernel/beyond1lte/repos/zrepos-seq.h. Nothing here writes anything.
 *
 * Our code. The layout is the one our own zacpm-b1lte.sh has read on this
 * phone since ztOS 0.5 (kernel/beyond1lte/zacpm-b1lte.sh, "DVFS", functions
 * dv_fvmap, dv_pll_khz, dv_permis), with the same refusals:
 *   - fvmap: in the APM SRAM at 0x29000 (0x1ec00 + 0xa400); a 24-byte header
 *     per DVFS domain (Samsung, LineageOS android_kernel_samsung_exynos9820
 *     a412cfaf8, drivers/soc/samsung/cal-if/fvmap.h l.7-21): num_of_lv in
 *     byte 1, init_lv in byte 8, o_ratevolt in bytes 20-21; then num_of_lv
 *     pairs {kHz, uV} at fvmap + o_ratevolt, highest rate first;
 *   - PLL_CON0: bit 31 PLL on, M bits 25:16, P bits 13:8, S bits 2:0,
 *     f = 26 MHz * M / (P << S) (Samsung cmucal-sfr.c; docs/etudes/
 *     etude-dvfs.md 3.2).
 *
 * Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic),
 * 2026-12-14.
 */
#ifndef ZT_DVFS_TABLE_H
#define ZT_DVFS_TABLE_H

#define ZT_DVFS_FVMAP_HDR	24	/* bytes per domain */
#define ZT_DVFS_MAX_LV		32
#define ZT_DVFS_UV_MIN		300000
#define ZT_DVFS_UV_MAX		1500000
#define ZT_DVFS_FIN_KHZ		26000

/* flags of one level */
#define ZT_DVFS_LV_BOOST	1	/* above the default ceiling */

struct zt_dvfs_levels {
	unsigned int n;			/* levels kept, lowest first */
	unsigned int khz[ZT_DVFS_MAX_LV];
	unsigned int flags[ZT_DVFS_MAX_LV];
	unsigned int n_fw;		/* levels in the firmware table */
	unsigned int init_khz;		/* the firmware's init level */
};

/* one 32-bit word of the fvmap, at byte offset off (multiple of 4) */
typedef unsigned int (*zt_dvfs_rd)(void *ctx, unsigned int off);

/* PLL_CON0 to kHz; 0 when the PLL is off or the value makes no sense */
static inline unsigned int zt_dvfs_pll_khz(unsigned int con0)
{
	unsigned int m = (con0 >> 16) & 0x3ff, p = (con0 >> 8) & 0x3f, s = con0 & 7;

	if (!(con0 >> 31) || !p || !m)
		return 0;
	return ZT_DVFS_FIN_KHZ * m / (p << s);
}

/*
 * Read one domain of the fvmap and keep the levels between floor and max
 * (kHz, both included), lowest first; a kept level above ceiling gets
 * ZT_DVFS_LV_BOOST. size is the number of readable bytes of the fvmap.
 * Returns 0, or a negative reason, the table being then unusable:
 *   -1 header out of the mapped area     -2 header makes no sense
 *   -3 table out of the mapped area      -4 a level makes no sense
 *   -5 no level between floor and max    -6 floor, ceiling and max disagree
 *   -7 the ceiling is not a level
 */
static inline int zt_dvfs_read(zt_dvfs_rd rd, void *ctx, unsigned int size,
			       unsigned int domain, unsigned int floor,
			       unsigned int ceiling, unsigned int max,
			       struct zt_dvfs_levels *out)
{
	unsigned int h = ZT_DVFS_FVMAP_HDR * domain, nlv, ilv, orv, k, f, uv;
	unsigned int prev = 0, kept[ZT_DVFS_MAX_LV], nk = 0, have_ceiling = 0;

	out->n = 0;
	out->n_fw = 0;
	out->init_khz = 0;
	if (!floor || floor > ceiling || ceiling > max)
		return -6;
	if (size < ZT_DVFS_FVMAP_HDR || h > size - ZT_DVFS_FVMAP_HDR)
		return -1;
	nlv = (rd(ctx, h) >> 8) & 0xff;
	ilv = rd(ctx, h + 8) & 0xff;
	orv = rd(ctx, h + 20) & 0xffff;
	if (nlv < 1 || nlv > ZT_DVFS_MAX_LV || ilv >= nlv || (orv & 3))
		return -2;
	if (orv > size || 8 * nlv > size - orv)
		return -3;
	for (k = 0; k < nlv; k++) {
		f = rd(ctx, orv + 8 * k);
		uv = rd(ctx, orv + 8 * k + 4);
		/* highest first, strictly decreasing, a plausible voltage */
		if (!f || (k && f >= prev) || uv < ZT_DVFS_UV_MIN || uv > ZT_DVFS_UV_MAX)
			return -4;
		if (k == ilv)
			out->init_khz = f;
		if (f >= floor && f <= max)
			kept[nk++] = f;
		if (f == ceiling)
			have_ceiling = 1;
		prev = f;
	}
	out->n_fw = nlv;
	if (!nk)
		return -5;
	if (!have_ceiling)
		return -7;
	for (k = 0; k < nk; k++) {
		out->khz[k] = kept[nk - 1 - k];
		out->flags[k] = out->khz[k] > ceiling ? ZT_DVFS_LV_BOOST : 0;
	}
	out->n = nk;
	return 0;
}

/* index of khz in the kept levels, or -1 */
static inline int zt_dvfs_index(const struct zt_dvfs_levels *lv, unsigned int khz)
{
	unsigned int k;

	for (k = 0; k < lv->n; k++)
		if (lv->khz[k] == khz)
			return (int)k;
	return -1;
}

#endif

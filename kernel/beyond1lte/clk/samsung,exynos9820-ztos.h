/* SPDX-License-Identifier: (GPL-2.0-only OR BSD-2-Clause) */
/*
 * Galaxy S10 (beyond1lte), ztOS: clock numbers of our Exynos 9820 clock
 * driver (kernel/beyond1lte/clk/clk-exynos9820-ztos.c, docs/versions/
 * 06-socle.md, step S2). Our own numbering: only the clocks a driver of ours
 * uses are declared, block by block, with their first user.
 *
 * Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic),
 * 2026-12-12.
 */
#ifndef _DT_BINDINGS_CLOCK_SAMSUNG_EXYNOS9820_ZTOS_H
#define _DT_BINDINGS_CLOCK_SAMSUNG_EXYNOS9820_ZTOS_H

/* CMU_APM (0x15800000) */
#define ZCLK_APM_MOUT_BUS_USER		1
#define ZCLK_APM_MOUT_RCO_USER		2
#define ZCLK_APM_MOUT_DLL_USER		3
#define ZCLK_APM_MOUT_BUS		4
#define ZCLK_APM_DOUT_BUS		5
#define ZCLK_APM_MAILBOX_AP_PCLK	6	/* first user: the ACPM mailbox (S1) */
#define ZCLK_APM_NR			7

/* CMU_CMU, the camera sensor clocks CIS_CLKn (index = n ; 06-camera.md 3.1.1,
 * kernel/beyond1lte/clk/zt_cis_exynos9820.c) */
#define ZT_CIS_CLK0			0	/* main sensor (and tele, shared) */
#define ZT_CIS_CLK1			1	/* front sensor */
#define ZT_CIS_CLK3			3	/* ultra wide sensor */

#endif

// SPDX-License-Identifier: GPL-2.0-only
/*
 * Galaxy S10 (beyond1lte), ztOS: Exynos 9820 clocks, block by block
 * (docs/versions/06-socle.md, step S2). First block: CMU_APM, for the clock
 * of the AP-to-APM mailbox that the mainline ACPM driver needs (S1).
 *
 * Our code, on the Samsung clock framework of Linux 7.3.7
 * (drivers/clk/samsung/clk.c, clk-exynos-arm64.c). The framework is built in
 * only (COMMON_CLK_SAMSUNG and EXYNOS_ARM64_COMMON_CLK are bool, nothing is
 * exported, every function is __init): this driver is built in, like
 * clk-exynos850.c, and installed by scripts/patch-clk-exynos9820-ztos.py.
 *
 * THE PROBE WRITES NOTHING. On purpose, the CMU info below has:
 *   - no clk_name: exynos_arm64_enable_bus_clk() enables no parent;
 *   - no clk_regs and no option_offset: exynos_arm64_init_clocks() writes no
 *     gate (it would otherwise set bit 20 and clear bit 28 of each gate it
 *     lists, clk-exynos-arm64.c) and no option register; no register cache
 *     for suspend either;
 *   - no auto_clock_gate: samsung_en_dyn_root_clk_gating() returns at once
 *     (no DRCG write to the sysreg);
 *   - muxes and the divider READ ONLY (CLK_MUX_READ_ONLY,
 *     CLK_DIVIDER_READ_ONLY): Linux never switches the APM's bus; the APM
 *     firmware runs from this block.
 * Registering a mux, a divider or a gate only reads its register. The only
 * write this block can ever do is the mailbox gate (bit 21 of 0x205c), when
 * its user enables or disables it: W3 of 06-socle.md section 4. With
 * clk_ignore_unused on our fixed command line (CONFIG_CMDLINE), the clock
 * core never turns an unused gate off.
 *
 * Only what has a user is declared (06-socle.md 2.5): the path from the
 * oscillators to the mailbox gate. The other APM gates (interconnect,
 * SPEEDY, INTMEM, watchdog...) belong to the APM firmware and stay unknown
 * to Linux.
 *
 * Values, Samsung (LineageOS android_kernel_samsung_exynos9820 a412cfaf8,
 * drivers/soc/samsung/cal-if/exynos9820/):
 *   cmucal-sfr.c l.17 (CMU_APM at 0x15800000), l.89, 187, 189, 191, 350, 512
 *   (offsets), l.2836 (MUX_CLK_APM_BUS select, bits 1:0), l.3130, 3133,
 *   3136 (the three *_USER selects, bit 4), l.3377 (DIV_CLK_APM_BUS
 *   ratio, bits 2:0), l.3859-3861 (mailbox gate: CG_VAL bit 21, MANUAL
 *   bit 20, automatic gating bit 28);
 *   cmucal-node.c l.158-162, 652-663 (parents), l.2787-2790 (OSCCLK_RCO_APM,
 *   CLK_RCO_APM 49.152 MHz, CLK_DLL_DCO 360 MHz).
 * Cross-checked with pulpoff/linux-beyond0lte e4852ec3,
 * drivers/clk/samsung/clk-exynos9820.c l.1585-1700: same offsets and fields;
 * B0 names the first parent of APM_BUS_USER "oscclk" (26 MHz), Samsung
 * OSCCLK_RCO_APM (49.152 MHz); we follow Samsung. The second parent comes
 * from CMU_TOP (dout_cmu_apm_bus), not declared yet: if S0 finds that input
 * selected, the mux stays an orphan until CMU_TOP is written (no write
 * either way).
 *
 * Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic),
 * 2026-12-12.
 */

#include <linux/clk-provider.h>
#include <linux/mod_devicetable.h>
#include <linux/of.h>
#include <linux/platform_device.h>

#include <dt-bindings/clock/samsung,exynos9820-ztos.h>

#include "clk.h"
#include "clk-exynos-arm64.h"

/* ---- CMU_APM (0x15800000) ---- */

#define APM_PLL_CON0_MUX_BUS_USER	0x0100
#define APM_PLL_CON0_MUX_RCO_USER	0x0120
#define APM_PLL_CON0_MUX_DLL_USER	0x0140
#define APM_CLK_CON_MUX_BUS		0x100c
#define APM_CLK_CON_DIV_BUS		0x180c
#define APM_CLK_CON_GAT_MAILBOX_AP	0x205c

#define APM_RCO_HZ			49152000
#define APM_DLL_DCO_HZ			360000000

static const struct samsung_fixed_rate_clock apm_fixed_clks[] __initconst = {
	FRATE(0, "zapm_oscclk_rco", NULL, 0, APM_RCO_HZ),
	FRATE(0, "zapm_clk_rco", NULL, 0, APM_RCO_HZ),
	FRATE(0, "zapm_dll_dco", NULL, 0, APM_DLL_DCO_HZ),
};

PNAME(zapm_bus_user_p) = { "zapm_oscclk_rco", "dout_cmu_apm_bus" };
PNAME(zapm_rco_user_p) = { "zapm_oscclk_rco", "zapm_clk_rco" };
PNAME(zapm_dll_user_p) = { "zapm_oscclk_rco", "zapm_dll_dco" };
PNAME(zapm_bus_p) = { "zapm_mout_rco_user", "zapm_mout_bus_user",
		      "zapm_mout_dll_user", "zapm_mout_rco_user" };

static const struct samsung_mux_clock apm_mux_clks[] __initconst = {
	MUX_F(ZCLK_APM_MOUT_BUS_USER, "zapm_mout_bus_user", zapm_bus_user_p,
	      APM_PLL_CON0_MUX_BUS_USER, 4, 1, 0, CLK_MUX_READ_ONLY),
	MUX_F(ZCLK_APM_MOUT_RCO_USER, "zapm_mout_rco_user", zapm_rco_user_p,
	      APM_PLL_CON0_MUX_RCO_USER, 4, 1, 0, CLK_MUX_READ_ONLY),
	MUX_F(ZCLK_APM_MOUT_DLL_USER, "zapm_mout_dll_user", zapm_dll_user_p,
	      APM_PLL_CON0_MUX_DLL_USER, 4, 1, 0, CLK_MUX_READ_ONLY),
	MUX_F(ZCLK_APM_MOUT_BUS, "zapm_mout_bus", zapm_bus_p,
	      APM_CLK_CON_MUX_BUS, 0, 2, 0, CLK_MUX_READ_ONLY),
};

static const struct samsung_div_clock apm_div_clks[] __initconst = {
	DIV_F(ZCLK_APM_DOUT_BUS, "zapm_dout_bus", "zapm_mout_bus",
	      APM_CLK_CON_DIV_BUS, 0, 3, 0, CLK_DIVIDER_READ_ONLY),
};

static const struct samsung_gate_clock apm_gate_clks[] __initconst = {
	/* user: mailbox@15900000 (ACPM, S1); write W3 */
	GATE(ZCLK_APM_MAILBOX_AP_PCLK, "zapm_gout_mailbox_ap_pclk",
	     "zapm_dout_bus", APM_CLK_CON_GAT_MAILBOX_AP, 21,
	     CLK_IGNORE_UNUSED, 0),
};

static const struct samsung_cmu_info apm_cmu_info __initconst = {
	.mux_clks		= apm_mux_clks,
	.nr_mux_clks		= ARRAY_SIZE(apm_mux_clks),
	.div_clks		= apm_div_clks,
	.nr_div_clks		= ARRAY_SIZE(apm_div_clks),
	.gate_clks		= apm_gate_clks,
	.nr_gate_clks		= ARRAY_SIZE(apm_gate_clks),
	.fixed_clks		= apm_fixed_clks,
	.nr_fixed_clks		= ARRAY_SIZE(apm_fixed_clks),
	.nr_clk_ids		= ZCLK_APM_NR,
	/* no clk_name, clk_regs, option_offset, auto_clock_gate: see above */
};

/* ---- the driver ---- */

static int __init exynos9820_ztos_cmu_probe(struct platform_device *pdev)
{
	const struct samsung_cmu_info *info;
	struct device *dev = &pdev->dev;

	info = of_device_get_match_data(dev);
	exynos_arm64_register_cmu(dev, dev->of_node, info);
	dev_info(dev, "ztos: CMU registered, no register written\n");

	return 0;
}

static const struct of_device_id exynos9820_ztos_cmu_of_match[] = {
	{
		.compatible = "samsung,exynos9820-cmu-apm",
		.data = &apm_cmu_info,
	},
	{ }
};

static struct platform_driver exynos9820_ztos_cmu_driver __refdata = {
	.driver	= {
		.name = "exynos9820-ztos-cmu",
		.of_match_table = exynos9820_ztos_cmu_of_match,
		.suppress_bind_attrs = true,
	},
	.probe = exynos9820_ztos_cmu_probe,
};

static int __init exynos9820_ztos_cmu_init(void)
{
	return platform_driver_register(&exynos9820_ztos_cmu_driver);
}
core_initcall(exynos9820_ztos_cmu_init);

// SPDX-License-Identifier: GPL-2.0-only
/*
 * Galaxy S10 (beyond1lte), ztOS 0.6: the camera sensor clocks CIS_CLK0,
 * CIS_CLK1 and CIS_CLK3 of CMU_CMU (0x1a240000), for the camera line (shell
 * 12). The contract is docs/versions/06-camera.md, section 3.1.1; this
 * provider does that and nothing more (docs/versions/06-socle.md section 27).
 *
 * Our code. Read before writing: Samsung a412cfaf8 (the stock ROM)
 * drivers/soc/samsung/cal-if/exynos9820/cmucal-sfr.c (the CIS_CLKn mux,
 * divider and Q-channel registers, l.2044-2048 for the Q-channels),
 * cmucal-node.c l.360-363 (the two parents: OSCCLK 26 MHz, PLL_SHARED2_DIV2
 * 400 MHz), cal-if/ra.c ra_set_qch() (the Q-channel bits); the camera line's
 * own cam-avant-b1lte (its write of 0x1 -> 0x6 on CIS_CLK1's Q-channel,
 * essai camera-essai-quater, conform on 2026-12-06), and OM's
 * s10-cis-clock.c l.39-60 as cited by the contract.
 *
 * What it does, per output:
 *   - enable (atomic, under a spinlock): read the Q-channel, keep the value,
 *     write bit 0 = 0 (software control), bit 1 = 1 (request), bit 2 = 1
 *     (ignore power management), the other bits unchanged;
 *   - disable: write back the kept value;
 *   - recalc_rate: mux bit 0 (0 = OSCCLK 26 MHz, 1 = PLL_SHARED2_DIV2
 *     400 MHz) and divider bits 4:0 (/ n + 1), READ ONLY.
 * Never: set_rate, round_rate or determine_rate, set_parent; no write at
 * probe; the gates (0x1a2420xx) are not touched; CLK_IGNORE_UNUSED, so the
 * clock core never closes an output S-Boot left open.
 *
 * Born off: a module, blacklisted, loaded by zsocle-b1lte with the witness
 * /var/lib/ztos/socle.on (piece "cmu"). Without it the camera drivers wait
 * (probe deferred): they never write the CMU themselves.
 *
 * Indices (#clock-cells = <1>): the n of CIS_CLKn, dt-bindings
 * samsung,exynos9820-ztos.h (ZT_CIS_CLK0, ZT_CIS_CLK1, ZT_CIS_CLK3).
 *
 * Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic),
 * 2026-12-14.
 */

#include <linux/clk-provider.h>
#include <linux/io.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/spinlock.h>

#define ZT_CMU_SIZE		0x4000
#define ZT_OSC_HZ		26000000UL	/* OSCCLK */
#define ZT_SHARED2_DIV2_HZ	400000000UL	/* cmucal-node.c l.360-363 */
#define ZT_MUX_SEL		BIT(0)
#define ZT_DIV_MASK		0x1f
#define ZT_QCH_HW		BIT(0)	/* 1: hardware control */
#define ZT_QCH_REQ		BIT(1)
#define ZT_QCH_IGNORE		BIT(2)
#define ZT_NR_CIS		4	/* indices 0 to 3; 2 is not provided */

struct zt_cis_desc {
	const char *name;
	u32 mux, div, qch;	/* offsets in CMU_CMU */
};

/* the contract's table (06-camera.md 3.1, SAM cmucal-sfr.c) */
static const struct zt_cis_desc zt_cis[ZT_NR_CIS] = {
	[0] = { "zt-cis-clk0", 0x1010, 0x180c, 0x3008 },
	[1] = { "zt-cis-clk1", 0x1014, 0x1810, 0x300c },
	[3] = { "zt-cis-clk3", 0x101c, 0x1818, 0x3014 },
};

struct zt_cis_clk {
	struct clk_hw hw;
	void __iomem *base;
	const struct zt_cis_desc *d;
	spinlock_t *lock;
	u32 kept;
	bool on;
};

#define to_zt_cis(_hw) container_of(_hw, struct zt_cis_clk, hw)

static int zt_cis_enable(struct clk_hw *hw)
{
	struct zt_cis_clk *c = to_zt_cis(hw);
	unsigned long f;
	u32 v;

	spin_lock_irqsave(c->lock, f);
	v = readl(c->base + c->d->qch);
	c->kept = v;
	c->on = true;
	writel((v & ~ZT_QCH_HW) | ZT_QCH_REQ | ZT_QCH_IGNORE, c->base + c->d->qch);
	spin_unlock_irqrestore(c->lock, f);
	return 0;
}

static void zt_cis_disable(struct clk_hw *hw)
{
	struct zt_cis_clk *c = to_zt_cis(hw);
	unsigned long f;

	spin_lock_irqsave(c->lock, f);
	if (c->on) {
		writel(c->kept, c->base + c->d->qch);
		c->on = false;
	}
	spin_unlock_irqrestore(c->lock, f);
}

static unsigned long zt_cis_recalc_rate(struct clk_hw *hw, unsigned long parent)
{
	struct zt_cis_clk *c = to_zt_cis(hw);
	unsigned long src = readl(c->base + c->d->mux) & ZT_MUX_SEL ? ZT_SHARED2_DIV2_HZ : ZT_OSC_HZ;

	return src / ((readl(c->base + c->d->div) & ZT_DIV_MASK) + 1);
}

static const struct clk_ops zt_cis_ops = {
	.enable		= zt_cis_enable,
	.disable	= zt_cis_disable,
	.recalc_rate	= zt_cis_recalc_rate,
};

static DEFINE_SPINLOCK(zt_cis_lock);

static int zt_cis_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct clk_hw_onecell_data *data;
	struct resource *res;
	void __iomem *base;
	unsigned int i;
	int ret;

	res = platform_get_resource(pdev, IORESOURCE_MEM, 0);
	if (!res || res->start != 0x1a240000 || resource_size(res) < ZT_CMU_SIZE)
		return dev_err_probe(dev, -EINVAL, "reg: CMU_CMU 0x1a240000, 0x%x bytes expected\n", ZT_CMU_SIZE);
	/* not devm_ioremap_resource: the region stays open to /dev/mem readers */
	base = devm_ioremap(dev, res->start, ZT_CMU_SIZE);
	if (!base)
		return -ENOMEM;
	data = devm_kzalloc(dev, struct_size(data, hws, ZT_NR_CIS), GFP_KERNEL);
	if (!data)
		return -ENOMEM;
	data->num = ZT_NR_CIS;
	for (i = 0; i < ZT_NR_CIS; i++) {
		struct clk_init_data init = {
			.ops = &zt_cis_ops,
			.flags = CLK_IGNORE_UNUSED,	/* no parent: the rate is read */
		};
		struct zt_cis_clk *c;

		if (!zt_cis[i].name) {
			data->hws[i] = ERR_PTR(-ENOENT);
			continue;
		}
		c = devm_kzalloc(dev, sizeof(*c), GFP_KERNEL);
		if (!c)
			return -ENOMEM;
		c->base = base;
		c->d = &zt_cis[i];
		c->lock = &zt_cis_lock;
		init.name = zt_cis[i].name;
		c->hw.init = &init;
		ret = devm_clk_hw_register(dev, &c->hw);
		if (ret)
			return dev_err_probe(dev, ret, "%s not registered\n", init.name);
		data->hws[i] = &c->hw;
		dev_info(dev, "%s: %lu Hz, Q-channel 0x%08x (read only at probe)\n", init.name,
			 zt_cis_recalc_rate(&c->hw, 0), readl(base + zt_cis[i].qch));
	}
	return devm_of_clk_add_hw_provider(dev, of_clk_hw_onecell_get, data);
}

static const struct of_device_id zt_cis_of_match[] = {
	{ .compatible = "ztos,exynos9820-cis-clk" },
	{ }
};
MODULE_DEVICE_TABLE(of, zt_cis_of_match);

static struct platform_driver zt_cis_driver = {
	.driver = {
		.name = "zt-cis-exynos9820",
		.of_match_table = zt_cis_of_match,
		.suppress_bind_attrs = true,
	},
	.probe = zt_cis_probe,
};
module_platform_driver(zt_cis_driver);

MODULE_DESCRIPTION("Exynos 9820 camera sensor clocks CIS_CLKn, Q-channel only (ztOS, Galaxy S10)");
MODULE_LICENSE("GPL");

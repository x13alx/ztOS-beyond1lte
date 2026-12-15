// SPDX-License-Identifier: GPL-2.0-only
/*
 * Galaxy S10 (beyond1lte), ztOS 0.6: CPU frequency scaling of the Exynos
 * 9820 by the kernel, through the APM firmware (ACPM). Step S6 of the socle
 * (docs/versions/06-socle.md section 19, docs/etudes/
 * etude-06-socle-securite.md 1.1). It takes the place of the zgov-b1lte loop
 * (one process per request, every second) and gives the thermal core a
 * cooling device.
 *
 * Our code. What it does is what our zacpm-b1lte.sh has done on this phone
 * since ztOS 0.5.1, moved into the kernel:
 *   - the levels are read in the firmware's own table (fvmap, in the APM
 *     SRAM), never copied from another phone: zt-dvfs-table.h;
 *   - a request is one ACPM message on channel 0, {domain, kHz, FREQ_REQ 0,
 *     0}: the firmware picks the voltage, NO VOLTAGE IS EVER SENT. Word 3 is
 *     0 (Samsung, a412cfaf8 cal-if/acpm_dvfs.c l.23-46, and us), not the
 *     kernel time mainline sends for the Pixel 6: scripts/
 *     patch-acpm-exynos9820.py gives the 9820 its own set_rate. Never
 *     SET_INIT_FREQ (it hung the APM on the S10 5G), never MARGIN_REQ,
 *     never FREQ_GET (broken on the 9820);
 *   - domains: cpucl0 2 (little), cpucl1 3 (mid), cpucl2 4 (big): Samsung
 *     cal-if/exynos9820/acpm_dvfs_exynos9820.h, the same as pulpoff/
 *     linux-beyond0lte e4852ec3 drivers/clk/samsung/clk-acpm.c;
 *   - the rate at start is READ on the cluster's PLL, never requested. If
 *     that rate is not a level of the table, the driver refuses to start
 *     rather than ask for another one;
 *   - after a request the PLL is read back (parameter relire, on by
 *     default), as zacpm-b1lte does: a request the PLL does not confirm is
 *     reported and fails.
 *
 * Bounds, from the device tree (per cluster): no request below the floor or
 * above ztos,max-khz, levels outside are not even in the table. Levels above
 * the default ceiling (the level S-Boot leaves, the "Standard" ceiling of
 * zgov-b1lte) are boost levels: unreachable until
 * /sys/devices/system/cpu/cpufreq/boost is set (the Performance mode).
 *
 * BORN OFF, twice:
 *   - the module is blacklisted and loaded only by zsocle-b1lte with the
 *     witness /var/lib/ztos/socle.on, after the kernel has taken the ACPM;
 *   - parameter ecrire, 0 by default: nothing is sent, the request is only
 *     logged and the driver answers as if it had been done (a dry run on the
 *     phone: table, PLL reads, governor, cooling, without one write).
 *
 * Models read in full before writing: Linux 7.3.7 drivers/clk/samsung/
 * clk-acpm.c, drivers/firmware/samsung/exynos-acpm.c and exynos-acpm-dvfs.c;
 * B0's clk-acpm.c (rate kept in memory, no FREQ_GET); Samsung's
 * cal-if/acpm_dvfs.c and the frequency path of drivers/cpufreq/exynos-acme.c
 * (set_freq, scale, init).
 *
 * Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic),
 * 2026-12-14.
 */

#include <linux/cpu.h>
#include <linux/cpufreq.h>
#include <linux/cpumask.h>
#include <linux/delay.h>
#include <linux/firmware/samsung/exynos-acpm-protocol.h>
#include <linux/io.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/of_address.h>
#include <linux/platform_device.h>
#include <linux/units.h>

#include "zt-dvfs-table.h"

#define ZT_MAX_CLUSTERS		3
#define ZT_LATENCY_NS		(2 * NSEC_PER_MSEC)	/* request, then the read back */

/*
 * 0644: the session of the socle (docs/versions/06-seance-socle.md) loads
 * with 0, pins the frequency to the level already running, then sets 1
 * by sysfs (root only), without reloading. Default and boot value: 0.
 */
static bool ecrire;
static int zt_ecrire_set(const char *val, const struct kernel_param *kp);
static const struct kernel_param_ops zt_ecrire_ops = {
	.set = zt_ecrire_set,
	.get = param_get_bool,
};
module_param_cb(ecrire, &zt_ecrire_ops, &ecrire, 0644);
MODULE_PARM_DESC(ecrire, "1: send the frequency requests to the APM (default 0: dry run)");

static bool relire = true;
module_param(relire, bool, 0644);
MODULE_PARM_DESC(relire, "read the PLL back after each request (default 1)");

struct zt_cluster {
	const char *name;
	u32 domain, floor, ceiling, max;
	cpumask_t cpus;
	void __iomem *pll;	/* PLL_CON0 */
	void __iomem *pll_mux;	/* optional: bit 0 set means pll_alt runs */
	void __iomem *pll_alt;
	struct zt_dvfs_levels lv;
	struct cpufreq_frequency_table tbl[ZT_DVFS_MAX_LV + 1];
	unsigned int cur;	/* kHz */
};

struct zt_cpufreq {
	struct device *dev;
	struct acpm_handle *handle;
	u32 chan;
	void __iomem *fvmap;
	unsigned int n;
	struct zt_cluster cl[ZT_MAX_CLUSTERS];
};

static struct zt_cpufreq *zt;	/* one instance: one SoC */

static unsigned int zt_fvmap_rd(void *ctx, unsigned int off)
{
	return readl(ctx + off);
}

/* the cluster's rate, read on the PLL that drives it; 0 if unreadable */
static unsigned int zt_pll_khz(const struct zt_cluster *c)
{
	void __iomem *r = c->pll;

	if (c->pll_mux && (readl(c->pll_mux) & 1))
		r = c->pll_alt;
	return zt_dvfs_pll_khz(readl(r));
}

static struct zt_cluster *zt_cluster_of(unsigned int cpu)
{
	unsigned int i;

	for (i = 0; zt && i < zt->n; i++)
		if (cpumask_test_cpu(cpu, &zt->cl[i].cpus))
			return &zt->cl[i];
	return NULL;
}

static int zt_init(struct cpufreq_policy *policy)
{
	struct zt_cluster *c = zt_cluster_of(policy->cpu);

	if (!c)
		return -ENODEV;
	cpumask_copy(policy->cpus, &c->cpus);
	policy->driver_data = c;
	policy->freq_table = c->tbl;
	policy->cpuinfo.transition_latency = ZT_LATENCY_NS;
	policy->dvfs_possible_from_any_cpu = true;
	policy->cur = c->cur;
	return 0;
}

static unsigned int zt_get(unsigned int cpu)
{
	struct zt_cluster *c = zt_cluster_of(cpu);

	return c ? c->cur : 0;
}

/* one request to the APM, then the PLL read back; c->cur follows the PLL */
static int zt_envoyer(struct zt_cluster *c, unsigned int khz)
{
	unsigned int got, d;
	int ret;

	ret = zt->handle->ops->dvfs.set_rate(zt->handle, zt->chan, c->domain,
					     (unsigned long)khz * HZ_PER_KHZ);
	if (ret) {
		dev_err_ratelimited(zt->dev, "%s: request of %u kHz failed: %d\n",
				    c->name, khz, ret);
		return ret;
	}
	if (relire) {
		usleep_range(1000, 1200);
		got = zt_pll_khz(c);
		d = got > khz ? got - khz : khz - got;
		if (d * 100 > khz) {
			dev_err_ratelimited(zt->dev,
					    "%s: asked %u kHz, the PLL says %u kHz\n",
					    c->name, khz, got);
			if (zt_dvfs_index(&c->lv, got) >= 0)
				c->cur = got;
			return -EIO;
		}
	}
	c->cur = khz;
	return 0;
}

static int zt_target_index(struct cpufreq_policy *policy, unsigned int index)
{
	struct zt_cluster *c = policy->driver_data;
	unsigned int khz = c->tbl[index].frequency;

	/* the table only holds levels between floor and max; checked again */
	if (khz < c->floor || khz > c->max || zt_dvfs_index(&c->lv, khz) < 0)
		return -EINVAL;
	if (!READ_ONCE(ecrire)) {
		dev_dbg(zt->dev, "%s: dry run, would ask %u kHz (domain %u)\n",
			c->name, khz, c->domain);
		c->cur = khz;
		return 0;
	}
	return zt_envoyer(c, khz);
}

/*
 * ecrire 0 -> 1 (the session, by sysfs): in dry run, c->cur is the level the
 * governor asked, not the PLL. The cpufreq core never asks again a level
 * equal to policy->cur: without this, a cooling limit equal to the simulated
 * level would never reach the chip. Each cluster whose PLL differs gets its
 * c->cur sent now, under the policy's lock (review of shell 13, defect 3).
 */
static void zt_resync(void)
{
	unsigned int i;

	for (i = 0; zt && i < zt->n; i++) {
		struct zt_cluster *c = &zt->cl[i];
		struct cpufreq_policy *policy = cpufreq_cpu_get(cpumask_first(&c->cpus));
		unsigned int pll;

		if (!policy)
			continue;
		down_write(&policy->rwsem);
		pll = zt_pll_khz(c);
		if (pll != c->cur) {
			dev_info(zt->dev, "%s: ecrire=1, PLL %u kHz, kernel %u kHz: %u kHz sent\n",
				 c->name, pll, c->cur, c->cur);
			zt_envoyer(c, c->cur);
		}
		up_write(&policy->rwsem);
		cpufreq_cpu_put(policy);
	}
}

static int zt_ecrire_set(const char *val, const struct kernel_param *kp)
{
	bool avant = READ_ONCE(ecrire);
	int r = param_set_bool(val, kp);

	if (!r && !avant && READ_ONCE(ecrire))
		zt_resync();
	return r;
}

static struct cpufreq_driver zt_driver = {
	.name		= "zt-exynos9820",
	.flags		= CPUFREQ_IS_COOLING_DEV,
	.init		= zt_init,
	.verify		= cpufreq_generic_frequency_table_verify,
	.target_index	= zt_target_index,
	.get		= zt_get,
	.set_boost	= cpufreq_boost_set_sw,
};

static void __iomem *zt_map_word(struct device *dev, struct device_node *np,
				 const char *prop, bool optional)
{
	void __iomem *p;
	u32 a;

	if (of_property_read_u32(np, prop, &a))
		return optional ? NULL : ERR_PTR(-EINVAL);
	if (a & 3)
		return ERR_PTR(-EINVAL);
	p = devm_ioremap(dev, a, 4);
	return p ? p : ERR_PTR(-ENOMEM);
}

static int zt_cluster_parse(struct device *dev, struct device_node *np,
			    struct zt_cluster *c, unsigned int fvsize)
{
	struct device_node *cn;
	unsigned int k;
	int i, n, cpu, ret;

	c->name = np->name;
	if (of_property_read_u32(np, "ztos,domain", &c->domain) ||
	    of_property_read_u32(np, "ztos,floor-khz", &c->floor) ||
	    of_property_read_u32(np, "ztos,ceiling-khz", &c->ceiling) ||
	    of_property_read_u32(np, "ztos,max-khz", &c->max))
		return dev_err_probe(dev, -EINVAL, "%s: domain or bounds missing\n", c->name);

	n = of_count_phandle_with_args(np, "cpus", NULL);
	if (n < 1)
		return dev_err_probe(dev, -EINVAL, "%s: no cpus\n", c->name);
	for (i = 0; i < n; i++) {
		cn = of_parse_phandle(np, "cpus", i);
		cpu = of_cpu_node_to_id(cn);
		of_node_put(cn);
		if (cpu < 0)
			return dev_err_probe(dev, -EINVAL, "%s: cpu %d unknown\n", c->name, i);
		cpumask_set_cpu(cpu, &c->cpus);
	}

	c->pll = zt_map_word(dev, np, "ztos,pll", false);
	c->pll_mux = zt_map_word(dev, np, "ztos,pll-mux", true);
	c->pll_alt = zt_map_word(dev, np, "ztos,pll-alt", true);
	if (IS_ERR(c->pll) || IS_ERR(c->pll_mux) || IS_ERR(c->pll_alt) ||
	    (!c->pll_mux != !c->pll_alt))
		return dev_err_probe(dev, -EINVAL, "%s: PLL registers\n", c->name);

	ret = zt_dvfs_read(zt_fvmap_rd, zt->fvmap, fvsize, c->domain, c->floor,
			   c->ceiling, c->max, &c->lv);
	if (ret)
		return dev_err_probe(dev, -EINVAL,
				     "%s: firmware table refused (reason %d), nothing is asked\n",
				     c->name, ret);
	for (k = 0; k < c->lv.n; k++) {
		c->tbl[k].driver_data = k;
		c->tbl[k].frequency = c->lv.khz[k];
		c->tbl[k].flags = (c->lv.flags[k] & ZT_DVFS_LV_BOOST) ? CPUFREQ_BOOST_FREQ : 0;
	}
	c->tbl[k].frequency = CPUFREQ_TABLE_END;

	c->cur = zt_pll_khz(c);
	if (zt_dvfs_index(&c->lv, c->cur) < 0)
		return dev_err_probe(dev, -EINVAL,
				     "%s: the PLL runs at %u kHz, not a level between %u and %u: nothing is asked\n",
				     c->name, c->cur, c->floor, c->max);
	dev_info(dev, "%s: domain %u, %u of %u firmware levels kept (%u to %u kHz, ceiling %u), now %u kHz\n",
		 c->name, c->domain, c->lv.n, c->lv.n_fw, c->lv.khz[0],
		 c->lv.khz[c->lv.n - 1], c->ceiling, c->cur);
	return 0;
}

static int zt_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct device_node *np = dev->of_node, *sram;
	struct resource res;
	unsigned int i, j;
	u32 fvoff;
	int ret;

	if (zt)
		return -EBUSY;
	if (!dev->parent || !dev->parent->of_node)
		return -ENODEV;
	zt = devm_kzalloc(dev, sizeof(*zt), GFP_KERNEL);
	if (!zt)
		return -ENOMEM;
	zt->dev = dev;

	ret = -EINVAL;
	if (of_property_read_u32(np, "ztos,acpm-channel", &zt->chan) ||
	    of_property_read_u32(np, "ztos,fvmap", &fvoff) || (fvoff & 3)) {
		dev_err(dev, "channel or fvmap offset missing\n");
		goto out;
	}

	zt->handle = devm_acpm_get_by_node(dev, dev->parent->of_node);
	if (IS_ERR(zt->handle)) {
		ret = dev_err_probe(dev, PTR_ERR(zt->handle), "no ACPM handle\n");
		goto out;
	}

	/* the firmware table: read only, the tail of the APM SRAM */
	sram = of_parse_phandle(dev->parent->of_node, "shmem", 0);
	ret = of_address_to_resource(sram, 0, &res);
	of_node_put(sram);
	if (ret || fvoff + ZT_DVFS_FVMAP_HDR > resource_size(&res)) {
		ret = dev_err_probe(dev, -EINVAL, "APM SRAM or fvmap offset\n");
		goto out;
	}
	zt->fvmap = devm_ioremap(dev, res.start + fvoff, resource_size(&res) - fvoff);
	if (!zt->fvmap) {
		ret = -ENOMEM;
		goto out;
	}

	for_each_available_child_of_node_scoped(np, child) {
		if (zt->n == ZT_MAX_CLUSTERS) {
			ret = dev_err_probe(dev, -EINVAL, "more than %d clusters\n", ZT_MAX_CLUSTERS);
			goto out;
		}
		ret = zt_cluster_parse(dev, child, &zt->cl[zt->n],
				       resource_size(&res) - fvoff);
		if (ret)
			goto out;
		zt->n++;
	}
	ret = -EINVAL;
	if (!zt->n) {
		dev_err(dev, "no cluster\n");
		goto out;
	}
	for (i = 0; i < zt->n; i++)
		for (j = i + 1; j < zt->n; j++)
			if (cpumask_intersects(&zt->cl[i].cpus, &zt->cl[j].cpus) ||
			    zt->cl[i].domain == zt->cl[j].domain) {
				dev_err(dev, "two clusters share a cpu or a domain\n");
				goto out;
			}

	dev_info(dev, "ACPM channel %u, %s\n", zt->chan,
		 ecrire ? "requests are SENT (ecrire=1)" : "dry run, nothing is sent (ecrire=0)");
	ret = cpufreq_register_driver(&zt_driver);
	if (ret)
		dev_err_probe(dev, ret, "cpufreq refused the driver\n");
out:
	if (ret)
		zt = NULL;
	return ret;
}

static void zt_remove(struct platform_device *pdev)
{
	cpufreq_unregister_driver(&zt_driver);
	zt = NULL;
}

static const struct of_device_id zt_of_match[] = {
	{ .compatible = "ztos,exynos9820-cpufreq" },
	{ }
};
MODULE_DEVICE_TABLE(of, zt_of_match);

static struct platform_driver zt_platform_driver = {
	.driver	= {
		.name = "zt-cpufreq-exynos9820",
		.of_match_table = zt_of_match,
	},
	.probe = zt_probe,
	.remove = zt_remove,
};
module_platform_driver(zt_platform_driver);

MODULE_DESCRIPTION("Exynos 9820 CPU frequency scaling through the APM (ztOS, Galaxy S10)");
MODULE_LICENSE("GPL");

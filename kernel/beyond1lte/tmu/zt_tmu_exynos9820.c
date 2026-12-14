// SPDX-License-Identifier: GPL-2.0-only
/*
 * TMU of the Exynos 9820, READ ONLY (ztOS, Galaxy S10 beyond1lte).
 *
 * Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic),
 * 2026-12-13 (lot « BOOT de sécurité », docs/etudes/etude-surchauffe.md,
 * point 4). Our own code; the register layout and the conversion are those
 * of Samsung's driver, read in full first:
 *   Samsung a412cfaf8, drivers/thermal/samsung/exynos_tmu.c
 *     l.129-153   registers of the 9820: TRIMINFO(s) = s * 4,
 *                 CURRENT_TEMP1_0 = 0x84, two 9-bit codes per word, shift 16;
 *     l.445-478   calibration: TRIMINFO(0) bit 23 = two-point trimming,
 *                 TRIMINFO(s) bits 8:0 = code at 25 C, bits 17:9 = at 85 C,
 *                 a zero code replaced by samsung,tmu_efuse_value;
 *     l.373-400   code -> degrees, clamped to 10..125 (tmu.h);
 *     l.1209-1225 the direct read of every sensor (all_temp_show).
 *   beyondx b05e159, kernel/beyondx/zthermal.sh: the same reads by devmem,
 *     in service on the same SoC since October 2026 (and ours since the 0.4,
 *     kernel/beyond1lte/zthermal.sh, SUB block only when its clock gate
 *     reads like the TOP one: docs/etudes/gpu-etude.md 3.4).
 *   The zones (blocks, sensor masks, names, ids) are those of the original
 *   ROM's device tree (releves/06-live.dts l.13505-13621).
 *
 * What it does: maps the two TMU blocks (TOP 0x10090000, SUB 0x100a0000)
 * and the two clock-gate words of CMU_PERIS (0x10022048 SUB, 0x1002204c
 * TOP), reads the calibration once, and gives the thermal core one sensor
 * per zone (#thermal-sensor-cells = <1>, cell = ROM id): the hottest of the
 * zone's sensors. Trips, polling and the critical shutdown are in the DT
 * (exynos9820-beyond1lte-tmu.dtsi) and the core.
 *
 * What it never does: write. No register of the TMU (no threshold, no
 * interrupt enable, no TRIP_EN), no clock, no APM message. Samsung's
 * hardware thresholds (exynos98X0_tmu_initialize) and the reads through the
 * APM (exynos_acpm_tmu_set_read_temp) are left out on purpose: writing the
 * TMU follows rule 11 (simulation first, then x13alx's agreement). Without
 * interrupts the zones are polled.
 *
 * A reading above 125 C is taken as a fault of the sensor, not as heat:
 * four loaded big cores climb ~3 C/s (zthermal's header), so with a 1 s
 * poll the 115 C critical trip is always crossed first. Such a reading is
 * skipped (rate-limited warning); a zone with no valid sensor returns -EIO
 * and the core keeps its last temperature. Samsung clamps instead; a clamp
 * to 125 would turn one bad code into a shutdown.
 */

#include <linux/bits.h>
#include <linux/io.h>
#include <linux/limits.h>
#include <linux/minmax.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/thermal.h>

#define ZT_TMU_TRIMINFO(s)	((s) * 4)
#define ZT_TMU_CALIB_TWO_POINT	BIT(23)
#define ZT_TMU_CODE_MASK	0x1ff
#define ZT_TMU_TRIM85_SHIFT	9
#define ZT_TMU_CURRENT_TEMP(s)	(0x84 + ((s) / 2) * 4)
#define ZT_TMU_TEMP_SHIFT(s)	(((s) % 2) * 16)
#define ZT_TMU_NR_SENSORS	16
/* samsung,tmu_first_point_trim, _second_point_trim, _efuse_value (06-live.dts) */
#define ZT_TMU_FIRST_TRIM	25
#define ZT_TMU_SECOND_TRIM	85
#define ZT_TMU_EFUSE		0x37
/* EXYNOS_MIN_TEMP, EXYNOS_MAX_TEMP (Samsung include/soc/samsung/tmu.h) */
#define ZT_TMU_MIN_TEMP		10
#define ZT_TMU_MAX_TEMP		125

enum { ZT_TOP, ZT_SUB, ZT_NR_BLOCKS };

struct zt_tmu_zone_desc {
	const char *name;
	unsigned int block;
	u16 sensors;
};

/* index = the cell of thermal-sensors = the ROM's "id" */
static const struct zt_tmu_zone_desc zt_tmu_zones[] = {
	{ "BIG",    ZT_TOP, 0x7c0 },	/* BIG@10090000, sensors 6-10 */
	{ "MID",    ZT_TOP, 0x020 },	/* MID@10090000, sensor 5 */
	{ "LITTLE", ZT_TOP, 0x010 },	/* LITTLE@10090000, sensor 4 */
	{ "G3D",    ZT_SUB, 0x21e },	/* G3D@100A0000, sensors 1-4, 9 */
	{ "ISP",    ZT_SUB, 0x100 },	/* ISP@100A0000, sensor 8 */
};

struct zt_tmu_block {
	void __iomem *base;
	bool readable;
	bool two_point;
	u16 c25[ZT_TMU_NR_SENSORS];
	u16 c85[ZT_TMU_NR_SENSORS];
};

struct zt_tmu {
	struct device *dev;
	struct zt_tmu_block block[ZT_NR_BLOCKS];
};

struct zt_tmu_zone {
	struct zt_tmu *tmu;
	const struct zt_tmu_zone_desc *desc;
};

static void zt_tmu_calibrate(struct zt_tmu_block *b, u16 sensors)
{
	unsigned int s;
	u32 t;

	b->two_point = readl(b->base + ZT_TMU_TRIMINFO(0)) & ZT_TMU_CALIB_TWO_POINT;
	for (s = 0; s < ZT_TMU_NR_SENSORS; s++) {
		if (!(sensors & BIT(s)))
			continue;
		t = readl(b->base + ZT_TMU_TRIMINFO(s));
		b->c25[s] = t & ZT_TMU_CODE_MASK;
		b->c85[s] = (t >> ZT_TMU_TRIM85_SHIFT) & ZT_TMU_CODE_MASK;
		if (!b->c25[s])
			b->c25[s] = ZT_TMU_EFUSE & ZT_TMU_CODE_MASK;
		if (!b->c85[s])
			b->c85[s] = (ZT_TMU_EFUSE >> ZT_TMU_TRIM85_SHIFT) & ZT_TMU_CODE_MASK;
	}
}

/* whole degrees; two-point only with a usable slope (else one-point) */
static int zt_tmu_code_to_temp(const struct zt_tmu_block *b, unsigned int s, int code)
{
	int c25 = b->c25[s], c85 = b->c85[s];

	if (b->two_point && c85 > c25)
		return (code - c25) * (ZT_TMU_SECOND_TRIM - ZT_TMU_FIRST_TRIM) /
			(c85 - c25) + ZT_TMU_FIRST_TRIM;
	return code - c25 + ZT_TMU_FIRST_TRIM;
}

/* the hottest valid sensor of the zone, in whole degrees */
static int zt_tmu_zone_read(struct zt_tmu_zone *z, int *deg)
{
	const struct zt_tmu_block *b = &z->tmu->block[z->desc->block];
	unsigned int s;
	int code, t, best = INT_MIN;

	for (s = 0; s < ZT_TMU_NR_SENSORS; s++) {
		if (!(z->desc->sensors & BIT(s)))
			continue;
		code = (readl(b->base + ZT_TMU_CURRENT_TEMP(s)) >> ZT_TMU_TEMP_SHIFT(s)) &
			ZT_TMU_CODE_MASK;
		t = zt_tmu_code_to_temp(b, s, code);
		if (t > ZT_TMU_MAX_TEMP) {
			dev_warn_ratelimited(z->tmu->dev,
					     "%s: sensor %u code 0x%03x = %d C skipped (above %d C: sensor fault)\n",
					     z->desc->name, s, code, t, ZT_TMU_MAX_TEMP);
			continue;
		}
		best = max(best, max(t, ZT_TMU_MIN_TEMP));
	}
	if (best == INT_MIN)
		return -EIO;
	*deg = best;
	return 0;
}

static int zt_tmu_get_temp(struct thermal_zone_device *tz, int *temp)
{
	struct zt_tmu_zone *z = thermal_zone_device_priv(tz);
	int deg, ret;

	ret = zt_tmu_zone_read(z, &deg);
	if (ret)
		return ret;
	*temp = deg * 1000;
	return 0;
}

static const struct thermal_zone_device_ops zt_tmu_ops = {
	.get_temp = zt_tmu_get_temp,
};

static int zt_tmu_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	static const char * const names[ZT_NR_BLOCKS] = { "top", "sub" };
	void __iomem *gates;
	struct zt_tmu *tmu;
	struct resource *res;
	unsigned int i, nb = 0;
	u32 gate_sub, gate_top;
	u16 used[ZT_NR_BLOCKS] = { 0, 0 };

	tmu = devm_kzalloc(dev, sizeof(*tmu), GFP_KERNEL);
	if (!tmu)
		return -ENOMEM;
	tmu->dev = dev;

	/*
	 * devm_ioremap, not devm_ioremap_resource: no busy region, so that
	 * /dev/mem stays open to zthermal, ztemp and zgpu-b1lte (which read
	 * the same words), as for our RTC node.
	 */
	for (i = 0; i < ZT_NR_BLOCKS; i++) {
		res = platform_get_resource_byname(pdev, IORESOURCE_MEM, names[i]);
		if (!res)
			return dev_err_probe(dev, -EINVAL, "no \"%s\" reg\n", names[i]);
		tmu->block[i].base = devm_ioremap(dev, res->start, resource_size(res));
		if (!tmu->block[i].base)
			return -ENOMEM;
	}
	res = platform_get_resource_byname(pdev, IORESOURCE_MEM, "portes");
	if (!res || resource_size(res) < 8)
		return dev_err_probe(dev, -EINVAL, "no \"portes\" reg (8 bytes)\n");
	gates = devm_ioremap(dev, res->start, 8);
	if (!gates)
		return -ENOMEM;

	/* zthermal's rule: TOP always; SUB only if its gate reads like TOP's */
	gate_sub = readl(gates);
	gate_top = readl(gates + 4);
	tmu->block[ZT_TOP].readable = true;
	tmu->block[ZT_SUB].readable = gate_sub == gate_top;
	if (!tmu->block[ZT_SUB].readable)
		dev_warn(dev, "SUB gate 0x%08x differs from TOP 0x%08x: G3D and ISP not read\n",
			 gate_sub, gate_top);
	devm_iounmap(dev, gates);

	for (i = 0; i < ARRAY_SIZE(zt_tmu_zones); i++)
		used[zt_tmu_zones[i].block] |= zt_tmu_zones[i].sensors;
	for (i = 0; i < ZT_NR_BLOCKS; i++)
		if (tmu->block[i].readable)
			zt_tmu_calibrate(&tmu->block[i], used[i]);

	for (i = 0; i < ARRAY_SIZE(zt_tmu_zones); i++) {
		const struct zt_tmu_zone_desc *d = &zt_tmu_zones[i];
		struct thermal_zone_device *tzd;
		struct zt_tmu_zone *z;
		int deg, ret;

		if (!tmu->block[d->block].readable)
			continue;
		z = devm_kzalloc(dev, sizeof(*z), GFP_KERNEL);
		if (!z)
			return -ENOMEM;
		z->tmu = tmu;
		z->desc = d;
		/* a zone whose first reading is not valid is not registered */
		ret = zt_tmu_zone_read(z, &deg);
		if (ret) {
			dev_err(dev, "%s: no valid sensor, zone not registered\n", d->name);
			continue;
		}
		tzd = devm_thermal_of_zone_register(dev, i, z, &zt_tmu_ops);
		if (IS_ERR(tzd)) {
			dev_err(dev, "%s: thermal zone not registered (%ld)\n",
				d->name, PTR_ERR(tzd));
			continue;
		}
		dev_info(dev, "%s: %d C (%s-point calibration), read only\n", d->name, deg,
			 tmu->block[d->block].two_point ? "two" : "one");
		nb++;
	}
	if (!nb)
		return dev_err_probe(dev, -ENODEV, "no zone registered\n");
	return 0;
}

static const struct of_device_id zt_tmu_of_match[] = {
	{ .compatible = "ztos,exynos9820-tmu-lecture" },
	{ }
};
MODULE_DEVICE_TABLE(of, zt_tmu_of_match);

static struct platform_driver zt_tmu_driver = {
	.driver = {
		.name = "zt-tmu-exynos9820",
		.of_match_table = zt_tmu_of_match,
		.suppress_bind_attrs = true,
	},
	.probe = zt_tmu_probe,
};
module_platform_driver(zt_tmu_driver);

MODULE_DESCRIPTION("Exynos 9820 TMU, read only (ztOS, Galaxy S10)");
MODULE_LICENSE("GPL");

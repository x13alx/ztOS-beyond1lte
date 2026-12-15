#!/usr/bin/env python3
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12
# (docs/versions/06-socle.md, section 15 : marche S3 de la ligne 1 de la 0.6,
# le socle). Notre code.
"""mfd: sec: add the Samsung S2MPS19 (Exynos 9820 main PMIC) behind the ACPM.

Usage: patch-sec-s2mps19.py KERNEL_TREE REPO_ROOT

Models read in full before writing: Linux 7.3.7 drivers/mfd/sec-acpm.c,
sec-common.c, sec-irq.c (the S2MPG10 path: same ACPM access, same chained
"common" + "pmic" interrupt layout); Samsung k9820 s2mps19_irq.c and
s2mps19-regulator.h; B0 (pulpoff/linux-beyond0lte e4852ec3) sec-acpm.c,
sec-irq.c, sec-common.c. Differences from B0, on purpose:
  - no register cache, no initial read of the whole block: every access goes
    to the chip, update_bits is one ACPM UPDATE command (as zacpm-b1lte since
    0.5) and the read-to-clear INTx are never read at probe;
  - narrow write tables: only the interrupt masks and the three switchable
    LDO controls (0x57, 0x58, 0x60) can be written;
  - sec_pmic_dump_rev() skipped for the S2MPS19 (it would read register 0 of
    the pmic block, INT1, read-to-clear);
  - the 56 interrupt bits are all declared, so the initial masking writes
    0xff in INT1M..INT7M, like Samsung (s2mps19_irq.c l.255-319);
  - no RTC and no clock cell yet (step S5).
Applied to every profile: without a "samsung,s2mps19-pmic" node nothing
probes. Idempotent (marker below).
"""
from pathlib import Path
import shutil
import sys

MARK = 'ztos beyond1lte: S2MPS19'
K = Path(sys.argv[1])
R = Path(sys.argv[2])


def edit(rel, edits):
    p = K / rel
    s = p.read_text()
    if MARK in s:
        return
    for old, new in edits:
        if s.count(old) != 1:
            sys.exit('patch-sec-s2mps19: no unique match in %s: %s' % (rel, old.splitlines()[0]))
        s = s.replace(old, new, 1)
    p.write_text(s)


TAG = '/* %s (scripts/patch-sec-s2mps19.py) */\n' % MARK

# 1. header (ours) and our output driver
shutil.copyfile(R / 'kernel/beyond1lte/pmic/s2mps19.h', K / 'include/linux/mfd/samsung/s2mps19.h')
shutil.copyfile(R / 'kernel/beyond1lte/pmic/s2mps19-ztos-regulator.c',
                K / 'drivers/regulator/s2mps19-ztos-regulator.c')

# 2. device type, appended (no renumbering)
edit('include/linux/mfd/samsung/core.h', [
    ('\tS2MU005,\n};\n', '\tS2MU005,\n\tS2MPS19, ' + TAG.strip() + '\n};\n'),
])

# 3. sec-acpm.c : register maps, platform data, compatible
TABLES = TAG + r'''static const struct regmap_range s2mps19_common_rd[] = {
	regmap_reg_range(0x00, 0x02),	/* CHIPID, INT, INT_MASK */
};
static const struct regmap_range s2mps19_common_wr[] = {
	regmap_reg_range(0x02, 0x02),	/* INT_MASK */
};
static const struct regmap_range s2mps19_common_precious[] = {
	regmap_reg_range(0x01, 0x01),	/* INT, read-to-clear */
};
static const struct regmap_access_table s2mps19_common_rd_table = {
	.yes_ranges = s2mps19_common_rd, .n_yes_ranges = ARRAY_SIZE(s2mps19_common_rd),
};
static const struct regmap_access_table s2mps19_common_wr_table = {
	.yes_ranges = s2mps19_common_wr, .n_yes_ranges = ARRAY_SIZE(s2mps19_common_wr),
};
static const struct regmap_access_table s2mps19_common_precious_table = {
	.yes_ranges = s2mps19_common_precious, .n_yes_ranges = ARRAY_SIZE(s2mps19_common_precious),
};
/* no cache: every access reaches the chip, update_bits is one ACPM UPDATE */
static const struct regmap_config s2mps19_regmap_config_common = {
	.name = "common",
	.reg_bits = ACPM_ADDR_BITS,
	.val_bits = 8,
	.max_register = S2MPS19_COMMON_INT_MASK,
	.rd_table = &s2mps19_common_rd_table,
	.wr_table = &s2mps19_common_wr_table,
	.precious_table = &s2mps19_common_precious_table,
	.cache_type = REGCACHE_NONE,
};

static const struct regmap_range s2mps19_pmic_rd[] = {
	regmap_reg_range(0x00, 0x11),	/* INTx, INTxM, STATUSx, PWRONSRC, OFFSRC */
	regmap_reg_range(0x56, 0x5a),	/* L17CTRL .. L21CTRL */
	regmap_reg_range(0x60, 0x60),	/* L27CTRL */
};
static const struct regmap_range s2mps19_pmic_wr[] = {
	regmap_reg_range(0x07, 0x0d),	/* INT1M .. INT7M */
	regmap_reg_range(0x57, 0x58),	/* L18CTRL (micro), L19CTRL (touch) */
	regmap_reg_range(0x60, 0x60),	/* L27CTRL (touch) */
};
static const struct regmap_range s2mps19_pmic_precious[] = {
	regmap_reg_range(0x00, 0x06),	/* INT1 .. INT7, read-to-clear */
};
static const struct regmap_access_table s2mps19_pmic_rd_table = {
	.yes_ranges = s2mps19_pmic_rd, .n_yes_ranges = ARRAY_SIZE(s2mps19_pmic_rd),
};
static const struct regmap_access_table s2mps19_pmic_wr_table = {
	.yes_ranges = s2mps19_pmic_wr, .n_yes_ranges = ARRAY_SIZE(s2mps19_pmic_wr),
};
static const struct regmap_access_table s2mps19_pmic_precious_table = {
	.yes_ranges = s2mps19_pmic_precious, .n_yes_ranges = ARRAY_SIZE(s2mps19_pmic_precious),
};
static const struct regmap_config s2mps19_regmap_config_pmic = {
	.name = "pmic",
	.reg_bits = ACPM_ADDR_BITS,
	.val_bits = 8,
	.max_register = S2MPS19_PMIC_L27CTRL,
	.rd_table = &s2mps19_pmic_rd_table,
	.wr_table = &s2mps19_pmic_wr_table,
	.precious_table = &s2mps19_pmic_precious_table,
	.cache_type = REGCACHE_NONE,
};

'''
edit('drivers/mfd/sec-acpm.c', [
    ('#include <linux/mfd/samsung/s2mpg11.h>\n',
     '#include <linux/mfd/samsung/s2mpg11.h>\n#include <linux/mfd/samsung/s2mps19.h>\n'),
    ('struct sec_pmic_acpm_shared_bus_context {\n',
     TABLES + 'struct sec_pmic_acpm_shared_bus_context {\n'),
    ('\tregmap = sec_pmic_acpm_regmap_init(dev, shared_ctx, SEC_PMIC_ACPM_ACCESSTYPE_METER,\n'
     '\t\t\t\t\t   pdata->regmap_cfg_meter, true);\n'
     '\tif (IS_ERR(regmap))\n'
     '\t\treturn PTR_ERR(regmap);\n',
     '\tif (pdata->regmap_cfg_meter) {\t/* none on the S2MPS19 */\n'
     '\t\tregmap = sec_pmic_acpm_regmap_init(dev, shared_ctx, SEC_PMIC_ACPM_ACCESSTYPE_METER,\n'
     '\t\t\t\t\t\t   pdata->regmap_cfg_meter, true);\n'
     '\t\tif (IS_ERR(regmap))\n'
     '\t\t\treturn PTR_ERR(regmap);\n'
     '\t}\n'),
    ('\t.regmap_cfg_meter = &s2mpg11_regmap_config_meter,\n};\n',
     '\t.regmap_cfg_meter = &s2mpg11_regmap_config_meter,\n};\n\n' + TAG +
     '/* ACPM channel 2, SPEEDY channel 0: releves/06-live.dts (s2mps19mfd), zacpm-b1lte */\n'
     'static const struct sec_pmic_acpm_platform_data s2mps19_data = {\n'
     '\t.device_type = S2MPS19,\n'
     '\t.acpm_chan_id = 2,\n'
     '\t.speedy_channel = 0,\n'
     '\t.regmap_cfg_common = &s2mps19_regmap_config_common,\n'
     '\t.regmap_cfg_pmic = &s2mps19_regmap_config_pmic,\n'
     '};\n'),
    ('\t{ .compatible = "samsung,s2mpg11-pmic", .data = &s2mpg11_data, },\n',
     '\t{ .compatible = "samsung,s2mpg11-pmic", .data = &s2mpg11_data, },\n'
     '\t{ .compatible = "samsung,s2mps19-pmic", .data = &s2mps19_data, },\n'),
])

# 4. sec-irq.c : interrupt chips (all 56 bits of INT1..INT7 declared)
IRQS = TAG + r'''static const struct regmap_irq s2mps19_irqs[] = {
	REGMAP_IRQ_REG(S2MPS19_COMMON_IRQ_PMIC, 0, S2MPS19_COMMON_INT_SRC_PMIC),
	REGMAP_IRQ_REG(S2MPS19_COMMON_IRQ_UNUSED, 0, GENMASK(7, 1)),
};

#define S2MPS19_IRQ_BITS(n) \
	REGMAP_IRQ_REG(S2MPS19_IRQ(n, 0), (n) - 1, BIT(0)), \
	REGMAP_IRQ_REG(S2MPS19_IRQ(n, 1), (n) - 1, BIT(1)), \
	REGMAP_IRQ_REG(S2MPS19_IRQ(n, 2), (n) - 1, BIT(2)), \
	REGMAP_IRQ_REG(S2MPS19_IRQ(n, 3), (n) - 1, BIT(3)), \
	REGMAP_IRQ_REG(S2MPS19_IRQ(n, 4), (n) - 1, BIT(4)), \
	REGMAP_IRQ_REG(S2MPS19_IRQ(n, 5), (n) - 1, BIT(5)), \
	REGMAP_IRQ_REG(S2MPS19_IRQ(n, 6), (n) - 1, BIT(6)), \
	REGMAP_IRQ_REG(S2MPS19_IRQ(n, 7), (n) - 1, BIT(7))

static const struct regmap_irq s2mps19_pmic_irqs[] = {
	S2MPS19_IRQ_BITS(1), S2MPS19_IRQ_BITS(2), S2MPS19_IRQ_BITS(3), S2MPS19_IRQ_BITS(4),
	S2MPS19_IRQ_BITS(5), S2MPS19_IRQ_BITS(6), S2MPS19_IRQ_BITS(7),
};

static const struct regmap_irq_chip s2mps19_irq_chip = {
	.name = "s2mps19",
	.status_base = S2MPS19_COMMON_INT,
	.mask_base = S2MPS19_COMMON_INT_MASK,
	.num_regs = 1,
	.irqs = s2mps19_irqs,
	.num_irqs = ARRAY_SIZE(s2mps19_irqs),
};

static const struct regmap_irq_chip s2mps19_irq_chip_pmic = {
	.name = "s2mps19-pmic",
	.domain_suffix = "pmic",
	.status_base = S2MPS19_PMIC_INT1,
	.mask_base = S2MPS19_PMIC_INT1M,
	.num_regs = S2MPS19_PMIC_NUM_INT_REGS,
	.irqs = s2mps19_pmic_irqs,
	.num_irqs = ARRAY_SIZE(s2mps19_pmic_irqs),
};

'''
edit('drivers/mfd/sec-irq.c', [
    ('#include <linux/mfd/samsung/s2mpg11.h>\n',
     '#include <linux/mfd/samsung/s2mpg11.h>\n#include <linux/mfd/samsung/s2mps19.h>\n'),
    ('static struct regmap_irq_chip_data *\ns2mpg1x_add_chained_pmic(',
     IRQS + 'static struct regmap_irq_chip_data *\ns2mpg1x_add_chained_pmic('),
    ('\t\tchained_pirq = S2MPG11_COMMON_IRQ_PMIC;\n\t\tbreak;\n',
     '\t\tchained_pirq = S2MPG11_COMMON_IRQ_PMIC;\n\t\tbreak;\n'
     '\tcase S2MPS19:\t' + TAG.strip() + '\n'
     '\t\tirq_chip = &s2mps19_irq_chip;\n'
     '\t\tchained_irq_chip = &s2mps19_irq_chip_pmic;\n'
     '\t\tchained_pirq = S2MPS19_COMMON_IRQ_PMIC;\n'
     '\t\tbreak;\n'),
    ('\tcase S2MPG10:\n\tcase S2MPG11:\n\t\treturn sec_irq_init_s2mpg1x(sec_pmic);\n',
     '\tcase S2MPG10:\n\tcase S2MPG11:\n\tcase S2MPS19:\n\t\treturn sec_irq_init_s2mpg1x(sec_pmic);\n'),
])

# 5. sec-common.c : one cell (the outputs), no revision read
edit('drivers/mfd/sec-common.c', [
    ('static const struct mfd_cell s2mps11_devs[] = {\n',
     TAG + 'static const struct mfd_cell s2mps19_devs[] = {\n'
     '\tMFD_CELL_NAME("s2mps19-regulator"),\n'
     '};\n\n'
     'static const struct mfd_cell s2mps11_devs[] = {\n'),
    ('\tcase S2MPG10:\n\tcase S2MPG11:\n\t\t/* For s2mpg1x, the revision is in a different regmap */\n\t\treturn;\n',
     '\tcase S2MPG10:\n\tcase S2MPG11:\n\t\t/* For s2mpg1x, the revision is in a different regmap */\n\t\treturn;\n'
     '\tcase S2MPS19:\t/* register 0 of the pmic block is INT1, read-to-clear */\n\t\treturn;\n'),
    ('\t\tsec_devs = s2mpg11_devs;\n\t\tnum_sec_devs = ARRAY_SIZE(s2mpg11_devs);\n\t\tbreak;\n',
     '\t\tsec_devs = s2mpg11_devs;\n\t\tnum_sec_devs = ARRAY_SIZE(s2mpg11_devs);\n\t\tbreak;\n'
     '\tcase S2MPS19:\n\t\tsec_devs = s2mps19_devs;\n\t\tnum_sec_devs = ARRAY_SIZE(s2mps19_devs);\n\t\tbreak;\n'),
])

# 6. our output driver, a module whenever sec-acpm is one
p = K / 'drivers/regulator/Makefile'
s = p.read_text()
if MARK not in s:
    old = 'obj-$(CONFIG_REGULATOR_S2MPS11) += s2mps11.o\n'
    if s.count(old) != 1:
        sys.exit('patch-sec-s2mps19: no unique match in drivers/regulator/Makefile')
    s = s.replace(old, old + '# ' + MARK + ' (scripts/patch-sec-s2mps19.py)\n'
                  'obj-$(CONFIG_MFD_SEC_ACPM) += s2mps19-ztos-regulator.o\n', 1)
    p.write_text(s)

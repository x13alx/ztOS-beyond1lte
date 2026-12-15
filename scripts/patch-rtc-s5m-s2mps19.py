#!/usr/bin/env python3
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-14
# (docs/versions/06-socle.md, section 20 : marche S5 du socle, décisions D1
# et D2 de x13alx). Notre code.
"""rtc: s5m: add the RTC of the Samsung S2MPS19 (Exynos 9820), behind the ACPM.

Usage: patch-rtc-s5m-s2mps19.py KERNEL_TREE

Needs scripts/patch-sec-s2mps19.py first (S2MPS19 device type, regmaps,
interrupt chips, header kernel/beyond1lte/pmic/s2mps19.h with the RTC block).

Models read in full before writing: Linux 7.3.7 drivers/rtc/rtc-s5m.c (833
l.) and include/linux/mfd/samsung/rtc.h; the gap of B0 (pulpoff/
linux-beyond0lte e4852ec3) on both; Samsung a412cfaf8 drivers/rtc/
rtc-s2mps19.c (whole) and drivers/soc/samsung/acpm/acpm_mfd.c; our
kernel/beyond1lte/rtc/zrtc-b1lte.c, in service since 0.5.3.

What it adds:
  - sec-acpm.c: the "rtc" regmap of the S2MPS19, no cache, narrow tables:
    read CTRL..A0YEAR (0x00-0x12); write only UPDATE (0x02), the time
    (0x05-0x0b) and alarm 0 (0x0c-0x12). Never CTRL, WTSR_SMPL, CAP_SEL,
    MSEC, alarm 1, OSC_CTRL (the whitelist of zrtc-b1lte);
  - sec-common.c: the "s2mps19-rtc" cell, its "alarm" interrupt = RTCA0
    (INT2 bit 2 of the pmic block, Samsung s2mps19-regulator.h);
  - rtc-s5m.c: the S2MPS19 table (UPDATE bits as on S2MPS15: RUDR 0, WUDR 1,
    AUDR 4; registers of the RTC block), a 1 ms wait after each UDR bit
    before reading back (Samsung waits 1 ms after every UDR write and never
    polls; zrtc-b1lte waits 1 ms after RUDR), STATUS2 (pmic 0x0f) for the
    pending alarm, and an init that WRITES NOTHING: CTRL and CAP_SEL are
    read; if they say the RTC lost its power, the RTC is refused, as
    zrtc-b1lte does (Samsung would rewrite them).
Differences from B0, on purpose: B0 rewrites the CTRL mode bits when wrong;
here never. B0 waits instead of polling; here the 1 ms wait comes before
mainline's poll (both). The rest of rtc-s5m.c is mainline's.
Applied to every profile: without the cell (sec_acpm loaded by zsocle-b1lte
with the witness only) nothing probes. Idempotent (marker below).
"""
from pathlib import Path
import sys

MARK = 'ztos beyond1lte: S2MPS19 RTC'
MARK_S3 = 'ztos beyond1lte: S2MPS19'
K = Path(sys.argv[1])
TAG = '/* %s (scripts/patch-rtc-s5m-s2mps19.py) */' % MARK


def edit(rel, edits):
    """All the edits of one file, or none: refuse before writing."""
    p = K / rel
    s = p.read_text()
    if MARK in s:
        return
    for old, new, n in edits:
        if s.count(old) != n:
            sys.exit('patch-rtc-s5m-s2mps19: %d match(es) instead of %d in %s: %s'
                     % (s.count(old), n, rel, old.splitlines()[0]))
        s = s.replace(old, new)
    p.write_text(s)


acpm = (K / 'drivers/mfd/sec-acpm.c').read_text()
if MARK_S3 not in acpm:
    sys.exit('patch-rtc-s5m-s2mps19: scripts/patch-sec-s2mps19.py first')

# 1. sec-acpm.c : the rtc regmap
RTC_MAP = TAG + r'''
static const struct regmap_range s2mps19_rtc_rd[] = {
	regmap_reg_range(S2MPS19_RTC_CTRL, S2MPS19_RTC_A0YEAR),
};
static const struct regmap_range s2mps19_rtc_wr[] = {
	regmap_reg_range(S2MPS19_RTC_UPDATE, S2MPS19_RTC_UPDATE),	/* RUDR, WUDR, AUDR */
	regmap_reg_range(S2MPS19_RTC_SEC, S2MPS19_RTC_A0YEAR),	/* time, alarm 0 */
};
static const struct regmap_access_table s2mps19_rtc_rd_table = {
	.yes_ranges = s2mps19_rtc_rd, .n_yes_ranges = ARRAY_SIZE(s2mps19_rtc_rd),
};
static const struct regmap_access_table s2mps19_rtc_wr_table = {
	.yes_ranges = s2mps19_rtc_wr, .n_yes_ranges = ARRAY_SIZE(s2mps19_rtc_wr),
};
static const struct regmap_config s2mps19_regmap_config_rtc = {
	.name = "rtc",
	.reg_bits = ACPM_ADDR_BITS,
	.val_bits = 8,
	.max_register = S2MPS19_RTC_A0YEAR,
	.rd_table = &s2mps19_rtc_rd_table,
	.wr_table = &s2mps19_rtc_wr_table,
	.cache_type = REGCACHE_NONE,
};

'''
edit('drivers/mfd/sec-acpm.c', [
    ('struct sec_pmic_acpm_shared_bus_context {\n', RTC_MAP + 'struct sec_pmic_acpm_shared_bus_context {\n', 1),
    ('\t.regmap_cfg_pmic = &s2mps19_regmap_config_pmic,\n};\n',
     '\t.regmap_cfg_pmic = &s2mps19_regmap_config_pmic,\n'
     '\t.regmap_cfg_rtc = &s2mps19_regmap_config_rtc,\t' + TAG + '\n};\n', 1),
])

# 2. sec-common.c : the rtc cell and its interrupt
edit('drivers/mfd/sec-common.c', [
    ('#include <linux/mfd/samsung/s2mu005.h>\n',
     '#include <linux/mfd/samsung/s2mu005.h>\n#include <linux/mfd/samsung/s2mps19.h>\t' + TAG + '\n', 1),
    ('static const struct mfd_cell s2mps19_devs[] = {\n\tMFD_CELL_NAME("s2mps19-regulator"),\n};\n',
     TAG + '\n/* alarm 0 = RTCA0, INT2 bit 2 of the pmic block */\n'
     'static const struct resource s2mps19_rtc_resources[] = {\n'
     '\tDEFINE_RES_IRQ_NAMED(S2MPS19_IRQ_RTCA0, "alarm"),\n'
     '};\n\n'
     'static const struct mfd_cell s2mps19_devs[] = {\n'
     '\tMFD_CELL_NAME("s2mps19-regulator"),\n'
     '\tMFD_CELL_RES("s2mps19-rtc", s2mps19_rtc_resources),\n'
     '};\n', 1),
])

# 3. rtc-s5m.c
CASE = '\tcase S2MPS19:\t' + TAG + '\n'
REGS = TAG + r'''
/*
 * Register map for S2MPS19 (block 2 of the ACPM): UPDATE bits as on S2MPS15.
 * Samsung waits 1 ms after every UDR write (rtc-s2mps19.c, s2m_rtc_update).
 */
static const struct s5m_rtc_reg_config s2mps19_rtc_regs = {
	.regs_count		= 7,
	.time			= S2MPS19_RTC_SEC,
	.ctrl			= S2MPS19_RTC_CTRL,
	.alarm0			= S2MPS19_RTC_A0SEC,
	.alarm1			= S2MPS19_RTC_A1SEC,
	.udr_update		= S2MPS19_RTC_UPDATE,
	.autoclear_udr_mask	= S2MPS15_RTC_WUDR_MASK | S2MPS15_RTC_AUDR_MASK,
	.read_time_udr_mask	= S2MPS_RTC_RUDR_MASK,
	.write_time_udr_mask	= S2MPS15_RTC_WUDR_MASK,
	.write_alarm_udr_mask	= S2MPS15_RTC_AUDR_MASK,
	.udr_wait_us		= 1000,
};

'''
INIT = CASE + r'''		/*
		 * Nothing is written here. S-Boot leaves CTRL at binary 24 hour
		 * mode and CAP_SEL bits 7:4 set (read on this phone: 0x02,
		 * 0xf0). Samsung rewrites both only when they say the RTC lost
		 * its power, and the time is then lost too: refuse, as
		 * zrtc-b1lte does in service, rather than run on a reset clock.
		 */
		ret = regmap_read(info->regmap, S2MPS19_RTC_CTRL, &ctrl);
		if (!ret)
			ret = regmap_read(info->regmap, S2MPS19_RTC_CAP_SEL, &capsel);
		if (!ret && ((ctrl & (BCD_EN_MASK | MODEL24_MASK)) != MODEL24_MASK ||
			     (capsel & S2MPS19_RTC_CAP_SEL_SET) != S2MPS19_RTC_CAP_SEL_SET)) {
			dev_err(info->dev, "RTC lost its power (CTRL 0x%02x, CAP_SEL 0x%02x): refused, nothing written\n",
				ctrl, capsel);
			ret = -ENODEV;
		}
		break;
'''
edit('drivers/rtc/rtc-s5m.c', [
    ('#include <linux/mfd/samsung/s2mps14.h>\n',
     '#include <linux/mfd/samsung/s2mps14.h>\n'
     '#include <linux/delay.h>\t' + TAG + '\n#include <linux/mfd/samsung/s2mps19.h>\n', 1),
    ('\tunsigned int write_alarm_udr_mask;\n};\n',
     '\tunsigned int write_alarm_udr_mask;\n'
     '\t/* µs to wait after setting a UDR bit, before reading back; 0: none */\n'
     '\tunsigned int udr_wait_us;\t' + TAG + '\n};\n', 1),
    ('struct s5m_rtc_info {\n', REGS + 'struct s5m_rtc_info {\n', 1),
    ('\tint ret, retry = UDR_READ_RETRY_CNT;\n\tunsigned int data;\n\n\tdo {\n',
     '\tint ret, retry = UDR_READ_RETRY_CNT;\n\tunsigned int data;\n\n'
     '\tif (info->regs->udr_wait_us)\t' + TAG + '\n'
     '\t\tfsleep(info->regs->udr_wait_us);\n\n\tdo {\n', 1),
    ('\t\t\t\t"Failed to prepare registers for time reading: %d\\n",\n'
     '\t\t\t\tret);\n\t\t\treturn ret;\n\t\t}\n\t}\n',
     '\t\t\t\t"Failed to prepare registers for time reading: %d\\n",\n'
     '\t\t\t\tret);\n\t\t\treturn ret;\n\t\t}\n'
     '\t\tif (info->regs->udr_wait_us)\t' + TAG + '\n'
     '\t\t\tfsleep(info->regs->udr_wait_us);\n\t}\n', 1),
    # every switch on the device type: the S2MPS19 goes with the others ...
    # (one tab: not the I2C path of the probe, two tabs, left alone)
    ('\n\tcase S2MPS13X:\n', '\n\tcase S2MPS13X:\n' + CASE, 9),
    # ... except the pending alarm (STATUS2 of the S2MPS19 pmic block) ...
    ('\tcase S2MPS13X:\n' + CASE +
     '\t\tret = regmap_read(info->s5m87xx->regmap_pmic, S2MPS14_REG_ST2,\n'
     '\t\t\t\t&val);\n\t\tval &= S2MPS_ALARM0_STATUS;\n\t\tbreak;\n',
     '\tcase S2MPS13X:\n'
     '\t\tret = regmap_read(info->s5m87xx->regmap_pmic, S2MPS14_REG_ST2,\n'
     '\t\t\t\t&val);\n\t\tval &= S2MPS_ALARM0_STATUS;\n\t\tbreak;\n' + CASE +
     '\t\tret = regmap_read(info->s5m87xx->regmap_pmic, S2MPS19_PMIC_STATUS2,\n'
     '\t\t\t\t  &val);\n\t\tval &= S2MPS_ALARM0_STATUS;\n\t\tbreak;\n', 1),
    # ... and the init, which writes nothing on the S2MPS19
    ('\tcase S2MPS13X:\n' + CASE + '\t\tdata[0] = (0 << BCD_EN_SHIFT) | (1 << MODEL24_SHIFT);\n',
     '\tcase S2MPS13X:\n\t\tdata[0] = (0 << BCD_EN_SHIFT) | (1 << MODEL24_SHIFT);\n', 1),
    ('\tcase S2MPG10:\n\tcase S2MPS15X:\n\tcase S2MPS14X:\n\tcase S2MPS13X:\n\t\tdata[0] = ',
     INIT + '\n\tcase S2MPG10:\n\tcase S2MPS15X:\n\tcase S2MPS14X:\n\tcase S2MPS13X:\n\t\tdata[0] = ', 1),
    ('static int s5m8767_rtc_init_reg(struct s5m_rtc_info *info)\n{\n\tu8 data[2];\n\tint ret;\n',
     'static int s5m8767_rtc_init_reg(struct s5m_rtc_info *info)\n{\n\tu8 data[2];\n\tint ret;\n'
     '\tunsigned int ctrl = 0, capsel = 0;\t' + TAG + '\n', 1),
    ('\t} else if (device_type == S2MPG10) {\n\t\tinfo->regs = &s2mpg10_rtc_regs;\n',
     '\t} else if (device_type == S2MPG10) {\n\t\tinfo->regs = &s2mpg10_rtc_regs;\n'
     '\t} else if (device_type == S2MPS19) {\t' + TAG + '\n'
     '\t\tinfo->regs = &s2mps19_rtc_regs;\n', 1),
    ('\t{ .name = "s2mps15-rtc", .driver_data = S2MPS15X },\n',
     '\t{ .name = "s2mps15-rtc", .driver_data = S2MPS15X },\n'
     '\t{ .name = "s2mps19-rtc", .driver_data = S2MPS19 },\t' + TAG + '\n', 1),
])

#!/usr/bin/env python3
# Écrit pour ztOS beyond1lte, 2026-12-12 (docs/versions/06-socle.md, marche S1
# de la ligne 1 de la 0.6, le socle). Notre code ; les valeurs viennent de
# notre relevé et sont recoupées avec deux projets cités plus bas.
"""exynos-acpm: let the Exynos 9820 use the mainline ACPM IPC driver.

Linux 7.3.7 (drivers/firmware/samsung/exynos-acpm.c l.42, l.879-891) only
knows the Pixel 6 ("google,gs101-acpm-ipc", initdata at 0xa000). On the
Exynos 9820 the channel table of the APM firmware is at SRAM + 0x7000:
- this phone's device tree, releves/06-live.dts l.8712-8723 (acpm_ipc,
  initdata 0x7000), out of Git;
- in service in our own code since 0.5: kernel/beyond1lte/zacpm-b1lte.sh
  l.147 (INITDATA) and kernel/beyond1lte/rtc/zrtc-b1lte.c (ztos,initdata);
- in service on the same SoC with this mainline driver:
  pulpoff/linux-beyond0lte e4852ec3, drivers/firmware/samsung/exynos-acpm.c
  (ACPM_EXYNOS9820_INITDATA_BASE 0x7000).

Only match data is added: the probe reads the channel table (no write to
the SRAM, no write to the mailbox: acpm_channels_init and
acpm_chan_shmem_get_params read only). The clock device name is registered
by the probe; no driver binds to it until our DVFS step (docs/versions/
06-socle.md, S6).

The mailbox needs no patch: the 9820 rings the APM through INTGR0 (0x08)
with the channel bit shifted by 16 and masks through INTMR1 (0x24), the
layout Linux 7.3.7 already has as "samsung,exynos850-mbox"
(drivers/mailbox/exynos-mailbox.c l.29-34, l.72-78). Same doorbell in
Samsung's driver (LineageOS android_kernel_samsung_exynos9820 a412cfaf8,
drivers/soc/samsung/acpm/acpm_ipc.c l.430, acpm_ipc.h l.80-89) and in ours
(zacpm-b1lte.sh l.166, l.306). The device tree uses
"samsung,exynos9820-mbox", "samsung,exynos850-mbox".

Applied to every profile, so that the source tree stays the same: without a
"samsung,exynos9820-acpm-ipc" node (SOCLE=0) nothing probes.
Idempotent: the marker below says it is already there.

Second part, 2026-12-14 (step S6, docs/versions/06-socle.md section 19): the
frequency request of the 9820. Mainline's acpm_dvfs_set_rate() puts the
kernel time, in milliseconds, in word 3 of the message (Pixel 6). On the
Exynos 9820 word 3 is 0:
- Samsung, LineageOS android_kernel_samsung_exynos9820 a412cfaf8,
  drivers/soc/samsung/cal-if/acpm_dvfs.c l.23-46 (exynos_acpm_set_rate:
  {id, rate, FREQ_REQ, 0}); in the same file word 3 carries a sub-command
  for another request (SET_INIT_FREQ, l.48-75), so it is not a free field;
- in service on this phone since ztOS 0.5.1: kernel/beyond1lte/
  zacpm-b1lte.sh, "DVFS" (w3=0x00000000).
B0 (pulpoff/linux-beyond0lte e4852ec3) keeps mainline's time in word 3, on
another firmware revision: not proven harmless here. x13alx's decision of
2026-12-14: 0. So the 9820 gets its own operations table, identical to
mainline's except for the DVFS pair:
- set_rate: {domain, kHz, FREQ_REQ 0, 0};
- get_rate: returns 0 and sends NOTHING (FREQ_GET is broken on the 9820,
  docs/etudes/etude-dvfs.md 2.2 point 5; B0 says the same and keeps the rate
  in memory).
The Pixel 6 path is untouched (its match data has no table of its own).
Its own marker, so that a tree that already has the first part gets it.

Third part, 2026-12-14 (steps S3 and S5): the PMIC commands of the 9820.
Mainline's single read, write and update put the kernel time in word 3 too
(acpm_pmic_init_read_cmd, _write_cmd, _update_cmd). Samsung sends 0 there
(a412cfaf8 drivers/soc/samsung/acpm/acpm_mfd.c: command[4] = {0}, word 3
never set for READ, WRITE, UPDATE), as zacpm-b1lte does since 0.5. The 9820
table gets read, write and update that send 0 in word 3; the bulk commands
carry data in word 3 on both sides and are kept. Same decision as the DVFS
word 3 (x13alx, 2026-12-14). Own marker.
"""
from pathlib import Path
import sys

MARK = 'ztos beyond1lte: Exynos 9820 ACPM'
MARK_DVFS = 'ztos beyond1lte: Exynos 9820 DVFS'
MARK_PMIC = 'ztos beyond1lte: Exynos 9820 PMIC'
base = Path(sys.argv[1]) / 'drivers/firmware/samsung'
path = base / 'exynos-acpm.c'


def apply(target, edits, mark):
    """All the edits of one file, or none: refuse before writing."""
    text = target.read_text()
    if mark in text:
        return
    for old, new in edits:
        if text.count(old) != 1:
            sys.exit('patch-acpm-exynos9820: no unique match in ' + str(target) +
                     ': ' + old.splitlines()[0])
        text = text.replace(old, new)
    target.write_text(text)


DVFS_C = [
    ('unsigned long acpm_dvfs_get_rate(struct acpm_handle *handle,\n',
     '/*\n'
     ' * ztos beyond1lte: Exynos 9820 DVFS (scripts/patch-acpm-exynos9820.py).\n'
     ' * Word 3 is 0 on the 9820, as Samsung sends it; no response payload.\n'
     ' */\n'
     'int acpm_dvfs_set_rate_exynos9820(struct acpm_handle *handle,\n'
     '\t\t\t\t  unsigned int acpm_chan_id, unsigned int clk_id,\n'
     '\t\t\t\t  unsigned long rate)\n'
     '{\n'
     '\tstruct acpm_xfer xfer = {0};\n'
     '\tu32 cmd[4];\n'
     '\n'
     '\tcmd[0] = FIELD_PREP(ACPM_DVFS_ID, clk_id);\n'
     '\tcmd[1] = rate / HZ_PER_KHZ;\n'
     '\tcmd[2] = FIELD_PREP(ACPM_DVFS_REQ_TYPE, ACPM_DVFS_FREQ_REQ);\n'
     '\tcmd[3] = 0;\n'
     '\tacpm_set_xfer(&xfer, cmd, ARRAY_SIZE(cmd), acpm_chan_id, false);\n'
     '\n'
     '\treturn acpm_do_xfer(handle, &xfer);\n'
     '}\n'
     '\n'
     '/* FREQ_GET is broken on the 9820: nothing is sent, the rate is unknown. */\n'
     'unsigned long acpm_dvfs_get_rate_exynos9820(struct acpm_handle *handle,\n'
     '\t\t\t\t\t  unsigned int acpm_chan_id,\n'
     '\t\t\t\t\t  unsigned int clk_id)\n'
     '{\n'
     '\treturn 0;\n'
     '}\n'
     '\n'
     'unsigned long acpm_dvfs_get_rate(struct acpm_handle *handle,\n'),
]
DVFS_H = [
    ('#endif /* __EXYNOS_ACPM_DVFS_H__ */\n',
     '/* ztos beyond1lte: Exynos 9820 DVFS (scripts/patch-acpm-exynos9820.py) */\n'
     'int acpm_dvfs_set_rate_exynos9820(struct acpm_handle *handle,\n'
     '\t\t\t\t  unsigned int acpm_chan_id, unsigned int id,\n'
     '\t\t\t\t  unsigned long rate);\n'
     'unsigned long acpm_dvfs_get_rate_exynos9820(struct acpm_handle *handle,\n'
     '\t\t\t\t\t  unsigned int acpm_chan_id,\n'
     '\t\t\t\t\t  unsigned int clk_id);\n'
     '\n'
     '#endif /* __EXYNOS_ACPM_DVFS_H__ */\n'),
]
# exynos-acpm.c, after the first part: a table of operations per SoC
DVFS_CORE = [
    (' * @acpm_clk_dev_name:\tbase name for the ACPM clocks device that we\'re registering.\n'
     ' */\n'
     'struct acpm_match_data {\n'
     '\tloff_t initdata_base;\n'
     '\tconst char *acpm_clk_dev_name;\n'
     '};\n',
     ' * @acpm_clk_dev_name:\tbase name for the ACPM clocks device that we\'re registering.\n'
     ' * @ops:\t\tprotocol operations of this SoC, the common ones when NULL\n'
     ' *\t\t\t(ztos beyond1lte: Exynos 9820 DVFS).\n'
     ' */\n'
     'struct acpm_match_data {\n'
     '\tloff_t initdata_base;\n'
     '\tconst char *acpm_clk_dev_name;\n'
     '\tconst struct acpm_ops *ops;\n'
     '};\n'),
    ('\tacpm->handle.ops = &exynos_acpm_driver_ops;\n',
     '\tacpm->handle.ops = match_data->ops ?: &exynos_acpm_driver_ops;\n'),
    ('static int acpm_probe(struct platform_device *pdev)\n',
     '/*\n'
     ' * ztos beyond1lte: Exynos 9820 DVFS (scripts/patch-acpm-exynos9820.py):\n'
     ' * the common operations, except the frequency request (word 3 is 0) and\n'
     ' * the frequency read (never sent).\n'
     ' */\n'
     'static const struct acpm_ops exynos9820_acpm_driver_ops = {\n'
     '\t.dvfs = {\n'
     '\t\t.set_rate = acpm_dvfs_set_rate_exynos9820,\n'
     '\t\t.get_rate = acpm_dvfs_get_rate_exynos9820,\n'
     '\t},\n'
     '\n'
     '\t.pmic = {\n'
     '\t\t.read_reg = acpm_pmic_read_reg,\n'
     '\t\t.bulk_read = acpm_pmic_bulk_read,\n'
     '\t\t.write_reg = acpm_pmic_write_reg,\n'
     '\t\t.bulk_write = acpm_pmic_bulk_write,\n'
     '\t\t.update_reg = acpm_pmic_update_reg,\n'
     '\t},\n'
     '\n'
     '\t.tmu = {\n'
     '\t\t.init = acpm_tmu_init,\n'
     '\t\t.read_temp = acpm_tmu_read_temp,\n'
     '\t\t.set_threshold = acpm_tmu_set_threshold,\n'
     '\t\t.set_interrupt_enable = acpm_tmu_set_interrupt_enable,\n'
     '\t\t.tz_control = acpm_tmu_tz_control,\n'
     '\t\t.clear_tz_irq = acpm_tmu_clear_tz_irq,\n'
     '\t\t.suspend = acpm_tmu_suspend,\n'
     '\t\t.resume = acpm_tmu_resume,\n'
     '\t},\n'
     '};\n'
     '\n'
     'static int acpm_probe(struct platform_device *pdev)\n'),
    ('\t.acpm_clk_dev_name = "exynos9820-acpm-clk",\n'
     '};\n',
     '\t.acpm_clk_dev_name = "exynos9820-acpm-clk",\n'
     '\t.ops = &exynos9820_acpm_driver_ops,\n'
     '};\n'),
]

PMIC_C = [
    ('static void acpm_pmic_init_update_cmd(u32 cmd[4], u8 type, u8 reg, u8 chan,\n',
     '/*\n'
     ' * ztos beyond1lte: Exynos 9820 PMIC (scripts/patch-acpm-exynos9820.py).\n'
     ' * Word 3 of a single read, write or update is 0 on the 9820, as Samsung\n'
     ' * sends it, not the kernel time. The command is built as above.\n'
     ' */\n'
     'static int acpm_pmic_xfer_exynos9820(struct acpm_handle *handle,\n'
     '\t\t\t\t     unsigned int acpm_chan_id, u32 cmd[4], u8 *buf)\n'
     '{\n'
     '\tstruct acpm_xfer xfer;\n'
     '\tint ret;\n'
     '\n'
     '\tcmd[3] = 0;\n'
     '\tacpm_set_xfer(&xfer, cmd, 4, acpm_chan_id, true);\n'
     '\n'
     '\tret = acpm_do_xfer(handle, &xfer);\n'
     '\tif (ret)\n'
     '\t\treturn ret;\n'
     '\n'
     '\tif (buf)\n'
     '\t\t*buf = FIELD_GET(ACPM_PMIC_VALUE, xfer.rxd[1]);\n'
     '\n'
     '\treturn acpm_pmic_to_linux_err(FIELD_GET(ACPM_PMIC_RETURN, xfer.rxd[1]));\n'
     '}\n'
     '\n'
     'int acpm_pmic_read_reg_exynos9820(struct acpm_handle *handle,\n'
     '\t\t\t\t  unsigned int acpm_chan_id, u8 type, u8 reg,\n'
     '\t\t\t\t  u8 chan, u8 *buf)\n'
     '{\n'
     '\tu32 cmd[4] = {0};\n'
     '\n'
     '\tacpm_pmic_init_read_cmd(cmd, type, reg, chan);\n'
     '\treturn acpm_pmic_xfer_exynos9820(handle, acpm_chan_id, cmd, buf);\n'
     '}\n'
     '\n'
     'int acpm_pmic_write_reg_exynos9820(struct acpm_handle *handle,\n'
     '\t\t\t\t   unsigned int acpm_chan_id, u8 type, u8 reg,\n'
     '\t\t\t\t   u8 chan, u8 value)\n'
     '{\n'
     '\tu32 cmd[4] = {0};\n'
     '\n'
     '\tacpm_pmic_init_write_cmd(cmd, type, reg, chan, value);\n'
     '\treturn acpm_pmic_xfer_exynos9820(handle, acpm_chan_id, cmd, NULL);\n'
     '}\n'
     '\n'
     'static void acpm_pmic_init_update_cmd(u32 cmd[4], u8 type, u8 reg, u8 chan,\n'),
    ('int acpm_pmic_update_reg(struct acpm_handle *handle,\n',
     '/* ztos beyond1lte: Exynos 9820 PMIC, word 3 is 0 (see above) */\n'
     'int acpm_pmic_update_reg_exynos9820(struct acpm_handle *handle,\n'
     '\t\t\t\t    unsigned int acpm_chan_id, u8 type, u8 reg,\n'
     '\t\t\t\t    u8 chan, u8 value, u8 mask)\n'
     '{\n'
     '\tu32 cmd[4] = {0};\n'
     '\n'
     '\tacpm_pmic_init_update_cmd(cmd, type, reg, chan, value, mask);\n'
     '\treturn acpm_pmic_xfer_exynos9820(handle, acpm_chan_id, cmd, NULL);\n'
     '}\n'
     '\n'
     'int acpm_pmic_update_reg(struct acpm_handle *handle,\n'),
]
PMIC_H = [
    ('#endif /* __EXYNOS_ACPM_PMIC_H__ */\n',
     '/* ztos beyond1lte: Exynos 9820 PMIC (scripts/patch-acpm-exynos9820.py) */\n'
     'int acpm_pmic_read_reg_exynos9820(struct acpm_handle *handle,\n'
     '\t\t\t\t  unsigned int acpm_chan_id, u8 type, u8 reg,\n'
     '\t\t\t\t  u8 chan, u8 *buf);\n'
     'int acpm_pmic_write_reg_exynos9820(struct acpm_handle *handle,\n'
     '\t\t\t\t   unsigned int acpm_chan_id, u8 type, u8 reg,\n'
     '\t\t\t\t   u8 chan, u8 value);\n'
     'int acpm_pmic_update_reg_exynos9820(struct acpm_handle *handle,\n'
     '\t\t\t\t    unsigned int acpm_chan_id, u8 type, u8 reg,\n'
     '\t\t\t\t    u8 chan, u8 value, u8 mask);\n'
     '\n'
     '#endif /* __EXYNOS_ACPM_PMIC_H__ */\n'),
]
PMIC_CORE = [
    ('\t\t.set_rate = acpm_dvfs_set_rate_exynos9820,\n'
     '\t\t.get_rate = acpm_dvfs_get_rate_exynos9820,\n'
     '\t},\n'
     '\n'
     '\t.pmic = {\n'
     '\t\t.read_reg = acpm_pmic_read_reg,\n'
     '\t\t.bulk_read = acpm_pmic_bulk_read,\n'
     '\t\t.write_reg = acpm_pmic_write_reg,\n'
     '\t\t.bulk_write = acpm_pmic_bulk_write,\n'
     '\t\t.update_reg = acpm_pmic_update_reg,\n',
     '\t\t.set_rate = acpm_dvfs_set_rate_exynos9820,\n'
     '\t\t.get_rate = acpm_dvfs_get_rate_exynos9820,\n'
     '\t},\n'
     '\n'
     '\t/* ztos beyond1lte: Exynos 9820 PMIC, word 3 is 0 */\n'
     '\t.pmic = {\n'
     '\t\t.read_reg = acpm_pmic_read_reg_exynos9820,\n'
     '\t\t.bulk_read = acpm_pmic_bulk_read,\n'
     '\t\t.write_reg = acpm_pmic_write_reg_exynos9820,\n'
     '\t\t.bulk_write = acpm_pmic_bulk_write,\n'
     '\t\t.update_reg = acpm_pmic_update_reg_exynos9820,\n'),
]

edits = [
    ('#define ACPM_GS101_INITDATA_BASE\t0xa000\n',
     '#define ACPM_GS101_INITDATA_BASE\t0xa000\n'
     '/* ztos beyond1lte: Exynos 9820 ACPM (scripts/patch-acpm-exynos9820.py) */\n'
     '#define ACPM_EXYNOS9820_INITDATA_BASE\t0x7000\n'),
    ('\t.acpm_clk_dev_name = "gs101-acpm-clk",\n};\n',
     '\t.acpm_clk_dev_name = "gs101-acpm-clk",\n};\n'
     '\n'
     'static const struct acpm_match_data acpm_exynos9820 = {\n'
     '\t.initdata_base = ACPM_EXYNOS9820_INITDATA_BASE,\n'
     '\t.acpm_clk_dev_name = "exynos9820-acpm-clk",\n'
     '};\n'),
    ('\t\t.compatible = "google,gs101-acpm-ipc",\n'
     '\t\t.data = &acpm_gs101,\n'
     '\t},\n',
     '\t\t.compatible = "google,gs101-acpm-ipc",\n'
     '\t\t.data = &acpm_gs101,\n'
     '\t},\n'
     '\t{\n'
     '\t\t.compatible = "samsung,exynos9820-acpm-ipc",\n'
     '\t\t.data = &acpm_exynos9820,\n'
     '\t},\n'),
]
apply(path, edits, MARK)
apply(base / 'exynos-acpm-dvfs.c', DVFS_C, MARK_DVFS)
apply(base / 'exynos-acpm-dvfs.h', DVFS_H, MARK_DVFS)
apply(path, DVFS_CORE, MARK_DVFS)
apply(base / 'exynos-acpm-pmic.c', PMIC_C, MARK_PMIC)
apply(base / 'exynos-acpm-pmic.h', PMIC_H, MARK_PMIC)
apply(path, PMIC_CORE, MARK_PMIC)

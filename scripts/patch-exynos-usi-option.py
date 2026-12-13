#!/usr/bin/env python3
# Écrit pour ztOS beyond1lte (0.5.2, ligne 3, branche 052-bluetooth),
# 2026-12-12, décision de x13alx : USI_OPTION = 0x2. Notre code ; aucun fichier
# d'un autre projet n'est repris.
"""exynos-usi: write USI_OPTION whole (CLKREQ_ON only) when clkreq-on is set.

Linux 7.3.7, exynos_usi_enable(): with "samsung,clkreq-on" the driver does a
read-modify-write of USI_OPTION (clear CLKSTOP_ON, set CLKREQ_ON) and keeps
every other bit. On the Galaxy S10 the boot loader leaves USI_OPTION = 0x1
for the Bluetooth UART (USI_UART_BT, 0x108400c8; reading of 2026-12-12 under
BOOT #97, docs/versions/052-bluetooth.md 3.1 and 3.9), so mainline would end
at 0x3, a value never seen in service. Bit 0 is defined nowhere (Samsung
serial, i2c and spi drivers; Linux 7.3.7).

Samsung's own kernel for this phone writes the register whole, 0x2:
LineageOS android_kernel_samsung_exynos9820 a412cfaf8,
drivers/tty/serial/samsung.c l.1624-1627 (exynos_usi_init:
wr_regl(port, USI_OPTION, USI_HWACG_CLKREQ_ON)) and
include/linux/serial_s3c.h l.51 (USI_HWACG_CLKREQ_ON = 1 << 1), at probe
and at resume. ztOS 0.5 wrote the same 0x2 on this phone on 2026-12-07
(journal), and UART reception came alive.

Only nodes with "samsung,clkreq-on" are affected; in our device tree that is
the Bluetooth USI alone (exynos9820-beyond1lte-bt.dtsi, BT=1). The suspend
path (exynos_usi_unconfigure) is left as it is.
"""
from pathlib import Path
import sys

MARK = 'ztOS beyond1lte: USI_OPTION written whole'
path = Path(sys.argv[1]) / 'drivers/soc/samsung/exynos-usi.c'
s = path.read_text()
if MARK in s:
    sys.exit(0)

old = '''	/* Continuously provide the clock to USI IP w/o gating */
	if (usi->clkreq_on) {
		val = readl(usi->regs + USI_OPTION);
		val &= ~USI_OPTION_CLKSTOP_ON;
		val |= USI_OPTION_CLKREQ_ON;
		writel(val, usi->regs + USI_OPTION);
	}
'''
new = '''	/* Continuously provide the clock to USI IP w/o gating */
	if (usi->clkreq_on) {
		/*
		 * ztOS beyond1lte: USI_OPTION written whole, CLKREQ_ON only
		 * (0x2), as Samsung's kernel does on this phone (samsung.c
		 * l.1624-1627, a412cfaf8). The boot loader leaves 0x1 here
		 * (reading of 2026-12-12); bit 0 is not documented and is not
		 * kept. CLKSTOP_ON is cleared as before.
		 */
		writel(USI_OPTION_CLKREQ_ON, usi->regs + USI_OPTION);
	}
'''
if s.count(old) != 1:
    sys.exit('patch-exynos-usi-option: no unique match in exynos_usi_enable')
s = s.replace(old, new)
path.write_text(s)

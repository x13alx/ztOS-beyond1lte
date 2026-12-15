#!/usr/bin/env python3
# Écrit pour ztOS beyond1lte, 2026-12-12 (docs/versions/06-socle.md, marche S2
# de la ligne 1 de la 0.6, le socle) ; revu le 2026-12-14 (section 18 : un
# symbole à nous, copie seulement si le fichier diffère). Notre code.
"""clk: install our Exynos 9820 clock driver in the kernel tree.

Copies kernel/beyond1lte/clk/clk-exynos9820-ztos.c to
drivers/clk/samsung/ and kernel/beyond1lte/clk/samsung,exynos9820-ztos.h to
include/dt-bindings/clock/, and adds its symbol ZTOS_EXYNOS9820_CLK (bool:
the Samsung clock framework of Linux 7.3.7 is bool and exports nothing,
drivers/clk/samsung/Kconfig l.3-4, l.75-77) to the Kconfig and the Makefile
of that directory.

Applied to every profile, so that the source tree stays the same. Without
the symbol (SOCLE=0, the recovery, the rescue BOOT) nothing is built; with
it and without a "samsung,exynos9820-cmu-apm" node nothing probes, and the
probe writes no register anyway (see the driver's header).
The copy is redone only when our file differs: an unchanged file keeps its
date and is not rebuilt (rule 13). The Kconfig and Makefile lines are added
once (marker).

  patch-clk-exynos9820-ztos.py KERNEL_TREE [REPO_ROOT]
"""
from pathlib import Path
import shutil
import sys

MARK = '# ztos beyond1lte: Exynos 9820 clocks'
tree = Path(sys.argv[1])
root = Path(sys.argv[2]) if len(sys.argv) > 2 else Path(__file__).resolve().parent.parent
src = root / 'kernel/beyond1lte/clk'
d = tree / 'drivers/clk/samsung'

KCONF = MARK + ''' (scripts/patch-clk-exynos9820-ztos.py)
config ZTOS_EXYNOS9820_CLK
	bool "Exynos 9820 clocks, block by block (ztOS, Galaxy S10)"
	depends on EXYNOS_ARM64_COMMON_CLK
	help
	  Our clock driver for the Exynos 9820: only the clocks one of our
	  drivers uses, block by block (first block: CMU_APM, for the clock of
	  the AP-to-APM mailbox). Its probe writes no register.

'''
MAKE = MARK + ' (scripts/patch-clk-exynos9820-ztos.py)\n' \
    'obj-$(CONFIG_ZTOS_EXYNOS9820_CLK)\t+= clk-exynos9820-ztos.o\n'

# refuse before changing anything
k = d / 'Kconfig'
ks = k.read_text()
k_old = 'config EXYNOS_ACPM_CLK\n'
if MARK not in ks and ks.count(k_old) != 1:
    sys.exit('patch-clk-exynos9820-ztos: no unique match in ' + str(k))
mk = d / 'Makefile'
ms = mk.read_text()
m_old = 'obj-$(CONFIG_EXYNOS_ARM64_COMMON_CLK)\t+= clk-exynos850.o\n'
if MARK not in ms and ms.count(m_old) != 1:
    sys.exit('patch-clk-exynos9820-ztos: no unique match in ' + str(mk))

for name, dest in (('clk-exynos9820-ztos.c', d),
                   ('samsung,exynos9820-ztos.h', tree / 'include/dt-bindings/clock')):
    ours, there = src / name, dest / name
    if not there.exists() or there.read_bytes() != ours.read_bytes():
        shutil.copyfile(ours, there)

if MARK not in ks:
    k.write_text(ks.replace(k_old, KCONF + k_old))
if MARK not in ms:
    mk.write_text(ms.replace(m_old, m_old + MAKE))

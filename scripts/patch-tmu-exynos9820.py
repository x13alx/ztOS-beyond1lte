#!/usr/bin/env python3
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-13
# (lot « BOOT de sécurité », docs/etudes/etude-surchauffe.md point 4).
"""Put our read-only Exynos 9820 TMU driver in the kernel tree.

Copies kernel/beyond1lte/tmu/zt_tmu_exynos9820.c to
drivers/thermal/samsung/ and adds its symbol ZTOS_EXYNOS9820_TMU (bool,
built in: the zones must exist even before the modules are loaded) to the
Kconfig and the Makefile of that directory. Without the symbol (TMU=0, the
recovery, the rescue BOOT) nothing is built.

Applied to every profile, so that the source tree stays the same. The copy
is redone whenever our file differs (the source may change); the Kconfig and
Makefile lines are added once.
    python3 -I scripts/patch-tmu-exynos9820.py KERNEL_SRC
"""
from pathlib import Path
import shutil
import sys

ROOT = Path(__file__).resolve().parent.parent
src = Path(sys.argv[1])
d = src / 'drivers/thermal/samsung'
ours = ROOT / 'kernel/beyond1lte/tmu/zt_tmu_exynos9820.c'
dest = d / 'zt_tmu_exynos9820.c'
# copied only when it differs: an unchanged file keeps its date, and is not
# rebuilt (rule 13)
if not dest.exists() or dest.read_bytes() != ours.read_bytes():
    shutil.copyfile(ours, dest)

KCONF = '''
config ZTOS_EXYNOS9820_TMU
	bool "Exynos 9820 TMU, read only (ztOS, Galaxy S10)"
	depends on THERMAL_OF
	depends on HAS_IOMEM
	help
	  Reads the two TMU blocks of the Exynos 9820 (never writes them) and
	  gives the thermal core the zones of the original ROM: BIG, MID,
	  LITTLE, G3D, ISP. Trips and polling come from the device tree.
'''
MAKE = 'obj-$(CONFIG_ZTOS_EXYNOS9820_TMU)\t\t+= zt_tmu_exynos9820.o\n'

k = d / 'Kconfig'
s = k.read_text()
if 'config ZTOS_EXYNOS9820_TMU' not in s:
    k.write_text(s + KCONF)
m = d / 'Makefile'
s = m.read_text()
if 'zt_tmu_exynos9820.o' not in s:
    m.write_text(s + MAKE)
print('patch-tmu-exynos9820: in place')

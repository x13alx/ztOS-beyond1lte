#!/usr/bin/env python3
# Écrit pour ztOS beyond1lte, 2026-12-12 (docs/versions/052-max77705.md,
# marche 2 de la ligne 4 de la 0.5.2). Notre code ; la règle vient des projets
# qui ont la puce en service, cités plus bas.
"""max77705: accept the beyond1lte's chip, revision 2 only.

Linux 7.3.7 (drivers/mfd/max77705.c l.108-109) binds only PASS3 and refuses
the Galaxy S10's MAX77705 with "Rev.0x2 is not tested": PMICID1 0x15,
PMICREV 0x02 (releves/console-b1-2c.log l.92-93). For Samsung this is MD15
PASS2, the newest of its three known parts (LineageOS
android_kernel_samsung_exynos9820 a412cfaf8, drivers/mfd/max77705.c l.75-78:
{0x5,0x3} MD05 PASS3, {0x5,0x4} MD05 PASS4, {0x15,0x2} MD15 PASS2).
Revision 2 is in service on the same SoC and chip with the mainline core:
omnipha/linux-exynos9820-upstream 20f4947 and pulpoff/linux-beyond0lte
e4852ec3, include/linux/mfd/max77705-private.h:60
(MAX77705_SUPPORTED_REVISIONS = PASS2 | PASS3) and drivers/mfd/max77705.c
l.107-109. Ours accepts revision 2 and nothing else (decision of
2026-12-12, Q4): this kernel only runs on this phone.

Applied to every profile, so that the source tree stays the same: without a
"maxim,max77705" node (MAX77705=0, the recovery) the driver never probes.
Idempotent: the marker below says it is already there.
"""
from pathlib import Path
import sys

MARK = 'ztos beyond1lte: MD15 PASS2 only'
path = Path(sys.argv[1]) / 'drivers/mfd/max77705.c'
s = path.read_text()
if MARK in s:
    sys.exit(0)

old = '''	pmic_rev = pmic_rev_value & MAX77705_REVISION_MASK;
	if (pmic_rev != MAX77705_PASS3)
		return dev_err_probe(dev, -ENODEV, "Rev.0x%x is not tested\\n", pmic_rev);
'''
new = '''	pmic_rev = pmic_rev_value & MAX77705_REVISION_MASK;
	/* ztos beyond1lte: MD15 PASS2 only (scripts/patch-max77705-rev2.py) */
	if (pmic_rev != MAX77705_PASS2)
		return dev_err_probe(dev, -ENODEV, "Rev.0x%x is not tested\\n", pmic_rev);
	dev_info(dev, "Rev.0x%x accepted (beyond1lte)\\n", pmic_rev);
'''
if s.count(old) != 1:
    sys.exit('patch-max77705-rev2: no unique match in ' + str(path))
path.write_text(s.replace(old, new))

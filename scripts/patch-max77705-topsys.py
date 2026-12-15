#!/usr/bin/env python3
# Écrit pour ztOS beyond1lte, 2026-12-12 (docs/versions/06-max77705-irq.md,
# partie A). Notre code.
"""max77705: one more cell, the beyond1lte's topsys interrupts.

Linux 7.3.7 (drivers/mfd/max77705.c l.18-22) creates three cells (rgb,
charger, haptic) and hands them the core's interrupt domain (l.124-126).
This adds a fourth, bound by compatible only to our module
max77705-topsys-b1lte (kernel/beyond1lte/topsys), which uses the TOP
source (index 1) and the core's regmap.

Applied to every profile, so that the source tree stays the same. Without a
"ztos,max77705-topsys-b1lte" node (TOPSYS=0), mfd-core creates the cell
without an of_node and warns once (mfd-core.c l.220-221), as it already does
for the rgb cell; its name "max77705-topsys" matches no driver, so nothing
binds. Idempotent: the marker below says it is already there.
"""
from pathlib import Path
import sys

MARK = 'ztos beyond1lte: topsys cell'
path = Path(sys.argv[1]) / 'drivers/mfd/max77705.c'
s = path.read_text()
if MARK in s:
    sys.exit(0)

old = '''	MFD_CELL_OF("max77705-haptic", NULL, NULL, 0, 0, "maxim,max77705-haptic"),
};
'''
new = '''	MFD_CELL_OF("max77705-haptic", NULL, NULL, 0, 0, "maxim,max77705-haptic"),
	/* ztos beyond1lte: topsys cell (scripts/patch-max77705-topsys.py) */
	MFD_CELL_OF("max77705-topsys", NULL, NULL, 0, 0, "ztos,max77705-topsys-b1lte"),
};
'''
if s.count(old) != 1:
    sys.exit('patch-max77705-topsys: no unique match in ' + str(path))
path.write_text(s.replace(old, new))

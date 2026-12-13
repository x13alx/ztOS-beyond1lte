#!/usr/bin/env python3
# Écrit pour ztOS beyond1lte, 2026-12-12 (docs/versions/052-max77705.md,
# section 14, marche 3 de la ligne 4 de la 0.5.2). Notre code ; la valeur
# vient de l'arbre d'origine du téléphone et du pilote de Samsung, cités.
"""max77693-haptic: cap the MAX77705 motor drive at Samsung's 75 %.

Linux 7.3.7 (drivers/input/misc/max77693-haptic.c l.259-261, l.75,
l.177) maps a force-feedback magnitude m (0..0xffff) to a PWM duty of
(period + period * m / 0x10000) / 2: 50 % at rest (no drive for the LRA in
external PWM mode) and 100 % at full magnitude.

Samsung never goes above 75 % on this phone: its device tree gives
haptic,duty[0] = 0x8f0d (36621 ns) for haptic,period[0] = 0xbebc (48828 ns),
haptic,normal_ratio = 0x4b (75) (releves/06-live.dts l.16080-16091), and
its driver uses that duty as the maximum (LineageOS
android_kernel_samsung_exynos9820 a412cfaf8, drivers/motor/sec_haptic.c
l.48-71: duty = period / 2 + (max_duty - period / 2) * intensity / MAX,
and max77705_haptic.c l.298-300: max_duty = pdata->duty).

Halving the magnitude term for the MAX77705 gives exactly Samsung's line:
duty = period / 2 + period * m / 0x40000, so 50 % at rest and 36620 ns
(75 %) at m = 0xffff, against Samsung's 36621 ns. The 95 % "overdrive"
of Samsung (haptic,overdrive_ratio = 0x5f) is not offered.

MAX77693 and MAX77843 are untouched (this kernel only runs on this phone,
but the other variants keep their mainline behaviour). Applied to every
profile so that the source tree stays the same: without a
"maxim,max77705-haptic" node (VIBREUR=0) the driver never probes.
Idempotent: the marker below says it is already there.
"""
from pathlib import Path
import sys

MARK = 'ztos beyond1lte: MAX77705 drive capped at 75 %'
path = Path(sys.argv[1]) / 'drivers/input/misc/max77693-haptic.c'
s = path.read_text()
if MARK in s:
    sys.exit(0)

old = '''	period_mag_multi = (u64)pargs.period * haptic->magnitude;
	haptic->pwm_duty = (unsigned int)(period_mag_multi >>
						MAX_MAGNITUDE_SHIFT);
'''
new = '''	period_mag_multi = (u64)pargs.period * haptic->magnitude;
	haptic->pwm_duty = (unsigned int)(period_mag_multi >>
						MAX_MAGNITUDE_SHIFT);
	/* ztos beyond1lte: MAX77705 drive capped at 75 % (Samsung's
	 * haptic,duty 0x8f0d of 0xbebc; scripts/patch-max77693-haptic-plafond.py) */
	if (haptic->dev_type == TYPE_MAX77705)
		haptic->pwm_duty /= 2;
'''
if s.count(old) != 1:
    sys.exit('patch-max77693-haptic-plafond: no unique match in ' + str(path))
path.write_text(s.replace(old, new))

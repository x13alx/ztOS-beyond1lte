#!/usr/bin/env python3
# Provenance : omnipha/linux-exynos9820-upstream (https://github.com/omnipha/linux-exynos9820-upstream, GPL-2.0, base chiffathefox), commit 20f4947, drivers/pinctrl/samsung/pinctrl-exynos-arm64.c l.1240-1394, pinctrl-samsung.c l.1511-1512, pinctrl-samsung.h l.403
"""pinctrl-samsung: Exynos 9820 bank table (samsung,exynos9820-pinctrl).

Mainline 7.3.7 has no 9820 table, and none of its tables matches the
PERIC0/PERIC1 banks (docs/etudes/etude-capteurs-2.md, 3.2). This adds OM's table
as is: eight controllers, indexed by the pinctrlN aliases of the stock tree
(0 ALIVE, 1 AUD, 2 CMGP, 3 FSYS0, 4 FSYS1, 5 PERIC0, 6 PERIC1, 7 VTS).
Its offsets are those of Samsung's exynos9820_pin_banks0..7 (SAM a412cfa);
scripts/test-pinctrl-exynos9820.sh checks both.

Data only: nothing probes it unless a node carries the compatible. Our
ALIVE controller keeps samsung,exynos990-pinctrl.
"""
from pathlib import Path
import sys

d = Path(sys.argv[1]) / 'drivers/pinctrl/samsung'
MARK = '/* pin banks of exynos9820 pin-controller 0 (ALIVE) */'

TABLE = '''/* pin banks of exynos9820 pin-controller 0 (ALIVE) */
static const struct samsung_pin_bank_data exynos9820_pin_banks0[] __initconst = {
	GS101_PIN_BANK_EINTW(8, 0x000, "gpa0", 0x00, 0x00),
	GS101_PIN_BANK_EINTW(8, 0x020, "gpa1", 0x04, 0x08),
	GS101_PIN_BANK_EINTW(8, 0x040, "gpa2", 0x08, 0x10),
	GS101_PIN_BANK_EINTW(8, 0x060, "gpa3", 0x0c, 0x18),
	GS101_PIN_BANK_EINTW(2, 0x080, "gpa4", 0x10, 0x20),
	EXYNOS850_PIN_BANK_EINTN(7, 0x0A0, "gpq0"),
	EXYNOS850_PIN_BANK_EINTN(6, 0x0C0, "etc0"),
};

/* pin banks of exynos9820 pin-controller 1 (AUD) */
static const struct samsung_pin_bank_data exynos9820_pin_banks1[] __initconst = {
	GS101_PIN_BANK_EINTG(5, 0x000, "gpb0", 0x00, 0x00),
	GS101_PIN_BANK_EINTG(8, 0x020, "gpb1", 0x04, 0x08),
	GS101_PIN_BANK_EINTG(4, 0x040, "gpb2", 0x08, 0x10),
};

/* pin banks of exynos9820 pin-controller 2 (CMGP) */
static const struct samsung_pin_bank_data exynos9820_pin_banks2[] __initconst = {
	GS101_PIN_BANK_EINTW(1, 0x000, "gpm0", 0x00, 0x00),
	GS101_PIN_BANK_EINTW(1, 0x020, "gpm1", 0x04, 0x04),
	GS101_PIN_BANK_EINTW(1, 0x040, "gpm2", 0x08, 0x08),
	GS101_PIN_BANK_EINTW(1, 0x060, "gpm3", 0x0C, 0x0C),
	GS101_PIN_BANK_EINTW(1, 0x080, "gpm4", 0x10, 0x10),
	GS101_PIN_BANK_EINTW(1, 0x0A0, "gpm5", 0x14, 0x14),
	GS101_PIN_BANK_EINTW(1, 0x0C0, "gpm6", 0x18, 0x18),
	GS101_PIN_BANK_EINTW(1, 0x0E0, "gpm7", 0x1C, 0x1C),
	GS101_PIN_BANK_EINTW(1, 0x100, "gpm8", 0x20, 0x20),
	GS101_PIN_BANK_EINTW(1, 0x120, "gpm9", 0x24, 0x24),
	GS101_PIN_BANK_EINTW(1, 0x140, "gpm10", 0x28, 0x28),
	GS101_PIN_BANK_EINTW(1, 0x160, "gpm11", 0x2C, 0x2C),
	GS101_PIN_BANK_EINTW(1, 0x180, "gpm12", 0x30, 0x30),
	GS101_PIN_BANK_EINTW(1, 0x1A0, "gpm13", 0x34, 0x34),
	GS101_PIN_BANK_EINTW(1, 0x1C0, "gpm14", 0x38, 0x38),
	GS101_PIN_BANK_EINTW(1, 0x1E0, "gpm15", 0x3C, 0x3C),
	GS101_PIN_BANK_EINTW(1, 0x200, "gpm16", 0x40, 0x40),
	GS101_PIN_BANK_EINTW(1, 0x220, "gpm17", 0x44, 0x44),
	GS101_PIN_BANK_EINTW(1, 0x240, "gpm18", 0x48, 0x48),
	GS101_PIN_BANK_EINTW(1, 0x260, "gpm19", 0x4C, 0x4C),
	GS101_PIN_BANK_EINTW(1, 0x280, "gpm20", 0x50, 0x50),
	GS101_PIN_BANK_EINTW(1, 0x2A0, "gpm21", 0x54, 0x54),
	GS101_PIN_BANK_EINTW(1, 0x2C0, "gpm22", 0x58, 0x58),
	GS101_PIN_BANK_EINTW(1, 0x2E0, "gpm23", 0x5C, 0x5C),
	GS101_PIN_BANK_EINTW(1, 0x300, "gpm24", 0x60, 0x60),
	GS101_PIN_BANK_EINTW(1, 0x320, "gpm25", 0x64, 0x64),
	GS101_PIN_BANK_EINTW(1, 0x340, "gpm26", 0x68, 0x68),
	GS101_PIN_BANK_EINTW(1, 0x360, "gpm27", 0x6C, 0x6C),
	GS101_PIN_BANK_EINTW(1, 0x380, "gpm28", 0x70, 0x70),
	GS101_PIN_BANK_EINTW(1, 0x3A0, "gpm29", 0x74, 0x74),
	GS101_PIN_BANK_EINTW(1, 0x3C0, "gpm30", 0x78, 0x78),
	GS101_PIN_BANK_EINTW(1, 0x3E0, "gpm31", 0x7C, 0x7C),
};

/* pin banks of exynos9820 pin-controller 3 (FSYS0) */
static const struct samsung_pin_bank_data exynos9820_pin_banks3[] __initconst = {
	GS101_PIN_BANK_EINTG(6, 0x000, "gpf0", 0x00, 0x00),
};

/* pin banks of exynos9820 pin-controller 4 (FSYS1) */
static const struct samsung_pin_bank_data exynos9820_pin_banks4[] __initconst = {
	GS101_PIN_BANK_EINTG(6, 0x000, "gpf1", 0x00, 0x00),
	GS101_PIN_BANK_EINTG(3, 0x020, "gpf2", 0x04, 0x08),
	GS101_PIN_BANK_EINTG(3, 0x040, "gpf3", 0x08, 0x0C),
};

/* pin banks of exynos9820 pin-controller 5 (PERIC0) */
static const struct samsung_pin_bank_data exynos9820_pin_banks5[] __initconst = {
	GS101_PIN_BANK_EINTG(8, 0x000, "gpp0", 0x00, 0x00),
	GS101_PIN_BANK_EINTG(8, 0x020, "gpp1", 0x04, 0x08),
	GS101_PIN_BANK_EINTG(8, 0x040, "gpp2", 0x08, 0x10),
	GS101_PIN_BANK_EINTG(5, 0x060, "gpp3", 0x0C, 0x18),
	GS101_PIN_BANK_EINTG(8, 0x080, "gpg0", 0x10, 0x20),
	GS101_PIN_BANK_EINTG(8, 0x0A0, "gpg1", 0x14, 0x28),
	GS101_PIN_BANK_EINTG(7, 0x0C0, "gpg2", 0x18, 0x30),
	GS101_PIN_BANK_EINTG(4, 0x0E0, "gpg4", 0x1C, 0x38),
};

/* pin banks of exynos9820 pin-controller 6 (PERIC1) */
static const struct samsung_pin_bank_data exynos9820_pin_banks6[] __initconst = {
	GS101_PIN_BANK_EINTG(8, 0x000, "gpp4", 0x00, 0x00),
	GS101_PIN_BANK_EINTG(8, 0x020, "gpp5", 0x04, 0x08),
	GS101_PIN_BANK_EINTG(4, 0x040, "gpp6", 0x08, 0x10),
	GS101_PIN_BANK_EINTG(8, 0x060, "gpc0", 0x0C, 0x14),
	GS101_PIN_BANK_EINTG(8, 0x080, "gpc1", 0x10, 0x1C),
	GS101_PIN_BANK_EINTG(4, 0x0A0, "gpd0", 0x14, 0x24),
	GS101_PIN_BANK_EINTG(7, 0x0C0, "gpg3", 0x18, 0x28),
	GS101_PIN_BANK_EINTG(8, 0x0E0, "gph0", 0x1C, 0x30),
	GS101_PIN_BANK_EINTG(5, 0x100, "gph1", 0x20, 0x38),
};

/* pin banks of exynos9820 pin-controller 7 (VTS) */
static const struct samsung_pin_bank_data exynos9820_pin_banks7[] __initconst = {
	GS101_PIN_BANK_EINTG(4, 0x000, "gpv0", 0x00, 0x00),
};

static const struct samsung_pin_ctrl exynos9820_pin_ctrl[] __initconst = {
	{
		/* pin-controller instance 0 ALIVE data */
		.pin_banks	= exynos9820_pin_banks0,
		.nr_banks	= ARRAY_SIZE(exynos9820_pin_banks0),
		.eint_wkup_init	= exynos_eint_wkup_init,
		.suspend	= gs101_pinctrl_suspend,
		.resume		= gs101_pinctrl_resume,
	}, {
		/* pin-controller instance 1 AUD data */
		.pin_banks	= exynos9820_pin_banks1,
		.nr_banks	= ARRAY_SIZE(exynos9820_pin_banks1),
	}, {
		/* pin-controller instance 2 CMGP data */
		.pin_banks	= exynos9820_pin_banks2,
		.nr_banks	= ARRAY_SIZE(exynos9820_pin_banks2),
		.eint_wkup_init	= exynos_eint_wkup_init,
		.suspend	= gs101_pinctrl_suspend,
		.resume		= gs101_pinctrl_resume,
	}, {
		/* pin-controller instance 3 FSYS0 data */
		.pin_banks	= exynos9820_pin_banks3,
		.nr_banks	= ARRAY_SIZE(exynos9820_pin_banks3),
		.eint_gpio_init	= exynos_eint_gpio_init,
		.suspend	= gs101_pinctrl_suspend,
		.resume		= gs101_pinctrl_resume,
	}, {
		/* pin-controller instance 4 FSYS1 data */
		.pin_banks	= exynos9820_pin_banks4,
		.nr_banks	= ARRAY_SIZE(exynos9820_pin_banks4),
		.eint_gpio_init	= exynos_eint_gpio_init,
		.suspend	= gs101_pinctrl_suspend,
		.resume		= gs101_pinctrl_resume,
	}, {
		/* pin-controller instance 5 PERIC0 data */
		.pin_banks	= exynos9820_pin_banks5,
		.nr_banks	= ARRAY_SIZE(exynos9820_pin_banks5),
		.eint_gpio_init	= exynos_eint_gpio_init,
		.suspend	= gs101_pinctrl_suspend,
		.resume		= gs101_pinctrl_resume,
	}, {
		/* pin-controller instance 6 PERIC1 data */
		.pin_banks	= exynos9820_pin_banks6,
		.nr_banks	= ARRAY_SIZE(exynos9820_pin_banks6),
		.eint_gpio_init	= exynos_eint_gpio_init,
		.suspend	= gs101_pinctrl_suspend,
		.resume		= gs101_pinctrl_resume,
	}, {
		/* pin-controller instance 7 VTS data */
		.pin_banks	= exynos9820_pin_banks7,
		.nr_banks	= ARRAY_SIZE(exynos9820_pin_banks7),
	},
};

const struct samsung_pinctrl_of_match_data exynos9820_of_data __initconst = {
	.ctrl		= exynos9820_pin_ctrl,
	.num_ctrl	= ARRAY_SIZE(exynos9820_pin_ctrl),
};

'''

files = {n: (d / n).read_text() for n in
         ('pinctrl-exynos-arm64.c', 'pinctrl-samsung.c', 'pinctrl-samsung.h')}
done = [MARK in files['pinctrl-exynos-arm64.c'],
        '"samsung,exynos9820-pinctrl"' in files['pinctrl-samsung.c'],
        'exynos9820_of_data;' in files['pinctrl-samsung.h']]
if all(done):
    sys.exit(0)
if any(done):
    sys.exit('patch-pinctrl-exynos9820: tree partly patched, start from a clean tree')

def rep(name, old, new):
    s = files[name]
    if s.count(old) != 1:
        sys.exit('patch-pinctrl-exynos9820: no unique match in %s for:\n%s' % (name, old))
    files[name] = s.replace(old, new)

anchor = '''const struct samsung_pinctrl_of_match_data exynos9810_of_data __initconst = {
	.ctrl		= exynos9810_pin_ctrl,
	.num_ctrl	= ARRAY_SIZE(exynos9810_pin_ctrl),
};

'''
rep('pinctrl-exynos-arm64.c', anchor, anchor + TABLE)
rep('pinctrl-samsung.c', '''	{ .compatible = "samsung,exynos990-pinctrl",
''', '''	{ .compatible = "samsung,exynos9820-pinctrl",
		.data = &exynos9820_of_data },
	{ .compatible = "samsung,exynos990-pinctrl",
''')
rep('pinctrl-samsung.h', '''extern const struct samsung_pinctrl_of_match_data exynos990_of_data;
''', '''extern const struct samsung_pinctrl_of_match_data exynos9820_of_data;
extern const struct samsung_pinctrl_of_match_data exynos990_of_data;
''')
for n, s in files.items():
    (d / n).write_text(s)

#!/usr/bin/env python3
"""s3c2410_wdt : le chien de garde du cluster 0 de l'Exynos 9820 (Galaxy S10).

Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12
(0.6, ligne 10, marche K2 : docs/versions/06-veille.md, section 3.1 et
section 5, W1 à W4).

Valeurs, recoupées trois fois :
- Samsung (k9820 a412cfa, drivers/watchdog/s3c2410_wdt.c, drv_data_exynos9_v1,
  « exynos9-v1-wdt ») : CLUSTER0_NONCPU_INT_EN 0x1244 bit 2 (le PMU laisse la
  réinitialisation passer quand le bit est à 1), RST_STAT 0x0404 bit 24
  (CLUSTER0 WDTRESET), WTCLRINT présent ;
- notre relevé (releves/06-live.dts l.12586-12595) : watchdog_cl0@10050000,
  « samsung,exynos9-v1-wdt », SPI 0x1d0, 30 s ;
- B0 (pulpoff/linux-beyond0lte afb7f3a2a, drv_data_exynos9820_cl0) : mêmes
  valeurs, en service sur le S10e.
Dans le pilote de 7.3.7, le masque inversé (mask_reset_inv) donne la même
écriture que s3c2410wdt_noncpu_int_en de Samsung : bit à 1 pour laisser
passer la réinitialisation, à 0 pour la masquer. Pas de bit de compteur dans
le PMU (Samsung : « DISABLE register was removed »).
"""
import sys
from pathlib import Path

p = Path(sys.argv[1]) / 'drivers/watchdog/s3c2410_wdt.c'
s = p.read_text()
MARQUE = 'drv_data_exynos9820_cl0_zt'

ANCRE_DATA = 'static const struct s3c2410_wdt_variant drv_data_exynos990_cl0 = {'
DATA = '''/* ztOS beyond1lte (0.6, K2) : Exynos 9820, cluster 0 ; valeurs de Samsung
 * (drv_data_exynos9_v1), voir scripts/patch-wdt-exynos9820.py */
static const struct s3c2410_wdt_variant drv_data_exynos9820_cl0_zt = {
	.mask_reset_reg = 0x1244,	/* CLUSTER0_NONCPU_INT_EN */
	.mask_bit = 2,
	.mask_reset_inv = true,
	.rst_stat_reg = EXYNOS5_RST_STAT_REG_OFFSET,	/* 0x0404 */
	.rst_stat_bit = 24,		/* CLUSTER0 WDTRESET */
	.quirks = QUIRK_HAS_WTCLRINT_REG | QUIRK_HAS_PMU_MASK_RESET |
		  QUIRK_HAS_PMU_RST_STAT,
};

'''
ANCRE_OF = '''	{ .compatible = "samsung,exynos990-wdt",
	  .data = &drv_data_exynos990_cl0 },
'''
OF = '''	{ .compatible = "samsung,exynos9820-wdt",
	  .data = &drv_data_exynos9820_cl0_zt },
'''

if MARQUE in s:
    if s.count(MARQUE) != 2:
        sys.exit('patch-wdt-exynos9820 : appliqué à moitié, arbre à refaire')
    sys.exit(0)
if s.count(ANCRE_DATA) != 1 or s.count(ANCRE_OF) != 1 or 'samsung,exynos9820-wdt' in s:
    sys.exit('patch-wdt-exynos9820 : s3c2410_wdt.c pas comme attendu (7.3.7)')
s = s.replace(ANCRE_DATA, DATA + ANCRE_DATA).replace(ANCRE_OF, OF + ANCRE_OF)
p.write_text(s)

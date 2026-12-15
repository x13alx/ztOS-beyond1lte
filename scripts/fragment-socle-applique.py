#!/usr/bin/env python3
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-14
# (shell 11, demande du shell 1 : le câblage SOCLE en applicateur, comme
# TMU110). Notre code.
"""Pose SOCLE=0|1 (le socle : ACPM, horloges, PMIC, RTC, fréquences, horloges
des capteurs) dans scripts/build-boot-b1lte.sh, pour le shell 1 (fichier
carrefour : ce script ne s'applique qu'à sa demande). Points 1 à 10 de
scripts/fragment-socle-build-boot.sh ; le point 11 (TMU110) a son propre
applicateur (fragment-tmu110-applique.py), à poser d'abord.

Usage : fragment-socle-applique.py BUILD_BOOT FRAGMENT

  BUILD_BOOT : scripts/build-boot-b1lte.sh (modifié sur place)
  FRAGMENT   : scripts/fragment-socle-build-boot.sh (d'où viennent les
               fonctions choix_socle, modules_socle, controle_config_socle,
               controle_cmdline_socle, controle_dtb_socle, controle_dtb_dvfs)

Ce qu'il pose, SOCLE=0 par défaut (rien du socle, BOOT inchangé) :
  1. les fonctions, dans un bloc « # >>> socle » … « # <<< socle » ;
  2. le choix SO (profil root seulement ; SOCLE=1 exige TMU=1, et CAM=1 ou
     CAM06=1 exigent SOCLE=1 : les sorties CIS_CLKn viennent du socle) ;
  3. les correctifs, tous les profils : ACPM (trois parties), pilote
     d'horloges, S2MPS19, RTC ;
  4. l'arbre : socle, puis fréquences (SOCLE=1 et TMU=1) ;
  5. la configuration : pilote d'horloges intégré ; cpufreq, schedutil,
     refroidissement par cpufreq (SOCLE=1) ;
  6. regulator_ignore_unused sur la ligne de commande (SOCLE=1) ;
  7. controle_dtb_tmu : cooling-maps admises dans big, mid et g3d avec
     SOCLE=1 (leur contenu est vérifié par controle_dtb_dvfs) ;
  8. les modules (profil root, SOCLE=1) : exynos-mailbox, acpm-protocol,
     sec-acpm, s2mps19-ztos-regulator (dans l'arbre), zt_cpufreq_exynos9820,
     zt_g3d_exynos9820, zt_cis_exynos9820 (hors arbre), dans SOCLE_MODS,
     ajouté à ROOT_MODS sur une ligne à lui ; jamais dans l'initramfs ;
  9. les contrôles : configuration, ligne de commande, marques des
     correctifs, DTB du socle et des fréquences.
Tout ou rien : chaque texte cherché doit être là une fois, sinon rien n'est
écrit. Idempotent (marque « SOCLE (shell 11) »).
"""
from pathlib import Path
import re
import sys

MARK = 'SOCLE (shell 11'
bb, frag = Path(sys.argv[1]), Path(sys.argv[2])
s = bb.read_text()
if MARK in s:
    sys.exit(0)
if 'TMU110 (décision de x13alx' not in s:
    sys.exit('fragment-socle : TMU110 absent de ' + str(bb) + ' : fragment-tmu110-applique.py d\'abord')

f = frag.read_text()
m = re.search(r'^# >>> socle\n(.*?)^# choix_tmu110 VALEUR TM', f, re.S | re.M)
if not m:
    sys.exit('fragment-socle : fonctions du socle introuvables dans ' + str(frag))
FUNCS = ('# >>> socle\n# ' + MARK + ', 2026-12-14) : scripts/fragment-socle-build-boot.sh, points 1 à 10\n'
         + m.group(1) + '# <<< socle\n')
for fn in ('choix_socle()', 'modules_socle()', 'controle_config_socle()', 'controle_cmdline_socle()',
           'controle_dtb_socle()', 'controle_dtb_dvfs()'):
    if fn not in FUNCS:
        sys.exit('fragment-socle : ' + fn + ' absente du bloc extrait')

CHOIX = r'''# SOCLE (shell 11) : le socle (06-socle.md), SOCLE=0 par défaut ; SOCLE=1 :
# profil root, avec TMU=1 (les fréquences citent les points du TMU) ; la
# caméra (CAM=1, CAM06=1) prend ses horloges au socle, elle exige SOCLE=1
SO=$(choix_socle "${SOCLE:-0}" "$PROFILE") || exit 1
if [ "$SO" = 1 ] && [ "$TM" != 1 ]; then echo "SOCLE=1 : demande TMU=1 (fréquences et refroidissement)" >&2; exit 1; fi
if [ "$SO" = 0 ] && { [ "$CA" = 1 ] || [ "$CU" = 1 ]; }; then
	echo "CAM=1 ou CAM06=1 : demande SOCLE=1 (les horloges CIS_CLKn viennent du socle)" >&2; exit 1
fi
if [ "$SO" = 1 ]; then echo "SOCLE=1 : ACPM, horloges, PMIC, RTC, fréquences par le noyau ; modules chargés par zsocle-b1lte avec le témoin seulement"
else echo "socle absent (SOCLE=0) : zacpm-b1lte seul"; fi
'''

PATCHES = r'''# SOCLE (shell 11) : correctifs du socle, tous les profils (sans nœud, rien ne sonde)
python3 -I "$ROOT/scripts/patch-acpm-exynos9820.py" "$SRC"
python3 -I "$ROOT/scripts/patch-clk-exynos9820-ztos.py" "$SRC" "$ROOT"
python3 -I "$ROOT/scripts/patch-sec-s2mps19.py" "$SRC" "$ROOT"
python3 -I "$ROOT/scripts/patch-rtc-s5m-s2mps19.py" "$SRC"
'''

DTS = r'''[ "$SO" = 0 ] || printf '#include "exynos9820-beyond1lte-socle.dtsi"\n' >> "$E/$DTS"	# SOCLE (shell 11)
[ "$SO" = 0 ] || [ "$TM" = 0 ] || printf '#include "exynos9820-beyond1lte-dvfs.dtsi"\n' >> "$E/$DTS"
'''

CFG = r'''# SOCLE (shell 11) : le pilote d'horloges intégré (sonde sans écriture) ;
# cpufreq, schedutil, refroidissement par cpufreq, aucun pilote cpufreq du noyau
if [ "$SO" = 1 ]; then
	cfg --enable ZTOS_EXYNOS9820_CLK
	cfg --enable CPU_FREQ --enable CPU_FREQ_GOV_SCHEDUTIL --enable CPU_FREQ_DEFAULT_GOV_SCHEDUTIL \
		--enable CPU_THERMAL --enable CPU_FREQ_THERMAL --disable CPUFREQ_DT --disable ARM_SCMI_CPUFREQ
else
	cfg --disable ZTOS_EXYNOS9820_CLK
fi
'''

CMD = '[ "$SO" = 0 ] || CMDLINE="$CMDLINE regulator_ignore_unused"\t# SOCLE (shell 11)\n'

TRIPS_OLD = ('\t\t\t[ "$(fdtget -l "$b" $z 2>/dev/null)" = trips ] ||\n'
             '\t\t\t{ echo "tmu : $z, d\'autres points que « $t », ou un refroidissement" >&2; return 1; }\n')
TRIPS_NEW = ('\t\t\t{ [ "$(fdtget -l "$b" $z 2>/dev/null)" = trips ] ||\n'
             '\t\t\t  { [ "${SO:-0}" = 1 ] && case $zone in big|mid|g3d) true ;; *) false ;; esac &&\n'
             '\t\t\t    [ "$(fdtget -l "$b" $z 2>/dev/null | LC_ALL=C sort | paste -sd\' \')" = "cooling-maps trips" ]; }; } ||\t# SOCLE (shell 11)\n'
             '\t\t\t{ echo "tmu : $z, d\'autres points que « $t », ou un refroidissement" >&2; return 1; }\n')

MODS = r'''# SOCLE (shell 11) : les modules du socle (profil root, SOCLE=1), sur liste
# noire, chargés par zsocle-b1lte avec le témoin seulement ; jamais dans
# l'initramfs
SOCLE_MODS=
if [ "$SO" = 1 ]; then
	make -j"$(nproc)" O=$KOUT drivers/mailbox/exynos-mailbox.ko drivers/firmware/samsung/acpm-protocol.ko \
		drivers/mfd/sec-acpm.ko drivers/regulator/s2mps19-ztos-regulator.ko >> "$LOG" 2>&1 ||
		{ grep -nE '\*\*\*|error:|Error [0-9]|undefined' "$LOG" | head -40; exit 1; }
	cp $KOUT/drivers/mailbox/exynos-mailbox.ko $KOUT/drivers/firmware/samsung/acpm-protocol.ko \
		$KOUT/drivers/mfd/sec-acpm.ko $KOUT/drivers/regulator/s2mps19-ztos-regulator.ko "$WORK/root-modules/"
	for d in cpufreq clk; do
		rm -rf "${WORK:?}/socle-$d"
		mkdir -p "$WORK/socle-$d"
		case $d in
		cpufreq) cp "$B1LTE"/cpufreq/zt-dvfs-table.h "$B1LTE"/cpufreq/zt_cpufreq_exynos9820.c \
			"$B1LTE"/cpufreq/zt_g3d_exynos9820.c "$B1LTE"/cpufreq/Kbuild "$WORK/socle-$d/" ;;
		clk) cp "$B1LTE"/clk/zt_cis_exynos9820.c "$B1LTE"/clk/Kbuild "$WORK/socle-$d/" ;;
		esac
		make -j"$(nproc)" O=$KOUT M="$WORK/socle-$d" W=1 modules >> "$LOG" 2>&1 ||
			{ grep -nE '\*\*\*|error:|Error [0-9]|undefined|warning:' "$LOG" | head -40; exit 1; }
	done
	grep -nE 'zt_(cpufreq|g3d|cis)_exynos9820.c.*warning:' "$LOG" && { echo "root : un module du socle compile avec des avertissements" >&2; exit 1; }
	cp "$WORK"/socle-cpufreq/zt_cpufreq_exynos9820.ko "$WORK"/socle-cpufreq/zt_g3d_exynos9820.ko \
		"$WORK"/socle-clk/zt_cis_exynos9820.ko "$WORK/root-modules/"
	SOCLE_MODS="exynos-mailbox.ko acpm-protocol.ko sec-acpm.ko s2mps19-ztos-regulator.ko zt_cpufreq_exynos9820.ko zt_g3d_exynos9820.ko zt_cis_exynos9820.ko"
fi
'''
ROOTMODS_OLD = 'ROOT_MODS="$ROOT_MODS $MEM_MODS $CHIEN_MODS"\n'
ROOTMODS_NEW = ROOTMODS_OLD + 'ROOT_MODS="$ROOT_MODS $SOCLE_MODS"\t# SOCLE (shell 11)\n'

CTRL = r'''# SOCLE (shell 11) : configuration, ligne de commande, correctifs, DTB
controle_config_socle "$KOUT/.config" "$SO" || exit 1
controle_cmdline_socle "$CMDLINE" "$SO" || exit 1
grep -q "ztos beyond1lte: Exynos 9820 ACPM" "$SRC/drivers/firmware/samsung/exynos-acpm.c" &&
	grep -q "ztos beyond1lte: Exynos 9820 DVFS" "$SRC/drivers/firmware/samsung/exynos-acpm-dvfs.c" &&
	grep -q "ztos beyond1lte: Exynos 9820 PMIC" "$SRC/drivers/firmware/samsung/exynos-acpm-pmic.c" &&
	grep -q "config ZTOS_EXYNOS9820_CLK" "$SRC/drivers/clk/samsung/Kconfig" &&
	grep -q "ztos beyond1lte: S2MPS19 RTC" "$SRC/drivers/rtc/rtc-s5m.c" ||
	{ echo "socle : un correctif absent de $SRC" >&2; exit 1; }
DTC=$SRC/$KOUT/scripts/dtc/dtc controle_dtb_socle "$DTB" "$SO" || exit 1
DTC=$SRC/$KOUT/scripts/dtc/dtc controle_dtb_dvfs "$DTB" "$SO" "$TM" || exit 1
'''

TMU110_CTRL = 'DTC=$SRC/$KOUT/scripts/dtc/dtc controle_dtb_tmu110 "$DTB" "$T110" "$TM" || exit 1\n'

edits = [
    ('# <<< tmu\n', '# <<< tmu\n' + FUNCS),
    ('elif [ "$TM" = 1 ]; then echo "TMU110=0 : point critique à 115 °C (retour en arrière demandé)"; fi\n',
     'elif [ "$TM" = 1 ]; then echo "TMU110=0 : point critique à 115 °C (retour en arrière demandé)"; fi\n' + CHOIX),
    ('python3 -I "$ROOT/scripts/patch-tmu-exynos9820.py" "$SRC"\n',
     'python3 -I "$ROOT/scripts/patch-tmu-exynos9820.py" "$SRC"\n' + PATCHES),
    ('[ "$T110" = 0 ] || printf \'#include "exynos9820-beyond1lte-tmu-110.dtsi"\\n\' >> "$E/$DTS"\n',
     '[ "$T110" = 0 ] || printf \'#include "exynos9820-beyond1lte-tmu-110.dtsi"\\n\' >> "$E/$DTS"\n' + DTS),
    ('if [ "$TM" = 1 ]; then cfg --enable ZTOS_EXYNOS9820_TMU; else cfg --disable ZTOS_EXYNOS9820_TMU; fi\n',
     'if [ "$TM" = 1 ]; then cfg --enable ZTOS_EXYNOS9820_TMU; else cfg --disable ZTOS_EXYNOS9820_TMU; fi\n' + CFG),
    ('cfg --set-str CMDLINE "$CMDLINE"\n', CMD + 'cfg --set-str CMDLINE "$CMDLINE"\n'),
    (TRIPS_OLD, TRIPS_NEW),
    (ROOTMODS_OLD, MODS + ROOTMODS_NEW),
    (TMU110_CTRL, TMU110_CTRL + CTRL),
]
for old, new in edits:
    if s.count(old) != 1:
        sys.exit('fragment-socle : %d occurrence(s) au lieu de 1 dans %s : %s'
                 % (s.count(old), bb, old.splitlines()[0]))
    s = s.replace(old, new)
bb.write_text(s)

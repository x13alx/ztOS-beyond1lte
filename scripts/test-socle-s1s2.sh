#!/bin/bash
# test-socle-s1s2.sh : essai à vide des marches S1 (ACPM) et S2 (CMU_APM) du
# socle (docs/versions/06-socle.md, section 11). Écrit pour ztOS beyond1lte
# par x13alx, avec Claude (Anthropic), 2026-12-12. Dans WSL.
#
#   bash scripts/test-socle-s1s2.sh [--no-build]
#
# Sur des COPIES des sources de Linux 7.3.7 (~/src/linux-7.3.7, jamais
# modifié) et contre l'arbre construit ~/src/b1-build/linux-7.3.7/out-b1
# (lu seulement). Variables : ZT_K (sources), ZT_O (arbre construit).
# Contrôles :
#   1. les deux correctifs : appliqués, idempotents, refus sans le texte ;
#   2. les deux pilotes compilés seuls, W=1, sans avertissement (sauf
#      --no-build) ;
#   3. la sonde de CMU_APM n'écrit rien : ni clk_name, ni clk_regs, ni
#      option_offset, ni auto_clock_gate ; sélecteurs et diviseur en lecture
#      seule ; une seule porte, celle de la boîte aux lettres ;
#   4. l'arbre matériel complet se compile avec le fichier du socle ; la SRAM
#      n'a pas de compatible ; la boîte aux lettres prend la porte 6.
set -u
R=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
K=${ZT_K:-$HOME/src/linux-7.3.7}
O=${ZT_O:-$HOME/src/b1-build/linux-7.3.7/out-b1}
BUILD=1; [ "${1:-}" = --no-build ] && BUILD=0
T=$(mktemp -d) || exit 1
trap 'rm -rf -- "${T:?}"' EXIT
OK=0 KO=0
ok() { OK=$((OK + 1)); echo "OK  $*"; }
ko() { KO=$((KO + 1)); echo "KO  $*"; }
[ -d "$K/drivers/clk/samsung" ] && [ -x "$O/scripts/dtc/dtc" ] || { echo "sources ($K) ou arbre construit ($O) absents"; exit 2; }
CC="make -s -C $O ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- W=1"

# 1. correctifs
A=$T/acpm; mkdir -p "$A/drivers/firmware/samsung"
cp "$K"/drivers/firmware/samsung/*.[ch] "$A/drivers/firmware/samsung/"
python3 -I "$R/scripts/patch-acpm-exynos9820.py" "$A" && cp "$A/drivers/firmware/samsung/exynos-acpm.c" "$T/a1" &&
	python3 -I "$R/scripts/patch-acpm-exynos9820.py" "$A" && cmp -s "$T/a1" "$A/drivers/firmware/samsung/exynos-acpm.c" &&
	ok "patch-acpm-exynos9820 : appliqué, idempotent" || ko "patch-acpm-exynos9820"
n=$(diff "$K/drivers/firmware/samsung/exynos-acpm.c" "$A/drivers/firmware/samsung/exynos-acpm.c" | grep -c '^>')
d=$(diff "$K/drivers/firmware/samsung/exynos-acpm.c" "$A/drivers/firmware/samsung/exynos-acpm.c" | grep -c '^<')
# +11 : S1 ; +36 -1 : S6, la table des opérations du 9820 ; +1 : PMIC du
# 9820 (test-socle-s6.sh)
[ "$n" = 48 ] && [ "$d" = 1 ] && ok "exynos-acpm.c : +48 lignes, une seule remplacée (handle.ops)" || ko "exynos-acpm.c : +$n -$d"
B=$T/vide; mkdir -p "$B/drivers/firmware/samsung"; echo "rien" > "$B/drivers/firmware/samsung/exynos-acpm.c"
python3 -I "$R/scripts/patch-acpm-exynos9820.py" "$B" 2>/dev/null && ko "patch-acpm sur un fichier étranger : accepté" || ok "patch-acpm sur un fichier étranger : refusé"

C=$T/clk; mkdir -p "$C/drivers/clk/samsung" "$C/include/dt-bindings/clock"
cp "$K"/drivers/clk/samsung/{clk.h,clk-pll.h,clk-cpu.h,clk-exynos-arm64.h,Makefile,Kconfig} "$C/drivers/clk/samsung/"
python3 -I "$R/scripts/patch-clk-exynos9820-ztos.py" "$C" "$R" && cp "$C/drivers/clk/samsung/Makefile" "$T/m1" &&
	python3 -I "$R/scripts/patch-clk-exynos9820-ztos.py" "$C" "$R" && cmp -s "$T/m1" "$C/drivers/clk/samsung/Makefile" &&
	ok "patch-clk-exynos9820-ztos : appliqué, idempotent" || ko "patch-clk-exynos9820-ztos"
[ "$(grep -c 'clk-exynos9820-ztos.o' "$C/drivers/clk/samsung/Makefile")" = 1 ] &&
	cmp -s "$R/kernel/beyond1lte/clk/clk-exynos9820-ztos.c" "$C/drivers/clk/samsung/clk-exynos9820-ztos.c" &&
	ok "pilote et Makefile en place (une ligne)" || ko "pilote ou Makefile"
# section 18 de 06-socle.md : le pilote a son symbole (rien de compilé sans
# SOCLE=1), et une seconde passe ne touche pas la date du pilote (règle 13)
grep -q '^obj-$(CONFIG_ZTOS_EXYNOS9820_CLK)[[:space:]]*+= clk-exynos9820-ztos.o$' "$C/drivers/clk/samsung/Makefile" &&
	[ "$(grep -c '^config ZTOS_EXYNOS9820_CLK$' "$C/drivers/clk/samsung/Kconfig")" = 1 ] &&
	sed -n '/^config ZTOS_EXYNOS9820_CLK$/,/^config EXYNOS_ACPM_CLK$/p' "$C/drivers/clk/samsung/Kconfig" | grep -q '^	bool ' &&
	ok "symbole ZTOS_EXYNOS9820_CLK (bool), pilote compilé seulement avec lui" || ko "symbole ZTOS_EXYNOS9820_CLK"
touch -d '2020-01-01' "$C/drivers/clk/samsung/clk-exynos9820-ztos.c"
python3 -I "$R/scripts/patch-clk-exynos9820-ztos.py" "$C" "$R" &&
	[ "$(date -r "$C/drivers/clk/samsung/clk-exynos9820-ztos.c" +%Y)" = 2020 ] &&
	ok "pilote inchangé : pas recopié (date gardée)" || ko "pilote recopié sans changement"
Cv=$T/clkvide; mkdir -p "$Cv/drivers/clk/samsung" "$Cv/include/dt-bindings/clock"
echo rien > "$Cv/drivers/clk/samsung/Makefile"; echo rien > "$Cv/drivers/clk/samsung/Kconfig"
python3 -I "$R/scripts/patch-clk-exynos9820-ztos.py" "$Cv" "$R" 2>/dev/null; rc=$?
[ $rc != 0 ] && [ ! -e "$Cv/drivers/clk/samsung/clk-exynos9820-ztos.c" ] &&
	ok "patch-clk sur un arbre étranger : refusé, rien copié" || ko "patch-clk sur un arbre étranger : code $rc"

# 2. compilation
if [ "$BUILD" = 1 ]; then
	( cd "$A/drivers/firmware/samsung" &&
	  printf 'obj-m += zacpm-essai.o\nzacpm-essai-y := exynos-acpm.o exynos-acpm-pmic.o exynos-acpm-dvfs.o exynos-acpm-tmu.o\nccflags-y += -I$(src)\n' > Kbuild &&
	  $CC M="$PWD" -j"$(nproc)" modules ) > "$T/b1" 2>&1
	[ -f "$A/drivers/firmware/samsung/zacpm-essai.ko" ] && ! grep -q 'warning:' "$T/b1" && modinfo "$A/drivers/firmware/samsung/zacpm-essai.ko" | grep -q 'Csamsung,exynos9820-acpm-ipc$' &&
		ok "ACPM compilé, W=1, sans avertissement, alias 9820" || { ko "ACPM : compilation"; head -n 20 "$T/b1"; }
	( cd "$C/drivers/clk/samsung" && printf 'obj-m += clk-exynos9820-ztos.o\nccflags-y += -I$(src) -I%s/include\n' "$C" > Kbuild &&
	  $CC M="$PWD" clk-exynos9820-ztos.o ) > "$T/b2" 2>&1
	[ -f "$C/drivers/clk/samsung/clk-exynos9820-ztos.o" ] && ! grep -q 'warning:' "$T/b2" &&
		ok "CMU_APM compilé, W=1, sans avertissement" || { ko "CMU_APM : compilation"; head -n 20 "$T/b2"; }
fi

# 3. la sonde n'écrit rien (lecture du source, bloc apm_cmu_info)
S=$R/kernel/beyond1lte/clk/clk-exynos9820-ztos.c
info=$(sed -n '/^static const struct samsung_cmu_info apm_cmu_info/,/^};/p' "$S")
grep -qE '\.(clk_name|clk_regs|nr_clk_regs|option_offset|auto_clock_gate|suspend_regs|gate_dbg_offset|drcg_offset|memclk_offset)[[:space:]]*=' <<<"$info" &&
	ko "apm_cmu_info : un champ qui fait écrire la sonde" || ok "apm_cmu_info : ni clk_name, ni clk_regs, ni option, ni mode automatique"
m=$(grep -c 'MUX_F(' "$S") mr=$(grep -A1 'MUX_F(' "$S" | grep -c 'CLK_MUX_READ_ONLY')
[ "$m" -ge 1 ] && [ "$m" = "$mr" ] && ! grep -qE '^\s*MUX\(' "$S" && ok "$m sélecteurs, tous CLK_MUX_READ_ONLY" || ko "sélecteurs : $m, dont $mr en lecture seule"
dv=$(grep -c 'DIV_F(' "$S") dr=$(grep -A1 'DIV_F(' "$S" | grep -c 'CLK_DIVIDER_READ_ONLY')
[ "$dv" -ge 1 ] && [ "$dv" = "$dr" ] && ! grep -qE '^\s*DIV\(' "$S" && ok "$dv diviseur(s), CLK_DIVIDER_READ_ONLY" || ko "diviseurs : $dv, dont $dr en lecture seule"
g=$(grep -cE '^\s*GATE\(' "$S")
[ "$g" = 1 ] && grep -A2 -E '^\s*GATE\(' "$S" | grep -q 'APM_CLK_CON_GAT_MAILBOX_AP, 21' && ! grep -q CLK_IS_CRITICAL "$S" &&
	ok "une seule porte (0x205c, bit 21), aucune critique" || ko "portes : $g"
grep -q 'APM_CLK_CON_GAT_MAILBOX_AP	0x205c' "$S" && grep -q 'APM_CLK_CON_MUX_BUS		0x100c' "$S" && grep -q 'APM_CLK_CON_DIV_BUS		0x180c' "$S" &&
	ok "adresses de Samsung (0x205c, 0x100c, 0x180c)" || ko "adresses"

# 4. arbre matériel
D=$T/dt; mkdir -p "$D/inc/dt-bindings/clock"
cp "$R"/kernel/beyond1lte/*.dts "$R"/kernel/beyond1lte/*.dtsi "$D/"
cp "$R/kernel/beyond1lte/clk/samsung,exynos9820-ztos.h" "$D/inc/dt-bindings/clock/"
# comme le BOOT installé (RTC=1, MAX77705=1, TMU=1) : le socle s'ajoute à
# zrtc et au TMU, il ne les exclut plus (06-socle.md section 18)
for f in rtc max77705 tmu socle; do
	printf '#include "exynos9820-beyond1lte-%s.dtsi"\n' "$f" >> "$D/exynos9820-beyond1lte.dts"
done
( cd "$D" && cpp -nostdinc -undef -D__DTS__ -x assembler-with-cpp -I inc -I "$K/include" -I "$K/scripts/dtc/include-prefixes" \
	exynos9820-beyond1lte.dts > b.pre.dts && "$O/scripts/dtc/dtc" -I dts -O dtb -o b.dtb b.pre.dts ) > "$T/d" 2>&1
if [ -f "$D/b.dtb" ]; then
	ok "arbre matériel compilé avec le socle"
	grep -iE 'socle|15800000|15900000|2039000|acpm|mailbox' "$T/d" && ko "dtc : avertissement sur un nœud du socle" || ok "dtc : aucun avertissement sur les nœuds du socle"
	fdtget "$D/b.dtb" /soc@0/sram@2039000 compatible > /dev/null 2>&1 && ko "SRAM avec un compatible (mmio-sram la réserverait)" || ok "SRAM sans compatible"
	[ "$(fdtget -t x "$D/b.dtb" /soc@0/mailbox@15900000 clocks | cut -d' ' -f2)" = 6 ] && ok "boîte aux lettres : porte 6 de cmu_apm" || ko "boîte aux lettres : horloge"
	[ "$(fdtget -t s "$D/b.dtb" /soc@0/mailbox@15900000 compatible | tr '\0' ' ')" = "samsung,exynos9820-mbox samsung,exynos850-mbox" ] &&
		ok "boîte aux lettres : disposition Exynos 850" || ko "boîte aux lettres : compatible $(fdtget -t s "$D/b.dtb" /soc@0/mailbox@15900000 compatible)"
	fdtget -t s "$D/b.dtb" /firmware/power-management compatible | grep -qx 'samsung,exynos9820-acpm-ipc' && ok "ACPM sous /firmware" || ko "ACPM"
	[ "$(fdtget -t s "$D/b.dtb" /soc@0/rtc@203c000 compatible 2>/dev/null)" = ztos,beyond1lte-s2mps19-rtc ] &&
		fdtget -l "$D/b.dtb" /thermal-zones 2>/dev/null | grep -qx big-thermal &&
		ok "le socle s'ajoute à zrtc et au TMU (même arbre)" || ko "zrtc ou le TMU absents de l'arbre avec le socle"
	fdtget "$D/b.dtb" /firmware/power-management assigned-clock-rates > /dev/null 2>&1 && ko "assigned-clock-rates présent (contrat de la ligne 13)" || ok "aucun assigned-clock-rates"
else
	ko "arbre matériel : $(head -n 5 "$T/d")"
fi

# 5. le fragment pour build-boot-b1lte.sh (scripts/fragment-socle-build-boot.sh)
. "$R/scripts/fragment-socle-build-boot.sh"
export DTC=$O/scripts/dtc/dtc
[ "$(choix_socle "" root)" = 0 ] && [ "$(choix_socle 0 recovery)" = 0 ] && [ "$(choix_socle 1 root)" = 1 ] &&
	! choix_socle 1 recovery >/dev/null 2>&1 && ! choix_socle 2 root >/dev/null 2>&1 && ! choix_socle on root >/dev/null 2>&1 &&
	ok "choix_socle : 0 par défaut, 1 pour root seulement, le reste refusé" || ko "choix_socle"
if [ -f "$D/b.dtb" ]; then
	# le même arbre sans le socle
	sed '/exynos9820-beyond1lte-socle.dtsi/d' "$D/exynos9820-beyond1lte.dts" > "$D/sans.dts"
	( cd "$D" && cpp -nostdinc -undef -D__DTS__ -x assembler-with-cpp -I inc -I "$K/include" -I "$K/scripts/dtc/include-prefixes" \
		sans.dts > s.pre.dts && "$DTC" -I dts -O dtb -o s.dtb s.pre.dts ) > "$T/d0" 2>&1
	controle_dtb_socle "$D/b.dtb" 1 && controle_dtb_socle "$D/s.dtb" 0 &&
		ok "controle_dtb_socle : arbre avec (SO=1) et sans (SO=0) acceptés" || ko "controle_dtb_socle refuse un arbre juste"
	! controle_dtb_socle "$D/b.dtb" 0 2>/dev/null && ! controle_dtb_socle "$D/s.dtb" 1 2>/dev/null &&
		ok "controle_dtb_socle : nœuds du socle sans SOCLE=1 refusés, et l'inverse" || ko "controle_dtb_socle accepte un arbre faux"
	# fautes posées une à une dans l'arbre du socle
	faute() {	# faute NOM NŒUD PROPRIÉTÉ [VALEUR…]
		cp "$D/b.dtb" "$D/f.dtb"; local nom=$1; shift
		fdtput "$@" 2>/dev/null || { ko "faute $nom : fdtput"; return; }
		controle_dtb_socle "$D/f.dtb" 1 2>/dev/null && ko "faute $nom : acceptée" || ok "faute $nom : refusée"
	}
	faute "SRAM en mmio-sram" -t s "$D/f.dtb" /soc@0/sram@2039000 compatible mmio-sram
	faute "tension sur une sortie" -t u "$D/f.dtb" /firmware/power-management/pmic/regulators/ldo19m regulator-min-microvolt 1800000
	faute "sortie always-on" "$D/f.dtb" /firmware/power-management/pmic/regulators/ldo18m regulator-always-on
	faute "assigned-clock-rates" -t u "$D/f.dtb" /firmware/power-management assigned-clock-rates 1000
	faute "PMIC wakeup-source" "$D/f.dtb" /firmware/power-management/pmic wakeup-source
	faute "boîte aux lettres sur une autre porte" -t u "$D/f.dtb" /soc@0/mailbox@15900000 clocks 1 5
fi
printf 'CONFIG_ZTOS_EXYNOS9820_CLK=y\nCONFIG_EXYNOS_MBOX=m\nCONFIG_EXYNOS_ACPM_PROTOCOL=m\nCONFIG_MFD_SEC_ACPM=m\nCONFIG_CPU_FREQ=y\nCONFIG_CPU_FREQ_GOV_SCHEDUTIL=y\nCONFIG_CPU_FREQ_DEFAULT_GOV_SCHEDUTIL=y\nCONFIG_CPU_THERMAL=y\nCONFIG_CPU_FREQ_THERMAL=y\nCONFIG_RTC_DRV_S5M=y\nCONFIG_RTC_SYSTOHC=y\n' > "$T/c1"
sed 's/EXYNOS_MBOX=m/EXYNOS_MBOX=y/' "$T/c1" > "$T/c2"
grep -v -e ZTOS_EXYNOS9820_CLK -e CONFIG_CPU_ "$T/c1" > "$T/c0"
controle_config_socle "$T/c1" 1 && controle_config_socle "$T/c0" 0 &&
	! controle_config_socle "$T/c2" 1 2>/dev/null && ! controle_config_socle "$T/c1" 0 2>/dev/null && ! controle_config_socle "$T/c0" 1 2>/dev/null &&
	ok "controle_config_socle : horloges intégrées avec SOCLE=1 seulement ; boîte aux lettres intégrée refusée" || ko "controle_config_socle"
L="console=tty0 clk_ignore_unused pd_ignore_unused zboot.acpm=on"
controle_cmdline_socle "$L" 0 && controle_cmdline_socle "$L regulator_ignore_unused" 1 &&
	! controle_cmdline_socle "$L" 1 2>/dev/null && ! controle_cmdline_socle "$L regulator_ignore_unused" 0 2>/dev/null &&
	! controle_cmdline_socle "$L regulator_ignore_unused regulator_ignore_unused" 1 2>/dev/null &&
	! controle_cmdline_socle "$L zboot.socle=on" 0 2>/dev/null &&
	ok "controle_cmdline_socle : regulator_ignore_unused une fois avec SOCLE=1, jamais sinon ; zboot.socle refusé" || ko "controle_cmdline_socle"
# la liste noire porte tous les modules que zsocle-b1lte charge
BL=$R/devices/samsung-beyond1lte/overlay/etc/modprobe.d/zsocle-b1lte.conf
manque=; for m in $(modules_socle); do grep -qx "blacklist $m" "$BL" || manque="$manque $m"; done
[ -z "$manque" ] && ok "liste noire : tous les modules du socle" || ko "liste noire : manque$manque"

echo "test-socle-s1s2 : $OK OK, $KO KO"
[ "$KO" = 0 ]

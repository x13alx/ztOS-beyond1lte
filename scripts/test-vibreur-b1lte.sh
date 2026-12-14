#!/bin/bash
# test-vibreur-b1lte : ligne 4 de la 0.5.2, marche 3 (le vibreur de la
# MAX77705 tenu par le noyau ; docs/versions/052-max77705.md, section 14).
# Écrit pour ztOS beyond1lte, 2026-12-12. Sans root, rien sur le téléphone.
# Durée : < 1 min (la partie C rejoue olddefconfig deux fois). Tout écart :
# KO, code 1.
#
#   scripts/test-vibreur-b1lte.sh            (dans WSL)
#
# P : le VRAI drivers/pwm/pwm-samsung.c de 7.3.7 (banc scripts/vibreur-sim)
#     rejoue les états du PWM que le pilote du vibreur demande dans la
#     simulation MAX77705 (scénario « vibreur », lignes « PWM » ; VIB_PWM=
#     fichier, sinon scripts/test-max77705-b1lte.sh est lancé pour les avoir),
#     depuis quatre états de départ du bloc (non relevé à ce jour) : seules
#     TCFG1 bits 4-7, TCON bits 8-11, TCNTB1 et TCMPB1 sont écrits.
# D : choix_vibreur, controle_dtb_vibreur, controle_dtb_max77705 (VO) et
#     controle_dtb_peric (VO), extraits tels quels de build-boot, sur des DTB
#     compilés (cpp, dtc) depuis nos fichiers, et sur des pièges.
# C : le bloc de configuration VIBREUR=1 de build-boot, rejoué sur une copie
#     de la configuration ENREGISTRÉE du BOOT visé (CONFIG_BOOT), dans
#     l'arbre KTREE ; sauté s'ils manquent. Câblage de VIBREUR dans
#     build-boot (grep). Le BOOT visé est ZTOS_BOOT et ZTOS_NOYAU de
#     VERSION ; sa configuration est le b1lte-sysdata.config dont le dossier
#     b1lte-sysdata.modules voisin dit ce numéro et cette série de noyau
#     (releves/phase2d de ce dépôt, puis de ~/src/*/). Jamais la .config de
#     l'arbre partagé, que chaque construction remplace (0.5.3.1 : C8 et C10
#     KO sur la .config d'un autre BOOT ; demande de x13alx du 2026-12-13).
#     C8 et C10 ne supposent rien de PWM_SAMSUNG au départ : le .config est
#     gardé d'une construction à l'autre, avec ou sans vibreur.
# Z : zvib-b1lte (overlay) avec de faux modprobe, devmem, i2ctransfer et
#     sysfs : off, dry (défaut), on, garde, refus ; lire en lecture seule.
# L : controle_vibreur de layer.sh, sur une racine faite de la surcouche, et
#     ses pièges.
# Variables : LINUX (~/src/linux-7.3.7), KTREE (~/src/b1-build/linux-7.3.7),
# CONFIG_BOOT (configuration enregistrée du BOOT visé, voir C), VIB_PWM.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
LINUX=${LINUX:-$HOME/src/linux-7.3.7}
KTREE=${KTREE:-$HOME/src/b1-build/linux-7.3.7}
BOOT_VISE=$(sed -n 's/^ZTOS_BOOT=//p' "$SRC/VERSION")
NOYAU_VISE=$(sed -n 's/^ZTOS_NOYAU=//p' "$SRC/VERSION")
config_boot_vise() {	# la configuration enregistrée du BOOT #BOOT_VISE, ou rien
	local c d
	[ -n "$BOOT_VISE" ] && [ -n "$NOYAU_VISE" ] || return 0
	for c in "$SRC/releves/phase2d/b1lte-sysdata.config" "$HOME"/src/*/releves/phase2d/b1lte-sysdata.config; do
		d=${c%.config}.modules
		if [ -f "$c" ] && [ "$(cat "$d/kernel.build" 2>/dev/null)" = "$BOOT_VISE" ] &&
			[ "$(cat "$d/kernel.release" 2>/dev/null)" = "7.3.7-ztos$NOYAU_VISE-beyond1lte" ]; then
			echo "$c"; return 0
		fi
	done
}
CONFIG_BOOT=${CONFIG_BOOT:-$(config_boot_vise)}
BB=$SRC/scripts/build-boot-b1lte.sh
L=$SRC/devices/samsung-beyond1lte/layer.sh
O=$SRC/devices/samsung-beyond1lte/overlay
PS=$SRC/scripts/vibreur-sim
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
SAUTE() { echo "--  $*"; }
vrai() { local n=$1; shift; if "$@"; then OK "$n"; else KO "$n"; fi; }
faux() { local n=$1; shift; if "$@"; then KO "$n"; else OK "$n"; fi; }
egal() { if [ "$2" = "$3" ]; then OK "$1"; else KO "$1 : attendu [$2], obtenu [$3]"; fi; }

[ -f "$LINUX/drivers/pwm/pwm-samsung.c" ] || { echo "KO  Linux 7.3.7 absent : $LINUX"; exit 1; }

# ---------------------------------------------------------------- P
echo "== P : pwm-samsung.c de 7.3.7, états du vibreur"
PW=$T/pwm.txt
if [ -n "${VIB_PWM:-}" ] && [ -s "$VIB_PWM" ]; then cp "$VIB_PWM" "$PW"
else VIB_PWM=$PW bash "$SRC/scripts/test-max77705-b1lte.sh" > "$T/m3.log" 2>&1 || { KO "P0 test-max77705-b1lte en échec"; tail -5 "$T/m3.log"; }; fi
egal "P0 états du PWM tirés de la simulation MAX77705 (0xffff, 0x8000, 0)" \
	"PWM 1 48828 36620 0 1|PWM 1 48828 30517 0 1|PWM 1 48828 30517 0 0" "$(paste -sd'|' "$PW" 2>/dev/null)"
I=$T/pinc
mkdir -p "$I/linux" "$I/clocksource"
for h in bitops clk export err io kernel module of platform_device pwm slab spinlock time; do
	echo '#include "kfake-pwm.h"' > "$I/linux/$h.h"
done
cp "$LINUX/include/clocksource/samsung_pwm.h" "$I/clocksource/"
PF=(-std=gnu11 -DCONFIG_OF=1 -I"$PS" -I"$I" -include "$PS/kfake-pwm.h")
if gcc "${PF[@]}" -w -c "$LINUX/drivers/pwm/pwm-samsung.c" -o "$T/pwm.o" &&
	gcc "${PF[@]}" -Wall -Wextra -Werror -c "$PS/banc-pwm.c" -o "$T/banc.o" &&
	gcc -o "$T/banc-pwm" "$T/pwm.o" "$T/banc.o"; then OK "P1 compilation (pilote tel quel, banc)"
else KO "P1 compilation"; echo "BILAN : $ok OK, $ko KO"; exit 1; fi
banc() {	# banc ÉTIQUETTE TCFG0 TCFG1 TCON TCNTB1 TCMPB1
	local e=$1; shift
	echo; echo "-- $e : départ $*"
	"$T/banc-pwm" "$@" < "$PW" > "$T/banc-$e.log" 2>&1
	local r=$?
	cat "$T/banc-$e.log"
	egal "$e : toutes les vérifications du banc" 0 "$r"
}
# H1 : valeurs de remise à zéro (TCFG0 0x0101 : prédiviseur 0 à 1) ; H2 :
# prédiviseur 0 ; H3 : d'autres canaux en service (TCON, TCFG1) ; H4 : le
# canal 1 laissé à 100 % (TCMPB1 = 0xffffffff : mise à jour manuelle forcée)
banc P2 0x00000101 0 0 0 0
banc P3 0x00000000 0 0 0 0
banc P4 0x00000101 0x00040004 0x0050000d 0 0
banc P5 0x00000101 0 0 0xffffffff 0xffffffff
egal "P6 H1 (prédiviseur 1, 13 MHz) : TCNTB1 641, TCMPB1 160 à 0xffff" "641 160" \
	"$(awk '/^REEL/ && /36620/ {for (i=1;i<=NF;i++) {if ($i=="TCNTB1") a=$(i+1); if ($i=="TCMPB1") b=$(i+1)}} END {gsub(",","",a); gsub(",","",b); print a, b}' "$T/banc-P2.log")"
egal "P7 H2 (prédiviseur 0, 26 MHz) : TCNTB1 1283, TCMPB1 320 à 0xffff" "1283 320" \
	"$(awk '/^REEL/ && /36620/ {for (i=1;i<=NF;i++) {if ($i=="TCNTB1") a=$(i+1); if ($i=="TCMPB1") b=$(i+1)}} END {gsub(",","",a); gsub(",","",b); print a, b}' "$T/banc-P3.log")"
t=$(awk '$1 == "ECRIT" && $3 == "TCON" {v=$6} END {print v}' "$T/banc-P4.log")
f=$(awk '$1 == "ECRIT" && $3 == "TCFG1" {v=$6} END {print v}' "$T/banc-P4.log")
egal "P8 H3 : TCON des autres canaux et TCFG1 des canaux 0 et 4 gardés" "0x0050000d 0x00040004" \
	"$(printf '0x%08x 0x%08x' $(( ${t:-0} & ~0xf00 )) $(( ${f:-0} )))"
egal "P9 écritures dans l'ordre (H1) : sonde, puis TCFG1, TCNTB1, TCMPB1, TCON, TCON (0xffff) ; TCMPB1 (0x8000) ; TCON (arrêt)" \
	"TCON TCFG1 TCNTB1 TCMPB1 TCON TCON TCNTB1 TCMPB1 TCON" \
	"$(awk '$1 == "ECRIT" {print $3}' "$T/banc-P2.log" | paste -sd' ')"

# ---------------------------------------------------------------- D
echo
echo "== D : build-boot, DTB du vibreur"
sed -n '/^# >>> max77705$/,/^# <<< max77705$/p' "$BB" > "$T/mo.sh"
sed -n '/^# >>> peric$/,/^# <<< peric$/p' "$BB" > "$T/peric.sh"
egal "D0 fonctions extraites de build-boot" "1 1 1 1" \
	"$(grep -c '^choix_vibreur() {$' "$T/mo.sh") $(grep -c '^controle_dtb_vibreur() {$' "$T/mo.sh") $(grep -c '^controle_dtb_max77705() {$' "$T/mo.sh") $(grep -c '^controle_dtb_peric() {$' "$T/peric.sh")"
# shellcheck disable=SC1090
. "$T/mo.sh"; . "$T/peric.sh"
egal "D1 choix_vibreur : vide, 0 recovery, 1 root avec MO=1 PE=1" "0 0 1" \
	"$(choix_vibreur '' root 0 0) $(choix_vibreur 0 recovery 0 0) $(choix_vibreur 1 root 1 1)"
n=0
for c in '1 root 0 1' '1 root 1 0' '1 recovery 1 1' '1 rescue2c 1 1' '2 root 1 1' 'oui root 1 1'; do
	# shellcheck disable=SC2086
	choix_vibreur $c >/dev/null 2>&1 && KO "D2 choix_vibreur $c accepté" || n=$((n + 1))
done
egal "D2 choix_vibreur refuse : sans MAX77705, sans PERIC, hors root, 2, oui" 6 "$n"

EX=$LINUX/arch/arm64/boot/dts/exynos
K=$SRC/kernel/beyond1lte
VD=$K/exynos9820-beyond1lte-vibreur.dtsi
dtb() {	# dtb NOM [dtsi du vibreur] : root, PERIC=1, MAX77705=1, et le vibreur si donné
	local w=$T/dt-$1
	rm -rf "${w:?}"; mkdir -p "$w"; cp -r "$EX/." "$w/"
	cp "$K/exynos9820.dtsi" "$K/exynos9820-beyond1lte.dts" "$K"/exynos9820-beyond1lte-*.dtsi "$w/"
	printf '\n#include "exynos9820-beyond1lte-usb.dtsi"\n#include "exynos9820-beyond1lte-muic.dtsi"\n' >> "$w/exynos9820-beyond1lte.dts"
	printf '#include "exynos9820-beyond1lte-%s.dtsi"\n' keys peric max77705 >> "$w/exynos9820-beyond1lte.dts"
	if [ -n "${2:-}" ]; then cp "$2" "$w/exynos9820-beyond1lte-vibreur.dtsi"; printf '#include "exynos9820-beyond1lte-vibreur.dtsi"\n' >> "$w/exynos9820-beyond1lte.dts"; fi
	rm -f "$T/$1.dtb"
	cpp -nostdinc -undef -x assembler-with-cpp -D__DTS__ -I "$w" -I "$LINUX/scripts/dtc/include-prefixes" \
		"$w/exynos9820-beyond1lte.dts" 2>/dev/null | dtc -q -I dts -O dtb -o "$T/$1.dtb" - 2>/dev/null && [ -s "$T/$1.dtb" ]
}
if dtb v1 "$VD" && dtb v0; then OK "D3 DTB compilés (cpp, dtc) : PERIC, MAX77705, avec et sans le vibreur"
else KO "D3 DTB non compilés"; echo "BILAN : $ok OK, $ko KO"; exit 1; fi
tout() {	# tout DTB VO : les trois contrôles de build-boot qui relisent le vibreur
	controle_dtb_peric "$1" 1 0 0 0 "$2" && controle_dtb_max77705 "$1" 1 "$2" && controle_dtb_vibreur "$1" "$2"
}
vrai "D4 avec le vibreur : peric, max77705 et vibreur acceptent avec VO=1" tout "$T/v1.dtb" 1
faux "D5 avec le vibreur : refusé avec VO=0" tout "$T/v1.dtb" 0 2>/dev/null
vrai "D6 sans le vibreur : acceptés avec VO=0" tout "$T/v0.dtb" 0
faux "D7 sans le vibreur : refusé avec VO=1" tout "$T/v0.dtb" 1 2>/dev/null
faux "D8 controle_dtb_peric : VO=1 sans PE=1 refusé" controle_dtb_peric "$T/v1.dtb" 0 0 0 0 1 2>/dev/null
faux "D9 controle_dtb_peric : VO=2 refusé" controle_dtb_peric "$T/v1.dtb" 1 0 0 0 2 2>/dev/null
egal "D10 relu : pwms, alimentation, broche" \
	"$(fdtget -t u "$T/v1.dtb" /soc@0/pwm@10510000 phandle) 1 48828 0|$(fdtget -t u "$T/v1.dtb" /regulator-vibreur phandle)|gpp3-1 2 1" \
	"$(fdtget -t u "$T/v1.dtb" /soc@0/i2c@15d60000/pmic@66/haptic pwms)|$(fdtget -t u "$T/v1.dtb" /soc@0/i2c@15d60000/pmic@66/haptic haptic-supply)|$(fdtget -t s "$T/v1.dtb" /soc@0/pinctrl@10430000/vib-pwm-pins samsung,pins) $(fdtget -t u "$T/v1.dtb" /soc@0/pinctrl@10430000/vib-pwm-pins samsung,pin-function) $(fdtget -t u "$T/v1.dtb" /soc@0/pinctrl@10430000/vib-pwm-pins samsung,pin-pud)"
# pièges : chaque altération du dtsi du vibreur doit être refusée par l'un
# des trois contrôles (VO=1)
n=0; np=0
while IFS= read -r p; do
	[ -n "$p" ] || continue
	np=$((np + 1))
	sed "$p" "$VD" > "$T/piege.dtsi"
	cmp -s "$T/piege.dtsi" "$VD" && { KO "D11 piège sans effet : $p"; continue; }
	if dtb piege "$T/piege.dtsi" && ! tout "$T/piege.dtb" 1 2>/dev/null; then n=$((n + 1))
	else KO "D11 piège accepté (ou non compilé) : $p"; fi
done <<'PIEGES'
s/pwms = <\&vib_pwm 1 48828 0>;/pwms = <\&vib_pwm 1 48000 0>;/
s/pwms = <\&vib_pwm 1 48828 0>;/pwms = <\&vib_pwm 0 48828 0>;/
s/pwms = <\&vib_pwm 1 48828 0>;/pwms = <\&vib_pwm 1 48828 1>;/
s/samsung,pwm-outputs = <1>;/samsung,pwm-outputs = <0 1>;/
s/compatible = "samsung,exynos4210-pwm";/compatible = "samsung,s3c6400-pwm";/
s/reg = <0x10510000 0x1000>;/reg = <0x10510000 0x100>;/
s/clocks = <\&oscclk>;//
s/clock-names = "timers";/clock-names = "timers"; status = "disabled";/
s/#pwm-cells = <3>;/#pwm-cells = <3>; pinctrl-names = "default"; pinctrl-0 = <\&vib_pwm_pins>;/
s/"gpp3-1"/"gpp3-0"/
s/samsung,pin-function = <2>;/samsung,pin-function = <1>;/
s/samsung,pin-pud = <1>;/samsung,pin-pud = <0>;/
s/samsung,pin-pud = <1>;/samsung,pin-pud = <1>; samsung,pin-drv = <0>;/
s/gpio = <\&gpg1 7 GPIO_ACTIVE_HIGH>;/gpio = <\&gpg1 6 GPIO_ACTIVE_HIGH>;/
s/gpio = <\&gpg1 7 GPIO_ACTIVE_HIGH>;/gpio = <\&gpg1 7 GPIO_ACTIVE_LOW>;/
s/\tregulator-always-on;//
s/regulator-boot-on;/regulator-boot-on; regulator-min-microvolt = <3300000>; regulator-max-microvolt = <3300000>;/
s/regulator-name = "haptic";/regulator-name = "vdd-motor";/
s/compatible = "maxim,max77705-haptic";/compatible = "maxim,max77843-haptic";/
s/haptic-supply = <\&vib_moteur>;//
s/pinctrl-0 = <\&vib_pwm_pins>;/pinctrl-0 = <>;/
s/^\thaptic {/\tleds { compatible = "maxim,max77705-rgb"; };\n\thaptic {/
s/^\thaptic {/\thaptic { status = "disabled";/
s/^\tvib_pwm_pins: vib-pwm-pins {/\tvib_moteur_pins: vib-moteur-pins { samsung,pins = "gpg1-7"; samsung,pin-function = <1>; };\n\tvib_pwm_pins: vib-pwm-pins {/
PIEGES
egal "D11 pièges refusés (période, canal, polarité, sorties, compatible, reg, horloge, status, pinctrl du PWM, broche, fonction, tirage, force, ligne et sens du moteur, always-on, tension, nom, compatible du vibreur, alimentation, état, voyants, vibreur désactivé, groupe de plus)" "$np" "$n"

# ---------------------------------------------------------------- C
echo
echo "== C : build-boot, câblage et configuration de VIBREUR=1"
vrai "C1 build-boot : syntaxe (bash -n)" bash -n "$BB"
vrai "C2 VO choisi après MO et PE" bash -c '
	a=$(grep -n "^PE=\$(choix_peric " "$1" | cut -d: -f1); b=$(grep -n "^MO=\$(choix_max77705 " "$1" | cut -d: -f1)
	c=$(grep -nxF "VO=\$(choix_vibreur \"\${VIBREUR:-0}\" \"\$PROFILE\" \"\$MO\" \"\$PE\") || exit 1" "$1" | cut -d: -f1)
	[ -n "$a" ] && [ -n "$b" ] && [ -n "$c" ] && [ "$a" -lt "$c" ] && [ "$b" -lt "$c" ]' _ "$BB"
vrai "C3 dtsi inclus après celui de la MAX77705" bash -c '
	a=$(grep -n "exynos9820-beyond1lte-max77705.dtsi.*>> \"\$E/\$DTS\"" "$1" | cut -d: -f1)
	b=$(grep -nxF "[ \"\$VO\" = 0 ] || printf '"'"'#include \"exynos9820-beyond1lte-vibreur.dtsi\"\\n'"'"' >> \"\$E/\$DTS\"" "$1" | cut -d: -f1)
	[ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]' _ "$BB"
vrai "C4 plafond appliqué à tous les profils, avant l'assemblage du DT" bash -c '
	a=$(grep -nxF "python3 -I \"\$ROOT/scripts/patch-max77693-haptic-plafond.py\" \"\$SRC\"" "$1" | cut -d: -f1); b=$(grep -n "^cp \"\$B1LTE/exynos9820.dtsi\"" "$1" | cut -d: -f1)
	[ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]' _ "$BB"
vrai "C5 modules : lot VIB_MODS dans ROOT_MODS, plafond vérifié dans la source" bash -c '
	grep -qxF "	VIB_MODS=\"pwm-samsung.ko ff-memless.ko max77693-haptic.ko\"" "$1" &&
	grep -qxF "ROOT_MODS=\"\$WLAN_MODS \$GPU_MODS \$SON_MODS \$BT_MODS \$VIB_MODS \$CAM_MODS \$REPOS_MODS \$RTC_MODS \$FLASH_MODS \$MODEM_MODS\"" "$1" &&
	grep -qF "grep -qF '"'"'ztos beyond1lte: MAX77705 drive capped at 75 %'"'"' drivers/input/misc/max77693-haptic.c" "$1"' _ "$BB"
vrai "C6 contrôles du DTB appelés avec VO" bash -c '
	grep -qxF "controle_dtb_peric \"\$DTBP\" \"\$PE\" \"\$HO\" \"\$FO\" \"\$BO\" \"\$VO\" || exit 1" "$1" &&
	grep -qxF "DTC=\$SRC/\$KOUT/scripts/dtc/dtc controle_dtb_max77705 \"\$DTB\" \"\$MO\" \"\$VO\" || exit 1" "$1" &&
	grep -qxF "controle_dtb_vibreur \"\$DTB\" \"\$VO\" || exit 1" "$1"' _ "$BB"
sed -n '/^# VIBREUR=1 (0.5.2, marche 3) : INPUT_MISC/,/^fi$/p' "$BB" > "$T/vib-cfg.sh"
egal "C7 bloc de configuration extrait (VO=1 et sinon)" "1 1" \
	"$(grep -c '^if \[ "\$VO" = 1 \]; then$' "$T/vib-cfg.sh") $(grep -c '^else$' "$T/vib-cfg.sh")"
if [ -n "$CONFIG_BOOT" ] && [ -f "$CONFIG_BOOT" ] && [ -f "$KTREE/Makefile" ] && [ ! -e "$KTREE/.config" ]; then
	echo "    configuration du BOOT : $CONFIG_BOOT (BOOT visé #$BOOT_VISE, noyau $NOYAU_VISE)"
	cfg_essai() {	# cfg_essai SORTIE VO [MODIF] : le bloc sur une copie de la .config du BOOT
		local o=$1 w=$T/w-${1##*/}
		mkdir -p "$o" "$w"; cp "$CONFIG_BOOT" "$o/.config"
		(
			cd "$KTREE" || exit 1
			KOUT=$o WORK=$w VO=$2 SRC=$KTREE
			export ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LC_ALL=C
			cfg() { ./scripts/config --file $KOUT/.config "$@"; }
			cfg --disable INPUT_MISC	# comme au début de build-boot
			[ -z "${3:-}" ] || eval "$3"
			make -s O="$o" olddefconfig >/dev/null 2>&1 || exit 1
			grep '^CONFIG_' "$o/.config" | sort > "$o/avant"
			# shellcheck source=/dev/null
			. "$T/vib-cfg.sh"
		) > "$o/sortie.txt" 2>&1
	}
	if cfg_essai "$T/k1" 1; then
		# hors PWM_SAMSUNG (=y ou =m au départ selon la construction
		# précédente), ce qui change ; puis PWM_SAMSUNG à l'arrivée
		egal "C8 VIBREUR=1 : ce qui change (hors PWM_SAMSUNG), et PWM_SAMSUNG=m à l'arrivée" \
			"CONFIG_INPUT_MAX77693_HAPTIC=m CONFIG_INPUT_MISC=y | CONFIG_PWM_SAMSUNG=m" \
			"$(diff "$T/k1/avant" <(grep '^CONFIG_' "$T/k1/.config" | sort) | grep '^[<>]' | sed 's/^[<>] //' |
				grep -v '^CONFIG_PWM_SAMSUNG=' | LC_ALL=C sort | paste -sd' ') | $(grep '^CONFIG_PWM_SAMSUNG=' "$T/k1/.config")"
		# le BOOT visé est construit avec VIBREUR=1 : le bloc rejoué
		# retrouve ses valeurs
		egal "C8b VIBREUR=1 : mêmes valeurs que le BOOT #$BOOT_VISE (INPUT_MISC, max77693-haptic, PWM_SAMSUNG, ff-memless)" \
			"$(grep -E '^CONFIG_(INPUT_MISC|INPUT_MAX77693_HAPTIC|PWM_SAMSUNG|INPUT_FF_MEMLESS)=' "$CONFIG_BOOT" | sort | paste -sd' ')" \
			"$(grep -E '^CONFIG_(INPUT_MISC|INPUT_MAX77693_HAPTIC|PWM_SAMSUNG|INPUT_FF_MEMLESS)=' "$T/k1/.config" | sort | paste -sd' ')"
		vrai "C9 ff-memless et le cœur MAX77705 déjà là (=m, =y)" bash -c 'grep -qx CONFIG_INPUT_FF_MEMLESS=m "$1" && grep -qx CONFIG_MFD_MAX77705=y "$1"' _ "$T/k1/.config"
	else KO "C8 VIBREUR=1 : bloc refusé"; sed 's/^/    /' "$T/k1/sortie.txt" | head; fi
	if cfg_essai "$T/k0" 0; then
		egal "C10 VIBREUR=0 : rien ne change hors PWM_SAMSUNG, remis intégré (=y)" " | CONFIG_PWM_SAMSUNG=y" \
			"$(diff "$T/k0/avant" <(grep '^CONFIG_' "$T/k0/.config" | sort) | grep '^[<>]' |
				grep -v '^[<>] CONFIG_PWM_SAMSUNG=' | paste -sd' ') | $(grep '^CONFIG_PWM_SAMSUNG=' "$T/k0/.config")"
	else KO "C10 VIBREUR=0 : bloc en erreur"; fi
	if cfg_essai "$T/k2" 1 'cfg --enable CLKSRC_SAMSUNG_PWM --enable COMPILE_TEST'; then
		KO "C11 CLKSRC_SAMSUNG_PWM intégré : accepté"
	else vrai "C11 CLKSRC_SAMSUNG_PWM intégré (COMPILE_TEST) : refusé" grep -q 'CLKSRC_SAMSUNG_PWM intégré\|options intégrées hors' "$T/k2/sortie.txt"; fi
	vrai "C12 arbre du noyau resté propre (aucune .config dedans)" test ! -e "$KTREE/.config"
else SAUTE "C8-C12 configuration enregistrée du BOOT #$BOOT_VISE (${CONFIG_BOOT:-introuvable}) ou arbre propre ($KTREE) absent"; fi

# ---------------------------------------------------------------- Z
echo
echo "== Z : zvib-b1lte"
S=$O/usr/local/sbin/zvib-b1lte
vrai "Z0 syntaxe (bash -n)" bash -n "$S"
Z=$T/z
zprep() {	# zprep : un faux système neuf ; modules et nœuds présents
	rm -rf "${Z:?}"; mkdir -p "$Z/ztos" "$Z/donnees" "$Z/etat" "$Z/run" "$Z/sys/module" "$Z/sys/class/input" \
		"$Z/dt/soc@0/pwm@10510000" "$Z/dt/soc@0/i2c@15d60000/pmic@66/haptic" "$Z/mod/7.3.7-t/extra" "$Z/bin" "$Z/batt"
	for m in pwm-samsung ff-memless max77693-haptic; do : > "$Z/mod/7.3.7-t/extra/$m.ko"; done
	: > "$Z/log"
	cat > "$Z/bin/modprobe" <<'EOF'
#!/bin/bash
echo "modprobe $*" >> "$ZL"
[ "${ZFAIL:-}" != "$1" ] || exit 1
mkdir -p "$ZS/module/${1//-/_}"
if [ "$1" = max77693-haptic ] && [ -z "${ZSANS:-}" ]; then
	mkdir -p "$ZS/module/ff_memless" "$ZS/class/input/input7"; echo max77693-haptic > "$ZS/class/input/input7/name"
fi
EOF
	cat > "$Z/bin/devmem" <<'EOF'
#!/bin/bash
echo "devmem $*" >> "$ZL"
[ "$#" = 2 ] && [ "$2" = 32 ] || { echo "devmem : forme interdite $*" >> "$ZL"; exit 9; }
case $1 in
0x10402020) echo "${ZGATE:-0x10200000}" ;;
0x10403014) echo 0x00000003 ;;
*) echo 0x00000000 ;;
esac
EOF
	cat > "$Z/bin/i2ctransfer" <<'EOF'
#!/bin/bash
echo "i2ctransfer $*" >> "$ZL"
case $4 in 0x02) echo 0x81 ;; 0x10) echo 0x82 ;; *) exit 1 ;; esac
EOF
	chmod 755 "$Z/bin/"*
	mkdir -p "$Z/devices/15d60000.i2c/i2c-9" "$Z/sys/bus/i2c/devices"
	ln -s "$Z/devices/15d60000.i2c/i2c-9" "$Z/sys/bus/i2c/devices/i2c-9"
}
zv() {	# zv COMMANDE : le script, tout redirigé vers le faux système
	ZL=$Z/log ZS=$Z/sys ZV_ZTOS=$Z/ztos ZV_DONNEES=$Z/donnees ZV_ETAT=$Z/etat ZV_RUN=$Z/run ZV_SYS=$Z/sys ZV_DT=$Z/dt \
		ZV_KREL=7.3.7-t ZV_MODULES=$Z/mod ZV_MODPROBE=$Z/bin/modprobe ZV_DEVMEM=$Z/bin/devmem \
		ZV_I2CTRANSFER=$Z/bin/i2ctransfer ZV_SYNC=true ZV_SLEEP=true ZV_KMSG=/dev/null ZV_ATTENTE=2 \
		ZV_GARDE_LIB=$O/usr/local/lib/ztos/zgarde-b1lte ZGARDE_BATT=$Z/batt ZGARDE_ATTENTE=0 \
		bash "$S" "$@"
}
zprep; out=$(zv charger)
egal "Z1 défaut (dry) : aucun modprobe, rien d'écrit dans l'état" "|0" "$(cat "$Z/log")|$(find "$Z/etat" "$Z/run" -type f | wc -l)"
vrai "Z1b défaut : dit SIMULATION et ce qu'il ferait" bash -c 'grep -q "SIMULATION (defaut)" <<<"$1" && grep -q "chargerait pwm-samsung puis max77693-haptic" <<<"$1"' _ "$out"
zprep; touch "$Z/ztos/vibreur.on" "$Z/ztos/vibreur.off"; zv charger >/dev/null
egal "Z2 vibreur.off l'emporte sur vibreur.on : rien" "" "$(cat "$Z/log")"
zprep; touch "$Z/ztos/vibreur.on"; out=$(zv charger)
egal "Z3 on : pwm-samsung puis max77693-haptic, par leur nom" "modprobe pwm-samsung|modprobe max77693-haptic" "$(paste -sd'|' "$Z/log")"
vrai "Z3b on : chargé, marque posée, garde levée" bash -c '[ -e "$1/run/zvib-b1lte.charge" ] && [ ! -e "$1/etat/en-cours" ] && [ ! -e "$1/etat/bloque" ] && grep -q "vibreur charge (input7" <<<"$2"' _ "$Z" "$out"
zprep; touch "$Z/ztos/vibreur.on"; rm "$Z/mod/7.3.7-t/extra/pwm-samsung.ko"; zv charger >/dev/null
egal "Z4 on, pwm-samsung.ko absent (BOOT sans VIBREUR=1) : rien, garde levée" "|no" "$(cat "$Z/log")|$([ -e "$Z/etat/en-cours" ] && echo yes || echo no)"
zprep; touch "$Z/ztos/vibreur.on"; rm -r "$Z/dt/soc@0/i2c@15d60000/pmic@66/haptic"; zv charger >/dev/null
egal "Z5 on, nœud du vibreur absent de l'arbre : rien" "" "$(cat "$Z/log")"
zprep; touch "$Z/ztos/vibreur.on"; mkdir -p "$Z/sys/module/pwm_samsung"; zv charger >/dev/null
egal "Z6 on, pwm-samsung déjà chargé (pas par le script) : rien" "" "$(cat "$Z/log")"
zprep; touch "$Z/ztos/vibreur.on"; ZFAIL=pwm-samsung zv charger >/dev/null
egal "Z7 on, modprobe pwm-samsung en échec : arrêt, max77693-haptic pas chargé, garde levée" "modprobe pwm-samsung|no" \
	"$(paste -sd'|' "$Z/log")|$([ -e "$Z/etat/en-cours" ] && echo yes || echo no)"
zprep; touch "$Z/ztos/vibreur.on"; ZSANS=1 zv charger >/dev/null
vrai "Z8 on, entrée max77693-haptic jamais venue : échec net, pas de marque « chargé »" bash -c '[ ! -e "$1/run/zvib-b1lte.charge" ] && [ ! -e "$1/etat/en-cours" ]' _ "$Z"
zprep; touch "$Z/ztos/vibreur.on"; printf '2026-12-12 10:00:00\nbatterie capacity=80 online=1 voltage_now=4100000\n' > "$Z/etat/en-cours"; out=$(zv charger)
vrai "Z9 marque restée (batterie pleine) : 1er échec compté, nouvel essai" bash -c 'grep -q "1er echec, nouvel essai" <<<"$2" && [ "$(cat "$1/etat/echecs" 2>/dev/null)" = "" ] && grep -q "modprobe max77693-haptic" "$1/log"' _ "$Z" "$out"
zprep; touch "$Z/ztos/vibreur.on"; echo 1 > "$Z/etat/echecs"; printf '2026-12-12 10:00:00\nbatterie capacity=80 online=1 voltage_now=4100000\n' > "$Z/etat/en-cours"; out=$(zv charger)
vrai "Z10 marque restée, 2e échec : BLOQUE, rien chargé" bash -c '[ -e "$1/etat/bloque" ] && [ ! -s "$1/log" ] && grep -q "BLOQUE" <<<"$2"' _ "$Z" "$out"
out=$(zv charger)
vrai "Z11 bloqué : reste bloqué au démarrage suivant, rien chargé" bash -c '[ ! -s "$1/log" ] && grep -q "BLOQUE depuis" <<<"$2"' _ "$Z" "$out"
zprep; touch "$Z/ztos/vibreur.on"; printf '2026-12-12 10:00:00\nbatterie capacity=4 online=0 voltage_now=3350000\n' > "$Z/etat/en-cours"; out=$(zv charger)
vrai "Z12 marque restée d'une batterie vide : pas un échec, essai" bash -c 'grep -q "coupure d.alimentation" <<<"$2" && [ ! -e "$1/etat/echecs" ] && grep -q "modprobe" "$1/log"' _ "$Z" "$out"
# lire : lecture seule
zprep; out=$(zv lire)
egal "Z13 lire : devmem toujours « ADRESSE 32 », i2ctransfer « w1@0x66 REG r1 » sur le bus de 15d60000" "" \
	"$(grep -vE '^devmem 0x[0-9a-f]{8} 32$|^i2ctransfer -y 9 w1@0x66 0x(02|10) r1$' "$Z/log")"
vrai "Z14 lire : porte ouverte, registres du PWM lus ; MAX77705 lue" bash -c 'grep -q "pwm tcon : 0x10510008 = " <<<"$1" && grep -q "max77705 mconfig : 0x66:0x10 = 0x82" <<<"$1" && grep -q "gpg1 dat : 0x104300a4" <<<"$1"' _ "$out"
zprep; out=$(ZGATE=0x00100000 zv lire)
vrai "Z15 lire, porte fermée à la main (MANUAL 1, CG_VAL 0) : PWM non lu" bash -c 'grep -q "pwm : NON LU (porte fermee" <<<"$1" && ! grep -q "devmem 0x1051" "$2/log"' _ "$out" "$Z"
zprep; out=$(ZGATE=0x00200000 zv lire)
vrai "Z15b lire, porte ni à la main ni automatique (MANUAL 0, HWACG 0) : PWM non lu" bash -c 'grep -q "pwm : NON LU (porte ni ouverte" <<<"$1" && ! grep -q "devmem 0x1051" "$2/log"' _ "$out" "$Z"
zprep; out=$(ZGATE=0x00300000 zv lire)
vrai "Z15c lire, porte ouverte à la main (MANUAL 1, CG_VAL 1) : PWM lu, 0x10510000 à 0x10510020" bash -c 'grep -q "pwm tcnto1 : 0x10510020 = " <<<"$1" && grep -q "devmem 0x10510000 32" "$2/log"' _ "$out" "$Z"
zprep; touch "$Z/ztos/vibreur.off"; zv lire >/dev/null; r=$?
egal "Z16 lire, vibreur.off : rien lu, code 4" "4|" "$r|$(cat "$Z/log")"
zprep; zv inconnu >/dev/null 2>&1; egal "Z17 commande inconnue : code 2" 2 "$?"
# témoins dans /var/lib/ztos (0.5.2, forme B : /etc en lecture seule)
zprep; touch "$Z/donnees/vibreur.on"; out=$(zv charger)
vrai "Z18 vibreur.on dans les données : réel, dit d'où" bash -c 'grep -q "modprobe max77693-haptic" "$1/log" && grep -qF "MODE REEL ($1/donnees/vibreur.on)" <<<"$2"' _ "$Z" "$out"
zprep; touch "$Z/donnees/vibreur.on" "$Z/ztos/vibreur.off"; zv charger >/dev/null
egal "Z19 on dans les données, off dans l'image : off l'emporte" "" "$(cat "$Z/log")"
zprep; touch "$Z/ztos/vibreur.on" "$Z/donnees/vibreur.off"; out=$(zv charger)
vrai "Z20 on dans l'image, off dans les données : off l'emporte, dit d'où" bash -c '[ ! -s "$1/log" ] && grep -qF "desactive ($1/donnees/vibreur.off)" <<<"$2"' _ "$Z" "$out"
zprep; touch "$Z/donnees/vibreur.off"; zv lire >/dev/null; r=$?
egal "Z21 lire, vibreur.off dans les données : rien lu, code 4" "4|" "$r|$(cat "$Z/log")"
zprep; touch "$Z/donnees/vibreur.on"; egal "Z22 etat : on (données)" "mode : on" "$(zv etat | grep '^mode : ')"
zprep; out=$(zv charger)
vrai "Z23 dry : le chemin du réel annoncé est celui des données" bash -c 'grep -qF "reel : $1/donnees/vibreur.on" <<<"$2"' _ "$Z" "$out"

# ---------------------------------------------------------------- L
echo
echo "== L : controle_vibreur (layer.sh)"
sed -n '/^controle_vibreur() {$/,/^}$/p' "$L" > "$T/cv.sh"
vrai "L0 controle_vibreur tiré de layer.sh" test -s "$T/cv.sh"
# shellcheck disable=SC1090
. "$T/cv.sh"
racine() {	# racine NOM : ce que la couche pose pour le vibreur
	local r=$T/r-$1
	rm -rf "${r:?}"; mkdir -p "$r/etc/modprobe.d" "$r/etc/systemd/system/multi-user.target.wants" "$r/usr/local/sbin" "$r/etc/ztos" "$r/var/lib/ztos"
	cp "$O/etc/modprobe.d/zb1lte-premier-demarrage.conf" "$r/etc/modprobe.d/"
	cp "$O/etc/systemd/system/zvib-b1lte.service" "$r/etc/systemd/system/"
	ln -s /etc/systemd/system/zvib-b1lte.service "$r/etc/systemd/system/multi-user.target.wants/zvib-b1lte.service"
	install -m 755 "$S" "$r/usr/local/sbin/zvib-b1lte"
	install -m 644 /dev/null "$r/etc/ztos/vibreur.on"	# posé par la couche (053-defauts)
	echo "$r"
}
vrai "L1 la racine de la surcouche passe" controle_vibreur "$(racine bon)"
r=$(racine bl); sed -i '/^blacklist pwm_samsung$/d' "$r/etc/modprobe.d/zb1lte-premier-demarrage.conf"
faux "L2 sans « blacklist pwm_samsung » : refusé" controle_vibreur "$r"
r=$(racine bl2); sed -i 's/^blacklist max77693_haptic$/# blacklist max77693_haptic/' "$r/etc/modprobe.d/zb1lte-premier-demarrage.conf"
faux "L3 « blacklist max77693_haptic » en commentaire : refusé" controle_vibreur "$r"
r=$(racine ml); mkdir -p "$r/usr/lib/modules-load.d"; echo pwm-samsung > "$r/usr/lib/modules-load.d/vib.conf"
faux "L4 pwm-samsung dans modules-load.d : refusé" controle_vibreur "$r"
r=$(racine sl); echo 'softdep max77693_haptic pre: pwm_samsung' > "$r/etc/modprobe.d/vib.conf"
faux "L5 une ligne modprobe.d active qui nomme le vibreur : refusé" controle_vibreur "$r"
r=$(racine ln); rm "$r/etc/systemd/system/multi-user.target.wants/zvib-b1lte.service"
faux "L6 service non activé : refusé" controle_vibreur "$r"
r=$(racine ex); chmod 644 "$r/usr/local/sbin/zvib-b1lte"
faux "L7 script non exécutable : refusé" controle_vibreur "$r"
r=$(racine on); rm "$r/etc/ztos/vibreur.on"
faux "L8 vibreur.on absent de l'image : refusé" controle_vibreur "$r"
r=$(racine onv); echo 1 > "$r/etc/ztos/vibreur.on"
faux "L8b vibreur.on non vide : refusé" controle_vibreur "$r"
r=$(racine onl); rm "$r/etc/ztos/vibreur.on"; ln -s /dev/null "$r/etc/ztos/vibreur.on"
faux "L8c vibreur.on en lien : refusé" controle_vibreur "$r"
r=$(racine onm); chmod 600 "$r/etc/ztos/vibreur.on"
faux "L8d vibreur.on pas en 644 : refusé" controle_vibreur "$r"
r=$(racine ord); awk '/if interrupteur vibreur.off > \/dev\/null; then echo off; return; fi/{o=$0; next} {print} /if interrupteur vibreur.on > \/dev\/null; then echo on; else echo dry; fi/{print o}' "$r/usr/local/sbin/zvib-b1lte" > "$r/x"; cat "$r/x" > "$r/usr/local/sbin/zvib-b1lte"
faux "L8e vibreur.off lu après vibreur.on : refusé" controle_vibreur "$r"
r=$(racine off); touch "$r/etc/ztos/vibreur.off"
faux "L9 vibreur.off dans l'image : refusé" controle_vibreur "$r"
r=$(racine von); touch "$r/var/lib/ztos/vibreur.on"
faux "L9b vibreur.on dans /var/lib/ztos de l'image : refusé" controle_vibreur "$r"
r=$(racine vof); touch "$r/var/lib/ztos/vibreur.off"
faux "L9c vibreur.off dans /var/lib/ztos de l'image : refusé" controle_vibreur "$r"
r=$(racine vx); touch "$r/etc/ztos/vibreur.autre"
faux "L9d tout autre vibreur.* dans l'image : refusé" controle_vibreur "$r"
r=$(racine sd); sed -i 's|if \[ -e "$ZV_DONNEES/$1" \]; then|if false; then|' "$r/usr/local/sbin/zvib-b1lte"
faux "L9e témoins plus cherchés dans /var/lib/ztos : refusé" controle_vibreur "$r"
r=$(racine po); sed -i 's|if interrupteur vibreur.off > /dev/null; then echo off; return; fi|:|' "$r/usr/local/sbin/zvib-b1lte"
faux "L9f vibreur.off plus lu avant vibreur.on : refusé" controle_vibreur "$r"
r=$(racine dm); sed -i 's/g=$("$ZV_DEVMEM" "$G_PWM" 32 2>\/dev\/null)/g=$("$ZV_DEVMEM" "$G_PWM" 32 0x0 2>\/dev\/null)/' "$r/usr/local/sbin/zvib-b1lte"
faux "L10 devmem avec une valeur (écriture) : refusé" controle_vibreur "$r"
r=$(racine i2); printf 'i2cset -y 9 0x66 0x10 0xc2\n' >> "$r/usr/local/sbin/zvib-b1lte"
faux "L11 i2cset dans le script : refusé" controle_vibreur "$r"
r=$(racine tr); sed -i 's/w1@0x66 "${x#\*:}" r1/w2@0x66 "${x#*:}" 0xc2/' "$r/usr/local/sbin/zvib-b1lte"
faux "L12 i2ctransfer qui écrit : refusé" controle_vibreur "$r"
r=$(racine dry); sed -i 's/else echo dry; fi/else echo on; fi/' "$r/usr/local/sbin/zvib-b1lte"
faux "L13 réel par défaut : refusé" controle_vibreur "$r"
r=$(racine ga); sed -i 's/zgarde_marque "$ZV_ETAT"/: "$ZV_ETAT"/' "$r/usr/local/sbin/zvib-b1lte"
faux "L14 sans marque de garde : refusé" controle_vibreur "$r"
vrai "L15 layer.sh pose le script, l'active et appelle le contrôle avec arrêt" bash -c '
	grep -qxF "dans_R \"\$R/usr/local/sbin/zvib-b1lte\"" "$1" && grep -qxF "chmod 755 \"\$R/usr/local/sbin/zvib-b1lte\"" "$1" &&
	grep -qx "want multi-user.target zvib-b1lte" "$1" && grep -qxF "controle_vibreur \"\$R\" ||" "$1" &&
	grep -A1 -xF "controle_vibreur \"\$R\" ||" "$1" | grep -q "^	die \"vibreur : "' _ "$L"

echo
echo "BILAN : $ok OK, $ko KO"
[ "$ko" -eq 0 ]

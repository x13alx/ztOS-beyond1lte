#!/bin/bash
# test-essai-capteurs-b1lte : essai à vide (< 1 min) des options d'essai HUB=1
# et FLASH=1 de scripts/build-boot-b1lte.sh (marches H2b, K2, K3). Écrit pour
# ztOS beyond1lte, 2026-12-06 (docs/etudes/capteurs-hub.md, docs/procedures/flash-b1lte.md).
# Sans root, rien construit, rien sur le téléphone.
#
#   scripts/test-essai-capteurs-b1lte.sh
#
# A : choix_essai (rejoué depuis build-boot-b1lte.sh) : profil root, PERIC=1,
#     fréquence lue à H2a obligatoire, et rien d'autre.
# B : choix des options : le bloc IIO de build-boot-b1lte.sh (profil root, tous
#     les jours depuis l'intégration de la 0.5) rejoué sur une copie de la
#     configuration du dernier BOOT, IIO retiré d'abord (olddefconfig seulement,
#     dans un dossier temporaire ; jamais out-b1) : seules des options IIO
#     changent ; faute volontaire (SPI_S3C64XX en module) refusée ; profil
#     flash : rien ne change.
# C : DTB du profil root, compilé par cpp et dtc seulement, avec les lignes
#     d'inclusion de build-boot-b1lte.sh : PERIC=1 sans essai, HUB=1, FLASH=1,
#     les deux ; controle_dtb_peric, controle_dtb_hub et controle_dtb_flash
#     acceptent chacun le sien et refusent les autres ; sans fréquence, cpp
#     s'arrête (#error).
#     Avec CAM=1 (fusion dans lot-05) : les vrais dtsi du hub et du flash, la
#     caméra relue, PERIC relu sans elle (dtb_sans_cam, gpg4 gardé si HUB=1).
# D : fautes volontaires dans le DT (CS en gpio, vdd-supply, autre broche,
#     autre fonction, consommateur de plus, 400 kHz, autre adresse, nœud usi,
#     status, horloge) : refusées.
# E : câblage dans build-boot-b1lte.sh (place des lignes, modules d'essai
#     hors de l'image et de l'initramfs) ; 0001 du hub s'applique ; les
#     modules du cœur IIO existent dans l'arbre 7.3.7.
# Variables : LINUX (arbre 7.3.7, défaut ~/src/capteurs-h2/linux-7.3.7),
# CONFIG_BOOT (défaut : la .config du dernier BOOT, ~/src/b1-build/linux-7.3.7/out-b1).
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BB=$SRC/scripts/build-boot-b1lte.sh
K=$SRC/kernel/beyond1lte
LINUX=${LINUX:-$HOME/src/capteurs-h2/linux-7.3.7}
CONFIG_BOOT=${CONFIG_BOOT:-$HOME/src/b1-build/linux-7.3.7/out-b1/.config}
for c in cpp dtc fdtget patch; do command -v $c >/dev/null || { echo "$c introuvable" >&2; exit 1; }; done
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0; saute=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
SAUTE() { echo "--  $*"; saute=$((saute+1)); }
vrai() { local n=$1; shift; if "$@" >/dev/null 2>&1; then OK "$n"; else KO "$n"; fi; }
faux() { local n=$1; shift; if "$@" >/dev/null 2>&1; then KO "$n"; else OK "$n"; fi; }
egal() { if [ "$2" = "$3" ]; then OK "$1"; else KO "$1 : attendu [$2], obtenu [$3]"; fi; }

# les fonctions, telles quelles
sed -n '/^# >>> peric$/,/^# <<< peric$/p' "$BB" > "$T/peric.sh"
sed -n '/^# >>> essai-capteurs$/,/^# <<< essai-capteurs$/p' "$BB" > "$T/essai.sh"
egal "blocs extraits de build-boot-b1lte.sh" "1 4" \
	"$(grep -c '^controle_dtb_peric() {$' "$T/peric.sh") $(grep -c '^\(choix_essai\|controle_dtb_hub\|controle_dtb_flash\|groupe\)() {$' "$T/essai.sh")"
# shellcheck source=/dev/null
. "$T/peric.sh"
# shellcheck source=/dev/null
. "$T/essai.sh"

# A
egal "A1 HUB vide, root : 0" 0 "$(choix_essai HUB '' root '' 1)"
egal "A2 FLASH 0, flash : 0" 0 "$(choix_essai FLASH 0 flash '' 0)"
egal "A3 HUB 1, root, PERIC=1, 100 MHz : 1" 1 "$(choix_essai HUB 1 root 100000000 1)"
egal "A4 FLASH 1, root, PERIC=1, 200 MHz : 1" 1 "$(choix_essai FLASH 1 root 200000000 1)"
egal "A5 26 MHz (OSCCLK) accepté" 1 "$(choix_essai HUB 1 root 26000000 1)"
faux "A6 HUB 1 sans PERIC=1 : refusé" choix_essai HUB 1 root 100000000 0
faux "A7 FLASH 1 sans PERIC=1 : refusé" choix_essai FLASH 1 root 200000000 ''
faux "A8 HUB 1 hors root : refusé" choix_essai HUB 1 flash 100000000 1
faux "A9 FLASH 1, rescue2c : refusé" choix_essai FLASH 1 rescue2c 200000000 1
faux "A10 HUB 1 sans fréquence : refusé" choix_essai HUB 1 root '' 1
faux "A11 fréquence sous 1 MHz : refusée" choix_essai HUB 1 root 999999 1
faux "A12 fréquence au-dessus de 400 MHz : refusée" choix_essai FLASH 1 root 400000001 1
faux "A13 zéro de tête : refusé" choix_essai HUB 1 root 0100000000 1
faux "A14 « 1e8 » : refusé" choix_essai HUB 1 root 1e8 1
faux "A15 « 100000000; reboot » : refusé" choix_essai HUB 1 root '100000000; reboot' 1
faux "A16 fréquence sans HUB=1 : refusée" choix_essai HUB 0 root 100000000 1
faux "A17 FLASH=2 : refusé" choix_essai FLASH 2 root 200000000 1
faux "A18 nom inconnu : refusé" choix_essai CAMERA 1 root 200000000 1

# B : choix des options
# sources du noyau propres avant B (Kbuild refuse O= sinon) ; B ne doit rien y écrire
sales() { local d; for d in include/config include/generated; do [ ! -e "$LINUX/$d" ] || echo "$d"; done | paste -sd' '; }
SALES_AVANT=$(sales)
if [ -f "$CONFIG_BOOT" ] && [ -x "$LINUX/scripts/config" ] && [ ! -e "$LINUX/.config" ]; then
	# ztOS 0.5 (intégration) : le bloc IIO est celui du profil root, tous les
	# jours, avec ou sans HUB=1
	sed -n '/^# IIO (root, ztOS 0.5)/,/^fi$/p' "$BB" > "$T/hub-cfg.sh"
	egal "B0 bloc de configuration IIO (root) extrait" "1 1" \
		"$(grep -c 'cfg --module IIO --enable IIO_BUFFER' "$T/hub-cfg.sh") $(grep -cx 'if \[ "\$PROFILE" = root \]; then' "$T/hub-cfg.sh")"
	cfg_essai() {	# cfg_essai SORTIE BLOC [PROFIL] : rejoue BLOC sur une copie de la .config du BOOT, IIO retiré d'abord (comme au début de build-boot)
		local o=$1 w=$T/w
		mkdir -p "$o" "$w"; cp "$CONFIG_BOOT" "$o/.config"
		(
			cd "$LINUX" || exit 1
			KOUT=$o WORK=$w PROFILE=${3:-root}
			export ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
			cfg() { ./scripts/config --file $KOUT/.config "$@"; }
			cfg --disable IIO
			make -s O="$o" ARCH=arm64 olddefconfig >/dev/null 2>&1 || exit 1
			grep '^CONFIG_' "$o/.config" | sort > "$o/avant"
			# shellcheck source=/dev/null
			. "$2"
		) > "$o/sortie.txt" 2>&1
	}
	if cfg_essai "$T/k1" "$T/hub-cfg.sh"; then
		vrai "B1 copie : IIO retiré avant le bloc" test -z "$(grep '^CONFIG_IIO=' "$T/k1/avant")"
		OK "B2 root : accepté (aucune option hors IIO ne change)"
		egal "B3 root : ce qui change" \
			"CONFIG_IIO=m CONFIG_IIO_BUFFER=y CONFIG_IIO_CONSUMERS_PER_TRIGGER=2 CONFIG_IIO_KFIFO_BUF=m CONFIG_IIO_TRIGGER=y CONFIG_IIO_TRIGGERED_BUFFER=m" \
			"$(diff "$T/k1/avant" <(grep '^CONFIG_' "$T/k1/.config" | sort) | grep '^[<>]' | sed 's/^[<>] //' | paste -sd' ')"
		vrai "B4 SPI et SPI_S3C64XX déjà intégrés" grep -qx 'CONFIG_SPI_S3C64XX=y' "$T/k1/.config"
	else KO "B2 root : IIO refusé"; sed 's/^/    /' "$T/k1/sortie.txt" | head; fi
	sed 's/cfg --module IIO --enable IIO_BUFFER/cfg --module SPI_S3C64XX --module IIO --enable IIO_BUFFER/' "$T/hub-cfg.sh" > "$T/faute.sh"
	if cfg_essai "$T/k2" "$T/faute.sh"; then KO "B5 faute : SPI_S3C64XX en module accepté"
	else vrai "B5 faute : SPI_S3C64XX en module refusé" grep -q 'IIO change des options hors IIO' "$T/k2/sortie.txt"; fi
	if cfg_essai "$T/k3" "$T/hub-cfg.sh" flash; then
		egal "B6 profil flash : rien ne change (IIO reste absent)" "" \
			"$(diff "$T/k3/avant" <(grep '^CONFIG_' "$T/k3/.config" | sort) | grep '^[<>]' | paste -sd' ')"
	else KO "B6 profil flash : bloc en erreur"; fi
else SAUTE "B configuration du BOOT ($CONFIG_BOOT) ou arbre propre ($LINUX) absent"; fi
if [ -d "$LINUX" ]; then
	s=$(for d in $(sales); do case " $SALES_AVANT " in *" $d "*) ;; *) echo "$d" ;; esac; done | paste -sd' ')
	vrai "B7 sources propres avant B ($LINUX)${SALES_AVANT:+ : déjà présents : $SALES_AVANT}" test -z "$SALES_AVANT"
	vrai "B8 sources propres après B, rien d'écrit dedans${s:+ : apparus : $s}" test -z "$s"
fi

# C : DTB
dts() {	# dts DOSSIER PE HO FO : la source du profil root, avec les lignes de build-boot-b1lte.sh
	local d=$1 f=$1/exynos9820-beyond1lte.dts E=$1 DTS=exynos9820-beyond1lte.dts PE=$2 HO=$3 FO=$4
	local HUB_SPI_HZ=100000000 FLASH_I2C_HZ=200000000
	mkdir -p "$d"
	cp "$K/exynos9820.dtsi" "$K/exynos9820-beyond1lte.dts" "$K"/exynos9820-beyond1lte-*.dtsi "$d/"
	printf '\n#include "exynos9820-beyond1lte-usb.dtsi"\n#include "exynos9820-beyond1lte-muic.dtsi"\n' >> "$f"
	printf '#include "exynos9820-beyond1lte-%s.dtsi"\n' touch keys decon ufs pcie gpu >> "$f"
	printf '\n#include "exynos9820-beyond1lte-mem.dtsi"\n' >> "$f"
	eval "$(grep -E '^\[ "\$(PE|HO|FO)" = 0 \] \|\| printf .*exynos9820-beyond1lte-(peric|hub|flash)\.dtsi' "$BB")"
}
dtb() {
	cpp -nostdinc -undef -D__DTS__ -x assembler-with-cpp -I "$1" -I "$LINUX/include" \
		"$1/exynos9820-beyond1lte.dts" -o "$1/pre.dts" 2>"$1/cpp.log" &&
		dtc -q -I dts -O dtb -o "$1/b.dtb" "$1/pre.dts" 2>"$1/dtc.log"
}
egal "C0 lignes d'inclusion trouvées dans build-boot-b1lte.sh" 3 \
	"$(grep -cE '^\[ "\$(PE|HO|FO)" = 0 \] \|\| printf .*exynos9820-beyond1lte-(peric|hub|flash)\.dtsi' "$BB")"
for c in '0 0 0' '1 0 0' '1 1 0' '1 0 1' '1 1 1'; do
	set -- $c
	n=$1$2$3
	dts "$T/d$n" "$1" "$2" "$3"
	if ! dtb "$T/d$n"; then KO "C PERIC=$1 HUB=$2 FLASH=$3 : cpp + dtc"; cat "$T/d$n"/*.log; continue; fi
	vrai "C PERIC=$1 HUB=$2 FLASH=$3 : peric accepté" controle_dtb_peric "$T/d$n/b.dtb" "$1" "$2" "$3"
	vrai "C PERIC=$1 HUB=$2 FLASH=$3 : hub accepté" controle_dtb_hub "$T/d$n/b.dtb" "$2" 100000000
	vrai "C PERIC=$1 HUB=$2 FLASH=$3 : flash accepté" controle_dtb_flash "$T/d$n/b.dtb" "$3" 200000000
	faux "C PERIC=$1 HUB=$2 FLASH=$3 : hub refusé avec HO=$((1 - $2))" controle_dtb_hub "$T/d$n/b.dtb" "$((1 - $2))" 100000000
	faux "C PERIC=$1 HUB=$2 FLASH=$3 : flash refusé avec FO=$((1 - $3))" controle_dtb_flash "$T/d$n/b.dtb" "$((1 - $3))" 200000000
	[ "$1" = 0 ] || faux "C PERIC=1 HUB=$2 FLASH=$3 : peric refusé avec HO=$((1 - $2))" controle_dtb_peric "$T/d$n/b.dtb" 1 "$((1 - $2))" "$3"
	[ "$1" = 0 ] || faux "C PERIC=1 HUB=$2 FLASH=$3 : peric refusé avec FO=$((1 - $3))" controle_dtb_peric "$T/d$n/b.dtb" 1 "$2" "$((1 - $3))"
done
faux "C hub refusé à une autre fréquence" controle_dtb_hub "$T/d110/b.dtb" 1 26000000
faux "C flash refusé à une autre fréquence" controle_dtb_flash "$T/d101/b.dtb" 1 100000000
faux "C peric : HO=1 sans PE=1 refusé" controle_dtb_peric "$T/d000/b.dtb" 0 1 0
faux "C peric : FO=2 refusé" controle_dtb_peric "$T/d111/b.dtb" 1 1 2
# HUB=1 et FLASH=1 ajoutent seulement : décompilés, nombres masqués (dtc
# renumérote les phandles), aucun nœud ni aucune propriété de PERIC=1 seul
# ne disparaît
dtc -q -s -I dtb -O dts "$T/d100/b.dtb" | sed -E 's/0x[0-9a-f]+/N/g' > "$T/d100.dts"
dtc -q -s -I dtb -O dts "$T/d111/b.dtb" | sed -E 's/0x[0-9a-f]+/N/g' > "$T/d111.dts"
egal "C HUB=1 et FLASH=1 : rien n'est retiré du DTB de PERIC=1" 0 "$(diff "$T/d100.dts" "$T/d111.dts" | grep -c '^<')"
# sans fréquence, cpp s'arrête
rm -rf "$T/sans"; dts "$T/sans" 1 1 1
sed -i '/^#define HUB_SPI_HZ /d' "$T/sans/exynos9820-beyond1lte.dts"
faux "C hub sans HUB_SPI_HZ : cpp refuse" dtb "$T/sans"
vrai "C … avec le #error du dtsi" grep -q 'HUB_SPI_HZ (USI16_IPCLK_HZ read at step H2a) is not defined' "$T/sans/cpp.log"
rm -rf "$T/sans"; dts "$T/sans" 1 1 1
sed -i '/^#define FLASH_I2C_HZ /d' "$T/sans/exynos9820-beyond1lte.dts"
faux "C flash sans FLASH_I2C_HZ : cpp refuse" dtb "$T/sans"
# avec la caméra (CAM=1, branche camera-05 ; fusion dans lot-05) : le vrai
# nœud du S2MPB02 (dtsi du flash) ; PERIC relu sans la caméra, le phandle de
# gpg4 gardé avec HUB=1 (le hub s'en sert)
sed -n '/^# >>> cam$/,/^# <<< cam$/p' "$BB" > "$T/cam.sh"
# shellcheck source=/dev/null
. "$T/cam.sh"
for h in 0 1; do
	rm -rf "$T/c$h"; dts "$T/c$h" 1 "$h" 1
	# CIS_CLK1 : une horloge d'essai à la place du fournisseur du socle (0.6)
	printf '/ { essai_cis: clock-essai-cis { compatible = "fixed-clock"; #clock-cells = <1>; clock-frequency = <26000000>; }; };\n#include "exynos9820-beyond1lte-cam-alims.dtsi"\n#include "exynos9820-beyond1lte-cam-avant-alims.dtsi"\n#define CAM_I2C_HZ 100000000\n#define SOCLE_CIS_CLK1 &essai_cis 1\n#include "exynos9820-beyond1lte-cam.dtsi"\n' >> "$T/c$h/exynos9820-beyond1lte.dts"
	vrai "C CAM=1 HUB=$h FLASH=1 : controle_dts_cam accepte (nœud s2mpb02 du flash)" \
		controle_dts_cam "$T/c$h" exynos9820-beyond1lte.dts 1
	if ! dtb "$T/c$h"; then KO "C CAM=1 HUB=$h FLASH=1 : cpp + dtc"; cat "$T/c$h"/*.log; continue; fi
	vrai "C CAM=1 HUB=$h FLASH=1 : caméra, hub et flash acceptés" eval \
		"controle_dtb_cam '$T/c$h/b.dtb' 1 100000000 && controle_dtb_hub '$T/c$h/b.dtb' $h 100000000 && controle_dtb_flash '$T/c$h/b.dtb' 1 200000000 'buck2 ldo4 ldo8 ldo15 ldo5 ldo6 ldo13 ldo16'"
	vrai "C CAM=1 HUB=$h FLASH=1 : dtb_sans_cam (HO=$h) puis peric accepté" eval \
		"dtb_sans_cam '$T/c$h/b.dtb' '$T/c$h/s.dtb' $h && controle_dtb_peric '$T/c$h/s.dtb' 1 $h 1"
	faux "C CAM=1 HUB=$h FLASH=1 : peric refusé sur le DTB complet" controle_dtb_peric "$T/c$h/b.dtb" 1 "$h" 1
done
faux "C CAM=1 HUB=1 : dtb_sans_cam sans HO (gpg4 sans phandle) puis peric refusé" eval \
	"dtb_sans_cam '$T/c1/b.dtb' '$T/c1/s0.dtb' && controle_dtb_peric '$T/c1/s0.dtb' 1 1 1"
rm -rf "$T/c2"; dts "$T/c2" 1 0 0
printf '#define CAM_I2C_HZ 100000000\n#include "exynos9820-beyond1lte-cam.dtsi"\n' >> "$T/c2/exynos9820-beyond1lte.dts"
faux "C CAM=1 sans FLASH=1 : controle_dts_cam refuse" controle_dts_cam "$T/c2" exynos9820-beyond1lte.dts 1

# D : fautes volontaires dans le DT (PERIC=1, HUB=1, FLASH=1), chacune
# refusée par au moins un des trois contrôles
piege() {
	rm -rf "$T/p"; cp -r "$T/d111" "$T/p"
	printf '%s\n' "$2" >> "$T/p/exynos9820-beyond1lte.dts"
	if ! dtb "$T/p"; then KO "D piège : $1 (cpp + dtc)"; cat "$T/p"/*.log; return; fi
	if controle_dtb_peric "$T/p/b.dtb" 1 1 1 2>/dev/null && controle_dtb_hub "$T/p/b.dtb" 1 100000000 2>/dev/null &&
		controle_dtb_flash "$T/p/b.dtb" 1 200000000 2>/dev/null; then KO "D piège : $1 accepté"
	else OK "D piège : $1 refusé"; fi
}
piege "CS du SPI17 en gpio (comme B0)" '&spi17 { cs-gpios = <&gph0 3 1>; };'
piege "vdd-supply sur le hub" '&{/soc@0/spi@10970000/sensorhub@0} { vdd-supply = <&usi16_ipclk>; };'
piege "état pinctrl sur le hub" '&{/soc@0/spi@10970000/sensorhub@0} { pinctrl-names = "default"; pinctrl-0 = <&spi17_bus>; };'
piege "interruption sur le hub" '&{/soc@0/spi@10970000/sensorhub@0} { interrupt-parent = <&gpa1>; interrupts = <7 0>; };'
piege "pwr-en sur gpg0-5 (WL_REG_ON)" '&{/soc@0/spi@10970000/sensorhub@0} { pwr-en-gpios = <&gpg0 5 0>; };'
piege "host-req actif bas" '&{/soc@0/spi@10970000/sensorhub@0} { host-req-gpios = <&gpa1 7 1>; };'
piege "SPI à 50 MHz" '&{/soc@0/spi@10970000/sensorhub@0} { spi-max-frequency = <50000000>; };'
piege "second enfant sur SPI17" '&spi17 { autre@1 { compatible = "essai"; reg = <1>; }; };'
piege "broches du SPI17 en fonction 3" '&spi17_bus { samsung,pin-function = <3>; };'
piege "CS avec tirage" '&spi17_cs_func { samsung,pin-pud = <3>; };'
piege "broche de plus dans le bus I2C" '&hsi2c24_bus { samsung,pins = "gpp6-0", "gpp6-1", "gpp6-2"; };'
piege "consommateur de plus sur gpg1" '/ { essai { compatible = "essai"; essai-gpios = <&gpg1 0 0>; }; };'
piege "groupe de broches de plus sous PERIC1" '&pinctrl_peric1 { essai-pins { samsung,pins = "gpc0-0"; samsung,pin-function = <2>; }; };'
piege "bus I2C à 400 kHz" '&hsi2c_24 { clock-frequency = <400000>; };'
piege "PMIC à 0x5a" '&{/soc@0/i2c@10920000/pmic@59} { reg = <0x5a>; };'
piege "pilote de Samsung sur le PMIC" '&{/soc@0/i2c@10920000/pmic@59} { compatible = "samsung,s2mpb02-pmic"; };'
piege "nœud usi@109700c0 (écrirait SW_CONF)" '&soc { usi@109700c0 { compatible = "samsung,exynos850-usi"; reg = <0x109700c0 0x20>; }; };'
piege "nœud usi@109200c0 (écrirait SW_CONF)" '&soc { usi@109200c0 { compatible = "samsung,exynos850-usi"; reg = <0x109200c0 0x20>; }; };'
piege "propriété de plus sur le PMIC" '&s2mpb02 { interrupts = <0 1 4>; };'
piege "SPI17 désactivé" '&spi17 { status = "disabled"; };'
piege "horloge de l'USI10 sur le SPI17" '&spi17 { clocks = <&usi10_ipclk>, <&usi10_ipclk>; };'
piege "pclk à part sur le bus I2C" '&hsi2c_24 { clocks = <&usi10_ipclk>, <&usi10_ipclk>; clock-names = "hsi2c", "hsi2c_pclk"; };'

# contrat avec CAM=1 de camera-05 (controle_dts_cam, controle_dtb_cam) :
# « s2mpb02: pmic@59 { » dans un seul dtsi inclus, et le nœud visé par un
# phandle (ztos,s2mpb02) reste accepté
egal "C contrat CAM=1 : « s2mpb02: pmic@59 { » dans le dtsi du flash, et lui seul" "exynos9820-beyond1lte-flash.dtsi" \
	"$(cd "$K" && grep -lE '^[[:space:]]*s2mpb02: pmic@59 \{' exynos9820-beyond1lte-*.dtsi)"
rm -rf "$T/p"; cp -r "$T/d111" "$T/p"
printf '%s\n' '&soc { essai-cam { ztos,s2mpb02 = <&s2mpb02>; }; };' >> "$T/p/exynos9820-beyond1lte.dts"
if dtb "$T/p"; then
	egal "C contrat CAM=1 : le phandle vise /soc@0/i2c@10920000/pmic@59" "$(fdtget -t u "$T/p/b.dtb" /soc@0/i2c@10920000/pmic@59 phandle)" \
		"$(fdtget -t u "$T/p/b.dtb" /soc@0/essai-cam ztos,s2mpb02)"
	vrai "C contrat CAM=1 : pmic@59 visé (phandle) accepté par controle_dtb_flash" controle_dtb_flash "$T/p/b.dtb" 1 200000000
else KO "C contrat CAM=1 : cpp + dtc"; fi

# E : câblage
ligne() { grep -nxF "$1" "$BB" | cut -d: -f1 | head -1; }
L1=$(ligne '[ "$PE" = 0 ] || printf '"'"'#include "exynos9820-beyond1lte-peric.dtsi"\n'"'"' >> "$E/$DTS"')
L2=$(ligne '[ "$HO" = 0 ] || printf '"'"'#define HUB_SPI_HZ %s\n#include "exynos9820-beyond1lte-hub.dtsi"\n'"'"' "$HUB_SPI_HZ" >> "$E/$DTS"')
L3=$(ligne '[ "$FO" = 0 ] || printf '"'"'#define FLASH_I2C_HZ %s\n#include "exynos9820-beyond1lte-flash.dtsi"\n'"'"' "$FLASH_I2C_HZ" >> "$E/$DTS"')
vrai "E1 dtsi du hub puis du flash, après celui de PERIC (l.$L1 < l.$L2 < l.$L3)" test "${L1:-0}" -lt "${L2:-0}" -a "${L2:-0}" -lt "${L3:-0}"
L4=$(ligne 'PE=$(choix_peric "${PERIC:-0}" "$PROFILE") || exit 1')
L5=$(ligne 'HO=$(choix_essai HUB "${HUB:-0}" "$PROFILE" "${HUB_SPI_HZ:-}" "$PE") || exit 1')
L6=$(ligne 'FO=$(choix_essai FLASH "${FLASH:-0}" "$PROFILE" "${FLASH_I2C_HZ:-}" "$PE") || exit 1')
vrai "E2 choix après PERIC, avant le DT (l.$L4 < l.$L5 < l.$L6 < l.$L1)" test "${L4:-0}" -lt "${L5:-0}" -a "${L5:-0}" -lt "${L6:-0}" -a "${L6:-0}" -lt "${L1:-0}"
L7=$(ligne 'controle_dtb_peric "$DTBP" "$PE" "$HO" "$FO" "$BO" || exit 1')
L8=$(ligne 'controle_dtb_hub "$DTB" "$HO" "${HUB_SPI_HZ:-}" || exit 1')
L9=$(ligne 'controle_dtb_flash "$DTB" "$FO" "${FLASH_I2C_HZ:-}" "$RAILS" || exit 1')
L10=$(ligne 'echo "=== uniLoader ==="')
vrai "E3 relecture du DTB avant uniLoader (l.$L7 < l.$L8 < l.$L9 < l.$L10)" \
	test "${L7:-0}" -lt "${L8:-0}" -a "${L8:-0}" -lt "${L9:-0}" -a "${L9:-0}" -lt "${L10:-0}"
L11=$(ligne '	[ -z "$bad" ] || { echo "root : IIO change des options hors IIO :" >&2; echo "$bad" >&2; exit 1; }')
L12=$(ligne '	[ -z "$bad" ] || { echo "root : le son change des options intégrées hors SND_ :" >&2; echo "$bad" >&2; exit 1; }')
L13=$(ligne '# contrôles du profil')
vrai "E4 options IIO (root) après le son, avant les contrôles (l.$L12 < l.$L11 < l.$L13)" test "${L12:-0}" -lt "${L11:-0}" -a "${L11:-0}" -lt "${L13:-0}"
vrai "E5 ROOT_MODS (l'image) sans les modules d'essai du hub ; le flash y entre par FLASH_MODS (0.5.1), le modem par MODEM_MODS (0.5.2)" grep -qx 'ROOT_MODS="$WLAN_MODS $GPU_MODS $SON_MODS $BT_MODS $VIB_MODS $CAM_MODS $REPOS_MODS $RTC_MODS $FLASH_MODS $MODEM_MODS"' "$BB"
vrai "E6 modules d'essai dans OUT/NOM.essai" grep -qx '	EM=$OUT/$NAME.essai' "$BB"
vrai "E7 modules d'essai refusés dans l'initramfs" grep -qF "grep -qE 'industrialio|kfifo_buf|bcm4775|s2mpb02|zrtc' \"\$LIST\" &&" "$BB"
vrai "E8 dry=1 contrôlé sur les modules (caméra avant, ultra grand-angle en 0.6, flash de l'image en 0.5.1)" test "$(grep -c "grep -q '^dry:.\*(default 1)'" "$BB")" = 5
faux "E9 aucun script de l'initramfs ne parle du hub ni du flash" grep -qE 'bcm4775|shub|industrialio|kfifo_buf|s2mpb02' \
	"$K/initramfs/init" "$K"/pre-*.sh "$K/wdt-pet.sh"
mkdir -p "$T/h"; cp "$K/hub/bcm4775-shub.c" "$T/h/"
vrai "E10 0001-ztos-beyond1lte.patch s'applique (--fuzz=0)" patch -d "$T/h" -p1 --forward --fuzz=0 --dry-run -s -i "$K/hub/0001-ztos-beyond1lte.patch"
if [ -f "$LINUX/drivers/iio/Makefile" ]; then
	vrai "E11 modules du cœur IIO dans l'arbre 7.3.7" test "$(grep -cE '^obj-\$\(CONFIG_IIO(_TRIGGERED_BUFFER|_KFIFO_BUF)?\) \+= (industrialio|industrialio-triggered-buffer|kfifo_buf)\.o$' \
		"$LINUX/drivers/iio/Makefile" "$LINUX/drivers/iio/buffer/Makefile" | awk -F: '{s += $2} END {print s}')" = 3
else SAUTE "E11 arbre 7.3.7 absent ($LINUX)"; fi

echo "== $ok OK, $ko KO (test-essai-capteurs-b1lte, $saute sautés)"
[ "$ko" = 0 ]

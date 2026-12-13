#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-06
#
# test-cam-boot-b1lte : essai à vide (< 1 min) de l'option CAM=1 de
# build-boot-b1lte.sh (BOOT d'essai de la caméra avant, marche K4) et de
# kernel/beyond1lte/exynos9820-beyond1lte-cam.dtsi. Sans root, rien sur le
# téléphone, aucun noyau ni BOOT construit.
#
#   scripts/test-cam-boot-b1lte.sh
#
# A : choix_cam (tiré tel quel de build-boot) : 0 par défaut ; 1 seulement
#     avec le profil root, PERIC=1 et CAM_I2C_HZ (1 à 400 MHz, camera-051) ;
#     toute autre valeur refusée.
# B : controle_dts_cam : dtsi inclus seulement avec CAM=1, une fois ; refus
#     sans le nœud du S2MPB02 (« s2mpb02: pmic@59 », capteurs-05) ou avec
#     deux.
# C : DTB compilé par cpp et dtc seulement (le DTS du dépôt, USB, MUIC,
#     PERIC, un nœud S2MPB02 d'essai à la place de celui de capteurs-05,
#     puis le dtsi) : controle_dtb_cam accepte, controle_dtb_peric accepte la
#     copie sans caméra (dtb_sans_cam) ; sans CAM : tout absent ; valeurs
#     relues dans le DT relevé (avec I2C_CAM2, hsi2c@10880000, et ses
#     états, camera-051) ; fautes volontaires, une par DTB, refusées.
# D : build-boot : inclusion, relectures, refus =y, modules, compatibles ;
#     cibles des modules et options présentes dans l'arbre 7.3.7 (KSRC).
# E : le bloc Kconfig V4L2 (profil root, tous les jours depuis l'intégration
#     de la 0.5), tiré tel quel de build-boot, rejoué sur une COPIE de la
#     configuration de root (CONF, défaut out-b1/.config, lue seulement ;
#     MEDIA_SUPPORT retiré d'abord) avec le conf déjà construit (rien n'est
#     compilé) : V4L2 en modules, aucune option intégrée hors MEDIA_, VIDEO_,
#     V4L2_ changée, aucun capteur.
# F : les blocs IIO puis V4L2 ensemble, sur une copie sans IIO ni
#     MEDIA_SUPPORT : root les ajoute en modules et rien d'autre ; profil
#     flash : rien ne change. E et F sautés si conf ou la configuration
#     manquent.
# G : les sources du noyau (KSRC) sans include/config ni include/generated,
#     avant comme après E et F (conf tourne dans le dossier de sortie de
#     l'essai, jamais dans les sources).
# Variables : KSRC, CONF, DTS (DT relevé).
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BB=$SRC/scripts/build-boot-b1lte.sh
B1=$SRC/kernel/beyond1lte
KSRC=${KSRC:-$HOME/src/b1-build/linux-7.3.7}
CONF=${CONF:-$KSRC/out-b1/.config}
DTS=${DTS:-$SRC/../ztos-device-samsung-beyond1lte/releves/06-live.dts}
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0; saute=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
SAUTE() { echo "--  $*"; saute=$((saute+1)); }
vrai() { local n=$1; shift; if "$@"; then OK "$n"; else KO "$n"; fi; }
faux() { local n=$1; shift; if "$@"; then KO "$n"; else OK "$n"; fi; }

sed -n '/^# >>> peric$/,/^# <<< peric$/p; /^# >>> cam$/,/^# <<< cam$/p' "$BB" > "$T/f.sh"
vrai "A0 fonctions tirées de build-boot (choix_cam, controle_dts_cam, controle_dtb_cam, dtb_sans_cam, controle_dtb_peric)" \
	test "$(grep -cE '^(choix_cam|controle_dts_cam|controle_dtb_cam|dtb_sans_cam|controle_dtb_peric)\(\)' "$T/f.sh")" = 5
# shellcheck source=/dev/null
. "$T/f.sh"

# A
cc() { choix_cam "$@" 2>/dev/null; }
H=100000000
vrai "A1 CAM vide ou 0, sans CAM_I2C_HZ : 0 (tous profils)" test "$(cc "" root 0)|$(cc 0 root 1)|$(cc 0 rescue1 0)" = "0|0|0"
vrai "A2 CAM=1, root, PERIC=1, CAM_I2C_HZ : 1" test "$(cc 1 root 1 $H)|$(cc 1 root 1 1000000)|$(cc 1 root 1 400000000)" = "1|1|1"
for c in "1 root 0 $H" "1 root '' $H" "1 rescue2c 1 $H" "1 flash 1 $H" "2 root 1 $H" "on root 1 $H" "01 root 1 $H" "' 1' root 1 $H" \
	"1 root 1" "1 root 1 ''" "1 root 1 999999" "1 root 1 400000001" "1 root 1 0100000000" "1 root 1 +100000000" "1 root 1 1e8" "0 root 1 $H" "'' root 1 $H"; do
	eval "set -- $c"
	faux "A3 choix_cam refuse « $c »" cc "$@"
done

# B
dts() { # dts DOSSIER INCLUS... : un DTS qui inclut ces dtsi
	local d=$1; shift; mkdir -p "$d"; : > "$d/x.dts"
	for f; do printf '#include "%s"\n' "$f" >> "$d/x.dts"; [ -f "$d/$f" ] || echo '/ { };' > "$d/$f"; done
}
PB=exynos9820-beyond1lte-essai-pb02.dtsi
pb02() { printf '&soc {\n\ti2c@10920000 {\n\t\ts2mpb02: pmic@59 {\n\t\t};\n\t};\n};\n' > "$1/$PB"; }
dts "$T/b1" exynos9820-beyond1lte-usb.dtsi; vrai "B1 CA=0 sans le dtsi : accepté" controle_dts_cam "$T/b1" x.dts 0
dts "$T/b2" exynos9820-beyond1lte-cam.dtsi; faux "B2 CA=0 avec le dtsi : refusé" controle_dts_cam "$T/b2" x.dts 0 2>/dev/null
faux "B3 CA=1 sans nœud du S2MPB02 : refusé" controle_dts_cam "$T/b2" x.dts 1 2>/dev/null
mkdir -p "$T/b4"; pb02 "$T/b4"; dts "$T/b4" $PB exynos9820-beyond1lte-cam.dtsi
vrai "B4 CA=1 avec le dtsi et le nœud du S2MPB02 : accepté" controle_dts_cam "$T/b4" x.dts 1
mkdir -p "$T/b5"; pb02 "$T/b5"; cp "$T/b5/$PB" "$T/b5/exynos9820-beyond1lte-autre.dtsi"
dts "$T/b5" $PB exynos9820-beyond1lte-autre.dtsi exynos9820-beyond1lte-cam.dtsi
faux "B5 CA=1 avec deux nœuds du S2MPB02 : refusé" controle_dts_cam "$T/b5" x.dts 1 2>/dev/null
mkdir -p "$T/b6"; pb02 "$T/b6"; dts "$T/b6" exynos9820-beyond1lte-cam.dtsi
faux "B6 CA=1 avec un nœud du S2MPB02 non inclus : refusé" controle_dts_cam "$T/b6" x.dts 1 2>/dev/null
mkdir -p "$T/b7"; pb02 "$T/b7"; dts "$T/b7" $PB exynos9820-beyond1lte-cam.dtsi exynos9820-beyond1lte-cam.dtsi
faux "B7 CA=1, dtsi inclus deux fois : refusé" controle_dts_cam "$T/b7" x.dts 1 2>/dev/null

# C
if command -v dtc >/dev/null && command -v fdtget >/dev/null && command -v fdtput >/dev/null && command -v cpp >/dev/null && [ -d "$KSRC/include/dt-bindings" ]; then
	# nœud d'essai du S2MPB02, à la place de celui du BOOT FLASH=1 de capteurs-05
	cat > "$T/pb02.dtsi" <<'EOF'
&soc {
	i2c@10920000 {
		compatible = "samsung,exynos9820-hsi2c", "samsung,exynosautov9-hsi2c";
		reg = <0x10920000 0x1000>;
		#address-cells = <1>;
		#size-cells = <0>;
		status = "disabled";

		s2mpb02: pmic@59 {
			reg = <0x59>;
		};
	};
};
EOF
	dtb() {	# dtb SORTIE [AJOUT...] : le DTS du dépôt, USB, MUIC, PERIC, puis les lignes AJOUT
		local o=$1 d; shift
		d=$(mktemp -d "$T/dt.XXXXXX")
		cp "$B1"/exynos9820*.dts* "$T/pb02.dtsi" "$d/"
		mv "$d/pb02.dtsi" "$d/$PB"
		printf '\n#include "exynos9820-beyond1lte-usb.dtsi"\n#include "exynos9820-beyond1lte-muic.dtsi"\n#include "exynos9820-beyond1lte-peric.dtsi"\n' >> "$d/exynos9820-beyond1lte.dts"
		printf '%s\n' "$@" >> "$d/exynos9820-beyond1lte.dts"
		cpp -nostdinc -I"$d" -I"$KSRC/include" -I"$KSRC/scripts/dtc/include-prefixes" -undef -D__DTS__ \
			-x assembler-with-cpp "$d/exynos9820-beyond1lte.dts" > "$d/pp" 2> "$d/err" &&
			dtc -q -I dts -O dtb -o "$o" "$d/pp" 2>> "$d/err"
	}
	P="#include \"$PB\"" I=$'#define CAM_I2C_HZ 100000000
#include "exynos9820-beyond1lte-cam.dtsi"'
	if dtb "$T/c0.dtb" "$P"; then
		OK "C0 DTB sans caméra compilé (cpp, dtc)"
		vrai "C1 sans caméra : controle_dtb_cam 0 accepte" controle_dtb_cam "$T/c0.dtb" 0
		faux "C1 sans caméra : controle_dtb_cam 1 refuse" controle_dtb_cam "$T/c0.dtb" 1 $H 2>/dev/null
		vrai "C1 sans caméra : controle_dtb_peric 1 accepte" controle_dtb_peric "$T/c0.dtb" 1
	else KO "C0 DTB sans caméra"; fi
	if dtb "$T/c1.dtb" "$P" "$I"; then
		OK "C2 DTB avec le dtsi compilé (cpp, dtc)"
		vrai "C3 controle_dtb_cam 1 accepte (I2C_CAM2 à 100 MHz)" controle_dtb_cam "$T/c1.dtb" 1 $H
		faux "C3 controle_dtb_cam 1 refuse une autre horloge de I2C_CAM2 (99 MHz) ou aucune" eval 'controle_dtb_cam "$T/c1.dtb" 1 99000000 || controle_dtb_cam "$T/c1.dtb" 1' 2>/dev/null
		faux "C3 controle_dtb_cam 0 refuse le nœud" controle_dtb_cam "$T/c1.dtb" 0 2>/dev/null
		faux "C4 controle_dtb_peric refuse le DTB complet (consommateurs de PERIC)" controle_dtb_peric "$T/c1.dtb" 1 2>/dev/null
		vrai "C4 dtb_sans_cam puis controle_dtb_peric 1 : accepté" eval 'dtb_sans_cam "$T/c1.dtb" "$T/s1.dtb" && controle_dtb_peric "$T/s1.dtb" 1'
		vrai "C4 la copie sans caméra = le DTB sans caméra (même arbre décompilé)" \
			cmp -s <(dtc -q -I dtb -O dts -s "$T/s1.dtb" | grep -v 'phandle = ') <(dtc -q -I dtb -O dts -s "$T/c0.dtb" | grep -v 'phandle = ')
	else KO "C2 DTB avec le dtsi"; cat "$T"/dt.*/err | head -10; fi
	faux "C5 dtsi sans le nœud du S2MPB02 : erreur de dtc" dtb "$T/x.dtb" "$I"
	faux "C5 dtsi sans CAM_I2C_HZ : erreur de cpp (#error)" dtb "$T/x.dtb" "$P" '#include "exynos9820-beyond1lte-cam.dtsi"'
	# valeurs du DT relevé : broches du module 3j1, états de gpc1-5
	if [ -f "$DTS" ]; then
		m=$(sed -n '/fimc-is_sensor_3j1@10 {/,/^\t};/p' "$DTS")
		ref() { awk -v n="$1 {" '$0 ~ "^\t\t" n { f = 1 } f && /samsung,pin-(function|pud|drv)|samsung,pins/ { gsub(/[<>;"]/, ""); printf "%s ", $3 } f && /^\t\t};/ { exit }' "$DTS"; }
		vrai "C6 DT relevé : reset gpg2-5, sélecteur gpg4-3 (phandles des bancs 0x96 et 0x17b), MCLK gpc1-5" \
			test "$(grep -E 'gpio_(reset|subcam_sel|mclk) =' <<<"$m" | tr -d '\t' | paste -sd'|')" = "gpio_mclk = <0x1a3 0x05 0x01>;|gpio_reset = <0x96 0x05 0x01>;|gpio_subcam_sel = <0x17b 0x03 0x01>;"
		vrai "C6 DT relevé : les bancs 0x96, 0x17b, 0x1a3 sont gpg2, gpg4, gpc1" \
			test "$(for h in 0x96 0x17b 0x1a3; do grep -B12 -E "^\s*phandle = <$h>;" "$DTS" | grep -oE '^\s*gp[a-z][0-9]+ \{' | tail -1 | tr -d ' \t{'; done | paste -sd' ')" = "gpg2 gpg4 gpc1"
		vrai "C6 DT relevé : sensor-mclk1-out = gpc1-5 fonction 1 pull 1 drive 0 ; -fn = fonction 2 pull 0 drive 0" \
			test "$(ref sensor-mclk1-out)|$(ref sensor-mclk1-fn)" = "gpc1-5 0x01 0x01 0x00 |gpc1-5 0x02 0x00 0x00 "
		# I2C_CAM2 (camera-051) : le bus du 3J1, ses broches, ses états
		n=$(sed -n '/^\thsi2c@10880000 {/,/^\t};/p' "$DTS")
		vrai "C6 DT relevé : hsi2c@10880000 reg 0x10880000, SPI 0x19c (412), usi-i2c-v2, porte le 3J1 à 0x10" \
			test "$(grep -P '^\t\t(reg|interrupts) =|samsung,usi-i2c-v2;|^\t\tfimc-is-3j1@10 \{|^\t\t\treg = <0x10>;' <<<"$n" | tr -d '\t' | paste -sd'|')|$((0x19c))" = \
			"reg = <0x00 0x10880000 0x1000>;|interrupts = <0x00 0x19c 0x00>;|samsung,usi-i2c-v2;|fimc-is-3j1@10 {|reg = <0x10>;|412"
		vrai "C6 DT relevé : états default, on_i2c, off_i2c = 0x31d, 0x6c, 0x31d (hsi2c2-bus-in, hsi2c2-bus, hsi2c2-bus-in)" \
			test "$(grep -P '^\t\tpinctrl-(names|[0-2]) =' <<<"$n" | tr -d '\t' | LC_ALL=C sort | paste -sd'|')|$(for h in 0x31d 0x6c; do grep -B6 -E "^\s*phandle = <$h>;" "$DTS" | grep -oE '^\s*hsi2c2-bus(-in)? \{' | tail -1 | tr -d ' \t{'; done | paste -sd' ')" = \
			'pinctrl-0 = <0x31d>;|pinctrl-1 = <0x6c>;|pinctrl-2 = <0x31d>;|pinctrl-names = "default", "on_i2c", "off_i2c";|hsi2c2-bus-in hsi2c2-bus'
		vrai "C6 DT relevé : hsi2c2-bus = gpc0-4 gpc0-5 fonction 2 ; -in = fonction 0 ; tirage et force 0" \
			test "$(ref hsi2c2-bus)|$(ref hsi2c2-bus-in)" = "gpc0-4, 0x02 0x00 0x00 |gpc0-4, 0x00 0x00 0x00 "
	else SAUTE "C6 DT relevé absent ($DTS)"; fi
	cfaute() {	# cfaute DESCRIPTION LIGNES... : une faute ajoutée après le dtsi
		local q=$1; shift
		dtb "$T/f.dtb" "$P" "$I" "$@" || { KO "C7 faute non compilée : $q"; return; }
		faux "C7 controle_dtb_cam refuse : $q" controle_dtb_cam "$T/f.dtb" 1 $H 2>/dev/null
	}
	cfaute "reset sur gpg2-6" '&cam_avant { reset-gpios = <&gpg2 6 0>; };'
	cfaute "reset actif bas" '&cam_avant { reset-gpios = <&gpg2 5 1>; };'
	cfaute "sélecteur sur gpg2-3" '&cam_avant { subcam-sel-gpios = <&gpg2 3 0>; };'
	cfaute "un autre registre (BUCK du CMU)" '&cam_avant { reg = <0x1a24300c 0x4>, <0x1a241014 0x4>, <0x1a241814 0x4>; };'
	cfaute "un registre plus grand" '&cam_avant { reg = <0x1a24300c 0x8>, <0x1a241014 0x4>, <0x1a241810 0x4>; };'
	cfaute "status disabled" '&cam_avant { status = "disabled"; };'
	cfaute "autre compatible" '&cam_avant { compatible = "samsung,sensor-module-3j1"; };'
	cfaute "état de broches « default » (appliqué au probe)" '&cam_avant { pinctrl-names = "default", "mclk"; };'
	cfaute "un troisième état" '&cam_avant { pinctrl-2 = <&cam_mclk_fn>; };'
	cfaute "repos et mclk inversés" '&cam_avant { pinctrl-0 = <&cam_mclk_fn>; pinctrl-1 = <&cam_mclk_repos>; };'
	cfaute "MCLK en fonction 3" '&cam_mclk_fn { samsung,pin-function = <3>; };'
	cfaute "repos sans pull-down" '&cam_mclk_repos { samsung,pin-pud = <0>; };'
	cfaute "MCLK sur gpc1-4" '&cam_mclk_fn { samsung,pins = "gpc1-4"; };'
	cfaute "drive 3" '&cam_mclk_fn { samsung,pin-drv = <3>; };'
	cfaute "S2MPB02 visé ailleurs" '&cam_avant { ztos,s2mpb02 = <&pinctrl_peric0>; };'
	cfaute "S2MPB02 à 0x58" '&s2mpb02 { reg = <0x58>; };'
	cfaute "une alimentation de plus" '&cam_avant { vdd-supply = <&s2mpb02>; };'
	cfaute "un enfant" '&cam_avant { capteur@10 { reg = <0x10 0x4>; }; };'
	cfaute "un autre état cam-* sous PERIC1" '&pinctrl_peric1 { cam-autre { samsung,pins = "gpc0-4"; samsung,pin-function = <2>; }; };'
	cfaute "nœud ailleurs que camera@1a24300c" '/delete-node/ &cam_avant;' '&soc { camera@1a241014 { compatible = "ztos,beyond1lte-cam-avant"; }; };'
	# I2C_CAM2 (camera-051)
	cfaute "I2C_CAM2 : SPI 411" '&hsi2c_2 { interrupts = <GIC_SPI 411 IRQ_TYPE_LEVEL_HIGH>; };'
	cfaute "I2C_CAM2 : reg d'un autre bus (0x10870000)" '&hsi2c_2 { reg = <0x10870000 0x1000>; };'
	cfaute "I2C_CAM2 : 1 MHz (Samsung) au lieu de 100 kHz" '&hsi2c_2 { clock-frequency = <1000000>; };'
	cfaute "I2C_CAM2 : « default » en fonction 2 (broches prises au démarrage)" '&hsi2c_2 { pinctrl-0 = <&cam_i2c_fn>; };'
	cfaute "I2C_CAM2 : on_i2c vers l'entrée" '&hsi2c_2 { pinctrl-1 = <&cam_i2c_entree>; };'
	cfaute "I2C_CAM2 : off_i2c en fonction 2" '&hsi2c_2 { pinctrl-2 = <&cam_i2c_fn>; };'
	cfaute "I2C_CAM2 : un seul état" '&hsi2c_2 { pinctrl-names = "default"; /delete-property/ pinctrl-1; /delete-property/ pinctrl-2; };'
	cfaute "I2C_CAM2 : fonction 3" '&cam_i2c_fn { samsung,pin-function = <3>; };'
	cfaute "I2C_CAM2 : entrée avec pull-up" '&cam_i2c_entree { samsung,pin-pud = <3>; };'
	cfaute "I2C_CAM2 : broches gpc0-2/3 (I2C_CAM1)" '&cam_i2c_fn { samsung,pins = "gpc0-2", "gpc0-3"; };'
	cfaute "I2C_CAM2 : status disabled" '&hsi2c_2 { status = "disabled"; };'
	cfaute "I2C_CAM2 : un enfant (le capteur lié à un pilote)" '&hsi2c_2 { capteur@10 { compatible = "samsung,s5k3j1"; reg = <0x10>; }; };'
	cfaute "I2C_CAM2 : propriété de Samsung en plus" '&hsi2c_2 { samsung,usi-i2c-v2; };'
	cfaute "I2C_CAM2 : deux horloges" '&hsi2c_2 { clocks = <&i2c_cam2_ipclk>, <&i2c_cam2_ipclk>; };'
	cfaute "I2C_CAM2 : horloge à 26 MHz" '&i2c_cam2_ipclk { clock-frequency = <26000000>; };'
	cfaute "ztos,i2c vers le bus du S2MPB02" '&cam_avant { ztos,i2c = <&s2mpb02>; };'
	cfaute "nœud usi@108800c0 (écrirait un mode)" '&soc { usi@108800c0 { compatible = "samsung,exynos850-usi"; reg = <0x108800c0 0x20>; }; };'
	# une faute dans PERIC, cachée derrière la caméra : la relecture de PERIC la voit encore
	dtb "$T/g.dtb" "$P" "$I" '&gpg0 { #gpio-cells = <2>; };' '&soc { essai { gpios = <&gpg0 1 0>; }; };' &&
		dtb_sans_cam "$T/g.dtb" "$T/gs.dtb" && faux "C8 consommateur de gpg0 en plus : controle_dtb_peric le refuse après dtb_sans_cam" controle_dtb_peric "$T/gs.dtb" 1 2>/dev/null ||
		KO "C8 faute PERIC non posée"
else
	SAUTE "C DTB non compilé (dtc, fdtget, fdtput, cpp ou $KSRC/include absents ; KSRC)"
fi

# D : build-boot
g() { grep -qxF "$1" "$BB"; }
vrai "D1 dtsi inclus seulement avec CAM=1, puis controle_dts_cam" \
	eval "g '[ \"\$CA\" = 0 ] || printf '\''#define CAM_I2C_HZ %s\\n#include \"exynos9820-beyond1lte-cam.dtsi\"\\n'\'' \"\$CAM_I2C_HZ\" >> \"\$E/\$DTS\"' && g 'controle_dts_cam \"\$E\" \"\$DTS\" \"\$CA\" || exit 1'"
vrai "D2 choix de CAM après PERIC, avec PE et CAM_I2C_HZ" g 'CA=$(choix_cam "${CAM:-0}" "$PROFILE" "$PE" "${CAM_I2C_HZ:-}") || exit 1'
vrai "D3 DTB relu : caméra et I2C_CAM2 à CAM_I2C_HZ, et PERIC sans la caméra" \
	eval "g 'controle_dtb_cam \"\$DTB\" \"\$CA\" \"\${CAM_I2C_HZ:-}\" || exit 1' &&g '[ \"\$CA\" = 0 ] || { dtb_sans_cam \"\$DTB\" \"\$WORK/sans-cam.dtb\" \"\$HO\" \"\$BO\" || exit 1; DTBP=\$WORK/sans-cam.dtb; }' && g 'controle_dtb_peric \"\$DTBP\" \"\$PE\" \"\$HO\" \"\$FO\" \"\$BO\" \"\$VO\" || exit 1' && g 'DTBP=\$DTB'"
vrai "D4 refus d'un changement d'option intégrée hors MEDIA_, VIDEO_, V4L2_" \
	eval "grep -qF \"grep -vE '^> CONFIG_(MEDIA|VIDEO|V4L2)_'\" \"\$BB\" && grep -qF 'root : V4L2 change des options intégrées hors MEDIA_, VIDEO_, V4L2_' \"\$BB\""
# ztOS 0.5 (intégration, décision de x13alx) : V4L2 et IIO en modules dans root
# tous les jours ; hors root, absents ; dtsi de la caméra refusé sans CAM=1
vrai "D5 sans CAM=1 : dtsi refusé ; V4L2 et IIO refusés hors root, exigés en modules dans root" \
	eval "grep -qF 'dtsi de la caméra inclus sans CAM=1' \"\$BB\" && grep -qF 'IIO ou V4L2 présent hors du profil root' \"\$BB\" && grep -qF 'root : CONFIG_\$s absent (IIO et V4L2 en modules, 0.5)' \"\$BB\""
vrai "D5 blocs Kconfig IIO et V4L2 : profil root, pas les options d'essai" \
	test "$(sed -n '/^# IIO (root, ztOS 0.5)/,/^# BT=1 (ztOS 0.5)/p' "$BB" | grep -cx 'if \[ "\$PROFILE" = root \]; then')" = 2
vrai "D6 modules : dry=1, compatible, aucune dépendance ; hors de l'initramfs" \
	eval "grep -qF \"grep -q '^dry:.*(default 1)'\" \"\$BB\" && grep -qF \"grep -qF 'Cztos,beyond1lte-cam-avant'\" \"\$BB\" && grep -qF 'i2c-algo-bit|/mc\\.ko|videodev|v4l2-|cam-avant' \"\$BB\""
. <(sed -n 's/^\t\(CAM_MODS="[^"]*"\)$/\1/p' "$BB")
vrai "D7 lot : mc, v4l2-dv-timings, videodev, v4l2-async, v4l2-fwnode, cam-avant-b1lte" \
	test "${CAM_MODS:-}" = "mc.ko v4l2-dv-timings.ko videodev.ko v4l2-async.ko v4l2-fwnode.ko cam-avant-b1lte.ko"
vrai "D8 le compatible du dtsi est celui du pilote" \
	eval "grep -qF 'compatible = \"ztos,beyond1lte-cam-avant\";' \"\$B1/exynos9820-beyond1lte-cam.dtsi\" && grep -qF '{ .compatible = \"ztos,beyond1lte-cam-avant\" },' \"\$B1/camera/cam-avant-b1lte.c\""
vrai "D9 noms du dtsi = ceux du pilote (reset, subcam-sel, repos, mclk, ztos,s2mpb02)" \
	eval "grep -qF 'devm_gpiod_get(dev, \"reset\"' \"\$B1/camera/cam-avant-b1lte.c\" && grep -qF 'devm_gpiod_get(dev, \"subcam-sel\"' \"\$B1/camera/cam-avant-b1lte.c\" && grep -qF 'pinctrl_lookup_state(c->pins, \"repos\")' \"\$B1/camera/cam-avant-b1lte.c\" && grep -qF 'pinctrl_lookup_state(c->pins, \"mclk\")' \"\$B1/camera/cam-avant-b1lte.c\" && grep -qF '\"ztos,s2mpb02\"' \"\$B1/camera/cam-avant-b1lte.c\""
vrai "D9 I2C_CAM2 : ztos,i2c, on_i2c et off_i2c dans le dtsi et dans le pilote" \
	eval "grep -qF 'ztos,i2c = <&hsi2c_2>;' \"\$B1/exynos9820-beyond1lte-cam.dtsi\" && grep -qF 'pinctrl-names = \"default\", \"on_i2c\", \"off_i2c\";' \"\$B1/exynos9820-beyond1lte-cam.dtsi\" && grep -qF 'of_parse_phandle(dev->of_node, \"ztos,i2c\", 0)' \"\$B1/camera/cam-avant-b1lte.c\" && grep -qF 'pinctrl_lookup_state(c->bus_pins, \"on_i2c\")' \"\$B1/camera/cam-avant-b1lte.c\" && grep -qF 'pinctrl_lookup_state(c->bus_pins, \"off_i2c\")' \"\$B1/camera/cam-avant-b1lte.c\""
vrai "D13 CAM=1 : I2C_EXYNOS5 en module et la ligne « #define CAM_I2C_HZ » exigés ; dtsi refusé sans CAM_I2C_HZ" \
	eval "grep -qF 'for s in PINCTRL_EXYNOS=y GPIOLIB=y REGMAP_I2C=y I2C_EXYNOS5=m; do' \"\$BB\" && grep -qF 'grep -qx \"#define CAM_I2C_HZ \$CAM_I2C_HZ\" \"\$E/\$DTS\"' \"\$BB\" && grep -qx '#error \"CAM_I2C_HZ (I2C_CAM2_IPCLK_HZ read by camera.sh) is not defined\"' \"\$B1/exynos9820-beyond1lte-cam.dtsi\""
vrai "D10 reg du dtsi = adresses du pilote (Q-channel, mux, diviseur)" \
	test "$(grep -oE 'reg = <0x1a24300c 0x4>, <0x1a241014 0x4>, <0x1a241810 0x4>;' "$B1/exynos9820-beyond1lte-cam.dtsi")|$(grep -E '^#define CIS1_(QCH|MUX|DIV)[[:space:]]' "$B1/camera/cam-avant-b1lte.c" | awk '{print $3}' | paste -sd' ')" = \
	"reg = <0x1a24300c 0x4>, <0x1a241014 0x4>, <0x1a241810 0x4>;|0x1a241014 0x1a241810 0x1a24300c"
if [ -f "$KSRC/drivers/media/Kconfig" ]; then
	vrai "D11 cibles des modules présentes dans 7.3.7 (mc, v4l2-dv-timings, videodev, v4l2-async, v4l2-fwnode)" \
		eval "grep -qx 'obj-\$(CONFIG_MEDIA_SUPPORT) += mc.o' \"\$KSRC/drivers/media/mc/Makefile\" && grep -qx 'obj-\$(CONFIG_VIDEO_DEV) += v4l2-dv-timings.o videodev.o' \"\$KSRC/drivers/media/v4l2-core/Makefile\" && grep -qx 'obj-\$(CONFIG_V4L2_ASYNC) += v4l2-async.o' \"\$KSRC/drivers/media/v4l2-core/Makefile\" && grep -qx 'obj-\$(CONFIG_V4L2_FWNODE) += v4l2-fwnode.o' \"\$KSRC/drivers/media/v4l2-core/Makefile\""
	miss=$(for s in MEDIA_SUPPORT MEDIA_SUPPORT_FILTER MEDIA_CAMERA_SUPPORT VIDEO_DEV MEDIA_CONTROLLER VIDEO_CAMERA_SENSOR MEDIA_SUBDRV_AUTOSELECT \
		MEDIA_ANALOG_TV_SUPPORT MEDIA_DIGITAL_TV_SUPPORT MEDIA_RADIO_SUPPORT MEDIA_SDR_SUPPORT MEDIA_PLATFORM_SUPPORT MEDIA_TEST_SUPPORT MEDIA_USB_SUPPORT MEDIA_PCI_SUPPORT; do
		grep -rqE "^(menu)?config $s\$" "$KSRC/drivers/media" || echo "$s"; done | paste -sd' ')
	vrai "D12 options de CAM=1 présentes dans les Kconfig de 7.3.7${miss:+ (absentes : $miss)}" test -z "$miss"
else SAUTE "D11-D12 arbre 7.3.7 absent ($KSRC)"; fi

# E : le bloc Kconfig V4L2 (root) rejoué sur une copie
CONFBIN=$(dirname "$CONF")/scripts/kconfig/conf
# l'arbre des sources doit rester propre (Kbuild refuse O= sinon)
sales() { local d; for d in include/config include/generated; do [ ! -e "$KSRC/$d" ] || echo "$d"; done | paste -sd' '; }
SALES_AVANT=$(sales)
if [ -f "$CONF" ] && [ -x "$CONFBIN" ] && [ -x "$KSRC/scripts/config" ] && command -v aarch64-linux-gnu-gcc >/dev/null; then
	if grep -qx 'CONFIG_SND=m' "$CONF"; then
		mkdir -p "$T/o" "$T/w"
		sed -n '/^# V4L2 (root, ztOS 0.5/,/^fi$/p' "$BB" > "$T/bloc.sh"
		KOUT=$T/o WORK=$T/w PROFILE=root
		cfg() { "$KSRC/scripts/config" --file "$KOUT/.config" "$@"; }
		make() {	# seulement « make -s O=… olddefconfig » : le conf déjà construit, rien de compilé
			[ "$*" = "-s O=$KOUT olddefconfig" ] || { echo "make inattendu : $*" >&2; return 1; }
			local x=aarch64-linux-gnu-
			# comme Kbuild avec O= : conf tourne dans le dossier de sortie de
			# l'essai (il y écrit include/config et include/generated), les
			# sources lues par srctree. Jamais « cd $KSRC » : le 2026-12-06,
			# include/config et include/generated laissés dans les sources ont
			# fait refuser la construction du BOOT (« source tree not clean »).
			(cd "$KOUT" && KCONFIG_CONFIG="$KOUT/.config" srctree="$KSRC" ARCH=arm64 SRCARCH=arm64 CC=${x}gcc LD=${x}ld \
				NM=${x}nm OBJCOPY=${x}objcopy READELF=${x}readelf AR=${x}ar HOSTCC=gcc HOSTCXX=g++ CROSS_COMPILE=$x \
				RUSTC=rustc BINDGEN=bindgen PAHOLE=pahole KERNELVERSION=7.3.7 timeout 120 "$CONFBIN" -s --olddefconfig Kconfig 2>/dev/null)
		}
		# base : la copie passée une fois par olddefconfig ; l'émulation de make doit la laisser telle quelle
		cp "$CONF" "$T/o/.config"; make -s O="$KOUT" olddefconfig
		d=$(diff <(grep '=[ym]$' "$CONF" | sort) <(grep '=[ym]$' "$T/o/.config" | sort) | grep '^[<>]' | paste -sd' ')
		vrai "E0 émulation de olddefconfig fidèle (copie de root inchangée en =y et =m)${d:+ : $d}" test -z "$d"
		# avant le bloc : MEDIA_SUPPORT retiré, comme au début de build-boot
		# (la configuration peut déjà le porter après la reconstruction de la 0.5)
		cfg --disable MEDIA_SUPPORT; make -s O="$KOUT" olddefconfig; cp "$T/o/.config" "$T/base"
		vrai "E0 copie sans MEDIA_SUPPORT ni VIDEO_DEV avant le bloc" test -z "$(grep -E '^CONFIG_(MEDIA_SUPPORT|VIDEO_DEV)=' "$T/base")"
		vrai "E0 bloc tiré de build-boot (cfg, olddefconfig, refus)" test "$(grep -c 'cfg \|make -s O=\$KOUT olddefconfig\|exit 1' "$T/bloc.sh")" -ge 4
		( set -e; . "$T/bloc.sh" ) > "$T/e.txt" 2>&1
		vrai "E1 bloc rejoué sans refus (aucune option intégrée hors MEDIA_, VIDEO_, V4L2_ changée)" test $? = 0 -a -z "$(grep -v '^$' "$T/e.txt")"
		[ ! -s "$T/e.txt" ] || head -15 "$T/e.txt"
		for s in MEDIA_SUPPORT=m MEDIA_CAMERA_SUPPORT=y MEDIA_CONTROLLER=y VIDEO_DEV=m V4L2_ASYNC=m V4L2_FWNODE=m; do
			vrai "E2 CONFIG_$s" grep -qx "CONFIG_$s" "$T/o/.config"
		done
		bad=$(grep -E '^CONFIG_(VIDEO_[A-Z0-9_]+|DVB_[A-Z0-9_]+|VIDEOBUF2_[A-Z0-9_]+|USB_VIDEO_CLASS|MEDIA_SUBDRV_AUTOSELECT|MEDIA_(ANALOG_TV|DIGITAL_TV|RADIO|SDR|PLATFORM|TEST|USB|PCI)_SUPPORT)=' "$T/o/.config" |
			grep -vxE 'CONFIG_VIDEO_(DEV=m|CAMERA_SENSOR=y|V4L2_SUBDEV_API=y|V4L2_I2C=y)' | paste -sd' ')
		vrai "E3 aucun capteur, pont, USB, PCI, TV, radio${bad:+ : $bad}" test -z "$bad"
		vrai "E4 =m nouveaux : exactement MEDIA_SUPPORT, VIDEO_DEV, V4L2_ASYNC, V4L2_FWNODE" \
			test "$(comm -13 <(grep '=m$' "$T/base" | sort) <(grep '=m$' "$T/o/.config" | sort) | paste -sd' ')" = "CONFIG_MEDIA_SUPPORT=m CONFIG_V4L2_ASYNC=m CONFIG_V4L2_FWNODE=m CONFIG_VIDEO_DEV=m"
		vrai "E5 aucun =m retiré" test -z "$(comm -23 <(grep '=m$' "$T/base" | sort) <(grep '=m$' "$T/o/.config" | sort))"
		# contre-épreuve : un changement =y hors MEDIA_ est bien refusé
		cp "$T/base" "$T/o/.config"
		sed 's/--enable VIDEO_CAMERA_SENSOR$/--enable VIDEO_CAMERA_SENSOR --enable I2C_MUX/' "$T/bloc.sh" > "$T/bloc-f.sh"
		( set -e; . "$T/bloc-f.sh" ) > "$T/ef.txt" 2>&1
		vrai "E6 faute : I2C_MUX intégré en plus → refusé" grep -q 'change des options intégrées hors MEDIA_' "$T/ef.txt"
		# F (ztOS 0.5, intégration) : la configuration de tous les jours de
		# root, les blocs IIO puis V4L2 tirés tels quels de build-boot, rejoués
		# sur une copie sans IIO ni MEDIA_SUPPORT ; rien n'est compilé
		sed -n '/^# IIO (root, ztOS 0.5)/,/^# BT=1 (ztOS 0.5)/p' "$BB" | sed '$d' > "$T/blocs.sh"
		vrai "F0 blocs IIO et V4L2 tirés de build-boot (deux « if [ \"\$PROFILE\" = root ] »)" \
			test "$(grep -cx 'if \[ "\$PROFILE" = root \]; then' "$T/blocs.sh")" = 2
		cp "$CONF" "$T/o/.config"; cfg --disable MEDIA_SUPPORT --disable IIO; make -s O="$KOUT" olddefconfig; cp "$T/o/.config" "$T/base-f"
		( set -e; PROFILE=root; . "$T/blocs.sh" ) > "$T/f.txt" 2>&1
		vrai "F1 root : blocs rejoués sans refus" test $? = 0 -a -z "$(grep -v '^$' "$T/f.txt")"
		[ ! -s "$T/f.txt" ] || head -15 "$T/f.txt"
		vrai "F2 root : =m nouveaux, exactement le cœur IIO et le cœur V4L2" test \
			"CONFIG_IIO=m CONFIG_IIO_KFIFO_BUF=m CONFIG_IIO_TRIGGERED_BUFFER=m CONFIG_MEDIA_SUPPORT=m CONFIG_V4L2_ASYNC=m CONFIG_V4L2_FWNODE=m CONFIG_VIDEO_DEV=m" \
			= "$(comm -13 <(grep '=m$' "$T/base-f" | sort) <(grep '=m$' "$T/o/.config" | sort) | LC_ALL=C sort | paste -sd' ')"
		vrai "F3 root : aucun =m retiré" test -z "$(comm -23 <(grep '=m$' "$T/base-f" | sort) <(grep '=m$' "$T/o/.config" | sort))"
		bad=$(diff <(grep '=y$' "$T/base-f" | sort) <(grep '=y$' "$T/o/.config" | sort) | grep '^[<>]' | grep -vE '^> CONFIG_(IIO|MEDIA|VIDEO|V4L2)_' | paste -sd' ')
		vrai "F4 root : aucune option intégrée hors IIO_, MEDIA_, VIDEO_, V4L2_ changée${bad:+ : $bad}" test -z "$bad"
		vrai "F5 root : ni IIO ni V4L2 intégrés (=y)" test -z "$(grep -E '^CONFIG_(IIO|MEDIA_SUPPORT|VIDEO_DEV|V4L2_ASYNC|V4L2_FWNODE)=y' "$T/o/.config")"
		cp "$T/base-f" "$T/o/.config"
		( set -e; PROFILE=flash; . "$T/blocs.sh" ) > "$T/f2.txt" 2>&1
		vrai "F6 profil flash : rien ne change (ni IIO ni V4L2)" cmp -s "$T/base-f" "$T/o/.config"
		# le contrôle du profil, tiré tel quel : root exige IIO et V4L2 en
		# modules ; les autres profils les refusent
		sed -n '/^# IIO et V4L2 (ztOS 0.5) : en modules dans le profil root/,/^# Hub et flash (ztOS 0.5) : HUB=1 et FLASH=1/p' "$BB" | sed '$d' > "$T/ctl.sh"
		cp "$T/base-f" "$T/o/.config"; ( set -e; PROFILE=root; . "$T/blocs.sh" ) >/dev/null 2>&1; cp "$T/o/.config" "$T/root.config"
		ctl() { ( KOUT=$1 PROFILE=$2; . "$T/ctl.sh" ) >/dev/null 2>&1; }
		mkdir -p "$T/cr" "$T/cb"; cp "$T/root.config" "$T/cr/.config"; cp "$T/base-f" "$T/cb/.config"
		vrai "F7 contrôle : root avec IIO et V4L2 en modules accepté" ctl "$T/cr" root
		faux "F7 contrôle : root sans IIO ni V4L2 refusé" ctl "$T/cb" root
		vrai "F8 contrôle : flash sans IIO ni V4L2 accepté" ctl "$T/cb" flash
		faux "F8 contrôle : flash avec IIO et V4L2 refusé" ctl "$T/cr" flash
		sed -i 's/^CONFIG_IIO=m$/CONFIG_IIO=y/' "$T/cr/.config"
		faux "F9 contrôle : root avec IIO intégré (=y) refusé" ctl "$T/cr" root
	else SAUTE "E-F $CONF n'est pas la configuration de root (SND=m)"; fi
else SAUTE "E-F conf ou configuration absents ($CONFBIN, $CONF)"; fi
# G : les sources du noyau sans include/config ni include/generated, avant
# comme après l'essai (sinon Kbuild refuse toute construction avec O=)
if [ -d "$KSRC" ]; then
	s=$(for d in $(sales); do case " $SALES_AVANT " in *" $d "*) ;; *) echo "$d" ;; esac; done | paste -sd' ')
	vrai "G1 sources propres avant l'essai ($KSRC)${SALES_AVANT:+ : déjà présents : $SALES_AVANT}" test -z "$SALES_AVANT"
	vrai "G2 sources propres après l'essai, rien d'écrit dedans${s:+ : apparus : $s}" test -z "$s"
else SAUTE "G arbre 7.3.7 absent ($KSRC)"; fi

echo "== $ok OK, $ko KO (test-cam-boot-b1lte, $saute sautés)"
[ "$ko" = 0 ]

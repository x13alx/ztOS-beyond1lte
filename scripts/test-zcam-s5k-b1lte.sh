#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-12
#
# test-zcam-s5k-b1lte : essai à vide (< 1 min) du pilote de l'ultra
# grand-angle S5K3P9 (kernel/beyond1lte/camera/zcam-s5k-b1lte.c), de son
# arbre (exynos9820-beyond1lte-cam-ugA.dtsi) et du générateur de ses tables
# (scripts/mk-s5k-tables.py). 0.6 ligne 12, branche 06-camera. Sans root,
# rien sur le téléphone, ni BOOT ni image.
#
#   scripts/test-zcam-s5k-b1lte.sh
#
# A : source : dry=1 par défaut ; le bus du capteur seulement dans
#     zcam_read et zcam_write, après « dry » ; alimentations, reset, horloge
#     et broches seulement dans les fonctions de marche et d'arrêt, derrière
#     « if (!dry) » ou zcam_pins ; ordre de Samsung ; noms des alimentations
#     = ceux du dtsi ; aucune table de registres dans le dépôt.
# B : valeurs : dtsi contre le DT relevé (adresse, reset, broches,
#     interruptions) ; mode contre le pllinfo de Samsung (longueurs de ligne
#     et de trame, horloge des pixels recalculée) ; alimentations du dtsi =
#     rails du dtsi des alimentations.
# C : générateur, sur l'en-tête de SAM : trois tables, conteneur relu octet
#     par octet comme le fait zcam_tables_check ; en-tête altéré refusé.
#     Le fichier produit reste dans un dossier temporaire.
# E : (0.6, shell 12, 2026-12-14) le second modèle, S5K2L4 : séquence
#     d'alimentation, délais et ordre d'arrêt contre fimc-is-device-module-2l4.c
#     de SAM ; mode contre pllinfo_A_4032x3024_30fps ; révisions contre le DT
#     relevé (rev_reg) ; tables du 2L4 fabriquées et relues ; le S5K3P9 garde
#     sa séquence d'avant (drapeaux du modèle).
# D : objet compilé sur 7.3.7 (W=1, sans avertissement) en module externe
#     contre la sortie OUT_CAM06 (défaut ~/src/b1-build/linux-7.3.7/out-b1,
#     lue seulement : M= dans un dossier temporaire), si V4L2 y est.
# Variables : DTS, SAM, LINUX, OUT_CAM06.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
C=$SRC/kernel/beyond1lte/camera/zcam-s5k-b1lte.c
D=$SRC/kernel/beyond1lte/exynos9820-beyond1lte-cam-ugA.dtsi
DA=$SRC/kernel/beyond1lte/exynos9820-beyond1lte-cam-alims.dtsi
G=$SRC/scripts/mk-s5k-tables.py
DTS=${DTS:-$SRC/../ztos-device-samsung-beyond1lte/releves/06-live.dts}
SAM=${SAM:-$HOME/src/samsung-ref/k9820}
LINUX=${LINUX:-$HOME/src/b1-build/linux-7.3.7}
OUT_CAM06=${OUT_CAM06:-$LINUX/out-b1}
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0; saute=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
SAUTE() { echo "--  $*"; saute=$((saute+1)); }
vrai() { local n=$1; shift; if "$@"; then OK "$n"; else KO "$n"; fi; }
egal() { if [ "$2" = "$3" ]; then OK "$1"; else KO "$1 : attendu [$2], obtenu [$3]"; fi; }
corps() { sed -n "/^static [a-z0-9_ *]*$1(/,/^}/p" "$C"; }
qui() { # fonctions du pilote où apparaît le motif
	awk -v m="$1" '/^static .*\(/ { f = $0; sub(/\(.*/, "", f); sub(/.*[ *]/, "", f) } $0 ~ m { print f }' "$C" | sort -u | paste -sd' '
}

# A
vrai "A1 dry=1 par défaut" grep -qx 'static bool dry = true;' "$C"
egal "A2 bus du capteur : zcam_read (i2c_transfer), zcam_write (i2c_master_send)" "zcam_read zcam_write" "$(qui 'i2c_transfer|i2c_master_send|i2c_smbus')"
vrai "A3 zcam_read : refus si dry ou hors tension, avant i2c_transfer" \
	test "$(corps zcam_read | grep -n 'if (dry || !c->powered)\|i2c_transfer' | cut -d: -f1 | paste -sd' ' | awk '{print ($1 < $2)}')" = 1
vrai "A4 zcam_write : « if (dry) » et son return avant i2c_master_send" \
	test "$(corps zcam_write | grep -n 'if (dry)\|i2c_master_send' | cut -d: -f1 | paste -sd' ' | awk '{print ($1 < $2)}')" = 1
egal "A5 alimentations : seulement dans les fonctions de marche et d'arrêt" "zcam_power_on zcam_supplies_off" "$(qui 'regulator_(enable|disable|set_voltage)[(]')"
egal "A6 horloge : seulement dans zcam_power_on et zcam_power_off" "zcam_power_off zcam_power_on" "$(qui 'clk_(prepare_enable|disable_unprepare)[(]')"
egal "A7 reset : seulement dans les fonctions de marche et d'arrêt" "zcam_power_on zcam_release_reset zcam_reset_and_bus_off" "$(qui 'gpiod_(set_value|direction_output)')"
egal "A8 broches : seulement dans zcam_pins et zcam_power_on (broche MCLK, derrière « dry ? 0 : »)" "zcam_pins zcam_power_on" "$(qui 'pinctrl_select_state')"
vrai "A8b zcam_power_on : la broche MCLK seulement par « dry ? 0 : pinctrl_select_state »" \
	test "$(corps zcam_power_on | grep -c 'pinctrl_select_state')$(corps zcam_power_on | grep -c 'ret = dry ? 0 : pinctrl_select_state(c->pins, c->actif);')" = 11
for f in zcam_power_on zcam_power_off zcam_supplies_off zcam_release_reset zcam_reset_and_bus_off; do
	vrai "A9 $f : chaque écriture matérielle derrière « if (!dry) »" \
		test "$(corps "$f" | grep -B1 -E 'regulator_(enable|disable|set_voltage)\(|clk_(prepare_enable|disable_unprepare)\(|gpiod_' | grep -cE 'if \(!dry\)')" = "$(corps "$f" | grep -cE 'regulator_(enable|disable|set_voltage)\(|clk_(prepare_enable|disable_unprepare)\(|gpiod_')"
done
egal "A10 ordre dans zcam_power_on : reset, tension, rail, bus, (reset), broche MCLK, MCLK, (reset)" \
	"hold reset|set_uV|regulator_enable|I2C pins on|!m->reset_after_mclk|MCLK pin|start MCLK|if (m->reset_after_mclk)" \
	"$(corps zcam_power_on | grep -oF -e 'hold reset' -e 'set_uV' -e 'regulator_enable' -e 'I2C pins on' -e '!m->reset_after_mclk' -e 'MCLK pin' -e 'start MCLK' -e 'if (m->reset_after_mclk)' | awk '!vu[$0]++' | paste -sd'|')"
m3p9() { sed -n '/^static const struct zcam_model s5k3p9 = {/,/^};/p' "$C"; }
m2l4() { sed -n '/^static const struct zcam_model s5k2l4 = {/,/^};/p' "$C"; }
egal "A16 S5K3P9 : sa séquence d'avant (reset après VDD_EXT, relâché avant MCLK, 1,1 ms ; arrêt I/O, numérique, analogique, puis VDD_EXT)" \
	".reset_first = false,|.reset_after_mclk = false,|.mclk_us = 1100,|.off_early = { 3, 2, 1, ZS_FIN },|.off_late = { 0, ZS_FIN },|.stream_on = 0x0100,|.stop_len = 2," \
	"$(m3p9 | grep -oE '\.(reset_first|reset_after_mclk|mclk_us|off_early|off_late|stream_on|stop_len) = [^;]*,' | paste -sd'|')"
egal "A11 alimentations dans l'ordre de Samsung : vddext avdd dvdd dovdd" "vddext avdd dvdd dovdd" \
	"$(grep -o 's5k3p9_supplies\[\] = { [^}]* }' "$C" | grep -o '"[a-z]*"' | tr -d '"' | paste -sd' ')"
egal "A12 dtsi : mêmes noms d'alimentations" "avdd dovdd dvdd vddext" \
	"$(grep -oE '^[[:space:]]*[a-z]+-supply' "$D" | sed 's/-supply//; s/[[:space:]]//g' | sort | paste -sd' ')"
vrai "A13 aucune table de registres dans le dépôt (pas de 0x6f12, 0x6028, 0x602a dans le pilote)" \
	test "$(grep -ciE '0x6f12|0x6028|0x602a' "$C")" = 0
vrai "A14 dtsi : CAM_I2C1_HZ et SOCLE_CIS_CLK3 exigés (#error)" \
	test "$(grep -cE '^#error "(CAM_I2C1_HZ|SOCLE_CIS_CLK3) ' "$D")" = 2
vrai "A15 récepteur décrit mais coupé (status disabled)" \
	test "$(sed -n '/csis1: csis@17040000/,/^	};/p' "$D" | grep -c 'status = "disabled";')" = 1

# B
if [ -f "$DTS" ]; then
	egal "B1 capteur : compatible et adresse du DT relevé (fimc-is-3p9@2D, 0x2d)" "0x2d" \
		"$(sed -n '/fimc-is-3p9@2D {/,/};/p' "$DTS" | awk '/reg = </ { sub(/.*</, ""); sub(/>.*/, ""); print; exit }')"
	egal "B2 reset : gpg0-3 (gpio_reset du module, phandle de gpg0)" "gpg0 3" \
		"$(p=$(sed -n '/fimc-is_sensor_3p9@2D {/,/};/p' "$DTS" | awk '/gpio_reset/ { sub(/.*</, ""); print $1, $2 }'); \
		   ph=${p% *}; b=$(awk -v ph="$ph" '/^[[:space:]]*[a-z0-9-]+ \{/ { n = $1 } $0 ~ "phandle = <"ph">;" { print n; exit }' "$DTS"); echo "$b $(( ${p#* } ))")"
	egal "B3 broche MCLK : gpc1-7 (sensor-mclk3-out et -fn)" "gpc1-7 gpc1-7" \
		"$(for n in sensor-mclk3-out sensor-mclk3-fn; do sed -n "/^[[:space:]]*$n {/,/};/p" "$DTS" | grep -o '"gpc[0-9]-[0-9]"' | tr -d '"'; done | paste -sd' ')"
	egal "B4 bus : interruption de hsi2c@10870000 (0x19b = 411)" "411" \
		"$(sed -n '/hsi2c@10870000 {/,/};/p' "$DTS" | awk '/interrupts = </ { sub(/.*</, ""); print $2; exit }' | xargs printf '%d')"
	vrai "B5 dtsi : SPI 411, gpg0 3, gpc1-7, gpc0-2/3" \
		test "$(grep -c 'GIC_SPI 411' "$D")$(grep -c '&gpg0 3 GPIO_ACTIVE_LOW' "$D")$(grep -c '"gpc1-7"' "$D")$(grep -c '"gpc0-2", "gpc0-3"' "$D")" = 1122
	egal "B6 récepteur CSIS1 : 0x17040000, interruptions 310 et 316" "0x136 0x13c" \
		"$(sed -n '/fimc_is_sensor@17040000 {/,/};/p' "$DTS" | awk '/interrupts = </ { sub(/.*</, ""); print $2, $5; exit }')"
else SAUTE "B1-B6 DT relevé absent"; fi
p=$(timeout 60 git -C "$SAM" show a412cfa:drivers/media/platform/exynos/fimc-is2/sensor/module_framework/cis/fimc-is-cis-3p9-setA.h 2>/dev/null |
	sed -n '/pllinfo_A_2304x1728_60fps = {/,/};/p')
if [ -n "$p" ]; then
	v() { printf '%s\n' "$p" | grep "($1)" | grep -o '0x[0-9A-Fa-f]*' | head -1; }
	egal "B7 longueurs de trame et de ligne = pllinfo 2304x1728 de SAM" "$(( $(v 0x0340) )) $(( $(v 0x0342) ))" \
		"$(( $(m3p9 | grep -o '\.fll = 0x[0-9a-f]*' | cut -d' ' -f3) )) $(( $(m3p9 | grep -o '\.llp = 0x[0-9a-f]*' | cut -d' ' -f3) ))"
	egal "B8 horloge des pixels = 26 MHz / pre x mult / vt_pix x 4" \
		"$(( 26000000 * $(v 0x0306) * 4 / ($(v 0x0304) * $(v 0x0300)) ))" \
		"$(m3p9 | grep -o '\.pixel_rate = [0-9]*' | cut -d' ' -f3)"
else SAUTE "B7-B8 SAM illisible ($SAM)"; fi
egal "B9 alimentations du capteur = rails du dtsi des alimentations" "pb02_buck2 pb02_ldo15 pb02_ldo4 pb02_ldo8" \
	"$(for s in vddext avdd dvdd dovdd; do grep -o "$s-supply = <&[a-z0-9_]*>" "$D" | sed 's/.*&//; s/>//'; done | paste -sd' ')"
vrai "B10 ces rails existent dans le dtsi des alimentations" \
	test "$(for r in pb02_buck2 pb02_ldo15 pb02_ldo4 pb02_ldo8; do grep -c "^[[:space:]]*$r: " "$DA"; done | tr -d '\n')" = 1111

# C : générateur
if timeout 60 git -C "$SAM" show a412cfa:drivers/media/platform/exynos/fimc-is2/sensor/module_framework/cis/fimc-is-cis-3p9-setA.h > "$T/setA.h" 2>/dev/null; then
	if python3 -I "$G" "$T/setA.h" "$T/s5k3p9-b1lte.bin" > "$T/gen.txt" 2>&1; then
		OK "C1 tables fabriquées"
		g=$(awk '/sensor_3p9_setfile_A_Global\[\]/,/^};/' "$T/setA.h")
		egal "C2 table globale : une entrée par ligne de SAM, moins l'en-tête de rafale" \
			"sensor_3p9_setfile_A_Global : $(( $(grep -c '0x0[02],$' <<< "$g") - $(grep -c 'I2C_MODE_BURST_ADDR' <<< "$g") )) entrées" \
			"$(head -1 "$T/gen.txt")"
		vrai "C2b la rafale devient 280 écritures vers 0x6f12 (compte des mots BURST_DATA)" \
			test "$(grep -c 'I2C_MODE_BURST_DATA' <<< "$g")" = 280
		python3 -I - "$T/s5k3p9-b1lte.bin" > "$T/relu.txt" 2>&1 <<'EOF'
import struct, sys
d = open(sys.argv[1], "rb").read()
assert d[:8] == b"ZTS5K\0\0\1", "magie"
m, r, n, z = struct.unpack_from("<HHHH", d, 8)
assert (m, r, n, z) == (0x3109, 0xa101, 3, 0), "en-tête"
at = 16
for t in range(n):
    c, = struct.unpack_from("<I", d, at); at += 4
    for i in range(c):
        a, v, l = struct.unpack_from("<HHB", d, at); at += 5
        if a == 0xffff:
            assert l == 0 and v <= 65000, "délai"
        else:
            assert l in (1, 2) and (l == 2 or v <= 255), "entrée"
    print(t, c)
assert at == len(d), "fin"
print("RELU-OK")
EOF
		egal "C3 conteneur relu comme zcam_tables_check (en-tête, entrées, fin exacte)" "RELU-OK" "$(tail -1 "$T/relu.txt")"
		sed 's/0x6000,\t0x0085/0x6000,\t0x0086/' "$T/setA.h" > "$T/faux.h"
		vrai "C4 en-tête altéré : refusé" bash -c "! python3 -I '$G' '$T/faux.h' '$T/faux.bin' >/dev/null 2>&1 && [ ! -e '$T/faux.bin' ]"
	else KO "C1 générateur"; cat "$T/gen.txt"; fi
else SAUTE "C SAM illisible ($SAM)"; fi

# E : second modèle, S5K2L4
s2=$(timeout 60 git -C "$SAM" show a412cfa:drivers/media/platform/exynos/fimc-is2/sensor/module_framework/modules/fimc-is-device-module-2l4.c 2>/dev/null)
if [ -n "$s2" ]; then
	# l.272-301 (NORMAL ON, sans l'OIS ni VDDIO_1.8V_TOF : USE_TOF_IO_DENOISE_REAR_CAMERA_IO n'est défini que pour d'autres modèles)
	on=$(printf '%s\n' "$s2" | sed -n '/NORMAL ON/,/HW INIT/p' | grep 'GPIO_SCENARIO_ON, gpio_none, "VDD' | grep -v 'OIS\|_TOF' |
		sed 's/.*gpio_none, "\([^"]*\)", PIN_REGULATOR, 1, \([0-9]*\)[ ,)].*/\1 \2/' | paste -sd'|')
	egal "E1 rails du 2L4 dans l'ordre de SAM, avec leurs attentes (µs)" \
		"VDDD_RET_1.0V_CAM 1|VDDA_2.8V_CAM 0|VDDA_2.4V_CAM 1|VDDD_1.0V_CAM 1|VDDAF_COMMON_CAM 1|VDDIO_1.8V_CAM 1|VDDQ_1.1V_CAM 1000" "$on"
	egal "E2 nos rails, nos attentes : vddret avdd avdd2 dvdd afvdd dovdd vddq ; 1 0 1 1 1 1 1000" \
		"vddret avdd avdd2 dvdd afvdd dovdd vddq ; 1 0 1 1 1 1 1000" \
		"$(grep -A2 's5k2l4_supplies\[\] = {' "$C" | grep -o '"[a-z0-9]*"' | tr -d '"' | paste -sd' ') ; $(m2l4 | grep -o '\.on_us = { [^}]* }' | grep -o '[0-9]\+' | paste -sd' ')"
	vrai "E3 VDDD_RET à 1 025 000 µV avant sa mise en marche (SET_PIN_VOLTAGE de SAM)" \
		bash -c 'grep -q "\"VDDD_RET_1.0V_CAM\", PIN_REGULATOR, 1, 1, 1025000" <<< "$1" && grep -q "\.set_uV = { 1025000 }," <<< "$2"' _ "$s2" "$(m2l4)"
	vrai "E4 MCLK 1,5 ms, reset haut ensuite 3 ms (SAM), et dans nos drapeaux" \
		bash -c 'grep -q "\"MCLK\", PIN_MCLK, 1, 1500" <<< "$1" && grep -q "\"sen_rst high\", PIN_OUTPUT, 1, 3000" <<< "$1" &&
			grep -q "\.reset_first = true," <<< "$2" && grep -q "\.reset_after_mclk = true," <<< "$2" &&
			grep -q "\.mclk_us = 1500," <<< "$2" && grep -q "\.reset_us = 3000," <<< "$2"' _ "$s2" "$(m2l4)"
	off=$(printf '%s\n' "$s2" | sed -n '/NORMAL OFF/,/RETENTION ON/p' | grep -o '"VDD[^"]*"' | tr -d '"' | grep -v 'OIS\|_TOF' | paste -sd' ')
	egal "E5 ordre d'arrêt des rails de SAM (l.328-362, sans l'OIS)" \
		"VDDAF_COMMON_CAM VDDQ_1.1V_CAM VDDD_1.0V_CAM VDDA_2.8V_CAM VDDA_2.4V_CAM VDDD_RET_1.0V_CAM VDDIO_1.8V_CAM" "$off"
	egal "E6 nos listes d'arrêt : afvdd vddq dvdd avdd avdd2 | vddret dovdd (indices 4 6 3 1 2 | 0 5)" \
		".off_early = { 4, 6, 3, 1, 2, ZS_FIN },|.off_late = { 0, 5, ZS_FIN }," \
		"$(m2l4 | grep -oE '\.off_(early|late) = [^;]*,' | paste -sd'|')"
else SAUTE "E1-E6 SAM illisible ($SAM)"; fi
p2=$(timeout 60 git -C "$SAM" show a412cfa:drivers/media/platform/exynos/fimc-is2/sensor/module_framework/cis/fimc-is-cis-2l4-setA.h 2>/dev/null)
if [ -n "$p2" ]; then
	pl=$(printf '%s\n' "$p2" | sed -n '/pllinfo_A_4032x3024_30fps = {/,/};/p')
	egal "E7 mode 4032x3024 : débit par voie, horloge, trame, ligne (pllinfo_A_4032x3024_30fps)" \
		"2054000000 1080444000 12640 2848" \
		"$(printf '%s\n' "$pl" | sed -n 's/^[[:space:]]*\([0-9xA-Fa-f]*\),.*/\1/p' | sed -n '1,4p' | while read -r x; do printf '%d ' "$x"; done | sed 's/ $//')"
	egal "E8 notre mode : 2 x fréquence de liaison, horloge x 4, trame, ligne x 4" \
		"2054000000 4321776000 12640 11392" \
		"$(( 2 * $(grep -o 's5k2l4_link_freq\[\] = { [0-9]* }' "$C" | grep -o '[0-9]\{6,\}') )) $(( $(m2l4 | grep -o '\.pixel_rate = [0-9]*ULL \* 4' | grep -o '[0-9]\{6,\}') * 4 )) $(( $(m2l4 | grep -o '\.fll = 0x[0-9a-f]*' | cut -d' ' -f3) )) $(( $(m2l4 | grep -o '\.llp = 0x[0-9a-f]* \* 4' | cut -d' ' -f3) * 4 ))"
	printf '%s\n' "$p2" > "$T/2l4A.h"
	if python3 -I "$G" s5k2l4 "$T/2l4A.h" "$T/2l4.bin" > "$T/gen2.txt" 2>&1; then
		python3 -I - "$T/2l4.bin" > "$T/relu2.txt" 2>&1 <<'EOF'
import struct, sys
d = open(sys.argv[1], "rb").read()
assert d[:8] == b"ZTS5K\0\0\1"
m, r, n, z = struct.unpack_from("<HHHH", d, 8)
assert (m, r, n, z) == (0x20c4, 0xa002, 3, 0), "en-tête"
at = 16; t = []
for k in range(n):
    c, = struct.unpack_from("<I", d, at); at += 4
    e = [struct.unpack_from("<HHB", d, at + 5 * i) for i in range(c)]; at += 5 * c
    t.append(e)
assert at == len(d), "fin"
assert (0xffff, 3000, 0) in t[0], "3 ms entre TnP et Global"
assert t[1][4] == (0x0340, 0x3160, 2), "trame du mode"
assert t[2] == [(0x0104, 0x0101, 2), (0x6028, 0x2000, 2), (0x602A, 0xFF22, 2), (0x6F12, 0x0001, 2),
                (0x3012, 0x0201, 2), (0x0A7A, 0x0000, 2), (0x0A7C, 0x00D0, 2), (0x0104, 0x0001, 2)], "LN2"
print(len(t[0]), len(t[1]), len(t[2]), "RELU-OK")
EOF
		egal "E9 tables du 2L4 : en-tête 0x20c4/0xa002, 3 ms entre TnP et Global, trame du mode, LN2 de SAM" "RELU-OK" "$(tail -1 "$T/relu2.txt" | awk '{print $NF}')"
		sed 's/0x6000,\t0x0085/0x6000,\t0x0086/' "$T/2l4A.h" > "$T/faux2.h"
		vrai "E10 en-tête du 2L4 altéré : refusé" bash -c "! python3 -I '$G' s5k2l4 '$T/faux2.h' '$T/faux2.bin' >/dev/null 2>&1 && [ ! -e '$T/faux2.bin' ]"
	else KO "E9 générateur du 2L4"; cat "$T/gen2.txt"; fi
else SAUTE "E7-E10 SAM illisible ($SAM)"; fi
if [ -f "$DTS" ]; then
	egal "E11 révisions acceptées = rev_reg du DT relevé (fimc-is-2l4@10 : 0xa002, 0xa102)" "0xa002 0xa102" \
		"$(sed -n '/fimc-is-2l4@10 {/,/};/p' "$DTS" | awk '/rev_reg = </ { sub(/.*</, ""); sub(/>.*/, ""); print $3, $4 }')"
	vrai "E12 et dans le modèle" grep -qF '.revs_ok = { 0xa002, 0xa102 },' "$C"
else SAUTE "E11-E12 DT relevé absent"; fi

# D : objet noyau
if [ -f "$OUT_CAM06/include/generated/autoconf.h" ] && grep -q '^CONFIG_VIDEO_DEV=[ym]' "$OUT_CAM06/.config" &&
   grep -q '^CONFIG_V4L2_FWNODE=[ym]' "$OUT_CAM06/.config"; then
	mkdir -p "$T/m"; cp "$C" "$T/m/"; echo 'obj-m += zcam-s5k-b1lte.o' > "$T/m/Kbuild"
	if make -s -C "$LINUX" O="$OUT_CAM06" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- M="$T/m" W=1 \
		zcam-s5k-b1lte.o > "$T/cc.txt" 2>&1 && [ -f "$T/m/zcam-s5k-b1lte.o" ] && ! grep -q 'warning:' "$T/cc.txt"; then
		OK "D objet compilé sur 7.3.7, W=1, sans avertissement"
	else KO "D compilation"; head -30 "$T/cc.txt"; fi
else SAUTE "D sortie préparée avec V4L2 absente ($OUT_CAM06)"; fi

echo "== $ok OK, $ko KO${saute:+, $saute sautés}"
[ "$ko" = 0 ]

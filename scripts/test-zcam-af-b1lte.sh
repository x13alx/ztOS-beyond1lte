#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-14
#
# test-zcam-af-b1lte : banc du moteur de mise au point AK7374 du principal
# (kernel/beyond1lte/camera/zcam-af-b1lte.c, zcam-af-seq.h). 0.6, shell 12,
# vague 2, lot 4. Sans téléphone.
#
# A source : dry=1 par défaut ; le bus seulement dans zaf_ecrire (« if (dry) »
#   avant toute écriture) et zaf_identite (pas de lecture en dry) ; les rails
#   seulement dans zaf_allumer et zaf_eteindre, derrière « if (!dry) » ;
#   l'identité lue avant le premier mouvement ; repos = sommeil (0x20) ;
#   position en deux écritures d'un octet.
# B valeurs : registres et modes = Samsung (ak737x.h) ; identité, position et
#   attente de départ = notre DT relevé ; pas d'atterrissage = B0.
# C simulation (calcul pur, cc natif) : octets des positions 0, 1, 120, 255,
#   511 et bornes ; atterrissage doux depuis 120, 511, 7, 0.
# D objet compilé sur 7.3.7 (W=1, sans avertissement), dossier temporaire.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
C=$SRC/kernel/beyond1lte/camera/zcam-af-b1lte.c
S=$SRC/kernel/beyond1lte/camera/zcam-af-seq.h
DTS=${DTS:-$SRC/../ztos-device-samsung-beyond1lte/releves/06-live.dts}
SAM=${SAM:-$HOME/src/samsung-ref/k9820}
LINUX=${LINUX:-$HOME/src/b1-build/linux-7.3.7}
OUT=${OUT:-$LINUX/out-b1}
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0; saute=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
SAUTE() { echo "--  $*"; saute=$((saute+1)); }
vrai() { local n=$1; shift; if "$@"; then OK "$n"; else KO "$n"; fi; }
egal() { if [ "$2" = "$3" ]; then OK "$1"; else KO "$1 : attendu [$2], obtenu [$3]"; fi; }
corps() { sed -n "/^static [a-z0-9_ *]*$1(/,/^}/p" "$C"; }
qui() { awk -v m="$1" '/^static .*\(/ { f = $0; sub(/\(.*/, "", f); sub(/.*[ *]/, "", f) } $0 ~ m { print f }' "$C" | sort -u | paste -sd' '; }

# A
vrai "A1 dry=1 par défaut" grep -qx 'static bool dry = true;' "$C"
egal "A2 écritures sur le bus : seulement zaf_ecrire" "zaf_ecrire" "$(qui 'i2c_smbus_write|i2c_master_send|i2c_transfer')"
vrai "A3 zaf_ecrire : « if (dry) » et son return avant l'écriture" \
	test "$(corps zaf_ecrire | grep -n 'if (dry)\|i2c_smbus_write' | cut -d: -f1 | paste -sd' ' | awk '{print ($1 < $2)}')" = 1
egal "A4 lecture du bus : seulement l'identité, jamais en dry" "zaf_identite" "$(qui 'i2c_smbus_read')"
vrai "A4b zaf_identite : « if (dry || a->identifie) return 0; » avant la lecture" \
	test "$(corps zaf_identite | grep -n 'if (dry || a->identifie)\|i2c_smbus_read' | cut -d: -f1 | paste -sd' ' | awk '{print ($1 < $2)}')" = 1
egal "A5 rails : seulement zaf_allumer et zaf_eteindre" "zaf_allumer zaf_eteindre" "$(qui 'regulator_bulk_(enable|disable)')"
for f in zaf_allumer zaf_eteindre; do
	vrai "A6 $f : chaque marche ou arrêt des rails derrière « if (!dry) »" \
		test "$(corps "$f" | grep -B1 'regulator_bulk_' | grep -c 'if (!dry)')" = "$(corps "$f" | grep -c 'regulator_bulk_')"
done
vrai "A7 l'identité avant le premier mouvement, puis la position, puis le mode actif" \
	test "$(corps zaf_allumer | grep -n 'zaf_identite(a)\|zaf_aller(a, a->focus->val)\|ZAF_MODE_ACTIF' | cut -d: -f1 | paste -sd' ' | awk '{print ($1 < $2 && $2 < $3)}')" = 1
vrai "A8 identité fausse : -ENODEV, jamais bougé" grep -q 'if (id != ZAF_ID_AK7374)' "$C"
vrai "A9 au repos : atterrissage doux puis SOMMEIL (pas l'attente)" \
	bash -c 'b=$(sed -n "/^static int zaf_eteindre(/,/^}/p" "$1"); grep -q "zaf_atterrir" <<< "$b" && grep -q "ZAF_MODE_SOMMEIL" <<< "$b" && ! grep -q "ZAF_MODE_ATTENTE" <<< "$b"' _ "$C"
vrai "A10 position en deux écritures d'un octet (Samsung), pas d'un trait" \
	bash -c 'b=$(sed -n "/^static int zaf_aller(/,/^}/p" "$1"); grep -q "ZAF_REG_POS_H, h" <<< "$b" && grep -q "ZAF_REG_POS_L, b" <<< "$b"' _ "$C"

# B
egal "B1 registres et modes : 0x00, 0x01, 0x02 ; actif 0x00, attente 0x40, sommeil 0x20 ; identité 0xf3 = 0x0e" \
	"0x00 0x01 0x02 0x00 0x40 0x20 0xf3 0x0e" \
	"$(for n in REG_POS_H REG_POS_L REG_MODE MODE_ACTIF MODE_ATTENTE MODE_SOMMEIL REG_ID ID_AK7374; do awk -v n="ZAF_$n" '$1 == "#define" && $2 == n { print $3 }' "$S"; done | paste -sd' ')"
if h=$(timeout 60 git -C "$SAM" show a412cfa:drivers/media/platform/exynos/fimc-is2/sensor/module_framework/actuator/fimc-is-actuator-ak737x.h 2>/dev/null); then
	egal "B2 Samsung (ak737x.h) : CONT1 0x02, sommeil 0x20, attente 0x40, actif 0x00, AK7374 0x0E, positions 0x00/0x01" \
		"0x02 0x20 0x40 0x00 0x0E 0x00 0x01" \
		"$(for n in AK737X_REG_CONT1 AK737X_MODE_SLEEP AK737X_MODE_STANDBY AK737X_MODE_ACTIVE AK737X_PRODUCT_ID_AK7374 AK737X_REG_POS_HIGH AK737X_REG_POS_LOW; do printf '%s\n' "$h" | awk -v n="$n" '$1 == "#define" && $2 == n { print $3 }'; done | paste -sd' ')"
else SAUTE "B2 SAM illisible"; fi
if [ -f "$DTS" ]; then
	egal "B3 DT relevé (actuateur du principal, id 0) : identité, position et attente de départ, sommeil" \
		"0xf3 0x0e|0x78|0x7d0|vendor_use_sleep_mode" \
		"$(sed -n '/hsi2c@10890000 {/,/fimc-is-actuator@0F/p' "$DTS" | sed -n '/fimc-is-actuator@0C {/,/};/p' | awk '
			/vendor_product_id/ { sub(/.*</, ""); sub(/>.*/, ""); p = $0 }
			/vendor_first_pos/ { sub(/.*</, ""); sub(/>.*/, ""); f = $0 }
			/vendor_first_delay/ { sub(/.*</, ""); sub(/>.*/, ""); d = $0 }
			/vendor_use_sleep_mode/ { s = "vendor_use_sleep_mode" }
			END { print p "|" f "|" d "|" s }')"
	egal "B4 nos constantes : départ 120 (0x78), 2 000 µs (0x7d0)" "120 2000" \
		"$(awk '$1 == "#define" && ($2 == "ZAF_POS_DEPART" || $2 == "ZAF_DEPART_US") { print $3 }' "$S" | paste -sd' ')"
else SAUTE "B3-B4 DT relevé absent"; fi

# C
cat > "$T/sim.c" <<'EOF'
#include <stdio.h>
#include "zcam-af-seq.h"
int main(void)
{
	int p[] = { 0, 1, 120, 255, 511, -5, 600 };
	unsigned char h, b;
	for (unsigned i = 0; i < sizeof(p) / sizeof(p[0]); i++) {
		zaf_position(p[i], &h, &b);
		printf("POS %d %02x %02x\n", p[i], h, b);
	}
	int d[] = { 120, 511, 7, 0 };
	for (unsigned i = 0; i < 4; i++) {
		printf("ATT %d :", d[i]);
		for (int q = zaf_atterrir(d[i]); q >= 0; q = zaf_atterrir(q))
			printf(" %d", q);
		printf("\n");
	}
	return 0;
}
EOF
if gcc -std=gnu11 -Wall -Wextra -Werror -I"$(dirname "$S")" -o "$T/sim" "$T/sim.c" 2> "$T/gcc.txt"; then
	"$T/sim" > "$T/out"
	egal "C1 octets des positions (Samsung : haut = pos >> 1, bas = (pos & 1) << 7) ; bornes 0 et 511" \
		"POS 0 00 00|POS 1 00 80|POS 120 3c 00|POS 255 7f 80|POS 511 ff 80|POS -5 00 00|POS 600 ff 80" \
		"$(grep '^POS' "$T/out" | paste -sd'|')"
	egal "C2 atterrissage : depuis 120 par pas de 16 jusqu'à 0" "ATT 120 : 112 96 80 64 48 32 16 0" "$(grep '^ATT 120' "$T/out")"
	egal "C3 atterrissage depuis 511 : 496 d'abord, puis par 16 jusqu'à 0 (32 positions)" "32 496" \
		"$(grep '^ATT 511' "$T/out" | awk '{print NF - 3, $4}')"
	egal "C4 atterrissage depuis 7 : 0 ; depuis 0 : rien" "ATT 7 : 0|ATT 0 :" "$(grep -E '^ATT (7|0) ' "$T/out" | paste -sd'|')"
else KO "C simulation non compilée"; head "$T/gcc.txt"; fi

# D
if [ -f "$OUT/include/generated/autoconf.h" ] && grep -q '^CONFIG_VIDEO_DEV=[ym]' "$OUT/.config"; then
	mkdir -p "$T/m"; cp "$C" "$S" "$T/m/"; echo 'obj-m += zcam-af-b1lte.o' > "$T/m/Kbuild"
	if make -s -C "$LINUX" O="$OUT" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- M="$T/m" W=1 zcam-af-b1lte.o > "$T/cc.txt" 2>&1 &&
		[ -f "$T/m/zcam-af-b1lte.o" ] && ! grep -q 'warning:' "$T/cc.txt"; then
		OK "D objet compilé sur 7.3.7, W=1, sans avertissement"
	else KO "D compilation"; head -20 "$T/cc.txt"; fi
else SAUTE "D sortie du noyau absente ($OUT)"; fi

echo "== $ok OK, $ko KO${saute:+, $saute sautés}"
[ "$ko" = 0 ]

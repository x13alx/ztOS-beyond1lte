#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-12, ztOS 0.6
#
# test-sim-phy-usb : la preuve demandée par x13alx (décision du 2026-12-12, PHY DP
# voie A) : tant que le DP n'est pas allumé, le chemin USB (gadget, console)
# est identique à aujourd'hui.
#
# phy-exynos5-usbdrd.c du 7.3.7 VIERGE et le même avec notre correctif
# kernel/beyond1lte/noyau-06/0002 sont compilés TELS QUELS sur l'hôte
# (scripts/sim-phy : kstub-phy.h, fakephy.c, banc-phy.c), contre un faux
# matériel qui journalise chaque accès : registres (phy, pcs, pma), PMU,
# horloges, alimentations, GPIO. Puis menés comme dwc3 mène sa PHY USB 2 :
# sonde, init, power_on, power_off, exit, deux fois ; avec notre DT de la
# 0.5.1/0.5.2 (une région) et celui de la 0.6 (phy, pcs, pma, samsung,phy-port).
#
#   1. DT 0.5.1 : journaux identiques à l'octet.
#   2. DT 0.6 : identiques à l'octet à partir des opérations USB ; à la sonde,
#      seulement la prise du GPIO (GPIOD_ASIS, sans lecture), la création de
#      l'instance DP et l'index 2 accepté.
#   3. aucun accès PMA, PMU de la partie combinée (0x704) ni lecture du GPIO
#      dans le chemin USB.
#   4. la DP (D3) : PMU 0x704 posé puis retiré, dans le bloc USB seulement
#      SECPMACTL, débit, voies et niveaux attendus.
# --compiler : le fichier corrigé compilé pour arm64 contre out-b1 (module
# externe, W=1, l'arbre n'est pas touché).
# Environ 2 s (10 s avec --compiler). Rien sur le téléphone.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SIM=$ROOT/scripts/sim-phy
P2=$ROOT/kernel/beyond1lte/noyau-06/0002-phy-exynos5-usbdrd-exynos9820-dp.patch
SRC=${SRC:-$HOME/src/linux-7.3.7}
KB=${KB:-$HOME/src/b1-build/linux-7.3.7}
F=drivers/phy/samsung/phy-exynos5-usbdrd.c
ok=0 ko=0
vrai() { local nom=$1; shift; if "$@" >/dev/null 2>&1; then ok=$((ok+1)); echo "OK  $nom"; else ko=$((ko+1)); echo "KO  $nom"; fi; }
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT

[ -f "$SRC/$F" ] || { echo "KO  $SRC/$F absent"; exit 1; }
mkdir -p "$T/a/$(dirname "$F")" "$T/b/$(dirname "$F")"
cp "$SRC/$F" "$T/a/$F"; cp "$SRC/$F" "$T/b/$F"
vrai "le correctif 0002 s'applique au fichier vierge (--fuzz=0)" patch -s -p1 -d "$T/b" --fuzz=0 -i "$P2"
vrai "le correctif ne retire aucune ligne" bash -c '! grep -q "^-[^-]" "$1"' _ "$P2"
I=$T/inc
for h in bitfield clk delay io kernel module of iopoll phy/phy platform_device mutex mfd/syscon \
	regmap regulator/consumer usb/typec usb/typec_mux gpio/consumer; do
	mkdir -p "$I/linux/$(dirname "$h")"; echo '#include "kstub-phy.h"' > "$I/linux/$h.h"
done
mkdir -p "$I/linux/soc/samsung"; cp "$SRC/include/linux/soc/samsung/exynos-regs-pmu.h" "$I/linux/soc/samsung/"
for v in a b; do
	gcc -std=gnu11 -O1 -w -I"$I" -I"$SIM" -DFICHIER="\"$T/$v/$F\"" -o "$T/banc-$v" "$SIM/banc-phy.c" "$SIM/fakephy.c" > "$T/cc-$v" 2>&1
done
vrai "vierge et corrigé compilés tels quels sur l'hôte" test -x "$T/banc-a" -a -x "$T/banc-b"
[ -x "$T/banc-a" ] && [ -x "$T/banc-b" ] || { cat "$T/cc-a" "$T/cc-b" | head; echo "test-sim-phy-usb : $ok OK, $ko KO"; exit 1; }

for v in a b; do for dt in 051 06; do "$T/banc-$v" $dt usb "$T/$v-$dt.log"; echo $? > "$T/$v-$dt.code"; done; done
vrai "les quatre passages USB vont au bout (sonde 0, deux branchements)" bash -c 'for x in a-051 a-06 b-051 b-06; do [ "$(cat "$1/$x.code")" = 0 ] && grep -qx "PROBE 0" "$1/$x.log" && [ "$(grep -c "^== usb exit" "$1/$x.log")" = 2 ] || exit 1; done' _ "$T"
vrai "les journaux USB ont bien des écritures (plus de 30)" bash -c '[ "$(grep -c "^W phy" "$1")" -gt 30 ]' _ "$T/a-051.log"
vrai "1. DT 0.5.1 : vierge et corrigé identiques à l'octet ($(wc -l < "$T/a-051.log") lignes)" cmp -s "$T/a-051.log" "$T/b-051.log"
apres() { sed -n '/^XLATE 0 ok$/,$p' "$1"; }
export -f apres
vrai "2. DT 0.6 : identiques à l'octet à partir des opérations USB" bash -c 'diff <(apres "$1") <(apres "$2")' _ "$T/a-06.log" "$T/b-06.log"
diff "$T/a-06.log" "$T/b-06.log" | grep '^[<>]' > "$T/d06"
vrai "2. DT 0.6, sonde : seulement GPIO pris (ASIS, sans lecture), instance DP créée, index 2 accepté" bash -c '[ "$(tr "\n" "|" < "$1")" = "> GPIO get samsung,phy-port flags 16|> PHY create|< WARN_ON|< XLATE 2 refuse|> XLATE 2 ok|" ]' _ "$T/d06"
vrai "3. chemin USB (corrigé, DT 0.6) : aucun accès PMA, PMU 0x704, PCS ni lecture GPIO" bash -c '! grep -qE "^(W|R) (pma|pcs)|^PMU 0704|^GPIO read" "$1"' _ "$T/b-06.log"
vrai "3. index 2 refusé avec le DT 0.5.1 (comme aujourd'hui)" bash -c '! "$1" 051 dp "$2/x.log" && grep -qx "XLATE 2 refuse" "$2/x.log"' _ "$T/banc-b" "$T"

"$T/banc-b" 06 dp "$T/dp.log"; c=$?
D=$T/dp.log
vrai "4. DP : la séquence D3 va au bout" bash -c '[ $1 = 0 ] && [ "$(grep -c "^ret 0$" "$2")" = 7 ]' _ $c "$D"
vrai "4. DP : PMU 0x704 posé à init, retiré à exit ; aucune autre écriture PMU" bash -c '[ "$(grep "^PMU" "$1" | tr "\n" "|")" = "PMU 0704 1 1|PMU 0704 1 0|" ] && sed -n "/^== dp init/,/^== dp configure/p" "$1" | grep -q "^PMU 0704 1 1" && sed -n "/^== dp exit/,\$p" "$1" | grep -q "^PMU 0704 1 0"' _ "$D"
vrai "4. DP : dans le bloc USB, seulement SECPMACTL (0x48), jamais LINKCTRL ni CLKRST" bash -c '[ "$(grep "^W phy" "$1" | cut -d" " -f2 | sort -u)" = "phy+0048" ]' _ "$D"
vrai "4. DP : le sens lu une fois (à init), horloges équilibrées" bash -c '[ "$(grep -c "^GPIO read" "$1")" = 1 ] && [ "$(grep -c "^CLK on" "$1")" = "$(grep -c "^CLK off" "$1")" ]' _ "$D"
# sens 0 (GPIO à 0) : DP voie 0 sur la voie PHY 3, voie 1 sur 2 ; HBR2 = 2
vrai "4. DP : HBR2 sur 2 voies : multiplexeur et voies 2/3 (A0288 = cc), débit 2 (A028C bits 6:5)" bash -c 'sed -n "/^== dp configure HBR2/,/^== dp power_on/p" "$1" | grep -qx "W pma+0288 000000cc" && sed -n "/^== dp configure HBR2/,/^== dp power_on/p" "$1" | grep -qx "W pma+028c 00000040"' _ "$D"
vrai "4. DP : niveaux 1/1 (2b 15 42 e7 60, table de B0 [1][1]) sur les voies PHY 3 et 2" bash -c 'b=$(sed -n "/^== dp configure 1\/1/,/^== dp configure HBR\$/p" "$1"); for ln in 2010 1810; do o=$((16#$ln)); for v in 2b 15 42 e7 60; do printf -v r "W pma+%04x 000000%s" $o $v; grep -qx "$r" <<<"$b" || exit 1; o=$((o+4)); done; done' _ "$D"
vrai "4. DP : repli HBR : débit 1, horloge du sérialiseur inversée sur les voies 2 et 3 seulement" bash -c 'b=$(sed -n "/^== dp configure HBR\$/,/^== dp power_off/p" "$1"); grep -qx "W pma+028c 00000020" <<<"$b" && grep -qx "W pma+1854 00000002" <<<"$b" && grep -qx "W pma+2054 00000002" <<<"$b" && grep -qx "W pma+0854 00000000" <<<"$b" && grep -qx "W pma+1054 00000000" <<<"$b"' _ "$D"
vrai "4. DP : power_off : réinitialisation DP posée, voies DP coupées (A0288 bits 3:0 à 0)" bash -c 'b=$(sed -n "/^== dp power_off/,/^== dp exit/p" "$1"); grep -qx "W pma+038c 0000000a" <<<"$b" && grep -qx "W pma+0288 000000c0" <<<"$b"' _ "$D"
echo "    écritures : USB $(grep -c '^W ' "$T/a-051.log") (identiques), DP $(grep -c '^W ' "$D") (PMA $(grep -c '^W pma' "$D"), bloc USB $(grep -c '^W phy' "$D"))"

if [ "${1:-}" = --compiler ]; then
	if [ -f "$KB/out-b1/Module.symvers" ]; then
		mkdir -p "$T/m"; cp "$T/b/$F" "$T/m/"; echo 'obj-m += phy-exynos5-usbdrd.o' > "$T/m/Kbuild"
		vrai "--compiler : le fichier corrigé compilé pour arm64 (W=1, aucun avertissement)" bash -c 'cd "$1" && out=$(ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- make -s O=out-b1 M="$2" W=1 -j"$(nproc)" modules 2>&1); echo "$out"; ! grep -q "warning:\|error:" <<<"$out" && [ -f "$2/phy-exynos5-usbdrd.ko" ]' _ "$KB" "$T/m"
	else
		echo "--  $KB/out-b1 absent : compilation arm64 sautée"
	fi
fi

echo "test-sim-phy-usb : $ok OK, $ko KO"
echo "== $ok OK, $ko KO"
[ $ko = 0 ]

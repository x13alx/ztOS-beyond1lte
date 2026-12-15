#!/bin/bash
# sim-socle-cis.sh : simulation du fournisseur des horloges des capteurs
# CIS_CLKn (kernel/beyond1lte/clk/zt_cis_exynos9820.c, inclus sans
# modification), contre un modèle de CMU_CMU ; l'essai que le contrat de la
# ligne caméra demande au socle (docs/versions/06-camera.md 3.1.1, point 7).
# Dans WSL, moins d'une seconde. Écrit pour ztOS beyond1lte par x13alx, avec
# Claude (Anthropic), 2026-12-14.
#
#   bash scripts/sim-socle-cis.sh [-v]
set -u
R=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
T=$(mktemp -d) || exit 1
trap 'rm -rf -- "${T:?}"' EXIT
OK=0 KO=0
ok() { OK=$((OK + 1)); echo "OK  $*"; }
ko() { KO=$((KO + 1)); echo "KO  $*"; }

mkdir -p "$T/inc/linux"
for h in clk-provider io module of platform_device spinlock; do : > "$T/inc/linux/$h.h"; done
gcc -std=gnu11 -Wall -O1 -I "$T/inc" -DCIS_C="\"$R/kernel/beyond1lte/clk/zt_cis_exynos9820.c\"" \
	-o "$T/sim" "$R/scripts/sim-socle/sim-cis.c" 2> "$T/cc"
[ -x "$T/sim" ] && ok "vrai pilote compilé contre le modèle ($(grep -c 'warning:' "$T/cc") avertissement(s))" || { ko "compilation"; head -n 30 "$T/cc"; exit 1; }
"$T/sim" 0x1 > "$T/o" 2>&1 || { ko "la simulation s'arrête"; cat "$T/o"; exit 1; }
[ "${1:-}" = -v ] && sed 's/^/    /' "$T/o"

grep -q '^SONDE  0, fournisseur 4 sorties, 3 horloges, écritures 0$' "$T/o" && ok "sonde : trois sorties (CIS_CLK0, 1, 3), AUCUNE écriture" || ko "sonde : $(grep -m1 '^SONDE' "$T/o")"
grep -q '^OPS    set_rate 0 round_rate 0 determine_rate 0 set_parent 0 prepare 0$' "$T/o" &&
	ok "ni set_rate, ni round_rate, ni determine_rate, ni set_parent : le débit ne peut pas changer" || ko "opérations : $(grep '^OPS' "$T/o")"
[ "$(grep -c '^FLAGS  [0-9] : 0x8$' "$T/o")" = 3 ] && ok "CLK_IGNORE_UNUSED sur les trois sorties (pas de coupure au démarrage)" || ko "drapeaux"
grep -q '^INDEX2 erreur' "$T/o" && ok "index 2 (CIS_CLK2) : pas fourni" || ko "index 2"
grep -q '^DEBIT  CIS_CLK0 26000000 CIS_CLK1 26000000 CIS_CLK3 26000000$' "$T/o" && ok "débits lus : 26 MHz (OSCCLK, diviseur 1), ce que les pilotes de la caméra exigent" || ko "débits : $(grep -m1 '^DEBIT' "$T/o")"
e=$(awk '/^== enable puis disable de CIS_CLK1/{f=1} /^== CIS_CLK3/{f=0} f && /^ECRIT/' "$T/o" | tr '\n' '|')
[ "$e" = "ECRIT  0x1a24300c : 0x00000001 -> 0x00000006|ECRIT  0x1a24300c : 0x00000006 -> 0x00000001|" ] &&
	ok "point 7 du contrat : enable puis disable de CIS_CLK1 = 0x1 -> 0x6 -> 0x1 sur 0x1a24300c, aucune autre écriture" || ko "point 7 : $e"
grep -q '^DEBIT  CIS_CLK3 25000000, écritures 0$' "$T/o" && ok "sélecteur à 1 (400 MHz) et diviseur 15 : 25 MHz lus, rien écrit (le pilote du capteur refusera)" || ko "autre débit"
awk '/^== disable sans enable/{f=1} /^== reg faux/{f=0} f' "$T/o" | grep -q '^BILAN  écritures 0$' && ok "disable sans enable : rien écrit" || ko "disable sans enable"
grep -q '^SONDE  -22$' "$T/o" && ok "sonde sur une autre adresse que 0x1a240000 : refusée" || ko "reg faux"
grep -q '^PORTES 0x00000100 0x00000100 0x00000100, fautes 0$' "$T/o" && ok "portes 0x1a242028, 0x1a24202c, 0x1a242034 jamais touchées" || ko "portes"
"$T/sim" 0x5 > "$T/o2" 2>&1
grep -q 'ECRIT  0x1a24300c : 0x00000005 -> 0x00000006' "$T/o2" && grep -q 'ECRIT  0x1a24300c : 0x00000006 -> 0x00000005' "$T/o2" &&
	ok "Q-channel trouvé à 0x5 : bit 0 effacé, bits 1 et 2 mis, puis la valeur d'avant rendue" || ko "autre valeur de départ"

# l'arbre : le nœud du socle et les macros du contrat, comme la caméra les emploie
K=${ZT_K:-$HOME/src/linux-7.3.7}
O=${ZT_O:-$HOME/src/b1-build/linux-7.3.7/out-b1}
if [ -x "$O/scripts/dtc/dtc" ]; then
	D=$T/dt; mkdir -p "$D/inc/dt-bindings/clock"
	cp "$R"/kernel/beyond1lte/*.dts "$R"/kernel/beyond1lte/*.dtsi "$D/"
	cp "$R/kernel/beyond1lte/clk/samsung,exynos9820-ztos.h" "$D/inc/dt-bindings/clock/"
	# comme build-boot : les macros (en chiffres) et l'arbre de la caméra AVANT le socle
	printf '#define SOCLE_CIS_CLK1 &zt_cmu_cmu 1\n#define SOCLE_CIS_CLK3 &zt_cmu_cmu 3\n#define SOCLE_CIS_CLK0 &zt_cmu_cmu 0\n/ { essai-cis { clocks = <SOCLE_CIS_CLK1>, <SOCLE_CIS_CLK3>, <SOCLE_CIS_CLK0>; }; };\n#include "exynos9820-beyond1lte-socle.dtsi"\n' >> "$D/exynos9820-beyond1lte.dts"
	( cd "$D" && cpp -nostdinc -undef -D__DTS__ -x assembler-with-cpp -I inc -I "$K/include" -I "$K/scripts/dtc/include-prefixes" \
		exynos9820-beyond1lte.dts > b.pre.dts && "$O/scripts/dtc/dtc" -q -I dts -O dtb -o b.dtb b.pre.dts ) > "$T/d" 2>&1
	n=/soc@0/clock-controller@1a240000
	ph=$(fdtget -t x "$D/b.dtb" $n phandle 2>/dev/null)
	[ -n "$ph" ] && [ "$(fdtget -t s "$D/b.dtb" $n compatible)" = ztos,exynos9820-cis-clk ] &&
		[ "$(fdtget -t x "$D/b.dtb" $n reg)" = "1a240000 4000" ] && [ "$(fdtget -t u "$D/b.dtb" $n '#clock-cells')" = 1 ] &&
		[ "$(fdtget -t x "$D/b.dtb" /essai-cis clocks)" = "$ph 1 $ph 3 $ph 0" ] &&
		ok "arbre : nœud CMU_CMU du socle ; SOCLE_CIS_CLK1, 3, 0 = <&zt_cmu_cmu 1>, <… 3>, <… 0>" || ko "arbre : $(head -n 3 "$T/d")"
else
	echo "    (arbre non essayé : $O absent)"
fi

echo "sim-socle-cis : $OK OK, $KO KO"
[ "$KO" = 0 ]

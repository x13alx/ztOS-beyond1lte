#!/bin/bash
# sim-socle-w1w3.sh : simulation des écritures W1 et W3 du socle
# (docs/versions/06-socle.md, section 13), avec le vrai code de Linux 7.3.7
# (exynos-mailbox.c, clk-gate.c, inclus sans modification) contre un modèle
# des registres. Dans WSL, quelques secondes. Écrit pour ztOS beyond1lte par
# x13alx, avec Claude (Anthropic), 2026-12-12.
#
#   bash scripts/sim-socle-w1w3.sh [RELEVE_S0]
#
# Sans argument : quatre scénarios pour la porte 0x1580205c : la valeur
# relevée sur le téléphone le 2026-12-14 (docs/materiel/
# releves-06-preparatifs.md section 3 : porte 0x00200000, INTMR1 0), puis
# trois cas d'école (manuel allumé, automatique, manuel éteint).
# Avec RELEVE_S0 (releve-socle-s0-*.txt de la séance, partie socle-s0) : ce
# relevé, en plus. Variable : ZT_K (sources de Linux 7.3.7).
set -u
R=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
K=${ZT_K:-$HOME/src/linux-7.3.7}
D=$R/kernel/beyond1lte/clk/clk-exynos9820-ztos.c
T=$(mktemp -d) || exit 1
trap 'rm -rf -- "${T:?}"' EXIT
OK=0 KO=0
ok() { OK=$((OK + 1)); echo "OK  $*"; }
ko() { KO=$((KO + 1)); echo "KO  $*"; }

# la porte telle que notre pilote la déclare (GATE(…) sur deux lignes)
g=$(sed -n '/^[[:space:]]*GATE(ZCLK_APM_MAILBOX_AP_PCLK/,/)/p' "$D" | tr -d '\n\t ' | sed 's/^GATE(//; s/).*//')
off=$(sed -n 's/^#define APM_CLK_CON_GAT_MAILBOX_AP\s*\(0x[0-9a-f]*\).*/\1/p' "$D")
bit=$(cut -d, -f5 <<<"$g")
fl=$(cut -d, -f6 <<<"$g")
gf=$(cut -d, -f7 <<<"$g")
[ "$off" = 0x205c ] && [ "$bit" = 21 ] && [ "$fl" = CLK_IGNORE_UNUSED ] && [ "$gf" = 0 ] &&
	ok "porte du pilote : 0x205c, bit 21, CLK_IGNORE_UNUSED, gate_flags 0" || ko "porte du pilote : off=$off bit=$bit flags=$fl gflags=$gf"

# en-têtes : chaque <linux/…> renvoie à kstub.h ; exynos-message.h vient de 7.3.7
mkdir -p "$T/inc/linux/mailbox"
for h in bitops bits clk io mailbox_controller module of platform_device slab clk-provider device err string; do
	echo '#include "kstub.h"' > "$T/inc/linux/$h.h"
done
cp "$K/include/linux/mailbox/exynos-message.h" "$T/inc/linux/mailbox/"
gcc -std=gnu11 -Wall -O1 -I "$R/scripts/sim-socle" -I "$T/inc" \
	-DMBOX_C="\"$K/drivers/mailbox/exynos-mailbox.c\"" -DGATE_C="\"$K/drivers/clk/clk-gate.c\"" \
	-DGATE_OFF="$off" -DGATE_BIT="$bit" -DGATE_FLAGS="$fl" -DGATE_GFLAGS="$gf" \
	-o "$T/sim" "$R/scripts/sim-socle/sim-w1w3.c" 2> "$T/cc"
[ -x "$T/sim" ] && ok "vrai code de 7.3.7 compilé contre le modèle ($(grep -c 'warning:' "$T/cc") avertissement(s))" || { ko "compilation"; head -n 30 "$T/cc"; exit 1; }

hx() { printf '0x%08x' "$1"; }
# scenario NOM PORTE INTMR1
scenario() {
	printf 'mailbox 0x10=0x00000000 0x14=0x00000000 0x18=0x00000000 0x24=%s 0x28=0x00000000 0x2c=0x00000000\ncmu_apm\n  0x205c=%s\n# fin\n' "$3" "$2" > "$T/$1.txt"
	verifie "$1" "$T/$1.txt"
}
verifie() {
	local n=$1 f=$2 p0
	echo "--- $n"
	"$T/sim" "$f" > "$T/o" 2>&1 || { ko "$n : la simulation s'arrête"; cat "$T/o"; return; }
	sed 's/^/    /' "$T/o"
	p0=$(sed -n 's/^LIT    0x1580205c = \(0x[0-9a-f]*\).*\[2 sonde.*/\1/p' "$T/o" | head -n1)
	[ -n "$p0" ] || { ko "$n : la porte n'est pas lue à la sonde"; return; }
	e1=$(awk '/^== 1/{f=1} /^== 2/{f=0} f && /^ECRIT/' "$T/o")
	e2=$(awk '/^== 2/{f=1} /^== 3/{f=0} f && /^ECRIT/ {print $2, $6}' "$T/o" | tr '\n' ' ')
	e3=$(awk '/^== 3/{f=1} /^== 4/{f=0} f && /^ECRIT/ {print $2, $6}' "$T/o" | tr '\n' ' ')
	e4=$(awk '/^== 4/{f=1} /^== fin/{f=0} f && /^ECRIT/ {print $2, $6}' "$T/o" | tr '\n' ' ')
	[ -z "$e1" ] && ok "$n : sonde de CMU_APM, aucune écriture" || ko "$n : sonde de CMU_APM écrit : $e1"
	[ "$e2" = "0x1580205c $(hx $((p0 | 1 << 21))) 0x15900024 0x0000ffff " ] &&
		ok "$n : sonde de la boîte aux lettres : W3 (porte, bit 21 mis) puis W1 (INTMR1 = 0xffff), rien d'autre" || ko "$n : sonde : $e2"
	[ "$e3" = "0x15900008 0x00040000 " ] && ok "$n : sonnette canal 2 : INTGR0 = 0x00040000 (bit 2 << 16)" || ko "$n : sonnette : $e3"
	[ "$e4" = "0x1580205c $(hx $((p0 & ~(1 << 21) & 0xffffffff))) " ] &&
		ok "$n : déliaison : porte rendue, bit 21 effacé ($(hx $((p0 & ~(1 << 21) & 0xffffffff))))" || ko "$n : déliaison : $e4"
	a=$(grep '^ECRIT' "$T/o" | awk '{print $2}' | sort -u | tr '\n' ' ')
	[ "$a" = "0x15900008 0x15900024 0x1580205c " ] || [ "$a" = "0x1580205c 0x15900008 0x15900024 " ] &&
		ok "$n : trois adresses écrites en tout, aucune autre" || ko "$n : adresses écrites : $a"
	# lecture des bits (clk-exynos-arm64.c l.24-25 : GATE_MANUAL bit 20, GATE_ENABLE_HWACG bit 28)
	m=$(( (p0 >> 20) & 1 )) v=$(( (p0 >> 21) & 1 )) h=$(( (p0 >> 28) & 1 ))
	if [ $m = 1 ] && [ $v = 1 ]; then echo "    => manuel, allumé : W3 réécrit la même valeur ; la DÉLIAISON COUPE l'horloge de la boîte aux lettres"
	elif [ $m = 1 ]; then echo "    => manuel, éteint : W3 l'allume (changement réel) ; la déliaison la recoupe"
	else echo "    => bit 20 (MANUAL) à 0 : la porte suit le bit 28 (coupure automatique, ici $h), pas le bit 21 (Samsung a412cfaf8, cal-if/ra.c l.440-453) : le bit 21 écrit est sans effet, à l'allumage comme à la déliaison"
	fi
	if [ "$(hx $((p0 | 1 << 21)))" = "$(hx "$p0")" ]; then echo "    => W3 réécrit la valeur déjà là ($(hx "$p0")) : aucun bit ne change à la sonde"
	fi
}

scenario releve-2026-12-14 0x00200000 0x00000000
scenario manuel-allume 0x00300000 0x00000000
scenario automatique 0x10000000 0x0000ffff
scenario manuel-eteint 0x00100000 0x00000000
[ $# -ge 1 ] && verifie "releve-S0" "$1"

echo "sim-socle-w1w3 : $OK OK, $KO KO"
[ "$KO" = 0 ]

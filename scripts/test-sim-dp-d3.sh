#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-12, ztOS 0.6
#
# test-sim-dp-d3 : simulation de la marche D3 (mire du lien DP, sans DECON2)
# avec des registres factices (règle 11). Notre kernel/beyond1lte/dp/zdp-b1lte.c
# est compilé TEL QUEL sur l'hôte (scripts/sim-dp : kstub.h, fakehw.c,
# banc-zdp.c), contre un faux bloc de registres et un faux récepteur DP, et
# chaque accès est journalisé. Puis le pilote de B0, en service sur le S10e
# (exynos9820-dp.c, arbre de référence hors dépôt, REF_B0), passe les mêmes
# appels sur le même faux matériel : les écritures doivent être les mêmes.
# Rien sur le téléphone ; environ 2 s.
#
# Usage : bash scripts/test-sim-dp-d3.sh
#   SRC    sources du 7.3.7 (include/drm/display/drm_dp.h, constantes réelles)
#   REF_B0 arbre de B0 (sauté s'il manque)
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SIM=$ROOT/scripts/sim-dp
DPDIR=$ROOT/kernel/beyond1lte/dp
SRC=${SRC:-$HOME/src/linux-7.3.7}
REF_B0=${REF_B0:-$HOME/src/gpu06-ref/b0-e4852ec}
ok=0 ko=0
vrai() { local nom=$1; shift; if "$@" >/dev/null 2>&1; then ok=$((ok+1)); echo "OK  $nom"; else ko=$((ko+1)); echo "KO  $nom"; fi; }
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT

[ -f "$SRC/include/drm/display/drm_dp.h" ] || { echo "KO  $SRC/include/drm/display/drm_dp.h absent"; exit 1; }
# les en-têtes du noyau que les deux pilotes incluent, tous vers kstub.h
I=$T/inc
for h in linux/bitfield linux/clk linux/debugfs linux/delay linux/gpio/consumer linux/i2c \
	linux/io linux/iopoll linux/math64 linux/module linux/mutex linux/of linux/phy/phy \
	linux/pinctrl/consumer linux/platform_device linux/seq_file linux/workqueue linux/types \
	linux/bits linux/notifier drm/display/drm_dp_helper drm/drm_bridge drm/drm_connector \
	drm/drm_edid drm/drm_modes drm/drm_print; do
	mkdir -p "$I/$(dirname "$h")"; echo '#include "kstub.h"' > "$I/$h.h"
done
echo "#include \"$SRC/include/drm/display/drm_dp.h\"" > "$I/drm_dp_real.h"
# l'état de la prise du S10e, pour B0 (les mêmes bits que zdp-port-b1lte.h)
mkdir -p "$I/linux/usb"
cat > "$I/linux/usb/max77705-dp.h" <<'X'
#include "kstub.h"
#define MAX77705_DP_CONFIGURED	BIT(0)
#define MAX77705_DP_HPD		BIT(1)
#define MAX77705_DP_HPD_IRQ	BIT(2)
#define MAX77705_DP_FOUR_LANES	BIT(3)
int max77705_dp_register_notifier(struct notifier_block *nb);
void max77705_dp_unregister_notifier(struct notifier_block *nb);
X
CF="-std=gnu11 -O1 -w -I$I -I$SIM"

vrai "banc zdp : compilé tel quel sur l'hôte" gcc $CF -I"$DPDIR" -o "$T/zdp" "$SIM/banc-zdp.c" "$SIM/fakehw.c"
[ -x "$T/zdp" ] || { echo "test-sim-dp-d3 : $ok OK, $ko KO"; exit 1; }

for s in sonde1 sonde0; do
	"$T/zdp" $s "$T/$s.log"
	vrai "$s : sondage en dry=${s#sonde} : aucun accès" grep -qx "ACCES 0" "$T/$s.log"
done
"$T/zdp" refus1 "$T/refus1.log"; c=$?
vrai "dry=1 : allumage, lecture, flux, détection, EDID, HPD, lien : tout refusé, aucun accès" bash -c '[ $1 = 0 ] && grep -qx "ACCES 0" "$2"' _ $c "$T/refus1.log"
"$T/zdp" lire "$T/lire.log"; c=$?
vrai "dry=2 : horloge, trois lectures (0x0, 0x2c, 0x1c), horloge coupée ; allumage refusé" bash -c '[ $1 = 0 ] && [ "$(grep -E "^(R|W|CLK|GPIO|PHY|PINCTRL)" "$2" | tr "\n" ,)" = "CLK on,R 0000,R 002c,R 001c,CLK off," ]' _ $c "$T/lire.log"

for s in d3 d3-hbr; do "$T/zdp" $s "$T/$s.log"; echo $? > "$T/$s.code"; done
vrai "d3 : lien entraîné en HBR2 sur 2 voies, mire posée" bash -c '[ "$(cat "$1.code")" = 0 ] && grep -qx "RESULTAT 0 rate 540000 lanes 2" "$1.log"' _ "$T/d3"
vrai "d3-hbr : récepteur sans HBR2 : repli en HBR" grep -qx "RESULTAT 0 rate 270000 lanes 2" "$T/d3-hbr.log"
vrai "d3 : ajustements demandés par le récepteur suivis (tension 1, préaccentuation 1)" bash -c 'grep -q "^PHY drive 0/0 0/0" "$1" && grep -q "^PHY drive 1/0 1/0" "$1" && grep -q "^PHY drive 1/1 1/1" "$1"' _ "$T/d3.log"
# unités de transfert de 1080p60 (148 500 kHz, 24 bits) sur 2 voies HBR2, calculées ici
tu=$(( 148500 * 24 * 32 * 10000000000 / (2 * 540000 * 8) )); ion=$(( tu * 1000 / 976 ))
x() { printf '%08x' "$1"; }
vrai "d3 : unités de transfert (FEC coupé et FEC en service) et seuils" bash -c 'for w in "5080 $2" "5084 $3" "5088 00000009" "5090 $4" "5094 $5" "5098 00000009" "5044 $6" "5048 $7"; do grep -qx "W $w" "$1" || exit 1; done' _ "$T/d3.log" \
	"$(x $((tu / 10000000000)))" "$(x $(( (tu % 10000000000) / 10 )))" "$(x $((ion / 10000000000)))" "$(x $(( (ion % 10000000000) / 10 )))" "$(x 74250)" "$(x 540000)"
vrai "d3 : minutage 1080p60 (2200x1125, actif 1920x1080, avant 88/4, arrière 148/36)" bash -c 'for w in "5414 00000898" "5418 00000465" "5424 00000780" "5430 00000438" "541c 00000058" "5420 00000094" "5428 00000004" "542c 00000024"; do grep -qx "W $w" "$1" || exit 1; done' _ "$T/d3.log"
vrai "d3 : mire BIST, flux valide, vidéo en marche ; tout coupé à l'extinction" bash -c 'grep -qx "W 5450 00000008" "$1" && grep -qx "W 5404 00000001" "$1" && sed -n "/== extinction/,\$p" "$1" | grep -qx "W 5404 00000000" && sed -n "/== extinction/,\$p" "$1" | grep -q "^CLK off"' _ "$T/d3.log"
# chaque registre écrit est dans la liste de docs/versions/06-gpu-video.md 10.3 (D3)
LISTE="0004 0010 0014 0018 001c 0108 010c 1000 1004 1008 100c 1010 1014 1030 1034 1038 103c 3000 3004 3008 5000 5024 5028 502c 5044 5048 504c 5050 5080 5084 5088 508c 5090 5094 5098 509c 5104 5400 5404 5408 5414 5418 541c 5420 5424 5428 542c 5430 5450 6024 6028"
vrai "d3 : aucune écriture hors de la liste D3 (10.3)" bash -c 'for o in $(grep "^W " "$1" "$2" | cut -d" " -f2 | sort -u); do grep -qw "$o" <<<"$3" || { echo "hors liste $o"; exit 1; }; done' _ "$T/d3.log" "$T/d3-hbr.log" "$LISTE"
vrai "d3 : GPIO seulement à l'allumage et à l'extinction (sens lu, SBU, commutateur)" bash -c '[ "$(grep "^GPIO" "$1" | tr "\n" ,)" = "GPIO port get,GPIO sbu-sel out 1,GPIO aux-en out 1,GPIO aux-en set 0," ]' _ "$T/d3.log"

# --- B0, le modèle en service : mêmes appels, mêmes écritures
B0C=$REF_B0/drivers/gpu/drm/tiny/exynos9820-dp.c
if [ -f "$B0C" ]; then
	vrai "banc B0 : exynos9820-dp.c (e4852ec) compilé tel quel" gcc $CF -I"$(dirname "$B0C")" -o "$T/b0" "$SIM/banc-b0.c" "$SIM/fakehw.c"
	# la part matérielle à partir de l'allumage : écritures, PHY, GPIO ramenés au niveau
	# posé (B0 met aux-en en sortie à la sonde puis « set 1 », nous « out 1 » à
	# l'allumage) ; nos lectures et notre état pinctrl « actif » ne sont pas comparés
	norm() { sed -n '/^== allumage/,$p' "$1" | grep -E '^(W|PHY|GPIO|CLK|==|RESULTAT)' |
		sed -E 's/^GPIO (aux-en|sbu-sel) (out|set) /GPIO \1 = /'; }
	for s in d3 d3-hbr; do
		"$T/b0" $s "$T/b0-$s.log"
		vrai "$s : B0 entraîne et pose la mire sur le même faux matériel" grep -qx "RESULTAT 0 rate $([ $s = d3 ] && echo 540000 || echo 270000) lanes 2" "$T/b0-$s.log"
		norm "$T/$s.log" > "$T/n-$s"; norm "$T/b0-$s.log" > "$T/n-b0-$s"
		vrai "$s : nos écritures = celles de B0 (registres, PHY, GPIO, ordre compris ; $(grep -c . "$T/n-$s") lignes)" bash -c '[ "$(grep -c "^W " "$1")" -gt 100 ] && diff "$1" "$2" > "$3"' _ "$T/n-$s" "$T/n-b0-$s" "$T/diff-$s"
		[ -s "$T/diff-$s" ] && head -20 "$T/diff-$s"
	done

	vrai "B0 lit le registre 0 à la sonde ; nous jamais" bash -c 'sed -n "1,/^== allumage/p" "$1" | grep -q "^R 0000" && ! sed -n "1,/^== allumage/p" "$2" | grep -qE "^(R|W) "' _ "$T/b0-d3.log" "$T/d3.log"
	echo "    écritures du lien en D3 : $(grep -c '^W ' "$T/d3.log") (B0 : $(grep -c '^W ' "$T/b0-d3.log"))"
else
	echo "--  arbre de B0 absent ($REF_B0) : comparaison sautée"
fi

echo "test-sim-dp-d3 : $ok OK, $ko KO"
echo "== $ok OK, $ko KO"
[ $ko = 0 ]

#!/bin/bash
# test-son-endurance-b1lte.sh : mille appels en simulation sur le chemin
# d'appel du pilote du son (scripts/test-son-endurance.c), graine fixe.
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-14,
# branche 06-s14-son (0.6, suite 2, lot 2).
#   bash scripts/test-son-endurance-b1lte.sh      (dans WSL, quelques secondes)
set -u
ICI=$(cd "$(dirname "$0")" && pwd)
D=$ICI/../kernel/beyond1lte/son/snd-zrn-abox-b1lte.c
T=$(mktemp -d /tmp/son-endurance.XXXXXX)
trap 'rm -rf "${T:?}"' EXIT
OK=0 KO=0
pass() { OK=$((OK + 1)); echo "OK $*"; }
fail() { KO=$((KO + 1)); echo "KO $*"; }
fin() { echo "== $OK OK, $KO KO"; [ "$KO" = 0 ]; exit; }

s=$(grep -n "==== chemin d'appel : début" "$D" | cut -d: -f1)
e=$(grep -n "==== chemin d'appel : fin ====" "$D" | cut -d: -f1)
[ -n "$s" ] && [ -n "$e" ] && sed -n "${s},${e}p" "$D" > "$T/appel.c" && pass "section du chemin d'appel extraite" || { fail "section"; fin; }
grep -E '^#define +(ABOX_ROUTE_CTRL0|ABOX_SPUS_CTRL1|ABOX_SPUS_CTRL_FC1|ABOX_QCHANNEL_DISABLE|ABOX_UAIF3_CTRL0|ABOX_UAIF3_CTRL1|ABOX_SIFS2_CNT|QCH_BCLK_UAIF3|CMU_MUX_UAIF3|CMU_DIV_UAIF3|GPB2_CON|SET_SIFS2_RATE|SET_SIFS2_FORMAT|ABOX_ROUTE_CTRL1|ABOX_SPUM_CTRL0|ABOX_SPUS_CTRL0|ABOX_SPUS_CTRL5|ABOX_SPUS_SBANK_RDMA4|ABOX_SPUS_ASRC|ASRC_IS_PARA0|ASRC_IS_PARA1|ASRC_OS_PARA0|ASRC_OS_PARA1|ASRC_FILTER_CTRL|SET_SIFM0_RATE|SET_SIFM0_FORMAT|SET_SIFM1_RATE|SET_SIFM1_FORMAT|ABOX_STOP_VSS|ABOX_RESET_VSS|IPC_SYSTEM|IPC_PCMPLAYBACK|IPC_PCMCAPTURE|ABOX_SET_MODE|ABOX_SET_TYPE|ABOX_START_VSS|PCM_PLTDAI_OPEN|PCM_PLTDAI_CLOSE|PCM_PLTDAI_HW_PARAMS|PCM_PLTDAI_HW_FREE|PCM_PLTDAI_PREPARE|PCM_PLTDAI_TRIGGER|PCM_SET_BUFFER|IOVA_RDMA4|IOVA_WDMA2|CP_VSS_PA|CP_VSS_MAGIC|CALL_R|CALL_W)[[:space:](]' "$D" > "$T/const.h"
cp "$ICI/test-son-endurance.c" "$T/endurance.c"
gcc -std=gnu11 -O2 -Wall -Wno-unused-function -Wno-unused-variable -Wno-unused-but-set-variable -I"$T" -o "$T/endurance" "$T/endurance.c" 2> "$T/gcc" &&
	pass "compilation (gcc -Wall)" || { fail "compilation"; head -30 "$T/gcc"; fin; }
"$T/endurance" 1000 > "$T/sortie" 2>&1; r=$?
sed 's/^/    /' "$T/sortie"
[ "$r" = 0 ] && grep -qx 'RESULTAT OK' "$T/sortie" &&
	pass "1 000 appels : après chacun, registres (ABOX, CMU, broches) rendus, aucun DMA d'appel ouvert, WDMA4 et micros arrêtés, contrôles du DSP à Off, aucune voie posée" ||
	fail "endurance : un appel a laissé quelque chose (voir ci-dessus)"
l=$(grep '^appels ' "$T/sortie")
set -- $(echo "$l" | grep -oE '[0-9]+')
[ "${1:-0}" = 1000 ] && [ "${2:-0}" -ge 200 ] && [ "${4:-0}" -ge 200 ] && [ "${5:-0}" -ge 200 ] && [ "${6:-0}" -ge 100 ] &&
	pass "tirages variés : mille appels, plus de 200 partis au casque, plus de 200 bascules vers le casque et depuis, plus de 100 captures écartées" ||
	fail "tirages trop pauvres : $l"
"$T/endurance" 1000 > "$T/sortie2" 2>&1
cmp -s "$T/sortie" "$T/sortie2" && pass "graine fixe : deux passages identiques" || fail "deux passages différents"
# le banc voit-il un oubli ? une remise du pilote retirée, une à la fois : KO attendu
mutant() {	# mutant SED DESCRIPTION : le pilote changé par l'expression sed
	sed -e "$1" "$T/appel.c" > "$T/m/appel.c"
	cmp -s "$T/appel.c" "$T/m/appel.c" && { fail "mutant « $2 » : rien retiré"; return; }
	cp "$T/const.h" "$T/endurance.c" "$T/m/"
	gcc -std=gnu11 -O2 -w -I"$T/m" -o "$T/m/endurance" "$T/m/endurance.c" 2>/dev/null || { fail "mutant « $2 » : ne compile pas"; return; }
	"$T/m/endurance" 1000 > "$T/m/sortie" 2>&1
	grep -qx 'RESULTAT KO' "$T/m/sortie" && pass "mutant « $2 » : vu par l'endurance ($(grep -m1 '^appel\|^KO' "$T/m/sortie" | cut -c1-80))" ||
		fail "mutant « $2 » : PAS vu par l'endurance"
}
mkdir -p "$T/m"
mutant 's/for (i = 5; i >= 0; i--)/for (i = 5; i >= 6; i--)/' "le convertisseur du flux 4 pas rendu"
mutant "/bt: SIFS2's count as found/d" "le compte de SIFS2 pas rendu (casque)"
mutant '/"VPCMIN_DAI0_EN", "Off"/d' "l'entrée du VSS laissée à On"
mutant "/bt: UAIF3's pins as found/d" "les broches de UAIF3 pas rendues"
mutant 's/r = voie.mics ? call_mics(false, false) : 0;/r = 0;/' "les micros de l'appel jamais éteints"
fin

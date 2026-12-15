#!/bin/bash
# sim-socle-w8g.sh : simulation de l'écriture W8g du socle, les demandes de
# fréquence du G3D par l'ACPM (docs/versions/06-socle.md section 23). Le vrai
# cœur ACPM de Linux 7.3.7 corrigé et notre pilote
# kernel/beyond1lte/cpufreq/zt_g3d_exynos9820.c, inclus sans modification,
# contre un modèle de la SRAM, de PLL_G3D, de l'APM et du nœud du GPU
# (scripts/sim-socle/sim-w8g.c). Les valeurs viennent de
# exynos9820-beyond1lte-dvfs.dtsi. Dans WSL, quelques secondes.
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-14.
#
#   bash scripts/sim-socle-w8g.sh [-v]
set -u
R=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
K=${ZT_K:-$HOME/src/linux-7.3.7}
DT=$R/kernel/beyond1lte/exynos9820-beyond1lte-dvfs.dtsi
T=$(mktemp -d) || exit 1
trap 'rm -rf -- "${T:?}"' EXIT
OK=0 KO=0
ok() { OK=$((OK + 1)); echo "OK  $*"; }
ko() { KO=$((KO + 1)); echo "KO  $*"; }

# l'arbre : nœud g3d et table OPP
g=$(sed -n '/^\tzt_g3d: g3d {/,/^\t};/p' "$DT")
p() { sed -n "s/^[[:space:]]*$1 = <\(.*\)>;.*/\1/p" <<<"$g" | head -n1; }
args="$(p ztos,acpm-channel) $(p ztos,fvmap) $(p ztos,domain) $(p ztos,pll) $(p ztos,floor-khz) $(p ztos,max-khz)"
opp=$(sed -n '/zt_gpu_opp: opp-table-gpu {/,/^\t};/p' "$DT" | sed -n 's/.*opp-hz = \/bits\/ 64 <\([0-9]*\)>;.*/\1/p' | tr '\n' ' ')
[ "$args" = "0 0x29000 10 0x1a240140 156000 572000" ] && ok "arbre : canal 0, fvmap 0x29000, domaine 10, PLL_G3D, 156 à 572 MHz" || ko "arbre : $args"
[ "$opp" = "156000000 200000000 260000000 325000000 377000000 433000000 572000000 " ] && ok "table OPP : 156 à 572 MHz, sept niveaux" || ko "table OPP : $opp"

A=$T/k/drivers/firmware/samsung
mkdir -p "$A" "$T/inc/linux/firmware/samsung" "$T/inc/linux/mailbox"
cp "$K"/drivers/firmware/samsung/exynos-acpm*.[ch] "$A/"
python3 -I "$R/scripts/patch-acpm-exynos9820.py" "$T/k" || { ko "correctif ACPM"; exit 1; }
for h in array_size bitfield bitmap bitops cleanup container_of cpu cpufreq cpumask delay device find io iopoll ktime \
	mailbox_client math module mutex of of_address of_platform platform_device slab types units clk-provider; do
	echo '#include "kstub-acpm.h"' > "$T/inc/linux/$h.h"
done
cp "$K/include/linux/firmware/samsung/exynos-acpm-protocol.h" "$T/inc/linux/firmware/samsung/"
cp "$K/include/linux/mailbox/exynos-message.h" "$T/inc/linux/mailbox/"
gcc -std=gnu11 -Wall -O1 -I "$R/scripts/sim-socle" -I "$T/inc" -I "$R/kernel/beyond1lte/cpufreq" \
	-DACPM_C="\"$A/exynos-acpm.c\"" -DDVFS_C="\"$A/exynos-acpm-dvfs.c\"" \
	-DPILOTE_C="\"$R/kernel/beyond1lte/cpufreq/zt_g3d_exynos9820.c\"" \
	-o "$T/sim" "$R/scripts/sim-socle/sim-w8g.c" 2> "$T/cc"
[ -x "$T/sim" ] && ok "vrai code compilé contre le modèle ($(grep -c 'warning:' "$T/cc") avertissement(s))" || { ko "compilation"; head -n 40 "$T/cc"; exit 1; }
grep -m 5 'warning:' "$T/cc"

# shellcheck disable=SC2086
"$T/sim" $args $opp > "$T/o" 2>&1 || { ko "la simulation s'arrête"; cat "$T/o"; exit 1; }
if [ "${1:-}" = -v ]; then sed 's/^/    /' "$T/o"; else grep -E '^(==|SONDE|TABLE|BILAN|REFUS|FAUTE|CS|FORCE)' "$T/o" | sed 's/^/    /'; fi
entre() { awk -v a="== $1 " -v b="== $2 " 'index($0, a) == 1 {f=1} index($0, b) == 1 {f=0} f' "$T/o"; }
bilan() { grep -c "^BILAN  $1 : ecritures $2, sonnettes $3, requetes $4, fautes 0\$" "$T/o"; }

! grep -q '^FAUTE' "$T/o" && ok "aucune faute : rien hors de la file du canal 0, PLL_G3D jamais écrit, seul le nœud du GPU changé" || ko "fautes : $(grep -c '^FAUTE' "$T/o")"
[ "$(bilan sonde-g3d 0 0 0)" = 1 ] && ok "sonde : aucune écriture, aucune demande" || ko "sonde"
grep -q '^TABLE  g3d depart 156000 kHz, niveaux : 156 200 260 325 377 433 572$' "$T/o" &&
	ok "niveaux du micrologiciel gardés : 156 à 572 MHz (100, 598 à 702 exclus) ; départ lu sur PLL_G3D : 156 MHz" || ko "table : $(grep '^TABLE' "$T/o")"
entre 2 3 | grep -q '^SONDE  g3d : 0, gpu clocks 0x51, operating-points-v2 0x52' && [ "$(entre 2 3 | grep -c '^CS ')" = 4 ] &&
	ok "changeset : « clocks » du GPU retirée puis remise sur notre horloge, « operating-points-v2 » ajoutée ; rien d'autre" || ko "changeset : $(entre 2 3 | grep '^CS')"
[ "$(bilan a-blanc 0 0 0)" = 1 ] && [ "$(entre 3 3b | grep -c '^REQ .* code 0, horloge .* PLL_G3D 156000 kHz')" = 7 ] &&
	ok "ecrire=0 : panfrost monte à 572 et redescend, AUCUNE écriture, PLL_G3D reste à 156 MHz" || ko "essai à blanc"
grep -q '^RESYNC g3d horloge 260000 kHz, PLL_G3D 260000 kHz$' "$T/o" && [ "$(bilan resync 6 1 1)" = 1 ] &&
	ok "ecrire 0 -> 1 : le niveau simulé (260 MHz) est envoyé une fois, PLL_G3D le suit (défaut 3 de la revue du shell 13)" || ko "resynchronisation : $(grep '^RESYNC' "$T/o") $(grep '^BILAN  resync ' "$T/o")"
entre 4 5 | grep -q '^CS     annulé : gpu clocks 0x11, operating-points-v2 absente' && ok "retrait : le nœud du GPU redevient celui de l'arbre (horloge fixe, pas de table)" || ko "retrait"
e=$(entre 5 6)
[ "$(bilan ecrire 42 7 7)" = 1 ] && ok "ecrire=1 : 7 changements = 7 messages, 7 sonnettes" || ko "ecrire=1 : $(grep '^BILAN  ecrire' "$T/o")"
[ "$(grep -c '^APM    canal 0 : w0=0x00[0-3][0-9a-f]000a w1=0x[0-9a-f]* w2=0x00000000 w3=0x00000000' <<<"$e")" = 7 ] &&
	ok "chaque message : canal 0, {séquence<<16 | 10, kHz, 0, 0} : domaine 10, MOT 3 À 0" || ko "forme des messages"
[ "$(grep -c '^REQ .* code 0,' <<<"$e")" = 7 ] && ! grep '^REQ' <<<"$e" | grep -qv 'code 0,' &&
	ok "chaque demande : code 0, PLL_G3D relu à moins de 1 % (433 MHz : 26 MHz × M / P / 2^S au plus près)" || ko "relecture : $(grep '^REQ' <<<"$e" | grep -v 'code 0,')"
entre 6 7 | grep -q '^REQ    700000 kHz -> arrondi 572000 kHz' && entre 6 7 | grep -q '^FORCE  702000 kHz : code -22' &&
	entre 6 7 | grep -q '^FORCE  400000 kHz : code -22' && [ "$(bilan au-dela 6 1 1)" = 1 ] &&
	ok "au-delà : 700 MHz arrondi à 572 (un message) ; 702 et 400 MHz imposés refusés (-EINVAL), rien envoyé pour eux" || ko "au-delà"
entre 7 8 | grep -q '^REQ    325000 kHz -> arrondi 325000 kHz : code -\(62\|110\), horloge 572000 kHz' && ok "APM muet : échec, l'horloge garde son niveau d'avant (572 MHz)" || ko "APM muet : $(entre 7 8 | grep '^REQ')"
for c in "8 9:gpu-lie:-16:panfrost déjà lié" "9 10:opp-inconnue:-22:OPP à 400 MHz" "10 11:opp-tension:-22:OPP avec une tension" "11 fin:pll-haut:-22:PLL_G3D à 702 MHz"; do
	a=${c%%:*} r=${c#*:}; n=${r%%:*}; r=${r#*:}; code=${r%%:*}; l=${r#*:}
	entre "${a% *}" "${a#* }" | grep -q "^SONDE  g3d : $code, gpu clocks 0x11, operating-points-v2 0x00" && [ "$(bilan "$n" 0 0 0)" = 1 ] &&
		ok "$l : sonde refusée ($code), nœud du GPU inchangé, rien envoyé" || ko "$l : $(entre "${a% *}" "${a#* }" | grep '^SONDE')"
done
# zacpm-b1lte (en service) : même domaine, même forme
grep -q 'g3d) DID=10 DNOM=g3d PLANCHER=156000' "$R/kernel/beyond1lte/zacpm-b1lte.sh" && ok "zacpm-b1lte (en service) : g3d = domaine 10, plancher 156 MHz" || ko "zacpm-b1lte : g3d"

echo "sim-socle-w8g : $OK OK, $KO KO"
[ "$KO" = 0 ]

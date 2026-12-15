#!/bin/bash
# sim-socle-w8.sh : simulation de l'écriture W8 du socle, les demandes de
# fréquence des trois grappes par l'ACPM (docs/versions/06-socle.md section
# 19). Le vrai cœur ACPM de Linux 7.3.7 (exynos-acpm.c, exynos-acpm-dvfs.c)
# après scripts/patch-acpm-exynos9820.py, et notre pilote
# kernel/beyond1lte/cpufreq/zt_cpufreq_exynos9820.c, inclus sans
# modification, contre un modèle de la SRAM de l'APM, des PLL et de l'APM
# (scripts/sim-socle/sim-w8.c). Les valeurs de l'arbre matériel sont lues
# dans exynos9820-beyond1lte-dvfs.dtsi. Dans WSL, quelques secondes.
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-14.
#
#   bash scripts/sim-socle-w8.sh [-v]        -v : toute la sortie du modèle
# Variable : ZT_K (sources de Linux 7.3.7, jamais modifiées : copie).
set -u
R=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
K=${ZT_K:-$HOME/src/linux-7.3.7}
DT=$R/kernel/beyond1lte/exynos9820-beyond1lte-dvfs.dtsi
T=$(mktemp -d) || exit 1
trap 'rm -rf -- "${T:?}"' EXIT
OK=0 KO=0
ok() { OK=$((OK + 1)); echo "OK  $*"; }
ko() { KO=$((KO + 1)); echo "KO  $*"; }

# l'arbre : canal, fvmap, puis par grappe domaine, PLL, mux, alt, bornes
p() { sed -n "s/^[[:space:]]*$1 = <\(.*\)>;.*/\1/p" | head -n1; }
g() { sed -n "/^\t\t$1 {/,/^\t\t};/p" "$DT"; }
args="$(p ztos,acpm-channel < "$DT") $(p ztos,fvmap < "$DT")"
for c in little mid big; do
	m=$(g $c | p ztos,pll-mux) a=$(g $c | p ztos,pll-alt)
	args="$args $(g $c | p ztos,domain) $(g $c | p ztos,pll) ${m:--} ${a:--} $(g $c | p ztos,floor-khz) $(g $c | p ztos,ceiling-khz) $(g $c | p ztos,max-khz)"
done
att="0 0x29000 2 0x1d020160 0x1d021008 0x1d020100 442000 1053000 1950000 3 0x1d030120 - - 507000 1222000 2210000 4 0x1d120120 - - 520000 1378000 2080000"
[ "$args" = "$att" ] && ok "arbre : canal 0, fvmap 0x29000, domaines 2 3 4, PLL et bornes attendus" || ko "arbre : $args"

# copie du cœur ACPM, corrigée
A=$T/k/drivers/firmware/samsung
mkdir -p "$A" "$T/inc/linux/firmware/samsung" "$T/inc/linux/mailbox"
cp "$K"/drivers/firmware/samsung/exynos-acpm*.[ch] "$A/"
python3 -I "$R/scripts/patch-acpm-exynos9820.py" "$T/k" && ok "correctif ACPM posé sur une copie de 7.3.7" || { ko "correctif ACPM"; exit 1; }
for h in array_size bitfield bitmap bitops cleanup container_of cpu cpufreq cpumask delay device find io iopoll ktime \
	mailbox_client math module mutex of of_address of_platform platform_device slab types units; do
	echo '#include "kstub-acpm.h"' > "$T/inc/linux/$h.h"
done
cp "$K/include/linux/firmware/samsung/exynos-acpm-protocol.h" "$T/inc/linux/firmware/samsung/"
cp "$K/include/linux/mailbox/exynos-message.h" "$T/inc/linux/mailbox/"
gcc -std=gnu11 -Wall -O1 -I "$R/scripts/sim-socle" -I "$T/inc" -I "$R/kernel/beyond1lte/cpufreq" \
	-DACPM_C="\"$A/exynos-acpm.c\"" -DDVFS_C="\"$A/exynos-acpm-dvfs.c\"" \
	-DPILOTE_C="\"$R/kernel/beyond1lte/cpufreq/zt_cpufreq_exynos9820.c\"" \
	-o "$T/sim" "$R/scripts/sim-socle/sim-w8.c" 2> "$T/cc"
[ -x "$T/sim" ] && ok "vrai code compilé contre le modèle ($(grep -c 'warning:' "$T/cc") avertissement(s))" || { ko "compilation"; head -n 40 "$T/cc"; exit 1; }

# shellcheck disable=SC2086
"$T/sim" $args > "$T/o" 2>&1 || { ko "la simulation s'arrête"; cat "$T/o"; exit 1; }
if [ "${1:-}" = -v ]; then sed 's/^/    /' "$T/o"; else grep -E '^(==|SONDE|TABLE|BILAN|REFUS|FAUTE)' "$T/o" | sed 's/^/    /'; fi

bilan() { grep -c "^BILAN  $1 : ecritures $2, sonnettes $3, requetes $4, inattendues 0, fautes 0\$" "$T/o"; }
entre() { awk -v a="== $1" -v b="== $2" 'index($0, a) == 1 {f=1} index($0, b) == 1 {f=0} f' "$T/o"; }

[ "$(bilan sonde-acpm 0 0 0)" = 1 ] && ok "sonde de l'ACPM : aucune écriture, aucune sonnette" || ko "sonde de l'ACPM"
grep -q '^SONDE  acpm : 0, 11 canaux, scrutation des canaux 0, 2, 9 : 1 1 1 ; canal 3 : 0' "$T/o" &&
	ok "sonde de l'ACPM : 11 canaux, scrutation sur 0, 2 et 9, canal 3 hors SRAM sans effet" || ko "table des canaux"
[ "$(bilan sonde-cpufreq 0 0 0)" = 1 ] && ok "sonde du pilote cpufreq : aucune écriture, aucune demande" || ko "sonde du pilote cpufreq"
t=$(entre 2 3 | grep '^TABLE')
grep -q 'little cpus 0x0f depart 442000 kHz, niveaux : 442 546 650 806 949 1053 1157b 1300b 1456b 1586b 1742b 1846b 1950b$' <<<"$t" &&
	ok "little : 13 niveaux de 442 à 1 950 MHz, boost au-dessus de 1 053, départ lu 442" || ko "table little : $t"
grep -q 'mid cpus 0x30 depart 507000 kHz, niveaux : 507 650 754 845 962 1066 1222 1404b 1508b 1586b 1690b 1794b 1898b 2002b 2106b 2210b$' <<<"$t" &&
	ok "mid : 16 niveaux de 507 à 2 210 MHz, boost au-dessus de 1 222, départ lu 507" || ko "table mid"
grep -q 'big cpus 0xc0 depart 520000 kHz, niveaux : 520 624 728 819 936 1040 1144 1248 1378 1456b 1560b 1664b 1820b 1976b 2080b$' <<<"$t" &&
	ok "big : 15 niveaux de 520 à 2 080 MHz, boost au-dessus de 1 378, départ lu 520 ; rien au-dessus de 2 080" || ko "table big"
[ "$(bilan a-blanc 0 0 0)" = 1 ] && [ "$(entre 3 4 | grep -c '^REQ .* code 0,')" = 6 ] &&
	ok "ecrire=0 : six demandes acceptées, AUCUNE écriture, aucune sonnette, le PLL ne bouge pas" || ko "essai à blanc"
e=$(entre 4 5)
[ "$(bilan ecrire 132 22 22)" = 1 ] && ok "ecrire=1 : 22 demandes, 22 sonnettes, 22 messages (4 mots, plus 2 pointeurs de file chacun), rien hors de la file du canal 0" || ko "ecrire=1 : $(grep '^BILAN  ecrire' "$T/o")"
[ "$(grep -c '^APM    canal 0 : w0=0x00[0-3][0-9a-f]000[234] w1=0x[0-9a-f]* w2=0x00000000 w3=0x00000000' <<<"$e")" = 22 ] &&
	ok "chaque message : canal 0, {séquence<<16 | domaine, kHz, 0, 0} : MOT 3 À 0, la forme de zacpm-b1lte" || ko "forme des messages"
[ "$(grep -c '^SONNE  canal 0 (INTGR0 0x15900008 = 0x00010000)' <<<"$e")" = 22 ] && ok "sonnette : INTGR0 = 0x00010000 (canal 0 << 16), comme zacpm-b1lte" || ko "sonnette"
grep -q '^APM    canal 0 : w0=0x00[0-3][0-9a-f]0002 w1=0x000854d0 ' <<<"$e" && ok "exemple : little 546 000 kHz = 0x000854d0 dans le mot 1" || ko "exemple little"
[ "$(grep -c '^REQ .* code 0,' <<<"$e")" = 22 ] && ! grep '^REQ' <<<"$e" | awk '{ if ($3 != $9 || $3 != $12) exit 1 }' && ko "relecture" ||
	ok "chaque demande : code 0, et le PLL relu vaut la fréquence demandée"
[ "$(entre 4 5 | awk '/^REQ/ {print $3}' | sort -n | sed -n '1p;$p' | tr '\n' ' ')" = "442000 1378000 " ] &&
	ok "sans boost : rien de demandé hors de 442 000 à 1 378 000 kHz" || ko "bornes sans boost"
[ "$(bilan boost 12 2 2)" = 1 ] && entre 5 6 | grep -q '^REQ    big 2080000 kHz : code 0, pilote 2080000 kHz, PLL 2080000 kHz' &&
	ok "boost : big à 2 080 MHz (maximum admis), puis retour au plancher" || ko "boost"
grep -q '^RESYNC big pilote 624000 kHz, PLL 624000 kHz$' "$T/o" && [ "$(bilan resync 6 1 1)" = 1 ] && [ "$(bilan resync-deja 0 0 0)" = 1 ] &&
	ok "ecrire 0 -> 1 : le niveau simulé (624 MHz) est envoyé une fois, le PLL le suit ; déjà à 1 : rien (défaut 3 de la revue du shell 13)" || ko "resynchronisation : $(grep '^RESYNC' "$T/o")"
entre 6 7 | grep -q '^REQ    little 806000 kHz : code -\(62\|110\), pilote 442000 kHz, PLL 442000 kHz' &&
	ok "APM muet : la demande échoue (délai dépassé), le pilote garde 442 MHz" || ko "APM muet : $(entre 6 7 | grep '^REQ')"
entre 7 8 | grep -q '^REQ    mid 962000 kHz : code -5, pilote 507000 kHz, PLL 507000 kHz' &&
	ok "PLL qui ne suit pas : la demande échoue (-EIO), le pilote garde la fréquence lue" || ko "PLL figé : $(entre 7 8 | grep '^REQ')"
entre 8 9 | grep -q '^SONDE  cpufreq : -22, pilote absent' && [ "$(bilan pll-inconnu 0 0 0)" = 1 ] &&
	ok "PLL de départ hors de la table : le pilote refuse de démarrer, rien n'est demandé" || ko "PLL inconnu"
entre 9 fin | grep -q '^SONDE  cpufreq : -22, pilote absent' && [ "$(bilan fvmap-illisible 0 0 0)" = 1 ] &&
	ok "fvmap incohérente : le pilote refuse de démarrer, rien n'est demandé" || ko "fvmap illisible"
grep -q '^FAUTE' "$T/o" && ko "le modèle a vu une faute" || ok "aucune écriture hors de la file du canal 0, aucun PLL écrit, aucune requête inattendue"
# le message de zacpm-b1lte, en service : même forme (mot 2 = 0, mot 3 = 0)
grep -q 'w2=$(hex8 $DV_FREQ_REQ) w3=0x00000000' "$R/kernel/beyond1lte/zacpm-b1lte.sh" && grep -q '^DV_CHANNEL=0 DV_FREQ_REQ=0$' "$R/kernel/beyond1lte/zacpm-b1lte.sh" && ok "zacpm-b1lte.sh (en service) : w2 et w3 à 0 aussi" || ko "zacpm-b1lte.sh : forme du message introuvable"

echo "sim-socle-w8 : $OK OK, $KO KO"
[ "$KO" = 0 ]

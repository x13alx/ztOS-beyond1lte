#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-11-24, ztOS 0.4
#
# test-ztemp-zthermal-b1lte.sh : test à vide de kernel/beyond1lte/ztemp.sh et
# zthermal.sh (second bloc TMU 0x100A0000 pour le G3D et l'ISP), sur le PC,
# sans téléphone.
#
# Lancement (WSL, depuis la racine du dépôt) :
#   bash scripts/test-ztemp-zthermal-b1lte.sh
# Depuis Windows (PowerShell, à la racine du dépôt) :
#   wsl -e bash scripts/test-ztemp-zthermal-b1lte.sh
# Il faut : bash, dash, sed, awk, grep, coreutils (mktemp, timeout).
#
# Principe : des copies de ztemp.sh et zthermal.sh tournent sous dash, dans
# un dossier temporaire (mktemp -d, effacé à la fin). Un faux devmem lit une
# mémoire simulée ($T/mem, « adresse valeur ») et note chaque appel. Pour
# zthermal, /dev/kmsg, /run et /proc/sysrq-trigger sont redirigés vers ce
# dossier, et taskset,
# reboot et sync sont de faux programmes qui notent seulement l'appel :
# rien ne touche les processus ni la machine du PC.
#
# Mémoire de départ : les 34 mots relevés par G2-T sur le téléphone
# (2026-11-24, au repos, docs/etudes/gpu-etude.md 3.4), plus les deux portes
# d'horloge de CMU_PERIS (0x00200000 toutes les deux).
#
# Cas :
#   a  ztemp, valeurs de G2-T : LITTLE 40.4, MID 41.4, BIG 42.7, G3D 41.4,
#      ISP 41.4 (G3D et ISP calculés dans le bloc SUB, avec sa calibration)
#   b  ztemp -a : ligne TOP t0..t10, puis ligne SUB s1 s2 s3 s4 s8 s9
#   c  ztemp, G3D chaud dans SUB seulement (s3 = 330) : G3D 70.4, BIG
#      inchangé (42.7) : chaque zone est lue dans son bloc
#   d  ztemp, SUB en calibration à un point (bit 23 de son TRIMINFO(0) à 0),
#      TOP toujours à deux points : G3D 42.0 (un point), BIG 42.7 (deux
#      points) : la calibration est propre à chaque bloc
#   e  ztemp : aucune écriture (aucun devmem à 3 arguments)
#   f  zthermal, portes égales, valeurs de G2-T : « now 42 C », lit le bloc
#      SUB, aucun palier déclenché
#   g  zthermal, portes égales, G3D à 80 C dans SUB (s3 = 340) : « now 80 C »
#      et le palier SOFT (taskset 0f)
#   h  zthermal, portes différentes (porte SUB à 0), même G3D chaud :
#      message « gate differs », « now 42 C », aucun palier, aucune lecture
#      dans le bloc SUB (comportement d'avant la correction)
#   i  zthermal : aucune écriture devmem dans f, g, h, ni sysrq
#   j  (2026-12-03, point 59) zthermal, G3D au-delà de CRIT, chien de garde
#      actif (WTCON 0xff39) : nopet, WTCNT = 1 (seule écriture), puis
#      sysrq-b (dans $T/sysrq), jamais reboot
#   k  même chaleur, chien de garde arrêté : aucune écriture devmem, sysrq-b,
#      jamais reboot ; plus aucun appel de reboot dans zthermal.sh
set -e
cd "$(dirname "$0")/.."
ZT=$PWD/kernel/beyond1lte/ztemp.sh
ZH=$PWD/kernel/beyond1lte/zthermal.sh
[ -f "$ZT" ] && [ -f "$ZH" ] || { echo "ztemp.sh ou zthermal.sh introuvable" >&2; exit 1; }
command -v dash >/dev/null || { echo "dash introuvable" >&2; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
mkdir -p "${T:?}"/bin "${T:?}"/run

# faux devmem : adresse normalisée en 0x%08x ; lecture -> valeur de $T/mem,
# sinon 0 ; écriture (3 arguments) : notée, rien d'autre
cat > "$T/bin/devmem" <<EOS
#!/bin/sh
a=\$(printf '0x%08x' "\$1")
echo "DEVMEM \$a \$2 \$3" >> $T/devmem.log
[ \$# -ge 3 ] && exit 0
v=\$(awk -v a="\$a" '\$1 == a { print \$2 }' $T/mem)
echo "\${v:-0x00000000}"
EOS
for p in taskset reboot sync; do
	printf '#!/bin/sh\necho "%s $*" >> %s/%s.log\n' "$p" "$T" "$p" > "$T/bin/$p"
done
chmod +x "$T"/bin/*

# copies : zthermal redirigé (kmsg, /run, taskset, reboot, sysrq-trigger)
cp "$ZT" "$T/ztemp.sh"
sed -e "s#> /dev/kmsg#>> $T/kmsg#; s#/run/#$T/run/#g" \
    -e "s#taskset -p#$T/bin/taskset -p#; s#reboot -f\$#$T/bin/reboot -f#" \
    -e "s#> /proc/sysrq-trigger\$#>> $T/sysrq#" \
    "$ZH" > "$T/zthermal.sh"
grep -q "^		echo b >> $T/sysrq\$" "$T/zthermal.sh" || { echo "zthermal : sysrq-b non redirigé" >&2; exit 1; }
! grep -v '^[[:space:]]*#' "$T/zthermal.sh" | grep -q 'sysrq-trigger' ||
	{ echo "zthermal : un sysrq-trigger non redirigé" >&2; exit 1; }

# mémoire de G2-T (adresses en minuscules, 0x%08x)
base_mem() {
	cat > "$T/mem" <<'EOM'
0x10022048 0x00200000
0x1002204c 0x00200000
0x10090000 0x0082B51C
0x10090004 0x0016B51C
0x10090008 0x001AB51C
0x1009000c 0x0002B31C
0x10090010 0x0002B51C
0x10090014 0x0002B51C
0x10090018 0x0002B31C
0x1009001c 0x0002B51C
0x10090020 0x0002B51C
0x10090024 0x0002B31C
0x10090028 0x0002B31C
0x10090084 0x012C012D
0x10090088 0x012B012B
0x1009008c 0x012D012C
0x10090090 0x012E012E
0x10090094 0x012E012E
0x10090098 0x0000012E
0x100a0000 0x0082B31B
0x100a0004 0x0016B31B
0x100a0008 0x001AB31B
0x100a000c 0x0002B31B
0x100a0010 0x0002B31B
0x100a0014 0x0002B31B
0x100a0018 0x0002B11B
0x100a001c 0x0002B31B
0x100a0020 0x0002B31B
0x100a0024 0x0002B31B
0x100a0028 0x0002B31B
0x100a0084 0x012B012D
0x100a0088 0x012C012B
0x100a008c 0x012E012B
0x100a0090 0x012D012C
0x100a0094 0x012B012C
0x100a0098 0x0000012C
EOM
}
setmem() {	# setmem <adresse> <valeur>
	awk -v a="$1" -v v="$2" '$1 == a { $2 = v } { print }' "$T/mem" > "$T/mem.new"
	mv "$T/mem.new" "$T/mem"
}

FAIL=0
ok() { echo "  OK   $1"; }
ko() { echo "  ECHEC $1"; FAIL=1; }
check() {	# check <titre> <attendu> <obtenu>
	if [ "$2" = "$3" ]; then ok "$1"; else ko "$1"; echo "       attendu : [$2]"; echo "       obtenu  : [$3]"; fi
}
ztemp() { : > "$T/devmem.log"; PATH="$T/bin:$PATH" dash "$T/ztemp.sh" "$@"; }
zthermal() {	# 3 s de zthermal, puis arrêt
	: > "$T/devmem.log"; : > "$T/kmsg"; rm -f "$T"/taskset.log "$T"/reboot.log "$T"/sysrq "$T"/run/zboot.nopet
	PATH="$T/bin:$PATH" timeout 3 dash "$T/zthermal.sh" || true
}
writes() { awk 'NF >= 4' "$T/devmem.log" | wc -l; }

echo "ztemp :"
base_mem
check "a  valeurs de G2-T" \
	"LITTLE 40.4 C  MID 41.4 C  BIG 42.7 C  G3D 41.4 C  ISP 41.4 C  " "$(ztemp | sed -n 1p)"
W1=$(writes)
out=$(ztemp -a)
check "b  -a, ligne TOP" \
	"t0 41.4  t1 40.4  t2 39.5  t3 39.7  t4 40.4  t5 41.4  t6 42.7  t7 42.4  t8 42.4  t9 42.7  t10 42.7  " \
	"$(echo "$out" | sed -n 2p)"
check "b  -a, ligne SUB" \
	"s1 40.4  s2 40.4  s3 41.4  s4 40.4  s8 41.4  s9 40.4  " "$(echo "$out" | sed -n 3p)"
W2=$(writes)
setmem 0x100a0088 0x014A012B
check "c  G3D chaud dans SUB seulement" \
	"LITTLE 40.4 C  MID 41.4 C  BIG 42.7 C  G3D 70.4 C  ISP 41.4 C  " "$(ztemp | sed -n 1p)"
W3=$(writes)
base_mem
setmem 0x100a0000 0x0002B31B
check "d  SUB à un point, TOP à deux points" \
	"LITTLE 40.4 C  MID 41.4 C  BIG 42.7 C  G3D 42.0 C  ISP 42.0 C  " "$(ztemp | sed -n 1p)"
W4=$(writes)
check "e  aucune écriture devmem" "0 0 0 0" "$W1 $W2 $W3 $W4"

echo "zthermal :"
base_mem
zthermal
check "f  portes égales, G2-T : now 42 C" "1" \
	"$(grep -c 'thermal: on: soft 75, hard 85, crit 95, clear 60 C; now 42 C$' "$T/kmsg")"
check "f  bloc SUB lu" "yes" "$(grep -q 'DEVMEM 0x100a0084' "$T/devmem.log" && echo yes || echo no)"
check "f  aucun palier" "0 no" "$(grep -c '>=' "$T/kmsg") $([ -s "$T/taskset.log" ] && echo yes || echo no)"
WF=$(writes)
setmem 0x100a0088 0x0154012B
zthermal
check "g  G3D à 80 C : now 80 C" "1" "$(grep -c 'now 80 C$' "$T/kmsg")"
check "g  palier SOFT" "1" "$(grep -c 'thermal: 80 C >= 75: tasks kept on cpu0-3$' "$T/kmsg")"
check "g  taskset 0f" "yes" "$(grep -q '^taskset -p 0f ' "$T/taskset.log" 2>/dev/null && echo yes || echo no)"
WG=$(writes)
setmem 0x10022048 0x00000000
zthermal
check "h  message porte différente" "1" \
	"$(grep -c 'thermal: TMU SUB gate differs from TOP: G3D and ISP not watched$' "$T/kmsg")"
check "h  now 42 C, aucun palier" "1 0" \
	"$(grep -c 'now 42 C$' "$T/kmsg") $(grep -c '>=' "$T/kmsg")"
check "h  aucune lecture dans le bloc SUB" "0" "$(grep -c 'DEVMEM 0x100a' "$T/devmem.log")"
WH=$(writes)
check "i  aucune écriture devmem" "0 0 0" "$WF $WG $WH"
check "i  ni reboot ni taskset hors du cas g" "no" "$([ -s "$T/reboot.log" ] && echo yes || echo no)"
check "i  aucun sysrq dans f, g, h" "no" "$([ -s "$T/sysrq" ] && echo yes || echo no)"

# CRIT (2026-12-03, point 59) : vers la recovery sans passer par les
# notificateurs de redémarrage (reboot-mode irait au système)
base_mem
setmem 0x100a0088 0x0170012B	# G3D (s3) = 0x170 : au-delà de 95 C
echo "0x10050000 0x0000ff39" >> "$T/mem"	# WTCON d'uniLoader (0xff39 : actif, reset)
zthermal
check "j  chien de garde actif : CRIT annoncé" "yes" \
	"$(grep -qE 'thermal: [0-9]+ C >= 95: resetting now$' "$T/kmsg" && echo yes || echo no)"
check "j  nopet posé" "yes" "$([ -e "$T/run/zboot.nopet" ] && echo yes || echo no)"
check "j  WTCNT = 1, seule écriture" "DEVMEM 0x10050008 32 1" "$(awk 'NF >= 4' "$T/devmem.log" | sort -u)"
check "j  puis sysrq-b (b seulement), jamais reboot" "yes no" \
	"$([ -s "$T/sysrq" ] && [ -z "$(grep -vx b "$T/sysrq")" ] && echo yes || echo no) $([ -s "$T/reboot.log" ] && echo yes || echo no)"
setmem 0x10050000 0x00000000	# chien de garde arrêté
zthermal
check "k  sans chien de garde : aucune écriture devmem" "0" "$(writes)"
check "k  sysrq-b (b seulement), jamais reboot" "yes no" \
	"$([ -s "$T/sysrq" ] && [ -z "$(grep -vx b "$T/sysrq")" ] && echo yes || echo no) $([ -s "$T/reboot.log" ] && echo yes || echo no)"
check "k  plus aucun « reboot » dans zthermal.sh (hors commentaires)" "0" \
	"$(grep -v '^[[:space:]]*#' "$ZH" | grep -cE '(^|[^[:alnum:]_.=/-])reboot([^[:alnum:]_.-]|$)' || true)"

if [ "$FAIL" -eq 0 ]; then echo "Tous les contrôles passent."; else echo "Des contrôles échouent." >&2; exit 1; fi

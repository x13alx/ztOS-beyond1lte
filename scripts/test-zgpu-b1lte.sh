#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-11-24, ztOS 0.4
#
# test-zgpu-b1lte : le GPU au démarrage et la chaleur du G3D (zgpu-b1lte),
# essayés SANS root, sans téléphone ni matériel. Faux /proc/cmdline, faux
# /etc/ztos, faux /sys (panfrost apparaît quand le faux modprobe le charge ;
# lié seulement avec dry=0), faux modprobe et faux devmem qui notent leurs
# appels, faux sleep qui fait passer au tour suivant (la mémoire simulée
# change d'un tour à l'autre : mem.N). Mémoire de départ : les mots relevés
# par G2-T sur le téléphone (2026-11-24, au repos, docs/etudes/gpu-etude.md 3.4),
# plus le PMU (G3D allumé), PLL_G3D (156 MHz, valeur de beyondx) et GPU_ID.
#
#   bash scripts/test-zgpu-b1lte.sh
set -u
cd "$(dirname "$0")/.."
ZG=$PWD/devices/samsung-beyond1lte/overlay/usr/local/sbin/zgpu-b1lte
ZGLIB=$PWD/devices/samsung-beyond1lte/overlay/usr/local/lib/ztos/zgarde-b1lte	# 0.5 : la garde commune
[ -f "$ZG" ] || { echo "zgpu-b1lte introuvable" >&2; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0 ko=0
pass() { echo "OK  $*"; ok=$((ok + 1)); }
fail() { echo "KO  $*"; ko=$((ko + 1)); }
B=$T/bin; mkdir -p "$B"
. scripts/version.sh || exit 1
KREL=7.1.0$ZTOS_KSUFFIX

# faux modprobe : note l'appel et ce que vaut alors power/control ; FM_FAIL=1 :
# échec. panfrost : /sys/module/panfrost, et le lien au GPU si dry=0.
cat > "$B/modprobe" <<'EOF'
#!/bin/bash
echo "$* control=$(cat "$Z/sys/bus/platform/devices/18500000.gpu/power/control" 2>/dev/null)" >> "$Z/appels"
[ -z "${FM_FAIL:-}" ] || exit 1
mkdir -p "$Z/sys/module/panfrost/parameters"
case " $* " in
*" dry=0 "*) echo N > "$Z/sys/module/panfrost/parameters/dry"; mkdir -p "$Z/sys/bus/platform/drivers/panfrost/18500000.gpu" ;;
*) echo Y > "$Z/sys/module/panfrost/parameters/dry" ;;
esac
EOF
# faux devmem : adresse normalisée ; lecture dans mem.<tour> s'il existe,
# sinon dans mem ; écriture (3 arguments) : notée seulement
cat > "$B/devmem" <<'EOF'
#!/bin/bash
a=$(printf '0x%08x' "$1")
echo "DEVMEM $a $2 ${3:-}" >> "$Z/devmem.log"
[ $# -ge 3 ] && exit 0
t=$(cat "$Z/tour" 2>/dev/null || echo 0)
f=$Z/mem; [ -f "$Z/mem.$t" ] && f=$Z/mem.$t
v=$(awk -v a="$a" '$1 == a { print $2 }' "$f")
echo "${v:-0x00000000}"
EOF
# faux sleep : le tour suivant ; $Z/crochet (s'il existe) est lancé avec le
# nouveau numéro de tour (le faux /proc change pendant l'attente : 0.4.1)
cat > "$B/sleep" <<'EOF'
#!/bin/bash
n=$(( $(cat "$Z/tour" 2>/dev/null || echo 0) + 1 ))
echo $n > "$Z/tour"
[ ! -x "$Z/crochet" ] || "$Z/crochet" "$n"
EOF
chmod 755 "$B"/*

Z=
neuf() {	# neuf : un téléphone neuf, noyau root (Wi-Fi et GPU), modules présents
	Z=$T/z.$RANDOM; mkdir -p "$Z/sys/bus/platform/devices/18500000.gpu/power" "$Z/run" "$Z/etat" "$Z/conf" "$Z/mod/$KREL/extra"
	echo auto > "$Z/sys/bus/platform/devices/18500000.gpu/power/control"
	: > "$Z/mod/$KREL/extra/gpu-sched.ko"
	: > "$Z/mod/$KREL/extra/panfrost.ko"
	echo "console=tty0 loglevel=8 zboot.acpm=on" > "$Z/cmdline"
	: > "$Z/appels"; : > "$Z/devmem.log"; echo 0 > "$Z/tour"
	cat > "$Z/mem" <<'EOM'
0x15862104 0x00000001
0x1a240140 0x80600412
0x18500000 0x72110000
0x18500100 0x00770077
0x10022048 0x00200000
0x1002204c 0x00200000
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
tour_mem() {	# tour_mem N MOT : au tour N, le mot des capteurs 2 et 3 (s3 dans les bits hauts)
	sed "s/^0x100a0088 .*/0x100a0088 $2/" "$Z/mem" > "$Z/mem.$1"
}
zg() {	# zg ARG… : zgpu-b1lte dans le faux téléphone ; sortie dans $Z/sortie, code dans $Z/code
	Z=$Z PATH="$B:$PATH" ZG_CMDLINE=$Z/cmdline ZG_CONF=$Z/conf ZG_ETAT=$Z/etat ZG_RUN=$Z/run ZG_SYS=$Z/sys \
		ZG_KREL=$KREL ZG_MODULES=$Z/mod ZG_MODPROBE=$B/modprobe ZG_SYNC=true ZG_KMSG=$Z/kmsg \
		ZG_DEVMEM=$B/devmem ZG_PAUSE=2 ZG_TOURS=${TOURS:-3} \
		ZG_PROC=$Z/proc ZG_DEV=/dev ZG_ATTENTE_UI=${ATT:-8} ZG_STABLE=${STAB:-3} ZG_PAS_UI=1 \
		ZG_LIB=$ZGLIB ZGARDE_BATT=$Z/zbatt ZGARDE_ATTENTE=0 ZGARDE_APRES=${APRES:-0} \
		timeout 20 bash "$ZG" "$@" > "$Z/sortie" 2>&1
	echo $? > "$Z/code"
}
# faux_ztmetro PID UID [NŒUD] : un faux processus /usr/local/bin/ztmetro de
# l'utilisateur UID dans le faux /proc ; NŒUD (renderD128) ouvert s'il est
# donné (card0 l'est toujours)
faux_ztmetro() {
	mkdir -p "$Z/proc/$1/fd"
	ln -sfn /usr/local/bin/ztmetro "$Z/proc/$1/exe"
	printf 'Name:\tztmetro\nUid:\t%s\t%s\t%s\t%s\n' "$2" "$2" "$2" "$2" > "$Z/proc/$1/status"
	ln -sfn /dev/dri/card0 "$Z/proc/$1/fd/3"
	[ -z "${3:-}" ] || ln -sfn "/dev/dri/$3" "$Z/proc/$1/fd/4"
}
# noeud_rendu [PILOTE] : /sys/class/drm/renderD128, pilote panfrost par défaut
noeud_rendu() {
	mkdir -p "$Z/sys/class/drm/renderD128/device"
	ln -sfn "../../../../bus/platform/drivers/${1:-panfrost}" "$Z/sys/class/drm/renderD128/device/driver"
}
# reel_lie : gpu.on, panfrost chargé et lié (comme après « charger » réel)
reel_lie() { : > "$Z/conf/gpu.on"; zg charger; }
appels() { tr '\n' '|' < "$Z/appels"; }
ecritures() { awk 'NF >= 4' "$Z/devmem.log" | wc -l; }
ECR=0	# écritures devmem, tous cas confondus

echo "--- charger : modes"
neuf; zg charger
[ -z "$(appels)" ] && [ ! -e "$Z/etat/en-cours" ] && [ ! -e "$Z/run/zgpu-b1lte.charge" ] && grep -q "simulation : panfrost non chargé" "$Z/sortie" &&
	pass "défaut (simulation) : aucun module, aucune marque" || fail "simulation : $(appels) $(cat "$Z/sortie")"
[ ! -s "$Z/devmem.log" ] && [ "$(cat "$Z/sys/bus/platform/devices/18500000.gpu/power/control")" = auto ] &&
	pass "simulation : aucun accès matériel, power/control inchangé" || fail "simulation : accès"
neuf; echo "console=tty0 zboot.gpu=read" > "$Z/cmdline"; zg charger
[ "$(appels)" = "panfrost dry=1 control=auto|" ] && [ -e "$Z/etat/en-cours" ] && [ -e "$Z/run/zgpu-b1lte.charge" ] &&
	grep -q "non lié (dry=1" "$Z/sortie" && pass "zboot.gpu=read : modprobe panfrost dry=1, runtime PM laissé, marque posée" || fail "read : $(appels) $(cat "$Z/sortie")"
grep -q "zgpu-b1lte: panfrost chargé, non lié (dry=1" "$Z/kmsg" && pass "journal du noyau aussi (dernier message)" || fail "kmsg"
neuf; echo "console=tty0 zboot.gpu=on" > "$Z/cmdline"; zg charger
[ "$(appels)" = "panfrost dry=0 control=on|" ] && grep -q "panfrost lié à 18500000.gpu (dry=0)" "$Z/sortie" &&
	pass "zboot.gpu=on : power/control=on AVANT modprobe panfrost dry=0, lié" || fail "on : $(appels) $(cat "$Z/sortie")"
neuf; : > "$Z/conf/gpu.on"; zg charger
[ "$(appels)" = "panfrost dry=0 control=on|" ] && pass "/etc/ztos/gpu.on : réel" || fail "gpu.on : $(appels)"
neuf; : > "$Z/conf/gpu.read"; zg charger
[ "$(appels)" = "panfrost dry=1 control=auto|" ] && pass "/etc/ztos/gpu.read : lecture" || fail "gpu.read : $(appels)"
neuf; : > "$Z/conf/gpu.read"; : > "$Z/conf/gpu.on"; zg charger
[ "$(appels)" = "panfrost dry=0 control=on|" ] && pass "gpu.on et gpu.read : réel l'emporte" || fail "on+read : $(appels)"
neuf; echo "console=tty0 zboot.gpu=off" > "$Z/cmdline"; : > "$Z/conf/gpu.on"; zg charger
[ -z "$(appels)" ] && [ ! -e "$Z/etat/en-cours" ] && grep -q "désactivé" "$Z/sortie" && pass "zboot.gpu=off l'emporte sur gpu.on : rien" || fail "off : $(appels)"
neuf; : > "$Z/conf/gpu.off"; echo "console=tty0 zboot.gpu=on" > "$Z/cmdline"; zg charger
[ -z "$(appels)" ] && pass "/etc/ztos/gpu.off l'emporte sur zboot.gpu=on : rien" || fail "gpu.off : $(appels)"
neuf; echo "console=tty0 zboot.gpu=onx zboot.gpu=readx" > "$Z/cmdline"; zg charger
[ -z "$(appels)" ] && grep -q "simulation" "$Z/sortie" && pass "« zboot.gpu=onx », « readx » : simulation" || fail "onx : $(appels)"
neuf; rm "$Z/cmdline"; zg charger
[ -z "$(appels)" ] && grep -q "simulation" "$Z/sortie" && pass "/proc/cmdline illisible : simulation" || fail "sans cmdline : $(appels)"

echo "--- charger : garde (0.5 : coupure d'alimentation, 2 échecs de suite), modules, échecs"
# redemarre : /sys et /run neufs (un nouveau démarrage), /var/lib gardé
redemarre() { rm -rf "$Z/sys/module" "$Z/sys/bus/platform/drivers" "$Z/run"/*; : > "$Z/appels"; echo 0 > "$Z/tour"; }
neuf; echo "console=tty0 zboot.gpu=on" > "$Z/cmdline"; echo "2026-11-24 10:00:00" > "$Z/etat/en-cours"; zg charger
[ "$(appels)" = "panfrost dry=0 control=on|" ] && [ "$(cat "$Z/etat/echecs" 2>/dev/null)" = 1 ] && [ ! -e "$Z/etat/bloque" ] && [ -e "$Z/etat/en-cours" ] &&
	grep -q "pendant que le GPU se chargeait (2026-11-24 10:00:00) : 1er échec, nouvel essai" "$Z/sortie" &&
	pass "garde : 1er démarrage interrompu pendant le chargement : compté (echecs 1), nouvel essai, chargé" || fail "garde : $(appels) $(ls "$Z/etat") $(cat "$Z/sortie")"
redemarre; zg charger
[ -z "$(appels)" ] && [ ! -e "$Z/etat/en-cours" ] && [ ! -e "$Z/etat/echecs" ] && [ -e "$Z/run/zgpu-b1lte.bloque" ] &&
	grep -q "; chargement du GPU interrompu ; 2 échecs de suite$" "$Z/etat/bloque" && grep -q "ALERTE : NON chargé : 2e démarrage de suite" "$Z/kmsg" &&
	pass "garde : 2e de suite : rien chargé, bloque (2 échecs de suite), /run/zgpu-b1lte.bloque, alerte" || fail "garde 2e : $(appels) $(ls "$Z/etat") $(cat "$Z/sortie")"
redemarre; zg charger
[ -z "$(appels)" ] && grep -q "bloqué depuis 20[0-9-]* [0-9:]* ; chargement du GPU interrompu" "$Z/sortie" && [ -e "$Z/run/zgpu-b1lte.bloque" ] &&
	pass "garde : toujours rien au démarrage suivant, GPU retenu dit à /run" || fail "garde 2 : $(cat "$Z/sortie")"
redemarre; rm "$Z/etat/bloque"; zg charger
[ "$(appels)" = "panfrost dry=0 control=on|" ] && [ ! -e "$Z/run/zgpu-b1lte.bloque" ] && pass "garde : après rm bloque, chargement" || fail "garde 3 : $(appels)"
# (a) coupure d'alimentation : la batterie de la marque restée
alim() {	# alim LIGNE [ECHECS] : marque restée avec cette ligne de batterie, puis charger (réel)
	neuf; : > "$Z/conf/gpu.on"; printf '2026-12-05 10:00:00\n%s\n' "$1" > "$Z/etat/en-cours"
	[ -z "${2:-}" ] || echo "$2" > "$Z/etat/echecs"
	zg charger
}
alim "batterie capacity=3 online=0 voltage_now=3350000" 1
[ "$(appels)" = "panfrost dry=0 control=on|" ] && [ ! -e "$Z/etat/bloque" ] && [ "$(cat "$Z/etat/echecs")" = 1 ] && grep -q "capacity=3" "$Z/etat/coupure" &&
	grep -q "batterie presque vide (2026-12-05 10:00:00 batterie capacity=3 online=0 voltage_now=3350000) : coupure d'alimentation, pas un échec ; nouvel essai" "$Z/sortie" &&
	pass "(a) marque restée, batterie à 3 % : coupure d'alimentation, pas comptée (même après un 1er échec), chargé" || fail "alim 3 % : $(appels) $(ls "$Z/etat") $(cat "$Z/sortie")"
alim "batterie capacity=10 online=1 voltage_now=3700000"
[ "$(appels)" = "panfrost dry=0 control=on|" ] && [ ! -e "$Z/etat/echecs" ] && [ -e "$Z/etat/coupure" ] &&
	pass "(a) 10 % avec chargeur : coupure d'alimentation (seuil compris)" || fail "alim 10 % : $(ls "$Z/etat") $(cat "$Z/sortie")"
alim "batterie capacity=40 online=0 voltage_now=3390000"
[ ! -e "$Z/etat/echecs" ] && [ -e "$Z/etat/coupure" ] && pass "(a) 40 % mais 3 390 mV : coupure d'alimentation (tension)" || fail "alim tension : $(ls "$Z/etat")"
alim "batterie capacity=11 online=0 voltage_now=3700000"
[ "$(cat "$Z/etat/echecs" 2>/dev/null)" = 1 ] && [ ! -e "$Z/etat/coupure" ] && pass "(a) 11 %, 3 700 mV : un échec (compté)" || fail "alim 11 % : $(ls "$Z/etat")"
alim "batterie capacity=11 online=0 voltage_now=?"
[ "$(cat "$Z/etat/echecs" 2>/dev/null)" = 1 ] && pass "(a) 11 %, tension illisible : un échec" || fail "alim tension ? : $(ls "$Z/etat")"
alim "batterie inconnue" 1
[ -z "$(appels)" ] && [ -e "$Z/etat/bloque" ] && pass "(a) batterie inconnue, après un 1er échec : bloque (prudent, comme avant)" || fail "alim inconnue : $(ls "$Z/etat")"
# la marque porte la batterie de /run/zbatt (zbatt-pub), si elle est récente
neuf; : > "$Z/conf/gpu.on"; mkdir -p "$Z/zbatt"; echo 57 > "$Z/zbatt/capacity"; echo 1 > "$Z/zbatt/online"; echo 4012000 > "$Z/zbatt/voltage_now"; zg charger
[ "$(sed -n 2p "$Z/etat/en-cours")" = "batterie capacity=57 online=1 voltage_now=4012000" ] && pass "marque : batterie lue dans /run/zbatt (capacity, online, voltage_now)" ||
	fail "marque : $(cat "$Z/etat/en-cours")"
neuf; : > "$Z/conf/gpu.on"; mkdir -p "$Z/zbatt"; echo 57 > "$Z/zbatt/capacity"; touch -d '-2 minutes' "$Z/zbatt/capacity"; zg charger
[ "$(sed -n 2p "$Z/etat/en-cours")" = "batterie inconnue" ] && pass "marque : valeur de /run/zbatt vieille de 2 min : batterie inconnue" || fail "marque vieille : $(cat "$Z/etat/en-cours")"
neuf; echo "console=tty0 zboot.gpu=read" > "$Z/cmdline"; zg charger; zg charger
[ "$(appels)" = "panfrost dry=1 control=auto|" ] && grep -q "déjà chargé (dry=Y)" "$Z/sortie" &&
	pass "panfrost déjà chargé : pas de second modprobe (jamais de rmmod)" || fail "double : $(appels)"
neuf; echo "console=tty0 zboot.gpu=on" > "$Z/cmdline"; rm "$Z/mod/$KREL/extra/panfrost.ko"; zg charger
[ -z "$(appels)" ] && [ ! -e "$Z/etat/en-cours" ] && grep -q "pas de module du GPU" "$Z/sortie" && pass "noyau sans panfrost : rien, pas de marque" || fail "sans module : $(appels)"
neuf; echo "console=tty0 zboot.gpu=on" > "$Z/cmdline"; rm "$Z/mod/$KREL/extra/gpu-sched.ko"; zg charger
[ -z "$(appels)" ] && pass "noyau sans gpu-sched : rien" || fail "sans gpu-sched : $(appels)"
neuf; echo "console=tty0 zboot.gpu=on" > "$Z/cmdline"; FM_FAIL=1 zg charger
[ "$(appels)" = "panfrost dry=0 control=on|" ] && [ ! -e "$Z/etat/en-cours" ] && [ ! -e "$Z/run/zgpu-b1lte.charge" ] && grep -q "échec de modprobe panfrost dry=0" "$Z/sortie" &&
	pass "échec du modprobe : marque retirée, rien de chargé" || fail "échec : $(appels) $(ls "$Z/etat")"
neuf; echo "console=tty0 zboot.gpu=on" > "$Z/cmdline"; rm -r "$Z/sys/bus/platform/devices/18500000.gpu"; zg charger
[ -z "$(appels)" ] && [ ! -e "$Z/etat/en-cours" ] && grep -q "power/control de 18500000.gpu impossible" "$Z/sortie" &&
	pass "réel sans périphérique GPU (DT) : pas de modprobe, marque retirée" || fail "sans GPU : $(appels) $(cat "$Z/sortie")"
neuf; echo x > "$Z/etat/en-cours"; zg interface-atteinte
[ -e "$Z/etat/en-cours" ] && pass "interface atteinte sans chargement fini : marque gardée" || fail "interface sans charge"
ECR=$((ECR + $(ecritures)))

echo "--- interface-atteinte (0.4.1) : la garde levée seulement si l'interface tourne vraiment"
# (attente : ATT=8 tours au plus ; stabilité : STAB=3 tours, même PID)
neuf; echo "console=tty0 zboot.gpu=read" > "$Z/cmdline"; zg charger; faux_ztmetro 812 1000; zg interface-atteinte
[ ! -e "$Z/etat/en-cours" ] && [ ! -e "$Z/etat/bloque" ] && grep -q "interface atteinte (/usr/local/bin/ztmetro, PID 812, stable 3 s ; mode lecture) : garde levée" "$Z/sortie" &&
	[ "$(cat "$Z/tour")" = 2 ] && pass "lecture : ztmetro stable 3 tours (même PID) : garde levée" || fail "lecture : $(ls "$Z/etat") $(cat "$Z/sortie")"
neuf; reel_lie; noeud_rendu; faux_ztmetro 812 1000 renderD128; zg interface-atteinte
[ ! -e "$Z/etat/en-cours" ] && [ ! -e "$Z/etat/bloque" ] && grep -q "interface sur le GPU (/usr/local/bin/ztmetro, PID 812, renderD128, stable 3 s) : garde levée" "$Z/sortie" &&
	pass "réel, lié : ztmetro stable sur renderD128 (panfrost) : garde levée" || fail "réel : $(ls "$Z/etat") $(cat "$Z/sortie")"
neuf; reel_lie; echo 1 > "$Z/etat/echecs"; noeud_rendu; faux_ztmetro 812 1000 renderD128; zg interface-atteinte
[ ! -e "$Z/etat/en-cours" ] && [ ! -e "$Z/etat/echecs" ] && grep -q "garde levée" "$Z/sortie" &&
	pass "garde levée : le compte des échecs remis à zéro (0.5)" || fail "levée : $(ls "$Z/etat")"
neuf; reel_lie; noeud_rendu; faux_ztmetro 812 1000; zg interface-atteinte
[ ! -e "$Z/etat/en-cours" ] && [ ! -e "$Z/etat/bloque" ] && [ "$(cat "$Z/etat/echecs" 2>/dev/null)" = 1 ] &&
	grep -q "^<3>zgpu-b1lte: ALERTE : interface non validée après 8 s : /usr/local/bin/ztmetro (PID 812) sans le nœud de rendu de panfrost (rendu logiciel) ; 1er échec, nouvel essai au prochain démarrage" "$Z/sortie" &&
	grep -q "<3>zgpu-b1lte: ALERTE" "$Z/kmsg" && [ "$(cat "$Z/tour")" = 8 ] &&
	pass "réel, lié : ztmetro stable SANS renderD128 : garde non levée, 1er échec compté (0.5), alerte <3> (unité et noyau), 8 tours au plus" ||
	fail "sans rendu : $(ls "$Z/etat") $(cat "$Z/sortie")"
# redémarrage : /sys et /run neufs, /var/lib gardé ; nouvel essai, puis 2e échec
redemarre; zg charger
[ "$(appels)" = "panfrost dry=0 control=on|" ] && [ -e "$Z/etat/en-cours" ] && [ "$(cat "$Z/etat/echecs")" = 1 ] &&
	pass "démarrage suivant un 1er échec : panfrost rechargé, echecs gardé" || fail "après 1er : $(appels) $(cat "$Z/sortie")"
zg interface-atteinte
[ ! -e "$Z/etat/en-cours" ] && [ ! -e "$Z/etat/echecs" ] &&
	grep -q "interface : /usr/local/bin/ztmetro (PID 812) sans le nœud de rendu de panfrost (rendu logiciel) (après 8 s) ; 2 échecs de suite$" "$Z/etat/bloque" &&
	grep -q "^<3>zgpu-b1lte: ALERTE : interface non validée après 8 s, 2e échec de suite" "$Z/sortie" &&
	pass "2e échec de suite : bloque et sa raison, alerte" || fail "2e : $(ls "$Z/etat") $(cat "$Z/sortie")"
redemarre; zg charger
[ -z "$(appels)" ] && grep -q "NON chargé : bloqué depuis .* interface : /usr/local/bin/ztmetro (PID 812) sans le nœud" "$Z/sortie" &&
	pass "démarrage suivant : panfrost non chargé, la raison dite" || fail "suivant : $(appels) $(cat "$Z/sortie")"
neuf; reel_lie; echo 1 > "$Z/etat/echecs"; noeud_rendu autre; faux_ztmetro 812 1000 renderD128; zg interface-atteinte
[ -e "$Z/etat/bloque" ] && [ ! -e "$Z/etat/en-cours" ] && pass "réel, lié : renderD128 d'un autre pilote que panfrost : garde non levée" || fail "autre pilote : $(cat "$Z/sortie")"
neuf; reel_lie; echo 1 > "$Z/etat/echecs"; noeud_rendu; zg interface-atteinte
grep -q "interface : aucun processus /usr/local/bin/ztmetro (après 8 s)" "$Z/etat/bloque" 2>/dev/null && [ ! -e "$Z/etat/en-cours" ] &&
	pass "pas de ztmetro : bloque (attente bornée)" || fail "sans ztmetro : $(cat "$Z/sortie")"
neuf; reel_lie; echo 1 > "$Z/etat/echecs"; noeud_rendu; faux_ztmetro 1 0 renderD128; zg interface-atteinte
[ -e "$Z/etat/bloque" ] && pass "ztmetro de root (UID 0) : ne compte pas" || fail "root : $(cat "$Z/sortie")"
neuf; reel_lie; echo 1 > "$Z/etat/echecs"; noeud_rendu; faux_ztmetro 900 1000 renderD128
cat > "$Z/crochet" <<'EOF'
#!/bin/bash
# ztmetro plante et repart à chaque tour : nouveau PID
rm -rf "$Z/proc"/*; p=$((900 + $1)); mkdir -p "$Z/proc/$p/fd"; ln -sfn /usr/local/bin/ztmetro "$Z/proc/$p/exe"
printf 'Uid:\t1000\t1000\t1000\t1000\n' > "$Z/proc/$p/status"; ln -sfn /dev/dri/renderD128 "$Z/proc/$p/fd/4"
EOF
chmod 755 "$Z/crochet"; zg interface-atteinte
grep -q "a changé de PID" "$Z/etat/bloque" 2>/dev/null && [ ! -e "$Z/etat/en-cours" ] &&
	pass "ztmetro qui repart à chaque tour (PID changé) : jamais stable, bloque" || fail "PID changé : $(cat "$Z/sortie")"
neuf; reel_lie; noeud_rendu
cat > "$Z/crochet" <<'EOF'
#!/bin/bash
# ztmetro n'apparaît qu'au tour 3, puis reste
[ "$1" -ge 3 ] || exit 0
mkdir -p "$Z/proc/777/fd"; ln -sfn /usr/local/bin/ztmetro "$Z/proc/777/exe"
printf 'Uid:\t1000\t1000\t1000\t1000\n' > "$Z/proc/777/status"; ln -sfn /dev/dri/renderD128 "$Z/proc/777/fd/4"
EOF
chmod 755 "$Z/crochet"; zg interface-atteinte
[ ! -e "$Z/etat/en-cours" ] && [ ! -e "$Z/etat/bloque" ] && grep -q "interface sur le GPU (/usr/local/bin/ztmetro, PID 777, renderD128" "$Z/sortie" &&
	pass "ztmetro qui arrive au 3e tour puis reste : garde levée" || fail "tard : $(cat "$Z/sortie")"
neuf; reel_lie; noeud_rendu; faux_ztmetro 812 1000 renderD128
cat > "$Z/crochet" <<'EOF'
#!/bin/bash
# ztmetro meurt au tour 2 (après un premier tour vu)
[ "$1" = 2 ] && rm -rf "$Z/proc/812"
exit 0
EOF
chmod 755 "$Z/crochet"; echo 1 > "$Z/etat/echecs"; zg interface-atteinte
grep -q "interface : /usr/local/bin/ztmetro (PID 812) arrêté" "$Z/etat/bloque" 2>/dev/null &&
	pass "ztmetro arrêté en route : bloque, raison « arrêté »" || fail "arrêté : $(cat "$Z/sortie")"
neuf; : > "$Z/conf/gpu.on"; FM_FAIL=1 zg charger; faux_ztmetro 812 1000; zg interface-atteinte
[ ! -e "$Z/etat/en-cours" ] && [ ! -e "$Z/etat/bloque" ] && [ ! -e "$Z/run/zgpu-b1lte.charge" ] &&
	pass "réel mais modprobe raté (rien chargé) : rien à garder, rien à bloquer" || fail "raté : $(ls "$Z/etat")"
neuf; reel_lie; noeud_rendu; faux_ztmetro 812 1000 renderD128; : > "$Z/run/ztmetro.ctl"; zg interface-atteinte
[ ! -s "$Z/run/ztmetro.ctl" ] && pass "rien n'est envoyé à ztMETRO" || fail "ctl écrit"
ECR=$((ECR + $(ecritures)))

echo "--- GPU retenu : alerte au démarrage, /run pour zgardes-avertir-b1lte, notification au 2e échec de l'interface (0.5)"
# lecteur : un faux ztMETRO qui lit sa file de commandes
# ($Z/run/user/1000/ztmetro.ctl, une vraie FIFO) dès qu'elle existe, et note
# ce qu'il reçoit dans $Z/recu ; file_ztmetro : la FIFO tout de suite
LECTEUR=
lecteur() {
	: > "$Z/recu"
	(c=$Z/run/user/1000/ztmetro.ctl
	 while :; do if [ -p "$c" ]; then cat "$c" >> "$Z/recu"; else command sleep 0.05; fi; done) \
		< /dev/null > /dev/null 2>&1 &
	LECTEUR=$!
}
file_ztmetro() { mkdir -p "$Z/run/user/1000"; mkfifo "$Z/run/user/1000/ztmetro.ctl"; lecteur; }
# fin_lecteur : la boucle ET son cat (bloqué sur la FIFO), sinon il survit
fin_lecteur() {
	[ -n "$LECTEUR" ] || return 0
	kill -STOP "$LECTEUR" 2>/dev/null
	pkill -P "$LECTEUR" 2>/dev/null
	kill "$LECTEUR" 2>/dev/null; kill -CONT "$LECTEUR" 2>/dev/null
	wait "$LECTEUR" 2>/dev/null
	LECTEUR=
}
trap 'fin_lecteur; rm -rf "${T:?}"' EXIT
notes() {	# notes : les deux textes du script (titre, suivant)
	bash -c 'eval "$(grep -E "^(NOTE_TITRE|NOTE_SUIVANT)=" "$1")"; printf "%s\n%s\n" "$NOTE_TITRE" "$NOTE_SUIVANT"' _ "$ZG"
}
attendu_note() { echo "notify $(notes | sed -n 1p)|$(notes | sed -n 2p)"; }
neuf; : > "$Z/conf/gpu.on"; echo "2026-12-04 05:54:48" > "$Z/etat/bloque"; zg charger
[ -z "$(appels)" ] && [ -e "$Z/run/zgpu-b1lte.bloque" ] &&
	grep -q "^<3>zgpu-b1lte: ALERTE : NON chargé : bloqué depuis 2026-12-04 05:54:48 : interface en rendu logiciel ; pour réessayer : menu marche/arrêt, volet tenu 3 s puis tiré vers le bas (ou sudo rm $Z/etat/bloque, puis redémarrer)$" "$Z/kmsg" &&
	pass "charger, bloqué : rien chargé, /run/zgpu-b1lte.bloque, alerte <3> avec la reprise (menu, ou sudo rm …)" || fail "alerte : $(cat "$Z/kmsg" 2>/dev/null)"
file_ztmetro; zg interface-atteinte; fin_lecteur
[ ! -s "$Z/recu" ] && [ -e "$Z/etat/bloque" ] && [ -z "$(appels)" ] && [ "$(cat "$Z/code")" = 0 ] &&
	pass "interface-atteinte, GPU retenu : rien envoyé d'ici (zgardes-avertir-b1lte le dit), bloque gardé" || fail "retenu : « $(cat "$Z/recu") » $(cat "$Z/sortie")"
neuf; echo x > "$Z/etat/bloque"; zg charger
[ ! -e "$Z/run/zgpu-b1lte.bloque" ] && pass "simulation (aucun gpu.on), bloque présent : GPU pas « retenu » (aucune notification)" || fail "simulation : $(ls "$Z/run")"
neuf; echo "console=tty0 zboot.gpu=off" > "$Z/cmdline"; : > "$Z/conf/gpu.on"; echo x > "$Z/etat/bloque"; zg charger
[ ! -e "$Z/run/zgpu-b1lte.bloque" ] && pass "zboot.gpu=off, bloque présent : GPU pas « retenu »" || fail "off : $(ls "$Z/run")"
neuf; reel_lie; noeud_rendu; faux_ztmetro 812 1000; file_ztmetro; zg interface-atteinte; fin_lecteur
[ ! -s "$Z/recu" ] && [ -e "$Z/etat/echecs" ] && pass "interface non validée, 1er échec : aucune notification" || fail "1er : « $(cat "$Z/recu") »"
neuf; reel_lie; noeud_rendu; faux_ztmetro 812 1000; echo 1 > "$Z/etat/echecs"; file_ztmetro; zg interface-atteinte; fin_lecteur
[ "$(cat "$Z/recu")" = "$(attendu_note)" ] && [ -e "$Z/etat/bloque" ] &&
	grep -q "^<3>zgpu-b1lte: ALERTE : interface non validée après 8 s, 2e échec de suite : .*volet tenu 3 s puis tiré vers le bas (ou sudo rm $Z/etat/bloque, puis redémarrer)$" "$Z/kmsg" &&
	grep -q "^zgpu-b1lte: avertissement montré dans ztMETRO (1 session(s)) : GPU not loaded$" "$Z/kmsg" &&
	pass "interface non validée, 2e de suite : bloque, alerte et notification « dès le prochain démarrage », compte rendu dans dmesg" || fail "non validée : « $(cat "$Z/recu") » $(cat "$Z/sortie")"
neuf; reel_lie; noeud_rendu; faux_ztmetro 812 1000 renderD128; file_ztmetro; zg interface-atteinte; fin_lecteur
[ ! -s "$Z/recu" ] && [ ! -e "$Z/etat/bloque" ] && pass "interface sur le GPU (vraie FIFO) : aucune notification" || fail "succès : $(cat "$Z/recu")"
# longueurs (ztmetro.c : title[48], text[200]) et traduction (0006 ou 0033)
P6=devices/samsung-beyond1lte/patches/ztmetro/0006-finitions.patch
P33=devices/samsung-beyond1lte/patches/ztmetro/0033-reprise-des-gardes.patch
lg_ok=1; i=0
while IFS= read -r l; do
	i=$((i + 1)); n=$(printf '%s' "$l" | wc -c)
	{ [ "$i" = 1 ] && [ "$n" -le 47 ]; } || { [ "$i" -gt 1 ] && [ "$n" -le 199 ]; } || lg_ok=
	cat "$P6" "$P33" | grep -qF "+{ \"$l\", \"" || lg_ok=
done < <(notes)
[ "$i" = 2 ] && [ -n "$lg_ok" ] && pass "titre <= 47 octets, texte <= 199, traduits (0006 ou 0033)" || fail "longueurs ou traductions des notifications"
grep -q 'NOTE_BLOQUE\|bloque_ce_demarrage\|^avertir()' "$ZG" && fail "reste de l'avertissement d'avant la 0.5" || pass "plus d'avertissement « GPU retenu » ici (zgardes-b1lte)"
ECR=$((ECR + $(ecritures)))

echo "--- veille : chaleur du G3D"
neuf; TOURS=3 zg veille
grep -q "veille (simulation) : g3d 156 MHz ; 156 MHz à 65 C, retour sous 60 C ; maintenant 41 C" "$Z/sortie" && [ "$(cat "$Z/code")" = 0 ] &&
	pass "valeurs de G2-T : 41 C (bloc SUB, sa calibration)" || fail "G2-T : $(cat "$Z/sortie")"
! grep -q "demandé" "$Z/sortie" && pass "au repos : aucune décision" || fail "repos : $(cat "$Z/sortie")"
! grep -q 'DEVMEM 0x1009' "$Z/devmem.log" && grep -q 'DEVMEM 0x100a0088' "$Z/devmem.log" && pass "lit le bloc SUB 0x100A0000, jamais le TOP 0x10090000" || fail "blocs lus"
ECR=$((ECR + $(ecritures)))
neuf; tour_mem 1 0x0145012B; tour_mem 2 0x0145012B; tour_mem 3 0x0143012B; tour_mem 4 0x012C012B; TOURS=5 zg veille
[ "$(grep -c "demandé" "$Z/sortie")" = 2 ] && grep -q "G3D 65 C >= 65 : g3d 156 MHz demandé ; publié pour zgov-b1lte, aucune requête à l'APM d'ici" "$Z/sortie" &&
	grep -q "G3D 41 C < 60 : g3d 156 MHz demandé" "$Z/sortie" && ! grep -q "G3D 63 C" "$Z/sortie" &&
	pass "41, 65, 65, 63, 41 C : descente à 65 C (une fois), rien à 63 (hystérésis), retour sous 60" || fail "palier : $(cat "$Z/sortie")"
ECR=$((ECR + $(ecritures)))
neuf; tour_mem 1 0x0144012B; TOURS=2 zg veille
! grep -q "demandé" "$Z/sortie" && pass "64 C : pas encore" || fail "64 : $(cat "$Z/sortie")"
neuf; tour_mem 1 0x0145012B; tour_mem 2 0x0145012B; TOURS=3 zg veille 572 65 60
grep -q "G3D 65 C >= 65 : g3d 156 MHz demandé" "$Z/sortie" && grep -q "veille (simulation) : g3d 572 MHz" "$Z/sortie" &&
	pass "niveau 572 donné : descente à 156 annoncée (toujours en simulation)" || fail "572 : $(cat "$Z/sortie")"
# 2026-12-03 (DVFS, voie A) : la fréquence voulue est publiée pour zgov-b1lte
[ "$(cat "$Z/run/zgpu-b1lte.g3d" 2>/dev/null)" = 156 ] && [ ! -e "$Z/run/zgpu-b1lte.g3d.tmp" ] &&
	pass "publiée pour zgov-b1lte : 156 après la descente (run/zgpu-b1lte.g3d)" || fail "publication : $(cat "$Z/run/zgpu-b1lte.g3d" 2>&1)"
neuf; TOURS=1 zg veille 572 65 60
[ "$(cat "$Z/run/zgpu-b1lte.g3d" 2>/dev/null)" = 572 ] && pass "publiée au départ de la veille : 572" || fail "départ : $(cat "$Z/run/zgpu-b1lte.g3d" 2>&1)"
neuf; tour_mem 1 0x0154012B; tour_mem 2 0x0154012B; tour_mem 3 0x0154012B; TOURS=4 zg veille
[ "$(grep -c "seuil d'arrêt des essais" "$Z/sortie")" = 1 ] && grep -q "G3D 80 C >= 80" "$Z/sortie" &&
	pass "80 C : seuil d'arrêt des essais signalé une fois" || fail "80 : $(cat "$Z/sortie")"
ECR=$((ECR + $(ecritures)))
neuf; sed -i 's/^0x10022048 .*/0x10022048 0x00000000/' "$Z/mem"; TOURS=3 zg veille
grep -q "G3D non surveillé" "$Z/sortie" && [ "$(cat "$Z/code")" = 0 ] && ! grep -q 'DEVMEM 0x100a' "$Z/devmem.log" &&
	pass "portes TMU différentes : G3D non surveillé, aucune lecture du bloc SUB" || fail "portes : $(cat "$Z/sortie")"
neuf; echo "console=tty0 zboot.gpu=off" > "$Z/cmdline"; zg veille
[ ! -s "$Z/devmem.log" ] && grep -q "pas de veille" "$Z/sortie" && pass "zboot.gpu=off : pas de veille, aucune lecture" || fail "off : $(cat "$Z/sortie")"
neuf; zg veille 156 60 65
[ "$(cat "$Z/code")" = 2 ] && grep -q "seuils illisibles" "$Z/sortie" && pass "retour >= chaud : refusé (code 2)" || fail "seuils : $(cat "$Z/sortie")"
neuf; zg veille 156 '6;5' 60
[ "$(cat "$Z/code")" = 2 ] && pass "seuil « 6;5 » : refusé" || fail "seuil 6;5"

echo "--- etat (marche G2, lectures seules)"
neuf; zg etat
grep -q "L1 PMU G3D (0x15862104) = 0x00000001 : domaine allumé" "$Z/sortie" &&
	grep -q "L2 PLL_G3D (0x1a240140) = 0x80600412 : M=96 P=4 S=2, 156 MHz" "$Z/sortie" &&
	grep -q "L3 GPU_ID = 0x72110000 ; SHADER_PRESENT_LO = 0x00770077" "$Z/sortie" && grep -q "L4 G3D (bloc 0x100A0000) : 41 C" "$Z/sortie" &&
	pass "L1 allumé, L2 156 MHz, L3 0x72110000, L4 41 C" || fail "etat : $(cat "$Z/sortie")"
ECR=$((ECR + $(ecritures)))
neuf; sed -i 's/^0x15862104 .*/0x15862104 0x00000000/' "$Z/mem"; zg etat
grep -q "domaine ÉTEINT" "$Z/sortie" && grep -q "L3 sautée" "$Z/sortie" && ! grep -q 'DEVMEM 0x185' "$Z/devmem.log" &&
	pass "domaine G3D éteint : aucune lecture du GPU (le SoC se figerait)" || fail "pmu 0 : $(cat "$Z/sortie")"
neuf; zg
[ "$(cat "$Z/code")" = 2 ] && grep -q "usage" "$Z/sortie" && pass "sans argument : usage, code 2" || fail "usage"

echo "--- écritures"
[ "$ECR" = 0 ] && pass "aucune écriture devmem dans aucun cas" || fail "$ECR écriture(s) devmem"
bash -n "$ZG" && pass "zgpu-b1lte : syntaxe" || fail "syntaxe"

echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]

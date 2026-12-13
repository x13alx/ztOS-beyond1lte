#!/bin/bash
# repos.sh : l'essai de l'état de repos C2 (module zrepos-b1lte) en un coup,
# avec un relevé AVANT et APRÈS. Écrit pour ztOS beyond1lte par x13alx, avec
# Claude (Anthropic), 2026-12-06, branche repos-051. Plan et attendus :
# docs/etudes/etude-repos.md, section 5 (elle fait foi en cas d'écart).
#
# Sur le téléphone, utilisateur ordinaire, dans le Terminal de ztMETRO, câble
# DÉBRANCHÉ (sudo demandé au début) :
#   bash repos.sh [MASQUE]      -> ~/repos.txt
# MASQUE : 0x04 (défaut, marche R3 : cœur 2 seul), 0x0c (R4), puis 0x0e,
# 0x3e, 0xfe (R5), une marche par essai. Jamais le cœur 0 (il porte la
# minuterie de diffusion). DUREE=SECONDES (défaut 600, de 60 à 7200) : durée
# de chaque relevé.
#
# Préalables : le BOOT d'essai unique (zboot.essai=051) démarré ; dans
# ~/repos-essai, par la voie W : zrepos-b1lte.ko, kernel.release,
# boot.sha256 et SHA256SUMS de OUT/b1lte-root-05-repos.essai ; batterie
# entre 40 et 80 %.
#
# Déroulé :
#   0. contrôles (lecture) : BOOT d'essai unique et séance « repos », module et empreintes,
#      version du noyau, câble, batterie, chien de garde, aucun pilote
#      cpuidle chargé ;
#   1. R1, LECTURE SEULE (devmem à deux arguments) : la porte du MCT
#      d'abord (arrêt si elle est fermée), le MCT, la PMU, le BID ;
#   2. AVANT : le module en dry=1 (aucune écriture matérielle : il lit, et
#      journalise les écritures qu'il ferait ; ses deux états sont WFI, le
#      second, « C2-sim », là où le gouverneur choisirait C2), écran éteint,
#      DUREE s : états cpuidle, temps passé, current_now, réveils ; rmmod ;
#   3. ÉCRITURE (règle 11) : la liste, puis « oui » tapé par x13alx ; le module
#      en dry=0 sur MASQUE (C2 réel), écran éteint, DUREE s, le même relevé,
#      les compteurs du module, la comparaison AVANT / APRÈS.
# Retour : un redémarrage (sudo reboot). Le module en dry=0 ne se retire
# pas : le MCT reste la minuterie de diffusion. Il n'est chargé au démarrage
# par rien.
#
# Au premier écart : ligne « ARRET … », rien d'autre n'est fait. Le fichier se
# termine TOUJOURS par la ligne FIN ; sans elle, le script n'est pas allé au
# bout (téléphone figé : le chien de garde redémarre en 30 s environ).
# Aucun identifiant n'est lu ni écrit (règle 3).

# Fonctions rejouées telles quelles par scripts/test-repos-b1lte.sh.
# >>> repos-choix
# choix_masque MASQUE : affiche le masque (défaut 0x04) s'il est l'une des
# marches R3 à R5 ; code 1 sinon.
choix_masque() {
	case ${1:-0x04} in
	0x04|0x0c|0x0e|0x3e|0xfe) echo "${1:-0x04}" ;;
	*) echo "masque « ${1:0:20} » refuse : 0x04 (R3), 0x0c (R4), 0x0e, 0x3e ou 0xfe (R5)" >&2; return 1 ;;
	esac
}
# choix_duree SECONDES : affiche la durée (défaut 600) si c'est un entier de
# 60 à 7200 ; code 1 sinon.
choix_duree() {
	local d=${1:-600}
	[[ $d =~ ^[1-9][0-9]{1,3}$ ]] && [ "$d" -ge 60 ] && [ "$d" -le 7200 ] ||
		{ echo "DUREE « ${d:0:20} » refusee : un entier de 60 a 7200 (secondes)" >&2; return 1; }
	echo "$d"
}
# porte_mct VALEUR : 1 si la porte du MCT (CMU_PERIS 0x1002202c) laisse passer
# l'horloge, 0 sinon, comme ra_get_gate de Samsung : MANUAL (bit 20) ?
# CG_VAL (bit 21) : non ENABLE_AUTOMATIC_CLKGATING (bit 28).
porte_mct() {
	local v=$(($1))
	if [ $(((v >> 20) & 1)) = 1 ]; then echo $(((v >> 21) & 1)); else echo $((((v >> 28) & 1) ^ 1)); fi
}
# <<< repos-choix

MASQUE=$(choix_masque "${1:-}") || exit 2
DUREE=$(choix_duree "${DUREE:-}") || exit 2
ESSAI=$HOME/repos-essai
KO=$ESSAI/zrepos-b1lte.ko
P=/sys/module/zrepos_b1lte/parameters
SORTIE=$HOME/repos.txt
T=$(mktemp -d) || exit 2
ARRETS=0
KREL=$(uname -r)

sudo -v || { echo "sudo refuse : rien n'est fait" >&2; exit 2; }
# le tee dans sa propre session (setsid) : ni Ctrl+C ni la fermeture du
# Terminal ne l'atteignent, le résultat arrive toujours au fichier (un trap ''
# dans la substitution ne tient pas à l'exec : vérifié le 2026-12-11)
exec > >(exec setsid tee "$SORTIE") 2>&1
# sudo reste ouvert pendant les relevés (jusqu'à 2 x 7200 s)
( while sleep 60; do sudo -n -v 2>/dev/null; done ) &
GARDE_SUDO=$!

# CONFORME seulement si la dernière ligne utile est atteinte (FINI=1) ; un
# signal ou une sortie avant : INTERROMPU (2026-12-11)
FINI=0 SIGNAL=''
fin() {
	local rc=$? r
	kill "$GARDE_SUDO" 2>/dev/null
	rm -rf "${T:?}"
	if [ -n "$SIGNAL" ]; then echo "interrompu : signal $SIGNAL"; r=INTERROMPU
	elif [ "$ARRETS" != 0 ]; then r=ARRET
	elif [ "$FINI" = 1 ]; then r=CONFORME
	else echo "interrompu : sortie avant la fin (code $rc)"; r=INTERROMPU; fi
	echo "== resultat : $r"
	echo FIN
	sync
}
trap fin EXIT
trap 'SIGNAL=INT; exit 130' INT
trap 'SIGNAL=TERM; exit 143' TERM
trap 'SIGNAL=HUP; exit 129' HUP
section() { echo; echo "== $*"; sync; }
stop() { echo "ARRET $*"; ARRETS=1; exit 1; }
accord() {
	echo "== ACCORD DEMANDE : $*"
	printf '\nTaper oui pour faire ces ecritures (autre chose : arret, rien ecrit) : ' > /dev/tty
	local r
	read -r r < /dev/tty
	echo "reponse : $r"
	# ni oui, ni non, ni vide (une faute de frappe) : la question une seconde fois
	case $r in oui | non | '') ;; *) printf 'Ni oui ni non. Taper oui ou non : ' > /dev/tty; read -r r < /dev/tty; echo "reponse (2e) : $r" ;; esac
	[ "$r" = oui ] || stop "accord non donne : rien n'est ecrit"
}
lis() { sudo devmem "$1" 32; }	# devmem à deux arguments : lecture seule
# >>> repos-mct
# mesure_mct : la fréquence du MCT (G_CNT_L 0x10040100, lecture seule), trois
# fois ; affiche chaque mesure, puis « mediane HZ ». Le temps entre les deux
# lectures est MESURÉ (horloge monotone), chaque lecture horodatée avant et
# après, milieu retenu : « sleep 1 » dure plus d'une seconde sur un téléphone
# chargé (28,07 MHz « lus » après la décharge accélérée, 2026-12-07 : 1,08 s).
# L'incertitude d'une mesure est la demi-durée des deux lectures sur
# l'intervalle ; elle est affichée.
mesure_mct() {
	python3 -I -c '
import subprocess, time
def lis():
    t1 = time.monotonic_ns()
    v = int(subprocess.run(["sudo", "devmem", "0x10040100", "32"], capture_output=True, text=True, check=True).stdout.strip(), 16)
    return v, t1, time.monotonic_ns()
m = []
for i in range(3):
    a, t1, t2 = lis()
    time.sleep(1)
    b, t3, t4 = lis()
    dt = ((t3 + t4) - (t1 + t2)) / 2
    hz = ((b - a) & 0xffffffff) * 1e9 / dt
    m.append(hz)
    print("MCT G_CNT_L : 0x%08x puis 0x%08x en %.4f s : %d Hz (incertitude %.2f %%)" % (a, b, dt / 1e9, hz, 100 * ((t2 - t1) + (t4 - t3)) / 2 / dt))
print("mediane %d" % sorted(m)[1])
'
}
# <<< repos-mct
# >>> repos-retours
# juge_retours RETOURS DERNIER ENTREES : les entrées en C2 que le micrologiciel
# a rendues au lieu d'éteindre le cœur. Ce n'est pas un défaut en soi : une
# interruption arrivée entre la décision et l'extinction annule l'entrée, et
# Samsung compte ces cas à part (« cancel », profiler.c l.31-32, 107-108 ;
# exynos_cpu_pm_exit(cpu, fail), cpuidle-exynos64.c l.74). Sur le téléphone
# (2026-12-07) : 172 sur 25156 entrées (0,7 %), valeur rendue 0xC4000001
# (-1006632959), l'identifiant de CPU_SUSPEND laissé tel quel dans x0.
# Toléré : cette valeur-là seulement, et 5 % des entrées au plus. Au-delà, ou
# avec une autre valeur (un refus : -1 à -9 pour PSCI), c'est un écart.
# Affiche le jugement ; code 1 si c'est un écart.
juge_retours() {
	local r=$1 d=$2 e=$3
	[ "$r" != 0 ] || { echo "c2_returned=0"; return 0; }
	[ "$d" = -1006632959 ] || { echo "c2_returned=$r, derniere valeur rendue $d (pas 0xC4000001 : un refus du micrologiciel ?)"; return 1; }
	[ "${e:-0}" -gt 0 ] || { echo "c2_returned=$r pour aucune entree en C2"; return 1; }
	if [ $((r * 100)) -le $((e * 5)) ]; then
		echo "c2_returned=$r sur $e entrees ($((r * 1000 / e)) pour mille, 0xC4000001) : entrees annulees par une interruption en attente, tolere jusqu'a 5 %"
	else
		echo "c2_returned=$r sur $e entrees ($((r * 100 / e)) %, plus de 5 %)"; return 1
	fi
}
# <<< repos-retours
journal() { sudo dmesg | grep 'zrepos:' | tail -n "${1:-80}"; }

# etats FICHIER : une ligne par CPU et par état : cpu état nom usage temps(µs)
etats() {
	local d s
	: > "$1"
	for d in /sys/devices/system/cpu/cpu[0-7]; do
		for s in "$d"/cpuidle/state*; do
			[ -d "$s" ] || continue
			echo "${d##*/} ${s##*/} $(cat "$s/name") $(cat "$s/usage") $(cat "$s/time")" >> "$1"
		done
	done
}

# mesure NOM : relevé de DUREE secondes, écran éteint ; écrit $T/NOM.bilan
mesure() {
	local n=$1 i=0 c
	section "$n : releve de $DUREE s, ecran eteint"
	echo "Eteindre l'ecran MAINTENANT (bouton marche) et ne plus toucher le telephone."
	echo "Le releve commence dans 20 s ; fin vers $(date -d "@$(($(date +%s) + 20 + DUREE))" +%T)."
	sync
	sleep 20
	echo "debut $(date +%T) ; batterie $(cat /run/zbatt/capacity) % ; $(cat /run/zbatt/status)"
	etats "$T/$n.e1"
	cat /proc/interrupts > "$T/$n.i1"
	grep '^cpu[0-7] ' /proc/stat > "$T/$n.s1"
	: > "$T/$n.c"
	while [ $i -lt "$DUREE" ]; do
		sleep 10
		i=$((i + 10))
		c=$(cat /run/zbatt/current_now 2>/dev/null)
		[ -n "$c" ] && echo "$c" >> "$T/$n.c"
		[ "$(cat /run/zbatt/online 2>/dev/null)" = 0 ] || stop "$n : cable branche pendant le releve"
	done
	etats "$T/$n.e2"
	cat /proc/interrupts > "$T/$n.i2"
	grep '^cpu[0-7] ' /proc/stat > "$T/$n.s2"
	echo "fin $(date +%T) ; batterie $(cat /run/zbatt/capacity) % ; $(cat /run/zbatt/status)"

	echo "-- etats cpuidle (par CPU : entrees, entrees/s, temps en s, % du releve)"
	if [ -s "$T/$n.e2" ]; then
		awk -v d="$DUREE" 'NR == FNR { u[$1" "$2] = $4; t[$1" "$2] = $5; next }
			{ k = $1" "$2; du = $4 - u[k]; dt = ($5 - t[k]) / 1e6
			  printf "%s %s %-7s %9d %8.1f/s %8.1f s %5.1f %%\n", $1, $2, $3, du, du / d, dt, 100 * dt / d }' \
			"$T/$n.e1" "$T/$n.e2" | tee "$T/$n.etats"
	else
		echo "(aucun etat cpuidle)"
	fi
	echo "-- temps inactif par CPU (/proc/stat)"
	awk 'NR == FNR { for (i = 2; i <= 11; i++) a[$1, i] = $i; next }
		{ tot = 0; for (i = 2; i <= 11; i++) tot += $i - a[$1, i]
		  printf "%s inactif %5.1f %%\n", $1, tot ? 100 * ($5 - a[$1, 5]) / tot : 0 }' "$T/$n.s1" "$T/$n.s2"
	echo "-- reveils (/proc/interrupts) : total par seconde, par CPU, 12 premieres sources"
	awk -v d="$DUREE" 'NR == 1 && FNR == 1 { next } NR == FNR { for (i = 2; i <= 9; i++) a[$1, i] = $i; next }
		FNR == 1 { next }
		{ s = 0; for (i = 2; i <= 9; i++) { x = $i - a[$1, i]; if ($i ~ /^[0-9]+$/) { s += x; c[i] += x } }
		  if (s > 0) printf "%10.1f/s %s %s\n", s / d, $1, $NF > "/dev/stderr"; tot += s }
		END { printf "total %.1f/s ;", tot / d; for (i = 2; i <= 9; i++) printf " cpu%d %.1f/s", i - 2, c[i] / d; printf "\n" }' \
		"$T/$n.i1" "$T/$n.i2" 2> "$T/$n.sources" | tee "$T/$n.reveils"
	sort -rn "$T/$n.sources" | head -n 12
	echo "-- current_now ($(wc -l < "$T/$n.c") mesures, une toutes les 10 s ; uA, negatif en decharge)"
	awk '{ s += $1; if (NR == 1 || $1 < mi) mi = $1; if (NR == 1 || $1 > ma) ma = $1 }
		END { if (NR) printf "moyenne %d uA (%.0f mA) ; min %d ; max %d\n", s / NR, s / NR / 1000, mi, ma }' "$T/$n.c" |
		tee "$T/$n.courant"
	echo "dernier « wdt: alive » : $(sudo dmesg | grep 'wdt: alive' | tail -n 1)"
	sync
}

section "0 : controles (lecture)"
echo "masque $MASQUE ; duree $DUREE s ; noyau $KREL $(uname -v | cut -d' ' -f1)"
# kernel.release ne distingue pas les BOOT (même version) : on vérifie le repère
# du BOOT d'essai unique, puis on prend la séance de ce démarrage.
grep -qw 'zboot\.essai=051' /proc/cmdline || stop "zboot.essai=051 absent : ce n'est pas le BOOT d'essai unique"
sh /usr/local/sbin/zseance-b1lte prendre repos || stop "seance refusee"
cd "$ESSAI" 2>/dev/null || stop "$ESSAI absent (voie W)"
ls -l
sha256sum SHA256SUMS
L=$(sed -n 's/^[0-9a-f]\{64\}  \([A-Za-z0-9_.-]*\)$/\1/p' SHA256SUMS | LC_ALL=C sort | tr '\n' ' ')
[ "$L" = "boot.sha256 kernel.release zrepos-b1lte.ko " ] || stop "SHA256SUMS ne nomme pas exactement boot.sha256, kernel.release, zrepos-b1lte.ko : $L"
sha256sum -c SHA256SUMS || stop "empreinte fausse"
[ "$(cat kernel.release)" = "$KREL" ] || stop "kernel.release $(cat kernel.release), pas $KREL : ce n'est pas le BOOT d'essai"
v=$(modinfo -F vermagic "$KO" | cut -d' ' -f1)
[ "$v" = "$KREL" ] || stop "zrepos-b1lte.ko : vermagic $v, pas $KREL"
modinfo -F parm "$KO"
modinfo -F parm "$KO" | grep -q '^dry:1 (default): ' || stop "le module n'a pas dry=1 par defaut"
lsmod | grep -q '^zrepos_b1lte ' && stop "zrepos_b1lte deja charge : redemarrer d'abord"
[ -e /sys/devices/system/cpu/cpu1/cpuidle ] && stop "un pilote cpuidle est deja la : $(cat /sys/devices/system/cpu/cpuidle/current_driver 2>&1)"
echo "cpuidle : $(cat /sys/devices/system/cpu/cpuidle/current_driver 2>&1) ; diffusion : $(cat /sys/devices/system/clockevents/broadcast/current_device 2>&1)"
[ -e /run/zboot.nopet ] && stop "/run/zboot.nopet present : le chien de garde n'est plus relance"
# wdt-pet le dit une fois par minute (12 relances de 5 s) : juste après un
# démarrage, la première ligne n'est pas encore là (fausse alerte du
# 2026-12-07, 60 s après le démarrage) : attendue jusqu'à 120 s de marche
# >>> repos-wdt
wdt_vu() {
	local dit=''
	while ! sudo dmesg | grep -q 'wdt: alive'; do
		[ "$(cut -d. -f1 "${REPOS_UPTIME:-/proc/uptime}")" -lt 120 ] || return 1
		[ -n "$dit" ] || { echo "(j'attends le premier « wdt: alive », jusqu'a 120 s apres le demarrage)"; dit=1; }
		sleep "${REPOS_PAS:-5}"
	done
}
# <<< repos-wdt
wdt_vu || stop "aucun « wdt: alive » 120 s apres le demarrage : wdt-pet ne tourne pas"
[ "$(cat /run/zbatt/online 2>/dev/null)" = 0 ] || stop "cable branche (/run/zbatt/online) : le debrancher"
cap=$(cat /run/zbatt/capacity 2>/dev/null)
[ -n "$cap" ] && [ "$cap" -ge 40 ] && [ "$cap" -le 80 ] || stop "batterie a « $cap » %, hors de 40 a 80 %"
echo "batterie $cap % ; $(cat /run/zbatt/status) ; charge $(cut -d' ' -f1-3 /proc/loadavg)"

section "1 : R1, lectures seules (devmem a deux arguments)"
g=$(lis 0x1002202c) || stop "devmem illisible"
echo "porte du MCT 0x1002202c = $g"
[ "$(porte_mct "$g")" = 1 ] || stop "porte du MCT fermee ($g) : rien de plus n'est lu"
tc=$(lis 0x10040240); echo "MCT G_TCON 0x10040240 = $tc"
[ $(((tc >> 8) & 1)) = 1 ] || stop "MCT arrete (G_TCON bit 8 a 0) : le module ne le demarre jamais"
m=$(mesure_mct) || stop "mesure du MCT impossible"
echo "$m"
hz=$(sed -n 's/^mediane \([0-9]*\)$/\1/p' <<<"$m")
# 26 MHz ± 2 % : un quartz tient mieux que 0,01 % ; la marge couvre la seule
# incertitude des lectures (deux devmem d'une vingtaine de ms sur 1 s), sur la
# médiane de trois. Le module, lui, refuse hors de 25 à 27 MHz.
[ -n "$hz" ] && [ "$hz" -ge 25480000 ] && [ "$hz" -le 26520000 ] || stop "MCT a « $hz » Hz (mediane de trois), pas 26 MHz a 2 % pres"
echo "MCT : $hz Hz (mediane de trois, 26 MHz attendus)"
ie=(0x15861044 0x158610c4 0x15861144 0x158611c4 0x15861344 0x158613c4 0x15861544 0x158615c4)
st=(0x15861004 0x15861084 0x15861104 0x15861184 0x15861304 0x15861384 0x15861504 0x15861584)
for c in 0 1 2 3 4 5 6 7; do
	inf=$(lis $((0x15860860 + 4 * c))); en=$(lis "${ie[$c]}"); s=$(lis "${st[$c]}")
	echo "coeur $c : CPU_INFORM $inf ; INT_EN $en ; STATUS $s"
	[ $((inf)) = 0 ] || stop "CPU_INFORM du coeur $c a $inf, 0 attendu"
	[ $(((en >> 3) & 1)) = 0 ] || stop "INT_EN du coeur $c : bit 3 a 1, 0 attendu"
done
p1=$(lis 0x15870108); e2=$(lis 0x15870200); p2=$(lis 0x15870208)
echo "BID GRP1_PEND $p1 ; GRP2_ENABLE $e2 ; GRP2_PEND $p2"
[ $((e2 & 0xff)) = 0 ] || stop "GRP2_ENABLE a $e2 : un coeur est deja arme"

section "2 : AVANT, module en dry=1 (aucune ecriture materielle)"
sudo insmod "$KO" cpus="$MASQUE" || stop "insmod dry=1 refuse"
J=$(journal); echo "$J"
grep -q "zrepos: dry=1: reads and simulation only, cpus=$MASQUE" <<<"$J" || stop "pas de « dry=1 » au journal"
grep -qE 'refused|NOT THE SAME|CLOSED|NOT COUNTING' <<<"$J" && stop "le module signale un ecart (refused, NOT THE SAME, CLOSED ou NOT COUNTING)"
for c in 1 2 3 4 5 6 7; do
	[ $(((MASQUE >> c) & 1)) = 1 ] || continue
	grep -q "zrepos: sim core $c : core_on" <<<"$J" || stop "simulation du coeur $c absente"
	[ "$(cat /sys/devices/system/cpu/cpu$c/cpuidle/state1/name 2>&1)" = C2-sim ] || stop "cpu$c : pas d'etat C2-sim"
done
echo "refus=$(cat $P/refus) ; mct_hz=$(cat $P/mct_hz)"
[ "$(cat $P/refus)" = 0 ] || stop "refus=$(cat $P/refus) au chargement"
mesure AVANT
sudo rmmod zrepos_b1lte || stop "rmmod en dry=1 refuse"
[ -e /sys/devices/system/cpu/cpu1/cpuidle ] && stop "etats cpuidle encore la apres rmmod"
echo "module retire ; cpuidle : $(cat /sys/devices/system/cpu/cpuidle/current_driver 2>&1)"

section "3 : APRES, C2 reel sur $MASQUE (ECRITURES)"
ks=$(sudo awk '$3 == "cpu_suspend" { print $1 }' /proc/kallsyms)
kr=$(sudo awk '$3 == "cpu_resume" { print $1 }' /proc/kallsyms)
echo "cpu_suspend $ks ; cpu_resume $kr"
[[ $ks =~ ^[0-9a-f]{16}$ ]] && [[ $kr =~ ^[0-9a-f]{16}$ ]] && [ $((0x$ks)) != 0 ] && [ $((0x$kr)) != 0 ] ||
	stop "adresses de cpu_suspend ou de cpu_resume absentes, doubles ou nulles"
cl=""
for c in 1 2 3 4 5 6 7; do [ $(((MASQUE >> c) & 1)) = 1 ] && cl="$cl $c"; done
accord "C2 reel sur les coeurs$cl (insmod dry=0 cpus=$MASQUE). Ecritures, a chaque entree et sortie de C2 de ces coeurs : PMU CPU_INFORM 0x15860860+4c et INT_EN bit 3, BID 0x15870200 (GRP2_ENABLE), 0x1587010c et 0x1587020c (effacement des attentes) ; MCT 0x10040200, 0x10040204, 0x10040240, 0x10040244, 0x10040248, 0x1004024c (minuterie de diffusion). Retour : redemarrage seulement."
sudo insmod "$KO" dry=0 cpus="$MASQUE" suspend_enter="0x$ks" resume="0x$kr" || stop "insmod dry=0 refuse"
J=$(journal 40); echo "$J"
grep -q 'zrepos: MCT G0 is the broadcast timer' <<<"$J" || stop "le MCT n'est pas la minuterie de diffusion"
grep -q 'no C2' <<<"$J" && stop "le module dit « no C2 »"
echo "diffusion : $(cat /sys/devices/system/clockevents/broadcast/current_device 2>&1)"
for c in $cl; do
	[ "$(cat /sys/devices/system/cpu/cpu$c/cpuidle/state1/name 2>&1)" = C2 ] || stop "cpu$c : pas d'etat C2"
done
mesure APRES

section "4 : compteurs du module et comparaison"
for f in c2_returned c2_last_ret bid_lost bid_lost_bits mct_late_events mct_ecrit_mal refus mct_hz; do
	echo "$f=$(cat $P/$f)"
done
ECARTS=""
for f in bid_lost mct_late_events mct_ecrit_mal refus; do
	[ "$(cat $P/$f)" = 0 ] || ECARTS="$ECARTS $f=$(cat $P/$f)"
done
n=0; for c in $cl; do n=$((n + $(awk -v c="cpu$c" '$1 == c && $2 == "state1" { print $4 + 0 }' "$T/APRES.etats"))); done
j=$(juge_retours "$(cat $P/c2_returned)" "$(cat $P/c2_last_ret)" "$n") || ECARTS="$ECARTS c2_returned=$(cat $P/c2_returned)"
echo "$j"
for c in $cl; do
	u=$(awk -v c="cpu$c" '$1 == c && $2 == "state1" { print $4 }' "$T/APRES.etats")
	[ "${u:-0}" -gt 0 ] || ECARTS="$ECARTS cpu$c:C2=0"
done
echo "-- C2-sim (AVANT, ce qu'aurait ete C2) et C2 (APRES), par coeur"
for c in $cl; do
	echo "cpu$c : AVANT $(awk -v c="cpu$c" '$1 == c && $2 == "state1"' "$T/AVANT.etats") ; APRES $(awk -v c="cpu$c" '$1 == c && $2 == "state1"' "$T/APRES.etats")"
done
echo "-- courant : AVANT $(cat "$T/AVANT.courant") ; APRES $(cat "$T/APRES.courant")"
echo "-- reveils : AVANT $(cat "$T/AVANT.reveils") ; APRES $(cat "$T/APRES.reveils")"
echo "-- SSH n'existe pas dans ztOS : le Terminal a repondu jusqu'ici ; ecran, tactile : a noter par x13alx"
[ -z "$ECARTS" ] || stop "ecarts :$ECARTS (compteurs attendus a 0, sauf c2_returned juge ci-dessus ; C2 attendu sur chaque coeur du masque)"
echo "Retour : sudo reboot (le module ne se retire pas)."
FINI=1

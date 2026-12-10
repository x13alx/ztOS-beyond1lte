#!/bin/sh
# rtc.sh : la RTC du PMIC par le noyau (voie B, module zrtc-b1lte), sur le
# téléphone, BOOT d'essai RTC=1. Écrit pour ztOS beyond1lte le 2026-12-06
# (docs/etudes/etude-rtc.md 10, docs/etudes/etude-alarme.md A5, docs/procedures/procedure-rtc-b.md).
#
#   cd ~/rtc-essai && sudo sh rtc.sh              lire : lecture seule (L)
#   cd ~/rtc-essai && sudo sh rtc.sh sim          module en simulation (S)
#   cd ~/rtc-essai && sudo sh rtc.sh reel lecture R1 : lectures par l'ACPM
#   cd ~/rtc-essai && sudo sh rtc.sh reel rudr    R2 : + RUDR
#   cd ~/rtc-essai && sudo sh rtc.sh reel alarme  R3 : + alarme 0, interruption
#
# UN passage de module par démarrage : alarmtimer garde le module (pas de
# rmmod) ; entre deux, redémarrer. lire se fait à tout moment.
#
# Sortie : ~/rtc.txt (le précédent devient ~/rtc.txt.1), qui se termine par
# « == resultat : CONFORME » ou « ARRET », puis « FIN ». Au premier écart :
# ARRET, rien de plus.
#
# lire (L), LECTURE SEULE, rien d'écrit nulle part sauf le fichier de sortie
#   et une marque dans le journal du noyau : noyau, BOOT (nœud rtc@203c000),
#   /dev/rtc*, module, alarmtimer, zclock-b1lte (/run/zclock-b1lte et
#   « zacpm-b1lte rtc mode », sans accès), timesyncd, la broche gpa0-1 (CON,
#   DAT, PUD, DRV du banc gpa0, devmem à deux arguments : lecture), les
#   interruptions, le verrou de zacpm-b1lte.
# sim (S), AUCUNE écriture matérielle : insmod mode=dry (ni APM, ni PMIC, ni
#   broche) ; /dev/rtcN, heure, alarme simulée à +15 s par wakealarm.
# reel (R1 à R3), accord de x13alx à chaque passage, puis « oui » tapé sur
#   /dev/tty ; toute autre réponse arrête sans rien charger :
#   R1 lecture : insmod mode=read ; lectures par l'ACPM (SRAM, mailbox),
#      AUCUNE écriture dans le PMIC ; heure figée.
#   R2 rudr    : insmod mode=rudr ; RUDR (bit 0 de UPDATE, masqué) avant
#      chaque lecture ; deux lectures à 10 s.
#   R3 alarme  : insmod mode=alarme ; broche gpa0-1 en EINT (tirage 3,
#      force 3) ; alarme 0 à +30 s : A0SEC..A0YEAR et AUDR (deux fois,
#      rtc19.c:377-405), INT2M bit 2 et INTSRC_MASK bit 0 démasqués ;
#      interruption attendue ; puis alarme désarmée et masques remis.
#   ecrire_heure reste 0 : l'heure de la RTC n'est jamais écrite par le
#   module (zclock-b1lte s'en charge, T4).
#
# Variables d'ESSAI (scripts/test-rtc-b1lte.sh, sur le PC) : RTC_ESSAI=1
# (ni root, ni kmsg), RTC_SYS, RTC_PROC, RTC_RUN, RTC_DEVMEM, RTC_INSMOD,
# RTC_DMESG, RTC_DORT, RTC_OUI (la réponse), RTC_HOME, RTC_UNAME_R,
# RTC_SYSTEMCTL, RTC_TIMEDATECTL, RTC_ZACPM, RTC_DATE.
set -u
D=$(cd "$(dirname "$0")" && pwd)
ESSAI=${RTC_ESSAI:-0}
SYS=${RTC_SYS:-/sys}
PROC=${RTC_PROC:-/proc}
RUN=${RTC_RUN:-/run}
DEVMEM=${RTC_DEVMEM:-devmem}
INSMOD=${RTC_INSMOD:-insmod}
DMESG=${RTC_DMESG:-dmesg}
DORT=${RTC_DORT:-sleep}
SYSTEMCTL=${RTC_SYSTEMCTL:-systemctl}
TDC=${RTC_TIMEDATECTL:-timedatectl}
ZACPM=${RTC_ZACPM:-zacpm-b1lte}
DATE=${RTC_DATE:-date}
if [ -n "${RTC_HOME:-}" ]; then H=$RTC_HOME
elif [ -n "${SUDO_USER:-}" ]; then H=$(getent passwd "$SUDO_USER" | cut -d: -f6)
else H=$HOME; fi
PHASE=${1:-lire}
SOUS=${2:-}
case "$PHASE $SOUS" in
"lire " | "sim " | "reel lecture" | "reel rudr" | "reel alarme") ;;
*) echo "usage : sudo sh rtc.sh [lire | sim | reel lecture|rudr|alarme]" >&2; exit 2 ;;
esac
OUT=$H/rtc.txt
NOEUD=$PROC/device-tree/soc@0/rtc@203c000

# --- sortie : tout passe par masque() ---
masque() {
	sed -E -e '/[Ii][Mm][Ee][Ii]|[Ii][Mm][Ss][Ii]|[Ss][Ee][Rr][Ii][Aa][Ll]/d' \
		-e 's/[0-9]{12,}/[masque]/g' -e 's/([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}/[masque]/g'
}
dit() { printf '%s\n' "$*" | masque >> "$OUT.tmp"; }
NOK=0
ok() { NOK=$((NOK + 1)); dit "ok  $*"; }
fin() {	# fin CONFORME|ARRET
	dit "-- journal du noyau (zrtc, alarmtimer, rtc)"
	noyau | grep -E 'zrtc|alarmtimer|rtc' | masque >> "$OUT.tmp"
	dit "== $NOK ok"
	echo "== resultat : $1" >> "$OUT.tmp"
	echo FIN >> "$OUT.tmp"
	[ -f "$OUT" ] && mv -f "$OUT" "$OUT.1"
	mv -f "$OUT.tmp" "$OUT"; sync
	[ -n "${SUDO_USER:-}" ] && chown "$SUDO_USER" "$OUT" 2>/dev/null
	echo "rtc.sh $PHASE${SOUS:+ $SOUS} : $OUT ($1)"
	[ "$1" = CONFORME ]; exit $?
}
arret() { dit "ARRET $*"; fin ARRET; }
# messages du noyau depuis le début de ce passage (marque posée dans kmsg)
noyau() { $DMESG 2>/dev/null | sed -n "/rtc.sh: debut $DEBUT/,\$p"; }
lit() {	# lit ADRESSE : registre 32 bits, en lecture seulement (deux arguments)
	"$DEVMEM" "$1" 32 2>/dev/null | tr 'A-F' 'a-f'
}
# le /sys/class/rtc/rtcN de zrtc-b1lte, vide sinon
rtc_zrtc() {
	for r in "$SYS"/class/rtc/rtc*; do
		[ -f "$r/name" ] && grep -q 'zrtc-b1lte' "$r/name" && { echo "$r"; return 0; }
	done
	return 1
}
absolu() { [ "$1" -lt 0 ] && echo $((-$1)) || echo "$1"; }

[ "$ESSAI" = 1 ] || [ "$(id -u)" = 0 ] || { echo "rtc.sh : a lancer avec sudo" >&2; exit 1; }
: > "$OUT.tmp"
DEBUT=$($DATE +%s)
if [ "$ESSAI" = 1 ]; then echo "rtc.sh: debut $DEBUT" >> "${RTC_KMSG:-/dev/null}"
else echo "rtc.sh: debut $DEBUT" > /dev/kmsg; fi
dit "rtc.sh $PHASE${SOUS:+ $SOUS} $($DATE '+%Y-%m-%d %H:%M:%S')"

# --- contrôles communs ---
dit "-- controles"
[ -s "$D/SUMS" ] || arret "SUMS absent"
for f in rtc.sh zrtc-b1lte.ko kernel.release; do
	grep -q " $f\$" "$D/SUMS" || arret "SUMS ne nomme pas $f"
done
(cd "$D" && sha256sum -c --quiet SUMS) > /dev/null 2>&1 || arret "empreintes (SUMS) differentes"
ok "empreintes (SUMS) conformes"
k=${RTC_UNAME_R:-$(uname -r)}
dit "noyau : $k $(uname -v 2>/dev/null | cut -d' ' -f1)"
[ "$k" = "$(cat "$D/kernel.release")" ] || arret "noyau $k, module construit pour $(cat "$D/kernel.release")"
ok "module construit pour ce noyau"
s=$($SYSTEMCTL is-enabled suspend.target 2>/dev/null)
[ "$s" = masked ] || arret "suspend.target « $s » : la veille doit rester masquee"
ok "suspend.target masque"
[ -f "$NOEUD/compatible" ] || arret "pas de noeud rtc@203c000 : ce n'est pas le BOOT d'essai RTC=1"
c=$(tr '\0' ' ' < "$NOEUD/compatible")
[ "$c" = "ztos,beyond1lte-s2mps19-rtc " ] || arret "rtc@203c000 : compatible « $c »"
p=$(tr '\0' ' ' < "$NOEUD/pinctrl-names" 2>/dev/null)
[ "$p" = "zrtc-irq " ] || arret "rtc@203c000 : pinctrl-names « $p » (jamais default)"
ok "BOOT RTC=1 : noeud rtc@203c000, etat de broche zrtc-irq"

dit "-- etat"
R=$(rtc_zrtc)
for r in "$SYS"/class/rtc/rtc*; do
	[ -f "$r/name" ] && dit "$(basename "$r") : $(cat "$r/name")"
done
[ -e "$SYS/module/zrtc_b1lte" ] && MODE_CHARGE=$(cat "$SYS/module/zrtc_b1lte/parameters/mode" 2>/dev/null) || MODE_CHARGE=
dit "zrtc-b1lte : ${MODE_CHARGE:-non charge}"
ls "$SYS/bus/platform/devices" 2>/dev/null | grep -q '^alarmtimer' && dit "alarmtimer : present" || dit "alarmtimer : absent"
dit "zclock-b1lte : mode $($ZACPM rtc mode 2>/dev/null) ; $(tr '\n' ' ' < "$RUN/zclock-b1lte" 2>/dev/null)"
dit "timesyncd : $($TDC show -p NTPSynchronized --value 2>/dev/null)"
if [ -e "$RUN/zacpm-b1lte.lock" ]; then dit "verrou de zacpm-b1lte : PRIS"; else dit "verrou de zacpm-b1lte : libre"; fi
# gpa0 (alive, 0x15850000) : CON, DAT, PUD, DRV ; broche 1 = PMIC IRQ
con=$(lit 0x15850000); dat=$(lit 0x15850004); pud=$(lit 0x15850008); drv=$(lit 0x1585000c)
case "$con$dat$pud$drv" in
0x*0x*0x*0x*) dit "gpa0 : CON $con DAT $dat PUD $pud DRV $drv ; gpa0-1 : fonction $(((con >> 4) & 15)), niveau $(((dat >> 1) & 1)), tirage $(((pud >> 4) & 15)), force $(((drv >> 4) & 15))" ;;
*) arret "gpa0 : devmem illisible" ;;
esac
dit "interruptions : $(grep -E 'zrtc|gpa0' "$PROC/interrupts" 2>/dev/null | tr -s ' ' | tr '\n' ';')"

if [ "$PHASE" = lire ]; then
	[ -z "$R" ] || dit "rtc de zrtc-b1lte deja la : $R (mode $MODE_CHARGE)"
	fin CONFORME
fi

# --- passages avec le module ---
# BOOT d'essai unique : la séance de ce démarrage (seance.sh)
if grep -qw 'zboot\.essai=051' "$PROC/cmdline" 2>/dev/null; then
	sh "${ZSEANCE:-/usr/local/sbin/zseance-b1lte}" prendre rtc > /dev/null 2>&1 || arret "seance rtc refusee (zseance-b1lte etat)"
fi
[ -z "$MODE_CHARGE" ] || arret "zrtc-b1lte deja charge (mode $MODE_CHARGE) : redemarrer avant un autre passage"
[ -z "$R" ] || arret "un rtc zrtc-b1lte existe sans module ?"
[ -e "$RUN/zacpm-b1lte.lock" ] && arret "verrou de zacpm-b1lte pris : attendre, puis relancer"

case "$PHASE $SOUS" in
"sim ") M=dry ;;
"reel lecture") M=read ;;
"reel rudr") M=rudr ;;
"reel alarme") M=alarme ;;
esac
if [ "$PHASE" = reel ]; then
	case $M in
	read) a="lectures par l'ACPM (SRAM et mailbox) ; AUCUNE ecriture dans le PMIC" ;;
	rudr) a="lectures par l'ACPM ; ECRITURE PMIC : bit 0 (RUDR) de UPDATE, type 2 reg 0x02, mise a jour masquee, a chaque lecture de l'heure" ;;
	alarme) a="RUDR ; ECRITURES PMIC : alarme 0 (type 2, 0x0c..0x12, masque 0xff, sans puis avec le bit 7) et AUDR (0x02, bit 4), deux fois ; INT2M (type 1, 0x08) bit 2 et INTSRC_MASK (type 0, 0x02) bit 0 a 0 ; broche gpa0-1 en EINT (tirage 3, force 3) ; apres l'alarme : alarme desarmee, les deux bits remis comme trouves" ;;
	esac
	dit "annonce : $a"
	echo "rtc.sh reel $SOUS : $a"
	printf 'Taper oui pour continuer : '
	if [ -n "${RTC_OUI+x}" ]; then rep=$RTC_OUI; else
		read -r rep < /dev/tty
		# ni oui, ni non, ni vide (une faute de frappe) : la question une seconde fois
		case $rep in oui | non | '') ;; *) dit "reponse « $rep »"; printf 'Ni oui ni non. Taper oui ou non : '; read -r rep < /dev/tty ;; esac
	fi
	[ "$rep" = oui ] || arret "reponse « $rep » : rien n'a ete charge"
	ok "accord tape (oui)"
fi

dit "-- insmod zrtc-b1lte.ko mode=$M"
$INSMOD "$D/zrtc-b1lte.ko" mode=$M || arret "insmod refuse (code $?)"
R=$(rtc_zrtc) || arret "aucun /sys/class/rtc/rtcN de zrtc-b1lte apres insmod"
ok "$(basename "$R") : $(cat "$R/name")"
noyau | grep -q "zrtc.*mode $M, ecrire_heure=0" || arret "le module n'annonce pas « mode $M, ecrire_heure=0 »"
ok "mode $M, ecrire_heure=0"
noyau | grep -qE 'zrtc.*(LOST|REFUSED|no answer|returns|outside|STORM)' &&
	arret "$(noyau | grep -E 'zrtc.*(LOST|REFUSED|no answer|returns|outside|STORM)' | head -1)"
ok "ni RTC perdue, ni refus, ni APM muette"
noyau | grep -E 'zrtc.*(RTC: CTRL|PMIC: INT2M|time )' | while read -r l; do dit "releve : $l"; done

e=$(cat "$R/since_epoch" 2>/dev/null) || arret "since_epoch illisible"
n=$($DATE +%s)
d=$((e - n))
dit "heure de la RTC $(cat "$R/date" 2>/dev/null) $(cat "$R/time" 2>/dev/null) UTC, epoch $e ; systeme $n ; ecart $d s"
case $M in
read)
	noyau | grep -q 'zrtc.*FROZEN, without RUDR' || arret "mode read : heure non annoncee figee"
	ok "heure figee (sans RUDR), ecart $d s (sans conclusion)"
	[ -e "$R/wakealarm" ] && arret "mode read : wakealarm present (l'alarme devait etre retiree)"
	ok "pas d'alarme en mode read"
	noyau | grep -q 'zrtc.*written:' && arret "mode read : une ecriture est partie"
	ok "aucune ecriture"
	fin CONFORME ;;
rudr)
	[ "$(absolu $d)" -le 2 ] || dit "ecart $d s avec le systeme (attendu : 2 s au plus si NTP synchronise)"
	$DORT 10
	e2=$(cat "$R/since_epoch")
	[ $((e2 - e)) -ge 9 ] && [ $((e2 - e)) -le 11 ] || arret "deux lectures a 10 s : $e puis $e2"
	ok "deux lectures a 10 s : +$((e2 - e)) s"
	[ -e "$R/wakealarm" ] && arret "mode rudr : wakealarm present"
	noyau | grep -q 'zrtc.*written:' && arret "mode rudr : une ecriture autre que RUDR est partie"
	ok "RUDR seul"
	fin CONFORME ;;
esac

# dry et alarme : l'alarme 0
[ "$(absolu $d)" -le 2 ] || dit "ecart $d s avec le systeme"
[ -e "$R/wakealarm" ] || arret "wakealarm absent"
[ "$(cat "$R/device/power/wakeup" 2>/dev/null)" = enabled ] || arret "le peripherique ne reveille pas (power/wakeup)"
ok "wakealarm, reveil possible"
if [ $M = dry ]; then t=15; else t=30; fi
i0=$(grep 'zrtc-b1lte' "$PROC/interrupts" 2>/dev/null | awk '{ s = 0; for (i = 2; i <= NF && $i ~ /^[0-9]+$/; i++) s += $i; print s }')
echo "+$t" > "$R/wakealarm" || arret "ecriture de wakealarm (+$t) refusee"
dit "alarme a +$t s : $(cat "$R/wakealarm")"
$DORT $((t + 10))
noyau | grep -q 'zrtc.*alarm 0 received' || arret "pas d'alarme recue $((t + 10)) s apres"
ok "alarme 0 recue"
noyau | grep -q 'zrtc.*ignored' && arret "$(noyau | grep 'zrtc.*ignored' | head -1)"
[ -z "$(cat "$R/wakealarm" 2>/dev/null)" ] || arret "wakealarm encore arme apres l'alarme"
ok "wakealarm vide apres l'alarme"
if [ $M = dry ]; then
	noyau | grep -q 'zrtc.*written:' && arret "mode dry : une ecriture reelle est partie"
	ok "simulation : aucune ecriture reelle ($(noyau | grep -c 'zrtc.*simulation: would write') simulees)"
	fin CONFORME
fi
i1=$(grep 'zrtc-b1lte' "$PROC/interrupts" | awk '{ s = 0; for (i = 2; i <= NF && $i ~ /^[0-9]+$/; i++) s += $i; print s }')
[ "${i1:-0}" -gt "${i0:-0}" ] || arret "interruption zrtc-b1lte : ${i0:-?} puis ${i1:-?}"
ok "interruption gpa0-1 : $i0 puis $i1"
noyau | grep -E 'zrtc.*interrupt:' | while read -r l; do dit "releve : $l"; done
dit "ecritures : $(noyau | grep -c 'zrtc.*written:')"
noyau | grep -E 'zrtc.*written:' | while read -r l; do dit "releve : $l"; done
con=$(lit 0x15850000); pud=$(lit 0x15850008)
dit "gpa0 apres : CON $con PUD $pud ; gpa0-1 : fonction $(((con >> 4) & 15)), tirage $(((pud >> 4) & 15))"
fin CONFORME

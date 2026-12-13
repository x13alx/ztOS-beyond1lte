#!/bin/sh
# Provenance : omonullos-beyondx (https://github.com/urinbayevoff/omonullos-beyondx, GPL-3.0), commit b05e159, kernel/beyondx/ztouch.sh
#
# ztouch-b1lte : allume le tactile du Galaxy S10 (beyond1lte) et lie son pilote.
# Adapté pour ztOS beyond1lte (2026-11-21) depuis ztouch.sh de beyondx :
# même principe (rails par zacpm, puis liaison de s6sy761 ; en cas d'échec,
# coupure 1 s et rallumage, ztouch.sh l.25-37). RETIRÉS : zrn-s6sy761
# (module de beyondx pour la détection d'oreille, absent ici), le fichier
# d'état /run/ztouch.drv et la réinitialisation logicielle par i2ctransfer
# (écriture I2C 0x12, ztouch.sh l.59). AJOUTÉS : refus si zboot.acpm n'est
# pas « on » (rien n'est écrit), nouvel essai SEULEMENT sur -110, au plus
# 3 essais, rails coupés après un échec définitif, verrou.
#
#   ztouch-b1lte on    zacpm-b1lte touch on, attente, liaison de s6sy761 ;
#                   sur -110 : déliaison (si lié), touch off, 1 s, touch on,
#                   nouvelle liaison ; 3 essais au plus
#   ztouch-b1lte off   déliaison (si lié), puis zacpm-b1lte touch off
#
# Lancé au démarrage dans le profil touchboot (accord de x13alx,
# 2026-11-22 : images de test avec zboot.acpm=on, mêmes écritures 0x58/0x60
# que validées à la main) : pre-usb.sh, après muic() qui charge
# i2c-exynos5, en /bin/ztouch, en arrière-plan. Aussi dans root (0.4 à 0.5.1) et
# recoveryram (2026-12-12, demande de x13alx).
#
# Rails : zacpm-b1lte (kernel/beyond1lte/zacpm-b1lte.sh) n'écrit que les bits 7:6
# de 0x58 (LDO19M) et 0x60 (LDO27M) du S2MPS19, avec les attentes de
# sec_ts.c (1 ms entre io et avdd, 70 ms après avdd).
# Liaison : écrire 1-0048 dans /sys/bus/i2c/drivers/s6sy761/bind lance le
# probe de façon synchrone et rend son erreur (drivers/base/bus.c,
# bind_store ; dd.c l.1206-1214) ; le noyau note aussi « probe with driver
# s6sy761 failed with error -110 » (dd.c l.647). -110 (ETIMEDOUT) = la puce
# ne répond pas encore sur I2C : c'est le cas qu'on retente. Le probe de
# s6sy761 attend déjà 140 ms après la mise sous tension (s6sy761.c l.302).
#
# Variables de TEST seulement (scripts/test-ztouch-b1lte.sh) : ZTOUCH_CMDLINE
# (fichier à la place de /proc/cmdline), ZTOUCH_SYS (à la place de /sys),
# ZTOUCH_ZACPM (à la place de /bin/zacpm-b1lte), ZTOUCH_RUN (à la place de
# /run). Elles n'existent pas sur le téléphone.
# Messages en ASCII.

CMDLINE_F=${ZTOUCH_CMDLINE:-/proc/cmdline}
SYS=${ZTOUCH_SYS:-/sys}
ZACPM=${ZTOUCH_ZACPM:-/bin/zacpm-b1lte}
RUN=${ZTOUCH_RUN:-/run}
DEV=1-0048
DRV=$SYS/bus/i2c/drivers/s6sy761
LINK=$SYS/bus/i2c/devices/$DEV/driver
LOCK=$RUN/ztouch-b1lte.lock
TRIES=3
WAIT_ON=0.3	# après touch on, comme ztouch.sh l.34 (en plus des 70 ms de zacpm-b1lte)
WAIT_OFF=1	# rails coupés avant de rallumer (ztouch.sh l.34)

say() {
	echo "ztouch: $*"
	[ -w /dev/kmsg ] && echo "zboot| ztouch: $*" > /dev/kmsg
	return 0
}

case "$1" in
on|off) ;;
*) echo "usage : ztouch-b1lte on|off" >&2; exit 2 ;;
esac
[ $# -eq 1 ] || { echo "usage : ztouch-b1lte on|off" >&2; exit 2; }

# rien n'est écrit (ni PMIC, ni sysfs) hors de zboot.acpm=on
case " $(cat "$CMDLINE_F" 2>/dev/null) " in
*" zboot.acpm=on "*) ;;
*) say "zboot.acpm n'est pas on : rien n'est fait"; exit 1 ;;
esac
[ -x "$ZACPM" ] || { say "$ZACPM absent : rien n'est fait"; exit 1; }
[ -d "$DRV" ] || { say "pilote s6sy761 absent : rien n'est fait"; exit 1; }
# le bus du tactile n'existe qu'une fois i2c-exynos5 chargé (pre-usb.sh, muic)
[ -e "$SYS/bus/i2c/devices/$DEV" ] || { say "$DEV absent (bus I2C non charge) : rien n'est fait"; exit 1; }

mkdir "$LOCK" 2>/dev/null || { say "deja en cours ($LOCK) : arret"; exit 1; }
trap 'rmdir "$LOCK" 2>/dev/null' EXIT

bound() { [ -e "$LINK" ]; }

nfail() {	# nombre de messages d'échec du probe de 1-0048 dans dmesg
	dmesg 2>/dev/null | grep -c "$DEV: probe with driver s6sy761 failed with error"
}

unbind() {
	bound || return 0
	echo "$DEV" > "$DRV/unbind" 2>/dev/null
	i=0
	while bound && [ $i -lt 20 ]; do sleep 0.05; i=$((i + 1)); done
	bound && { say "unbind a echoue"; return 1; }
	say "pilote delie"
	return 0
}

rails_off() {
	"$ZACPM" touch off || { say "zacpm-b1lte touch off a echoue"; return 1; }
	return 0
}

# un essai de liaison : 0 si lié ; ERR = erreur du probe (-110...) sinon
bind_once() {
	before=$(nfail)
	echo "$DEV" > "$DRV/bind" 2>/dev/null
	# le bind du noyau est synchrone ; la boucle couvre seulement un
	# message de dmesg écrit un peu après
	i=0
	while [ $i -lt 40 ]; do
		bound && return 0
		[ "$(nfail)" -gt "$before" ] && break
		sleep 0.05
		i=$((i + 1))
	done
	bound && return 0
	ERR=$(dmesg 2>/dev/null | grep "$DEV: probe with driver s6sy761 failed with error" |
		tail -n 1 | sed -n 's/.*failed with error \(-[0-9][0-9]*\).*/\1/p')
	return 1
}

if [ "$1" = off ]; then
	unbind || exit 1
	rails_off || exit 1
	say "tactile eteint"
	exit 0
fi

if bound; then
	say "deja lie a $(basename "$(readlink -f "$LINK")")"
	exit 0
fi

try=1
while :; do
	if [ $try -gt 1 ]; then
		say "essai $try : coupure des rails ${WAIT_OFF} s"
		unbind || { rails_off; exit 1; }
		rails_off || exit 1
		sleep $WAIT_OFF
	fi
	"$ZACPM" touch on || { say "zacpm-b1lte touch on a echoue (essai $try)"; rails_off; exit 1; }
	sleep $WAIT_ON
	ERR=
	if bind_once; then
		say "pilote lie (essai $try)"
		exit 0
	fi
	case "$ERR" in
	-110)
		say "essai $try : probe -110 (la puce ne repond pas)"
		if [ $try -ge $TRIES ]; then
			say "echec apres $TRIES essais : rails coupes"
			rails_off
			exit 1
		fi
		;;
	*)
		say "essai $try : liaison refusee (erreur ${ERR:-inconnue}) : pas de nouvel essai, rails coupes"
		rails_off
		exit 1
		;;
	esac
	try=$((try + 1))
done

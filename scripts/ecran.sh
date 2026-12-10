#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-06
# ecran.sh : relevé de l'écran allumé puis éteint, sur le téléphone, en
# LECTURE SEULE (docs/etudes/etude-ecran-eteint.md, section 6). Écrit ~/ecran.txt,
# terminé par FIN.
#
# Lancement (Terminal de ztMETRO, câble DÉBRANCHÉ, Wi-Fi comme d'habitude) :
#   bash ~/ecran.sh
# Le mot de passe de sudo est demandé une fois (devmem en lecture). Puis :
#   A. écran allumé, ne rien toucher : environ 1 min 30 ;
#   appui court sur Power quand le script le dit ;
#   B. écran éteint : environ 1 min 30, il continue seul ;
#   rallumer l'écran quand on veut ; le script finit par FIN.
#
# Ce qu'il lit, et rien d'autre :
#   /sys/class/backlight/*/{bl_power,brightness,actual_brightness} ;
#   /sys/class/drm/card*-DSI-*/{enabled,dpms,status} ;
#   /sys/module/bx_decon/parameters/* ; /run/zbatt/{current_now,status,
#   capacity,online} (zbatt-pub, rafraîchi toutes les 10 s) ;
#   /run/zenergie-b1lte (screen=) ; /proc/loadavg ; les entrées tactiles
#   (inhibited) ;
#   registres par « devmem ADRESSE 32 » (deux arguments : lecture) :
#     DECON_F 0x19030000 (cal_9820 regs-decon.h) : GLOBAL_CONTROL 0x000
#       (bit 5 IDLE_STATUS, l.99), SHADOW_REG_UPDATE_REQ 0x060,
#       HW_SW_TRIG_CONTROL 0x070 (bit 0 HW_TRIG_EN, bit 4 HW_TRIG_MASK_DECON,
#       l.151-166), DATA_PATH_CONTROL_0 0x214, FRAME_COUNT 0x2A0 (l.374) ;
#     DSIM0 0x19080000 (regs-dsim.h) : LINK_STATUS1 0x00c, MIPI_STATUS 0x018
#       (bit 29 FRM_PROCESSING, l.38-41), DPHY_STATUS 0x01c (bits 3:0 voies
#       à l'arrêt, bit 8 horloge à l'arrêt, bit 9 ULPS, l.48-54), CLK_CTRL
#       0x020 (bit 20 TX_REQUEST_HSCLK, l.56-60).
#   GLOBAL_CONTROL est lu 100 fois de suite : la part « occupé » dit si
#   DECON envoie des trames ; FRAME_COUNT lu deux fois à 5 s d'écart : des
#   trames par seconde (si ce compteur compte, ce que le relevé dira).
# Jamais d'écriture : ni devmem à trois arguments, ni rien vers /sys ou /run.
#
# Pour le test à vide (scripts/test-ecran-b1lte.sh) : EC_SYS, EC_RUN,
# EC_PROC, EC_DEVMEM, EC_SUDO, EC_OUT, EC_SLEEP, EC_ATTENTE.
set -u
SYS=${EC_SYS:-/sys}
RUN=${EC_RUN:-/run}
PROC=${EC_PROC:-/proc}
DEVMEM=${EC_DEVMEM:-devmem}
SUDO=${EC_SUDO-sudo -n}
OUT=${EC_OUT:-$HOME/ecran.txt}
DORS=${EC_SLEEP:-sleep}
ATTENTE=${EC_ATTENTE:-60}	# s pour voir l'écran changer d'état

: > "$OUT" || { echo "ecran.sh : impossible d'écrire $OUT"; exit 1; }
dit() { printf '%s\n' "$*" | tee -a "$OUT"; }
note() { printf '%s\n' "$*" >> "$OUT"; }

# lit ADRESSE : une valeur 0x…, ou « illisible »
lit() {
	local v
	v=$($SUDO $DEVMEM "$1" 32 2>/dev/null) && [[ $v =~ ^0x[0-9a-fA-F]+$ ]] && { echo "$v"; return 0; }
	echo illisible; return 1
}

fichier() {	# fichier CHEMIN : « chemin = contenu »
	local v
	if [ -r "$1" ]; then v=$(tr '\n' ' ' < "$1" 2>/dev/null); note "  ${1#"$SYS"/} = ${v% }"
	else note "  ${1#"$SYS"/} = absent"; fi
}

# l'écran : « on », « off » ou « ? » (DRM d'abord, zenergie ensuite)
etat_ecran() {
	local f v
	for f in "$SYS"/class/drm/card*-DSI-*/enabled; do
		[ -r "$f" ] || continue
		v=$(cat "$f" 2>/dev/null)
		case $v in enabled) echo on; return ;; disabled) echo off; return ;; esac
	done
	v=$(sed -n 's/^screen=//p' "$RUN/zenergie-b1lte" 2>/dev/null)
	case $v in on|off) echo "$v" ;; *) echo "?" ;; esac
}

attend_ecran() {	# attend_ecran on|off : 0 si vu dans ATTENTE s
	local i=0
	while [ $i -lt "$ATTENTE" ]; do
		[ "$(etat_ecran)" = "$1" ] && return 0
		$DORS 1; i=$((i + 1))
	done
	return 1
}

releve() {	# releve NOM
	local n=$1 i f v s=0 k=0 occ=0 a b
	dit "== $n : écran $(etat_ecran), $(date '+%F %T')"
	# courant d'abord : les lectures de registres font travailler un cœur
	note "-- courant (zbatt-pub, µA, négatif = décharge), 6 lectures à 10 s"
	for i in 1 2 3 4 5 6; do
		v=$(cat "$RUN/zbatt/current_now" 2>/dev/null || echo "?")
		note "  current_now $i = $v"
		[[ $v =~ ^-?[0-9]+$ ]] && { s=$((s + v)); k=$((k + 1)); }
		[ $i -lt 6 ] && $DORS 10
	done
	if [ $k -gt 0 ]; then dit "  $n courant moyen : $((s / k)) µA ($k lectures)"
	else dit "  $n courant moyen : illisible"; fi
	for f in status capacity online; do fichier "$RUN/zbatt/$f"; done
	note "-- écran, rétroéclairage, module"
	for f in "$SYS"/class/drm/card*-DSI-*/enabled "$SYS"/class/drm/card*-DSI-*/dpms "$SYS"/class/drm/card*-DSI-*/status \
		 "$SYS"/class/backlight/*/bl_power "$SYS"/class/backlight/*/brightness "$SYS"/class/backlight/*/actual_brightness \
		 "$SYS"/module/bx_decon/parameters/*; do
		[ -e "$f" ] && fichier "$f"
	done
	fichier "$RUN/zenergie-b1lte"
	for f in "$SYS"/class/input/input*/inhibited; do
		[ -r "$f" ] || continue
		note "  $(cat "${f%/inhibited}/name" 2>/dev/null) : inhibited = $(cat "$f" 2>/dev/null)"
	done
	fichier "$PROC/loadavg"
	note "-- DECON_F 0x19030000"
	for a in 0x19030000:GLOBAL_CONTROL 0x19030060:SHADOW_REG_UPDATE_REQ 0x19030070:HW_SW_TRIG_CONTROL \
		 0x19030214:DATA_PATH_CONTROL_0 0x190302a0:FRAME_COUNT; do
		note "  ${a#*:} (${a%%:*}) = $(lit "${a%%:*}")"
	done
	note "-- DSIM0 0x19080000"
	for a in 0x1908000c:LINK_STATUS1 0x19080018:MIPI_STATUS 0x1908001c:DPHY_STATUS 0x19080020:CLK_CTRL; do
		note "  ${a#*:} (${a%%:*}) = $(lit "${a%%:*}")"
	done
	v=$(lit 0x19030070)
	if [ "$v" != illisible ]; then
		dit "  $n déclenchement TE : $( [ $((v & 1)) -eq 1 ] && echo actif || echo inactif ), $( [ $(((v >> 4) & 1)) -eq 1 ] && echo masqué || echo démasqué ) ($v)"
	fi
	k=0
	for i in $(seq 1 100); do
		v=$(lit 0x19030000) || continue
		k=$((k + 1)); [ $((v & 0x20)) -eq 0 ] && occ=$((occ + 1))
	done
	dit "  $n DECON occupé : $occ sur $k lectures de GLOBAL_CONTROL (bit 5 à 0)"
	a=$(lit 0x190302a0); $DORS 5; b=$(lit 0x190302a0)
	if [ "$a" != illisible ] && [ "$b" != illisible ]; then
		dit "  $n FRAME_COUNT : $a puis $b en 5 s, soit $(( ((b - a) & 0xffffffff) / 5 )) par seconde"
	else
		dit "  $n FRAME_COUNT : illisible"
	fi
	v=$(lit 0x1908001c)
	[ "$v" != illisible ] && dit "  $n DSIM DPHY_STATUS $v : voies de données à l'arrêt $(( v & 0xf ))/15, horloge à l'arrêt $(( (v >> 8) & 1 )), ULPS horloge $(( (v >> 9) & 1 ))"
}

dit "ecran.sh : relevé écran allumé puis éteint (lecture seule), $(uname -r 2>/dev/null)"
if [ -n "$SUDO" ]; then
	sudo -v 2>/dev/null || dit "ATTENTION : sudo refusé, les registres seront « illisible »"
fi
if [ "$(cat "$RUN/zbatt/online" 2>/dev/null)" = 1 ]; then
	dit "ATTENTION : câble branché (online = 1) : le courant mesuré n'est pas la consommation"
fi

dit "A. Écran allumé : ne rien toucher pendant environ 1 min 30."
if ! attend_ecran on; then
	dit "ARRET : l'écran n'est pas vu allumé ($(etat_ecran))"; dit FIN; exit 1
fi
$DORS 10
releve A

[ -n "$SUDO" ] && sudo -n -v 2>/dev/null
dit "B. Maintenant : appui COURT sur Power (écran éteint). Le relevé continue seul, environ 1 min 30."
if ! attend_ecran off; then
	dit "ARRET : l'écran n'a pas été vu éteint en $ATTENTE s ($(etat_ecran))"; dit FIN; exit 1
fi
$DORS 20
releve B

dit "Fini : rallumer l'écran. Le résultat est dans $OUT."
dit FIN

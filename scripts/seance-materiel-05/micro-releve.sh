#!/bin/bash
# micro-releve.sh : relevé du micro sur ztOS 0.5.1 (BOOT #85), LECTURE SEULE.
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-10,
# branche micro-052 (écart du 2026-12-08 : « aucun micro disponible »).
#
#   bash micro-releve.sh        (utilisateur ordinaire, dans sa session : sudo
#                                demandé au début) -> ~/micro-releve.txt
#
# Ce qu'il lit : la ligne de commande (sans androidboot.* ni identifiant),
# /etc/ztos/micro.* et codec.*, zson-b1lte etat, les paramètres du module du son
# (dont mic_mode, mic, codec_state), LDO17M et LDO18M par l'ACPM (comme M1 de
# micro.sh : codec.read posé le temps de la lecture, puis retiré ; l'APM reçoit
# une demande de lecture, rien n'est écrit au PMIC), le journal du noyau filtré,
# arecord -l, /proc/asound, pactl, wpctl, pw-dump (classes des nœuds), les
# journaux de zson-b1lte, de PipeWire, de WirePlumber et de zacpm-b1lte depuis
# le démarrage.
#
# N'écrit RIEN : ni paramètre du module (ni mic, ni mic_probe : en mic_mode 3,
# ils seraient réels), ni registre, ni fichier de /etc/ztos autre que
# codec.read (retiré aussitôt, et seulement s'il n'y avait aucun codec.*).
# Aucun son n'est capté. Aucun identifiant n'est lu ni écrit (règle 3).
#
# Le résultat est « CONFORME » si le relevé est allé au bout : il ne juge pas le
# micro. Les lignes « CONSTAT » résument ce qui compte pour l'écart ; « ARRET »
# seulement si une lecture prévue n'a pas pu se faire.
# Le fichier se termine TOUJOURS par FIN.

P=/sys/module/snd_zrn_abox_b1lte/parameters
Z=/etc/ztos
SORTIE=$HOME/micro-releve.txt
ARRETS=0

sudo -v || { echo "sudo refusé : rien n'est fait" >&2; exit 2; }
# le tee dans sa propre session (setsid) : ni Ctrl+C ni la fermeture du
# Terminal ne l'atteignent, le résultat arrive toujours au fichier (un trap ''
# dans la substitution ne tient pas à l'exec : vérifié le 2026-12-11)
exec > >(exec setsid tee "$SORTIE") 2>&1

# CONFORME seulement si la dernière ligne utile est atteinte (FINI=1) ; un
# signal ou une sortie avant : INTERROMPU (2026-12-11)
FINI=0 SIGNAL=''
fin() {
	local rc=$? r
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
section() { echo; echo "== $*"; }
constat() { echo "CONSTAT $*"; }
arret() { echo "ARRET $*"; ARRETS=1; }
param() { cat "$P/$1" 2>&1; }
champ() { grep -o "$1=[0-9a-f]*" <<<"$2" | head -n 1 | cut -d= -f2; }
# un outil absent est dit, pas une faute
lance() { if command -v "$1" >/dev/null 2>&1; then timeout 10 "$@" 2>&1; else echo "($1 absent de l'image)"; fi; }

section "micro-releve.sh : $(date '+%F %T')"
uname -v
grep '^VERSION=' /etc/os-release

section "ligne de commande (androidboot.* et identifiants retirés)"
tr ' ' '\n' < /proc/cmdline | grep -v -i -E '^androidboot\.|serial|imei|mac|bdaddr|^$' | tr '\n' ' '; echo
echo "zboot.micro : $(tr ' ' '\n' < /proc/cmdline | sed -n 's/^zboot\.micro=//p' | tail -n 1)"
echo "zboot.codec : $(tr ' ' '\n' < /proc/cmdline | sed -n 's/^zboot\.codec=//p' | tail -n 1)"

section "fichiers de mode"
ls -l $Z/micro.* $Z/codec.* $Z/son.off 2>&1

section "zson-b1lte etat (lecture seule)"
lance /usr/local/sbin/zson-b1lte etat

section "paramètres du module du son (lecture seule)"
if [ -d "$P" ]; then
	for m in dry mic_mode mic mic_probe mic_gain mic_bits mic_tone codec_errors codec_state dsp_state; do
		printf '%s : %s\n' "$m" "$(param $m)"
	done
else arret "module snd_zrn_abox_b1lte absent"; fi
MM=$(param mic_mode); MIC=$(param mic); CS=$(param codec_state)

section "LDO17M et LDO18M lus par l'ACPM (aucune écriture au PMIC)"
LDO18=?
if ls $Z/codec.* >/dev/null 2>&1; then
	arret "un fichier codec.* est déjà posé : lecture de LDO18M non faite ($(ls $Z/codec.* | tr '\n' ' '))"
else
	sudo touch $Z/codec.read
	echo "codec mode : $(zacpm-b1lte codec mode 2>&1)"
	A=$(sudo zacpm-b1lte codec etat 2>&1); echo "$A"
	sudo rm -f $Z/codec.read
	echo "codec mode après : $(zacpm-b1lte codec mode 2>&1) ; fichiers : $(ls $Z/codec.* 2>/dev/null | tr '\n' ' ')"
	[ ! -e $Z/codec.read ] || arret "codec.read n'a pas pu être retiré"
	if grep -q 'LDO18M ALLUME' <<<"$A"; then LDO18=ALLUME
	elif grep -q 'LDO18M ETEINT' <<<"$A"; then LDO18=ETEINT
	else arret "LDO18M illisible"; fi
fi

section "périphériques ALSA"
cat /proc/asound/cards 2>&1
cat /proc/asound/pcm 2>&1
ls -l /dev/snd 2>&1
echo "-- arecord -l"; lance arecord -l
echo "-- aplay -l"; lance aplay -l
NCAP=$(grep -c 'capture' /proc/asound/pcm 2>/dev/null)

section "PipeWire et WirePlumber (session de l'utilisateur)"
echo "-- pactl list short sources"; lance pactl list short sources
echo "-- pactl list short sinks"; lance pactl list short sinks
echo "-- wpctl status"; lance wpctl status
echo "-- pw-dump : classes des nœuds"
if command -v pw-dump >/dev/null 2>&1; then
	timeout 10 pw-dump 2>/dev/null | grep -o '"media.class": "[^"]*"' | sort | uniq -c
else echo "(pw-dump absent de l'image)"; fi
NSRC=$(timeout 10 pw-dump 2>/dev/null | grep -c '"media.class": "Audio/Source"')

section "journal du noyau, filtré (ce démarrage)"
sudo journalctl -k -b --no-pager -o short-monotonic 2>&1 |
	grep -i -E 'snd-zrn-abox-b1lte|zson-b1lte|zacpm|cs47l93|codec|mic' | grep -v ': sim:' | tail -n 80
echo "lignes « sim: » : $(sudo journalctl -k -b --no-pager 2>/dev/null | grep -c 'snd-zrn-abox-b1lte: sim:')"

section "journal de zson-b1lte (ce démarrage)"
sudo journalctl -b --no-pager -o cat -u zson-b1lte -u zson-b1lte-ok 2>&1 | tail -n 60
echo "-- unité de session"
journalctl --user -b --no-pager -o cat -u zson-b1lte-session 2>&1 | tail -n 20

section "journal de PipeWire et de WirePlumber (ce démarrage, 40 lignes)"
journalctl --user -b --no-pager -o cat -u pipewire -u wireplumber -u pipewire-pulse 2>&1 | tail -n 40

section "journal de zacpm-b1lte (ce démarrage)"
sudo journalctl -b --no-pager -o cat 2>/dev/null | grep -i 'zacpm' | tail -n 60

section "constats"
constat "mic_mode=$MM (3 = mic=1 permis, réel), mic=$MIC (1 = micros allumés)"
constat "codec_state : up=$(champ up "$CS") mic=$(champ mic "$CS")"
constat "LDO18M : $LDO18"
constat "PCM de capture ALSA : $NCAP ; nœuds Audio/Source dans PipeWire : $NSRC"
if [ "$MM" = 3 ] && [ "$MIC" = 0 ] && [ "${NCAP:-0}" = 0 ]; then
	constat "conforme à la lecture du code : micro.on permet mic=1 sans le poser, et le pilote n'a pas de PCM de capture (M6) ; PipeWire ne peut pas avoir de source"
else
	constat "ÉCART à la lecture du code (attendu mic_mode=3, mic=0, aucun PCM de capture) : à relire au PC"
fi
FINI=1

#!/bin/sh
# /etc/zrecovery/usb-shell du profil recovery (ztOS beyond1lte, 2026-12-14 ;
# suite 4 du shell 11, décisions de x13alx de 17 h 05). Écrit par x13alx, avec
# Claude (Anthropic). Notre code.
#
# Le shell par USB de la recovery : telnet sur 172.16.42.1:23, par le réseau
# NCM du câble. FERMÉ PAR DÉFAUT : quand ce fichier existe dans l'image,
# initramfs/init monte le réseau du câble (NCM, udhcpd) mais n'ouvre plus le
# telnet ; c'est ce crochet qui l'ouvre ou le ferme.
#
#   usb-shell on       ouvre le telnet (rien si déjà ouvert) ; code 0 ouvert
#   usb-shell off      le ferme, sessions comprises ; code 0 fermé
#   usb-shell etat     LECTURE SEULE : « USB ouvert » (code 0) ou « USB ferme » (5)
#   usb-shell demande  au démarrage de la recovery (zrecovery-ui.sh) : si ztOS
#                      a demandé ce redémarrage pour une installation depuis le
#                      PC (témoin var/lib/ztos/recovery-usb.demande, posé par
#                      root avec zrecovery-installation), le témoin est effacé
#                      (lu une seule fois), PUIS le telnet est ouvert : code 0.
#                      Pas de témoin : rien ouvert, rien écrit, code 5. Témoin
#                      qui ne s'efface pas : rien ouvert (le témoin rouvrirait
#                      le shell à chaque démarrage), code 1.
#   (sans mot, mot inconnu, ou un mot de plus : usage, code 2, rien fait)
#
# Commandes : seulement des applets de la busybox de la recovery (telnetd,
# pidof, killall, sleep ; scripts/releve-busybox-recovery.sh) et zdata.
# Journal : /run/zrecovery-travail.log, comme les autres crochets.
# Variables de TEST seulement : ZR_BIN (à la place de /bin), ZR_RUN (de /run).
case "${1:-}:$#" in
on:1 | off:1 | etat:1 | demande:1) ;;
*) echo "usage : usb-shell on | off | etat | demande" >&2; exit 2 ;;
esac
BIN=${ZR_BIN:-/bin}
RUN=${ZR_RUN:-/run}
L=$RUN/zrecovery-travail.log

ouvert() { pidof telnetd > /dev/null 2>&1; }
ouvrir() {
	ouvert && return 0
	telnetd -l /bin/sh -p 23 -b 172.16.42.1 || return 1
	i=0
	while ! ouvert && [ $i -lt 10 ]; do i=$((i + 1)); sleep 0.1; done
	ouvert
}
fermer() {
	ouvert || return 0
	killall telnetd 2> /dev/null
	i=0
	while ouvert && [ $i -lt 20 ]; do i=$((i + 1)); sleep 0.1; done
	ouvert && { killall -9 telnetd 2> /dev/null; sleep 0.2; }
	! ouvert
}

case $1 in
etat)
	if ouvert; then echo "USB ouvert"; exit 0; fi
	echo "USB ferme"; exit 5 ;;
on)
	echo "== usb-shell on $(date +%T)" >> "$L"
	if ouvrir; then c=0; else c=1; fi
	echo "== usb-shell on : code $c $(date +%T)" >> "$L"
	exit $c ;;
off)
	echo "== usb-shell off $(date +%T)" >> "$L"
	if fermer; then c=0; else c=1; fi
	echo "== usb-shell off : code $c $(date +%T)" >> "$L"
	exit $c ;;
demande)
	echo "== usb-shell demande $(date +%T)" >> "$L"
	"$BIN/zdata" usb-etat >> "$L" 2>&1
	e=$?
	if [ $e != 0 ]; then
		echo "== usb-shell demande : pas de demande de ztOS (zdata $e), shell ferme $(date +%T)" >> "$L"
		exit 5
	fi
	"$BIN/zdata" usb-effacer >> "$L" 2>&1
	e=$?
	if [ $e != 0 ]; then
		echo "== usb-shell demande : temoin non efface (zdata $e), shell ferme $(date +%T)" >> "$L"
		exit 1
	fi
	if ouvrir; then c=0; else c=1; fi
	echo "== usb-shell demande : temoin efface, ouverture code $c $(date +%T)" >> "$L"
	exit $c ;;
esac

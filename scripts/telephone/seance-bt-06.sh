#!/bin/bash
# Séance Bluetooth du shell 16 (0.6, lot 7 ; docs/versions/06-s16-seance-bt.md),
# marche R : LE RELEVÉ, LECTURE SEULE. Rien n'est écrit sur le téléphone, rien
# n'est demandé à bluetoothd d'autre que des lectures (GetManagedObjects,
# propriétés), et la puce ne reçoit qu'une commande de LECTURE (0xfc1d,
# bt-sco-lire). Écrit pour ztOS beyond1lte, 2026-12-14. Envoyé par
# scripts/releve-systeme.ps1 (« -Sudo » pour bt-sco-lire et dmesg ; sans lui,
# ces deux lectures sont dites « non lues » et le reste se fait).
#
# Demande les deux outils déjà copiés sur le téléphone, dans $BT_DIR
# (défaut ~/seance-bt) : bt-voir (bt-test compilé pour arm64) et
# bt-sco-lire. Absents : la section le dit, les autres se font.
#
# Règle 3 : toute adresse (xx:xx:xx:xx:xx:xx) -> <MAC>, toute suite de 6
# chiffres ou plus -> <N>, masquées ICI avant l'envoi au PC.
set -u
F=FIN_; F=${F}SEANCE_BT_06	# borne assemblée à l'exécution
BT_DIR=${BT_DIR:-$HOME/seance-bt}
masque() {
	sed -E -e 's/([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}/<MAC>/g' \
		-e 's/[0-9]{6,}/<N>/g'
}
section() { echo; echo "===== $*"; }
racine() {	# racine COMMANDE… : avec sudo -n si permis, sinon « non lu »
	if sudo -n true 2> /dev/null; then sudo -n "$@"; else echo "(sans sudo : non lu)"; fi
}
{
	section "R1 système et BOOT"
	grep -E '^(PRETTY_NAME|VERSION_ID)=' /etc/os-release
	uname -rv
	section "R2 noyau : modules et contrôleur"
	lsmod 2>&1 | grep -E '^(bluetooth|btbcm|hci_uart|rfcomm|bnep|uhid|hid|af_alg|algif_)' || echo "(aucun module Bluetooth chargé)"
	ls /sys/class/bluetooth 2>&1
	for h in /sys/class/bluetooth/hci*; do
		[ -e "$h" ] || continue
		echo "$h : $(cat "$h/device/uevent" 2>/dev/null | grep -E '^(DRIVER|OF_NAME)=' | paste -sd' ')"
	done
	section "R3 services"
	for u in zbt-b1lte bluetooth; do echo "$u : $(systemctl is-active "$u" 2>&1) $(systemctl is-enabled "$u" 2>&1)"; done
	/usr/local/sbin/zbt-b1lte etat 2>&1 | head -n 20
	echo "témoins : $(ls /var/lib/ztos/bt.* /etc/ztos/bt.* 2>/dev/null | paste -sd' ')"
	section "R4 bluetoothctl show (lecture)"
	timeout 10 bluetoothctl show 2>&1 | grep -E 'Controller|Name|Alias|Class|Powered|Discoverable|Pairable|UUID|Discovering|Roles' | head -n 40
	section "R5 zbt contre le vrai bluetoothd : bt-voir --voir 20 (lecture)"
	if [ -x "$BT_DIR/bt-voir" ]; then timeout 30 "$BT_DIR/bt-voir" --voir 20 2>&1 | head -n 120
	else echo "($BT_DIR/bt-voir absent : non lu)"; fi
	section "R6 voie SCO de la puce : bt-sco-lire (commande de LECTURE 0xfc1d)"
	if [ -x "$BT_DIR/bt-sco-lire" ]; then racine "$BT_DIR/bt-sco-lire" hci0 2>&1
	else echo "($BT_DIR/bt-sco-lire absent : non lu)"; fi
	section "R7 son Bluetooth (PipeWire, lecture)"
	timeout 10 wpctl status 2>&1 | sed -n '/Audio/,/Video/p' | grep -iE 'bluez|blue|Sinks|Sources|Devices' | head -n 20
	ls /etc/wireplumber/wireplumber.conf.d/ /usr/share/wireplumber/wireplumber.conf.d/ 2>&1 | grep -iE 'blue|bt' || echo "(aucune règle Bluetooth)"
	section "R8 journal de bluetoothd (60 dernières lignes de ce démarrage)"
	journalctl -b -u bluetooth --no-pager -o short-precise 2>&1 | tail -n 60
	section "R9 noyau : Bluetooth au journal"
	if sudo -n true 2> /dev/null; then sudo -n dmesg 2>&1 | grep -iE "bluetooth|hci|btbcm|bcm4|serdev" | tail -n 40
	else echo "(sans sudo : non lu)"; fi
} 2>&1 | masque
echo "$F"

#!/bin/sh
# defaire.sh : défait tout ce qu'ont posé etape0.sh et pose.sh, sur n'importe
# quel BOOT : cibles remasquées, crochet et /run retirés, module du son
# d'origine remis (depuis .orig, empreinte vérifiée), depmod ; puis les
# contrôles. Ensuite : Odin, ztos-0.5-root.tar (VP4) ; l'ancien module est
# chargé au démarrage suivant. Écrit pour ztOS beyond1lte par x13alx, avec
# Claude (Anthropic), 2026-12-06.
#
#   sh ~/veille-essai/defaire.sh
#
# Écrit ~/defaire.txt, terminé par FIN. ~/veille-essai et les comptes rendus
# (~/*.txt) restent : à effacer à la main une fois relus.
set -u
OUT=$HOME/defaire.txt
V=$HOME/veille-essai
HOOK=/usr/lib/systemd/system-sleep/zveille-b1lte
CONF=/run/systemd/sleep.conf.d/90-veille-essai.conf
K=/usr/lib/modules/$(uname -r)/extra/snd-zrn-abox-b1lte.ko
ANCIEN=${ZV_ANCIEN:-0a57f8ecf113570dced1fd0dddc069794b8718dc7e7a4a763d0f0251bc4c9d89}
L1=org.freedesktop.login1
ECARTS=0
: > "$OUT"
trap 'echo "ecarts : $ECARTS" >> "$OUT"; echo FIN >> "$OUT"' EXIT
w() { echo "$*" >> "$OUT"; }
ok() { w "ok     $*"; }
ko() { w "ECART  $*"; ECARTS=$((ECARTS + 1)); }
chk() { case "$2" in $3) ok "$1 : $2" ;; *) ko "$1 : « $2 » (attendu $3)" ;; esac; }
s() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }

w "defaire.sh $(date '+%F %T') sur $(uname -v | cut -d' ' -f1)"
sudo -v || { w "ARRET : sudo refusé"; exit 1; }
sudo systemctl mask suspend.target sleep.target 2>>"$OUT" || ko "mask : code $?"
sudo rm -f "$HOOK" "$CONF"
# la séance en dernier : les cibles sont déjà remasquées (jamais de veille avec
# un crochet retombé en simulation : le chien de garde redémarrerait)
[ ! -e /run/ztos-seance/active ] || sh /usr/local/sbin/zseance-b1lte rendre veille >> "$OUT" 2>&1 || ko "séance non rendue"
if [ "$(s "$K")" = "$ANCIEN" ]; then
	w "module : deja celui d'origine"
elif [ "$(s "$V/snd-zrn-abox-b1lte.ko.orig")" = "$ANCIEN" ]; then
	sudo install -m 0644 -o root -g root "$V/snd-zrn-abox-b1lte.ko.orig" "$K" || ko "install du module d'origine : code $?"
	sudo depmod || ko "depmod : code $?"
	w "module d'origine remis depuis .orig, depmod"
else
	ko "module : .orig absent ou d'une autre empreinte ; module en place laissé tel quel"
fi
chk "cibles" "$(systemctl is-enabled suspend.target sleep.target hibernate.target 2>&1 | tr '\n' ' ')" 'masked masked masked '
chk "liens" "$(readlink /etc/systemd/system/suspend.target /etc/systemd/system/sleep.target | tr '\n' ' ')" '/dev/null /dev/null '
chk "system-sleep vide" "$(ls -A /usr/lib/systemd/system-sleep/ | wc -l)" 0
chk "fichier /run" "$([ -e "$CONF" ] && echo present || echo absent)" absent
chk "CanSuspend" "$(busctl call $L1 /org/freedesktop/login1 $L1.Manager CanSuspend 2>&1)" 's "na"'
chk "module sur la racine" "$(s "$K")" "$ANCIEN"
chk "modprobe le trouve" "$(modinfo -n snd-zrn-abox-b1lte 2>&1)" "$K"
w "suite : sudo reboot (la séance suivante, même BOOT), ou Odin ztos-0.5-root.tar si c'est la dernière"

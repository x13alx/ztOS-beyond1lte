#!/bin/sh
# etape0.sh : sur le BOOT normal #73, AVANT le passage au BOOT d'essai unique :
# le module du son corrigé (correction (b1, b2), 6fd1882) remplace celui de la
# racine, l'ancien gardé en ~/veille-essai/snd-zrn-abox-b1lte.ko.orig. Le
# module chargé ne change pas : le nouveau sera chargé par zson-b1lte au
# prochain démarrage. Écrit pour ztOS beyond1lte par x13alx, avec
# Claude (Anthropic), 2026-12-06.
#
#   sh ~/veille-essai/etape0.sh
#
# Écrit ~/etape0.txt, terminé par FIN. Écritures : le module dans
# /usr/lib/modules/<version>/extra, depmod, la copie .orig. Rien d'autre.
set -u
OUT=$HOME/etape0.txt
V=$HOME/veille-essai
K=/usr/lib/modules/$(uname -r)/extra/snd-zrn-abox-b1lte.ko
ANCIEN=${ZV_ANCIEN:-0a57f8ecf113570dced1fd0dddc069794b8718dc7e7a4a763d0f0251bc4c9d89}
NOUVEAU=${ZV_NOUVEAU:-b1e44e8d0d2c7e04752937247519095529b84de6926776e686b5ccabde823000}
ECARTS=0
: > "$OUT"
trap 'echo "ecarts : $ECARTS" >> "$OUT"; echo FIN >> "$OUT"' EXIT
w() { echo "$*" >> "$OUT"; }
ok() { w "ok     $*"; }
ko() { w "ECART  $*"; ECARTS=$((ECARTS + 1)); }
chk() { case "$2" in $3) ok "$1 : $2" ;; *) ko "$1 : « $2 » (attendu $3)" ;; esac; }
arret() { w "ARRET : $* (rien n'a été écrit)"; exit 1; }
s() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }

w "etape0.sh $(date '+%F %T')"
sudo -v || arret "sudo refusé"
chk "noyau" "$(uname -v | cut -d' ' -f1)" "${ZV_NORMAL:-#73}"
chk "module servi" "$(s "$V/snd-zrn-abox-b1lte.ko")" "$NOUVEAU"
A=$(s "$K")
case "$A" in
"$ANCIEN") ok "module en place : l'ancien ($A)" ;;
"$NOUVEAU") w "module en place : deja le nouveau (etape0 deja faite ?)" ;;
*) ko "module en place : « $A » (ni l'ancien ni le nouveau)" ;;
esac
[ "$ECARTS" = 0 ] || arret "$ECARTS ecart(s)"
if [ "$A" = "$ANCIEN" ]; then
	cp "$K" "$V/snd-zrn-abox-b1lte.ko.orig" || arret "copie .orig impossible"
	sudo install -m 0644 -o root -g root "$V/snd-zrn-abox-b1lte.ko" "$K" || arret "install refusé"
	sudo depmod || ko "depmod : code $?"
	w "ecrit : $K (ancien garde en $V/snd-zrn-abox-b1lte.ko.orig), depmod"
fi
chk "copie .orig" "$(s "$V/snd-zrn-abox-b1lte.ko.orig")" "$ANCIEN"
chk "module sur la racine" "$(s "$K")" "$NOUVEAU"
chk "droits" "$(stat -c '%a %U %G' "$K")" '644 root root'
chk "modprobe le trouve" "$(modinfo -n snd-zrn-abox-b1lte 2>&1)" "$K"
chk "parametre amps_kept" "$(modinfo -F parm snd-zrn-abox-b1lte 2>/dev/null | grep -c '^amps_kept:')" 1
chk "vermagic" "$(modinfo -F vermagic snd-zrn-abox-b1lte 2>/dev/null)" "$(uname -r) *"
w "module charge (inchange jusqu'au redemarrage) : amps_kept $(cat /sys/module/snd_zrn_abox_b1lte/parameters/amps_kept 2>/dev/null || echo 'absent, normal sur #73')"
w "suite : Odin, case AP, le BOOT d'essai unique (b1lte-root-051-essai), puis pose.sh"

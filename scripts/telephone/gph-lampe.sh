#!/bin/sh
# gph-lampe.sh : la lampe après le réveil, sur le BOOT d'essai du verrou de
# gph0 (zboot.veille=essai ; docs/seances/seance-gph0-051.md). Le bus I2C de la lampe
# (USI10, hsi2c@10920000) a ses broches sous PERIC1 : on vérifie qu'il marche
# encore après une veille. Écrit pour ztOS beyond1lte par x13alx, avec Claude
# (Anthropic), 2026-12-07, ztOS 0.5.1. (capteurs.sh k3 fait la même chose sur
# le BOOT d'essai unique ; il refuse ce BOOT-ci.)
#
#   sh ~/veille-essai/gph-lampe.sh        après gph.sh apres
#
# Écrit ~/gph-lampe.txt, terminé par FIN. Le module servi
# (s2mpb02-flash-b1lte.ko, empreinte de SHA256SUMS vérifiée) est chargé deux
# fois, puis retiré :
#   1. dry=1 (son défaut) : il lit le S2MPB02 et n'écrit rien ; le bus répond ;
#   2. après un « oui », dry=0 : la lampe au niveau 1 pendant 3 s, puis 0.
#      ÉCRITURE dans le PMIC : FLED_CTRL1 0x12 (bits 7:6 et 3) et FLED_CUR1
#      0x14 (bits 3:0), les seuls registres que le pilote écrit
#      (kernel/beyond1lte/flash, test-flash-b1lte.sh A4) ; niveau 1 : le plus
#      bas de la table torch du DT relevé.
# Rien d'autre : ni devmem, ni veille.
set -u
OUT=$HOME/gph-lampe.txt
V=$(cd "$(dirname "$0")" && pwd)
KO=$V/s2mpb02-flash-b1lte.ko
LED=/sys/class/leds/white:torch
ECARTS=0
: > "$OUT"
trap 'echo "ecarts : $ECARTS" >> "$OUT"; echo FIN >> "$OUT"' EXIT
w() { echo "$*" >> "$OUT"; }
ok() { w "ok     $*"; }
ko() { w "ECART  $*"; ECARTS=$((ECARTS + 1)); }
chk() { case "$2" in $3) ok "$1 : $2" ;; *) ko "$1 : « $2 » (attendu $3)" ;; esac; }
arret() { w "ARRET : $*"; exit 1; }
retire() { [ ! -d /sys/module/s2mpb02_flash_b1lte ] || sudo rmmod s2mpb02_flash_b1lte || ko "rmmod refuse"; }

w "gph-lampe.sh $(date '+%F %T')"
sudo -v || arret "sudo refusé"
chk "zboot.veille" "$(grep -o 'zboot\.veille=[a-z]*' /proc/cmdline)" 'zboot.veille=essai'
chk "empreinte du module" "$(cd "$V" && grep ' s2mpb02-flash-b1lte.ko$' SHA256SUMS | sha256sum -c - 2>&1 | tail -n 1)" '*: OK'
chk "vermagic" "$(modinfo -F vermagic "$KO" 2>/dev/null | cut -d' ' -f1)" "$(uname -r)"
chk "module pas encore charge" "$([ -d /sys/module/s2mpb02_flash_b1lte ] && echo charge || echo non)" non
chk "veille deja faite a ce demarrage" "$(cat /sys/power/suspend_stats/success 2>/dev/null)" '[1-9]*'
[ "$ECARTS" = 0 ] || arret "$ECARTS ecart(s) : rien n'a été chargé"

# 1. dry=1 : lectures seulement
echo "gph-lampe: debut $(date +%T)" | sudo tee /dev/kmsg >/dev/null
sudo insmod "$KO" || arret "insmod dry=1 refusé"
sleep 1
D=$(sudo dmesg | sed -n '/gph-lampe: debut/,$p')
chk "dry=1 : le S2MPB02 repond (white:torch present)" "$([ -e "$LED/brightness" ] && echo present || echo absent)" present
chk "aucune erreur du bus I2C" "$(echo "$D" | grep -c -i -E '10920000\.i2c.*(timeout|error)|s2mpb02.*(error|fail|-110|-6\b)')" 0
echo "$D" | grep -i 's2mpb02' | tail -n 20 >> "$OUT"
retire
[ "$ECARTS" = 0 ] || arret "$ECARTS ecart(s) en dry=1 : la lampe n'est pas allumee"

# 2. dry=0 : niveau 1, 3 s
printf 'Lampe au niveau 1 pendant 3 s (ecriture dans le PMIC, registres 0x12 et 0x14) ? oui/non : '
read -r rep
case $rep in
oui) ;;
*) w "REFUS : lampe pas allumee (reponse « $rep »)"; ko "lampe pas faite"; exit 1 ;;
esac
echo "Flash vers le plafond. Debut dans 3 s."; sleep 3
sudo insmod "$KO" dry=0 || arret "insmod dry=0 refusé"
sleep 1
if [ -e "$LED/brightness" ]; then
	echo 1 | sudo tee "$LED/brightness" >/dev/null && w "ecrit : niveau 1"
	sleep 3
	echo 0 | sudo tee "$LED/brightness" >/dev/null && w "ecrit : niveau 0" || ko "extinction refusee (appui long sur Power si la lampe reste allumee)"
	chk "niveau relu" "$(cat "$LED/brightness" 2>/dev/null)" 0
else
	ko "white:torch absent en dry=0"
fi
retire
chk "aucune erreur du bus I2C (dry=0)" "$(sudo dmesg | sed -n '/gph-lampe: debut/,$p' | grep -c -i -E '10920000\.i2c.*(timeout|error)|s2mpb02.*(error|fail|-110|-6\b)')" 0
w "a noter par x13alx : lampe allumee 3 s puis eteinte (oui/non)"
w "suite : sh ~/veille-essai/defaire.sh, puis Odin et le BOOT normal"

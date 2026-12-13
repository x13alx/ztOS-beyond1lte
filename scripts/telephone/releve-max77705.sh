#!/bin/sh
# releve-max77705.sh : relevé de la MAX77705 tel que S-Boot la laisse, marche 0
# de la ligne 4 de la 0.5.2 (docs/versions/052-max77705.md, section 2). Écrit
# pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12.
#
#   sudo sh releve-max77705.sh ETIQUETTE      ETIQUETTE : cable ou sans-cable
#
# Sur le téléphone (ztOS 0.5.1). Sortie à l'écran et dans
# ./releve-max77705-ETIQUETTE-AAAAMMJJ-HHMMSS.txt, à rapporter dans
# releves/052-max77705/ du PC (hors Git). Aucun identifiant n'y figure : la
# ligne de commande du noyau n'est pas copiée (elle porte le numéro de série),
# seul zboot.chg= en est extrait.
#
# LECTURE SEULE. Une seule commande touche la puce : « i2ctransfer -y BUS
# w1@ADR REG r1|r2 », c'est-à-dire écrire le POINTEUR de registre puis lire
# (la même forme que zbatt, zcharge et zbatt-pub). Jamais i2cset, jamais
# l'option -f, jamais devmem, aucun module chargé.
# I2C_RDWR n'est pas refusé quand un pilote tient l'adresse
# (drivers/i2c/i2c-dev.c de 7.3.7 l.409-414 : seul I2C_SLAVE vérifie) : le
# relevé marche aussi après la marche 2.
#
# Registres NON lus, parce que leur lecture les efface (interruptions en
# attente) : 0x66:0x22 INTSRC, 0x66:0x24 SYSTEM_INT, 0x69:0xb0 CHG_INT,
# 0x25:0x02 à 0x25:0x05 (UIC_INT, CC_INT, PD_INT, VDM_INT). Le registre 0x00
# de la jauge (STATUS) ne s'efface pas à la lecture (max17042_battery.c le
# remet à zéro par une écriture, dans max17042_thread_handler).
#
# Ce que zchg a déjà touché depuis le démarrage (zchg-b1lte.sh) : CNFG_09
# (0xc0) et CNFG_02 (0xb9) en modes man, reel et afc, et la relance du chien
# de garde (CNFG_06 0xbd bits 1:0). Le reste est l'état de S-Boot. Pour avoir
# aussi ces deux registres bruts : démarrer en zboot.chg=dry ou zboot.chg=off.
set -u
ET=${1:-}
case $ET in cable|sans-cable) ;; *) echo "usage : sudo sh releve-max77705.sh cable|sans-cable" >&2; exit 2 ;; esac
command -v i2ctransfer >/dev/null || { echo "REFUS : i2ctransfer absent" >&2; exit 1; }

# le bus par son contrôleur (15d60000, hsi2c CMGP3), jamais par son numéro
BUS=
for a in /sys/bus/i2c/devices/i2c-*; do
	case $(readlink -f "$a") in */15d60000.i2c/*) BUS=${a##*/i2c-} ;; esac
done
[ -n "$BUS" ] || { echo "REFUS : bus 15d60000.i2c introuvable (pilote i2c-exynos5 non chargé ?) ; rien n'est chargé ici" >&2; exit 1; }
[ -e "/dev/i2c-$BUS" ] || { echo "REFUS : /dev/i2c-$BUS absent" >&2; exit 1; }

F=./releve-max77705-$ET-$(date +%Y%m%d-%H%M%S).txt

r8() {	# r8 ADR REG : un octet, ou « ?? »
	v=$(i2ctransfer -y "$BUS" "w1@$1" "$2" r1 2>/dev/null) || v="??"
	printf '%s:%s %s\n' "$1" "$2" "$v"
}
r16() {	# r16 REG : un mot de la jauge, petit-boutiste, ou « ?? »
	set -- "$1" $(i2ctransfer -y "$BUS" w1@0x36 "$1" r2 2>/dev/null)
	if [ $# -eq 3 ]; then printf '0x36:%s 0x%02x%02x\n' "$1" $(($3)) $(($2)); else printf '0x36:%s ??\n' "$1"; fi
}

releve() {
echo "==== releve-max77705 $ET, $(date '+%Y-%m-%d %H:%M:%S'), bus i2c-$BUS"
echo "noyau $(uname -r) ; $(grep -o 'zboot\.chg=[^ ]*' /proc/cmdline || echo 'zboot.chg absent')"
echo "zchg : $(cat /run/zchg.pid 2>/dev/null || echo 'pas de pid') ; S-Boot chg : $(cat /run/zboot.chg-sboot 2>/dev/null || echo '-')"
echo "pilotes liés sur le bus : $(ls /sys/bus/i2c/devices/ | grep "^$BUS-" | tr '\n' ' ')"
echo "alimentations : $(ls /sys/class/power_supply 2>/dev/null | tr '\n' ' ')"

echo "==== 0x66 cœur (8 bits)"
for g in 0x00 0x01 0x02 0x03 0x08 0x10 0x11 0x23 0x25 0x26 0x27 0x28 0x29 0x4c 0x4f; do r8 0x66 $g; done
echo "==== 0x66 voyants 0x30-0x36 (aucun voyant sur le S10 d'après 06-live.dts)"
for g in 0x30 0x31 0x32 0x33 0x34 0x35 0x36; do r8 0x66 $g; done
echo "==== 0x69 chargeur (8 bits), 0xb1 à 0xc6"
for g in 0xb1 0xb2 0xb3 0xb4 0xb5 0xb6 0xb7 0xb8 0xb9 0xba 0xbb 0xbc 0xbd 0xbe 0xbf 0xc0 0xc1 0xc2 0xc3 0xc4 0xc5 0xc6; do r8 0x69 $g; done
echo "==== 0x36 jauge (16 bits)"
for g in 0x00 0x01 0x02 0x03 0x05 0x06 0x08 0x09 0x0a 0x0b 0x13 0x17 0x18 0x1d 0x1e 0x23 0x28 0x29 0x2a 0x2b 0x2e 0x2f 0x3a 0xb2 0xbb; do r16 $g; done
echo "==== 0x25 prise USB-C (8 bits ; pas 0x02-0x05)"
for g in 0x00 0x01 0x06 0x07 0x08 0x09 0x0a 0x0b 0x0c 0x0d 0x0e; do r8 0x25 $g; done
echo "==== FIN"
}
releve > "$F.part" 2>&1
mv "$F.part" "$F"
cat "$F"
echo "relevé : $F"

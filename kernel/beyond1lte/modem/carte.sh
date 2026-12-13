#!/bin/sh
# carte.sh : la carte SIM vue par la RIL, en LECTURE SEULE. Écrit pour ztOS
# beyond1lte le 2026-12-10 (branche modem-052 ; docs/etudes/etude-modem.md,
# section 18).
#
#   sudo sh carte.sh               ~/modem-carte.txt
#
# Ne lance rien : il faut un rild-lite qui tourne déjà (modem.sh reel, sur un
# BOOT avec binder et un module du modem construit pour ce noyau). Sans sa
# socket, l'étape n'est pas faite (« VERDICT carte : PAS FAITE ») et rien
# d'autre n'est tenté. Avec elle : zreseau.py carte (GET_IMSI, demande 11, sous
# les deux formes raw0 11 et raws 11 -), qui ne change aucun réglage du modem.
#
# Règle 3 : de l'identité de la carte, seuls MCC et MNC sortent (zreseau.py) ;
# en plus, chaque ligne passe par masque() (suites de 9 chiffres ou plus,
# lignes nommant imei/imsi/iccid/msisdn/serial).
#
# Variables d'ESSAI (scripts/test-revision-b1lte.sh) : ZRESEAU_SOCK (la socket),
# CARTE_HOME (dossier du fichier de sortie), CARTE_ESSAI=1 (pas de contrôle de
# root), CARTE_PY (l'interpréteur).
set -u
D=$(cd "$(dirname "$0")" && pwd)
ESSAI=${CARTE_ESSAI:-0}
PY=${CARTE_PY:-python3}
SOCK=${ZRESEAU_SOCK:-/dev/socket/zril}
if [ -n "${CARTE_HOME:-}" ]; then H=$CARTE_HOME
elif [ -n "${SUDO_USER:-}" ]; then H=$(getent passwd "$SUDO_USER" | cut -d: -f6)
else H=$HOME; fi
OUT=$H/modem-carte.txt

masque() {
	sed -E -e '/[Ii][Mm][Ee][Ii]|[Ii][Mm][Ss][Ii]|[Ii][Cc][Cc][Ii][Dd]|[Mm][Ss][Ii][Ss][Dd][Nn]|[Ss][Ee][Rr][Ii][Aa][Ll]/d' \
		-e 's/[0-9]{9,}/[masque]/g' -e 's/([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}/[masque]/g'
}
dit() { printf '%s\n' "$*" | masque >> "$OUT.tmp"; }
fin() {	# fin CONFORME|ARRET
	echo "== resultat : $1" >> "$OUT.tmp"
	echo FIN >> "$OUT.tmp"
	mv -f "$OUT.tmp" "$OUT"; sync
	[ -n "${SUDO_USER:-}" ] && chown "$SUDO_USER" "$OUT" 2>/dev/null
	echo "carte.sh : $OUT ($1)"
	[ "$1" = CONFORME ]; exit $?
}

[ "$ESSAI" = 1 ] || [ "$(id -u)" = 0 ] || { echo "carte.sh : a lancer avec sudo" >&2; exit 1; }
: > "$OUT.tmp"
dit "carte.sh $(date '+%Y-%m-%d %H:%M:%S') (lecture seule)"
dit "noyau : $(uname -r) $(uname -v | cut -d' ' -f1)"
[ -s "$D/zreseau.py" ] || { dit "ARRET zreseau.py absent"; fin ARRET; }
if [ ! -S "$SOCK" ]; then
	dit "rild-lite ne tourne pas ($SOCK absente) : le modem n'est pas lance"
	dit "VERDICT carte : PAS FAITE (lancer d'abord modem.sh reel, sur un BOOT avec binder)"
	fin CONFORME
fi
ZRESEAU_SOCK=$SOCK "$PY" -I "$D/zreseau.py" carte 2>&1 | masque >> "$OUT.tmp"
v=$(sed -n 's/^VERDICT-CARTE //p' "$OUT.tmp" | tail -n 1)
case $v in
raws|raw0|les-deux|aucune) dit "carte : $v" ; fin CONFORME ;;
*) dit "ARRET zreseau.py carte sans verdict (${v:-rien})"; fin ARRET ;;
esac

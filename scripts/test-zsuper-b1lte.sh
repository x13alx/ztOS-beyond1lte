#!/bin/sh
# Test à vide de kernel/beyond1lte/zsuper-b1lte.sh (2026-11-22), dans WSL.
#
#   scripts/test-zsuper-b1lte.sh COPIE [SHELL]
#
# COPIE : les 1 premiers Mio (au moins) de la partition `system` (sda25),
# HORS DÉPÔT (copie de travail de A:\Sauvegardes\...\system-sda25.img ;
# l'original n'est jamais ouvert en écriture). Elle n'est pas modifiée :
# chaque cas abîmé travaille sur sa propre copie dans un dossier temporaire.
# SHELL : le shell qui lance zsuper-b1lte (dash par défaut ; busybox sh si
# disponible).
#
#   a  copie intacte : exactement les décalages de lpdump (relevé du
#      2026-11-21, releves/12-prerequis-ztos.txt l.724-728), code 0
#   b  magic de la géométrie abîmé       -> rien sur stdout, code 1
#   c  somme de la géométrie abîmée      -> code 1
#   d  somme de l'en-tête abîmée         -> code 1
#   e  un octet des tables (nom) abîmé   -> code 1
#   f  copie tronquée à 8 Kio            -> code 1
#   g  argument qui n'est pas un fichier -> code 1
#   h  deux arguments                    -> code 2
#   i  /sys factice sans PARTNAME=system -> code 1
#   j  /sys factice avec deux PARTNAME=system -> code 1
#   k  la copie n'a pas changé (SHA-256 avant / après)
set -u
IMG=${1:?copie des 1 premiers Mio de sda25}
SH=${2:-dash}
cd "$(dirname "$0")/.."
Z=$PWD/kernel/beyond1lte/zsuper-b1lte.sh
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
FAIL=0
ok() { echo "  ok  $*"; }
ko() { echo "  KO  $*"; FAIL=1; }
before=$(sha256sum "$IMG" | cut -d' ' -f1)

run() { OUT=$("$SH" "$Z" "$@" 2>"$T/err"); CODE=$?; }
expect() {	# cas code-attendu
	if [ "$CODE" = "$2" ] && { [ "$2" = 0 ] || [ -z "$OUT" ]; }; then
		ok "$1 (code $CODE$( [ "$2" = 0 ] || echo ", $(head -n1 "$T/err")"))"
	else
		ko "$1 : code $CODE, sortie [$OUT], erreur [$(cat "$T/err")]"
	fi
}
# abîme une copie : $1 = nom, $2 = décalage (un octet inversé)
damage() {
	cp "$IMG" "$T/$1.img"
	b=$(od -An -t u1 -j "$2" -N 1 "$T/$1.img" | tr -d ' ')
	printf "$(printf '\\%03o' $((255 - b)))" | dd of="$T/$1.img" bs=1 seek="$2" conv=notrunc 2>/dev/null
}

echo "a : copie intacte"
run "$IMG"
WANT="system 1048576 1123938304
vendor 1124990976 197005312
product 1322057728 2891358208
odm 4213440512 1011712
system_ext 4214489088 1119277056"
expect a 0
[ "$OUT" = "$WANT" ] && ok "a : décalages et tailles = lpdump" || ko "a : sortie [$OUT]"

echo "b-e : métadonnées abîmées"
damage b 4096;  run "$T/b.img"; expect "b magic géométrie" 1
damage c 4104;  run "$T/c.img"; expect "c somme géométrie" 1
damage d 12300; run "$T/d.img"; expect "d somme en-tête" 1
damage e 12416; run "$T/e.img"; expect "e octet des tables" 1

echo "f-h : arguments"
head -c 8192 "$IMG" > "$T/f.img"; run "$T/f.img"; expect "f tronquée" 1
run "$T"; expect "g dossier" 1
run "$IMG" "$IMG"; expect "h deux arguments" 2

echo "i-j : recherche par PARTNAME (/sys factice)"
mkdir -p "$T/sys0/class/block/sda1" "$T/sys2/class/block/sda7" "$T/sys2/class/block/sdb3"
printf 'DEVNAME=sda1\nPARTNAME=userdata\n' > "$T/sys0/class/block/sda1/uevent"
printf 'DEVNAME=sda7\nPARTNAME=system\n' > "$T/sys2/class/block/sda7/uevent"
printf 'DEVNAME=sdb3\nPARTNAME=system\n' > "$T/sys2/class/block/sdb3/uevent"
OUT=$(ZSUPER_SYS=$T/sys0 "$SH" "$Z" 2>"$T/err"); CODE=$?; expect "i aucune partition system" 1
OUT=$(ZSUPER_SYS=$T/sys2 "$SH" "$Z" 2>"$T/err"); CODE=$?; expect "j deux partitions system" 1

echo "k : copie inchangée"
[ "$(sha256sum "$IMG" | cut -d' ' -f1)" = "$before" ] && ok "k : SHA-256 identique" || ko "k : copie modifiée"

echo
if [ $FAIL = 0 ]; then echo "TOUT OK"; else echo "ECHECS"; exit 1; fi

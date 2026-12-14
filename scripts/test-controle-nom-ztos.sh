#!/bin/bash
# Test de scripts/controle-nom-ztos.sh (l'ancien nom du système refusé dans
# l'image, décision de x13alx du 2026-12-13). Sans root, sans téléphone.
# Écrit pour ztOS beyond1lte, 2026-12-13.
#
#   bash scripts/test-controle-nom-ztos.sh
set -u
D=$(cd "$(dirname "$0")/.." && pwd)
C=$D/scripts/controle-nom-ztos.sh
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
KO=0
ok() { echo "OK  $*"; }
ko() { echo "KO  $*"; KO=$((KO + 1)); }
racine() { rm -rf "${T:?}/r"; mkdir -p "$T/r/etc" "$T/r/usr/local/bin"
	printf 'NAME="ztOS"\nPRETTY_NAME="ztOS 0.5.2.4 alpha"\n' > "$T/r/etc/os-release"
	printf '\177ELF\0\0ztmetro\0ztOS\0based on arch linux arm\0' > "$T/r/usr/local/bin/ztmetro"; }
oui() { OUT=$(bash "$C" "$T/r" 2>&1); [ $? = 0 ] && grep -qx NOM_ZTOS_OK <<<"$OUT" && ok "$1" || ko "$1 : $OUT"; }
non() { OUT=$(bash "$C" "$T/r" 2>&1); [ $? = 1 ] && grep -q NOM_ZTOS_REFUS <<<"$OUT" && ok "$1" || ko "$1 : $OUT"; }

racine; oui "racine propre (ztOS, ztmetro, ztMETRO) acceptée"
racine; echo 'ztMETRO 1.0' > "$T/r/etc/ztmetro.txt"; oui "« ztMETRO » (l'interface) accepté"
racine; printf '\177ELF\0ZT Metro OS\0' > "$T/r/usr/local/bin/ztmetro"; non "« ZT Metro OS » dans un binaire refusé"
racine; echo 'PRETTY_NAME="ZT Metro OS 0.5.2"' > "$T/r/etc/os-release"; non "« ZT Metro OS » dans os-release refusé"
racine; echo 'ztMetro OS' > "$T/r/etc/a"; non "« ztMetro OS » refusé"
racine; echo 'zt metro' > "$T/r/etc/a"; non "« zt metro » refusé"
racine; echo 'ZT-Metro' > "$T/r/etc/a"; non "« ZT-Metro » refusé"
OUT=$(bash "$C" 2>&1); [ $? = 2 ] && ok "usage : code 2" || ko "usage : $OUT"
grep -qF 'controle-nom-ztos.sh" "$R" || die' "$D/scripts/build-b1lte-image.sh" &&
	ok "build-b1lte-image appelle le contrôle et s'arrête sur un refus" || ko "contrôle absent de build-b1lte-image"
echo
[ "$KO" = 0 ] && echo "NOM_ZTOS_TEST_OK" || { echo "$KO KO"; exit 1; }

#!/bin/bash
# Contrôle d'une installation de ztOS en forme B avant de la donner à x13alx :
# l'image du système (EROFS ZR_SYS, faite par build-b1lte-image.sh
# --partitions deux) et l'image BOOT qui l'accompagne vont ensemble, et disent
# la version du dépôt. Écrit pour ztOS beyond1lte, 2026-12-12 (branche
# 052-formeb, écart E1 du relevé de la forme B : l'image du système avait été
# faite avec le BOOT #94, et c'est le #97 qui a été installé avec elle ;
# os-release disait donc « #94 », et 0.5.1).
#
#   bash scripts/controle-installation-b1lte.sh SYSTEME.img BOOT.img
#
# Une seule source pour chaque chose, rien de recopié à la main :
# - la version : le fichier VERSION du dépôt (scripts/version.sh), mise dans
#   os-release par les balises à la construction de l'image ;
# - le noyau et son numéro #N : le dossier NOM.modules de la construction du
#   BOOT, dont build-b1lte-image.sh tire ZTOS_KERNEL d'os-release et la ligne
#   « noyau …, image BOOT <empreinte> » de /etc/ztos-build.
# Ce script relit tout cela DANS l'image (dump.erofs, sans montage) et le
# compare à VERSION et au BOOT donné : même version ; ZTOS_KERNEL et
# /etc/ztos-build disent le même « KREL #N » ; l'empreinte du BOOT est celle
# que /etc/ztos-build a notée ; la bannière du noyau dans le BOOT est
# « Linux version KREL (x13alx@ztos) … #N SMP » (ztos_banniere).
# Code 0 et CONTROLE_INSTALLATION_OK si tout va ensemble ; code 1 sinon, avec
# la raison. Lecture seule.
# Variable : ZTOS_VERSION_FILE (scripts/version.sh), pour les essais.
set -uo pipefail
D=$(cd "$(dirname "$0")/.." && pwd)
die() { echo "controle-installation : $*" >&2; exit 1; }
[ $# = 2 ] || { echo "usage : controle-installation-b1lte.sh SYSTEME.img BOOT.img" >&2; exit 2; }
S=$1 B=$2
. "$D/scripts/version.sh" || die "VERSION illisible"
command -v dump.erofs >/dev/null || die "dump.erofs absent (paquet erofs-utils)"
[ -f "$S" ] || die "image du système absente : $S"
[ -f "$B" ] || die "image BOOT absente : $B"
[ "$(od -v -An -tx1 -j 1024 -N 4 "$S" | tr -d ' ')" = e2e1f5e0 ] || die "$S n'est pas un EROFS"
[ "$(od -v -An -tx1 -j 1088 -N 16 "$S" | tr -d ' ')" = 5a525f53595300000000000000000000 ] || die "$S n'a pas l'étiquette ZR_SYS"

lit() { dump.erofs --cat --path="$1" "$S" 2>/dev/null; }
o=$(lit /etc/os-release) && [ -n "$o" ] || die "pas de /etc/os-release dans l'image"
[ "$o" = "$(lit /usr/lib/os-release)" ] || die "/etc/os-release et /usr/lib/os-release diffèrent dans l'image"
champ() { sed -n "s/^$1=\"\(.*\)\"\$/\1/p" <<<"$o"; }
for c in PRETTY_NAME VERSION VERSION_ID ZTOS_KERNEL; do
	[ "$(grep -c "^$c=" <<<"$o")" = 1 ] || die "os-release : $c absent ou en double"
done
[ "$(champ VERSION_ID)" = "$ZTOS_VERSION_ID" ] && [ "$(champ VERSION)" = "$ZTOS_PRETTY" ] &&
	[ "$(champ PRETTY_NAME)" = "ztOS $ZTOS_PRETTY" ] ||
	die "l'image dit « $(champ VERSION) », le dépôt (VERSION) dit « $ZTOS_PRETTY » : image à refaire"
k=$(champ ZTOS_KERNEL)
[[ $k =~ ^([0-9A-Za-z.+_-]+)\ \#([0-9]+)$ ]] || die "ZTOS_KERNEL illisible : « ${k:0:60} »"
KREL=${BASH_REMATCH[1]} N=${BASH_REMATCH[2]}
case $KREL in *"$ZTOS_KSUFFIX") ;; *) die "noyau $KREL : pas le suffixe $ZTOS_KSUFFIX de VERSION" ;; esac
# 2026-12-13 : l'image est construite pour le BOOT que VERSION nomme
# (ZTOS_BOOT) ; la version de l'image et celle du noyau n'ont pas à être égales
[ -z "${ZTOS_BOOT:-}" ] || [ "$N" = "$ZTOS_BOOT" ] ||
	die "l'image est faite pour le BOOT #$N, VERSION attend le BOOT #$ZTOS_BOOT"

zb=$(lit /etc/ztos-build) && [ -n "$zb" ] || die "pas de /etc/ztos-build dans l'image"
l=$(grep '^noyau ' <<<"$zb")
[ "$(grep -c . <<<"$l")" = 1 ] || die "/etc/ztos-build : ligne « noyau » absente ou en double"
[[ $l =~ ^noyau\ (.+\ \#[0-9]+),\ image\ BOOT\ ([0-9a-f]{16}),\ modules\ [0-9a-f]{16}$ ]] ||
	die "/etc/ztos-build : ligne « noyau » illisible"
[ "${BASH_REMATCH[1]}" = "$k" ] || die "/etc/ztos-build dit « ${BASH_REMATCH[1]} », os-release « $k »"
hb=${BASH_REMATCH[2]}
h=$(sha256sum < "$B" | cut -c1-16)
nb=$(grep -a -o 'Linux version [[:print:]]*' -- "$B" | grep -o ' #[0-9]* SMP ' | head -n 1 | tr -dc '0-9')
[ "$h" = "$hb" ] ||
	die "l'image du système a été faite pour le BOOT $hb… ($k), le BOOT donné est $h… (#${nb:-?}) : image à refaire avec ce BOOT"
ztos_banniere "$B" "$KREL" "$N" || die "la bannière du noyau du BOOT n'est pas « $KREL (x13alx@ztos) #$N »"
echo "systeme : ztOS $ZTOS_PRETTY, noyau $k ; BOOT $h… : bannière $KREL #$N"
echo "CONTROLE_INSTALLATION_OK"

#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# navigateur-wpe-appli-arm64 : le programme ztnavigateur entier construit en
# arm64 comme l'étape d'image le fera (make navigateur check-navigateur dans
# la racine émulée du shell 3, WPE présent : appli.mk prend la couche WPE),
# avec les paquets de WPE superposés (même méthode que
# scripts/navigateur-wpe-arm64.sh). Sert aussi à la séance du navigateur sur
# le téléphone (applis/navigateur/essais/seance/LISEZ-MOI.md) : le programme
# est rangé dans le lot, ~/src/s26-essai-wpe/ztnavigateur-wpe.
#
#   bash scripts/navigateur-wpe-appli-arm64.sh   (dans WSL ; quelques minutes)
#
# Rien n'est écrit dans la racine ni dans le dépôt. Écrit pour ztOS
# beyond1lte, 2026-12-14 (shell 26, suite 1).
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
ROOTFS=${ROOTFS:-$HOME/src/b1-image/root}
LOT=${LOT:-$HOME/src/s26-essai-wpe}
die() { echo "navigateur-wpe-appli-arm64 : $*" >&2; exit 1; }
[ "$(id -u)" != 0 ] || die "à lancer SANS root"
[ -x "$ROOTFS/usr/bin/gcc" ] || die "pas de gcc dans $ROOTFS"
[ -f "$LOT/dev/.fait" ] || die "paquets de WPE non dépliés : scripts/navigateur-wpe-arm64.sh d'abord"
A=$(bash "$SRC/scripts/banc-natif.sh" arbre | tail -1)
[ -f "$A/core/zrnmetrocore.c" ] || die "arbre corrigé introuvable"

T=$(mktemp -d "${TMPDIR:-/tmp}/zt-wpe-appli.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
mkdir -p "$T/ztmetro"
cp -a "$SRC/applis" "$T/applis"
(cd "$A" && find core retro -name '*.[ch]' -print0 | cpio -0 -pdm --quiet "$T/ztmetro")
cat > "$T/dedans.sh" <<'DEDANS'
set -u
cd /tmp/zt/applis
make -j"$(nproc)" ZTMETRO=/tmp/zt/ztmetro O=/tmp/zt/o navigateur > /tmp/zt/make.log 2>&1
echo $? > /tmp/zt/make.rc
make ZTMETRO=/tmp/zt/ztmetro O=/tmp/zt/o check-navigateur > /tmp/zt/check.log 2>&1
echo $? > /tmp/zt/check.rc
make -n ZTMETRO=/tmp/zt/ztmetro O=/tmp/zt/o DESTDIR=/tmp/zt/dest install 2>/dev/null | grep -c "ztnavigateur" > /tmp/zt/install.n
DEDANS
if unshare -r -m --propagation private bash -s "$ROOTFS" "$LOT/dev" "$T" <<'NS'
set -eu
R=$1 D=$2 T=$3
mount --bind "$R" "$R"
mount -t overlay overlay -o ro,lowerdir="$D/usr:$R/usr" "$R/usr"
mount -o remount,bind,ro "$R"
mount -t tmpfs tmpfs "$R/tmp"
mkdir "$R/tmp/zt"
mount --bind "$T" "$R/tmp/zt"
mount --rbind /dev "$R/dev"
mount --rbind /proc "$R/proc"
chroot "$R" /usr/bin/env -i PATH=/usr/bin HOME=/tmp/zt LANG=C.UTF-8 /bin/bash /tmp/zt/dedans.sh
NS
then :; fi
cp "$T/make.log" "$LOT/ztnavigateur-wpe.make.log"
rc=$(cat "$T/make.rc" 2>/dev/null || echo "?")
av=$(grep -c "navigateur/.*warning:" "$T/make.log" || true)
ok=0 ko=0
if [ "$rc" = 0 ] && [ -x "$T/o/bin/ztnavigateur" ] && grep -q "vueweb-wpe" "$T/make.log"; then
	cp "$T/o/bin/ztnavigateur" "$LOT/ztnavigateur-wpe"
	echo "OK  ztnavigateur avec la couche WPE (appli.mk l'a prise seul), arm64 : $LOT/ztnavigateur-wpe ($(du -k "$LOT/ztnavigateur-wpe" | cut -f1) Ko ; $av avertissement(s) dans navigateur/)"
	ok=$((ok + 1))
else
	echo "KO  construction : code $rc, ou sans la couche WPE (journal : $LOT/ztnavigateur-wpe.make.log)"
	grep -E "error|\*\*\*" "$T/make.log" | head -15
	ko=$((ko + 1))
fi
if [ "$(cat "$T/check.rc" 2>/dev/null)" = 0 ]; then
	echo "OK  check-navigateur sous WPE : $(grep -E '^== |^AV' "$T/check.log" | tr '\n' ' ')"
	ok=$((ok + 1))
else
	echo "KO  check-navigateur sous WPE :"
	grep -E "^KO|error|\*\*\*" "$T/check.log" | head -10
	ko=$((ko + 1))
fi
if [ "$(cat "$T/install.n" 2>/dev/null)" -gt 0 ] 2>/dev/null; then
	echo "OK  make install installerait ztnavigateur (INSTALLER := oui sous WPE)"
	ok=$((ok + 1))
else
	echo "KO  make install n'installerait pas ztnavigateur"
	ko=$((ko + 1))
fi
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]

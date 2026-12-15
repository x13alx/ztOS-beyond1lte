#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-14
#
# construire-libcamera-b1lte : construit nos paquets libcamera
# (paquets/libcamera/PKGBUILD) dans une racine Arch Linux ARM aarch64 (qemu par
# binfmt, comme scripts/build-b1lte-image.sh), et les range avec leurs
# empreintes. 0.6, shell 12 (docs/versions/06-journal-s12-camera.md, vague 2,
# lot 2). Rien n'est écrit dans le dépôt ni sur le téléphone.
#
#   sudo bash scripts/construire-libcamera-b1lte.sh            (dans WSL)
#
# Durée attendue (qemu, 20 cœurs) : 45 min à 1 h 30 la première fois (racine,
# dépendances, compilation), 30 à 60 min ensuite. À annoncer (règle 13).
# Variables : RACINE (défaut ~/src/paquets-arm64/racine, gardée d'une fois sur
# l'autre), SORTIE (défaut ~/src/paquets-ztos/libcamera), TAR (l'archive
# ArchLinuxARM-aarch64-latest.tar.gz, défaut celle de ~/src/b1-image).
# Sortie : *.pkg.tar.* et SHA256SUMS dans SORTIE ; l'empreinte du correctif
# vérifiée par makepkg (sha512sums du PKGBUILD).
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
UHOME=$(getent passwd "${SUDO_USER:-$USER}" | cut -d: -f6)
RACINE=${RACINE:-$UHOME/src/paquets-arm64/racine}
SORTIE=${SORTIE:-$UHOME/src/paquets-ztos/libcamera}
TAR=${TAR:-$UHOME/src/b1-image/ArchLinuxARM-aarch64-latest.tar.gz}
P=$SRC/paquets/libcamera
die() { echo "construire-libcamera: $*" >&2; exit 1; }
say() { echo "construire-libcamera: $*"; }

[ "$(id -u)" = 0 ] || die "à lancer en root (chroot) : sudo bash $0"
[ -s "$P/PKGBUILD" ] && [ -s "$P/0001-ztos-galaxy-s10.patch" ] || die "paquets/libcamera incomplet"
BF=/proc/sys/fs/binfmt_misc/qemu-aarch64
[ -r "$BF" ] && [ "$(head -n 1 "$BF")" = enabled ] || die "pas de binfmt qemu-aarch64 actif (voir build-b1lte-image.sh)"
case $(realpath -m "$RACINE") in
/ | /mnt/* | "$SRC" | "$SRC"/*) die "RACINE=$RACINE : ni la racine, ni /mnt, ni le dépôt" ;;
esac

ch() { chroot "$RACINE" /usr/bin/env -i PATH=/usr/bin HOME=/root LANG=C.UTF-8 "$@"; }
montages() {
	for m in proc sys dev; do mountpoint -q "$RACINE/$m" || mount --rbind "/$m" "$RACINE/$m"; done
	cp -L /etc/resolv.conf "$RACINE/etc/resolv.conf"
}
demonte() {
	for m in dev sys proc; do mountpoint -q "$RACINE/$m" && umount -R "$RACINE/$m" || true; done
}
trap demonte EXIT

if [ ! -x "$RACINE/usr/bin/pacman" ]; then
	[ -s "$TAR" ] || die "archive absente : $TAR (la construction de l'image la télécharge)"
	say "racine neuve : $RACINE"
	mkdir -p "$RACINE"
	bsdtar -xpf "$TAR" -C "$RACINE"
	montages
	ch sh -c 'pacman-key --init && pacman-key --populate archlinuxarm' > /dev/null
	ch pacman -Syu --noconfirm --needed base-devel git
	ch useradd -m constructeur
else
	montages
	ch pacman -Syu --noconfirm
fi

# les dépendances de construction, depuis le PKGBUILD lui-même
D=$(bash -c 'source "$1"; printf "%s\n" "${makedepends[@]}"' _ "$P/PKGBUILD")
# shellcheck disable=SC2086
ch pacman -S --noconfirm --needed $D

W=$RACINE/home/constructeur/libcamera
rm -rf "${W:?}"
mkdir -p "$W"
cp "$P/PKGBUILD" "$P/0001-ztos-galaxy-s10.patch" "$W/"
ch chown -R constructeur: /home/constructeur/libcamera
say "makepkg (qemu : long)"
ch su constructeur -c "cd ~/libcamera && MAKEFLAGS=-j$(nproc) makepkg --noconfirm --cleanbuild"

mkdir -p "$SORTIE"
rm -f "$SORTIE"/libcamera-ztos-*.pkg.tar.* "$SORTIE/SHA256SUMS"
cp "$W"/libcamera-ztos-*.pkg.tar.* "$SORTIE/"
(cd "$SORTIE" && sha256sum libcamera-ztos-*.pkg.tar.* > SHA256SUMS)
# le correctif est bien dans la bibliothèque
f=$(ls "$SORTIE"/libcamera-ztos-0*.pkg.tar.* | head -n 1)
bsdtar -xOf "$f" 'usr/lib/libcamera.so.*' 2>/dev/null | grep -aq 'zcam-csis-b1lte' ||
	die "libcamera.so construite sans notre récepteur (zcam-csis-b1lte)"
chown -R "${SUDO_USER:-root}:" "$SORTIE"
say "fait : $(ls "$SORTIE" | paste -sd' ')"

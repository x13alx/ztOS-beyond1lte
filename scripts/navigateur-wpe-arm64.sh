#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# navigateur-wpe-arm64 : la couche WPE du Navigateur (applis/navigateur/
# vueweb-wpe.c) compilée et essayée en arm64 contre le vrai WPE WebKit 2.54.4,
# dans la racine émulée du shell 3 (~/src/b1-image/root : gcc, make), par qemu.
# Ubuntu ne fournit pas WPE WebKit : le banc natif ne peut pas la lier.
#
# Les paquets de WPE (les 20 que l'image n'a pas, lot de l'essai de
# faisabilité, ~/src/s26-essai-wpe) sont dépliés entiers (en-têtes compris)
# dans ~/src/s26-essai-wpe/dev, une fois, puis superposés au /usr de la racine
# dans un espace de noms sans root ; la racine reste en lecture seule. Rien
# n'est écrit dans la racine ni dans le dépôt ; journaux dans $OUT.
#
#   bash scripts/navigateur-wpe-arm64.sh   (dans WSL ; quelques minutes, qemu)
#
# Prérequis : applis/navigateur/essais/faisabilite/prepare-lot-wpe.sh passé
# (paquets téléchargés et vérifiés). Variables : ROOTFS, LOT, OUT.
# Écrit pour ztOS beyond1lte, 2026-12-14 (shell 26, suite 1).
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
ROOTFS=${ROOTFS:-$HOME/src/b1-image/root}
LOT=${LOT:-$HOME/src/s26-essai-wpe}
OUT=${OUT:-$HOME/banc-natif/essais/navigateur-wpe-arm64}
die() { echo "navigateur-wpe-arm64 : $*" >&2; exit 1; }
[ "$(id -u)" != 0 ] || die "à lancer SANS root"
[ -x "$ROOTFS/usr/bin/gcc" ] || die "pas de gcc dans $ROOTFS"
[ -s "$LOT/liste.txt" ] || die "lot absent : prepare-lot-wpe.sh d'abord"
grep -q '^flags:.*F' /proc/sys/fs/binfmt_misc/qemu-aarch64 || die "pas de binfmt qemu-aarch64 (drapeau F)"

# 1. les paquets dépliés entiers (en-têtes, pkg-config), une fois
DEV=$LOT/dev
empreinte="schemas-$(sha256sum < "$LOT/liste.txt" | cut -c1-16)"
if [ "$(cat "$DEV/.fait" 2>/dev/null)" != "$empreinte" ]; then	# refait si la liste a changé
	rm -rf "${DEV:?}"
	mkdir -p "$DEV"
	while read -r _n _v _d fichier _reste; do
		bsdtar -xf "$LOT/paquets/$fichier" -C "$DEV" --no-same-owner \
			--exclude '.PKGINFO' --exclude '.MTREE' --exclude '.BUILDINFO' --exclude '.INSTALL'
	done < "$LOT/liste.txt"
	# les schémas GSettings de la racine et des paquets, compilés ensemble :
	# sans org.gnome.system.proxy (gsettings-desktop-schemas, lu par libproxy),
	# le processus réseau de WebKit avorte (vu le 2026-12-14). L'image les
	# compile par le crochet de pacman ; le lot du téléphone aussi.
	S=$DEV/usr/share/glib-2.0/schemas
	mkdir -p "$S"
	cp -n "$ROOTFS"/usr/share/glib-2.0/schemas/*.xml "$S/" 2>/dev/null || true
	glib-compile-schemas "$S" || die "schémas GSettings non compilés"
	echo "$empreinte" > "$DEV/.fait"
fi

# 2. les sources dans un dossier de travail, monté en /tmp/zt
A=$(bash "$SRC/scripts/banc-natif.sh" arbre | tail -1)
[ -f "$A/core/zrnmetrocore.h" ] || die "arbre corrigé introuvable"
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-wpe.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
mkdir -p "$T/nav/essais" "$T/core" "$T/commun" "$T/h" "$T/rt" "$T/pages" "$OUT"
chmod 700 "$T/rt"
cp "$SRC"/applis/navigateur/*.c "$SRC"/applis/navigateur/*.h "$T/nav/"
cp -r "$SRC/applis/navigateur/essais/wpe" "$T/nav/essais/"
cp "$A"/core/*.h "$T/core/"
cp "$SRC"/applis/commun/*.h "$T/commun/"
cp "$SRC/scripts/navigateur-wpe-arm64-dedans.sh" "$T/dedans.sh"
# le certificat de l'essai https : fait ici, signé par lui-même, jeté avec $T
# (WebKit doit le refuser ; il ne sert nulle part ailleurs)
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=127.0.0.1 \
	-keyout "$T/essai.key" -out "$T/essai.crt" > /dev/null 2>&1 || die "openssl : certificat d'essai non fait"

# 3. dans la racine : /usr = paquets de WPE + racine, en lecture seule
if unshare -r -m --propagation private bash -s "$ROOTFS" "$DEV" "$T" <<'NS'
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
chroot "$R" /usr/bin/env -i PATH=/usr/bin HOME=/tmp/zt/h LANG=C.UTF-8 /bin/bash /tmp/zt/dedans.sh
NS
then :; else echo "(la partie dans la racine a rendu $?)"; fi
cp "$T"/*.log "$OUT/" 2>/dev/null || true
[ -s "$T/bilan.txt" ] || die "aucun bilan : la racine n'a pas été montée (voir ci-dessus)"
cat "$T/bilan.txt"
grep -q "^== .*, 0 KO" "$T/bilan.txt"

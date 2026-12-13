#!/bin/bash
# e2fsck statique arm64 pour l'initramfs du profil sysdata de
# scripts/build-boot-b1lte.sh (/bin/e2fsck ; utilisé par pre-root-sysdata.sh
# pour contrôler le système de fichiers des données, ZR_DATA, avant de le
# monter). Le busybox de l'initramfs n'a pas de vérificateur ext4.
# Écrit pour ztOS beyond1lte, 2026-12-12. Tourne dans WSL.
#
#   bash scripts/build-e2fsck-arm64.sh SORTIE
#
# Même source et même méthode que scripts/build-mke2fs-arm64.sh : e2fsprogs
# 1.47.4 (la version du paquet e2fsprogs 1.47.4-1 de la racine Arch Linux ARM
# de l'image), archive officielle de kernel.org, à la même somme épinglée
# (vérifiée le 2026-12-12 contre sha256sums.asc et e2fsprogs-1.47.4.tar.sign ;
# voir build-mke2fs-arm64.sh). scripts/test-build-e2fsck-arm64.sh contrôle que
# les deux scripts épinglent la même version, la même somme et la même
# adresse. Licence d'e2fsck : GPL-2.0 (CREDITS.md).
#
# Seul e2fsck est construit (avec les bibliothèques internes d'e2fsprogs :
# ext2fs, e2p, com_err, blkid, uuid, support), statique, par
# aarch64-linux-gnu-gcc ; aucune autre partie. Sans /etc/e2fsck.conf, e2fsck
# prend ses réglages par défaut ; l'initramfs lui donne le sien
# (kernel/beyond1lte/e2fsck-initramfs.conf, par E2FSCK_CONFIG).
# Le résultat est relu par readelf : AArch64, EXEC, sans INTERP ni DYNAMIC.
#
# Variables : E2FS_CACHE (~/src/e2fsprogs-1.47.4-dl : l'archive, gardée et
# partagée avec build-mke2fs-arm64.sh), E2FS_BUILD
# (~/src/e2fsprogs-1.47.4-build-e2fsck : arbre de compilation, refait ; pas
# celui de mke2fs, pour ne pas défaire son arbre).
set -euo pipefail
OUT=${1:?usage : build-e2fsck-arm64.sh SORTIE}
V=1.47.4
SHA=fd5bf388cbdbe006a3d3b318d983b2948382440acc85a87f1e7d108653e8db0b	# e2fsprogs-1.47.4.tar.xz
URL=https://mirrors.edge.kernel.org/pub/linux/kernel/people/tytso/e2fsprogs/v$V/e2fsprogs-$V.tar.xz
CACHE=${E2FS_CACHE:-$HOME/src/e2fsprogs-$V-dl}
B=${E2FS_BUILD:-$HOME/src/e2fsprogs-$V-build-e2fsck}
CC=aarch64-linux-gnu-gcc
command -v "$CC" >/dev/null || { echo "$CC absent" >&2; exit 1; }

mkdir -p "$CACHE"
TAR=$CACHE/e2fsprogs-$V.tar.xz
[ -s "$TAR" ] || curl -fsSL -o "$TAR" "$URL"
echo "$SHA  $TAR" | sha256sum -c --quiet || { echo "e2fsprogs-$V.tar.xz : somme fausse" >&2; exit 1; }

rm -rf "${B:?}"
mkdir -p "$B/obj"
tar -xf "$TAR" -C "$B"
cd "$B/obj"
"../e2fsprogs-$V/configure" --host=aarch64-linux-gnu --disable-nls --disable-elf-shlibs --disable-bsd-shlibs \
	--disable-fuse2fs --disable-defrag --disable-imager --disable-debugfs --disable-resizer --disable-uuidd \
	--disable-tdb --disable-backtrace --disable-e2initrd-helper --without-libarchive \
	--enable-libuuid --enable-libblkid LDFLAGS=-static > "$B/configure.log" 2>&1 ||
	{ tail -n 20 "$B/configure.log"; exit 1; }
make -j"$(nproc)" libs > "$B/make-libs.log" 2>&1 || { tail -n 30 "$B/make-libs.log"; exit 1; }
make -j"$(nproc)" -C e2fsck e2fsck > "$B/make-e2fsck.log" 2>&1 || { tail -n 30 "$B/make-e2fsck.log"; exit 1; }
mkdir -p "$(dirname "$OUT")"
aarch64-linux-gnu-strip -o "$OUT.tmp" e2fsck/e2fsck
h=$(aarch64-linux-gnu-readelf -lh "$OUT.tmp")
grep -q 'Machine:.*AArch64' <<<"$h" && grep -q 'Type:.*EXEC' <<<"$h" && ! grep -qE 'INTERP|DYNAMIC' <<<"$h" ||
	{ echo "e2fsck n'est pas un exécutable AArch64 statique" >&2; exit 1; }
mv -f "$OUT.tmp" "$OUT"
chmod 0755 "$OUT"
sha256sum "$OUT"
echo "E2FSCK_OK e2fsprogs $V, AArch64 statique : $OUT"

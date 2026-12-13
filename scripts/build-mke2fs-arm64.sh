#!/bin/bash
# mke2fs statique arm64 pour l'image de RECOVERY (profil recovery de
# scripts/build-boot-b1lte.sh, /bin/mke2fs ; utilisé par zdata pour créer
# l'ext4 ZR_DATA). Le busybox de l'initramfs ne fait que de l'ext2.
# Écrit pour ztOS beyond1lte, 2026-12-12 (docs/recovery/plan-de-construction.md,
# section 14). Tourne dans WSL.
#
#   bash scripts/build-mke2fs-arm64.sh SORTIE
#
# Source : e2fsprogs 1.47.4, la version du paquet e2fsprogs 1.47.4-1 de la
# racine Arch Linux ARM de l'image (base de pacman de ~/src/b1-image-formeb),
# archive officielle de kernel.org
# (pub/linux/kernel/people/tytso/e2fsprogs/v1.47.4/). Sa somme est épinglée
# ici ; elle a été vérifiée le 2026-12-12 contre sha256sums.asc (bonne
# signature de l'autosigneur de kernel.org, B886 8C80 … 589D A6B1) et
# l'archive contre e2fsprogs-1.47.4.tar.sign (bonne signature de Theodore
# Ts'o, clé principale 3AB0 57B7 E78D 945C 8C55 91FB D36F 769B C118 04F0,
# sous-clé 2B69 B954 … 950D 81A3). Licence de mke2fs : GPL-2.0 (CREDITS.md).
#
# Seul mke2fs est construit (avec les bibliothèques internes d'e2fsprogs :
# ext2fs, e2p, com_err, blkid, uuid), statique, par aarch64-linux-gnu-gcc ;
# aucune autre partie (ni debugfs, ni resize2fs, ni fuse2fs, ni nls). Sans
# /etc/mke2fs.conf, mke2fs prend le profil intégré (misc/mke2fs.conf.in).
# Le résultat est relu par readelf : AArch64, EXEC, sans INTERP ni DYNAMIC.
#
# Variables : E2FS_CACHE (~/src/e2fsprogs-1.47.4-dl : l'archive, gardée),
# E2FS_BUILD (~/src/e2fsprogs-1.47.4-build : arbre de compilation, refait).
set -euo pipefail
OUT=${1:?usage : build-mke2fs-arm64.sh SORTIE}
V=1.47.4
SHA=fd5bf388cbdbe006a3d3b318d983b2948382440acc85a87f1e7d108653e8db0b	# e2fsprogs-1.47.4.tar.xz
URL=https://mirrors.edge.kernel.org/pub/linux/kernel/people/tytso/e2fsprogs/v$V/e2fsprogs-$V.tar.xz
CACHE=${E2FS_CACHE:-$HOME/src/e2fsprogs-$V-dl}
B=${E2FS_BUILD:-$HOME/src/e2fsprogs-$V-build}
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
make -j"$(nproc)" -C misc mke2fs > "$B/make-mke2fs.log" 2>&1 || { tail -n 30 "$B/make-mke2fs.log"; exit 1; }
mkdir -p "$(dirname "$OUT")"
aarch64-linux-gnu-strip -o "$OUT.tmp" misc/mke2fs
h=$(aarch64-linux-gnu-readelf -lh "$OUT.tmp")
grep -q 'Machine:.*AArch64' <<<"$h" && grep -q 'Type:.*EXEC' <<<"$h" && ! grep -qE 'INTERP|DYNAMIC' <<<"$h" ||
	{ echo "mke2fs n'est pas un exécutable AArch64 statique" >&2; exit 1; }
mv -f "$OUT.tmp" "$OUT"
chmod 0755 "$OUT"
sha256sum "$OUT"
echo "MKE2FS_OK e2fsprogs $V, AArch64 statique : $OUT"

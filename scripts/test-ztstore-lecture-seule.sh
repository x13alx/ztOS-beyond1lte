#!/bin/bash
# test-ztstore-lecture-seule : le Store sur un système en lecture seule
# (correctif 0090 de ztMETRO, ztOS 0.5.2), et « désinstaller » du shell
# (correctif 0091), SANS root et sans téléphone.
# Écrit pour ztOS beyond1lte, 2026-12-12 (branche 052-magasin), avec Claude
# (Anthropic).
#
#   scripts/test-ztstore-lecture-seule.sh
#
# 1. ztmetro/ de omonullos-beyondx b05e159 (git archive) reçoit tous nos
#    correctifs (patch -p1 --forward --fuzz=0, comme build-b1lte-image.sh).
# 2. Seuls les essais scripts/test-ztstore-lecture-seule.c (avec le Store,
#    sans son main, et le cœur) et scripts/test-desinstaller-lecture-seule.c
#    (avec ztmetro.c, sans son main) sont compilés, dans la racine arm64 de la dernière
#    image (ROOTFS, remontée en lecture seule, par qemu et binfmt, dans un
#    espace de noms utilisateur : unshare -r -m), en make -j"$(nproc)".
# 3. Il est lancé dans le même espace de noms, avec une base de pacman d'essai
#    remontée en lecture seule (/tmp/zt/ro-db) et la même inscriptible
#    (/tmp/zt/rw-db), en français (rendus dans OUT, à regarder) ; l'essai du
#    shell avec un faux pacman (-Qoq : « foot ») en tête du PATH.
# Durée relevée le 2026-12-12 : voir docs/versions/052-magasin.md.
#
# Variables : BX (défaut ~/src/omonullos-beyondx), ROOTFS (défaut
# ~/src/b1-image/root), OUT (défaut releves/magasin-052 du dépôt).
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BX=${BX:-$HOME/src/omonullos-beyondx}
BX_COMMIT=b05e159
ROOTFS=${ROOTFS:-$HOME/src/b1-image/root}
OUT=${OUT:-$SRC/releves/magasin-052}
PATCHES=$SRC/devices/samsung-beyond1lte/patches/ztmetro
die() { echo "test-ztstore-lecture-seule: $*" >&2; exit 1; }
[ "$(id -u)" != 0 ] || die "à lancer SANS root"
[ "$(git -C "$BX" rev-parse --short HEAD 2>/dev/null)" = $BX_COMMIT ] || die "$BX n'est pas omonullos-beyondx $BX_COMMIT"
[ -x "$ROOTFS/usr/bin/cc" ] || die "pas de compilateur dans $ROOTFS"
[ -r /proc/sys/fs/binfmt_misc/qemu-aarch64 ] || die "pas de binfmt qemu-aarch64"
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
git -C "$BX" archive $BX_COMMIT ztmetro | tar -x -C "$T"
for p in "$PATCHES"/[0-9][0-9][0-9][0-9]-*.patch; do
	patch -d "$T/ztmetro" -p1 --forward --fuzz=0 --no-backup-if-mismatch --reject-file=- -s < "$p" ||
		die "${p##*/} ne s'applique pas"
done
Z=$T/ztmetro
mkdir -p "$Z/store/tests"
cp "$SRC/scripts/test-ztstore-lecture-seule.c" "$Z/store/tests/"
mkdir -p "$Z/tests"
cp "$SRC/scripts/test-desinstaller-lecture-seule.c" "$Z/tests/"
cat > "$Z/zt-ro.mk" <<'MK'
# l'essai du Store en lecture seule, après le Makefile (comme zt-mdp de test-ztmetro-patches.sh)
RO_SRC = store/tests/test-ztstore-lecture-seule.c $(filter-out store/ztstore.c,$(STORE))
.PHONY: zt-ro
zt-ro: $(CORE_DEPS)
	$(APP_BUILD) -DHAVE_RSVG $(shell pkg-config --cflags $(STORE_PKGS)) -o /tmp/zt/zt-ro \
		$(RO_SRC) $(CORE) $(APP_LIBS) $(shell pkg-config --libs $(STORE_PKGS)) -lpthread
# 0091 : le shell, comme la cible ztmetro du Makefile, avec l'essai à la place de ztmetro.c
.PHONY: zt-sh
zt-sh: ztmetro.c core/ztrotate.h core/ztosver.h auth/prompt.c xdg-shell-protocol.h passcoded/passcode-proto.h $(RETRO_DEPS) $(DM_WRAP) $(LANG_DEPS)
	$(CC) $(CFLAGS) -DWLR_USE_UNSTABLE -I. $(shell pkg-config --cflags $(PKGS)) $(IAL_FLAGS) 		-o /tmp/zt/zt-sh tests/test-desinstaller-lecture-seule.c $(RETRO) $(DM_WRAP) $(LANG_SRC) $(DM_WRAP_LDFLAGS) 		$(shell pkg-config --libs $(PKGS)) $(IAL_LIBS) -lm -lpthread
MK
# la base d'essai : foot installé, avec son .desktop ; un dépôt « core » sans fichier
mkdir -p "$T/ro-db/local/foot-1.25.0-1" "$T/ro-db/sync"
printf '%%NAME%%\nfoot\n\n%%VERSION%%\n1.25.0-1\n\n%%DESC%%\nFast, lightweight and minimalistic Wayland terminal emulator\n\n' \
	> "$T/ro-db/local/foot-1.25.0-1/desc"
printf '%%FILES%%\nusr/\nusr/share/\nusr/share/applications/\nusr/share/applications/foot.desktop\n\n' \
	> "$T/ro-db/local/foot-1.25.0-1/files"
cp -a "$T/ro-db" "$T/rw-db"
# 0091 : deux .desktop d'essai (l'un passera en lecture seule avec ro-db) et un
# faux pacman qui dit « foot » pour tout fichier
printf '[Desktop Entry]
Name=essai
Exec=foot
' > "$T/ro-db/ro.desktop"
cp "$T/ro-db/ro.desktop" "$T/rw.desktop"
mkdir -p "$T/bin"
printf '#!/bin/sh
[ "$1" = -Qoq ] && echo foot
' > "$T/bin/pacman"
chmod 755 "$T/bin/pacman"
for m in ro rw; do
	printf '[options]\nDBPath = /tmp/zt/%s-db/\n\n[core]\nServer = file:///nonexistent\n' "$m" > "$T/$m.conf"
done
mkdir -p "$T/home/.config/ztmetro" "$T/run" "$T/png"
printf 'language = fr\nscale = 4\n' > "$T/home/.config/ztmetro/config"
cat > "$T/inner.sh" <<'IN'
set -e
cd /tmp/zt/ztmetro
make -s -j"$(nproc)" --output-sync=target -f Makefile -f zt-ro.mk CFLAGS="-O2" zt-ro zt-sh > /tmp/zt/build.log 2>&1 ||
	{ tail -n 30 /tmp/zt/build.log; exit 1; }
cp /tmp/zt/ro.conf /tmp/zt/rw.conf /tmp/zt/png/
c=0
HOME=/tmp/zt/home XDG_RUNTIME_DIR=/tmp/zt/run LANG=fr_FR.UTF-8 /tmp/zt/zt-ro /tmp/zt/png || c=1
echo "== shell (0091)"
PATH=/tmp/zt/bin:$PATH /tmp/zt/zt-sh /tmp/zt/rw.desktop /tmp/zt/ro-db/ro.desktop || c=1
exit $c
IN
set +e
unshare -r -m --propagation private bash -s "$ROOTFS" "$T" <<'NS'
set -eu
R=$1 T=$2
mount --bind "$R" "$R"
mount -o remount,bind,ro "$R"
mount -t tmpfs tmpfs "$R/tmp"
mkdir "$R/tmp/zt"
# la base en lecture seule d'abord, puis le tout (rbind : elle suit)
mount --bind "$T/ro-db" "$T/ro-db"
mount -o remount,bind,ro "$T/ro-db"
mount --rbind "$T" "$R/tmp/zt"
mount --rbind /dev "$R/dev"
mount --rbind /proc "$R/proc"
chroot "$R" /usr/bin/env -i PATH=/usr/bin:/usr/local/bin /bin/sh /tmp/zt/inner.sh
NS
code=$?
set -e
mkdir -p "$OUT"
cp "$T"/png/*.png "$OUT/" 2>/dev/null || true
echo "rendus : $OUT"
exit $code

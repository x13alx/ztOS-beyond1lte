#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# ztOS 0.6, shell 3 : tout applis/ compilé et testé en arm64, dans la racine
# émulée (qemu par binfmt), comme l'étape applis/image/etape-applis.sh de
# l'image le fera ; puis les avertissements propres à arm64 (absents du
# passage natif du banc, scripts/banc-natif.sh).
#
# Sans root : unshare -r -m, la racine en lecture seule, un tmpfs sur /tmp
# (même façon que scripts/test-ztlang-fr.sh). Rien n'est écrit dans la racine
# ni dans le dépôt ; journaux dans $OUT.
#
# Durée : plusieurs minutes (qemu). Variables : ROOTFS (défaut
# ~/src/b1-image/root), OUT (défaut ~/banc-natif/essais/arm64), BANC_NATIF,
# TESTS (défaut check ; par exemple check-commun pour un seul dossier).
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
ROOTFS=${ROOTFS:-$HOME/src/b1-image/root}
export BANC_NATIF=${BANC_NATIF:-$HOME/banc-natif}
OUT=${OUT:-$BANC_NATIF/essais/arm64}
TESTS=${TESTS:-check}
die() { echo "applis-arm64 : $*" >&2; exit 1; }
[[ $TESTS =~ ^check(-[a-z0-9]+)?$ ]] || die "TESTS : check ou check-<dossier>"
[ "$(id -u)" != 0 ] || die "à lancer SANS root"
[ -x "$ROOTFS/usr/bin/gcc" ] && [ -x "$ROOTFS/usr/bin/make" ] || die "pas de gcc ni de make dans $ROOTFS"
[ -r /proc/sys/fs/binfmt_misc/qemu-aarch64 ] || die "pas de binfmt qemu-aarch64"

# l'arbre ztMETRO corrigé de ce worktree (celui du banc : mêmes correctifs)
A=$(bash "$SRC/scripts/banc-natif.sh" arbre | tail -1)
[ -f "$A/core/zrnmetrocore.c" ] || die "arbre corrigé introuvable ($A)"

T=$(mktemp -d "${TMPDIR:-/tmp}/zt-arm64.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
mkdir -p "$T/ztmetro" "$OUT"
cp -a "$SRC/applis" "$T/applis"
# du cœur, seulement les sources (l'arbre du banc porte des objets x86-64)
(cd "$A" && find core retro -name '*.[ch]' -print0 | cpio -0 -pdm --quiet "$T/ztmetro")

echo "$TESTS" > "$T/tests"
cat > "$T/inner.sh" <<'INNER'
set -u
cd /tmp/zt/applis
J="-j$(nproc) --output-sync=target"
debut=$(date +%s)
make -k $J ZTMETRO=/tmp/zt/ztmetro O=/tmp/zt/o all > /tmp/zt/all.log 2>&1; echo "$?" > /tmp/zt/all.rc
milieu=$(date +%s)
make -k ZTMETRO=/tmp/zt/ztmetro O=/tmp/zt/o "$(cat /tmp/zt/tests)" > /tmp/zt/check.log 2>&1; echo "$?" > /tmp/zt/check.rc
fin=$(date +%s)
echo "$((milieu - debut)) $((fin - milieu))" > /tmp/zt/durees
INNER
unshare -r -m --propagation private bash -s "$ROOTFS" "$T" <<'NS'
set -eu
R=$1 T=$2
mount --bind "$R" "$R"
mount -o remount,bind,ro "$R"
mount -t tmpfs tmpfs "$R/tmp"
mkdir "$R/tmp/zt"
mount --bind "$T" "$R/tmp/zt"
mount --rbind /dev "$R/dev"
mount --rbind /proc "$R/proc"
chroot "$R" /usr/bin/env -i PATH=/usr/bin:/usr/local/bin HOME=/tmp/zt LANG=C.UTF-8 /bin/sh /tmp/zt/inner.sh
NS
cp "$T/all.log" "$OUT/all.log"
cp "$T/check.log" "$OUT/check.log"
read -r d_all d_check < "$T/durees"
echo "compilation : code $(cat "$T/all.rc"), $d_all s ; tests : code $(cat "$T/check.rc"), $d_check s"

# les avertissements, sans numéros de ligne ni chemins de construction
norm() { grep -E '(warning|error):' "$1" | sed -E 's#/tmp/zt/[^ :]*/##; s/:[0-9]+:[0-9]+:/:/' | sort -u; }
norm "$OUT/all.log" > "$OUT/avert-arm64.txt" || true
# le natif, au même point (banc-natif.sh, construction neuve)
N=$OUT/natif
rm -rf --one-file-system "${N:?}"
bash "$SRC/scripts/banc-natif.sh" lancer make -C "$SRC/applis" -k -j"$(nproc)" ZTMETRO="$A" O="$N" all > "$OUT/natif.log" 2>&1 || true
norm "$OUT/natif.log" > "$OUT/avert-natif.txt" || true
echo "avertissements : $(wc -l < "$OUT/avert-arm64.txt") en arm64, $(wc -l < "$OUT/avert-natif.txt") en natif"
echo "== propres à arm64"
comm -23 "$OUT/avert-arm64.txt" "$OUT/avert-natif.txt" || true
echo "== erreurs et cibles ratées (arm64)"
grep -E 'error:|\*\*\*' "$OUT/all.log" | sed -E 's#/tmp/zt/##' | sort -u | head -40 || true
echo "== tests (arm64)"
grep -E '^(REUSSI|ECHEC|TEST) |vérifications|APPLIS_TESTS_OK|\*\*\*' "$OUT/check.log" | head -60 || true

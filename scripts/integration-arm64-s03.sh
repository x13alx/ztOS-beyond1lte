#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# ztOS 0.6, shell 3 (suite 1, « décharge le shell 1 ») : une extraction de
# origin/06-integration compilée en arm64 dans la racine émulée, comme l'image
# le fera : ztMETRO corrigé par toute la série (make all, make check-arch),
# puis tout applis/ (make all, make check). Sans root (unshare -r), racine en
# lecture seule ; rien n'est écrit dans la racine ni dans le dépôt.
#
#   bash scripts/integration-arm64-s03.sh DOSSIER_EXTRAIT
#
# DOSSIER_EXTRAIT : l'arbre de 06-integration (git archive, extrait dans
# WSL). Journaux et résumé dans DOSSIER_EXTRAIT.arm64/. Construction gardée
# dans $BANC_NATIF/integ-arm64 (règle 13 : la fois suivante, seulement ce
# qui a changé). Durée : 8 à 9 minutes la première fois (qemu), ensuite selon
# ce qui a changé. Variables : ROOTFS (défaut ~/src/b1-image/root),
# BANC_NATIF, SEUL=ztmetro (applis/ sauté).
set -uo pipefail
X=${1:?usage : integration-arm64-s03.sh DOSSIER_EXTRAIT}
X=$(cd "$X" && pwd)
ROOTFS=${ROOTFS:-$HOME/src/b1-image/root}
export BANC_NATIF=${BANC_NATIF:-$HOME/banc-natif}
OUT=$X.arm64
die() { echo "integration-arm64 : $*" >&2; exit 2; }
[ "$(id -u)" != 0 ] || die "à lancer SANS root"
[ -x "$ROOTFS/usr/bin/gcc" ] || die "pas de gcc dans $ROOTFS"
[ -r /proc/sys/fs/binfmt_misc/qemu-aarch64 ] || die "pas de binfmt qemu-aarch64"
[ -f "$X/scripts/banc-natif.sh" ] && [ -f "$X/applis/Makefile" ] || die "$X n'est pas un arbre du dépôt"
mkdir -p "$OUT"

# l'arbre ztMETRO corrigé par la série de l'extraction (le banc l'applique
# avec --fuzz=0 ; un correctif qui ne s'applique pas arrête ici)
# (le banc-natif.sh de ce dépôt-ci, sur les correctifs de l'extraction :
# celui de l'extraction peut être plus ancien)
ICI=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
if ! A=$(BANC_DEPOT="$X" bash "$ICI/scripts/banc-natif.sh" arbre 2> "$OUT/arbre.log" | tail -1) || [ ! -f "$A/core/zrnmetrocore.c" ]; then
	cat "$OUT/arbre.log"
	echo "SÉRIE : un correctif ne s'applique pas (voir ci-dessus)"
	exit 1
fi
echo "arbre corrigé : $A"

# Règle 13 : le dossier de construction est gardé d'une fusion à l'autre
# ($BANC_NATIF/integ-arm64). Les sources y sont recopiées par contenu
# (rsync -c) : un fichier qui n'a pas changé garde sa date, make ne refait que
# ce qui a changé. Les objets et programmes déjà construits n'y sont jamais
# recopiés depuis l'arbre du banc (qui peut porter des objets x86-64) ;
# make check-arch vérifie l'architecture de tout ce qui est construit.
command -v rsync > /dev/null || die "rsync absent"
T=$BANC_NATIF/integ-arm64
NEUF=0
[ -d "$T/ztmetro" ] || NEUF=1
mkdir -p "$T/ztmetro" "$T/applis"
rm -f "$T"/*.rc "$T/durees" "$T/sans-applis"
# les sources de l'arbre corrigé : sans objets, sans les programmes que le
# banc natif aurait pu y construire (tout fichier ELF est laissé de côté)
(cd "$A" && find . -type f ! -name '*.o' ! -name '*.d' ! -name '.complet' -print0 |
	while IFS= read -r -d '' f; do
		head -c 4 "$f" | grep -q $'^\x7fELF' || printf '%s\0' "$f"
	done) > "$T/sources.lst"
rsync -rc --from0 --files-from="$T/sources.lst" "$A/" "$T/ztmetro/"
rsync -rc --delete --exclude='o/' "$X/applis/" "$T/applis/"
# Ce que build-b1lte-image.sh pose dans l'arbre après les correctifs et avant
# le make de ztMETRO (zbt/ pour 0503, zc/ pour 0416, et ce qui viendra) : ces
# lignes-là du script d'image de l'extraction, jouées telles quelles avec
# B et SRC, dans un dossier d'attente, puis recopiées par contenu.
ETAPE=$OUT/etape-image.sh
sed -n '/^for p in "\${ZPATCHES\[@\]}"; do$/,/^ch sh -c .cd \/usr\/src\/ztos\/ztmetro && make/p' \
	"$X/scripts/build-b1lte-image.sh" | sed '1,/^done$/d; $d' > "$ETAPE"
ATTENTE=$(mktemp -d "${TMPDIR:-/tmp}/zt-attente.XXXXXX")
trap 'rm -rf --one-file-system "${ATTENTE:?}"' EXIT
mkdir -p "$ATTENTE/ztmetro"
if ! (die() { echo "étape d'image : $*" >&2; exit 1; }; B=$ATTENTE SRC=$X; set -e; . "$ETAPE"); then
	echo "ÉTAPE D'IMAGE : ratée (voir ci-dessus ; lignes jouées : $ETAPE)"
	exit 1
fi
rsync -rc "$ATTENTE/ztmetro/" "$T/ztmetro/"
echo "étape d'image entre les correctifs et le make : $(grep -cv '^[[:space:]]*\(#\|$\)' "$ETAPE") ligne(s) jouée(s)"
# SEUL=ztmetro : ztMETRO seulement (applis/ sauté)
[ "${SEUL:-}" = ztmetro ] && touch "$T/sans-applis"
echo "construction $([ $NEUF = 1 ] && echo neuve || echo reprise) dans $T"

cat > "$T/inner.sh" <<'INNER'
set -u
J="-j$(nproc) --output-sync=target"
t0=$(date +%s)
cd /tmp/zt/ztmetro
make -k $J all > /tmp/zt/ztmetro.log 2>&1; echo $? > /tmp/zt/ztmetro.rc
make check-arch > /tmp/zt/check-arch.log 2>&1; echo $? > /tmp/zt/check-arch.rc
t1=$(date +%s)
if [ -e /tmp/zt/sans-applis ]; then
	: > /tmp/zt/applis.log; : > /tmp/zt/check.log; echo - > /tmp/zt/applis.rc; echo - > /tmp/zt/check.rc
else
	cd /tmp/zt/applis
	make -k $J ZTMETRO=/tmp/zt/ztmetro O=/tmp/zt/o all > /tmp/zt/applis.log 2>&1; echo $? > /tmp/zt/applis.rc
	make -k ZTMETRO=/tmp/zt/ztmetro O=/tmp/zt/o check > /tmp/zt/check.log 2>&1; echo $? > /tmp/zt/check.rc
fi
t2=$(date +%s)
echo "$((t1 - t0)) $((t2 - t1))" > /tmp/zt/durees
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
for f in ztmetro.log check-arch.log applis.log check.log; do cp "$T/$f" "$OUT/$f"; done
read -r d1 d2 < "$T/durees"
{
echo "ztMETRO : make all code $(cat "$T/ztmetro.rc"), check-arch code $(cat "$T/check-arch.rc"), $d1 s"
echo "applis : make all code $(cat "$T/applis.rc"), check code $(cat "$T/check.rc"), $d2 s"
echo "== erreurs de compilation (ztMETRO)"
grep -E ' error:|\*\*\*' "$OUT/ztmetro.log" | sed -E 's#/tmp/zt/##' | sort -u
echo "== check-arch"
tail -5 "$OUT/check-arch.log"
echo "== erreurs de compilation (applis)"
grep -E ' error:|\*\*\*' "$OUT/applis.log" | sed -E 's#/tmp/zt/##' | sort -u
echo "== tests ratés (applis)"
grep -E '^(ECHEC|ÉCHEC|KO) |échec\(s\)|[1-9][0-9]* échec|\*\*\*' "$OUT/check.log" | grep -v ' 0 échec' | sed -E 's#/tmp/zt/##'
} | tee "$OUT/resume.txt"

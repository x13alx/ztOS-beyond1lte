#!/bin/bash
# build-rild-lite-b1lte : construit rild-lite pour bionic (Android, arm64),
# avec nos correctifs du modem 0001 à 0005, pour la racine Android de
# zmodem-b1lte (/var/lib/zmodem/data/zril/rild-lite, vu comme
# /data/zril/rild-lite). Écrit pour ztOS beyond1lte, 2026-12-06 (marche M1
# de docs/etudes/etude-modem.md). Dans WSL, sans root ; rien n'est copié vers le
# téléphone.
#
#   scripts/build-rild-lite-b1lte.sh
#
# Source : modem/ril/rild-lite.c de beyondx b05e159 (git archive), corrigé
# par devices/samsung-beyond1lte/patches/modem/0001 à 0004 (patch -p1
# --forward --fuzz=0, comme scripts/test-modem-b1lte.sh, qui essaie CETTE
# source compilée par le gcc du PC contre une fausse RIL : G2).
# Compilateur : NDK r27c, API 31 (comme bx-ril-build.sh de BX), -O2 -Wall.
#
# Contrôles (garde-fou G2 et forme du binaire) :
#   - la source est assemblée comme dans l'essai du PC (mêmes correctifs,
#     mêmes options de patch) ; son SHA-256 est affiché ;
#   - ELF aarch64, interpréteur /system/bin/linker64, bibliothèques
#     demandées : celles de bionic seulement (libsec-ril.so est ouverte par
#     dlopen, pas liée) ;
#   - les formats du journal sont ceux de 0001 (« [masqué] » présent) et
#     ceux de b05e159 qui écrivaient des valeurs sont absents ;
#   - aucune suite de 14 chiffres ou plus dans les chaînes du binaire.
#
# Sortie : $W/out/rild-lite, son SHA-256.
# Variables : BX (~/src/omonullos-beyondx), NDK
# (~/omonullos-src/ndk/android-ndk-r27c), W (~/src/b1-build/modem-b1lte).
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BX=${BX:-$HOME/src/omonullos-beyondx}
NDK=${NDK:-$HOME/omonullos-src/ndk/android-ndk-r27c}
W=${W:-$HOME/src/b1-build/modem-b1lte}
PATCHES=$SRC/devices/samsung-beyond1lte/patches/modem
BIN=$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin
CC=$BIN/aarch64-linux-android31-clang
die() { echo "build-rild-lite-b1lte: $*" >&2; exit 1; }
ok() { echo "  ok  $*"; }

[ "$(id -u)" != 0 ] || die "à lancer SANS root"
[ -x "$CC" ] || die "$CC absent (NDK r27c)"
case $(realpath -m "$W") in "$SRC"|"$SRC"/*) die "W=$W est dans le dépôt" ;; esac
git -C "$BX" cat-file -e "b05e159^{commit}" 2>/dev/null || die "$BX : b05e159 absent"

T=$(mktemp -d "${TMPDIR:-/tmp}/zt-rild.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
git -C "$BX" archive b05e159 modem/ril | tar -x -C "$T"
R=$T/modem/ril
# JUSQUA=6 : le binaire d'avant 0007 (rild-lite-0006), pour comparer sur le
# téléphone (2026-12-07 : rild-lite arrêté après RIL_Init, cause pas établie)
JUSQUA=${JUSQUA:-7}
case $JUSQUA in 6) NOM=rild-lite-0006 ;; 7) NOM=rild-lite ;; *) die "JUSQUA=$JUSQUA (6 ou 7)" ;; esac
n=0
for p in "$PATCHES"/000[1-$JUSQUA]-*.patch; do
	patch -d "$R" -p1 --forward --fuzz=0 --no-backup-if-mismatch --reject-file=- -s < "$p" ||
		die "correctif $(basename "$p") refusé"
	n=$((n + 1))
done
[ $n = "$JUSQUA" ] || die "$n correctifs (il en faut $JUSQUA : 0001 à 000$JUSQUA)"
ok "source : b05e159 + 0001 a 000$JUSQUA, sha256 $(sha256sum "$R/rild-lite.c" | cut -c1-16)…"

mkdir -p "$W/out"
# -rdynamic : 0005 (V1), AServiceManager_addService doit être exporté
"$CC" -O2 -Wall -rdynamic -o "$T/rild-lite" "$R/rild-lite.c" 2> "$T/cc.log" || { cat "$T/cc.log"; die "compilation"; }
nw=$(grep -c 'warning:' "$T/cc.log" || true)
cv=$("$BIN/clang" --version | head -1 | grep -o 'clang version [0-9.]*')
ok "compile par $cv (NDK r27c), API 31, $nw avertissement(s)"
[ "$nw" = 0 ] || sed -n '/warning:/p' "$T/cc.log"

# --- forme du binaire ---
RE=$BIN/llvm-readelf
"$RE" -h "$T/rild-lite" | grep -q 'Machine:.*AArch64' || die "pas un ELF aarch64"
interp=$("$RE" -l "$T/rild-lite" | sed -n 's/.*Requesting program interpreter: \(.*\)\]/\1/p')
[ "$interp" = /system/bin/linker64 ] || die "interpréteur : $interp"
needed=$("$RE" -d "$T/rild-lite" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p' | tr '\n' ' ')
for l in $needed; do
	case $l in libc.so|libdl.so|libm.so|liblog.so) ;; *) die "bibliothèque inattendue : $l" ;; esac
done
ok "ELF aarch64, $interp, NEEDED : $needed"

"$RE" --dyn-syms -W "$T/rild-lite" | awk '$8 == "AServiceManager_addService" && $4 == "FUNC" && $5 == "GLOBAL" && $6 == "DEFAULT" && $7 != "UND"' | grep -q . ||
	die "V1 : AServiceManager_addService pas exporté par rild-lite"
ok "V1 : AServiceManager_addService exporté (0005)"

# --- G2 : formats du journal ---
"$BIN/llvm-strings" -a -n 4 "$T/rild-lite" > "$T/strings"
grep -q 'masqu' "$T/strings" || die "G2 : format « [masqué] » de 0001 absent du binaire"
for bad in 'unknown command %s'; do
	grep -qF "$bad" "$T/strings" && die "G2 : format de b05e159 encore là : $bad"
done
grep -qE '[0-9]{14,}' "$T/strings" && die "G2 : suite de 14 chiffres ou plus dans le binaire"
ok "G2 : formats de 0001 presents, ceux de b05e159 absents, aucune suite de 14 chiffres"

cp "$T/rild-lite" "$W/out/$NOM.new" && mv "$W/out/$NOM.new" "$W/out/$NOM"
echo "$NOM : $(stat -c %s "$W/out/$NOM") octets, $(sha256sum "$W/out/$NOM" | cut -c1-64)"
echo "BUILD_RILD_LITE_B1LTE_OK"

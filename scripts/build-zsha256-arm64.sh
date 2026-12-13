#!/bin/bash
# zsha256 statique arm64 pour l'image de RECOVERY (profil recovery de
# scripts/build-boot-b1lte.sh, /bin/zsha256 ; utilisé par zflash pour les
# empreintes SHA-256 et la relecture directe du stockage). Écrit pour ztOS
# beyond1lte, 2026-12-12 (recovery 1.2 ; piste 1 de
# docs/etudes/etude-duree-installation.md). Tourne dans WSL. Comme
# scripts/build-mke2fs-arm64.sh, mais la source est la nôtre :
# kernel/beyond1lte/zsha256/ (zsha256.c, zsha256-ce.c, zsha256.h).
#
#   bash scripts/build-zsha256-arm64.sh            construit si besoin, affiche le chemin
#   bash scripts/build-zsha256-arm64.sh --chemin   affiche le chemin seulement (rien construit)
#
# Cache hors dépôt : ZSHA256_CACHE (~/src/zsha256-arm64), un dossier par
# CLÉ = les 16 premiers chiffres du SHA-256 des trois sources et de ce
# script. Une source changée donne une autre clé, donc une construction ; une
# clé déjà construite n'est jamais refaite (règle 13).
#
# aarch64-linux-gnu-gcc, -O2, statique ; zsha256-ce.c seul avec
# -march=armv8-a+crypto (les instructions SHA-2 ne sont exécutées que si le
# noyau les annonce) ; le reste en armv8-a. Le résultat est relu par
# readelf (AArch64, EXEC, sans INTERP ni DYNAMIC) puis, si qemu-aarch64 est
# là, essayé sur les vecteurs « abc » et vide de FIPS 180-2, dans ses deux
# versions (sha2 et -g). Le dernier mot de la sortie est le chemin.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
S=$ROOT/kernel/beyond1lte/zsha256
CC=aarch64-linux-gnu-gcc
KEY=$(cat "$S/zsha256.c" "$S/zsha256-ce.c" "$S/zsha256.h" "$ROOT/scripts/build-zsha256-arm64.sh" | sha256sum | cut -c1-16)
D=${ZSHA256_CACHE:-$HOME/src/zsha256-arm64}/$KEY
OUT=$D/zsha256
if [ "${1:-}" = --chemin ]; then echo "$OUT"; exit 0; fi
[ $# = 0 ] || { echo "usage : build-zsha256-arm64.sh [--chemin]" >&2; exit 2; }
if [ -x "$OUT" ]; then echo "ZSHA256_OK deja construit (cle $KEY) : $OUT"; exit 0; fi
command -v "$CC" >/dev/null || { echo "$CC absent" >&2; exit 1; }

mkdir -p "$D"
F="-O2 -Wall -Wextra -Werror -std=c11 -fno-strict-aliasing"
"$CC" $F -march=armv8-a+crypto -c -o "$D/ce.o" "$S/zsha256-ce.c"
"$CC" $F -march=armv8-a -c -o "$D/main.o" "$S/zsha256.c"
"$CC" -static -o "$D/zsha256.tmp" "$D/main.o" "$D/ce.o"
aarch64-linux-gnu-strip "$D/zsha256.tmp"
h=$(aarch64-linux-gnu-readelf -lh "$D/zsha256.tmp")
grep -q 'Machine:.*AArch64' <<<"$h" && grep -q 'Type:.*EXEC' <<<"$h" && ! grep -qE 'INTERP|DYNAMIC' <<<"$h" ||
	{ echo "zsha256 n'est pas un exécutable AArch64 statique" >&2; exit 1; }
if command -v qemu-aarch64 >/dev/null; then
	q() { qemu-aarch64 -cpu max "$D/zsha256.tmp" "$@"; }
	[ "$(q -i)" = sha2 ] &&
		[ "$(printf abc | q)" = ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad ] &&
		[ "$(printf abc | q -g)" = ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad ] &&
		[ "$(q < /dev/null)" = e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855 ] ||
		{ echo "zsha256 : vecteurs de FIPS 180-2 faux sous qemu" >&2; exit 1; }
fi
rm -f "$D"/*.o
mv -f "$D/zsha256.tmp" "$OUT"
chmod 0755 "$OUT"
echo "ZSHA256_OK cle $KEY, $(sha256sum "$OUT" | cut -c1-16)…, AArch64 statique : $OUT"

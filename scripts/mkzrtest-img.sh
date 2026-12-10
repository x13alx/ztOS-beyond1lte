#!/bin/bash
# Fabrique l'image d'essai de « zflash ram » (étape 8, 2026-11-22) : un ext4
# ZR_TEST de 768 Mio (3 tranches de 256 Mio), rempli de fichiers aléatoires
# répartis sur les trois tranches, pour que chaque tranche ait une SHA-256
# différente des autres et de celle des zéros. Sans root (mke2fs -d).
# Note dans SORTIE.sha256 : l'image, chaque tranche, chaque fichier.
# Aucun identifiant. Écrit pour ztOS beyond1lte.
#
#   bash scripts/mkzrtest-img.sh SORTIE.img     (dans WSL ; SORTIE hors dépôt)
set -euo pipefail
OUT=${1:?usage : mkzrtest-img.sh SORTIE.img}
[ ! -e "$OUT" ] || { echo "$OUT existe deja" >&2; exit 1; }
command -v mke2fs >/dev/null || { echo "mke2fs absent (e2fsprogs)" >&2; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT INT TERM
mkdir "$T/pop"
# 6 fichiers de 96 Mio + un petit fichier texte : 576 Mio de données
for k in 1 2 3 4 5 6; do head -c $((96 * 1048576)) /dev/urandom > "$T/pop/alea-$k.bin"; done
echo "ztOS beyond1lte, essai zflash ram, $(date -u +%F)" > "$T/pop/LISEZMOI.txt"
(cd "$T/pop" && sha256sum LISEZMOI.txt alea-*.bin) > "$T/fichiers.sha256"
cp "$T/fichiers.sha256" "$T/pop/SHA256SUMS"
truncate -s 768M "$T/img"
mke2fs -q -F -t ext4 -b 4096 -m 0 -L ZR_TEST -d "$T/pop" "$T/img"
e2fsck -fn "$T/img"
[ "$(stat -c %s "$T/img")" = $((768 * 1048576)) ] || { echo "taille" >&2; exit 1; }
Z=$(head -c $((256 * 1048576)) /dev/zero | sha256sum | cut -d' ' -f1)
{
	echo "# image"
	(cd "$T" && sha256sum img) | sed "s| img\$| $(basename "$OUT")|"
	echo "# tranches de 256 Mio (zeros : $Z)"
	for i in 0 1 2; do
		s=$(dd if="$T/img" bs=1M skip=$((i * 256)) count=256 status=none | sha256sum | cut -d' ' -f1)
		[ "$s" != "$Z" ] || { echo "tranche $i : que des zeros" >&2; exit 1; }
		echo "$s  tranche-$i"
	done
	echo "# fichiers dans l'ext4"
	cat "$T/fichiers.sha256"
} > "$T/out.sha256"
[ "$(sed -n 's/  tranche-.*//p' "$T/out.sha256" | sort -u | wc -l)" = 3 ] || { echo "tranches identiques" >&2; exit 1; }
mv "$T/img" "$OUT"
mv "$T/out.sha256" "$OUT.sha256"
cat "$OUT.sha256"
echo "ZRTEST_OK $OUT"

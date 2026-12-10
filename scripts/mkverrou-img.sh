#!/bin/sh
# Fabrique l'image du test « verrouram » : un fichier de 32 Mio avec un ext4
# VIDE de 16 Mio au début (étiquette ZR_TEST), compressé (gzip -9n).
# La seconde moitié, hors du système de fichiers, est celle que le point 4
# de zverrou-b1lte.sh essaie d'écraser (sans rien abîmer si le refus manque).
# Reproductible : UUID, graine de hachage et date fixés, gzip sans nom ni date.
# Aucun identifiant. Utilisé par scripts/build-boot-b1lte.sh (profil verrouram)
# et scripts/test-zverrou-b1lte.sh. Écrit pour ztOS beyond1lte, 2026-11-22.
#
#   sh scripts/mkverrou-img.sh SORTIE.img.gz
set -eu
OUT=${1:?usage : mkverrou-img.sh SORTIE.img.gz}
command -v mkfs.ext4 >/dev/null || { echo "mkfs.ext4 absent (e2fsprogs)" >&2; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT INT TERM
truncate -s 32M "$T/verrou.img"
E2FSPROGS_FAKE_TIME=1767225600 mkfs.ext4 -q -F -L ZR_TEST \
	-U 2a7e57a0-0000-4000-8000-000000000001 \
	-E hash_seed=2a7e57a0-0000-4000-8000-000000000002,root_owner=0:0,nodiscard \
	"$T/verrou.img" 16M
gzip -9n -c "$T/verrou.img" > "$OUT"

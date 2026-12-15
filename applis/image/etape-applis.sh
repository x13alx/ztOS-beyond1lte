# SPDX-License-Identifier: GPL-2.0-or-later
# ztOS 0.6, shell 3 : FRAGMENT pour scripts/build-b1lte-image.sh (fichier
# carrefour, au shell 1). Ce fichier n'est pas lancé seul.
#
# Où : dans l'étape « ztMETRO », APRÈS les boucles d'installation des
# programmes de l'amont (une appli de applis/ qui garde le nom d'une appli de
# l'amont, comme ztfiles, la remplace ainsi), et AVANT la ligne
#     rm -rf --one-file-system "${B:?}"
# parce que applis/ se compile contre le cœur corrigé de $B/ztmetro.
#
# Variables du script d'image utilisées : SRC, B, R, ch, say, die.
# Paquets : devices/samsung-beyond1lte/paquets.d/s03-applis.txt.

say "applis/ (applications de ztOS, sur le cœur corrigé)"
[ -f "$SRC/applis/Makefile" ] || die "applis/Makefile absent de $SRC"
cp -a --no-preserve=ownership "$SRC/applis" "$B/applis"
# all : cœur une fois (libzmc.a), commun/ une fois (libzc.a), puis les applis.
# check : les tests de applis/ dans la racine arm64 (leur seul passage en
# arm64 ; sans écran ; quelques secondes en natif, à mesurer ici).
ch sh -c 'cd /usr/src/ztos/applis &&
	make -j"$(nproc)" ZTMETRO=/usr/src/ztos/ztmetro O=/usr/src/ztos/applis-construit all &&
	make -j"$(nproc)" ZTMETRO=/usr/src/ztos/ztmetro O=/usr/src/ztos/applis-construit check &&
	make ZTMETRO=/usr/src/ztos/ztmetro O=/usr/src/ztos/applis-construit install' ||
	die "applis/ : compilation, tests ou installation en échec"
# (l'arbre $B, donc $B/applis et $B/applis-construit, est effacé juste après
# par la ligne existante)

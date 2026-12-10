#!/bin/sh
# zsuper-b1lte : lit les métadonnées LP (partitions dynamiques d'Android) au
# début de la partition physique `system` du Galaxy S10 (beyond1lte), qui sert
# de « super » sous Evolution X, et donne pour chaque partition logique son
# nom, son décalage et sa taille en octets. Écrit pour ztOS beyond1lte
# (2026-11-22, voie 1 : system / vendor / product lus dans cette partition).
#
#   zsuper-b1lte            partition PARTNAME=system, cherchée dans /sys
#                        (règle 12 : jamais de /dev/block/sdXN en dur),
#                        taille vérifiée (5 976 883 200 octets, relevé du
#                        2026-11-21)
#   zsuper-b1lte FICHIER    une copie (au moins les 1 premiers Mio) : test
#   zsuper-b1lte -v ...     détails sur la sortie d'erreur
#
# Sortie (stdout), une ligne par partition logique :
#   nom décalage_octets taille_octets
# par exemple « vendor 1124990976 197005312 ». C'est ce qu'il faut à
# `losetup -r -o DECALAGE [--sizelimit TAILLE]` ou à une table dm-linear.
#
# LECTURE SEULE : seulement od / dd en lecture, jamais d'écriture, jamais de
# montage. Rien n'est figé : les décalages sont relus à chaque appel (ils
# changent avec une mise à jour d'Evolution X).
#
# Format (AOSP system/core/fs_mgr/liblp, include/liblp/metadata_format.h) :
#   - 4096 octets réservés, puis la géométrie (LpMetadataGeometry, magic
#     0x616c4467 « gDla ») et sa copie, 4096 octets chacune ;
#   - à 12288 : l'emplacement (slot) 0 des métadonnées, en-tête
#     LpMetadataHeader (magic 0x414c5030 « 0PLA », v10.0 : 128 octets,
#     v10.2 : 256), puis les tables : partitions (52 octets l'entrée),
#     extents (24), groupes (48), périphériques (64).
#   - extent : num_sectors (u64), target_type (u32, 0 = linéaire),
#     target_data (u64, secteur de 512 octets dans le périphérique),
#     target_source (u32, index du périphérique).
# Contrôles : magics, version majeure 10, SHA-256 de la géométrie, de
# l'en-tête et des tables (comme liblp), un seul périphérique nommé
# « system » dont la taille est celle de la partition lue, chaque partition
# en UN seul extent linéaire dans les bornes. Le moindre écart : rien sur
# stdout, message sur stderr, code 1.
#
# Fonctionne avec le shell et les commandes de busybox (image de secours :
# od, dd, tr, sha256sum, sed, grep, blockdev) et dans la racine Arch
# (coreutils). Arithmétique sur 64 bits (ash et dash le font).
#
# Variable de TEST seulement : ZSUPER_SYS (à la place de /sys).

set -u
SYS=${ZSUPER_SYS:-/sys}
PARTNAME=system
EXPECT_SIZE=5976883200	# sda25 « system », relevé du 2026-11-21 (blockdev)
VERBOSE=0

die() { echo "zsuper: $*" >&2; exit 1; }
info() { [ $VERBOSE = 1 ] && echo "zsuper: $*" >&2; return 0; }

[ "${1:-}" = -v ] && { VERBOSE=1; shift; }
[ $# -le 1 ] || { echo "usage : zsuper-b1lte [-v] [FICHIER]" >&2; exit 2; }

# --- la source ---
if [ $# = 1 ]; then
	F=$1
	[ -f "$F" ] || die "$F : pas un fichier ordinaire (pour un disque : sans argument)"
	SRC_SIZE=
	info "source : fichier $F (taille de la partition non vérifiable)"
else
	n=0 dev=
	for u in "$SYS"/class/block/*/uevent; do
		[ -r "$u" ] || continue
		grep -qx "PARTNAME=$PARTNAME" "$u" || continue
		n=$((n + 1))
		dev=$(sed -n 's/^DEVNAME=//p' "$u")
	done
	[ $n = 1 ] || die "$n partitions PARTNAME=$PARTNAME (il en faut exactement une)"
	F=/dev/$dev
	[ -b "$F" ] || die "$F n'est pas un périphérique bloc"
	SRC_SIZE=$(blockdev --getsize64 "$F") || die "taille de $F illisible"
	[ "$SRC_SIZE" = $EXPECT_SIZE ] || die "$F : $SRC_SIZE octets, attendu $EXPECT_SIZE"
	info "source : $F (PARTNAME=$PARTNAME, $SRC_SIZE octets)"
fi

# --- lecture (petit-boutiste) ---
u16() { od -An -t u2 -j "$1" -N 2 "$F" | tr -d ' \n'; }
u32() { od -An -t u4 -j "$1" -N 4 "$F" | tr -d ' \n'; }
u64() { lo=$(u32 "$1"); hi=$(u32 $(($1 + 4))); echo $((hi * 4294967296 + lo)); }
hex() { od -An -v -t x1 -j "$1" -N "$2" "$F" | tr -d ' \n'; }
str() { dd if="$F" bs=1 skip="$1" count="$2" 2>/dev/null | tr -d '\000'; }
# SHA-256 de LEN octets à OFF, les 32 octets de la somme (à OFF+CK) remis à zéro
sum0() {
	{ dd if="$F" bs=1 skip="$1" count="$3" 2>/dev/null
	  dd if=/dev/zero bs=32 count=1 2>/dev/null
	  dd if="$F" bs=1 skip=$(($1 + $3 + 32)) count=$(($2 - $3 - 32)) 2>/dev/null
	} | sha256sum | cut -d' ' -f1
}
sumr() { dd if="$F" bs=1 skip="$1" count="$2" 2>/dev/null | sha256sum | cut -d' ' -f1; }
num() { case "$1" in ''|*[!0-9]*) die "lecture impossible ($2)" ;; esac; }

# --- géométrie ---
G=4096
m=$(u32 $G); num "$m" "géométrie"
[ "$m" = 1634485351 ] || die "pas de géométrie LP à $G (magic $m)"
gsize=$(u32 $((G + 4)))
[ "$gsize" = 52 ] || die "taille de géométrie inattendue : $gsize"
[ "$(sum0 $G "$gsize" 8)" = "$(hex $((G + 8)) 32)" ] || die "somme SHA-256 de la géométrie fausse"
maxsize=$(u32 $((G + 40))); slots=$(u32 $((G + 44))); lbs=$(u32 $((G + 48)))
info "géométrie : metadata_max_size $maxsize, $slots emplacement(s), bloc logique $lbs"

# --- en-tête de l'emplacement 0 ---
M=$((4096 + 2 * 4096))
m=$(u32 $M); num "$m" "en-tête"
[ "$m" = 1095520304 ] || die "pas d'en-tête LP à $M (magic $m)"
major=$(u16 $((M + 4))); minor=$(u16 $((M + 6)))
[ "$major" = 10 ] || die "version $major.$minor non prise en charge"
hsize=$(u32 $((M + 8)))
case "$hsize" in 128|256) ;; *) die "taille d'en-tête inattendue : $hsize" ;; esac
[ "$(sum0 $M "$hsize" 12)" = "$(hex $((M + 12)) 32)" ] || die "somme SHA-256 de l'en-tête fausse"
tsize=$(u32 $((M + 44)))
[ $((hsize + tsize)) -le "$maxsize" ] || die "tables trop grandes ($tsize)"
T=$((M + hsize))
[ "$(sumr $T "$tsize")" = "$(hex $((M + 48)) 32)" ] || die "somme SHA-256 des tables fausse"
info "métadonnées v$major.$minor, en-tête $hsize, tables $tsize octets, sommes bonnes"

desc() {	# $1 = position du descripteur dans l'en-tête -> "décalage nombre taille"
	echo "$(u32 $((M + $1))) $(u32 $((M + $1 + 4))) $(u32 $((M + $1 + 8)))"
}
set -- $(desc 80); p_off=$1 p_num=$2 p_sz=$3
set -- $(desc 92); e_off=$1 e_num=$2 e_sz=$3
set -- $(desc 116); b_off=$1 b_num=$2 b_sz=$3
[ "$p_sz" = 52 ] && [ "$e_sz" = 24 ] && [ "$b_sz" = 64 ] ||
	die "tailles d'entrées inattendues ($p_sz/$e_sz/$b_sz)"
for t in "$p_off $p_num $p_sz" "$e_off $e_num $e_sz" "$b_off $b_num $b_sz"; do
	set -- $t
	[ $(($1 + $2 * $3)) -le "$tsize" ] || die "table hors des métadonnées"
done

# --- le périphérique : un seul, « system », de la taille de la source ---
[ "$b_num" = 1 ] || die "$b_num périphériques (attendu 1)"
B=$((T + b_off))
bname=$(str $((B + 24)) 36); bfirst=$(u64 $B); bsize=$(u64 $((B + 16)))
[ "$bname" = "$PARTNAME" ] || die "périphérique « $bname » (attendu $PARTNAME)"
[ -z "$SRC_SIZE" ] || [ "$bsize" = "$SRC_SIZE" ] || die "taille du périphérique $bsize != $SRC_SIZE"
info "périphérique $bname : premier secteur logique $bfirst, $bsize octets"

# --- les partitions ---
out=
i=0
while [ $i -lt "$p_num" ]; do
	P=$((T + p_off + i * 52))
	name=$(str $P 36)
	first=$(u32 $((P + 40))); next=$(u32 $((P + 44)))
	case "$name" in ''|*[!A-Za-z0-9_]*) die "nom de partition invalide (entrée $i)" ;; esac
	[ "$next" = 1 ] || die "$name : $next extents (attendu 1 : losetup ne sait pas en enchaîner)"
	[ "$first" -lt "$e_num" ] || die "$name : extent $first hors de la table"
	E=$((T + e_off + first * 24))
	ns=$(u64 $E); ty=$(u32 $((E + 8))); sec=$(u64 $((E + 12))); src=$(u32 $((E + 20)))
	[ "$ty" = 0 ] || die "$name : extent de type $ty (attendu 0, linéaire)"
	[ "$src" = 0 ] || die "$name : extent sur le périphérique $src"
	[ "$sec" -ge "$bfirst" ] || die "$name : commence avant le premier secteur logique"
	o=$((sec * 512)); s=$((ns * 512))
	[ $((o + s)) -le "$bsize" ] || die "$name : dépasse la fin du périphérique"
	info "$name : secteurs $sec + $ns"
	out="$out$name $o $s
"
	i=$((i + 1))
done
[ -n "$out" ] || die "aucune partition"
printf '%s' "$out"

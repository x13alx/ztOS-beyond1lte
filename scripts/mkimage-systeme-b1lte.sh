#!/bin/bash
# Fabrique l'image du SYSTÈME de ztOS pour la partition « system » du Galaxy
# S10 (beyond1lte), dans la répartition sur deux partitions
# (docs/etudes/etude-partitions-distinctes.md, sections 2 et 7.1) : un EROFS
# étiqueté ZR_SYS, en lecture seule par nature. Appelé par
# scripts/build-b1lte-image.sh --partitions deux, sur la racine finie ; peut
# aussi tourner seul. Écrit pour ztOS beyond1lte, 2026-12-11.
#
#   scripts/mkimage-systeme-b1lte.sh RACINE SORTIE.img [--donnees-essai F.img]
#
# Contrôles : la racine a /sbin/init, /etc/os-release et le marqueur de
# premier démarrage ; son fstab ne monte pas « / » (la racine est réunie avant,
# par pre-root-sysdata.sh) ; l'image tient dans la partition system relevée ;
# ni identité (machine-id vide, aucune clé d'hôte SSH), ni /var/lib/pacman ;
# son superbloc est relu (magic EROFS, étiquette ZR_SYS) ; fsck.erofs passe.
# Sans compression pour l'instant : c'est le format le plus simple à lire pour
# le noyau, et la racine (environ 4 Gio) tient dans system (5 700 Mio). La
# compression se décidera sur mesure, taille et temps de démarrage.
#
# --donnees-essai : fabrique en plus un petit ext4 VIDE étiqueté ZR_DATA, pour
# les essais en mémoire seulement. Sur le téléphone, le système de fichiers
# des données est créé par la recovery, à la taille de userdata : aucune image
# de données n'est écrite ni agrandie.
set -eu
SYSTEM_BYTES=5976883200	# partition system, relevé du 2026-11-22 (blockdev)
die() { echo "mkimage-systeme: $*" >&2; exit 1; }
[ $# -ge 2 ] || { sed -n '2,24p' "$0" >&2; exit 2; }
R=$1; OUT=$2; shift 2
DATA=
while [ $# -gt 0 ]; do
	case $1 in
	--donnees-essai) DATA=$2; shift 2 ;;
	*) die "option inconnue : $1" ;;
	esac
done
command -v mkfs.erofs >/dev/null || die "mkfs.erofs absent (paquet erofs-utils)"
command -v fsck.erofs >/dev/null || die "fsck.erofs absent (paquet erofs-utils)"
[ -d "$R" ] || die "racine absente : $R"
[ -x "$R/sbin/init" ] || [ -L "$R/sbin/init" ] || die "pas de /sbin/init dans la racine"
[ -s "$R/etc/os-release" ] || [ -L "$R/etc/os-release" ] || die "pas de /etc/os-release dans la racine"
[ -e "$R/etc/zboot-firstboot" ] || die "marqueur /etc/zboot-firstboot absent"
for d in etc var home root; do
	[ -d "$R/$d" ] || die "pas de /$d dans la racine (points de montage de la forme B)"
done
if [ -e "$R/etc/fstab" ] && awk '$1 !~ /^#/ && $2 == "/" { f = 1 } END { exit !f }' "$R/etc/fstab"; then
	die "le fstab de la racine monte « / » : il ne doit plus le faire sur deux partitions"
fi
if grep -rqs "ZR_ARCH" "$R/etc/fstab" "$R/etc/systemd/system" 2>/dev/null; then
	die "la racine nomme encore ZR_ARCH dans fstab ou dans une unité systemd"
fi
# forme B (2026-12-12) : aucune identité dans l'image (créées au premier
# démarrage, dans les données), base de pacman avec le système
[ -f "$R/etc/machine-id" ] && [ ! -s "$R/etc/machine-id" ] || die "/etc/machine-id absent ou non vide : l'identité se crée au premier démarrage"
[ -z "$(find "$R/etc/ssh" -name 'ssh_host_*' 2>/dev/null | head -n 1)" ] || die "clé d'hôte SSH dans la racine"
[ ! -e "$R/var/lib/pacman" ] || die "/var/lib/pacman dans la racine : la base de pacman suit le système (forme_b)"

rm -f "$OUT"
# -T 0 et -U fixe : deux constructions de la même racine donnent la même image
mkfs.erofs -L ZR_SYS -T 0 -U 00000000-0000-0000-0000-000000000000 "$OUT" "$R" > "$OUT.log" 2>&1 ||
	{ tail -n 5 "$OUT.log" >&2; die "mkfs.erofs a échoué"; }
rm -f "$OUT.log"
n=$(stat -c %s "$OUT")
[ "$n" -le "$SYSTEM_BYTES" ] || die "image de $n octets : ne tient pas dans system ($SYSTEM_BYTES)"
[ "$(od -v -An -tx1 -j 1024 -N 4 "$OUT" | tr -d ' ')" = e2e1f5e0 ] || die "magic EROFS absent de l'image"
[ "$(od -v -An -tx1 -j 1088 -N 16 "$OUT" | tr -d ' ')" = 5a525f53595300000000000000000000 ] ||
	die "étiquette ZR_SYS absente de l'image"
fsck.erofs "$OUT" >/dev/null 2>&1 || die "fsck.erofs refuse l'image"
echo "systeme : $OUT, $n octets ($((n / 1048576)) Mio sur $((SYSTEM_BYTES / 1048576)) Mio de system), ZR_SYS, EROFS"
sha256sum "$OUT"

if [ -n "$DATA" ]; then
	rm -f "$DATA"
	mke2fs -q -t ext4 -L ZR_DATA -m 1 -O ^orphan_file "$DATA" 256M || die "mke2fs des données d'essai a échoué"
	[ "$(od -v -An -tx1 -j 1144 -N 16 "$DATA" | tr -d ' ')" = 5a525f44415441000000000000000000 ] ||
		die "étiquette ZR_DATA absente"
	echo "donnees d'essai : $DATA, ext4 vide de 256 Mio, ZR_DATA (essais en mémoire seulement)"
fi
echo "MKIMAGE_SYSTEME_OK"

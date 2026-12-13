#!/bin/sh
# zsysver : la version du système installé, pour le titre de la recovery
# (« ztOS 0.5.2 recovery »). /bin/zsysver du profil recovery de
# scripts/build-boot-b1lte.sh. Écrit pour ztOS beyond1lte par x13alx, avec
# Claude (Anthropic), 2026-12-12 ; docs/recovery/plan-de-construction.md,
# section 15, point 4 (« la version du système installé dans le titre »).
#
#   zsysver DOSSIER   lit /etc/os-release du système installé et le copie dans
#                     DOSSIER/etc/os-release (au plus 4 096 octets), ce que
#                     lit « zrecovery --systeme DOSSIER ». Rien d'autre.
#
# LECTURE SEULE, et rien ne reste monté :
#   1. la partition : exactement UNE partition PARTNAME=system, de 5 976 883 200
#      octets (règle 12), déjà en lecture seule pour le noyau (ro = 1) ET pour
#      le bloc (blockdev --getro = 1) : « zufs » l'y a mise ; sinon, rien ;
#   2. montage EROFS en lecture seule (EROFS ne sait pas écrire), nosuid,
#      nodev, noexec, sur un dossier de /run ; autre chose qu'EROFS (Android,
#      forme A, partition vide) : le montage échoue, pas de version ;
#   3. os-release : etc/os-release, sinon usr/lib/os-release, un vrai fichier
#      (pas un lien, qui viserait la recovery), copié ;
#   4. démontage, puis vérifié dans /proc/mounts.
# Codes : 0 version copiée ; 1 pas de version (rien n'est resté monté) ;
# 2 usage ; 3 la partition est RESTÉE MONTÉE (démontage refusé) : le
# lanceur démarre alors la recovery sans stockage, aucune écriture possible.
# zsysver n'appelle jamais zufs, n'ouvre aucune partition en écriture, ne
# touche ni userdata, ni efs, ni aucune autre partition.
#
# Variables de TEST seulement (scripts/test-zsysver-b1lte.sh) : ZSV_SYS,
# ZSV_DEV, ZSV_RUN, ZSV_MOUNTS, ZSV_MOUNT, ZSV_UMOUNT, ZSV_BLOCKDEV.
set -u
case "${1:-}:$#" in
/*:1) OUT=$1 ;;
*) echo "usage : zsysver DOSSIER (chemin absolu)" >&2; exit 2 ;;
esac
SYS=${ZSV_SYS:-/sys}
DEV=${ZSV_DEV:-/dev}
RUN=${ZSV_RUN:-/run}
MOUNTS=${ZSV_MOUNTS:-/proc/mounts}
MOUNT=${ZSV_MOUNT:-mount}
UMOUNT=${ZSV_UMOUNT:-umount}
BLOCKDEV=${ZSV_BLOCKDEV:-blockdev}
# taille de PARTNAME=system, celle des deux outils qui l'écrivent
PSIZE=5976883200
M=$RUN/zsysver.mnt

dit() { echo "zsysver: $*"; }

# la partition : une seule, sa taille, en lecture seule des deux côtés
P= n=0
for u in "$SYS"/class/block/*/uevent; do
	[ -r "$u" ] && grep -qx 'PARTNAME=system' "$u" || continue
	n=$((n + 1)); P=$(sed -n 's/^DEVNAME=//p' "$u")
done
[ "$n" = 1 ] || { dit "$n partition(s) PARTNAME=system (il en faut une)"; exit 1; }
case $P in sd[a-z]*[0-9]) ;; *) dit "nom inattendu : $P"; exit 1 ;; esac
t=$(cat "$SYS/class/block/$P/size" 2>/dev/null) || t=
case $t in '' | *[!0-9]*) dit "$P : taille illisible"; exit 1 ;; esac
[ "$((t * 512))" = "$PSIZE" ] || { dit "$P : $((t * 512)) octets, attendu $PSIZE"; exit 1; }
[ "$(cat "$SYS/class/block/$P/ro" 2>/dev/null)" = 1 ] && [ "$("$BLOCKDEV" --getro "$DEV/$P" 2>/dev/null)" = 1 ] ||
	{ dit "$P n'est pas en lecture seule : rien n'est monte"; exit 1; }
! grep -q "^$DEV/$P " "$MOUNTS" 2>/dev/null || { dit "$P deja monte : rien n'est fait"; exit 1; }
[ ! -e "$M" ] || rmdir "$M" 2>/dev/null || { dit "$M existe et n'est pas vide"; exit 1; }

mkdir -p "$M" || exit 1
if ! "$MOUNT" -t erofs -o ro,nosuid,nodev,noexec "$DEV/$P" "$M" 2>/dev/null; then
	rmdir "$M" 2>/dev/null
	dit "$P : pas un systeme EROFS (pas de version)"
	exit 1
fi
e=1
for f in etc/os-release usr/lib/os-release; do
	[ -f "$M/$f" ] && [ ! -L "$M/$f" ] || continue
	mkdir -p "$OUT/etc" && head -c 4096 "$M/$f" > "$OUT/etc/os-release" && e=0
	break
done
"$UMOUNT" "$M" 2>/dev/null
if grep -q " $M " "$MOUNTS" 2>/dev/null; then
	dit "ALERTE : $M reste monte"
	exit 3
fi
rmdir "$M" 2>/dev/null
[ "$e" = 0 ] && dit "version lue ($P)" || { rm -f "$OUT/etc/os-release"; dit "$P : pas d'os-release"; }
exit "$e"

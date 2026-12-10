#!/bin/sh
# zverrou : le test du « verrou après montage » (docs/procedures/installation-ztos.md
# section 2.4, protection d) sur NOTRE noyau 7.1, SANS l'UFS. Image de
# secours verrouram (scripts/build-boot-b1lte.sh), lancé à la main par telnet :
#
#   zverrou
#
# Tout se passe en RAM : /lib/zboot/verrou.img.gz (32 Mio, ext4 vide de
# 16 Mio, fabriqué dans WSL par scripts/mkverrou-img.sh) est décompressé
# dans /run (tmpfs) et attaché à un loop libre. AUCUN périphérique du
# téléphone n'est touché : le script REFUSE de démarrer si un disque sd*
# existe (/dev ou /sys/class/block). Points de scripts/test-verrou-loop.sh :
#   1  montage ro puis remontage rw, loop encore écrivable : OK
#   2  blockdev --setro du loop : getro = 1
#   3  écritures dans le système de fichiers + sync : OK
#   4  dd vers le loop (hors du système de fichiers) : refusé
#   5  mount -o remount,rw : refusé (constaté sur le téléphone et dans WSL :
#      « Permission denied », le montage reste rw)
#   7  ici : démontage seulement ; e2fsck -fn est fait dans WSL, sur l'image
#      renvoyée par nc (décision de x13alx : option A)
#   8  remontage ro : le fichier écrit en 3 a la même SHA-256
#   9  dmesg : « Trying to write to read-only block-device loopN »
#   (6, resize2fs : absent de busybox, sauté ; conclu dans WSL)
# Puis : loop détaché, SHA-256 de l'image affichée, image servie UNE fois
# par « nc -l -p 5555 » (dans WSL : nc -d 172.16.42.1 5555 > verrou.img).
#
# Variables de test (scripts/test-zverrou-b1lte.sh, dans WSL) seulement :
# ZVERROU_DEV, ZVERROU_SYS (où chercher les sd*), ZVERROU_IMG, ZVERROU_PORT,
# ZVERROU_RUN (au lieu de /run).
# Écrit pour ztOS beyond1lte, 2026-11-22 (étape 7). Messages en ASCII.
set -u
DEV=${ZVERROU_DEV:-/dev}
SYS=${ZVERROU_SYS:-/sys}
SRC=${ZVERROU_IMG:-/lib/zboot/verrou.img.gz}
PORT=${ZVERROU_PORT:-5555}
T=${ZVERROU_RUN:-/run}/zverrou
IMG=$T/verrou.img
MNT=$T/mnt
SIZE=33554432	# 32 Mio (mkverrou-img.sh)

die() { echo "zverrou: $*" >&2; exit 2; }
[ "$(id -u)" = 0 ] || die "a lancer en root"
for f in "$DEV"/sd* "$SYS"/class/block/sd*; do
	[ ! -e "$f" ] || die "$f existe : un disque est present, REFUS (aucun sd* ne doit exister dans verrouram)"
done
[ -s "$SRC" ] || die "image absente : $SRC"
[ ! -e "$T" ] || die "$T existe deja (test precedent ?) : redemarrer"

L=
cleanup() {
	grep -q " $MNT " /proc/mounts && umount "$MNT"
	# --setrw avant -d : sinon le drapeau du point 2 resterait sur ce loop
	if [ -n "$L" ] && losetup "$L" 2>/dev/null | grep -qF "$IMG"; then
		blockdev --setrw "$L"; losetup -d "$L"
	fi
	rm -rf "${T:?}"
}
trap cleanup EXIT
trap 'exit 1' INT TERM
mkdir -p "$MNT" || die "mkdir $MNT"
gunzip -c "$SRC" > "$IMG" || die "decompression"
[ "$(stat -c %s "$IMG")" = $SIZE ] || die "taille de l'image : $(stat -c %s "$IMG") (attendu $SIZE)"
echo "image : $IMG, sha256 $(sha256sum "$IMG" | cut -d' ' -f1)"

# Le losetup de busybox (libbb/loop.c, set_loop) se replie EN SILENCE sur
# O_RDONLY si le fichier ou le loop ne s'ouvre pas en écriture : le noyau
# crée alors un loop en lecture seule, et le point 1 échoue avant tout
# verrou. D'où : ouverture en écriture vérifiée
# avant, et getro = 0 exigé après.
L=$(losetup -f) || die "pas de loop libre"
case "$L" in /dev/loop[0-9]*) ;; *) die "loop inattendu : $L" ;; esac
N=${L#/dev/}
( : 1<> "$IMG" ) 2>/dev/null || die "$IMG ne s'ouvre pas en ecriture (losetup ferait un loop en lecture seule)"
( : 1<> "$L" ) 2>/dev/null || die "$L ne s'ouvre pas en ecriture (losetup ferait un loop en lecture seule)"
losetup "$L" "$IMG" || die "losetup $L"
losetup "$L" | grep -qF "$IMG" || die "$L ne porte pas $IMG"
[ "$(blockdev --getsize64 "$L")" = $SIZE ] || die "$L : taille inattendue"
R1=$(blockdev --getro "$L"); R2=$(cat /sys/block/$N/ro 2>/dev/null)
echo "loop : $L -> $IMG (blockdev --getro $R1, /sys/block/$N/ro ${R2:-?})"
# Un « blockdev --setro » antérieur sur ce loop (BD_READ_ONLY de son disque,
# block/ioctl.c) survit à « losetup -d » : loop.c ne pose que set_disk_ro
# (GD_READ_ONLY). Une seule tentative de --setrw, sur CE loop seulement
# (il ne porte qu'un fichier en RAM) ; un loop vraiment en lecture seule
# (GD_READ_ONLY) le reste, et on s'arrête.
if [ "$R1" != 0 ] || [ "$R2" != 0 ]; then
	echo "loop : $L en lecture seule (drapeau d'un test precedent ?) : blockdev --setrw $L, une fois"
	blockdev --setrw "$L"
	R1=$(blockdev --getro "$L"); R2=$(cat /sys/block/$N/ro 2>/dev/null)
	echo "loop : apres --setrw : getro $R1, /sys/block/$N/ro ${R2:-?}"
fi
[ "$R1" = 0 ] && [ "$R2" = 0 ] ||
	die "$L est en LECTURE SEULE des sa creation (getro $R1, sys ${R2:-?}) : test impossible, rien n'a ete monte"
D0=$(dmesg | wc -l)	# on ne lira que les lignes suivantes

FAIL=0
ok() { echo "  ok    $*"; }
ko() { echo "  KO    $*"; FAIL=1; }
mode() { awk -v m="$MNT" '$2 == m { split($4, o, ","); print o[1] }' /proc/mounts; }

echo "1 montage ro puis remontage rw"
E=$(mount -t ext4 -o ro "$L" "$MNT" 2>&1 && mount -o remount,rw "$MNT" 2>&1)
if [ "$(mode)" = rw ]; then
	ok "1 rw avant le verrou"
else
	ko "1 montage (mode : $(mode), getro $(blockdev --getro "$L")) : $E"; exit 1
fi

echo "2 verrou"
blockdev --setro "$L"
[ "$(blockdev --getro "$L")" = 1 ] && ok "2 getro = 1" || ko "2 getro = $(blockdev --getro "$L")"

echo "3 ecritures avec le verrou"
if dd if=/dev/urandom of="$MNT/f" bs=1M count=4 2>/dev/null && mkdir -p "$MNT/d" &&
		echo test > "$MNT/d/t" && sync; then
	H=$(sha256sum "$MNT/f" | cut -d' ' -f1)
	ok "3 4 Mio ecrits, sync OK (sha256 $(echo "$H" | cut -c1-16)...)"
else
	ko "3 ecriture refusee dans le systeme de fichiers"; H=
fi

echo "4 dd vers $L (24 Mio, hors du systeme de fichiers)"
E=$(dd if=/dev/zero of="$L" bs=4096 count=1 seek=6144 conv=notrunc 2>&1); C=$?
if [ $C != 0 ] && echo "$E" | grep -qi -e "permission denied" -e "operation not permitted"; then
	ok "4 refuse : $(echo "$E" | head -n 1)"
else
	ko "4 code $C : $E"
fi

echo "5 remontage rw"
E=$(mount -o remount,rw "$MNT" 2>&1); C=$?
if echo "$E" | grep -qi -e "write-protected" -e "read-only" -e "permission denied"; then
	ok "5 refuse (code $C, maintenant $(mode)) : $(echo "$E" | head -n 1)"
else
	ko "5 code $C, maintenant $(mode) : $E"
fi

echo "7 demontage (e2fsck dans WSL)"
sync
if umount "$MNT"; then ok "7 demontage"; else ko "7 demontage"; fi

echo "8 relecture"
if mount -t ext4 -o ro "$L" "$MNT"; then
	[ -n "$H" ] && [ "$(sha256sum "$MNT/f" | cut -d' ' -f1)" = "$H" ] && ok "8 meme SHA-256 apres remontage" || ko "8 fichier different"
	umount "$MNT" || ko "8 demontage"
else
	ko "8 remontage ro impossible"
fi

echo "9 dmesg"
W=$(dmesg | tail -n +$((D0 + 1)) | grep -i "read-only block-device $N" | head -n 1)
[ -n "$W" ] && ok "9 $W" || ko "9 pas d'avertissement pour $N dans dmesg"

grep -q " $MNT " /proc/mounts && { ko "encore monte"; exit 1; }
blockdev --setrw "$L" && [ "$(blockdev --getro "$L")" = 0 ] || ko "blockdev --setrw $L avant le detachement"
losetup -d "$L" || { ko "losetup -d $L"; exit 1; }
L=
echo
if [ $FAIL = 0 ]; then echo "VERROU OK (points 1 2 3 4 5 7 8 9 ; reste e2fsck dans WSL)"; else echo "ECHECS"; fi
echo "SHA256 a comparer dans WSL : $(sha256sum "$IMG" | cut -d' ' -f1)"
echo "envoi sur le port $PORT (une fois) ; dans WSL : nc -d 172.16.42.1 $PORT > verrou.img"
nc -l -p "$PORT" < "$IMG"
echo "envoi termine (code $?)"
[ $FAIL = 0 ]

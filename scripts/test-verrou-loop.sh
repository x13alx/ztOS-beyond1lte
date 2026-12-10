#!/bin/sh
# Test du « verrou après montage » (docs/procedures/installation-ztos.md section 2.4,
# proposition d) sur un périphérique loop, dans WSL, à lancer par x13alx :
#
#   sudo sh scripts/test-verrou-loop.sh
#
# Tout se passe dans un dossier temporaire : un fichier image de 256 Mio, un
# loop pris par « losetup -f » (jamais un loop déjà utilisé), un ext4 de
# 128 Mio dedans. AUCUN autre périphérique n'est touché. Nettoyage à la
# sortie (démontage, blockdev --setrw puis losetup -d, rm -rf "${T:?}"), même en cas d'erreur.
#
# Ce qu'on vérifie (noyau de WSL ; le téléphone aura le 7.1, à revérifier
# là-bas dans une image de test) :
#   1  montage en lecture seule puis remontage en écriture (comme
#      l'initramfs puis systemd-remount-fs), loop encore écrivable : OK
#   2  blockdev --setro du loop : getro = 1
#   3  écritures dans le système de fichiers monté + sync : OK
#      (bio_check_ro ne fait qu'avertir)
#   4  dd vers /dev/loopN : refusé (« Permission denied » ou « Operation not
#      permitted » : selon le noyau, refus à l'ouverture ou à l'écriture)
#   5  mount -o remount,rw : refusé (« write-protected » ou « read-only »)
#   6  resize2fs en ligne (128 -> 256 Mio) avec le verrou : INFORMATION
#      (dit si zboot-firstboot peut agrandir après le verrou)
#   7  démontage, e2fsck -fn propre (code 0)
#   8  remontage en lecture seule : le fichier écrit en 3 a la même SHA-256
#   9  dmesg : « Trying to write to read-only block-device loopN »
# Écrit pour ztOS beyond1lte, 2026-11-22 (étape 7).
set -u
[ "$(id -u)" = 0 ] || { echo "a lancer avec sudo" >&2; exit 2; }
for t in losetup blockdev mkfs.ext4 e2fsck resize2fs mount umount dd sha256sum dmesg truncate; do
	command -v $t >/dev/null || { echo "outil manquant : $t" >&2; exit 2; }
done
T=$(mktemp -d /tmp/verrou-loop.XXXXXX)
IMG=$T/disque.img
MNT=$T/mnt
L=
cleanup() {
	mountpoint -q "$MNT" 2>/dev/null && umount "$MNT"
	# --setrw AVANT -d : le drapeau de --setro (BD_READ_ONLY du disque loop)
	# survit au détachement et rendrait le loop suivant en lecture seule
	if [ -n "$L" ]; then blockdev --setrw "$L" 2>/dev/null; losetup -d "$L" 2>/dev/null; fi
	rm -rf "${T:?}"
}
trap cleanup EXIT INT TERM
FAIL=0
ok() { echo "  ok    $*"; }
ko() { echo "  KO    $*"; FAIL=1; }
info() { echo "  info  $*"; }

mkdir -p "$MNT"
truncate -s 256M "$IMG"
mkfs.ext4 -q -F -L ZR_TEST "$IMG" 128M || { echo "mkfs a echoue" >&2; exit 1; }
L=$(losetup -f --show "$IMG") || { echo "pas de loop libre" >&2; exit 1; }
case "$L" in /dev/loop[0-9]*) ;; *) echo "loop inattendu : $L" >&2; exit 1 ;; esac
[ "$(losetup -n -O BACK-FILE "$L" | tr -d ' ')" = "$IMG" ] || { echo "$L ne porte pas $IMG" >&2; exit 1; }
N=${L#/dev/}
echo "loop : $L -> $IMG"
D0=$(dmesg | wc -l)	# dmesg n'est pas vidé : on ne lira que les lignes suivantes

echo "1 montage ro puis remontage rw"
if mount -t ext4 -o ro "$L" "$MNT" && mount -o remount,rw "$MNT"; then ok "1 rw avant le verrou"; else ko "1 montage"; exit 1; fi

echo "2 verrou"
blockdev --setro "$L"
[ "$(blockdev --getro "$L")" = 1 ] && ok "2 getro = 1" || ko "2 getro = $(blockdev --getro "$L")"

echo "3 ecritures avec le verrou"
if dd if=/dev/urandom of="$MNT/f" bs=1M count=32 status=none && mkdir -p "$MNT/d" &&
		echo test > "$MNT/d/t" && sync; then
	H=$(sha256sum "$MNT/f" | cut -d' ' -f1)
	ok "3 32 Mio ecrits, sync OK (sha256 ${H%"${H#????????????????}"}...)"
else
	ko "3 ecriture refusee dans le systeme de fichiers"; H=
fi

echo "4 dd vers $L"
E=$(dd if=/dev/zero of="$L" bs=4096 count=1 seek=30000 conv=notrunc status=none 2>&1); C=$?
if [ $C != 0 ] && echo "$E" | grep -qi -e "permission denied" -e "operation not permitted"; then ok "4 refuse : $E"; else ko "4 code $C : $E"; fi

echo "5 remontage rw"
E=$(mount -o remount,rw "$MNT" 2>&1); C=$?
if [ $C != 0 ] && echo "$E" | grep -qi -e "write-protected" -e "read-only"; then ok "5 refuse : $E"; else ko "5 code $C : $E"; fi

echo "6 resize2fs en ligne avec le verrou (information)"
B0=$(df -k --output=size "$MNT" | tail -n 1 | tr -d ' ')
E=$(resize2fs "$L" 2>&1); C=$?
B1=$(df -k --output=size "$MNT" | tail -n 1 | tr -d ' ')
info "6 code $C, taille ${B0} -> ${B1} Kio : $(echo "$E" | tail -n 1)"

echo "7 demontage, e2fsck"
sync
if umount "$MNT"; then ok "7 demontage"; else ko "7 demontage"; fi
E=$(e2fsck -fn "$L" 2>&1); C=$?
[ $C = 0 ] && ok "7 e2fsck -fn propre : $(echo "$E" | tail -n 1)" || ko "7 e2fsck code $C : $E"

echo "8 relecture"
if mount -t ext4 -o ro "$L" "$MNT"; then
	[ -n "$H" ] && [ "$(sha256sum "$MNT/f" | cut -d' ' -f1)" = "$H" ] && ok "8 meme SHA-256 apres remontage" || ko "8 fichier different"
	umount "$MNT"
else
	ko "8 remontage ro impossible"
fi

echo "9 dmesg"
W=$(dmesg | tail -n +$((D0 + 1)) | grep -i "read-only block-device $N" | head -n 1)
[ -n "$W" ] && ok "9 $W" || ko "9 pas d'avertissement pour $N dans dmesg"

echo
if [ $FAIL = 0 ]; then echo "VERROU OK"; else echo "ECHECS"; exit 1; fi

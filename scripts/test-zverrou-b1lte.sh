#!/bin/sh
# Test de kernel/beyond1lte/zverrou-b1lte.sh dans WSL, avec le busybox arm64 de
# l'initramfs (qemu-aarch64 par binfmt) : mêmes applets que sur le téléphone.
#
#   sh scripts/test-zverrou-b1lte.sh        refus seulement (sans root)
#   sudo sh scripts/test-zverrou-b1lte.sh   + le test complet, à lancer par x13alx
#
# Sans root (ni loop, ni montage) :
#   a  syntaxe (busybox sh -n)
#   b  pas root : refus, code 2
#   c  root d'un espace de noms (unshare -r), vrai /dev de WSL (sda...) :
#      refus « un disque est present », code 2, /run/zverrou pas créé
#   d  idem avec /dev et /sys vides mais image absente : refus, code 2
#   e  idem avec l'image, /run remplacé par un dossier temporaire : le loop
#      ne s'ouvre pas en écriture (pas de vrai root) : refus « ne s'ouvre
#      pas en ecriture » ou « pas de loop libre », code 2, dossier nettoyé
# Avec sudo (x13alx), d'abord un DIAGNOSTIC (0) : un loop de WSL attaché par le
# losetup de busybox sous qemu (avec la trace des appels openat et ioctl),
# puis par celui d'util-linux, et pour chacun /sys/block/loopN/ro ; dit si
# le loop en lecture seule vient de busybox/qemu ou de WSL.
# Puis /dev et /sys vides (le garde-fou sd* est contourné
# EXPRÈS, WSL a ses propres sda/sdb) ; image de scripts/mkverrou-img.sh ;
# un loop libre de WSL ; zverrou complet ; l'image est récupérée par
# « nc -d 127.0.0.1 PORT », comme le fera WSL depuis 172.16.42.1 :
#   e  zverrou : « VERROU OK », code 0 ; le point 9 (dmesg) n'est pas
#      testable sous qemu-user (klogctl non émulé) : seul KO admis, signalé
#   f  SHA-256 de l'image reçue = celle affichée par zverrou
#   g  e2fsck -fn propre sur l'image reçue (le point 7)
#   h  /run/zverrou retiré, loop détaché
# Écrit pour ztOS beyond1lte, 2026-11-22 (étape 7).
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BB=${BB:-$HOME/src/b1-build/busybox-arm64}
[ -n "${SUDO_USER:-}" ] && BB=${BB_SUDO:-/home/$SUDO_USER/src/b1-build/busybox-arm64}
Z=$ROOT/kernel/beyond1lte/zverrou-b1lte.sh
[ -x "$BB" ] || { echo "busybox arm64 absent : $BB" >&2; exit 2; }
T=$(mktemp -d /tmp/test-zverrou.XXXXXX)
# --setrw avant -d : le drapeau de --setro survit au détachement d'un loop
L0=
cleanup() {
	if [ -n "$L0" ]; then blockdev --setrw "$L0" 2>/dev/null; losetup -d "$L0" 2>/dev/null; fi
	rm -rf "${T:?}"
}
trap cleanup EXIT INT TERM
mkdir -p "$T/dev" "$T/sys/class/block"
FAIL=0
ok() { echo "  ok    $*"; }
ko() { echo "  KO    $*"; FAIL=1; }

"$BB" sh -n "$Z" && ok "a syntaxe" || ko "a syntaxe"

if [ "$(id -u)" != 0 ]; then
	E=$("$BB" sh "$Z" 2>&1); C=$?
	[ $C = 2 ] && echo "$E" | grep -q "a lancer en root" && ok "b refus sans root : $E" || ko "b code $C : $E"
	if unshare -r true 2>/dev/null; then
		E=$(unshare -r "$BB" sh "$Z" 2>&1); C=$?
		[ $C = 2 ] && echo "$E" | grep -q "un disque est present" && [ ! -e /run/zverrou ] &&
			ok "c refus avec le /dev de WSL : $E" || ko "c code $C : $E"
		E=$(ZVERROU_DEV=$T/dev ZVERROU_SYS=$T/sys ZVERROU_IMG=$T/absent unshare -r "$BB" sh "$Z" 2>&1); C=$?
		[ $C = 2 ] && echo "$E" | grep -q "image absente" && ok "d refus sans image : $E" || ko "d code $C : $E"
		sh "$ROOT/scripts/mkverrou-img.sh" "$T/verrou.img.gz" && mkdir -p "$T/run"
		E=$(ZVERROU_DEV=$T/dev ZVERROU_SYS=$T/sys ZVERROU_IMG=$T/verrou.img.gz ZVERROU_RUN=$T/run \
			unshare -r "$BB" sh "$Z" 2>&1); C=$?
		[ $C = 2 ] && echo "$E" | grep -q -e "ne s'ouvre pas en ecriture" -e "pas de loop libre" &&
			[ ! -e "$T/run/zverrou" ] && ok "e refus sans loop ecrivable, nettoye : $(echo "$E" | tail -n 1)" ||
			ko "e code $C : $E"
	else
		echo "  --    c, d : unshare -r refuse dans cette WSL (non testés)"
	fi
	echo "(test complet : sudo sh scripts/test-zverrou-b1lte.sh)"
else
	command -v e2fsck >/dev/null && command -v nc >/dev/null || { echo "e2fsck ou nc absent" >&2; exit 2; }
	[ ! -e /run/zverrou ] || { echo "/run/zverrou existe deja" >&2; exit 2; }
	sh "$ROOT/scripts/mkverrou-img.sh" "$T/verrou.img.gz" || { echo "mkverrou-img a echoue" >&2; exit 2; }
	echo "0 diagnostic : d'ou vient un loop en lecture seule ?"
	truncate -s 32M "$T/diag.img"
	L0=$(losetup -f)
	qemu-aarch64 -strace "$BB" losetup "$L0" "$T/diag.img" 2>&1 |
		grep -E 'openat\(.*(diag|loop)|ioctl|exit' | sed 's/^/    | /'
	echo "    busybox (qemu) : $L0 ro=$(cat /sys/block/${L0#/dev/}/ro 2>/dev/null) getro=$(blockdev --getro "$L0" 2>/dev/null)"
	blockdev --setrw "$L0" 2>/dev/null; losetup -d "$L0" 2>/dev/null; L0=
	L0=$(losetup -f --show "$T/diag.img")
	echo "    util-linux     : $L0 ro=$(cat /sys/block/${L0#/dev/}/ro) getro=$(blockdev --getro "$L0")"
	blockdev --setrw "$L0"; losetup -d "$L0"; L0=
	ls -ld /run "$T" | sed 's/^/    | /'
	findmnt -no FSTYPE,OPTIONS /run | sed 's/^/    | \/run : /'
	PORT=$((50000 + $$ % 10000))
	ZVERROU_DEV=$T/dev ZVERROU_SYS=$T/sys ZVERROU_IMG=$T/verrou.img.gz ZVERROU_PORT=$PORT \
		"$BB" sh "$Z" > "$T/log" 2>&1 &
	P=$!
	i=0
	until grep -q "^envoi sur le port" "$T/log" || ! kill -0 $P 2>/dev/null || [ $i -ge 120 ]; do
		sleep 1; i=$((i + 1))
	done
	sleep 1
	nc -d -w 30 127.0.0.1 $PORT > "$T/recu.img" 2>/dev/null
	wait $P; C=$?
	sed 's/^/    | /' "$T/log"
	# point 9 : le dmesg de busybox sous qemu-user échoue (« klogctl: Invalid
	# argument » : syslog n'est pas émulé). Non testable ici ; prouvé sur le
	# téléphone (verrouram, 2026-11-22). Les autres KO restent des échecs.
	K=$(grep -c "^  KO" "$T/log")
	if grep -q "^VERROU OK" "$T/log" && [ $C = 0 ]; then
		ok "e VERROU OK, code 0"
	elif [ "$K" = 1 ] && grep -q "^  KO    9 " "$T/log" && grep -q "klogctl" "$T/log"; then
		ok "e VERROU OK sauf le point 9 : non testable sous qemu (klogctl)"
	else
		ko "e code $C, $K KO"
	fi
	H=$(sed -n 's/^SHA256 a comparer dans WSL : //p' "$T/log")
	[ -n "$H" ] && [ "$(sha256sum "$T/recu.img" | cut -d' ' -f1)" = "$H" ] && ok "f meme SHA-256 ($(echo "$H" | cut -c1-16)...)" || ko "f SHA-256 differente ou vide"
	E=$(e2fsck -fn "$T/recu.img" 2>&1); C=$?
	[ $C = 0 ] && ok "g e2fsck -fn propre : $(echo "$E" | tail -n 1)" || ko "g e2fsck code $C : $E"
	[ ! -e /run/zverrou ] && ! losetup -a | grep -q zverrou && ok "h nettoye" || ko "h /run/zverrou ou loop restant"
fi
echo
if [ $FAIL = 0 ]; then echo "TOUT OK"; else echo "ECHECS"; exit 1; fi

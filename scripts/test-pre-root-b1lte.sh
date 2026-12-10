#!/bin/bash
# Test à vide de kernel/beyond1lte/pre-root.sh (comptage des ZR_ARCH sans
# blkid), dans WSL, sans root, avec le VRAI busybox de l'initramfs
# (~/src/b1-build/busybox-arm64) sous qemu-aarch64 : ash, dd, od, rm sont
# les applets de busybox, pas les outils GNU.
# Écrit pour ztOS beyond1lte, 2026-11-22 (défaut blkid trouvé avant la
# marche D de l'installation).
#
# Montage : un faux /sys/class/block et un faux /dev (ZUFS_SYS / ZUFS_DEV),
# dont les « périphériques » sont des fichiers image fabriqués ici
# (mkfs.ext4 -L, sans root). Copie de pre-root.sh où seuls /bin/zufs (un
# bouchon qui écrit /run/zufs.rw) et /run sont redirigés ; le diff de la
# copie est contrôlé. log, rescue et findfs sont des fonctions bouchons ;
# findfs renvoie ce que le cas lui dit (findfs reste le second contrôle).
#
#   bash scripts/test-pre-root-b1lte.sh
set -u
D=$(cd "$(dirname "$0")/.." && pwd)
SRC=$D/kernel/beyond1lte/pre-root.sh
BB=${BB:-$HOME/src/b1-build/busybox-arm64}
Q=$(command -v qemu-aarch64-static || command -v qemu-aarch64) || { echo "qemu-aarch64 absent"; exit 2; }
[ -f "$BB" ] || { echo "busybox absent : $BB"; exit 2; }
"$Q" "$BB" --list | grep -qx blkid && echo "NOTE : ce busybox a blkid"
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
KO=0
ok() { echo "OK  $*"; }
ko() { echo "KO  $*"; KO=$((KO + 1)); }

# --- copie de pre-root.sh : /bin/zufs et /run redirigés, rien d'autre -------
sed -e "s|/bin/zufs|$T/zufs-bouchon|g" -e "s|/run/|$T/run/|g" "$SRC" > "$T/pre-root.sh"
nd=$(diff "$SRC" "$T/pre-root.sh" | grep -c '^<')
nz=$(grep -cE '/bin/zufs|/run/' "$SRC")
[ "$nd" = "$nz" ] && ok "copie : $nd lignes changées, toutes pour /bin/zufs ou /run/" || ko "copie : $nd lignes changées pour $nz attendues"
grep -v '^[[:space:]]*#' "$SRC" | grep -q blkid && ko "pre-root.sh appelle encore blkid" || ok "pre-root.sh n'appelle plus blkid"
cat > "$T/zufs-bouchon" <<EOF
#!/bin/sh
[ "\$1" = root ] && echo "sda sda31" > $T/run/zufs.rw
exit 0
EOF
chmod 755 "$T/zufs-bouchon"

# --- fabrication des « périphériques » --------------------------------------
img_ext4() { mkfs.ext4 -q -F -L "$2" "$1" 2M >/dev/null 2>&1 || { echo "mkfs.ext4 a échoué"; exit 2; }; }
img_zero() { head -c "${2:-1048576}" /dev/zero > "$1"; }
# faux : l'étiquette ZR_ARCH à 1024+120 mais pas de magic 0xEF53
img_label_sans_magic() { img_zero "$1"; printf 'ZR_ARCH' | dd of="$1" bs=1 seek=1144 conv=notrunc status=none; }
# vfat (FAT16) maison : étiquette ZR_ARCH à 0x2b, pas de magic ext
img_vfat() { img_zero "$1"; printf 'ZR_ARCH    FAT16   ' | dd of="$1" bs=1 seek=43 conv=notrunc status=none; printf '\x55\xaa' | dd of="$1" bs=1 seek=510 conv=notrunc status=none; }
# ext4 dont l'étiquette est « ZR_ARCH » suivi d'octets non nuls
img_ext4_bruit() { img_ext4 "$1" ZR_ARCH; printf 'X' | dd of="$1" bs=1 seek=1159 conv=notrunc status=none; }

nouveau() {	# nouveau CAS : faux sys et dev vides, sda (disque) + sda31 vide
	C=$T/$1; mkdir -p "$C/sys/class/block" "$C/dev"; rm -rf "${T:?}/run"; mkdir -p "$T/run"
	dev sda zero; dev sda31 zero
}
dev() {	# dev NOM TYPE [étiquette]
	mkdir -p "$C/sys/class/block/$1"
	case "$2" in
	ext4) img_ext4 "$C/dev/$1" "$3" ;;
	zero) img_zero "$C/dev/$1" ;;
	petit) img_zero "$C/dev/$1" 1500 ;;
	sansmagic) img_label_sans_magic "$C/dev/$1" ;;
	vfat) img_vfat "$C/dev/$1" ;;
	bruit) img_ext4_bruit "$C/dev/$1" ;;
	esac
}
lance() {	# lance FINDFS_REPONSE : code 0 = racine acceptée, 3 = secours
	cat > "$T/harnais.sh" <<EOF
log() { echo "log: \$*" >> $T/log; }
rescue() { echo "SECOURS: \$*"; exit 3; }
findfs() { [ -n "$1" ] && echo "$1"; }
ZUFS_SYS=$C/sys
ZUFS_DEV=$C/dev
. $T/pre-root.sh
echo "ACCEPTE"
EOF
	: > "$T/log"
	OUT=$("$Q" "$BB" sh "$T/harnais.sh" 2>&1); RC=$?
	[ -e "$T/run/pre-root.sb" ] && OUT="$OUT [pre-root.sb laissé]"
}
attend() {	# attend CODE MOTIF libellé
	if [ "$RC" = "$1" ] && grep -q -- "$2" <<<"$OUT"; then ok "$3 : $(tail -n 1 <<<"$OUT")"
	else ko "$3 : code $RC, sortie : $OUT"; fi
}

echo "--- cas"
nouveau c0; dev sda31 ext4 AUTRE; dev sda25 ext4 system
lance ""; attend 3 "0 systemes de fichiers ZR_ARCH" "0 ZR_ARCH"

nouveau c1; dev sda31 ext4 ZR_ARCH; dev sda25 ext4 system; dev sdb petit
lance /dev/sda31; attend 0 ACCEPTE "1 ZR_ARCH sur userdata"
grep -q "ZR_ARCH (superbloc ext) : sda31" "$T/log" && ok "journal : sda31" || ko "journal : $(cat "$T/log")"

nouveau c1b; dev sda25 ext4 ZR_ARCH; dev sda31 ext4 AUTRE
lance /dev/sda25; attend 3 "ZR_ARCH est sur sda25, pas sur sda31" "1 ZR_ARCH hors de userdata"

nouveau c2; dev sda31 ext4 ZR_ARCH; dev sda25 ext4 ZR_ARCH
lance /dev/sda31; attend 3 "2 systemes de fichiers ZR_ARCH" "2 ZR_ARCH (deux partitions)"

nouveau c2d; dev sda31 ext4 ZR_ARCH; dev sdb ext4 ZR_ARCH
lance /dev/sda31; attend 3 "2 systemes de fichiers ZR_ARCH" "2 ZR_ARCH (un disque entier sdb compris)"

nouveau c3; dev sda31 ext4 ZR_ARCH; dev sda24 ext4 ZR_ARCH2; dev sda25 ext4 ZR_ARC; dev sda26 ext4 zr_arch
lance /dev/sda31; attend 0 ACCEPTE "étiquettes approchantes (ZR_ARCH2, ZR_ARC, zr_arch) non comptées"

nouveau c4; dev sda31 ext4 ZR_ARCH; dev sda20 sansmagic; dev sda21 vfat; dev sda22 bruit
lance /dev/sda31; attend 0 ACCEPTE "non-ext (sans magic, vfat) et étiquette suivie de bruit non comptés"
lance /dev/sda21; attend 3 "ZR_ARCH est /dev/sda21, pas /dev/sda31" "findfs trouve d'abord le vfat : second contrôle -> secours"

nouveau c5; dev sda31 ext4 ZR_ARCH; dev sda25 ext4 ZR_ARCH; chmod 000 "$C/dev/sda25"
lance /dev/sda31; attend 0 ACCEPTE "noeud illisible (sda25) : ignoré et journalisé"
grep -q "sda25 sans noeud lisible" "$T/log" && ok "journal : sda25 sans noeud lisible" || ko "journal : $(cat "$T/log")"
chmod 644 "$C/dev/sda25"

nouveau c6; dev sda31 ext4 ZR_ARCH; mkdir -p "$C/sys/class/block/sda9x-y"; mkdir -p "$C/sys/class/block/mmcblk0"
lance /dev/sda31; attend 0 ACCEPTE "noms hors sd* ou à caractères invalides ignorés"

nouveau c7; dev sda31 ext4 ZR_ARCH
echo "sda sda30" > /dev/null	# userdata annoncée par zufs = sda31 (bouchon)
lance ""; attend 3 "ZR_ARCH est , pas /dev/sda31\|ZR_ARCH est introuvable" "findfs ne trouve rien : secours"

IMG=$HOME/src/b1-image/ztos-beyond1lte-root.img
if [ -r "$IMG" ]; then
	nouveau c8; rm -f "$C/dev/sda31"; ln -s "$IMG" "$C/dev/sda31"; dev sda25 ext4 system
	lance /dev/sda31; attend 0 ACCEPTE "vraie image ztOS (lien, lecture seule) en userdata"
else
	echo "--  vraie image absente : cas c8 sauté"
fi

echo
[ "$KO" = 0 ] && echo "TOUT OK" || { echo "$KO KO"; exit 1; }

#!/bin/bash
# Test à vide de kernel/beyond1lte/pre-root-sysdata.sh (démarrage sur deux
# partitions : ZR_SYS sur system, ZR_DATA sur userdata), sans root et sans
# montage. Sur le modèle de scripts/test-pre-root-b1lte.sh.
# Écrit pour ztOS beyond1lte, 2026-12-11.
#
# Interpréteur : le busybox de l'initramfs sous qemu s'il est là (WSL :
# ~/src/b1-build/busybox-arm64), sinon le busybox de la machine (BB=...).
# Faux /sys/class/block et faux /dev (ZUFS_SYS / ZUFS_DEV) : des fichiers
# image fabriqués ici (mkfs.ext4 -L, mkfs.erofs -L). Copie du script où seuls
# /bin/zufs, /bin/zdecon, /run et /newroot sont redirigés. log, rescue, mount,
# umount sont des bouchons : mount note ses appels et échoue sur demande.
# 2026-12-12 : /bin/e2fsck aussi (bouchon : arguments, code rendu au choix).
#
#   bash scripts/test-pre-root-sysdata-b1lte.sh
set -u
D=$(cd "$(dirname "$0")/.." && pwd)
SRC=$D/kernel/beyond1lte/pre-root-sysdata.sh
BB=${BB:-$HOME/src/b1-build/busybox-arm64}
if [ -f "$BB" ]; then
	Q=$(command -v qemu-aarch64-static || command -v qemu-aarch64) || { echo "qemu-aarch64 absent"; exit 2; }
	RUN=("$Q" "$BB" sh)
else
	BB=$(command -v busybox) || { echo "aucun busybox"; exit 2; }
	RUN=("$BB" sh)
	echo "NOTE : busybox de la machine ($("$BB" | head -n 1 | cut -d' ' -f1-2)), pas celui de l'initramfs"
fi
command -v mkfs.erofs >/dev/null || { echo "mkfs.erofs absent (paquet erofs-utils)"; exit 2; }
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
KO=0
ok() { echo "OK  $*"; }
ko() { echo "KO  $*"; KO=$((KO + 1)); }

sed -e "s|/bin/zufs|$T/zufs-bouchon|g" -e "s|/bin/zdecon|$T/absent|g" -e "s|/bin/e2fsck|$T/e2fsck-bouchon|g" \
	-e "s|/run/|$T/run/|g" -e "s|/newroot|$T/newroot|g" "$SRC" > "$T/pre-root.sh"
grep -v '^[[:space:]]*#' "$SRC" | grep -qw 'blkid\|findfs' && ko "le script appelle blkid ou findfs" || ok "ni blkid ni findfs"
grep -v '^[[:space:]]*#' "$SRC" | grep -q '/dev/sd\|/dev/block/sd' && ko "un chemin sdXN en dur" || ok "aucun chemin sdXN en dur (règle 12)"
grep -v '^[[:space:]]*#' "$SRC" | grep -qw 'mkfs\|mke2fs' && ko "le script crée un système de fichiers" || ok "ne crée aucun système de fichiers"
cat > "$T/zufs-bouchon" <<EOF2
#!/bin/sh
[ "\$1" = root ] && echo "sda sda31" > $T/run/zufs.rw
echo "\$1" >> $T/zufs.appels
exit 0
EOF2
chmod 755 "$T/zufs-bouchon"
# e2fsck (2026-12-12) : le bouchon note ses arguments, son E2FSCK_CONFIG et le
# nombre de montages déjà tentés ; il rend le code de $T/e2fsck.code (0 s'il
# est absent). E2FSCK_ABSENT=1 (dans lance) : pas de /bin/e2fsck.
grep -v '^[[:space:]]*#' "$SRC" | grep -E '/bin/e2fsck -' | grep -qE ' -[a-zA-Z]*[yfncD]' &&
	ko "e2fsck appelé avec -y, -f, -n, -c ou -D" || ok "e2fsck sans -y, -f, -n, -c ni -D"
[ "$(grep -v '^[[:space:]]*#' "$SRC" | grep -cF 'E2FSCK_CONFIG=/etc/zboot/e2fsck.conf /bin/e2fsck -p "$pr_ddir/$pr_part" ')" = 1 ] &&
	[ "$(grep -v '^[[:space:]]*#' "$SRC" | grep -c '/bin/e2fsck -')" = 1 ] &&
	ok "un seul appel : e2fsck -p sur la partition userdata, avec e2fsck.conf" || ko "appel d'e2fsck non conforme"
grep -qx '	broken_system_clock = 1' "$D/kernel/beyond1lte/e2fsck-initramfs.conf" &&
	grep -qx '\[options\]' "$D/kernel/beyond1lte/e2fsck-initramfs.conf" &&
	ok "e2fsck.conf : horloge déclarée non fiable" || ko "e2fsck.conf sans broken_system_clock"
cat > "$T/e2fsck-bouchon.vrai" <<EOF2
#!/bin/sh
echo "\$* config=\$E2FSCK_CONFIG montages_avant=\$(grep -c . $T/montages)" >> $T/e2fsck.appels
c=\$(cat $T/e2fsck.code 2>/dev/null || echo 0)
echo "ZR_DATA: bouchon, code \$c"
exit "\$c"
EOF2
chmod 755 "$T/e2fsck-bouchon.vrai"

mkdir -p "$T/vide" "$T/arbre/sbin" "$T/arbre/etc" "$T/arbre/var/lib" "$T/arbre/home/metro" "$T/arbre/root"
: > "$T/arbre/sbin/init"; chmod 755 "$T/arbre/sbin/init"
echo defaut > "$T/arbre/var/lib/temoin"; echo perso > "$T/arbre/home/metro/.profil"; chmod 600 "$T/arbre/home/metro/.profil"
mkdir -p "$T/sansvar/sbin" "$T/sansvar/etc" "$T/sansvar/home" "$T/sansvar/root"; : > "$T/sansvar/sbin/init"; chmod 755 "$T/sansvar/sbin/init"
img_ext4() { mkfs.ext4 -q -F -L "$2" "$1" 2M >/dev/null 2>&1 || { echo "mkfs.ext4 a échoué"; exit 2; }; }
img_erofs() { rm -f "$1"; mkfs.erofs -L "$2" "$1" "$T/vide" >/dev/null 2>&1 || { echo "mkfs.erofs a échoué"; exit 2; }; }
img_zero() { head -c 1048576 /dev/zero > "$1"; }

nouveau() {	# faux sys et dev : sda (disque), sda25 = system, sda31 = userdata
	C=$T/$1; mkdir -p "$C/sys/class/block" "$C/dev"; rm -rf "${T:?}/run" "${T:?}/newroot"; mkdir -p "$T/run" "$T/newroot"
	: > "$T/zufs.appels"
	dev sda zero; dev sda25 zero system 11673600; dev sda31 zero userdata 232669184
}
dev() {	# dev NOM TYPE [PARTNAME [secteurs]] ; TYPE : zero, ext4:ETIQ, erofs:ETIQ
	mkdir -p "$C/sys/class/block/$1"
	case "$2" in
	zero) img_zero "$C/dev/$1" ;;
	ext4:*) img_ext4 "$C/dev/$1" "${2#ext4:}" ;;
	erofs:*) img_erofs "$C/dev/$1" "${2#erofs:}" ;;
	esac
	if [ -n "${3:-}" ]; then printf 'DEVNAME=%s\nPARTNAME=%s\n' "$1" "$3" > "$C/sys/class/block/$1/uevent"; fi
	if [ -n "${4:-}" ]; then echo "$4" > "$C/sys/class/block/$1/size"; fi
}
# lance [ECHEC] : ECHEC = motif d'un appel à mount qui doit échouer ; SANSINIT=1
# = le système monté n'a pas de /sbin/init
lance() {
	local arbre=$T/arbre
	[ -z "${SANSINIT:-}" ] || arbre=$T/vide
	[ -z "${SANSVAR:-}" ] || arbre=$T/sansvar
	[ -n "${GARDE:-}" ] || rm -rf "${T:?}/run/ztos"
	rm -rf "${T:?}/newroot"; mkdir -p "$T/newroot"
	# e2fsck : présent (sauf E2FSCK_ABSENT=1), code E2FSCK_CODE (0 par défaut)
	rm -f "$T/e2fsck-bouchon"; : > "$T/e2fsck.appels"; echo "${E2FSCK_CODE:-0}" > "$T/e2fsck.code"
	[ -n "${E2FSCK_ABSENT:-}" ] || cp "$T/e2fsck-bouchon.vrai" "$T/e2fsck-bouchon"
	cat > "$T/harnais.sh" <<EOF2
log() { echo "log: \$*" >> $T/log; }
rescue() { echo "SECOURS: \$*"; exit 3; }
mount() {
	echo "mount \$*" >> $T/montages
	case "\$*" in *"${1:-AUCUN_ECHEC}"*) return 1 ;; esac
	# le système « monté » : un arbre avec ou sans /sbin/init
	case "\$*" in *"-o ro"*) eval "d=\\\${\$#}"; rmdir "\$d" 2>/dev/null; ln -s "$arbre" "\$d" ;; esac
	return 0
}
umount() { echo "umount \$*" >> $T/montages; return 0; }
ZUFS_SYS=$C/sys
ZUFS_DEV=$C/dev
. $T/pre-root.sh
[ "\$ZBOOT_ROOT" = sysdata ] || { echo "ZBOOT_ROOT absent"; exit 4; }
echo "CONTROLES_OK"
zroot_assemble
echo "ACCEPTE"
EOF2
	: > "$T/log"; : > "$T/montages"
	OUT=$("${RUN[@]}" "$T/harnais.sh" 2>&1); RC=$?
	[ -e "$T/run/pre-root.sb" ] && OUT="$OUT [pre-root.sb laissé]"
}
attend() {	# attend CODE MOTIF libellé
	if [ "$RC" = "$1" ] && grep -q -- "$2" <<<"$OUT"; then ok "$3 : $(tail -n 1 <<<"$OUT")"
	else ko "$3 : code $RC, sortie : $OUT"; fi
}
sans_montage() { [ -s "$T/montages" ] && ko "$1 : un montage a été tenté : $(cat "$T/montages")" || ok "$1 : aucun montage"; }
remis_ro() { grep -qx ro "$T/zufs.appels" && ok "$1 : zufs ro appelé" || ko "$1 : zufs ro non appelé"; }

echo "--- cas acceptés"
nouveau a1; dev sda25 erofs:ZR_SYS system 11673600; dev sda31 ext4:ZR_DATA userdata 232669184
lance; attend 0 ACCEPTE "ZR_SYS en EROFS sur system, ZR_DATA sur userdata"
M=$T/montages; N=$T/newroot; RW=$T/run/ztos/donnees
grep -q "^mount -t erofs -o ro $C/dev/sda25 $N\$" "$M" && ok "le système est la racine, en EROFS, lecture seule" || ko "montages : $(cat "$M")"
grep -q "^mount -t ext4 -o rw,noatime $C/dev/sda31 $RW\$" "$M" && ok "données montées en écriture" || ko "montages : $(cat "$M")"
grep -q "^mount -t overlay -o lowerdir=$N/etc,upperdir=$RW/etc/modifie,workdir=$RW/etc/travail ztos-etc $N/etc\$" "$M" && ok "/etc : valeurs du système, modifications dans les données" || ko "montages : $(cat "$M")"
for d in var home root; do
	grep -q "^mount -o bind $RW/$d $N/$d\$" "$M" && ok "/$d sur les données" || ko "/$d : $(cat "$M")"
done
[ "$(grep -c '^mount' "$M")" = 6 ] && ok "six montages, pas un de plus" || ko "montages : $(cat "$M")"
grep -q "overlay.*lowerdir=$N[ ,]" "$M" && ko "une couche d'écriture couvre toute la racine (forme A)" || ok "aucune couche d'écriture sur la racine entière"
[ "$(cat "$RW/var/lib/temoin" 2>/dev/null)" = defaut ] && ok "données neuves : /var copié depuis le système" || ko "/var non copié"
[ "$(stat -c %a "$RW/home/metro/.profil" 2>/dev/null)" = 600 ] && ok "données neuves : /home copié, droits gardés" || ko "/home non copié ou droits perdus"
[ -e "$RW/.ztos-initialise" ] && ok "témoin d'initialisation écrit" || ko "témoin absent"
grep -qx ro "$T/zufs.appels" && ko "zufs ro appelé sur un cas accepté" || ok "zufs ro non appelé"
[ "$(cat "$T/e2fsck.appels")" = "-p $C/dev/sda31 config=/etc/zboot/e2fsck.conf montages_avant=0" ] &&
	ok "e2fsck -p une fois, sur userdata seule, avant tout montage, avec e2fsck.conf" || ko "e2fsck : $(cat "$T/e2fsck.appels")"
grep -q "^log: pre-root: e2fsck -p sda31 : code 0, de [0-9.]* a [0-9.]* s ; ZR_DATA: bouchon, code 0\$" "$T/log" &&
	ok "journal : code, durée et dernière ligne d'e2fsck" || ko "journal : $(grep e2fsck "$T/log")"
# second démarrage : rien n'est recopié, ce que la personne a changé reste
echo change > "$RW/var/lib/temoin"; rm "$RW/home/metro/.profil"
GARDE=1 lance; attend 0 ACCEPTE "second démarrage sur les mêmes données"
[ "$(cat "$RW/var/lib/temoin")" = change ] && [ ! -e "$RW/home/metro/.profil" ] && ok "données déjà initialisées : rien n'est recopié" || ko "les données ont été recopiées"
# copie interrompue (pas de témoin) : refaite en entier
rm "$RW/.ztos-initialise"; rm -rf "$RW/home"
GARDE=1 lance; attend 0 ACCEPTE "copie initiale interrompue"
[ "$(cat "$RW/var/lib/temoin")" = defaut ] && [ -e "$RW/home/metro/.profil" ] && ok "sans témoin : la copie initiale est refaite en entier" || ko "copie non refaite"

nouveau a2; dev sda25 ext4:ZR_SYS system 11673600; dev sda31 ext4:ZR_DATA userdata 232669184
lance; attend 0 ACCEPTE "ZR_SYS en ext4"
grep -q "^mount -t ext4 -o ro,noload $C/dev/sda25 $T/newroot\$" "$T/montages" && ok "système ext4 monté en lecture seule, sans rejeu de journal" || ko "montages : $(cat "$T/montages")"

nouveau a3; dev sda25 erofs:ZR_SYS system 11673600; dev sda31 ext4:ZR_DATA userdata 232669184
dev sda20 ext4:ZR_SYS2; dev sda21 ext4:ZR_DAT; dev sda22 erofs:zr_sys; mkdir -p "$C/sys/class/block/sda9x-y" "$C/sys/class/block/mmcblk0"
lance; attend 0 ACCEPTE "étiquettes approchantes et noms hors sd* non comptés"

echo "--- refus avant tout montage"
refus() { attend 3 "$1" "$2"; sans_montage "$2"; remis_ro "$2"; grep -q CONTROLES_OK <<<"$OUT" && ko "$2 : contrôles passés" || :; }
nouveau r1; dev sda25 zero system 11673600; dev sda31 ext4:ZR_DATA userdata 232669184
lance; refus "0 systemes de fichiers ZR_SYS" "pas de ZR_SYS"
nouveau r2; dev sda25 erofs:ZR_SYS system 11673600
lance; refus "0 systemes de fichiers ZR_DATA" "pas de ZR_DATA (jamais créé ici)"
nouveau r3; dev sda25 erofs:ZR_SYS system 11673600; dev sda31 ext4:ZR_DATA userdata 232669184; dev sda24 erofs:ZR_SYS
lance; refus "2 systemes de fichiers ZR_SYS" "deux ZR_SYS"
nouveau r4; dev sda31 ext4:ZR_DATA userdata 232669184; dev sda24 erofs:ZR_SYS
lance; refus "ZR_SYS est sur sda24, pas sur sda25" "ZR_SYS hors de system"
nouveau r5; dev sda25 erofs:ZR_SYS system 11673600; dev sda30 ext4:ZR_DATA
lance; refus "ZR_DATA est sur sda30, pas sur sda31" "ZR_DATA hors de userdata"
nouveau r6; dev sda25 erofs:ZR_SYS system 11673600; dev sda31 ext4:ZR_DATA userdata 232669184; dev sdb ext4:ZR_DATA
lance; refus "2 systemes de fichiers ZR_DATA" "deux ZR_DATA (un disque entier compris)"
nouveau r7; dev sda25 erofs:ZR_SYS system 11673600; dev sda31 ext4:ZR_DATA userdata 232669184; dev sda24 ext4:ZR_ARCH
lance; refus "un ancien ZR_ARCH est present : sda24" "ancien ZR_ARCH présent"
nouveau r8; dev sda25 erofs:ZR_SYS system 11673599; dev sda31 ext4:ZR_DATA userdata 232669184
lance; refus "fait 11673599 secteurs, attendu 11673600" "system de la mauvaise taille"
nouveau r9; rm -rf "$C/sys/class/block/sda25"; dev sda31 ext4:ZR_DATA userdata 232669184
lance; refus "0 partitions PARTNAME=system" "aucune partition system"
nouveau r10; dev sda25 erofs:ZR_SYS system 11673600; dev sda26 zero system 11673600; dev sda31 ext4:ZR_DATA userdata 232669184
lance; refus "2 partitions PARTNAME=system" "deux partitions system"
nouveau r11; dev sda25 erofs:ZR_SYS system 11673600; dev sda31 erofs:ZR_DATA userdata 232669184
lance; refus "ZR_DATA est en erofs, attendu ext4" "ZR_DATA qui n'est pas ext4"
[ -s "$T/e2fsck.appels" ] && ko "e2fsck lancé sur des données refusées" || ok "données refusées : e2fsck n'est pas lancé"

echo "--- contrôle des données par e2fsck -p (2026-12-12)"
nouveau f1; dev sda25 erofs:ZR_SYS system 11673600; dev sda31 ext4:ZR_DATA userdata 232669184
E2FSCK_CODE=1 lance; attend 0 ACCEPTE "e2fsck code 1 (corrigé sans risque) : démarrage"
grep -q "e2fsck -p sda31 : code 1," "$T/log" && ok "code 1 noté dans le journal" || ko "journal : $(grep e2fsck "$T/log")"
for c in 2 4 8 12 16 32 128; do
	E2FSCK_CODE=$c lance; refus "e2fsck -p sda31 : code $c (voir" "e2fsck code $c"
	[ -e "$T/run/ztos/donnees/.ztos-initialise" ] && ko "e2fsck code $c : copie initiale faite" || :
done
E2FSCK_ABSENT=1 lance; refus "pas de .*e2fsck-bouchon dans l'initramfs" "e2fsck absent de l'initramfs"

echo "--- échecs pendant l'assemblage : tout est défait"
defait() { attend 3 "$1" "$2"; remis_ro "$2"; [ "$(grep -c '^umount' "$T/montages")" = 6 ] && ok "$2 : six démontages" || ko "$2 : $(cat "$T/montages")"; }
nouveau e1; dev sda25 erofs:ZR_SYS system 11673600; dev sda31 ext4:ZR_DATA userdata 232669184
lance "-t erofs"; defait "montage du systeme (sda25, erofs) refuse" "montage du système refusé"
lance "-t ext4 -o rw"; defait "montage des donnees (sda31) refuse" "montage des données refusé"
lance "-t overlay"; defait "reglages (/etc) refuses" "réglages refusés"
lance "bind $T/run/ztos/donnees/home"; defait "montage de /home refuse" "montage de /home refusé"
SANSINIT=1 lance; defait "pas de /sbin/init dans ZR_SYS" "système sans /sbin/init"
grep -q "^mount -t ext4 -o rw" "$T/montages" && ko "données montées malgré un système sans init" || ok "système sans init : les données ne sont pas montées"
SANSVAR=1 lance; defait "pas de /var dans ZR_SYS" "système sans /var"
grep -q "^mount -t ext4 -o rw" "$T/montages" && ko "données montées malgré un système incomplet" || ok "système incomplet : les données ne sont pas montées"

echo
[ "$KO" = 0 ] && echo "PRE_ROOT_SYSDATA_OK" || { echo "$KO KO"; exit 1; }

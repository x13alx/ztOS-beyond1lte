#!/bin/bash
# essai-sysdata-memoire-b1lte : zroot_assemble de kernel/beyond1lte/pre-root-sysdata.sh
# déroulé POUR DE VRAI, dans WSL, sans téléphone (docs/etudes/
# etude-partitions-distinctes.md, sections 15 et 16 ; forme B). Écrit pour
# ztOS beyond1lte, 2026-12-12.
#
#   sudo bash scripts/essai-sysdata-memoire-b1lte.sh [SYSTEME.img DONNEES.img]
#
# Sans argument : un petit système est fabriqué ici par
# scripts/mkimage-systeme-b1lte.sh (EROFS ZR_SYS) avec ses données d'essai
# (ext4 ZR_DATA vide). Avec arguments : l'image du système (lecture seule,
# jamais modifiée) et une image de données vide, dont une COPIE est utilisée.
#
# Comment : les deux images sont attachées en boucle (le système en lecture
# seule), puis, dans un espace de montage privé (unshare -m), un chroot en
# mémoire (tmpfs) reçoit le busybox arm64 de l'initramfs (qemu par binfmt) et
# des nœuds pour les deux boucles. Le bloc de pre-root-sysdata.sh qui va de
# « ZBOOT_ROOT=sysdata » à la fin de zroot_assemble y est lu tel quel (seuls
# log, rescue et /bin/zufs sont des bouchons) ; les montages sont réels
# (erofs, ext4, overlay, bind), faits par le noyau de WSL. Rien ne sort de
# l'espace privé ; les boucles sont détachées à la fin.
#
# Déroulé :
#   1. premier démarrage sur des données neuves : copie de /var, /home, /root,
#      témoin .ztos-initialise ; /usr refuse l'écriture, /etc, /var, /home et
#      /root l'acceptent ; un réglage modifié va dans etc/modifie ;
#   2. tout démonté (zroot_undo), second démarrage : aucune copie, ce qui a
#      été écrit est toujours là, /usr toujours en lecture seule ;
#   3. copie interrompue (témoin absent) : refaite, l'ancienne /var effacée ;
#      les réglages gardés ;
#   4. échec (données absentes) : secours, rien ne reste monté, zufs ro.
set -euo pipefail
D=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
P=$D/kernel/beyond1lte/pre-root-sysdata.sh
die() { echo "essai-sysdata: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || die "à lancer en root (losetup, unshare -m, mount)"
U=$(stat -c %U "$D")
BB=${BB:-$(getent passwd "$U" | cut -d: -f6)/src/b1-build/busybox-arm64}
file "$BB" | grep -q 'ARM aarch64.*statically linked' || die "busybox arm64 statique absent : $BB"
[ -f /proc/sys/fs/binfmt_misc/qemu-aarch64 ] || die "qemu-aarch64 non enregistré (binfmt)"
grep -q 'flags: .*F' /proc/sys/fs/binfmt_misc/qemu-aarch64 || die "binfmt de qemu-aarch64 sans F (chroot impossible)"
modprobe erofs 2>/dev/null || true
grep -qw erofs /proc/filesystems || die "le noyau de WSL ne monte pas l'EROFS"

W=$(mktemp -d /tmp/essai-sysdata.XXXXXX)
LS= LD=
fin() {
	[ -z "$LS" ] || losetup -d "$LS" 2>/dev/null || true
	[ -z "$LD" ] || losetup -d "$LD" 2>/dev/null || true
	rm -rf "${W:?}"
}
trap fin EXIT

if [ $# = 0 ]; then
	R=$W/racine
	mkdir -p "$R"/{sbin,etc,var/lib/essai,home/metro,root,usr/bin,usr/lib}
	cp "$BB" "$R/usr/bin/busybox"; ln -s ../usr/bin/busybox "$R/sbin/init"
	printf 'NAME=ztOS\nID=ztos\n' > "$R/etc/os-release"
	echo "valeur du système" > "$R/etc/reglage"
	: > "$R/etc/zboot-firstboot"; : > "$R/etc/machine-id"
	echo "# deux partitions" > "$R/etc/fstab"
	echo "état du système" > "$R/var/lib/essai/etat"
	echo "fichier de metro" > "$R/home/metro/f"
	echo "profil de root" > "$R/root/.profile"
	bash "$D/scripts/mkimage-systeme-b1lte.sh" "$R" "$W/systeme.img" --donnees-essai "$W/donnees-vierges.img" | tail -n 2
	SYS=$W/systeme.img DATA=$W/donnees-vierges.img
elif [ $# = 2 ]; then
	SYS=$(realpath -e "$1") DATA=$(realpath -e "$2")
else
	die "usage : essai-sysdata-memoire-b1lte.sh [SYSTEME.img DONNEES.img]"
fi
[ "$(od -v -An -tx1 -j 1088 -N 16 "$SYS" | tr -d ' ')" = 5a525f53595300000000000000000000 ] || die "$SYS n'est pas un EROFS ZR_SYS"
[ "$(od -v -An -tx1 -j 1144 -N 16 "$DATA" | tr -d ' ')" = 5a525f44415441000000000000000000 ] || die "$DATA n'est pas un ext4 ZR_DATA"
sys_avant=$(sha256sum < "$SYS")
cp "$DATA" "$W/donnees.img"
LS=$(losetup -f --show -r "$SYS")
LD=$(losetup -f --show "$W/donnees.img")
[ "$(blockdev --getro "$LS")" = 1 ] || die "$LS n'est pas en lecture seule"
echo "système : $SYS sur $LS (lecture seule) ; données : copie de $DATA sur $LD"

# le bloc de pre-root-sysdata.sh, tel quel
sed -n '/^ZBOOT_ROOT=sysdata$/,/^# L.écran passe de simpledrm à bx-decon/p' "$P" | sed '$d' > "$W/bloc.sh"
grep -q '^zroot_assemble() {' "$W/bloc.sh" && grep -q '^zroot_undo() {' "$W/bloc.sh" || die "extraction du bloc ratée"

S=$W/chroot
mkdir -p "$S"
export W S LS LD BB
unshare -m --propagation private bash -euo pipefail <<'ESPACE'
mount -t tmpfs essai "$S"
mkdir -p "$S"/{bin,dev,proc,run,newroot,tmp,etc/zboot}
cp "$BB" "$S/bin/busybox"
chroot "$S" /bin/busybox --install -s /bin
for l in "$LS" "$LD"; do
	n=${l#/dev/loop}; mknod "$S/dev/loop$n" b 7 "$n"
done
mount -t proc proc "$S/proc"
printf '#!/bin/sh\necho "zufs $*" >> /run/zufs.appels\n' > "$S/bin/zufs"; chmod 755 "$S/bin/zufs"
cp "$W/bloc.sh" "$S/etc/zboot/bloc.sh"
{
	echo 'log() { echo "$*" >> /run/essai.log; }'
	echo 'rescue() { echo "SECOURS : $*"; exit 1; }'
	echo "pr_ddir=/dev pr_syspart=${LS#/dev/} pr_part=${LD#/dev/} pr_tsys=erofs"
	echo '. /etc/zboot/bloc.sh'
} > "$S/etc/zboot/tete.sh"
printf '. /etc/zboot/tete.sh\nzroot_assemble\necho ASSEMBLE_OK\n' > "$S/etc/zboot/monte.sh"
printf '. /etc/zboot/tete.sh\nzroot_undo\necho DEMONTE_OK\n' > "$S/etc/zboot/demonte.sh"
c() { chroot "$S" /bin/sh -c "$1"; }
nok=0 nko=0
ok() { echo "OK  $*"; nok=$((nok + 1)); }
ko() { echo "KO  $*"; nko=$((nko + 1)); }
verifie() { if c "$2" >/dev/null 2>&1; then ok "$1"; else ko "$1"; fi; }
refuse() { if c "$2" >/dev/null 2>&1; then ko "$1"; else ok "$1"; fi; }
monte() { : > "$S/run/essai.log"; c '/bin/sh /etc/zboot/monte.sh' | tail -n 1; }
demonte() { c '/bin/sh /etc/zboot/demonte.sh' | tail -n 1; }
montages() { c 'grep -E " /newroot| /run/ztos" /proc/mounts' || true; }
ecrit() {	# ecrit CHEMIN : l'écriture réussit et se relit
	verifie "écriture acceptée : $1" "echo essai > $1 && grep -qx essai $1"
}

echo "== 1. premier démarrage, données neuves"
[ "$(monte)" = ASSEMBLE_OK ] && ok "zroot_assemble réussit" || { ko "zroot_assemble"; cat "$S/run/essai.log"; }
grep -q "donnees neuves" "$S/run/essai.log" && ok "copie initiale annoncée" || ko "copie initiale non annoncée"
m=$(montages); echo "$m" | sed 's/^/    /'
echo "$m" | grep -qE "^/dev/loop[0-9]+ /newroot erofs ro[, ]" && ok "racine = le système, erofs ro" || ko "racine"
echo "$m" | grep -qE "^ztos-etc /newroot/etc overlay rw" && ok "/etc = overlay en écriture" || ko "/etc"
for d in var home root; do
	echo "$m" | grep -qE "^/dev/loop[0-9]+ /newroot/$d ext4 rw" && ok "/$d = les données, ext4 rw" || ko "/$d"
done
echo "$m" | grep -qE "^/dev/loop[0-9]+ /run/ztos/donnees ext4 rw" && ok "données visibles sous /run/ztos/donnees" || ko "/run/ztos/donnees"
[ "$(echo "$m" | grep -c ' overlay ')" = 1 ] && ok "une seule couche overlay (aucune sur la racine entière)" || ko "overlay en trop"
# la copie initiale, avant toute écriture : mêmes fichiers, liens et dossiers
# que dans le système (relu par un second montage en lecture seule)
c "mkdir -p /tmp/s && mount -t erofs -o ro /dev/${LS#/dev/} /tmp/s"
for d in var home root; do
	a=$(c "cd /tmp/s/$d && find . | sort | md5sum") b=$(c "cd /run/ztos/donnees/$d && find . | sort | md5sum")
	n=$(c "cd /tmp/s/$d && find . | wc -l")
	[ "$a" = "$b" ] && ok "copie initiale de /$d : les $n entrées du système, à l'identique" || ko "copie initiale de /$d différente"
done
c "umount /tmp/s"
refuse "écriture refusée : /usr" "echo x > /newroot/usr/essai"
refuse "écriture refusée : /usr/bin" "echo x > /newroot/usr/bin/essai"
refuse "création refusée : /opt (racine)" "mkdir /newroot/opt"
refuse "écriture refusée : /sbin" "echo x > /newroot/sbin/essai"
ecrit /newroot/etc/essai-etc
ecrit /newroot/var/essai-var
ecrit /newroot/home/metro/essai-home
ecrit /newroot/root/essai-root
verifie "réglage modifié : /etc/reglage réécrit" "echo valeur modifiee > /newroot/etc/reglage"
verifie "témoin .ztos-initialise écrit" "[ -e /run/ztos/donnees/.ztos-initialise ]"
verifie "le réglage modifié est dans etc/modifie des données" "grep -qx 'valeur modifiee' /run/ztos/donnees/etc/modifie/reglage"
verifie "le fichier ajouté dans /etc est dans etc/modifie des données" "[ -f /run/ztos/donnees/etc/modifie/essai-etc ]"
verifie "/var écrit dans les données" "grep -qx essai /run/ztos/donnees/var/essai-var"
verifie "machine-id vide hérité du système" "[ -f /newroot/etc/machine-id ] && [ ! -s /newroot/etc/machine-id ]"
verifie "machine-id créable au premier démarrage (dans les données)" \
	"echo 0123456789abcdef0123456789abcdef > /newroot/etc/machine-id && [ -s /run/ztos/donnees/etc/modifie/machine-id ]"
verifie "clé d'hôte SSH créable au premier démarrage (dans les données)" \
	"mkdir -p /newroot/etc/ssh && echo cle > /newroot/etc/ssh/ssh_host_ed25519_key && [ -f /run/ztos/donnees/etc/modifie/ssh/ssh_host_ed25519_key ]"
verifie "marqueur de premier démarrage effaçable (masqué dans les données)" "rm /newroot/etc/zboot-firstboot && [ ! -e /newroot/etc/zboot-firstboot ]"
[ "$(demonte)" = DEMONTE_OK ] && [ -z "$(montages)" ] && ok "zroot_undo : plus rien de monté" || { ko "zroot_undo"; montages; }

echo "== 2. second démarrage"
[ "$(monte)" = ASSEMBLE_OK ] && ok "zroot_assemble réussit" || { ko "zroot_assemble"; cat "$S/run/essai.log"; }
grep -q "donnees neuves" "$S/run/essai.log" && ko "copie refaite" || ok "aucune copie (données déjà initialisées)"
verifie "/etc/essai-etc gardé" "grep -qx essai /newroot/etc/essai-etc"
verifie "/etc/reglage modifié gardé" "grep -qx 'valeur modifiee' /newroot/etc/reglage"
verifie "machine-id gardé" "grep -qx 0123456789abcdef0123456789abcdef /newroot/etc/machine-id"
verifie "marqueur de premier démarrage toujours effacé" "[ ! -e /newroot/etc/zboot-firstboot ]"
verifie "/var, /home, /root gardés" "grep -qx essai /newroot/var/essai-var && grep -qx essai /newroot/home/metro/essai-home && grep -qx essai /newroot/root/essai-root"
verifie "réglage jamais touché : suit le système" "grep -q ID=ztos /newroot/etc/os-release"
refuse "écriture refusée : /usr" "echo x > /newroot/usr/essai"
[ "$(demonte)" = DEMONTE_OK ] && [ -z "$(montages)" ] && ok "zroot_undo : plus rien de monté" || ko "zroot_undo"

echo "== 3. copie interrompue (témoin absent)"
c "mkdir -p /tmp/d && mount -t ext4 /dev/${LD#/dev/} /tmp/d && rm /tmp/d/.ztos-initialise && echo bidon > /tmp/d/var/bidon && umount /tmp/d"
[ "$(monte)" = ASSEMBLE_OK ] && ok "zroot_assemble réussit" || ko "zroot_assemble"
grep -q "donnees neuves" "$S/run/essai.log" && ok "copie refaite" || ko "copie non refaite"
verifie "l'ancienne /var effacée, refaite depuis le système" "[ ! -e /newroot/var/bidon ] && [ ! -e /newroot/var/essai-var ]"
verifie "les réglages gardés" "grep -qx essai /newroot/etc/essai-etc"
verifie "témoin réécrit" "[ -e /run/ztos/donnees/.ztos-initialise ]"
[ "$(demonte)" = DEMONTE_OK ] && [ -z "$(montages)" ] && ok "zroot_undo : plus rien de monté" || ko "zroot_undo"

echo "== 4. échec : données absentes"
sed -i "s|pr_part=${LD#/dev/}|pr_part=loop999|" "$S/etc/zboot/tete.sh"
: > "$S/run/zufs.appels"
r=$(c '/bin/sh /etc/zboot/monte.sh' 2>&1 | tail -n 1 || true)
case "$r" in "SECOURS : racine : montage des donnees"*) ok "secours : $r" ;; *) ko "pas de secours : $r" ;; esac
[ -z "$(montages)" ] && ok "rien ne reste monté" || { ko "montages restants"; montages; }
grep -qx "zufs ro" "$S/run/zufs.appels" && ok "zufs ro appelé" || ko "zufs ro non appelé"

umount "$S/proc"
echo "== $nok OK, $nko KO (essai-sysdata-memoire)"
[ "$nko" = 0 ]
ESPACE
r=$?
[ "$(sha256sum < "$SYS")" = "$sys_avant" ] && echo "OK  image du système inchangée" || { echo "KO  image du système modifiée"; r=1; }
[ $r = 0 ] && echo "ESSAI_SYSDATA_OK" || echo "ESSAI_SYSDATA_ECHEC"
exit $r

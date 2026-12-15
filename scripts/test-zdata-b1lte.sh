#!/bin/sh
# Test à vide de kernel/beyond1lte/zdata-b1lte.sh (2026-12-12), sans téléphone :
# faux /sys et faux /dev (fichiers), faux blockdev (celui de test-zufs-b1lte.sh),
# le VRAI zufs-b1lte.sh, le VRAI mke2fs du PC, et un faux blkdiscard qui suit
# les règles du noyau (refus en lecture seule, plage dans la partition) et
# creuse un trou dans le fichier. userdata est un fichier CREUX de la vraie
# taille (119 126 622 208 octets).
#
#   a etat : userdata d'un autre système -> absente (code 3), rien changé
#   b creer-userdata : effacement (14 morceaux de 8 Gio, de la fin vers le
#     début), mke2fs, étiquette relue, verrou remis ; c etat -> valide
#   d creer-userdata sur des données valides : refus (code 4), rien écrit
#   e effacer-userdata sur des données valides : recréées (UUID changé)
#   f blkdiscard en échec : arrêt, pas de mke2fs, verrou remis
#   g effacement refusé en silence (le noyau dit succès) : la relecture l'attrape
#   h une partition de l'UFS montée : refus, rien écrit
#   i mauvaise taille de userdata ; j deux userdata ; k mke2fs en échec
#   l mot inconnu : code 2, rien fait ; m etat ne touche à aucun verrou
#   n system et efs jamais ouverts, /dev/sda (le disque) intact
#   o à u crochets reinstall et reset (zflash et zdata factices)
#   v à z recovery 1.2 : reinstall garder-donnees / effacer-donnees, annulé
#     (code 3 de zflash), mot absent ou inconnu ; z1 z2 avec le VRAI zdata
#   c1 à c16 recovery 1.2, console série (console-etat, console-on,
#     console-off) : faux mount et umount qui suivent les règles du noyau
#     (montage en écriture refusé sur une partition en lecture seule ; le
#     contenu du système de fichiers est un dossier, recopié au montage et
#     rendu au démontage ; un montage en lecture seule qui changerait quelque
#     chose est signalé). Allumer, éteindre, déjà allumée, déjà éteinte,
#     témoin en lien ou en dossier, dossier en lien vers l'extérieur, /var en
#     lien, données absentes ou jamais démarrées, montage refusé, démontage
#     refusé, partition montée, zflash en cours, verrou remis après chaque
#     échec ; c17 le crochet console ; c18 la chaîne crochet + VRAI zdata.
#
#   n1 à n9 recovery 1.3, copie de NV (nv-etat) : faite, pas faite (dossier
#     ou fichier absent), pas conforme (taille, .md5 absent ou vide, lien,
#     .md5 sans origine), lien sur le chemin, données jamais démarrées ou
#     absentes ; montage ro,noload seul, aucun verrou ouvert, rien écrit.
#
#   SEUL=console sh scripts/test-zdata-b1lte.sh : la console seule (rapide) ;
#   SEUL=nv : la copie de NV seule (rapide)
set -u
SH=${1:-dash}
cd "$(dirname "$0")/.."
ZD=$PWD/kernel/beyond1lte/zdata-b1lte.sh
ZU=$PWD/kernel/beyond1lte/zufs-b1lte.sh
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
FAIL=0
ok() { echo "  ok  $*"; }
ko() { echo "  KO  $*"; FAIL=1; }
USIZE=119126622208
command -v mke2fs >/dev/null && command -v dumpe2fs >/dev/null || { echo "mke2fs ou dumpe2fs absent" >&2; exit 2; }

B=$T/bin; mkdir -p "$B"
cat > "$B/blockdev" <<'FIN'
#!/bin/sh
SB=$FAKE_SYS/class/block
n=${2##*/}
[ -e "$FAKE_ST/$n.own" ] || exit 1
eff() { k=${1%%[0-9]*}; o=$(cat "$FAKE_ST/$1.own"); [ "$k" != "$1" ] && [ "$(cat "$FAKE_ST/$k.own")" = 1 ] && o=1; echo $o; }
case $1 in
--setro) echo 1 > "$FAKE_ST/$n.own" ;;
--setrw) echo 0 > "$FAKE_ST/$n.own" ;;
--getro) eff "$n" ;;
--getsize64) echo $(( $(cat "$SB/$n/size") * 512 )) ;;
*) exit 1 ;;
esac
for f in "$FAKE_ST"/*.own; do x=${f##*/}; x=${x%.own}; eff "$x" > "$SB/$x/ro"; done
FIN
printf '#!/bin/sh\n[ "$1" = blockdev ] || exit 1\nshift; exec %s/blockdev "$@"\n' "$B" > "$B/busybox"
# faux blkdiscard -o OFS -l LEN DEVICE : EPERM en lecture seule, EINVAL hors
# de la partition ; DISCARD_FAIL=k : le k-ième appel échoue ; DISCARD_SILENT=k :
# le k-ième rend 0 sans rien effacer
cat > "$B/blkdiscard" <<'FIN'
#!/bin/sh
echo "$*" >> "$FAKE_ST/discard.log"
k=$(grep -c . "$FAKE_ST/discard.log")
[ "$1" = -o ] && [ "$3" = -l ] || exit 2
[ "$("$FAKE_BIN/blockdev" --getro "$5")" = 0 ] || { echo "blkdiscard: Operation not permitted" >&2; exit 1; }
sz=$("$FAKE_BIN/blockdev" --getsize64 "$5")
[ $(($2 + $4)) -le "$sz" ] || { echo "blkdiscard: Invalid argument" >&2; exit 1; }
[ "${DISCARD_FAIL:-}" != "$k" ] || { echo "blkdiscard: Input/output error" >&2; exit 1; }
[ "${DISCARD_SILENT:-}" != "$k" ] || exit 0
fallocate --punch-hole --offset "$2" --length "$4" "$5"
FIN
# mke2fs : le vrai, sauf MKE2FS_FAIL=1
printf '#!/bin/sh\n[ -z "${MKE2FS_FAIL:-}" ] || { echo "mke2fs: echec simule" >&2; exit 1; }\necho "$*" >> "$FAKE_ST/mke2fs.log"\nexec %s "$@"\n' "$(command -v mke2fs)" > "$B/mke2fs"
# faux mount : « mount -t ext4 -o OPTIONS PERIPH DOSSIER » ou « mount -o
# remount,ro DOSSIER ». Le contenu du système de fichiers de PERIPH est le
# dossier $FAKE_FS/<nom>, recopié dans DOSSIER (liens gardés tels quels).
# Écriture (rw) refusée si le périphérique est en lecture seule, comme le
# noyau ; superbloc ext exigé. MOUNT_FAIL=1 : refus.
cat > "$B/mount" <<'FIN'
#!/bin/sh
echo "mount $*" >> "$FAKE_ST/mount.log"
if [ "$1" = -o ] && [ "$2" = remount,ro ] && [ $# = 3 ]; then
	l=$(grep " $3 " "$FAKE_MOUNTS") || exit 32
	d=${l%% *}; n=${d##*/}
	rm -rf "$FAKE_FS/$n"; mkdir -p "$FAKE_FS/$n"; cp -a "$3/." "$FAKE_FS/$n/"
	grep -v " $3 " "$FAKE_MOUNTS" > "$FAKE_MOUNTS.n"; echo "$d $3 ext4 ro 0 0" >> "$FAKE_MOUNTS.n"; mv "$FAKE_MOUNTS.n" "$FAKE_MOUNTS"
	exit 0
fi
[ $# = 6 ] && [ "$1" = -t ] && [ "$2" = ext4 ] && [ "$3" = -o ] || { echo "mount: usage" >&2; exit 2; }
o=$4 d=$5 m=$6 n=${5##*/}
[ -z "${MOUNT_FAIL:-}" ] || { echo "mount: echec simule" >&2; exit 32; }
case ",$o," in
*,rw,*) [ "$("$FAKE_BIN/blockdev" --getro "$d")" = 0 ] || { echo "mount: $d is write-protected" >&2; exit 32; } ;;
*,ro,*) ;;
*) echo "mount: ni ro ni rw" >&2; exit 2 ;;
esac
[ "$(od -An -tx1 -j1080 -N2 "$d" | tr -d ' ')" = 53ef ] || { echo "mount: wrong fs type" >&2; exit 32; }
[ -d "$m" ] && [ -z "$(ls -A "$m")" ] || { echo "mount: $m pas un dossier vide" >&2; exit 32; }
! grep -q " $m " "$FAKE_MOUNTS" || exit 32
mkdir -p "$FAKE_FS/$n"; cp -a "$FAKE_FS/$n/." "$m/"
echo "$d $m ext4 $o 0 0" >> "$FAKE_MOUNTS"
FIN
# faux umount DOSSIER : écriture rendue au système de fichiers ; lecture seule
# comparée (VIOLATION si quelque chose a changé). UMOUNT_FAIL=1 : refus.
cat > "$B/umount" <<'FIN'
#!/bin/sh
echo "umount $*" >> "$FAKE_ST/mount.log"
l=$(grep " $1 " "$FAKE_MOUNTS") || { echo "umount: $1: not mounted" >&2; exit 32; }
[ -z "${UMOUNT_FAIL:-}" ] || { echo "umount: $1: target is busy" >&2; exit 32; }
d=${l%% *}; n=${d##*/}; o=$(echo "$l" | cut -d' ' -f4)
case ",$o," in
*,rw,*) rm -rf "$FAKE_FS/$n"; mkdir -p "$FAKE_FS/$n"; cp -a "$1/." "$FAKE_FS/$n/" ;;
*) diff -r --no-dereference "$1" "$FAKE_FS/$n" > /dev/null 2>&1 || : > "$FAKE_ST/violation" ;;
esac
find "$1" -mindepth 1 -delete
grep -v " $1 " "$FAKE_MOUNTS" > "$FAKE_MOUNTS.n"; mv "$FAKE_MOUNTS.n" "$FAKE_MOUNTS"
FIN
chmod 755 "$B"/*

# mk : faux téléphone ; userdata creuse, avec des données d'un autre système
# au début, au milieu de chaque morceau de 8 Gio et à la fin
mk() {
	rm -rf "${T:?}/sys" "${T:?}/dev" "${T:?}/st" "${T:?}/run" "${T:?}/fs"
	mkdir -p "$T/sys/bus/platform/devices/13d60000.ufs/driver" "$T/dev" "$T/st" "$T/run"
	echo /bin/zufs > "$T/hotplug"; : > "$T/mounts"
	for e in "sda - 249888768" "sda1 efs 40960" "sda25 system 11673600" "sda31 userdata 232669184" \
			"sdb - 2048" "sdb1 bootloader 1024"; do
		set -- $e
		b=$T/sys/class/block/$1; mkdir -p "$b"
		{ echo "DEVNAME=$1"; [ "$2" = - ] || echo "PARTNAME=$2"; } > "$b/uevent"
		echo "$3" > "$b/size"
		k=${1%%[0-9]*}
		[ "$k" = "$1" ] || { echo 1 > "$b/partition"; mkdir -p "$T/sys/class/block/$k/$1"; }
		head -c 65536 /dev/urandom > "$T/dev/$1"
		echo 1 > "$T/st/$1.own"
	done
	rm -f "$T/dev/sda31"; truncate -s "$USIZE" "$T/dev/sda31"
	i=0
	while [ $i -lt 15 ]; do	# 1 Mio de données en tête et vers le milieu de chaque morceau (hors des débuts de groupe de ext4)
		for o in 0 4100; do
			[ $((i * 8192 + o)) -lt 113607 ] || continue
			head -c 1048576 /dev/urandom | dd of="$T/dev/sda31" bs=1M seek=$((i * 8192 + o)) conv=notrunc status=none
		done
		i=$((i + 1))
	done
	head -c 1048576 /dev/urandom | dd of="$T/dev/sda31" bs=1M seek=113607 conv=notrunc status=none	# le dernier Mio
	FAKE_SYS=$T/sys FAKE_ST=$T/st "$B/blockdev" --getro "$T/dev/sda" >/dev/null
	OTHERS=$(cat "$T/dev/sda" "$T/dev/sda1" "$T/dev/sda25" "$T/dev/sdb" "$T/dev/sdb1" | sha256sum)
}
run() {
	OUT=$(PATH=$B:$PATH FAKE_BIN=$B FAKE_SYS=$T/sys FAKE_ST=$T/st FAKE_LOG=/dev/null FAKE_FS=$T/fs FAKE_MOUNTS=$T/mounts \
		ZUFS_SYS=$T/sys ZUFS_DEV=$T/dev ZUFS_RUN=$T/run ZUFS_HOTPLUG=$T/hotplug ZUFS_MOUNTS=$T/mounts ZUFS_BB=$B/busybox \
		ZDATA_ZUFS="$SH $ZU" ZDATA_RUN=$T/run ZDATA_DEV=$T/dev ZDATA_SYS=$T/sys ZDATA_MKE2FS=$B/mke2fs ZDATA_MOUNTS=$T/mounts \
		$SH "$ZD" "$@" 2>&1); CODE=$?
}
ro() { FAKE_SYS=$T/sys FAKE_ST=$T/st "$B/blockdev" --getro "$T/dev/$1"; }
locked() {	# tout en lecture seule, plus d'exception, rien d'autre que userdata n'a changé
	s=; for x in sda sda1 sda25 sda31 sdb sdb1; do s="$s$(ro $x)"; done
	[ "$s" = 111111 ] && [ ! -e "$T/run/zufs.rw" ] && [ ! -e "$T/run/zdata" ] &&
		[ "$(cat "$T/dev/sda" "$T/dev/sda1" "$T/dev/sda25" "$T/dev/sdb" "$T/dev/sdb1" | sha256sum)" = "$OTHERS" ] &&
		ok "$1 : verrou remis ; disque, efs, system et bootloader intacts" || ko "$1 : ro=$s, exceptions [$(cat "$T/run/zufs.rw" 2>/dev/null)]"
}
label() { dumpe2fs -h "$T/dev/sda31" 2>/dev/null | sed -n 's/^Filesystem volume name: *//p'; }
uuid() { dumpe2fs -h "$T/dev/sda31" 2>/dev/null | sed -n 's/^Filesystem UUID: *//p'; }
usha() { head -c 2097152 "$T/dev/sda31" | sha256sum; }

if [ -z "${SEUL:-}" ]; then
echo "etat, creation"
mk; U0=$(usha); run etat
[ $CODE = 3 ] && [ "$OUT" = "ZDATA absente" ] && [ "$(usha)" = "$U0" ] && ok "a etat : absente (code 3), rien change" || ko "a code $CODE : $OUT"
locked a
run creer-userdata
[ $CODE = 0 ] && [ "$(label)" = ZR_DATA ] && ok "b creer-userdata : ext4 ZR_DATA cree" || ko "b code $CODE : $OUT"
[ "$(grep -c . "$T/st/discard.log")" = 14 ] && [ "$(head -n 1 "$T/st/discard.log" | cut -d' ' -f2-4)" = "111669149696 -l 7457472512" ] &&
	[ "$(tail -n 1 "$T/st/discard.log" | cut -d' ' -f1-4)" = "-o 0 -l 8589934592" ] &&
	ok "b effacement : 14 morceaux, de la fin vers le debut, le debut en dernier" || ko "b morceaux : $(cat "$T/st/discard.log")"
[ "$(dumpe2fs -h "$T/dev/sda31" 2>/dev/null | sed -n 's/^Block count: *//p')" = 29083648 ] && ok "b systeme de fichiers a la taille de la partition (29 083 648 blocs de 4 Kio)" || ko "b taille du systeme de fichiers"
[ "$(dumpe2fs -h "$T/dev/sda31" 2>/dev/null | sed -n 's/^Reserved block count: *//p')" = 290836 ] &&
	! dumpe2fs -h "$T/dev/sda31" 2>/dev/null | grep '^Filesystem features' | grep -q orphan_file &&
	ok "b 1 % de blocs reserves (290 836), sans orphan_file, comme nos autres ext4" || ko "b reserve ou orphan_file"
[ "$(cat "$T/run/zrecovery.etape")" = donnees-creees ] && ok "b etape pour l'ecran : donnees-creees" || ko "b etape [$(cat "$T/run/zrecovery.etape" 2>/dev/null)]"
[ "$(dd if="$T/dev/sda31" bs=1M skip=4100 count=1 status=none | sha256sum | cut -c1-8)" = 30e14955 ] && ok "b les anciennes donnees sont effacees (Mio 4100 relu a zero)" || ko "b anciennes donnees encore la"
locked b
run etat; [ $CODE = 0 ] && [ "$OUT" = "ZDATA valide" ] && ok "c etat : valide" || ko "c code $CODE : $OUT"

echo "donnees existantes"
U1=$(uuid); : > "$T/st/discard.log"; : > "$T/st/mke2fs.log"
run creer-userdata
[ $CODE = 4 ] && [ "$(uuid)" = "$U1" ] && [ ! -s "$T/st/discard.log" ] && [ ! -s "$T/st/mke2fs.log" ] &&
	ok "d creer-userdata sur des donnees valides : refus (code 4), rien efface, rien cree" || ko "d code $CODE : $OUT"
locked d
run effacer-userdata
[ $CODE = 0 ] && [ "$(label)" = ZR_DATA ] && [ "$(uuid)" != "$U1" ] && ok "e effacer-userdata : donnees recreees (UUID change)" || ko "e code $CODE : $OUT"
locked e

echo "echecs"
mk; U0=$(usha); DISCARD_FAIL=3; export DISCARD_FAIL; run creer-userdata; unset DISCARD_FAIL
[ $CODE = 1 ] && [ ! -e "$T/st/mke2fs.log" ] && [ "$(usha)" = "$U0" ] && ok "f blkdiscard en echec : arret, pas de mke2fs, debut de la partition intact" || ko "f code $CODE : $OUT"
locked f
mk; DISCARD_SILENT=2; export DISCARD_SILENT; run creer-userdata; unset DISCARD_SILENT
[ $CODE = 1 ] && echo "$OUT" | grep -q "relecture non nulle" && [ ! -e "$T/st/mke2fs.log" ] && ok "g effacement refuse en silence : la relecture l'attrape, pas de mke2fs" || ko "g code $CODE : $OUT"
locked g
mk; U0=$(usha); echo "$T/dev/sda25 /mnt erofs ro 0 0" > "$T/mounts"; run effacer-userdata
[ $CODE = 1 ] && [ ! -e "$T/st/discard.log" ] && [ "$(usha)" = "$U0" ] && ok "h une partition de l'UFS montee : refus, rien ecrit" || ko "h code $CODE : $OUT"
locked h
mk; echo 232669192 > "$T/sys/class/block/sda31/size"; run creer-userdata
[ $CODE = 1 ] && [ ! -e "$T/st/discard.log" ] && ok "i userdata de mauvaise taille : refus" || ko "i code $CODE : $OUT"
run etat; [ $CODE = 1 ] && ok "i etat : refus aussi" || ko "i etat code $CODE"
mk; printf 'DEVNAME=sdb1\nPARTNAME=userdata\n' > "$T/sys/class/block/sdb1/uevent"; run creer-userdata
[ $CODE = 1 ] && [ ! -e "$T/st/discard.log" ] && ok "j deux userdata : refus" || ko "j code $CODE : $OUT"
mk; MKE2FS_FAIL=1; export MKE2FS_FAIL; run creer-userdata; unset MKE2FS_FAIL
[ $CODE = 1 ] && ok "k mke2fs en echec : code 1" || ko "k code $CODE : $OUT"
locked k
run etat; [ $CODE = 3 ] && ok "k etat : absente (jamais « valide » apres un echec)" || ko "k etat code $CODE"

echo "divers"
mk; U0=$(usha); run effacer; [ $CODE = 2 ] && [ "$(usha)" = "$U0" ] && [ ! -e "$T/st/discard.log" ] && ok "l mot inconnu : code 2, rien fait" || ko "l code $CODE"
run; [ $CODE = 2 ] && ok "l sans argument : code 2" || ko "l code $CODE"
mk; run etat; [ ! -e "$T/run/zufs.rw" ] && [ "$(ro sda)$(ro sda31)" = 11 ] && ok "m etat ne touche a aucun verrou" || ko "m verrou touche"

echo "crochets de la recovery (reinstall, reset) : ordre et arrets"
H=$T/h; mkdir -p "$H/bin" "$H/run"
stub() { printf '#!/bin/sh\necho "%s $*" >> %s/appels\n%s\n' "$1" "$H" "$2" > "$H/bin/$1"; chmod 755 "$H/bin/$1"; }
crochet() { : > "$H/appels"; rm -f "$H/run/zrecovery.etape" "$H/run/zrecovery-travail.log"; f=$1; shift
	ZR_BIN=$H/bin ZR_RUN=$H/run $SH "$PWD/kernel/beyond1lte/$f" "$@" 2>/dev/null; CODE=$?; A=$(tr '\n' ',' < "$H/appels"); E=$(cat "$H/run/zrecovery.etape" 2>/dev/null); }
stub zflash 'exit 0'; stub zdata 'case $1 in etat) exit 3 ;; esac; exit 0'
crochet zrecovery-reinstall.sh garder-donnees
[ $CODE = 0 ] && [ "$A" = "zflash ecrire-system,zdata etat,zdata creer-userdata," ] && ok "o reinstall, pas de donnees : systeme, puis creation des donnees" || ko "o code $CODE : $A"
stub zdata 'exit 0'; crochet zrecovery-reinstall.sh garder-donnees
[ $CODE = 0 ] && [ "$A" = "zflash ecrire-system,zdata etat," ] && [ "$E" = donnees-gardees ] && ok "p reinstall, donnees valides : gardees, zdata n'ecrit rien" || ko "p code $CODE : $A [$E]"
stub zflash 'exit 1'; crochet zrecovery-reinstall.sh garder-donnees
[ $CODE = 1 ] && [ "$A" = "zflash ecrire-system," ] && ok "q reinstall, zflash en echec : arret, les donnees ne sont pas touchees" || ko "q code $CODE : $A"
stub zflash 'exit 0'; stub zdata 'exit 1'; crochet zrecovery-reinstall.sh garder-donnees
[ $CODE = 1 ] && [ "$A" = "zflash ecrire-system,zdata etat," ] && ok "r reinstall, etat des donnees illisible : echec, rien cree" || ko "r code $CODE : $A"
stub zdata 'case $1 in etat) exit 3 ;; esac; exit 1'; crochet zrecovery-reinstall.sh garder-donnees
[ $CODE = 1 ] && ok "s reinstall, creation des donnees en echec : code 1" || ko "s code $CODE : $A"
stub zdata 'exit 0'; crochet zrecovery-reset.sh
[ $CODE = 0 ] && [ "$A" = "zdata effacer-userdata," ] && ok "t reset : zdata effacer-userdata seulement, zflash jamais appele" || ko "t code $CODE : $A"
stub zdata 'exit 1'; crochet zrecovery-reset.sh
[ $CODE = 1 ] && ok "u reset en echec : code 1" || ko "u code $CODE : $A"

echo "recovery 1.2 : « garder mes donnees » eteint (effacer-donnees), annulation"
stub zflash 'exit 0'; stub zdata 'exit 0'; crochet zrecovery-reinstall.sh effacer-donnees
[ $CODE = 0 ] && [ "$A" = "zflash ecrire-system,zdata etat,zdata effacer-userdata," ] &&
	ok "v effacer-donnees, donnees valides : systeme, PUIS effacement et recreation" || ko "v code $CODE : $A"
grep -q "donnees effacees puis recreees (interrupteur eteint)" "$H/run/zrecovery-travail.log" && ok "v l'effacement est ecrit dans le journal du travail" || ko "v journal"
stub zdata 'case $1 in etat) exit 3 ;; esac; exit 0'; crochet zrecovery-reinstall.sh effacer-donnees
[ $CODE = 0 ] && [ "$A" = "zflash ecrire-system,zdata etat,zdata creer-userdata," ] &&
	ok "w effacer-donnees, pas de donnees : creees, rien a effacer" || ko "w code $CODE : $A"
stub zdata 'case $1 in etat) exit 5 ;; esac; exit 0'; crochet zrecovery-reinstall.sh effacer-donnees
[ $CODE = 1 ] && [ "$A" = "zflash ecrire-system,zdata etat," ] && ok "x effacer-donnees, etat illisible : echec, rien efface" || ko "x code $CODE : $A"
stub zdata 'case $1 in etat) exit 0 ;; esac; exit 1'; crochet zrecovery-reinstall.sh effacer-donnees
[ $CODE = 1 ] && ok "x effacement en echec : code 1" || ko "x code $CODE : $A"
stub zdata 'exit 0'
for d in garder-donnees effacer-donnees; do
	stub zflash 'exit 3'; crochet zrecovery-reinstall.sh $d
	[ $CODE = 3 ] && [ "$A" = "zflash ecrire-system," ] && grep -q "annule depuis l'ecran, rien n'a ete ecrit" "$H/run/zrecovery-travail.log" &&
		ok "y $d, annule pendant l'attente (zflash code 3) : code 3, donnees jamais touchees" || ko "y $d code $CODE : $A"
done
stub zflash 'exit 0'
for a in "" garder effacer "garder-donnees effacer-donnees" Garder-donnees; do
	crochet zrecovery-reinstall.sh $a
	[ $CODE = 2 ] && [ -z "$A" ] && [ -z "$E" ] && [ ! -e "$H/run/zrecovery-travail.log" ] &&
		ok "z reinstall « $a » : code 2, rien appele, rien ecrit" || ko "z « $a » code $CODE : $A [$E]"
done

echo "recovery 1.2 : la chaine reelle, crochet + VRAI zdata sur le faux telephone"
# zdata du crochet = le vrai zdata, avec les variables du faux téléphone
printf '#!/bin/sh\necho "zdata $*" >> %s/appels\nPATH=%s:$PATH FAKE_BIN=%s FAKE_SYS=%s FAKE_ST=%s FAKE_LOG=/dev/null ZUFS_SYS=%s ZUFS_DEV=%s ZUFS_RUN=%s ZUFS_HOTPLUG=%s ZUFS_MOUNTS=%s ZUFS_BB=%s/busybox ZDATA_ZUFS="%s %s" ZDATA_RUN=%s ZDATA_DEV=%s ZDATA_SYS=%s ZDATA_MKE2FS=%s/mke2fs exec %s %s "$@"\n' \
	"$H" "$B" "$B" "$T/sys" "$T/st" "$T/sys" "$T/dev" "$T/run" "$T/hotplug" "$T/mounts" "$B" "$SH" "$ZU" "$T/run" "$T/dev" "$T/sys" "$B" "$SH" "$ZD" > "$H/bin/zdata"
chmod 755 "$H/bin/zdata"
mk; run creer-userdata; U1=$(uuid)
[ $CODE = 0 ] && [ "$(label)" = ZR_DATA ] || ko "chaine : preparation code $CODE"
crochet zrecovery-reinstall.sh garder-donnees
[ $CODE = 0 ] && [ "$(uuid)" = "$U1" ] && ok "z1 garder-donnees, vrai zdata : donnees gardees (UUID inchange)" || ko "z1 code $CODE : $A"
locked z1
crochet zrecovery-reinstall.sh effacer-donnees
[ $CODE = 0 ] && [ "$(label)" = ZR_DATA ] && [ "$(uuid)" != "$U1" ] && [ "$A" = "zflash ecrire-system,zdata etat,zdata effacer-userdata," ] &&
	ok "z2 effacer-donnees, vrai zdata : donnees effacees puis recreees (UUID change)" || ko "z2 code $CODE : $A"
locked z2
fi	# SEUL

echo "recovery 1.2 : console serie (console-etat, console-on, console-off)"
FS=$T/fs/sda31
TD=var/lib/ztos
TM=$TD/console-serie.on
# fsl : l'arbre des données hors de var/lib/ztos (noms, types, modes, cibles
# des liens, contenus) : rien d'autre ne doit changer
fsl() { { (cd "$FS" && find . ! -path "./$TD" ! -path "./$TD/*" -printf '%p %y %m %l\n' | sort)
	(cd "$FS" && find . -type f ! -path "./$TD/*" -exec sha256sum {} + | sort); } | sha256sum; }
# mkc : données ZR_DATA (le vrai mke2fs) comme après un premier démarrage de ztOS
mkc() {
	mk
	mke2fs -q -F -t ext4 -L ZR_DATA -E nodiscard,lazy_itable_init=1,lazy_journal_init=1 "$T/dev/sda31" > /dev/null 2>&1 || ko "mkc : mke2fs"
	FAKE_SYS=$T/sys FAKE_ST=$T/st "$B/blockdev" --getro "$T/dev/sda" > /dev/null
	mkdir -p "$FS/var/lib/systemd" "$FS/etc/modifie" "$FS/etc/travail" "$FS/home/metro" "$FS/root" "$T/dehors"
	: > "$FS/.ztos-initialise"; echo graine > "$FS/var/lib/systemd/random-seed"; ln -s ../run "$FS/var/run"
	: > "$T/st/mount.log"; rm -f "$T/st/violation"
}
propre() {	# NOM : verrou remis, rien de monté, aucune écriture par un montage en lecture seule
	locked "$1"
	[ ! -s "$T/mounts" ] && [ ! -e "$T/st/violation" ] && ok "$1 : rien de monte ensuite, lecture seule respectee" ||
		ko "$1 : montages [$(cat "$T/mounts")] violation=$([ -e "$T/st/violation" ] && echo oui)"
}
temoin() { if [ -L "$FS/$TM" ]; then echo lien; elif [ -f "$FS/$TM" ]; then echo fichier; elif [ -e "$FS/$TM" ]; then echo autre; else echo absent; fi; }

if [ "${SEUL:-}" != nv ]; then
mkc; rm -f "$FS/.ztos-initialise"; F0=$(fsl)
run console-etat; [ $CODE = 6 ] && ok "c1 console-etat, donnees jamais demarrees : code 6" || ko "c1 code $CODE : $OUT"
run console-on
[ $CODE = 6 ] && [ "$(temoin)" = absent ] && [ ! -e "$FS/$TD" ] && [ "$(fsl)" = "$F0" ] &&
	ok "c1 console-on, donnees jamais demarrees : refus (code 6), rien ecrit (le premier demarrage remplacerait /var)" || ko "c1 code $CODE : $OUT"
propre c1

mkc; F0=$(fsl)
run console-etat
[ $CODE = 5 ] && [ "$OUT" = "CONSOLE eteinte" ] && grep -q "mount -t ext4 -o ro,noload,nosuid,nodev,noexec $T/dev/sda31 $T/run/zdata/m" "$T/st/mount.log" &&
	! grep -q 'rw,' "$T/st/mount.log" && ok "c2 console-etat : eteinte (code 5), montage ro,noload seulement" || ko "c2 code $CODE : $OUT"
! grep -q "zufs" "$T/run/zdata.journal" 2>/dev/null && [ "$(ro sda31)" = 1 ] && ok "c2 console-etat : aucun verrou ouvert (zufs jamais appele)" || ko "c2 verrou"
propre c2

run console-on
[ $CODE = 0 ] && [ "$(temoin)" = fichier ] && [ ! -s "$FS/$TM" ] && [ "$(stat -c %a "$FS/$TM")" = 644 ] && [ "$(stat -c %a "$FS/$TD")" = 755 ] &&
	[ "$(ls -A "$FS/$TD")" = console-serie.on ] && ok "c3 console-on : temoin pose (fichier vide 0644, dossier 0755 cree), rien d'autre dans $TD" || ko "c3 code $CODE : $OUT"
[ "$(fsl)" = "$F0" ] && ok "c3 rien d'autre n'a change dans les donnees" || ko "c3 les donnees ont change hors du temoin"
grep -q "mount -t ext4 -o rw,noatime,nosuid,nodev,noexec $T/dev/sda31 $T/run/zdata/m" "$T/st/mount.log" &&
	echo "$OUT" | grep -q "console allumee : temoin $TM pose" && echo "$OUT" | grep -q "verrou remis (zufs ro)" &&
	ok "c3 monte en ecriture apres zufs flash, dit au journal, verrou remis" || ko "c3 journal : $OUT"
propre c3
run console-etat; [ $CODE = 0 ] && [ "$OUT" = "CONSOLE allumee" ] && ok "c4 console-etat : allumee (code 0)" || ko "c4 code $CODE : $OUT"
touch -d 2020-01-01 "$FS/$TM"
run console-on
[ $CODE = 0 ] && echo "$OUT" | grep -q "console deja allumee" && [ "$(stat -c %Y "$FS/$TM")" = "$(date -d 2020-01-01 +%s)" ] &&
	ok "c5 console-on deja allumee : code 0, temoin non reecrit" || ko "c5 code $CODE : $OUT"
propre c5
run console-off
[ $CODE = 0 ] && [ "$(temoin)" = absent ] && [ -d "$FS/$TD" ] && [ "$(fsl)" = "$F0" ] && echo "$OUT" | grep -q "console eteinte : temoin $TM retire" &&
	ok "c6 console-off : temoin retire, rien d'autre" || ko "c6 code $CODE : $OUT"
propre c6
run console-off
[ $CODE = 0 ] && echo "$OUT" | grep -q "console deja eteinte" && ok "c7 console-off deja eteinte : code 0, rien ecrit" || ko "c7 code $CODE : $OUT"
run console-etat; [ $CODE = 5 ] && ok "c7 console-etat : eteinte" || ko "c7 etat code $CODE"

for cible in /etc/hostname "$T/dehors/x"; do
	rm -rf "${FS:?}/$TM"; ln -s "$cible" "$FS/$TM"
	run console-on; c1=$CODE; run console-off; c2=$CODE; run console-etat; c3=$CODE
	[ $c1 = 1 ] && [ $c2 = 1 ] && [ $c3 = 1 ] && [ "$(temoin)" = lien ] && [ "$(readlink "$FS/$TM")" = "$cible" ] && [ ! -e "$T/dehors/x" ] &&
		ok "c8 temoin en lien vers $cible : on, off et etat refuses (code 1), lien intact, rien cree dehors" || ko "c8 $cible : $c1 $c2 $c3"
	propre "c8 $cible"
done
rm -f "$FS/$TM"; mkdir "$FS/$TM"
run console-on; c1=$CODE; run console-off; c2=$CODE
[ $c1 = 1 ] && [ $c2 = 1 ] && [ -d "$FS/$TM" ] && ok "c9 temoin en dossier : on et off refuses, dossier intact" || ko "c9 : $c1 $c2"
propre c9
rm -rf "${FS:?}/$TD"; ln -s "$T/dehors" "$FS/$TD"
run console-on
[ $CODE = 1 ] && [ -z "$(ls -A "$T/dehors")" ] && [ -L "$FS/$TD" ] && ok "c10 $TD en lien vers l'exterieur : refus, rien ecrit dehors" || ko "c10 code $CODE : $OUT"
propre c10
mkc; mv "$FS/var" "$FS/var2"; ln -s var2 "$FS/var"
run console-on; [ $CODE = 1 ] && [ ! -e "$FS/var2/lib/ztos" ] && ok "c11 /var en lien : refus, rien ecrit" || ko "c11 code $CODE : $OUT"
propre c11

mk; U0=$(usha)
run console-etat; c1=$CODE; run console-on; c2=$CODE; run console-off; c3=$CODE
[ $c1 = 3 ] && [ $c2 = 3 ] && [ $c3 = 3 ] && [ ! -s "$T/st/mount.log" ] && [ "$(usha)" = "$U0" ] &&
	ok "c12 donnees absentes (autre systeme) : etat, on, off code 3, rien monte, rien ecrit" || ko "c12 : $c1 $c2 $c3 [$(cat "$T/st/mount.log")]"
propre c12

mkc; MOUNT_FAIL=1; export MOUNT_FAIL; run console-on; unset MOUNT_FAIL
[ $CODE = 1 ] && [ "$(temoin)" = absent ] && echo "$OUT" | grep -q "montage des donnees refuse" && ok "c13 montage refuse : code 1, rien ecrit" || ko "c13 code $CODE : $OUT"
propre c13
UMOUNT_FAIL=1; export UMOUNT_FAIL; run console-on; unset UMOUNT_FAIL
s=; for x in sda sda1 sda25 sda31 sdb sdb1; do s="$s$(ro $x)"; done
[ $CODE = 1 ] && echo "$OUT" | grep -q "ALERTE : demontage refuse" && echo "$OUT" | grep -q "remontage en lecture seule" &&
	grep -q " $T/run/zdata/m ext4 ro " "$T/mounts" && [ -d "$T/run/zdata/m" ] && [ "$s" = 111111 ] && [ ! -e "$T/run/zufs.rw" ] && [ "$(temoin)" = fichier ] &&
	ok "c14 demontage refuse : code 1, remonte en lecture seule, verrou remis, $T/run/zdata GARDE (jamais efface sous un montage)" || ko "c14 code $CODE ro=$s : $OUT"
run console-etat; [ $CODE = 2 ] && ok "c14 ensuite : zdata refuse de demarrer (code 2)" || ko "c14 ensuite code $CODE"
PATH=$B:$PATH FAKE_ST=$T/st FAKE_FS=$T/fs FAKE_MOUNTS=$T/mounts umount "$T/run/zdata/m"; rm -rf "${T:?}/run/zdata"
mkc; echo "$T/dev/sda25 /mnt erofs ro 0 0" > "$T/mounts"; run console-on
[ $CODE = 1 ] && [ "$(temoin)" = absent ] && ! grep -q 'rw,' "$T/st/mount.log" && ok "c15 une partition de l'UFS montee : refus (zufs flash), rien ecrit" || ko "c15 code $CODE : $OUT"
: > "$T/mounts"; locked c15
mkc; mkdir "$T/run/zflash"; run console-on
[ $CODE = 2 ] && [ ! -s "$T/st/mount.log" ] && [ "$(temoin)" = absent ] && ok "c16 zflash en cours : code 2, rien fait" || ko "c16 code $CODE : $OUT"
rmdir "$T/run/zflash"
for a in console console-allumer "console-on x"; do
	run $a; [ $CODE = 2 ] && ok "c16 « $a » : code 2" || ko "c16 « $a » code $CODE"
done

# u1 à u6 (2026-12-14, shell par USB) : le témoin de la demande d'installation,
# lu (usb-etat, lecture seule) et effacé (usb-effacer), mêmes gardes que la console
echo "shell par USB : usb-etat, usb-effacer"
TU=$TD/recovery-usb.demande
tu() { if [ -L "$FS/$TU" ]; then echo lien; elif [ -f "$FS/$TU" ]; then echo fichier; elif [ -e "$FS/$TU" ]; then echo autre; else echo absent; fi; }
mkc; F0=$(fsl)
run usb-etat
[ $CODE = 5 ] && [ "$OUT" = "USB pas demande" ] && ! grep -q 'rw,' "$T/st/mount.log" && ok "u1 usb-etat sans temoin : code 5, montage ro,noload seulement" || ko "u1 code $CODE : $OUT"
propre u1
run usb-effacer
[ $CODE = 0 ] && echo "$OUT" | grep -q "pas de demande d'installation" && [ "$(fsl)" = "$F0" ] && ok "u2 usb-effacer sans temoin : code 0, rien ecrit" || ko "u2 code $CODE : $OUT"
propre u2
mkdir -p "$FS/$TD"; : > "$FS/$TU"; : > "$FS/$TM"; rm -f "$T/run/zdata.journal"
run usb-etat; [ $CODE = 0 ] && [ "$OUT" = "USB demande" ] && ! grep -q "zufs" "$T/run/zdata.journal" 2>/dev/null && ok "u3 usb-etat avec temoin : code 0, aucun verrou ouvert" || ko "u3 code $CODE : $OUT"
propre u3
run usb-effacer
[ $CODE = 0 ] && [ "$(tu)" = absent ] && [ "$(temoin)" = fichier ] && echo "$OUT" | grep -q "temoin $TU retire" && [ "$(fsl)" = "$F0" ] &&
	ok "u4 usb-effacer : temoin de la demande retire, celui de la console intact, rien d'autre" || ko "u4 code $CODE : $OUT"
propre u4
run usb-etat; [ $CODE = 5 ] && ok "u4 ensuite : usb-etat code 5" || ko "u4 ensuite code $CODE"
rm -f "$FS/$TU"; ln -s /etc/hostname "$FS/$TU"
run usb-etat; c1=$CODE; run usb-effacer; c2=$CODE
[ $c1 = 1 ] && [ $c2 = 1 ] && [ "$(tu)" = lien ] && ok "u5 temoin en lien : etat et effacer refuses (code 1), lien intact" || ko "u5 : $c1 $c2"
propre u5
mkc; rm -f "$FS/.ztos-initialise"; mkdir -p "$FS/$TD"; : > "$FS/$TU"
run usb-etat; c1=$CODE; run usb-effacer; c2=$CODE
[ $c1 = 6 ] && [ $c2 = 6 ] && [ "$(tu)" = fichier ] && ok "u6 donnees jamais demarrees : etat et effacer code 6, rien ecrit" || ko "u6 : $c1 $c2"
propre u6
for a in usb usb-etat-x "usb-effacer x"; do
	run $a; [ $CODE = 2 ] && ok "u6 « $a » : code 2" || ko "u6 « $a » code $CODE"
done

echo "recovery 1.2 : le crochet console"
H2=$T/h2; mkdir -p "$H2/bin" "$H2/run"
co() { rm -f "$H2/appels" "$H2/run/"*; ZR_BIN=$H2/bin ZR_RUN=$H2/run $SH "$PWD/kernel/beyond1lte/zrecovery-console.sh" "$@" 2>/dev/null; CODE=$?
	A=$(cat "$H2/appels" 2>/dev/null | tr '\n' ','); }
printf '#!/bin/sh\necho "zdata $*" >> %s/appels\necho "zdata: sortie de l essai"\nexit 6\n' "$H2" > "$H2/bin/zdata"; chmod 755 "$H2/bin/zdata"
co on
[ $CODE = 6 ] && [ "$A" = "zdata console-on," ] && grep -q '^== console on ' "$H2/run/zrecovery-travail.log" &&
	grep -q '^zdata: sortie de l essai$' "$H2/run/zrecovery-travail.log" && grep -q '^== console on : code 6 ' "$H2/run/zrecovery-travail.log" &&
	ok "c17 console on : zdata console-on seul, son code rendu, tout au journal du travail" || ko "c17 on code $CODE : $A"
co off; [ $CODE = 6 ] && [ "$A" = "zdata console-off," ] && ok "c17 console off : zdata console-off seul" || ko "c17 off code $CODE : $A"
for a in "" marche "on off" ON console-on; do
	co $a; [ $CODE = 2 ] && [ -z "$A" ] && [ -z "$(ls -A "$H2/run")" ] && ok "c17 console « $a » : code 2, rien appele, rien ecrit" || ko "c17 « $a » code $CODE : $A"
done
# la chaîne : le crochet et le VRAI zdata sur le faux téléphone
printf '#!/bin/sh\necho "zdata $*" >> %s/appels\nPATH=%s:$PATH FAKE_BIN=%s FAKE_SYS=%s FAKE_ST=%s FAKE_LOG=/dev/null FAKE_FS=%s FAKE_MOUNTS=%s ZUFS_SYS=%s ZUFS_DEV=%s ZUFS_RUN=%s ZUFS_HOTPLUG=%s ZUFS_MOUNTS=%s ZUFS_BB=%s/busybox ZDATA_ZUFS="%s %s" ZDATA_RUN=%s ZDATA_DEV=%s ZDATA_SYS=%s ZDATA_MKE2FS=%s/mke2fs ZDATA_MOUNTS=%s exec %s %s "$@"\n' \
	"$H2" "$B" "$B" "$T/sys" "$T/st" "$T/fs" "$T/mounts" "$T/sys" "$T/dev" "$T/run" "$T/hotplug" "$T/mounts" "$B" "$SH" "$ZU" "$T/run" "$T/dev" "$T/sys" "$B" "$T/mounts" "$SH" "$ZD" > "$H2/bin/zdata"
chmod 755 "$H2/bin/zdata"
mkc; F0=$(fsl)
co on
[ $CODE = 0 ] && [ "$(temoin)" = fichier ] && [ "$(fsl)" = "$F0" ] && grep -q "console allumee : temoin $TM pose" "$H2/run/zrecovery-travail.log" &&
	ok "c18 crochet + vrai zdata : console allumee, dit au journal du travail" || ko "c18 on code $CODE"
propre c18
co off
[ $CODE = 0 ] && [ "$(temoin)" = absent ] && grep -q "console eteinte : temoin $TM retire" "$H2/run/zrecovery-travail.log" &&
	ok "c18 crochet + vrai zdata : console eteinte" || ko "c18 off code $CODE"
propre "c18 off"
fi	# SEUL=nv

if [ "${SEUL:-}" != console ]; then
echo "recovery 1.3 : copie de NV (nv-etat)"
ND=var/lib/zmodem/nv
# mkn : données démarrées, avec la copie de NV comme zmodemd copie-nv la laisse
mkn() {
	mkc
	mkdir -p "$FS/$ND"; chmod 700 "$FS/var/lib/zmodem" "$FS/$ND"
	head -c 1048576 /dev/urandom > "$FS/$ND/origine.bin"; echo 0123456789abcdef0123456789abcdef > "$FS/$ND/origine.bin.md5"
	cp "$FS/$ND/origine.bin" "$FS/$ND/nv_data.bin"; cp "$FS/$ND/origine.bin.md5" "$FS/$ND/nv_data.bin.md5"
	FA=$( (cd "$FS" && find . -printf '%p %y %m %s %l\n' | sort; find . -type f -exec sha256sum {} + | sort) | sha256sum)
}
nvp() {	# NOM CODE DÉBUT_DE_SORTIE : le code, la sortie, montage ro seul, rien changé, verrou jamais ouvert
	[ $CODE = "$2" ] && case $OUT in "$3"*) true ;; *) false ;; esac &&
		grep -q "mount -t ext4 -o ro,noload,nosuid,nodev,noexec $T/dev/sda31 $T/run/zdata/m" "$T/st/mount.log" &&
		! grep -q 'rw,' "$T/st/mount.log" && ! grep -q zufs "$T/run/zdata.journal" 2>/dev/null &&
		ok "$1 : code $2, « $3 », montage ro,noload seul, aucun verrou ouvert" || ko "$1 code $CODE : $OUT"
	propre "$1"
}
mkn; run nv-etat; nvp "n1 copie faite" 0 "NV copiee"
[ "$( (cd "$FS" && find . -printf '%p %y %m %s %l\n' | sort; find . -type f -exec sha256sum {} + | sort) | sha256sum)" = "$FA" ] &&
	ok "n1 rien n'a change dans les donnees" || ko "n1 les donnees ont change"
mkn; rm -f "$FS/$ND/"*; run nv-etat; nvp "n2 dossier sans origine.bin" 5 "NV pas copiee"
mkn; rm -rf "${FS:?}/var/lib/zmodem"; run nv-etat; nvp "n2 pas de var/lib/zmodem (0.5.2 jamais demarre avec le modem)" 5 "NV pas copiee"
mkn; truncate -s 1048575 "$FS/$ND/origine.bin"; run nv-etat; nvp "n3 origine.bin d'une autre taille" 7 "NV pas conforme"
mkn; rm -f "$FS/$ND/origine.bin.md5"; run nv-etat; nvp "n4 empreinte absente" 7 "NV pas conforme"
mkn; : > "$FS/$ND/origine.bin.md5"; run nv-etat; nvp "n4 empreinte vide (copie interrompue)" 7 "NV pas conforme"
mkn; mv "$FS/$ND/origine.bin" "$FS/$ND/o2"; ln -s o2 "$FS/$ND/origine.bin"; run nv-etat; nvp "n5 origine.bin en lien" 7 "NV pas conforme"
mkn; rm -f "$FS/$ND/origine.bin"; run nv-etat; nvp "n5 empreinte sans origine.bin" 7 "NV pas conforme"
mkn; mv "$FS/var/lib/zmodem" "$T/dehors/zm"; ln -s "$T/dehors/zm" "$FS/var/lib/zmodem"; run nv-etat; nvp "n6 var/lib/zmodem en lien" 1 "NV illisible"
mkn; rm -f "$FS/.ztos-initialise"; run nv-etat; nvp "n7 donnees jamais demarrees" 6 "ZDATA jamais demarree"
mk; U0=$(usha); run nv-etat
[ $CODE = 3 ] && [ ! -s "$T/st/mount.log" ] && [ "$(usha)" = "$U0" ] && ok "n8 donnees absentes : code 3, rien monte" || ko "n8 code $CODE : $OUT"
propre n8
mkn; mkdir "$T/run/zflash"; run nv-etat
[ $CODE = 2 ] && [ ! -s "$T/st/mount.log" ] && ok "n8 zflash en cours : code 2, rien monte" || ko "n8 zflash code $CODE"
rmdir "$T/run/zflash"
# le contenu n'est jamais lu : dans nv_lire, rien d'autre que des tests de type et ls -lnd
awk '/^nv_lire\(\) \{/,/^\}/' "$ZD" > "$T/nv_lire.sh"; awk '/^taille\(\) \{/' "$ZD" >> "$T/nv_lire.sh"
[ -s "$T/nv_lire.sh" ] && ! grep -E '\b(cat|od|head|tail|dd|cmp|md5sum|sha256sum|sha1sum|hexdump|xxd|strings|grep|sed|read)\b|<' "$T/nv_lire.sh" &&
	[ "$(grep -c 'ls -lnd' "$T/nv_lire.sh")" = 1 ] && ok "n9 nv_lire : noms, types et tailles (ls -lnd) seulement, jamais le contenu (il porte l'IMEI)" ||
	ko "n9 nv_lire lit autre chose : $(grep -nE '\b(cat|od|head|tail|dd|cmp|md5sum|sha256sum|grep|sed|read)\b|<' "$T/nv_lire.sh")"
fi	# SEUL=console

echo
if [ $FAIL = 0 ]; then echo "ZDATA_OK"; else echo "ZDATA_KO"; exit 1; fi

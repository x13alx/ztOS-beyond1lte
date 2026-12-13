#!/bin/sh
# Test à vide des modes root et lock de kernel/beyond1lte/zufs-b1lte.sh
# (2026-11-22, étape 7), dans WSL. Aucun disque : un faux /sys, un faux /dev
# (fichiers), un faux blockdev qui garde le drapeau de chaque disque et
# partition et applique la règle du noyau 7.1 (une partition est en lecture
# seule si son drapeau OU celui de son disque l'est : get_disk_ro,
# include/linux/blkdev.h l.821-830), et met à jour /sys/.../ro de même.
#
# Disques simulés : sda (sda1 efs, sda25 system, sda31 userdata de la
# taille relevée), sdb (sdb1 bootloader, LU de démarrage).
#
#   root : a normal ; b deux userdata ; c mauvaise taille ; d userdata
#          absente ; e le disque refuse setrw ; f un sd* resté rw au départ
#          (disque et partition : une partition d'un disque ro EST ro) ;
#          g protection hotplug absente
#   hotplug : h exceptions de zufs root respectées ; i sans elles, tout ro
#   lock : j normal ; k deux userdata ; l mauvaise taille ; m userdata
#          absente ; n le disque refuse setro ; o un sd* resté rw ;
#          p protection hotplug à remettre
#   flash : r normal + flashok ; s partition de l'UFS montée ; t flashok sans
#          flash ; u flashok, un sd* redevenu rw ; v flashok, deux userdata
#   kmsg (recovery 1.2, 2026-12-12) : flashok et systemok conformes
#          n'écrivent rien au journal du noyau ; leurs alertes, si ;
#          flash, system, root et lock y écrivent toujours
#   lock, d'où vient / : forme à une partition (userdata), forme B (system
#          + userdata montée), ni l'un ni l'autre (remarque)
#   q : mode inconnu -> code 2, rien de fait
set -u
SH=${1:-dash}
cd "$(dirname "$0")/.."
Z=$PWD/kernel/beyond1lte/zufs-b1lte.sh
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
FAIL=0
ok() { echo "  ok  $*"; }
ko() { echo "  KO  $*"; FAIL=1; }
USIZE=119126622208

B=$T/bin; mkdir -p "$B"
cat > "$B/blockdev" <<'EOF'
#!/bin/sh
SB=$FAKE_SYS/class/block
n=${2##*/}
[ -e "$FAKE_ST/$n.own" ] || exit 1
eff() { k=${1%%[0-9]*}; o=$(cat "$FAKE_ST/$1.own"); [ "$k" != "$1" ] && [ "$(cat "$FAKE_ST/$k.own")" = 1 ] && o=1; echo $o; }
case $1 in
--setro) case " ${FAKE_REFUSE:-} " in *" $n "*) exit 1 ;; esac; echo 1 > "$FAKE_ST/$n.own"; echo "setro $n" >> "$FAKE_LOG" ;;
--setrw) case " ${FAKE_REFUSE_RW:-} " in *" $n "*) exit 1 ;; esac; echo 0 > "$FAKE_ST/$n.own"; echo "setrw $n" >> "$FAKE_LOG" ;;
--getro) eff "$n" ;;
--getsize64) if [ "$n" = sda31 ] && [ -n "${FAKE_SIZE64:-}" ]; then echo "$FAKE_SIZE64"; else echo $(( $(cat "$SB/$n/size") * 512 )); fi ;;
*) exit 1 ;;
esac
for f in "$FAKE_ST"/*.own; do x=${f##*/}; x=${x%.own}; eff "$x" > "$SB/$x/ro"; done
EOF
cat > "$B/busybox" <<EOF
#!/bin/sh
[ "\$1" = blockdev ] || exit 1
shift; exec $B/blockdev "\$@"
EOF
chmod 755 "$B"/*

# mk ETAT : faux téléphone ; ETAT = « rw » liste les noms écrivables au départ
mk() {
	rm -rf "${T:?}/sys" "${T:?}/dev" "${T:?}/st" "${T:?}/run" "${T:?}/kmsg"
	mkdir -p "$T/sys/bus/platform/devices/13d60000.ufs/driver" "$T/dev" "$T/st" "$T/run"
	echo /bin/zufs > "$T/hotplug"
	: > "$T/log"
	echo "/dev/sda31 / ext4 rw,relatime 0 0" > "$T/mounts"
	for e in "sda - 249888768" "sda1 efs 40960" "sda25 system 11673600" "sda31 userdata 232669184" \
			"sdb - 2048" "sdb1 bootloader 1024"; do
		set -- $e
		b=$T/sys/class/block/$1; mkdir -p "$b"
		{ echo "DEVNAME=$1"; [ "$2" = - ] || echo "PARTNAME=$2"; } > "$b/uevent"
		echo "$3" > "$b/size"
		k=${1%%[0-9]*}
		[ "$k" = "$1" ] || { echo 1 > "$b/partition"; mkdir -p "$T/sys/class/block/$k/$1"; }
		: > "$T/dev/$1"
		case " ${RWSTART:-} " in *" $1 "*) echo 0 ;; *) echo 1 ;; esac > "$T/st/$1.own"
	done
	# recalcule les /sys/.../ro
	FAKE_SYS=$T/sys FAKE_ST=$T/st FAKE_LOG=/dev/null "$B/blockdev" --getro "$T/dev/sda" >/dev/null
	for f in "$T"/st/*.own; do x=${f##*/}; x=${x%.own}; FAKE_SYS=$T/sys FAKE_ST=$T/st FAKE_LOG=/dev/null "$B/blockdev" --getro "$T/dev/$x" > "$T/sys/class/block/$x/ro"; done
}
run() {	# run MODE : lance zufs-b1lte, garde code et sortie
	OUT=$(PATH=$B:$PATH FAKE_SYS=$T/sys FAKE_ST=$T/st FAKE_LOG=$T/log \
		ZUFS_SYS=$T/sys ZUFS_DEV=$T/dev ZUFS_RUN=$T/run ZUFS_HOTPLUG=$T/hotplug \
		ZUFS_MOUNTS=$T/mounts ZUFS_BB=$B/busybox ZUFS_KMSG=$T/kmsg $SH "$Z" "$@" 2>&1); CODE=$?
}
ro() { FAKE_SYS=$T/sys FAKE_ST=$T/st "$B/blockdev" --getro "$T/dev/$1"; }
state() { for x in sda sda1 sda25 sda31 sdb sdb1; do printf '%s=%s ' $x "$(ro $x)"; done; }
ALLRO="sda=1 sda1=1 sda25=1 sda31=1 sdb=1 sdb1=1 "
ROOTRW="sda=0 sda1=1 sda25=1 sda31=0 sdb=1 sdb1=1 "
expect() {	# cas code état exceptions
	s=$(state)
	if [ "$CODE" = "$2" ] && [ "$s" = "$3" ]; then
		if [ "$4" = - ] && [ ! -e "$T/run/zufs.rw" ]; then ok "$1 (code $CODE, $s, pas d'exception)"
		elif [ "$4" != - ] && [ "$(cat "$T/run/zufs.rw" 2>/dev/null)" = "$4" ]; then ok "$1 (code $CODE, $s, exceptions « $4 »)"
		else ko "$1 : exceptions [$(cat "$T/run/zufs.rw" 2>/dev/null)]"; fi
	else
		ko "$1 : code $CODE, état $s ; sortie : $OUT"
	fi
}
dup() { printf 'DEVNAME=sdb1\nPARTNAME=userdata\n' > "$T/sys/class/block/sdb1/uevent"; }

echo "mode root (initramfs)"
mk; run root; expect "a normal" 0 "$ROOTRW" "sda sda31"
echo "$OUT" | grep -q "sda31 (userdata, $USIZE octets) et son disque sda ecrivables" && ok "a message" || ko "a message [$OUT]"
mk; dup; run root; expect "b deux userdata" 1 "$ALLRO" -
mk; FAKE_SIZE64=119126618112; export FAKE_SIZE64; run root; unset FAKE_SIZE64; expect "c mauvaise taille" 1 "$ALLRO" -
mk; printf 'DEVNAME=sda31\nPARTNAME=data\n' > "$T/sys/class/block/sda31/uevent"; run root; expect "d userdata absente" 1 "$ALLRO" -
mk; FAKE_REFUSE_RW=sda; export FAKE_REFUSE_RW; run root; unset FAKE_REFUSE_RW; expect "e disque refuse setrw" 1 "$ALLRO" -
RWSTART="sdb sdb1" mk; FAKE_REFUSE="sdb sdb1"; export FAKE_REFUSE; run root; unset FAKE_REFUSE
expect "f sdb et sdb1 restent rw (refusent setro)" 1 "sda=1 sda1=1 sda25=1 sda31=1 sdb=0 sdb1=0 " -
grep -q "^setrw" "$T/log" && ko "f setrw tenté" || ok "f aucun setrw"
mk; : > "$T/hotplug"; run root; expect "g protection hotplug absente" 1 "$ALLRO" -

echo "hotplug (zufs block)"
mk; run root
for x in sda sda31 sda25; do echo 0 > "$T/st/$x.own"; done	# comme un disque qui (ré)apparaît
for x in sda sda31 sda25; do
	PATH=$B:$PATH FAKE_SYS=$T/sys FAKE_ST=$T/st FAKE_LOG=$T/log ZUFS_DEV=$T/dev ZUFS_RUN=$T/run ZUFS_BB=$B/busybox \
		ACTION=add DEVNAME=$x $SH "$Z" block
done
[ "$(ro sda)$(ro sda31)$(ro sda25)" = 001 ] && ok "h exceptions respectées (sda, sda31 rw ; sda25 ro)" || ko "h $(state)"
rm -f "$T/run/zufs.rw"
for x in sda sda31; do
	PATH=$B:$PATH FAKE_SYS=$T/sys FAKE_ST=$T/st FAKE_LOG=$T/log ZUFS_DEV=$T/dev ZUFS_RUN=$T/run ZUFS_BB=$B/busybox \
		ACTION=add DEVNAME=$x $SH "$Z" block
done
[ "$(ro sda)$(ro sda31)" = 11 ] && ok "i sans exceptions : sda, sda31 ro" || ko "i $(state)"

echo "mode lock (racine)"
mk; run root; run lock; expect "j normal" 0 "$ALLRO" -
echo "$OUT" | grep -q "verrou en place" && ok "j message" || ko "j message [$OUT]"
mk; run root; dup; run lock; expect "k deux userdata" 1 "$ALLRO" -
mk; run root; FAKE_SIZE64=1; export FAKE_SIZE64; run lock; unset FAKE_SIZE64; expect "l mauvaise taille" 1 "$ALLRO" -
mk; run root; printf 'DEVNAME=sda31\n' > "$T/sys/class/block/sda31/uevent"; run lock; expect "m userdata absente" 1 "$ALLRO" -
mk; run root; FAKE_REFUSE=sda; export FAKE_REFUSE; run lock; unset FAKE_REFUSE
expect "n disque refuse setro" 1 "sda=0 sda1=1 sda25=1 sda31=1 sdb=1 sdb1=1 " -
mk; run root; echo 0 > "$T/st/sdb.own"; echo 0 > "$T/st/sdb1.own"; FAKE_REFUSE="sdb sdb1"; export FAKE_REFUSE; run lock; unset FAKE_REFUSE
expect "o sdb et sdb1 restent rw" 1 "sda=1 sda1=1 sda25=1 sda31=1 sdb=0 sdb1=0 " -
mk; run root; : > "$T/hotplug"; run lock; expect "p protection remise" 0 "$ALLRO" -
[ "$(cat "$T/hotplug")" = /bin/zufs ] && ok "p hotplug = /bin/zufs" || ko "p hotplug [$(cat "$T/hotplug")]"

echo "mode flash et flashok (zflash, étape 8)"
mk; run flash; expect "r flash normal" 0 "$ROOTRW" "sda sda31"
run flashok; [ $CODE = 0 ] && [ "$(echo "$OUT" | tail -n 1)" = "ZUFS_TARGET=$T/dev/sda31" ] &&
	ok "r flashok : ZUFS_TARGET=.../sda31" || ko "r flashok code $CODE : $OUT"
mk; echo "$T/dev/sda25 /mnt erofs ro 0 0" >> "$T/mounts"; run flash
expect "s flash refuse si une partition de l'UFS est montee" 1 "$ALLRO" -
mk; run flashok; [ $CODE = 1 ] && ! echo "$OUT" | grep -q ZUFS_TARGET && ok "t flashok sans zufs flash : code 1" || ko "t code $CODE : $OUT"
mk; run flash; echo 0 > "$T/st/sdb.own"; echo 0 > "$T/st/sdb1.own"
FAKE_SYS=$T/sys FAKE_ST=$T/st FAKE_LOG=/dev/null "$B/blockdev" --getro "$T/dev/sdb" >/dev/null; run flashok
[ $CODE = 1 ] && ! echo "$OUT" | grep -q ZUFS_TARGET && ok "u flashok avec sdb et sdb1 devenus rw : code 1" || ko "u code $CODE : $OUT"
mk; run flash; dup; run flashok
[ $CODE = 1 ] && ! echo "$OUT" | grep -q ZUFS_TARGET && ok "v flashok avec deux userdata : code 1" || ko "v code $CODE : $OUT"

echo "mode system et systemok (recovery, zflash ecrire-system, 2026-12-12)"
SYSRW="sda=0 sda1=1 sda25=0 sda31=1 sdb=1 sdb1=1 "
mk; run system; expect "w system normal : system et son disque, userdata reste en lecture seule" 0 "$SYSRW" "sda sda25"
echo "$OUT" | grep -q "sda25 (system, 5976883200 octets) et son disque sda ecrivables" && ok "w message" || ko "w message [$OUT]"
run systemok; [ $CODE = 0 ] && [ "$(echo "$OUT" | tail -n 1)" = "ZUFS_TARGET=$T/dev/sda25" ] &&
	ok "w systemok : ZUFS_TARGET=.../sda25" || ko "w systemok code $CODE : $OUT"
run flashok; [ $CODE = 1 ] && ! echo "$OUT" | grep -q ZUFS_TARGET && ok "x flashok apres zufs system : code 1 (pas la meme partition)" || ko "x code $CODE : $OUT"
mk; run flash; run systemok; [ $CODE = 1 ] && ! echo "$OUT" | grep -q ZUFS_TARGET && ok "x systemok apres zufs flash : code 1" || ko "x code $CODE : $OUT"
mk; echo 11673608 > "$T/sys/class/block/sda25/size"; run system; expect "y system de mauvaise taille" 1 "$ALLRO" -
mk; printf 'DEVNAME=sdb1\nPARTNAME=system\n' > "$T/sys/class/block/sdb1/uevent"; run system; expect "y deux system" 1 "$ALLRO" -
mk; printf 'DEVNAME=sda25\nPARTNAME=vendor\n' > "$T/sys/class/block/sda25/uevent"; run system; expect "y system absente" 1 "$ALLRO" -
mk; echo "$T/dev/sda31 /mnt ext4 rw 0 0" >> "$T/mounts"; run system; expect "y system refuse si une partition de l'UFS est montee" 1 "$ALLRO" -
mk; run system; run ro; expect "z zufs ro apres system : tout en lecture seule" 0 "$ALLRO" -

echo "journal du noyau (recovery 1.2) : flashok et systemok muets quand tout est conforme"
kl() { wc -l < "$T/kmsg" 2>/dev/null || echo 0; }
mk; run flash; n=$(kl)
[ "$n" -ge 1 ] && ok "k1 zufs flash ecrit au journal du noyau ($n lignes)" || ko "k1 flash : rien au journal du noyau"
i=0; while [ $i -lt 40 ]; do run flashok; [ $CODE = 0 ] || break; i=$((i + 1)); done
[ $i = 40 ] && [ "$(kl)" = "$n" ] && ok "k2 40 flashok conformes : aucune ligne de plus au journal du noyau" || ko "k2 $i flashok, journal $n -> $(kl) : $(tail -n 2 "$T/kmsg")"
[ "$OUT" = "ZUFS_TARGET=$T/dev/sda31" ] && ok "k3 flashok conforme : seulement ZUFS_TARGET sur sa sortie" || ko "k3 sortie : $OUT"
echo 0 > "$T/st/sdb.own"; echo 0 > "$T/st/sdb1.own"; FAKE_SYS=$T/sys FAKE_ST=$T/st FAKE_LOG=/dev/null "$B/blockdev" --getro "$T/dev/sdb" >/dev/null
run flashok; [ $CODE = 1 ] && [ "$(kl)" -gt "$n" ] && grep -q "sdb" "$T/kmsg" && ok "k4 flashok en alerte (sdb rw) : l'alerte va au journal du noyau" || ko "k4 code $CODE, journal $n -> $(kl)"
mk; run system; n=$(kl)
i=0; while [ $i -lt 40 ]; do run systemok; [ $CODE = 0 ] || break; i=$((i + 1)); done
[ $i = 40 ] && [ "$n" -ge 1 ] && [ "$(kl)" = "$n" ] && ok "k5 40 systemok conformes : aucune ligne de plus ($n lignes de zufs system)" || ko "k5 $i systemok, journal $n -> $(kl)"
run flashok; [ $CODE = 1 ] && [ "$(kl)" -gt "$n" ] && ok "k6 flashok apres zufs system (refus) : au journal du noyau" || ko "k6 code $CODE, journal $n -> $(kl)"
grep -q "zboot| zufs:" "$T/kmsg" && ok "k7 lignes du journal du noyau marquees « zboot| zufs: »" || ko "k7 $(head -n 1 "$T/kmsg")"

echo "lock : d'où vient / (forme à une partition, forme B)"
mk; echo "$T/dev/sda31 / ext4 rw,relatime 0 0" > "$T/mounts"; run root; run lock
[ $CODE = 0 ] && echo "$OUT" | grep -q "/ est monte depuis $T/dev/sda31 (userdata" && ! echo "$OUT" | grep -q remarque &&
	ok "f1 / sur userdata : forme à une partition" || ko "f1 code $CODE : $OUT"
mk; printf '%s
' "rootfs / rootfs rw 0 0" "$T/dev/sda25 / erofs ro,relatime 0 0" "$T/dev/sda31 /run/ztos/donnees ext4 rw,relatime 0 0" > "$T/mounts"
run root; run lock
[ $CODE = 0 ] && echo "$OUT" | grep -q "/ est monte depuis $T/dev/sda25 (system, lecture seule) ; donnees sur $T/dev/sda31 (userdata)" &&
	! echo "$OUT" | grep -q "n'est pas monte" && ! echo "$OUT" | grep -q remarque &&
	ok "f2 forme B : / sur system, données sur userdata, pas de « remarque »" || ko "f2 code $CODE : $OUT"
mk; printf '%s
' "$T/dev/sda25 / erofs ro 0 0" > "$T/mounts"; run root; run lock
[ $CODE = 0 ] && echo "$OUT" | grep -q "remarque : / est monte depuis $T/dev/sda25, ni userdata" && ok "f3 / sur system sans userdata montée : remarque" || ko "f3 code $CODE : $OUT"
mk; printf '%s
' "/dev/root / ext4 rw 0 0" > "$T/mounts"; run root; run lock
[ $CODE = 0 ] && echo "$OUT" | grep -q "remarque : / est monte depuis /dev/root" && ok "f4 / ailleurs : remarque, verrou en place quand même" || ko "f4 code $CODE : $OUT"
expect "f4 tout en lecture seule" 0 "$ALLRO" -

echo "divers"
mk; run rootrw; [ $CODE = 2 ] && [ ! -s "$T/log" ] && ok "q mode inconnu : code 2, rien fait" || ko "q code $CODE"

echo
if [ $FAIL = 0 ]; then echo "TOUT OK"; else echo "ECHECS"; exit 1; fi

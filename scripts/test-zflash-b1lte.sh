#!/bin/bash
# Test à vide de l'écriture de USERDATA (étape 8, 2026-11-22), dans WSL,
# SANS root et sans aucun disque :
#   - téléphone : kernel/beyond1lte/zflash-b1lte.sh sous dash, avec le VRAI
#     zufs-b1lte.sh (modes flash, flashok, ro) sur un faux /sys et un faux /dev
#     (fichiers), un faux blockdev qui applique la règle du noyau 7.1 (comme
#     scripts/test-zufs-b1lte.sh), et le VRAI nc de busybox arm64 (qemu) ;
#   - PC : scripts/flash-userdata.sh, avec un faux nc (le vrai nc d'Ubuntu,
#     enveloppé pour couper la liaison ou abîmer une tranche), sur 127.0.0.1.
# Tranches de 1 Mio au lieu de 256 (ZFLASH_SLICE_MB) ; image : ext4 ZR_ARCH
# de 8 Mio rempli de fichiers aléatoires. La « partition » userdata
# (faux /dev/sda31) : 8 Mio aléatoires avec le superbloc d'un ancien ext4
# « OLDFS » en tête.
#
#   A transfert normal            B tranche abîmée en route, renvoyée
#   C coupure au milieu, reprise  D coupure juste avant la tranche 0
#   E mauvaise taille de userdata F deux userdata
#   G au-delà de la partition, et ordre imposé par le téléphone
#   H chemin /dev/sda refusé      I mode ram refusé (des sd* existent)
#   J sans argument, ou mot inconnu : usage, code 2, rien fait
#   K envoi tronqué au milieu d'une tranche (comme un Ctrl+C du PC) : la fin
#     du PC lit la réponse en attente, END est reçu, zflash s'arrête seul
# DISCARD (--effacer-tout, 2026-11-23, docs/procedures/zflash-effacement.md) : faux
# blkdiscard (règles du noyau 7.1 : refus en lecture seule, plage dans la
# partition, alignement ; « trou » dans le fichier, comme loop), userdata
# CREUSE de la vraie taille (119 126 622 208 octets, 14 morceaux de 8 Gio),
# des données aléatoires au début et au milieu de chaque morceau et à la fin :
#   L installation neuve effacée     M refus silencieux en route (le noyau
#   N blkdiscard en échec              dit succès) : la relecture l'attrape,
#   O reprise : DISCARD refusé         puis relance réussie
#   P ordre imposé par le téléphone  Q cible changée en route (sda25, sda)
#   R (2026-11-24, côté PC) : refus immédiat de DISCARD, liaison de réponse
#     tenue ouverte par le téléphone : le PC affiche le refus et s'arrête
# Après chaque cas : tous les sd* en lecture seule, plus d'exception.
set -u
cd "$(dirname "$0")/.."
REPO=$PWD
ZF=$REPO/kernel/beyond1lte/zflash-b1lte.sh
ZU=$REPO/kernel/beyond1lte/zufs-b1lte.sh
PCS=$REPO/scripts/flash-userdata.sh
BB=${BB:-$HOME/src/b1-build/busybox-arm64}
[ -x "$BB" ] || { echo "busybox arm64 absent : $BB" >&2; exit 2; }
T=$(mktemp -d)
PP=
cleanup() { [ -n "$PP" ] && kill "$PP" 2>/dev/null; pkill -f "$T/" 2>/dev/null; rm -rf "${T:?}"; }
trap cleanup EXIT
FAIL=0
ok() { echo "  ok  $*"; }
ko() { echo "  KO  $*"; FAIL=1; }

B=$T/bin; mkdir -p "$B"
# faux blockdev : celui de test-zufs-b1lte.sh
cat > "$B/blockdev" <<'EOF'
#!/bin/sh
SB=$FAKE_SYS/class/block
n=${2##*/}
[ -e "$FAKE_ST/$n.own" ] || exit 1
eff() { k=${1%%[0-9]*}; o=$(cat "$FAKE_ST/$1.own"); [ "$k" != "$1" ] && [ "$(cat "$FAKE_ST/$k.own")" = 1 ] && o=1; echo $o; }
case $1 in
--setro) echo 1 > "$FAKE_ST/$n.own" ;;
--setrw) echo 0 > "$FAKE_ST/$n.own" ;;
--getro) eff "$n" ;;
--getsize64) if [ "$n" = sda31 ] && [ -n "${FAKE_SIZE64:-}" ]; then echo "$FAKE_SIZE64"; else echo $(( $(cat "$SB/$n/size") * 512 )); fi ;;
*) exit 1 ;;
esac
for f in "$FAKE_ST"/*.own; do x=${f##*/}; x=${x%.own}; eff "$x" > "$SB/$x/ro"; done
EOF
# faux blkdiscard (syntaxe de busybox : -o OFS -l LEN DEVICE) : chaque appel
# noté dans $FAKE_NET/discard.log ; règles de blk_ioctl_discard (7.1) :
# EPERM en lecture seule, EINVAL hors de la partition ou non aligné. Puis un
# trou dans le fichier (fallocate --punch-hole, comme loop). DISCARD_FAIL=k :
# le k-ième appel échoue (EIO) ; DISCARD_SILENT=k : le k-ième rend 0 sans
# rien effacer (l'UFS refuse en route, le noyau dit succès)
cat > "$B/blkdiscard" <<'EOF'
#!/bin/sh
echo "$*" >> "$FAKE_NET/discard.log"
[ $# = 5 ] && [ "$1" = -o ] && [ "$3" = -l ] || { echo "blkdiscard: usage" >&2; exit 1; }
o=$2 l=$4 d=$5
[ "$(blockdev --getro "$d")" = 0 ] || { echo "blkdiscard: BLKDISCARD: Operation not permitted" >&2; exit 1; }
sz=$(blockdev --getsize64 "$d") || exit 1
[ $((o % 512)) = 0 ] && [ $((l % 512)) = 0 ] && [ $((o + l)) -le "$sz" ] ||
	{ echo "blkdiscard: BLKDISCARD: Invalid argument" >&2; exit 1; }
k=$(( $(cat "$FAKE_NET/nd" 2>/dev/null || echo 0) + 1 )); echo $k > "$FAKE_NET/nd"
[ "${DISCARD_FAIL:-0}" != $k ] || { echo "blkdiscard: BLKDISCARD: Input/output error" >&2; exit 1; }
[ "${DISCARD_SILENT:-0}" != $k ] || exit 0
fallocate --punch-hole --keep-size -o "$o" -l "$l" "$d"
EOF
# faux nc du PC : le vrai nc d'Ubuntu, sauf coupure (CUT_AFTER_WRITES=k :
# plus rien ne passe après k envois de tranche ; CUT_BEFORE_W0=1 : plus rien
# ne passe à partir de l'envoi de la tranche 0) ou tranche abîmée
# (CORRUPT_WRITE=k : le k-ième envoi de tranche a 4 octets changés ;
# TRUNC_WRITE=k : le k-ième envoi s'arrête après 100 000 octets)
cat > "$B/pcnc" <<'EOF'
#!/bin/bash
S=$FAKE_NET
[ -e "$S/cut" ] && exit 1
[ "$1" = -N ] || exec nc "$@"
cat > "$S/cur"
h=$(head -n 1 "$S/cur")
case $h in
"ZFLASH1 WRITE "*)
	n=$(( $(cat "$S/nw" 2>/dev/null || echo 0) + 1 )); echo $n > "$S/nw"
	case $h in "ZFLASH1 WRITE 0 "*) [ -z "${CUT_BEFORE_W0:-}" ] || { touch "$S/cut"; exit 1; } ;; esac
	if [ -n "${CUT_AFTER_WRITES:-}" ] && [ $n -gt "$CUT_AFTER_WRITES" ]; then touch "$S/cut"; exit 1; fi
	if [ "${TRUNC_WRITE:-0}" = $n ]; then head -c 100000 "$S/cur" | nc -N "$2" "$3"; exit 1; fi
	if [ "${CORRUPT_WRITE:-0}" = $n ]; then
		printf '\377\000\377\000' | dd of="$S/cur" bs=1 seek=$(( ${#h} + 1 + 40 )) conv=notrunc status=none
	fi ;;
esac
exec nc "$@" < "$S/cur"
EOF
# zufs sous dash, avec le faux téléphone ; zufs-sda : flashok donne /dev/sda
cat > "$B/zufs" <<EOF
#!/bin/sh
exec dash "$ZU" "\$@"
EOF
cat > "$B/zufs-sda" <<EOF
#!/bin/sh
o=\$(dash "$ZU" "\$@"); c=\$?
[ "\$1" = flashok ] && [ \$c = 0 ] && { echo "ZUFS_TARGET=$T/dev/sda"; exit 0; }
echo "\$o"; exit \$c
EOF
# zufs-later : flashok donne ZL_TARGET à partir du 3e appel (1 : démarrage
# de zflash ; 2 : relecture de la tranche 0 par DISCARD ; 3 : juste avant le
# premier blkdiscard)
cat > "$B/zufs-later" <<EOF
#!/bin/sh
o=\$(dash "$ZU" "\$@"); c=\$?
if [ "\$1" = flashok ] && [ \$c = 0 ]; then
	n=\$(( \$(cat "\$FAKE_NET/nf" 2>/dev/null || echo 0) + 1 )); echo \$n > "\$FAKE_NET/nf"
	[ \$n -lt 3 ] || { echo "ZUFS_TARGET=\$ZL_TARGET"; exit 0; }
fi
echo "\$o"; exit \$c
EOF
chmod 755 "$B"/*

# l'image : ext4 ZR_ARCH de 8 Mio, des fichiers aléatoires dedans
mkdir -p "$T/pop"
for k in 1 2 3; do head -c 800000 /dev/urandom > "$T/pop/f$k"; done	# 8 Mio dont 4 de journal
truncate -s 8M "$T/img"
mke2fs -q -F -t ext4 -b 4096 -L ZR_ARCH -d "$T/pop" "$T/img" >/dev/null 2>&1 || { echo "mke2fs" >&2; exit 2; }
truncate -s 8M "$T/old"
mke2fs -q -F -t ext4 -b 4096 -L OLDFS "$T/old" >/dev/null 2>&1
N=8
ISHA=$(sha256sum < "$T/img" | cut -d' ' -f1)

mk() {	# faux téléphone (comme test-zufs-b1lte.sh) ; sda31 commence par OLDFS
	rm -rf "${T:?}/sys" "${T:?}/dev" "${T:?}/st" "${T:?}/run" "${T:?}/net"
	mkdir -p "$T/sys/bus/platform/devices/13d60000.ufs/driver" "$T/dev" "$T/st" "$T/run" "$T/net"
	echo /bin/zufs > "$T/hotplug"
	: > "$T/mounts"
	for e in "sda - 249888768" "sda1 efs 40960" "sda25 system 11673600" "sda31 userdata 232669184" \
			"sdb - 2048" "sdb1 bootloader 1024"; do
		set -- $e
		b=$T/sys/class/block/$1; mkdir -p "$b"
		{ echo "DEVNAME=$1"; [ "$2" = - ] || echo "PARTNAME=$2"; } > "$b/uevent"
		echo "$3" > "$b/size"
		k=${1%%[0-9]*}
		[ "$k" = "$1" ] || { echo 1 > "$b/partition"; mkdir -p "$T/sys/class/block/$k/$1"; }
		: > "$T/dev/$1"
		echo 1 > "$T/st/$1.own"
	done
	head -c 65536 /dev/urandom > "$T/dev/sda"	# le disque : ne doit jamais changer
	# données aléatoires (toutes les tranches diffèrent de l'image), avec en tête
	# le premier Mio de l'ancien ext4 OLDFS (superbloc reconnaissable)
	head -c 8388608 /dev/urandom > "$T/dev/sda31"
	dd if="$T/old" of="$T/dev/sda31" bs=1M count=1 conv=notrunc status=none
	FAKE_SYS=$T/sys FAKE_ST=$T/st "$B/blockdev" --getro "$T/dev/sda" >/dev/null
	DSHA=$(sha256sum < "$T/dev/sda" | cut -d' ' -f1)
	USHA=$(sha256sum < "$T/dev/sda31" | cut -d' ' -f1)
}
export FAKE_SYS FAKE_ST
envs() {
	export PATH=$B:$PATH FAKE_SYS=$T/sys FAKE_ST=$T/st FAKE_NET=$T/net \
		ZUFS_SYS=$T/sys ZUFS_DEV=$T/dev ZUFS_RUN=$T/run ZUFS_HOTPLUG=$T/hotplug \
		ZUFS_MOUNTS=$T/mounts ZUFS_BB=$B/busybox
}
phone() {	# phone PORT [mode] : zflash en arrière-plan
	( envs; ZFLASH_NC="$BB nc" ZFLASH_ZUFS=${ZUFSCMD:-$B/zufs} ZFLASH_RUN=$T/run ZFLASH_DEV=$T/dev \
		ZFLASH_SYS=$T/sys ZFLASH_PORT=$1 ZFLASH_SLICE_MB=1 exec dash "$ZF" ${2:-ecrire-userdata} ) > "$T/phone.log" 2>&1 &
	PP=$!
}
phone_wait() {	# attend la fin de zflash (au plus $1 s), sinon l'interrompt
	local i=0
	while kill -0 "$PP" 2>/dev/null && [ $i -lt $(( $1 * 10 )) ]; do sleep 0.1; i=$((i + 1)); done
	if kill -0 "$PP" 2>/dev/null; then	# comme Ctrl-C sur la console
		kill -TERM "$PP"; sleep 0.3; pkill -TERM -P "$PP" 2>/dev/null
	fi
	wait "$PP"; PC_PHONE=$?; PP=
}
pc() {	# pc PORT [--effacer-tout] : flash-userdata.sh
	PCOUT=$( envs; ZFLASH_NC=$B/pcnc ZFLASH_HOST=127.0.0.1 ZFLASH_PORT=$1 ZFLASH_SLICE_MB=1 \
		ZFLASH_TRIES=40 ZFLASH_WAIT=0.2 ZFLASH_REPLY_TRIES=400 bash "$PCS" "${@:2}" "$T/img" 2>&1 ); PCC=$?
}
raw() {	# raw PORT LIGNE : une demande à la main, affiche la réponse
	local t=0 r=
	until printf 'ZFLASH1 %s\n' "$2" | nc -N 127.0.0.1 "$1" 2>/dev/null; do t=$((t+1)); [ $t -lt 50 ] || return 1; sleep 0.2; done
	until r=$(nc -d 127.0.0.1 $(($1 + 1)) 2>/dev/null) && [ -n "$r" ]; do sleep 0.2; done
	echo "$r"
}
ro() { FAKE_SYS=$T/sys FAKE_ST=$T/st "$B/blockdev" --getro "$T/dev/$1"; }
locked() {	# tous les sd* en lecture seule, plus d'exception, disque intact
	local s="" x
	for x in sda sda1 sda25 sda31 sdb sdb1; do s="$s$(ro $x)"; done
	[ "$s" = 111111 ] && [ ! -e "$T/run/zufs.rw" ] && [ ! -e "$T/run/zflash" ] &&
		[ "$(sha256sum < "$T/dev/sda" | cut -d' ' -f1)" = "$DSHA" ] && ok "$1 verrou remis, /dev/sda intact" ||
		ko "$1 apres : ro=$s, exceptions [$(cat "$T/run/zufs.rw" 2>/dev/null)], sda $(sha256sum < "$T/dev/sda" | cut -c1-8)"
}
head8() { head -c 8388608 "$T/dev/sda31" | sha256sum | cut -d' ' -f1; }
same_but0() {	# tranches 1..7 identiques à l'image
	[ "$(tail -c +1048577 "$T/dev/sda31" | head -c 7340032 | sha256sum)" = "$(tail -c +1048577 "$T/img" | sha256sum)" ]
}
nofs() { ! blkid -p "$T/dev/sda31" >/dev/null 2>&1 && ! dumpe2fs -h "$T/dev/sda31" >/dev/null 2>&1; }

echo "A transfert normal"
mk; [ "$(blkid -p -o value -s LABEL "$T/dev/sda31")" = OLDFS ] && ok "A au depart, userdata porte l'ancien ext4 OLDFS" || ko "A pas d'OLDFS au depart"
phone 56010; pc 56010; phone_wait 20
[ $PCC = 0 ] && echo "$PCOUT" | grep -q FLASH_USERDATA_OK && [ $PC_PHONE = 0 ] && ok "A PC et zflash : succes" || ko "A PC $PCC zflash $PC_PHONE : $PCOUT"
[ "$(head8)" = "$ISHA" ] && ok "A 8 Mio de userdata = l'image" || ko "A contenu different"
[ "$(blkid -p -o value -s LABEL "$T/dev/sda31")" = ZR_ARCH ] && ok "A blkid : ZR_ARCH" || ko "A etiquette"
echo "$PCOUT" | sed 's/^/      | /' | head -14
grep -o "zflash: [A-Z0-9]* [0-9]* -> .*" "$T/phone.log" | awk '{print $2}' | tr '\n' ' ' | sed 's/^/      | ordre des demandes : /'; echo
[ "$(grep -o '^zflash: WRITE [0-9]*' "$T/phone.log" | tail -n 1)" = "zflash: WRITE 0" ] && ok "A la tranche 0 est ecrite en dernier" || ko "A ordre"
locked A

echo "B tranche abimee en route, renvoyee"
mk; phone 56020; CORRUPT_WRITE=2 pc 56020; phone_wait 20
echo "$PCOUT" | grep -q "essai 1 : BAD" && ok "B tranche refusee par le telephone : $(echo "$PCOUT" | grep 'essai 1')" || ko "B pas de BAD : $PCOUT"
grep -q "abimee en route" "$T/phone.log" && ok "B zflash : rien ecrit pour la tranche abimee" || ko "B journal"
[ $PCC = 0 ] && [ "$(head8)" = "$ISHA" ] && ok "B renvoyee, image correcte a la fin" || ko "B PC $PCC"
locked B

echo "C coupure au milieu, puis reprise"
mk; phone 56030; CUT_AFTER_WRITES=3 pc 56030; phone_wait 3
[ $PCC != 0 ] && [ $PC_PHONE != 0 ] && ok "C coupure : PC code $PCC, zflash interrompu (code $PC_PHONE)" || ko "C PC $PCC zflash $PC_PHONE"
[ "$(echo "$PCOUT" | grep -c "ecrite et relue")" = 3 ] && ok "C avant la coupure : 3 tranches ecrites et relues" || ko "C avant la coupure : $PCOUT"
nofs && ok "C apres la coupure : aucun systeme de fichiers reconnaissable (blkid, dumpe2fs)" || ko "C un systeme de fichiers reste : $(blkid -p "$T/dev/sda31")"
locked "C (coupure)"
rm -f "$T/net/cut" "$T/net/nw"
# attendu : les tranches 1..7 encore différentes de l'image, plus la tranche 0
exp=1; for ((i = 1; i < 8; i++)); do
	[ "$(dd if="$T/dev/sda31" bs=1M skip=$i count=1 status=none | sha256sum)" = "$(dd if="$T/img" bs=1M skip=$i count=1 status=none | sha256sum)" ] || exp=$((exp + 1))
done
phone 56040; pc 56040; phone_wait 20
w=$(echo "$PCOUT" | grep -c "ecrite et relue")
echo "$PCOUT" | grep "a ecrire" | sed 's/^/      | /'
[ $PCC = 0 ] && [ "$(head8)" = "$ISHA" ] && ok "C reprise : image correcte" || ko "C reprise PC $PCC : $PCOUT"
[ "$w" = "$exp" ] && [ "$exp" -lt 8 ] && ok "C reprise : $w tranches envoyees, celles deja identiques sautees" || ko "C reprise : $w tranches envoyees, $exp attendues"
locked "C (reprise)"

echo "D coupure juste avant la tranche 0"
mk; phone 56050; CUT_BEFORE_W0=1 pc 56050; phone_wait 3
[ $PCC != 0 ] && ok "D PC arrete (code $PCC)" || ko "D PC $PCC"
same_but0 && ok "D tranches 1..7 = l'image" || ko "D tranches 1..7"
[ "$(head -c 1048576 "$T/dev/sda31" | tr -d '\000' | wc -c)" = 0 ] && ok "D tranche 0 : que des zeros" || ko "D tranche 0 pas a zero"
nofs && ok "D aucun superbloc valide (blkid -p : rien ; dumpe2fs -h : echec)" || ko "D $(blkid -p "$T/dev/sda31")"
locked D

echo "E mauvaise taille de userdata"
mk; ( export FAKE_SIZE64=119126618112; phone 56060; sleep 0.1; wait $PP ); PP=; sleep 0.1
grep -q "zufs flash a echoue" "$T/phone.log" && [ "$(sha256sum < "$T/dev/sda31" | cut -d' ' -f1)" = "$USHA" ] &&
	ok "E refus au demarrage, userdata intacte : $(grep -o 'ALERTE.*taille[^;]*\|ALERTE : sda31 fait[^,]*' "$T/phone.log" | head -n 1)" || ko "E $(cat "$T/phone.log")"
locked E

echo "F deux userdata"
mk; printf 'DEVNAME=sdb1\nPARTNAME=userdata\n' > "$T/sys/class/block/sdb1/uevent"; phone 56070; phone_wait 5
grep -q "2 partitions PARTNAME=userdata" "$T/phone.log" && grep -q "zufs flash a echoue" "$T/phone.log" &&
	[ "$(sha256sum < "$T/dev/sda31" | cut -d' ' -f1)" = "$USHA" ] && ok "F refus : 2 partitions userdata, rien ecrit" || ko "F $(cat "$T/phone.log")"
locked F

echo "G au-dela de la partition, ordre impose par le telephone"
mk; phone 56080
r=$(raw 56080 "MANIFEST $((119126622208 + 1048576)) 113609 1"); case $r in "ERR image plus grande"*) ok "G image plus grande que la partition : $r" ;; *) ko "G $r" ;; esac
r=$(raw 56080 "MANIFEST 8388608 8 256"); case $r in "ERR tranche de 256"*) ok "G taille de tranche differente : $r" ;; *) ko "G $r" ;; esac
printf 'ZFLASH1 MANIFEST 8388608 8 1\n' > "$T/mreq"
for ((i = 0; i < 8; i++)); do echo "$i $(dd if="$T/img" bs=1M skip=$i count=1 status=none | sha256sum | cut -d' ' -f1)"; done >> "$T/mreq"
until nc -N 127.0.0.1 56080 < "$T/mreq" 2>/dev/null; do sleep 0.2; done
until r=$(nc -d 127.0.0.1 56081 2>/dev/null) && [ -n "$r" ]; do sleep 0.2; done
case $r in OK*) ok "G manifeste valide accepte" ;; *) ko "G $r" ;; esac
S1=$(sed -n 's/^1 //p' "$T/mreq")
r=$(raw 56080 "WRITE 8 $S1"); case $r in "ERR tranche '8' hors"*) ok "G tranche 8 (au-dela de l'image) : $r" ;; *) ko "G $r" ;; esac
r=$(raw 56080 "HASH 999999999"); case $r in ERR*) ok "G HASH hors limites : $r" ;; *) ko "G $r" ;; esac
r=$(raw 56080 "WRITE 1 $S1"); case $r in "ERR tranche 1 refusee : tranche 0 pas a zero"*) ok "G tranche 1 avant WIPE0 : $r" ;; *) ko "G $r" ;; esac
S0=$(sed -n 's/^0 //p' "$T/mreq")
r=$(raw 56080 "WRITE 0 $S0"); case $r in "ERR tranche 0 refusee"*) ok "G tranche 0 avant les autres : $r" ;; *) ko "G $r" ;; esac
r=$(raw 56080 "WRITE 3 $(printf "%064d" 0)"); case $r in "ERR tranche 3 : sha differente"*) ok "G sha differente du manifeste : $r" ;; *) ko "G $r" ;; esac
r=$(raw 56080 "END"); phone_wait 5
[ "$(sha256sum < "$T/dev/sda31" | cut -d' ' -f1)" = "$USHA" ] && ok "G rien n'a ete ecrit ($r)" || ko "G userdata modifiee"
locked G

echo "H chemin /dev/sda refuse"
mk; ZUFSCMD=$B/zufs-sda phone 56090; phone_wait 5
grep -q "chemin refuse : '$T/dev/sda'" "$T/phone.log" && [ $PC_PHONE != 0 ] && ok "H refus : $(grep -o 'chemin refuse.*' "$T/phone.log" | sed "s|$T||")" || ko "H $(cat "$T/phone.log")"
[ "$(sha256sum < "$T/dev/sda31" | cut -d' ' -f1)" = "$USHA" ] && ok "H rien ecrit" || ko "H userdata modifiee"
locked H

echo "I mode ram avec des sd* presents"
mk; phone 56100 ram; phone_wait 5
grep -q "mode ram REFUSE" "$T/phone.log" && [ $PC_PHONE != 0 ] && ok "I refus : $(grep -o 'dev/sd[a-z0-9]* existe.*' "$T/phone.log" | head -n 1)" || ko "I $(cat "$T/phone.log")"

echo "J sans argument, ou mot inconnu"
for a in "" ufs "ecrire-userdata x"; do
	mk; o=$( envs; ZFLASH_NC="$BB nc" ZFLASH_ZUFS=$B/zufs ZFLASH_RUN=$T/run ZFLASH_DEV=$T/dev ZFLASH_SYS=$T/sys \
		ZFLASH_SLICE_MB=1 dash "$ZF" $a 2>&1 ); c=$?
	[ $c = 2 ] && echo "$o" | grep -q "^usage : zflash ecrire-userdata" && [ ! -e "$T/run/zflash" ] && [ ! -e "$T/run/zflash.journal" ] &&
		[ "$(sha256sum < "$T/dev/sda31" | cut -d" " -f1)" = "$USHA" ] && ok "J zflash ${a:-(sans argument)} : code 2, usage, rien fait" || ko "J [$a] code $c : $o"
	locked "J [${a:-vide}]"
done

echo "K envoi tronque au milieu d'une tranche : END quand meme"
# le 2e envoi de tranche s'arrête après 100 000 octets : zflash répond BAD
# sur RPORT ; le PC, qui renvoie sur PORT, abandonne ; sa fin doit lire la
# réponse en attente puis faire accepter END (zflash s'arrête seul)
mk; phone 56110; TRUNC_WRITE=2 pc 56110; phone_wait 30
grep -q "END  -> END incomplet" "$T/phone.log" && [ $PC_PHONE = 1 ] &&
	ok "K zflash a recu END et s'est arrete seul (code $PC_PHONE)" || ko "K zflash $PC_PHONE : $(tail -n 4 "$T/phone.log")"
echo "$PCOUT" | grep -q "^END incomplet" && ok "K PC : reponse a END lue" || ko "K PC : $PCOUT"
[ "$(head -c 1048576 "$T/dev/sda31" | tr -d '\000' | wc -c)" = 0 ] && nofs && ok "K tranche 0 a zero, aucun systeme de fichiers" || ko "K tranche 0"
locked K

# --- DISCARD (--effacer-tout) ------------------------------------------------
PS=119126622208 PMB=113608	# userdata : octets, Mio (113 608 Mio exactement)
Z1=$(head -c 1048576 /dev/zero | sha256sum | cut -d' ' -f1)
mib() { dd if="$T/dev/sda31" bs=1M skip="$1" count=1 status=none | sha256sum | cut -d' ' -f1; }
mkbig() {	# mk, puis userdata creuse de la vraie taille, marquée
	mk
	truncate -s "$PS" "$T/dev/sda31"
	MARKS=
	for ((k = 0; k < 14; k++)); do
		for m in $((k * 8192)) $((k * 8192 + 4096)); do
			(( m < 8 )) && continue	# les 8 premiers Mio : déjà aléatoires
			head -c 1048576 /dev/urandom | dd of="$T/dev/sda31" bs=1M seek="$m" conv=notrunc status=none
			MARKS="$MARKS $m"
		done
	done
	head -c 1048576 /dev/urandom | dd of="$T/dev/sda31" bs=1M seek=$((PMB - 1)) conv=notrunc status=none
	MARKS="$MARKS $((PMB - 1))"
}
marks_zero() {	# marks_zero : nombre de marques encore non nulles
	local m n=0
	for m in $MARKS; do [ "$(mib "$m")" = "$Z1" ] || n=$((n + 1)); done
	echo $n
}
sendm() {	# sendm PORT : le manifeste de l'image, réponse affichée
	until nc -N 127.0.0.1 "$1" < "$T/mreq" 2>/dev/null; do sleep 0.2; done
	until r=$(nc -d 127.0.0.1 $(($1 + 1)) 2>/dev/null) && [ -n "$r" ]; do sleep 0.2; done
	echo "$r"
}
dlog() { cat "$T/net/discard.log" 2>/dev/null; }
phase_order() { grep -o "zflash: [A-Z0-9]* [0-9]* *-> " "$T/phone.log" | awk '{print $2}' | tr '\n' ' '; }

echo "L installation neuve avec --effacer-tout"
mkbig
[ "$(blkid -p -o value -s LABEL "$T/dev/sda31")" = OLDFS ] && [ "$(marks_zero)" = 28 ] &&
	ok "L au depart : OLDFS en tete, 28 marques aleatoires sur toute la partition" || ko "L depart : $(marks_zero) marques"
phone 56120; pc 56120 --effacer-tout; phone_wait 60
[ $PCC = 0 ] && echo "$PCOUT" | grep -q FLASH_USERDATA_OK && [ $PC_PHONE = 0 ] && ok "L PC et zflash : succes" || ko "L PC $PCC zflash $PC_PHONE : $PCOUT"
echo "$PCOUT" | grep DISCARD | sed 's/^/      | /'
case "$(phase_order)" in "MANIFEST DISCARD WIPE0 HASH "*) ok "L ordre : MANIFEST, DISCARD, WIPE0, puis la suite habituelle" ;; *) ko "L ordre : $(phase_order)" ;; esac
[ "$(dlog | wc -l)" = 14 ] && ok "L 14 appels a blkdiscard" || ko "L $(dlog | wc -l) appels"
dlog | awk -v t="$T/dev/sda31" -v ps="$PS" '
	{ if ($5 != t) bad = "cible " $5; o[NR] = $2; l[NR] = $4 }
	END { nx = 0
		for (i = NR; i >= 1; i--) { if (o[i] != nx) bad = bad " trou a " nx; if (i > 1 && l[i] != 8589934592) bad = bad " longueur " l[i]; nx = o[i] + l[i] }
		if (nx != ps) bad = bad " fin " nx
		if (NR != 14 || o[1] <= o[NR]) bad = bad " ordre"
		print (bad == "" ? "OK" : bad) }' > "$T/dchk"
[ "$(cat "$T/dchk")" = OK ] &&
	ok "L plages : 0..$PS sans trou, 8 Gio chacune, toutes sur sda31, de la fin vers le debut" || ko "L plages :$(cat "$T/dchk")"
dlog | sed -n '1p;$p' | sed "s|$T||; s/^/      | blkdiscard /"
[ "$(marks_zero)" = 0 ] && ok "L les 28 marques au-dela de l'image : a zero" || ko "L $(marks_zero) marques non nulles"
[ "$(head8)" = "$ISHA" ] && [ "$(blkid -p -o value -s LABEL "$T/dev/sda31")" = ZR_ARCH ] && ok "L 8 Mio = l'image, ZR_ARCH" || ko "L image"
[ "$(grep -c "DISCARD morceau" "$T/run/zflash.journal")" = 14 ] &&
	ok "L 14 morceaux journalises" || ko "L journal : $(grep -c 'DISCARD morceau' "$T/phone.log")"
locked L

echo "M refus silencieux en route : le noyau dit succes, la relecture l'attrape"
mkbig; export DISCARD_SILENT=5; phone 56130; unset DISCARD_SILENT; pc 56130 --effacer-tout; phone_wait 30
[ $PCC != 0 ] && echo "$PCOUT" | grep -q "image NON ecrite" && ok "M PC arrete : $(echo "$PCOUT" | grep -o 'ERR DISCARD.*')" || ko "M PC $PCC : $PCOUT"
grep -q "relecture non nulle a 73728 Mio" "$T/phone.log" && ok "M zflash : morceau 10/14 (le 5e) relu non nul a 73728 Mio" || ko "M $(grep DISCARD "$T/phone.log" | tail -n 2)"
[ "$(dlog | wc -l)" = 5 ] && ok "M arret au 5e morceau, aucun autre blkdiscard" || ko "M $(dlog | wc -l) appels"
! grep -qE "zflash: (WIPE0|WRITE) " "$T/phone.log" && [ "$(blkid -p -o value -s LABEL "$T/dev/sda31")" = OLDFS ] &&
	ok "M rien ecrit : ni WIPE0 ni WRITE, OLDFS toujours en tete" || ko "M ecrit : $(phase_order)"
locked M
rm -f "$T/net/discard.log" "$T/net/nd"
phone 56140; pc 56140 --effacer-tout; phone_wait 60
[ $PCC = 0 ] && [ "$(head8)" = "$ISHA" ] && [ "$(marks_zero)" = 0 ] && [ "$(dlog | wc -l)" = 14 ] &&
	ok "M relance avec --effacer-tout (OLDFS en tete : installation neuve) : succes, tout a zero, image ecrite" || ko "M relance PC $PCC : $PCOUT"
locked "M (relance)"

echo "N blkdiscard en echec"
mkbig; export DISCARD_FAIL=1; phone 56150; unset DISCARD_FAIL; pc 56150 --effacer-tout; phone_wait 30
[ $PCC != 0 ] && grep -q "ERR DISCARD morceau 14/14 refuse (blkdiscard: BLKDISCARD: Input/output error)" "$T/phone.log" &&
	ok "N arret au premier morceau : $(grep -o 'ERR DISCARD morceau 14/14 refuse[^:]*' "$T/phone.log" | head -n 1)" || ko "N $(grep DISCARD "$T/phone.log")"
! grep -qE "zflash: (WIPE0|WRITE) " "$T/phone.log" && [ "$(blkid -p -o value -s LABEL "$T/dev/sda31")" = OLDFS ] && [ "$(marks_zero)" = 28 ] &&
	ok "N rien ecrit ni efface" || ko "N $(phase_order), $(marks_zero) marques"
locked N

echo "O reprise : pas de DISCARD"
mkbig; phone 56160; CUT_AFTER_WRITES=1 pc 56160 --effacer-tout; phone_wait 5
[ $PCC != 0 ] && [ "$(dlog | wc -l)" = 14 ] && [ "$(echo "$PCOUT" | grep -c "ecrite et relue")" = 1 ] &&
	ok "O 1er passage : effacement fait, 1 tranche ecrite, puis coupure" || ko "O 1er passage PC $PCC : $PCOUT"
locked "O (coupure)"
rm -f "$T/net/cut" "$T/net/nw"; H8=$(head8)
phone 56170; pc 56170 --effacer-tout; phone_wait 10
[ $PCC != 0 ] && grep -q "ERR DISCARD refuse : tranche 0 a zero, installation interrompue (reprise)" "$T/phone.log" &&
	ok "O relance AVEC --effacer-tout : DISCARD refuse (reprise), PC arrete" || ko "O PC $PCC : $PCOUT"
[ "$(dlog | wc -l)" = 14 ] && [ "$(head8)" = "$H8" ] && ok "O aucun blkdiscard de plus, partition inchangee" || ko "O $(dlog | wc -l) appels"
locked "O (refus)"
exp=1; for ((i = 1; i < 8; i++)); do
	[ "$(mib $i)" = "$(dd if="$T/img" bs=1M skip=$i count=1 status=none | sha256sum | cut -d' ' -f1)" ] || exp=$((exp + 1))
done
phone 56180; pc 56180; phone_wait 20
w=$(echo "$PCOUT" | grep -c "ecrite et relue")
[ $PCC = 0 ] && [ "$(head8)" = "$ISHA" ] && [ "$w" = "$exp" ] && [ "$exp" -gt 1 ] && [ "$(dlog | wc -l)" = 14 ] &&
	ok "O relance SANS l'option : reprise, $w tranches envoyees, image correcte" || ko "O reprise PC $PCC, $w/$exp : $PCOUT"
locked "O (reprise)"

echo "P ordre impose par le telephone"
mkbig; phone 56190
r=$(raw 56190 DISCARD); case $r in "ERR pas de manifeste") ok "P DISCARD sans manifeste : $r" ;; *) ko "P $r" ;; esac
r=$(sendm 56190); case $r in OK*) ;; *) ko "P manifeste $r" ;; esac
r=$(raw 56190 "HASH 0"); r=$(raw 56190 DISCARD)
case $r in "ERR DISCARD refuse : seulement juste apres MANIFEST"*) ok "P DISCARD apres un HASH : $r" ;; *) ko "P $r" ;; esac
r=$(sendm 56190); r=$(raw 56190 "WIPE0"); r=$(raw 56190 DISCARD)
case $r in "ERR DISCARD refuse : seulement"*) ok "P DISCARD apres WIPE0 : refuse" ;; *) ko "P $r" ;; esac
r=$(sendm 56190); r=$(raw 56190 DISCARD)
case $r in "ERR DISCARD refuse : tranche 0 a zero"*) ok "P DISCARD juste apres MANIFEST, mais tranche 0 a zero : refuse" ;; *) ko "P $r" ;; esac
[ -z "$(dlog)" ] && ok "P aucun blkdiscard" || ko "P blkdiscard appele : $(dlog)"
r=$(raw 56190 END); phone_wait 5
mkbig; phone 56200
r=$(sendm 56200); r=$(raw 56200 DISCARD); case $r in "DISCARD ok"*) ok "P DISCARD permis : $r" ;; *) ko "P $r" ;; esac
r=$(sendm 56200); r=$(raw 56200 DISCARD); case $r in "ERR DISCARD deja fait"*) ok "P un seul DISCARD par session : $r" ;; *) ko "P $r" ;; esac
r=$(raw 56200 END); phone_wait 5
locked P

echo "Q cible changee en route : aucun blkdiscard"
for tg in sda25 sda; do
	mk; export ZL_TARGET=$T/dev/$tg; S25=$(sha256sum < "$T/dev/sda25")
	ZUFSCMD=$B/zufs-later phone 56210
	r=$(sendm 56210); r=$(raw 56210 DISCARD)
	case $r in "ERR DISCARD morceau 14/14 : cible non conforme"*) ok "Q flashok donne $tg : $r" ;; *) ko "Q $tg : $r" ;; esac
	grep -q "chemin refuse : '$T/dev/$tg'" "$T/phone.log" && [ -z "$(dlog)" ] && [ "$(sha256sum < "$T/dev/sda25")" = "$S25" ] &&
		[ "$(sha256sum < "$T/dev/sda31" | cut -d' ' -f1)" = "$USHA" ] && ok "Q $tg : chemin refuse, aucun blkdiscard, rien change" || ko "Q $tg $(dlog)"
	r=$(raw 56210 "WRITE 1 $S1"); case $r in "ERR tranche 1 refusee : DISCARD en echec"*) ok "Q $tg : WRITE refuse ensuite : $r" ;; *) ko "Q $tg $r" ;; esac
	r=$(raw 56210 END); phone_wait 5
	locked "Q $tg"
done
unset ZL_TARGET

# R (2026-11-24) : le téléphone répond tout de suite ERR à DISCARD, mais garde
# la liaison de réponse ouverte 40 s (vu le 2026-11-24 : le PC restait
# bloqué). Faux téléphone : busybox nc, comme zflash ; il répond OK au
# manifeste, ERR à DISCARD (liaison tenue), puis « END incomplet » à END.
echo "R refus immediat de DISCARD, liaison de reponse tenue ouverte"
fauxtel() {	# fauxtel PORT : une demande, une réponse, trois fois
	local p=$1 k h
	for k in 1 2 3; do
		"$BB" nc -l -p "$p" < /dev/null > "$T/net/r.in" 2>/dev/null
		h=$(head -n 1 "$T/net/r.in"); echo "$h" >> "$T/net/r.log"
		case $h in
		"ZFLASH1 MANIFEST"*) echo "OK manifeste : faux" | "$BB" nc -l -p $((p + 1)) 2>/dev/null ;;
		"ZFLASH1 DISCARD") { echo "ERR DISCARD refuse : tranche 0 a zero, installation interrompue (reprise) : relancer sans --effacer-tout"; sleep 40; } |
			"$BB" nc -l -p $((p + 1)) 2>/dev/null & ;;
		"ZFLASH1 END") echo "END incomplet" | "$BB" nc -l -p $((p + 1)) 2>/dev/null; return ;;
		esac
	done
}
rm -f "$T/net/r.log"; mkdir -p "$T/net"
fauxtel 56230 & FP=$!
t0=$SECONDS; pc 56230 --effacer-tout; dt=$((SECONDS - t0))
kill "$FP" 2>/dev/null; pkill -f "nc -l -p 5623" 2>/dev/null; wait "$FP" 2>/dev/null
[ $PCC != 0 ] && echo "$PCOUT" | grep -q "^REFUS du telephone (DISCARD) : ERR DISCARD refuse : tranche 0 a zero" &&
	echo "$PCOUT" | grep -q "image NON ecrite" && [ "$dt" -lt 20 ] &&
	ok "R PC arrete en $dt s (liaison tenue 40 s) : $(echo "$PCOUT" | grep -m1 '^REFUS')" || ko "R PC $PCC en $dt s : $PCOUT"
[ "$(tr '\n' ' ' < "$T/net/r.log")" = "ZFLASH1 MANIFEST 8388608 8 1 ZFLASH1 DISCARD ZFLASH1 END " ] &&
	ok "R demandes : MANIFEST, DISCARD, END (verrou), rien d'autre" || ko "R demandes : $(tr '\n' ' ' < "$T/net/r.log")"

echo
if [ $FAIL = 0 ]; then echo "TOUT OK"; else echo "ECHECS"; exit 1; fi

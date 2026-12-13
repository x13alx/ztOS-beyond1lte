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
# T (recovery 1.2, 2026-12-12) : annulation par l'écran pendant l'attente du
#   PC (code 3, verrou remis), après MANIFEST et HASH, refusée après WIPE0 ;
#   demande d'avant retirée ; ecrire-userdata ne la regarde pas
# U (recovery 1.2, 2026-12-12) : empreintes par zsha256 (le vrai, arm64, sous
#   qemu) : présent et conforme, absent, faux (bloc non aligné, relecture
#   directe), interrupteur busybox, panne en route ; ordre des demandes sans
#   les doubles emplois (HASH 0 avant WRITE 0 et en vérification finale),
#   reprises ; durées au journal ; constantes des tranches de zéros.
# Après chaque cas : tous les sd* en lecture seule, plus d'exception.
# Dans les cas A à T aussi, le faux téléphone a le vrai zsha256 (sous qemu),
# comme la recovery 1.2 ; le cas U2 le retire.
#
#   bash scripts/test-zflash-b1lte.sh               tous les cas
#   SEUL="U A" bash scripts/test-zflash-b1lte.sh    ces cas seulement (essais rapides)
set -u
cd "$(dirname "$0")/.."
REPO=$PWD
ZF=$REPO/kernel/beyond1lte/zflash-b1lte.sh
ZU=$REPO/kernel/beyond1lte/zufs-b1lte.sh
PCS=$REPO/scripts/flash-userdata.sh
BB=${BB:-$HOME/src/b1-build/busybox-arm64}
[ -x "$BB" ] || { echo "busybox arm64 absent : $BB" >&2; exit 2; }
ZBIN=$(bash "$REPO/scripts/build-zsha256-arm64.sh" | tail -n 1 | awk '{print $NF}')
[ -x "$ZBIN" ] || { echo "zsha256 absent : $ZBIN" >&2; exit 2; }
sec() { [ -z "${SEUL:-}" ] && return 0; case " $SEUL " in *" $1 "*) return 0 ;; esac; return 1; }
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
# zufs-later : flashok donne ZL_TARGET à partir du 4e appel (1 : démarrage
# de zflash ; 2 : contrôle de zsha256, avant sa relecture directe (recovery
# 1.2) ; 3 : relecture de la tranche 0 par DISCARD ; 4 : juste avant le
# premier blkdiscard)
cat > "$B/zufs-later" <<EOF
#!/bin/sh
o=\$(dash "$ZU" "\$@"); c=\$?
if [ "\$1" = flashok ] && [ \$c = 0 ]; then
	n=\$(( \$(cat "\$FAKE_NET/nf" 2>/dev/null || echo 0) + 1 )); echo \$n > "\$FAKE_NET/nf"
	[ \$n -lt 4 ] || { echo "ZUFS_TARGET=\$ZL_TARGET"; exit 0; }
fi
echo "\$o"; exit \$c
EOF
# zsha256 du faux téléphone (recovery 1.2) : le vrai, sous qemu ; chaque appel
# noté dans $FAKE_NET/zsha.log. zsha-faux : faux sur le bloc non aligné du
# contrôle (fichier « alea ») ; zsha-faux-r : faux en relecture directe ;
# zsha-panne : la relecture directe échoue à partir du 7e appel -r
for w in zsha256 zsha-faux zsha-faux-r zsha-panne; do
	{
		echo '#!/bin/sh'
		echo 'echo "$*" >> "$FAKE_NET/zsha.log"'
		case $w in
		zsha-faux) echo 'case "${1:-}" in */alea) printf "%064d\n" 0; exit 0 ;; esac' ;;
		zsha-faux-r) echo '[ "${1:-}" != -r ] || { printf "%064d\n" 1; exit 0; }' ;;
		zsha-panne) echo 'if [ "${1:-}" = -r ]; then n=$(grep -c "^-r " "$FAKE_NET/zsha.log"); [ "$n" -lt 7 ] || exit 1; fi' ;;
		esac
		echo "exec qemu-aarch64 -cpu max \"$ZBIN\" \"\$@\""
	} > "$B/$w"
done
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
	: > "$T/phone.log"	# vidé ici, pas dans le fond : pret ne doit pas lire la session d'avant
	( envs; ZFLASH_NC="$BB nc" ZFLASH_ZUFS=${ZUFSCMD:-$B/zufs} ZFLASH_ZSHA256=${ZTOOL:-$B/zsha256} ZFLASH_RUN=$T/run ZFLASH_DEV=$T/dev \
		ZFLASH_SYS=$T/sys ZFLASH_PORT=$1 ZFLASH_SLICE_MB=1 exec dash "$ZF" ${2:-ecrire-userdata} ) > "$T/phone.log" 2>&1 &
	PP=$!
}
# pret : attend que zflash attende le PC (au plus 20 s), avant de lancer le
# PC ou une demande à la main. zflash contrôle zsha256 au démarrage (sous
# qemu, plusieurs secondes quand la machine est chargée) : sans cette
# attente, le PC peut épuiser ses essais de connexion (ZFLASH_TRIES) avant
# que zflash écoute (U7, 2026-12-12).
pret() {
	local i=0
	until grep -q "pret : en attente du PC" "$T/phone.log" 2>/dev/null || [ $i -ge 200 ]; do sleep 0.1; i=$((i + 1)); done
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

if sec A; then
echo "A transfert normal"
mk; [ "$(blkid -p -o value -s LABEL "$T/dev/sda31")" = OLDFS ] && ok "A au depart, userdata porte l'ancien ext4 OLDFS" || ko "A pas d'OLDFS au depart"
phone 56010; pret; pc 56010; phone_wait 20
[ $PCC = 0 ] && echo "$PCOUT" | grep -q FLASH_USERDATA_OK && [ $PC_PHONE = 0 ] && ok "A PC et zflash : succes" || ko "A PC $PCC zflash $PC_PHONE : $PCOUT"
[ "$(head8)" = "$ISHA" ] && ok "A 8 Mio de userdata = l'image" || ko "A contenu different"
[ "$(blkid -p -o value -s LABEL "$T/dev/sda31")" = ZR_ARCH ] && ok "A blkid : ZR_ARCH" || ko "A etiquette"
echo "$PCOUT" | sed 's/^/      | /' | head -14
grep -o "zflash: [A-Z0-9]* [0-9]* -> .*" "$T/phone.log" | awk '{print $2}' | tr '\n' ' ' | sed 's/^/      | ordre des demandes : /'; echo
[ "$(grep -o '^zflash: WRITE [0-9]*' "$T/phone.log" | tail -n 1)" = "zflash: WRITE 0" ] && ok "A la tranche 0 est ecrite en dernier" || ko "A ordre"
locked A

fi
if sec B; then
echo "B tranche abimee en route, renvoyee"
mk; phone 56020; pret; CORRUPT_WRITE=2 pc 56020; phone_wait 20
echo "$PCOUT" | grep -q "essai 1 : BAD" && ok "B tranche refusee par le telephone : $(echo "$PCOUT" | grep 'essai 1')" || ko "B pas de BAD : $PCOUT"
grep -q "abimee en route" "$T/phone.log" && ok "B zflash : rien ecrit pour la tranche abimee" || ko "B journal"
[ $PCC = 0 ] && [ "$(head8)" = "$ISHA" ] && ok "B renvoyee, image correcte a la fin" || ko "B PC $PCC"
locked B

fi
if sec C; then
echo "C coupure au milieu, puis reprise"
mk; phone 56030; pret; CUT_AFTER_WRITES=3 pc 56030; phone_wait 3
[ $PCC != 0 ] && [ $PC_PHONE != 0 ] && ok "C coupure : PC code $PCC, zflash interrompu (code $PC_PHONE)" || ko "C PC $PCC zflash $PC_PHONE"
[ "$(echo "$PCOUT" | grep -c "ecrite et relue")" = 3 ] && ok "C avant la coupure : 3 tranches ecrites et relues" || ko "C avant la coupure : $PCOUT"
nofs && ok "C apres la coupure : aucun systeme de fichiers reconnaissable (blkid, dumpe2fs)" || ko "C un systeme de fichiers reste : $(blkid -p "$T/dev/sda31")"
locked "C (coupure)"
rm -f "$T/net/cut" "$T/net/nw"
# attendu : les tranches 1..7 encore différentes de l'image, plus la tranche 0
exp=1; for ((i = 1; i < 8; i++)); do
	[ "$(dd if="$T/dev/sda31" bs=1M skip=$i count=1 status=none | sha256sum)" = "$(dd if="$T/img" bs=1M skip=$i count=1 status=none | sha256sum)" ] || exp=$((exp + 1))
done
phone 56040; pret; pc 56040; phone_wait 20
w=$(echo "$PCOUT" | grep -c "ecrite et relue")
echo "$PCOUT" | grep "a ecrire" | sed 's/^/      | /'
[ $PCC = 0 ] && [ "$(head8)" = "$ISHA" ] && ok "C reprise : image correcte" || ko "C reprise PC $PCC : $PCOUT"
[ "$w" = "$exp" ] && [ "$exp" -lt 8 ] && ok "C reprise : $w tranches envoyees, celles deja identiques sautees" || ko "C reprise : $w tranches envoyees, $exp attendues"
locked "C (reprise)"

fi
if sec D; then
echo "D coupure juste avant la tranche 0"
mk; phone 56050; pret; CUT_BEFORE_W0=1 pc 56050; phone_wait 3
[ $PCC != 0 ] && ok "D PC arrete (code $PCC)" || ko "D PC $PCC"
same_but0 && ok "D tranches 1..7 = l'image" || ko "D tranches 1..7"
[ "$(head -c 1048576 "$T/dev/sda31" | tr -d '\000' | wc -c)" = 0 ] && ok "D tranche 0 : que des zeros" || ko "D tranche 0 pas a zero"
nofs && ok "D aucun superbloc valide (blkid -p : rien ; dumpe2fs -h : echec)" || ko "D $(blkid -p "$T/dev/sda31")"
locked D

fi
if sec E; then
echo "E mauvaise taille de userdata"
mk; ( export FAKE_SIZE64=119126618112; phone 56060; sleep 0.1; wait $PP ); PP=; sleep 0.1
grep -q "zufs flash a echoue" "$T/phone.log" && [ "$(sha256sum < "$T/dev/sda31" | cut -d' ' -f1)" = "$USHA" ] &&
	ok "E refus au demarrage, userdata intacte : $(grep -o 'ALERTE.*taille[^;]*\|ALERTE : sda31 fait[^,]*' "$T/phone.log" | head -n 1)" || ko "E $(cat "$T/phone.log")"
locked E

fi
if sec F; then
echo "F deux userdata"
mk; printf 'DEVNAME=sdb1\nPARTNAME=userdata\n' > "$T/sys/class/block/sdb1/uevent"; phone 56070; phone_wait 5
grep -q "2 partitions PARTNAME=userdata" "$T/phone.log" && grep -q "zufs flash a echoue" "$T/phone.log" &&
	[ "$(sha256sum < "$T/dev/sda31" | cut -d' ' -f1)" = "$USHA" ] && ok "F refus : 2 partitions userdata, rien ecrit" || ko "F $(cat "$T/phone.log")"
locked F

fi
if sec G; then
echo "G au-dela de la partition, ordre impose par le telephone"
mk; phone 56080; pret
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

fi
if sec H; then
echo "H chemin /dev/sda refuse"
mk; ZUFSCMD=$B/zufs-sda phone 56090; phone_wait 5
grep -q "chemin refuse : '$T/dev/sda'" "$T/phone.log" && [ $PC_PHONE != 0 ] && ok "H refus : $(grep -o 'chemin refuse.*' "$T/phone.log" | sed "s|$T||")" || ko "H $(cat "$T/phone.log")"
[ "$(sha256sum < "$T/dev/sda31" | cut -d' ' -f1)" = "$USHA" ] && ok "H rien ecrit" || ko "H userdata modifiee"
locked H

fi
if sec I; then
echo "I mode ram avec des sd* presents"
mk; phone 56100 ram; phone_wait 5
grep -q "mode ram REFUSE" "$T/phone.log" && [ $PC_PHONE != 0 ] && ok "I refus : $(grep -o 'dev/sd[a-z0-9]* existe.*' "$T/phone.log" | head -n 1)" || ko "I $(cat "$T/phone.log")"

fi
if sec J; then
echo "J sans argument, ou mot inconnu"
for a in "" ufs "ecrire-userdata x"; do
	mk; o=$( envs; ZFLASH_NC="$BB nc" ZFLASH_ZUFS=$B/zufs ZFLASH_RUN=$T/run ZFLASH_DEV=$T/dev ZFLASH_SYS=$T/sys \
		ZFLASH_SLICE_MB=1 dash "$ZF" $a 2>&1 ); c=$?
	[ $c = 2 ] && echo "$o" | grep -q "^usage : zflash ecrire-userdata" && [ ! -e "$T/run/zflash" ] && [ ! -e "$T/run/zflash.journal" ] &&
		[ "$(sha256sum < "$T/dev/sda31" | cut -d" " -f1)" = "$USHA" ] && ok "J zflash ${a:-(sans argument)} : code 2, usage, rien fait" || ko "J [$a] code $c : $o"
	locked "J [${a:-vide}]"
done

fi
if sec K; then
echo "K envoi tronque au milieu d'une tranche : END quand meme"
# le 2e envoi de tranche s'arrête après 100 000 octets : zflash répond BAD
# sur RPORT ; le PC, qui renvoie sur PORT, abandonne ; sa fin doit lire la
# réponse en attente puis faire accepter END (zflash s'arrête seul)
mk; phone 56110; pret; TRUNC_WRITE=2 pc 56110; phone_wait 30
grep -q "END  -> END incomplet" "$T/phone.log" && [ $PC_PHONE = 1 ] &&
	ok "K zflash a recu END et s'est arrete seul (code $PC_PHONE)" || ko "K zflash $PC_PHONE : $(tail -n 4 "$T/phone.log")"
echo "$PCOUT" | grep -q "^END incomplet" && ok "K PC : reponse a END lue" || ko "K PC : $PCOUT"
[ "$(head -c 1048576 "$T/dev/sda31" | tr -d '\000' | wc -c)" = 0 ] && nofs && ok "K tranche 0 a zero, aucun systeme de fichiers" || ko "K tranche 0"
locked K

fi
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
# le manifeste de l'image (fait par le cas G ; ici s'il a été sauté par SEUL)
if [ ! -e "$T/mreq" ]; then
	printf 'ZFLASH1 MANIFEST 8388608 8 1\n' > "$T/mreq"
	for ((i = 0; i < 8; i++)); do echo "$i $(dd if="$T/img" bs=1M skip=$i count=1 status=none | sha256sum | cut -d' ' -f1)"; done >> "$T/mreq"
	S1=$(sed -n 's/^1 //p' "$T/mreq")
fi
sendm() {	# sendm PORT : le manifeste de l'image, réponse affichée
	until nc -N 127.0.0.1 "$1" < "$T/mreq" 2>/dev/null; do sleep 0.2; done
	until r=$(nc -d 127.0.0.1 $(($1 + 1)) 2>/dev/null) && [ -n "$r" ]; do sleep 0.2; done
	echo "$r"
}
dlog() { cat "$T/net/discard.log" 2>/dev/null; }
phase_order() { grep -o "zflash: [A-Z0-9]* [0-9]* *-> " "$T/phone.log" | awk '{print $2}' | tr '\n' ' '; }

if sec L; then
echo "L installation neuve avec --effacer-tout"
mkbig
[ "$(blkid -p -o value -s LABEL "$T/dev/sda31")" = OLDFS ] && [ "$(marks_zero)" = 28 ] &&
	ok "L au depart : OLDFS en tete, 28 marques aleatoires sur toute la partition" || ko "L depart : $(marks_zero) marques"
phone 56120; pret; pc 56120 --effacer-tout; phone_wait 60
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

fi
if sec M; then
echo "M refus silencieux en route : le noyau dit succes, la relecture l'attrape"
mkbig; export DISCARD_SILENT=5; phone 56130; pret; unset DISCARD_SILENT; pc 56130 --effacer-tout; phone_wait 30
[ $PCC != 0 ] && echo "$PCOUT" | grep -q "image NON ecrite" && ok "M PC arrete : $(echo "$PCOUT" | grep -o 'ERR DISCARD.*')" || ko "M PC $PCC : $PCOUT"
grep -q "relecture non nulle a 73728 Mio" "$T/phone.log" && ok "M zflash : morceau 10/14 (le 5e) relu non nul a 73728 Mio" || ko "M $(grep DISCARD "$T/phone.log" | tail -n 2)"
[ "$(dlog | wc -l)" = 5 ] && ok "M arret au 5e morceau, aucun autre blkdiscard" || ko "M $(dlog | wc -l) appels"
! grep -qE "zflash: (WIPE0|WRITE) " "$T/phone.log" && [ "$(blkid -p -o value -s LABEL "$T/dev/sda31")" = OLDFS ] &&
	ok "M rien ecrit : ni WIPE0 ni WRITE, OLDFS toujours en tete" || ko "M ecrit : $(phase_order)"
locked M
rm -f "$T/net/discard.log" "$T/net/nd"
phone 56140; pret; pc 56140 --effacer-tout; phone_wait 60
[ $PCC = 0 ] && [ "$(head8)" = "$ISHA" ] && [ "$(marks_zero)" = 0 ] && [ "$(dlog | wc -l)" = 14 ] &&
	ok "M relance avec --effacer-tout (OLDFS en tete : installation neuve) : succes, tout a zero, image ecrite" || ko "M relance PC $PCC : $PCOUT"
locked "M (relance)"

fi
if sec N; then
echo "N blkdiscard en echec"
mkbig; export DISCARD_FAIL=1; phone 56150; pret; unset DISCARD_FAIL; pc 56150 --effacer-tout; phone_wait 30
[ $PCC != 0 ] && grep -q "ERR DISCARD morceau 14/14 refuse (blkdiscard: BLKDISCARD: Input/output error)" "$T/phone.log" &&
	ok "N arret au premier morceau : $(grep -o 'ERR DISCARD morceau 14/14 refuse[^:]*' "$T/phone.log" | head -n 1)" || ko "N $(grep DISCARD "$T/phone.log")"
! grep -qE "zflash: (WIPE0|WRITE) " "$T/phone.log" && [ "$(blkid -p -o value -s LABEL "$T/dev/sda31")" = OLDFS ] && [ "$(marks_zero)" = 28 ] &&
	ok "N rien ecrit ni efface" || ko "N $(phase_order), $(marks_zero) marques"
locked N

fi
if sec O; then
echo "O reprise : pas de DISCARD"
mkbig; phone 56160; pret; CUT_AFTER_WRITES=1 pc 56160 --effacer-tout; phone_wait 5
[ $PCC != 0 ] && [ "$(dlog | wc -l)" = 14 ] && [ "$(echo "$PCOUT" | grep -c "ecrite et relue")" = 1 ] &&
	ok "O 1er passage : effacement fait, 1 tranche ecrite, puis coupure" || ko "O 1er passage PC $PCC : $PCOUT"
locked "O (coupure)"
rm -f "$T/net/cut" "$T/net/nw"; H8=$(head8)
phone 56170; pret; pc 56170 --effacer-tout; phone_wait 10
[ $PCC != 0 ] && grep -q "ERR DISCARD refuse : tranche 0 a zero, installation interrompue (reprise)" "$T/phone.log" &&
	ok "O relance AVEC --effacer-tout : DISCARD refuse (reprise), PC arrete" || ko "O PC $PCC : $PCOUT"
[ "$(dlog | wc -l)" = 14 ] && [ "$(head8)" = "$H8" ] && ok "O aucun blkdiscard de plus, partition inchangee" || ko "O $(dlog | wc -l) appels"
locked "O (refus)"
exp=1; for ((i = 1; i < 8; i++)); do
	[ "$(mib $i)" = "$(dd if="$T/img" bs=1M skip=$i count=1 status=none | sha256sum | cut -d' ' -f1)" ] || exp=$((exp + 1))
done
phone 56180; pret; pc 56180; phone_wait 20
w=$(echo "$PCOUT" | grep -c "ecrite et relue")
[ $PCC = 0 ] && [ "$(head8)" = "$ISHA" ] && [ "$w" = "$exp" ] && [ "$exp" -gt 1 ] && [ "$(dlog | wc -l)" = 14 ] &&
	ok "O relance SANS l'option : reprise, $w tranches envoyees, image correcte" || ko "O reprise PC $PCC, $w/$exp : $PCOUT"
locked "O (reprise)"

fi
if sec P; then
echo "P ordre impose par le telephone"
mkbig; phone 56190; pret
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
mkbig; phone 56200; pret
r=$(sendm 56200); r=$(raw 56200 DISCARD); case $r in "DISCARD ok"*) ok "P DISCARD permis : $r" ;; *) ko "P $r" ;; esac
r=$(sendm 56200); r=$(raw 56200 DISCARD); case $r in "ERR DISCARD deja fait"*) ok "P un seul DISCARD par session : $r" ;; *) ko "P $r" ;; esac
r=$(raw 56200 END); phone_wait 5
locked P

fi
if sec Q; then
echo "Q cible changee en route : aucun blkdiscard"
for tg in sda25 sda; do
	mk; export ZL_TARGET=$T/dev/$tg; S25=$(sha256sum < "$T/dev/sda25")
	ZUFSCMD=$B/zufs-later phone 56210; pret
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
fi
if sec R; then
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
# Comme pour zflash (pret) : le PC n'est lancé qu'une fois le faux téléphone
# à l'écoute. Série complète du 2026-12-12 : le PC a épuisé ses 40 essais
# de connexion (« ECHEC connexion ») ; le faux téléphone, lancé juste avant
# lui sans attente, avait vu ses trois écoutes (busybox nc sous qemu) se
# terminer aussitôt sans demande : personne n'écoutait plus quand le PC a
# essayé. Le port doit être libre avant, puis tenu par une écoute (ss) avant
# le PC ; sinon, KO qui le dit.
ecoute() {	# ecoute PORT : 0 dès qu'une écoute tient le port (au plus 20 s)
	local i=0
	until [ -n "$(ss -Hltn "sport = :$1" 2>/dev/null)" ]; do
		i=$((i + 1)); [ $i -lt 200 ] || return 1; sleep 0.1
	done
}
rm -f "$T/net/r.log"; mkdir -p "$T/net"
[ -z "$(ss -Hltn "sport = :56230" 2>/dev/null)" ] || ko "R port 56230 deja tenu avant le faux telephone : $(ss -Hltnp "sport = :56230" 2>/dev/null)"
fauxtel 56230 & FP=$!
ecoute 56230 || ko "R faux telephone pas a l'ecoute apres 20 s"
t0=$SECONDS; pc 56230 --effacer-tout; dt=$((SECONDS - t0))
kill "$FP" 2>/dev/null; pkill -f "nc -l -p 5623" 2>/dev/null; wait "$FP" 2>/dev/null
[ $PCC != 0 ] && echo "$PCOUT" | grep -q "^REFUS du telephone (DISCARD) : ERR DISCARD refuse : tranche 0 a zero" &&
	echo "$PCOUT" | grep -q "image NON ecrite" && [ "$dt" -lt 20 ] &&
	ok "R PC arrete en $dt s (liaison tenue 40 s) : $(echo "$PCOUT" | grep -m1 '^REFUS')" || ko "R PC $PCC en $dt s : $PCOUT"
[ "$(tr '\n' ' ' < "$T/net/r.log")" = "ZFLASH1 MANIFEST 8388608 8 1 ZFLASH1 DISCARD ZFLASH1 END " ] &&
	ok "R demandes : MANIFEST, DISCARD, END (verrou), rien d'autre" || ko "R demandes : $(tr '\n' ' ' < "$T/net/r.log")"

fi
if sec S; then
echo "S systeme en lecture seule : zflash ecrire-system et flash-systeme.sh (2026-12-12)"
if command -v mkfs.erofs >/dev/null 2>&1; then
	mkdir -p "$T/syspop"; head -c 3500000 /dev/urandom > "$T/syspop/gros"; echo ztos > "$T/syspop/os-release"
	mkfs.erofs -L ZR_SYS "$T/sys.erofs" "$T/syspop" >/dev/null 2>&1 || { echo "mkfs.erofs" >&2; exit 2; }
	SRAW=$(stat -c %s "$T/sys.erofs"); SN=$(( (SRAW + 1048575) / 1048576 ))
	[ $((SRAW % 1048576)) != 0 ] && [ $SN -ge 3 ] && ok "S image EROFS ZR_SYS de $SRAW octets (pas un multiple de la tranche, $SN tranches)" || ko "S image d'essai inattendue ($SRAW)"
	pcsys() {	# flash-systeme.sh IMAGE
		PCOUT=$( envs; ZFLASH_NC=$B/pcnc ZFLASH_HOST=127.0.0.1 ZFLASH_PORT=$1 ZFLASH_SLICE_MB=1 \
			ZFLASH_TRIES=40 ZFLASH_WAIT=0.2 ZFLASH_REPLY_TRIES=400 bash "$REPO/scripts/flash-systeme.sh" "$2" 2>&1 ); PCC=$?
	}
	mk; head -c 8388608 /dev/urandom > "$T/dev/sda25"; USHA=$(sha256sum < "$T/dev/sda31" | cut -d' ' -f1)
	phone 56310 ecrire-system; pret; pcsys 56310 "$T/sys.erofs"; phone_wait 20
	[ $PCC = 0 ] && echo "$PCOUT" | grep -q FLASH_SYSTEME_OK && [ $PC_PHONE = 0 ] && ok "S PC et zflash : succes" || ko "S PC $PCC zflash $PC_PHONE : $PCOUT"
	[ "$(head -c "$SRAW" "$T/dev/sda25" | sha256sum)" = "$(sha256sum < "$T/sys.erofs")" ] && ok "S debut de system = l'image" || ko "S contenu different"
	[ "$(tail -c +$((SRAW + 1)) "$T/dev/sda25" | head -c $((SN * 1048576 - SRAW)) | tr -d '\0' | wc -c)" = 0 ] && ok "S fin de la derniere tranche : des zeros" || ko "S fin de tranche non nulle"
	[ "$(sha256sum < "$T/dev/sda31" | cut -d' ' -f1)" = "$USHA" ] && ok "S userdata n'a pas change d'un octet" || ko "S userdata modifiee"
	grep -q "zufs: zufs system : sda25 (system, 5976883200 octets)" "$T/run/zflash.journal" "$T/phone.log" 2>/dev/null || grep -q "cible $T/dev/sda25 (5976883200 octets)" "$T/phone.log" &&
		ok "S cible : sda25 (system), 5 976 883 200 octets" || ko "S cible : $(grep cible "$T/phone.log")"
	[ "$(cat "$T/run/zrecovery.etape")" = relecture ] && ok "S etape pour l'ecran, a la fin : relecture" || ko "S etape [$(cat "$T/run/zrecovery.etape" 2>/dev/null)]"
	[ "$(grep -o '^zflash: WRITE [0-9]*' "$T/phone.log" | tail -n 1)" = "zflash: WRITE 0" ] && ok "S la tranche 0 est ecrite en dernier" || ko "S ordre"
	locked S
	mk; head -c 8388608 /dev/urandom > "$T/dev/sda25"; S25=$(sha256sum < "$T/dev/sda25")
	phone 56320 ecrire-system; pret; r=; r2=$(raw 56320 DISCARD); raw 56320 END >/dev/null; phone_wait 10
	case "$r2" in "ERR DISCARD refuse : pas pour la partition system"*) ok "S DISCARD refuse pour system" ;; *) ko "S DISCARD : $r / $r2" ;; esac
	[ "$(sha256sum < "$T/dev/sda25")" = "$S25" ] && ok "S system inchangee apres le refus" || ko "S system modifiee"
	locked S
	# le PC refuse une image qui n'est pas un EROFS ZR_SYS, sans rien envoyer
	pcsys 56330 "$T/img"; [ $PCC != 0 ] && echo "$PCOUT" | grep -q "pas un EROFS" && ok "S flash-systeme.sh refuse un ext4" || ko "S ext4 accepte : $PCOUT"
	mkfs.erofs -L AUTRE "$T/autre.erofs" "$T/syspop" >/dev/null 2>&1
	pcsys 56330 "$T/autre.erofs"; [ $PCC != 0 ] && echo "$PCOUT" | grep -q "etiquette ZR_SYS" && ok "S flash-systeme.sh refuse une autre etiquette" || ko "S etiquette acceptee : $PCOUT"
else
	echo "  --  S saute : mkfs.erofs absent"
fi

# T (recovery 1.2, 2026-12-12) : « annuler » sur l'écran de la recovery, en
# ecrire-system. L'écran pose $RUN/zrecovery.annuler ; zflash le voit entre
# deux demandes du PC (toutes les 0,2 s) : code 3 et verrou remis tant que
# rien n'est écrit ; après WIPE0, la demande est retirée et refusée.
fi
if sec T; then
echo "T annulation depuis l'ecran de la recovery (ecrire-system)"
attente() {	# attend que zflash soit à l'étape « attente » (au plus 10 s)
	local i=0
	until [ "$(cat "$T/run/zrecovery.etape" 2>/dev/null)" = attente ] || [ $i -ge 100 ]; do sleep 0.1; i=$((i + 1)); done
}
annule() {	# pose la demande, attend sa prise (au plus 3 s) : 0 si zflash s'est arrêté
	local i=0
	: > "$T/run/zrecovery.annuler"
	while kill -0 "$PP" 2>/dev/null && [ $i -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
	! kill -0 "$PP" 2>/dev/null
}
mk; head -c 8388608 /dev/urandom > "$T/dev/sda25"; S25=$(sha256sum < "$T/dev/sda25")
phone 56340 ecrire-system; attente
annule && phone_wait 2 && [ $PC_PHONE = 3 ] && ok "T1 en attente du PC : annule, code 3, en moins de 3 s" || { phone_wait 5; ko "T1 code ${PC_PHONE:-?}"; }
grep -q "ANNULE par l'ecran de la recovery : rien n'a ete ecrit" "$T/phone.log" && grep -q "verrou remis (zufs ro)" "$T/phone.log" &&
	ok "T1 journal : annule, verrou remis" || ko "T1 journal : $(tail -n 3 "$T/phone.log")"
[ ! -e "$T/run/zrecovery.annuler" ] && ok "T1 demande retiree" || ko "T1 demande restee"
[ "$(sha256sum < "$T/dev/sda25")" = "$S25" ] && ok "T1 system inchangee" || ko "T1 system modifiee"
locked T1
mk; head -c 8388608 /dev/urandom > "$T/dev/sda25"; S25=$(sha256sum < "$T/dev/sda25")
phone 56350 ecrire-system; attente; r=$(sendm 56350); r2=$(raw 56350 "HASH 0")
annule && phone_wait 2 && [ $PC_PHONE = 3 ] && ok "T2 apres MANIFEST et HASH (rien ecrit) : annule, code 3" || { phone_wait 5; ko "T2 code ${PC_PHONE:-?} ($r / $r2)"; }
[ "$(sha256sum < "$T/dev/sda25")" = "$S25" ] && ok "T2 system inchangee" || ko "T2 system modifiee"
locked T2
mk; head -c 8388608 /dev/urandom > "$T/dev/sda25"; S25=$(sha256sum < "$T/dev/sda25")
phone 56360 ecrire-system; attente; r=$(sendm 56360); r2=$(raw 56360 WIPE0)
case "$r2" in "WIPE0 "*) ok "T3 WIPE0 fait ($r2)" ;; *) ko "T3 WIPE0 : $r / $r2" ;; esac
annule && ko "T3 zflash arrete apres une ecriture" || ok "T3 apres WIPE0 : l'annulation est refusee, zflash attend toujours le PC"
[ ! -e "$T/run/zrecovery.annuler" ] && grep -q "annulation refusee : l'ecriture a commence" "$T/phone.log" &&
	ok "T3 demande retiree et refus note" || ko "T3 demande ou journal : $(tail -n 2 "$T/phone.log")"
raw 56360 END >/dev/null; phone_wait 10; [ $PC_PHONE = 1 ] && ok "T3 END incomplet ensuite : code 1 (pas 3)" || ko "T3 code $PC_PHONE"
locked T3
mk; : > "$T/run/zrecovery.annuler"
phone 56370 ecrire-system; attente; sleep 1
kill -0 "$PP" 2>/dev/null && [ ! -e "$T/run/zrecovery.annuler" ] && ok "T4 une demande restee d'avant est retiree au demarrage, sans effet" || ko "T4 zflash arrete ou demande restee"
raw 56370 END >/dev/null; phone_wait 10; locked T4
mk; phone 56380 ecrire-userdata; pret
: > "$T/run/zrecovery.annuler"; sleep 1
kill -0 "$PP" 2>/dev/null && [ -e "$T/run/zrecovery.annuler" ] && ok "T5 ecrire-userdata ne regarde pas la demande (pas d'ecran derriere)" || ko "T5 zflash arrete ou demande retiree"
raw 56380 END >/dev/null; phone_wait 10; rm -f "$T/run/zrecovery.annuler"; locked T5

fi
# U (recovery 1.2, 2026-12-12) : pistes 1, 2 et 7 de l'étude de durée
if sec U; then
echo "U empreintes (zsha256 controle contre busybox), doubles emplois, durees"
ordre() {	# les demandes vues par zflash, dans l'ordre : HASH0 HASH1 … WIPE0 …
	grep -o 'zflash: [A-Z0-9]* [0-9]* *->' "$T/phone.log" | awk '{ printf "%s%s ", $2, ($3 == "->" ? "" : $3) }'
}
seq_() { local p=$1 a=$2 b=$3 s= i; for ((i = a; i <= b; i++)); do s="$s$p$i "; done; echo "$s"; }
nr() { grep -c '^-r ' "$T/net/zsha.log" 2>/dev/null; }
j() { grep -c -- "$1" "$T/phone.log"; }
okimg() {	# okimg CAS : transfert réussi, image en place
	[ $PCC = 0 ] && echo "$PCOUT" | grep -q FLASH_USERDATA_OK && [ $PC_PHONE = 0 ] && [ "$(head8)" = "$ISHA" ] &&
		ok "$1 transfert reussi, 8 Mio = l'image" || ko "$1 PC $PCC zflash $PC_PHONE : $PCOUT"
}
NEUF="MANIFEST8388608 $(seq_ HASH 0 7)WIPE0 $(seq_ WRITE 1 7)$(seq_ HASH 1 7)WRITE0 $(seq_ HASH 1 7)END "

mk; phone 56410; pret; pc 56410; phone_wait 30
okimg U1
[ "$(j 'empreinte : zsha256 (sha2), relecture directe ; controle contre busybox : 11 blocs identiques')" = 1 ] &&
	ok "U1 zsha256 controle contre busybox (11 blocs, dont vide, abc, 1 Mio de zeros, 1 Mio + 13 non aligne, 2 Mio relus en direct), mis en service" ||
	ko "U1 controle : $(grep empreinte "$T/phone.log")"
[ "$(nr)" = 33 ] && ! grep -q "busybox sha256sum" "$T/phone.log" &&
	ok "U1 33 relectures directes par zsha256 (2 au controle, 8 + 1 + 7 + 7 + 1 + 7), aucune par busybox" || ko "U1 $(nr) relectures directes"
[ "$(ordre)" = "$NEUF" ] && ok "U1 ordre : ni HASH 0 avant WRITE 0, ni HASH 0 en verification finale ; verification avant la tranche 0 gardee" ||
	ko "U1 ordre : $(ordre) ; attendu $NEUF"
[ "$(grep -cE 'WRITE [1-7] -> WRITE [1-7] [0-9a-f]{64} ok \[[0-9]+\.[0-9]{2} s ; decompression [0-9]+\.[0-9]{2} s ; transit [0-9]+\.[0-9]{2} s ; ecriture [0-9]+\.[0-9]{2} s ; relecture [0-9]+\.[0-9]{2} s ; attente du PC [0-9]+\.[0-9]{2} s\]$' "$T/phone.log")" = 7 ] &&
	[ "$(grep -cE 'HASH [0-7] -> HASH [0-7] [0-9a-f]{64} (ok|diff|zero) \[[0-9.]+ s ; relecture [0-9.]+ s ; attente du PC [0-9.]+ s\]$' "$T/phone.log")" = 22 ] &&
	grep -qE 'pret : en attente du PC .* ; demarrage [0-9]+\.[0-9]{2} s$' "$T/phone.log" &&
	grep -qE 'durees de la session : total [0-9.]+ s ; attente du PC et reception [0-9.]+ s ; relectures [0-9.]+ s ; decompression [0-9.]+ s ; controle du transit [0-9.]+ s ; ecriture [0-9.]+ s ; empreinte : zsha256 \(sha2\)$' "$T/run/zflash.journal" &&
	ok "U1 durees au journal : demarrage, chaque demande (detail de WRITE), totaux a END" || ko "U1 durees : $(grep -E 'WRITE 3 ->|durees' "$T/phone.log")"
grep -E 'WRITE 3 ->|durees' "$T/phone.log" | sed "s/[0-9a-f]\{64\}/…/; s/^/      | /"
locked U1

mk; ZTOOL=$T/nulle-part phone 56420; pret; pc 56420; phone_wait 30
okimg U2
[ "$(j "empreinte : busybox sha256sum ($T/nulle-part absent)")" = 1 ] && [ ! -s "$T/net/zsha.log" ] &&
	grep -q 'durees de la session : .* ; empreinte : busybox sha256sum$' "$T/phone.log" &&
	ok "U2 outil absent : busybox, dit au journal" || ko "U2 $(grep empreinte "$T/phone.log")"
[ "$(ordre)" = "$NEUF" ] && ok "U2 meme ordre avec busybox" || ko "U2 ordre : $(ordre)"
locked U2

mk; ZTOOL=$B/zsha-faux phone 56430; pret; pc 56430; phone_wait 30
okimg U3
grep -q "empreinte : busybox sha256sum (zsha256 differe sur le bloc alea : 0\{64\} / " "$T/phone.log" && [ "$(nr)" = 0 ] &&
	ok "U3 outil faux sur le bloc non aligne : ecarte avant toute relecture, busybox" || ko "U3 $(grep empreinte "$T/phone.log"), $(nr) -r"
locked U3

mk; ZTOOL=$B/zsha-faux-r phone 56440; pret; pc 56440; phone_wait 30
okimg U4
[ "$(j 'empreinte : busybox sha256sum (relecture directe de zsha256 au Mio 0 : 0\{63\}1, busybox ')" = 1 ] && [ "$(nr)" = 1 ] &&
	ok "U4 outil faux en relecture directe : ecarte au Mio 0, busybox" || ko "U4 $(grep empreinte "$T/phone.log"), $(nr) -r"
locked U4

mk; : > "$T/run/zflash-busybox"; phone 56450; pret; pc 56450; phone_wait 30
okimg U5
[ "$(j "empreinte : busybox sha256sum (interrupteur $T/run/zflash-busybox present)")" = 1 ] && [ ! -s "$T/net/zsha.log" ] &&
	ok "U5 interrupteur : busybox, zsha256 jamais appele" || ko "U5 $(grep empreinte "$T/phone.log")"
locked U5

mk; ZTOOL=$B/zsha-panne phone 56460; pret; pc 56460; phone_wait 30
okimg U6
[ "$(j 'empreinte : zsha256 en echec (relecture de la tranche 4) : busybox sha256sum desormais')" = 1 ] && [ "$(nr)" = 7 ] &&
	grep -q 'durees de la session : .* ; empreinte : busybox sha256sum$' "$T/phone.log" && [ "$(ordre)" = "$NEUF" ] &&
	ok "U6 panne de zsha256 en route (7e relecture) : busybox jusqu'a la fin, note, rien saute" || ko "U6 $(grep empreinte "$T/phone.log"), $(nr) -r"
locked U6

mk; phone 56470; pret; CUT_BEFORE_W0=1 pc 56470; phone_wait 5
same_but0 && [ "$(head -c 1048576 "$T/dev/sda31" | tr -d '\000' | wc -c)" = 0 ] &&
	ok "U7 coupure juste avant la tranche 0 : tranches 1..7 en place, tranche 0 a zero" ||
	ko "U7 etat apres la coupure : PC $PCC : $PCOUT ; zflash : $(tail -n 5 "$T/phone.log")"
rm -f "$T/net/cut" "$T/net/nw"
phone 56480; pret; pc 56480; phone_wait 30
okimg U7
E7="MANIFEST8388608 $(seq_ HASH 0 7)$(seq_ HASH 1 7)WRITE0 $(seq_ HASH 1 7)END "
[ "$(ordre)" = "$E7" ] && ok "U7 reprise, tranche 0 a zero : ni WIPE0, ni tranche renvoyee, WRITE 0 sans HASH 0 avant" || ko "U7 ordre : $(ordre) ; attendu $E7"
locked U7
phone 56490; pret; pc 56490; phone_wait 30
okimg U8
E8="MANIFEST8388608 $(seq_ HASH 0 7)$(seq_ HASH 1 7)HASH0 $(seq_ HASH 1 7)END "
[ "$(ordre)" = "$E8" ] && echo "$PCOUT" | grep -q "tranche 0 deja identique" &&
	ok "U8 relance sur une image deja en place : HASH 0 garde (reprise), rien d'ecrit" || ko "U8 ordre : $(ordre) ; attendu $E8"
locked U8

[ "$(grep -c '^	ZSHA=a6d72ac7690f53be6ae46ba88506bd97302a093f7108472bd9efc3cefda06484$' "$ZF")" = 1 ] &&
	[ "$(head -c 268435456 /dev/zero | sha256sum | cut -d' ' -f1)" = a6d72ac7690f53be6ae46ba88506bd97302a093f7108472bd9efc3cefda06484 ] &&
	grep -q "^Z1=$(head -c 1048576 /dev/zero | sha256sum | cut -d' ' -f1)	" "$ZF" &&
	ok "U9 constantes de zflash : SHA-256 de 256 Mio et de 1 Mio de zeros" || ko "U9 constantes"
fi
echo
if [ $FAIL = 0 ]; then echo "TOUT OK"; else echo "ECHECS"; exit 1; fi

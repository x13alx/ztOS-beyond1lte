#!/bin/bash
# Essai à vide de kernel/beyond1lte/zmodem-b1lte.sh (marche M2 de
# docs/etudes/etude-modem.md, 2026-12-06), dans WSL, sans root, sans montage.
#
#   scripts/test-zmodem-b1lte.sh [SYSTEM] [EXTRAITS] [SHELL]
#
# SYSTEM : la sauvegarde de la partition `system` (sda25) ou une copie d'au
#   moins son premier Mio ; seul ce premier Mio est lu (dd), vers un dossier
#   temporaire. Défaut : $SAUVEGARDES/S10-beyond1lte/2026-11-22/system-sda25.img,
#   SAUVEGARDES valant ~/sauvegardes s'il n'est pas donné (sur le poste, donner
#   SAUVEGARDES=… dans l'environnement ; jamais ouvert en écriture, règle 4).
# EXTRAITS : les extractions du 2026-11-26 (docs/materiel/releves-modem.md) : system.img,
#   product.img, system_ext.img (ext4, lus par debugfs), vendor-x/ (vendor
#   déplié). Défaut : ~/src/releves-modem.
# SHELL : le shell qui lance zmodem-b1lte (dash par défaut).
#
# AUCUNE copie d'EFS, de SEC_EFS ni de CPEFS n'est donnée ni lue : le faux
# /sys les décrit seulement (nom, taille, lecture seule).
#
#   a  parts : 5 partitions trouvées par PARTNAME, tailles justes      code 0
#   b  efs d'une mauvaise taille                                       code 1
#   c  deux PARTNAME=radio                                             code 1
#   d  sec_efs pas en lecture seule : parts et root refusent           code 1
#   e  sans /etc/ztos/modem.on : load, root, up ne font rien           code 0
#   f  root : décalages de zsuper (system, vendor, product, system_ext),
#      vendor en erofs, tout en lecture seule, copies d'EFS NON faites,
#      APEX extraits (ext4), aucune écriture vers une partition          code 0
#   g  load : sim=1 par défaut, sim=0 seulement avec modem.hw, qui doit
#      donner sys_rev=0xNN sur une seule ligne (correctif 0002) ; marque
#      « loading » laissée par un plantage : pas de second chargement
#   h  up : cbd lancé avec la ligne de Samsung (essai)
#   i  libsec-ril.so absent de vendor                                  code 1
#   j  APEX abîmé (tronqué)                                            code 1
#   k  aucune partition de démarrage ni EFS nommée dans une commande
#   l  la sauvegarde n'a pas changé (taille et date)
set -u
# 0.6 (suite complète du shell 1, 2026-12-14) : les sauvegardes sont aussi
# côté Windows (A:\Sauvegardes) ; prises là si ~/sauvegardes n'existe pas.
# Toujours en lecture seule (règle 4).
if [ -z "${SAUVEGARDES:-}" ]; then
	SAUVEGARDES=$HOME/sauvegardes
fi
SYSTEM=${1:-$SAUVEGARDES/S10-beyond1lte/2026-11-22/system-sda25.img}
EXTR=${2:-$HOME/src/releves-modem}
SH=${3:-dash}
cd "$(dirname "$0")/.."
Z=$PWD/kernel/beyond1lte/zmodem-b1lte.sh
ZS=$PWD/kernel/beyond1lte/zsuper-b1lte.sh
DEBUGFS=$(command -v debugfs || echo /sbin/debugfs)
T=$(mktemp -d)
trap 'rm -rf --one-file-system "${T:?}"' EXIT
FAIL=0 NOK=0 NKO=0
ok() { NOK=$((NOK + 1)); echo "  ok  $*"; }
ko() { NKO=$((NKO + 1)); echo "  KO  $*"; FAIL=1; }
for f in "$SYSTEM" "$EXTR/system.img" "$EXTR/product.img" "$EXTR/system_ext.img" "$EXTR/vendor-x/bin/cbd"; do
	[ -e "$f" ] || { echo "absent : $f" >&2; exit 2; }
done
avant=$(stat -c '%s %Y' "$SYSTEM")

# --- le premier Mio de `system` (métadonnées LP) ---
dd if="$SYSTEM" of="$T/super-1m.img" bs=1M count=1 status=none

# --- faux /sys ---
mksys() {	# mksys DOSSIER : radio efs sec_efs cpefs system, ro sauf system
	local d=$1 i=0
	while read -r name size ro; do
		i=$((i + 1))
		mkdir -p "$d/class/block/sdz$i"
		printf 'MAJOR=8\nMINOR=%s\nDEVNAME=sdz%s\nDEVTYPE=partition\nPARTNAME=%s\n' "$i" "$i" "$name" > "$d/class/block/sdz$i/uevent"
		echo $((size / 512)) > "$d/class/block/sdz$i/size"
		echo "$ro" > "$d/class/block/sdz$i/ro"
	done <<-EOF
	radio 52428800 1
	efs 20971520 1
	sec_efs 20971520 1
	cpefs 6291456 1
	system 5976883200 1
	EOF
}
mksys "$T/sys"

# --- partitions logiques tenant lieu des montages (lecture par debugfs) ---
M=$T/mnt
mkdir -p "$M/system/system/apex" "$M/vendor/bin" "$M/vendor/lib64" "$M/vendor/odm/etc" \
	"$M/product" "$M/system_ext/etc"
for f in /system/build.prop /system/apex/com.android.runtime.apex /system/apex/com.android.i18n.apex; do
	"$DEBUGFS" -R "dump $f $M/system$f" "$EXTR/system.img" 2>/dev/null
done
"$DEBUGFS" -R "dump /etc/build.prop $M/system_ext/etc/build.prop" "$EXTR/system_ext.img" 2>/dev/null
for f in bin/cbd bin/secril_config_svc lib64/libsec-ril.so lib64/libril_sem.so build.prop odm/etc/build.prop; do
	ln -s "$EXTR/vendor-x/$f" "$M/vendor/$f"
done

envz() {	# envz NOM : variables communes d'un cas
	E=$T/c-$1
	mkdir -p "$E/etc" "$E/var" "$E/run" "$E/android"
	echo "ZMODEM_ESSAI=1 ZMODEM_SYS=${SYSC:-$T/sys} ZMODEM_ETC=$E/etc ZMODEM_VAR=$E/var ZMODEM_RUN=$E/run ZMODEM_ROOT=$E/android ZMODEM_ZSUPER=$ZS ZMODEM_SUPER=$T/super-1m.img ZMODEM_MNT=${MNTC:-$M}"
}
lance() {	# lance NOM COMMANDE : OUT, ERR, CODE
	# shellcheck disable=SC2046
	env $(envz "$1") "$SH" "$Z" "$2" > "$T/$1.out" 2> "$T/$1.err"
	CODE=$?
}

# a
lance a parts
[ $CODE = 0 ] && [ "$(wc -l < "$T/a.out")" = 5 ] && ! grep -q 'lecture_seule=non' <(grep -v '^system' "$T/a.out") &&
	ok "a parts : $(tr '\n' ';' < "$T/a.out" | sed 's/;$//')" || ko "a parts (code $CODE) : $(cat "$T/a.out" "$T/a.err")"

# b
cp -r "$T/sys" "$T/sys-b"; echo 40000 > "$T/sys-b/class/block/sdz2/size"
SYSC=$T/sys-b lance b parts
[ $CODE = 1 ] && grep -q 'efs (sdz2) : 20480000 octets, attendu 20971520' "$T/b.err" &&
	ok "b efs de mauvaise taille refusee" || ko "b (code $CODE) $(cat "$T/b.err")"

# c
cp -r "$T/sys" "$T/sys-c"; cp -r "$T/sys-c/class/block/sdz1" "$T/sys-c/class/block/sdz9"
SYSC=$T/sys-c lance c parts
[ $CODE = 1 ] && grep -q '2 partitions PARTNAME=radio' "$T/c.err" &&
	ok "c deux PARTNAME=radio refusees" || ko "c (code $CODE) $(cat "$T/c.err")"

# d
cp -r "$T/sys" "$T/sys-d"; echo 0 > "$T/sys-d/class/block/sdz3/ro"
SYSC=$T/sys-d lance d parts; c1=$CODE
SYSC=$T/sys-d envz d2 > /dev/null; touch "$T/c-d2/etc/modem.on"
SYSC=$T/sys-d lance d2 root; c2=$CODE
[ $c1 = 1 ] && [ $c2 = 1 ] && grep -q 'sec_efs n.est pas en lecture seule' "$T/d2.err" &&
	ok "d sec_efs en ecriture : parts et root refusent" || ko "d (codes $c1 $c2) $(cat "$T/d2.err")"

# e
e=0
for c in load root up; do
	lance "e$c" "$c"
	[ $CODE = 0 ] && grep -q 'modem eteint' "$T/e$c.err" && [ ! -s "$T/e$c.out" ] ||
		{ ko "e $c sans modem.on (code $CODE)"; e=1; }
done
[ $e = 1 ] || ok "e sans modem.on : load, root, up ne font rien"

# f
envz f > /dev/null; touch "$T/c-f/etc/modem.on"
lance f root
O=$T/f.out
attendu() { grep -qF -- "$1" "$O" || { ko "f ligne attendue absente : $1"; return 1; }; }
if [ $CODE = 0 ]; then
	# décalages : relevé du 2026-11-21 (secteurs de 512 octets, docs/materiel/releves-modem.md)
	attendu "losetup -r -o $((2048 * 512)) <loop> /dev/sdz5 ; mount -t ext4 -o ro <loop> $T/c-f/run/mnt/system" &&
	attendu "losetup -r -o $((2197248 * 512)) <loop> /dev/sdz5 ; mount -t erofs -o ro <loop> $T/c-f/run/mnt/vendor" &&
	attendu "losetup -r -o $((2582144 * 512)) <loop> /dev/sdz5 ; mount -t ext4 -o ro <loop> $T/c-f/run/mnt/product" &&
	attendu "losetup -r -o $((8231424 * 512)) <loop> /dev/sdz5 ; mount -t ext4 -o ro <loop> $T/c-f/run/mnt/system_ext" &&
	attendu "losetup -r -o 0 <loop> $T/c-f/var/apex/com.android.runtime.img ; mount -t ext4 -o ro" &&
	attendu "losetup -r -o 0 <loop> $T/c-f/var/apex/com.android.i18n.img ; mount -t ext4 -o ro" &&
	attendu "ln -sf /dev/sdz1 /dev/block/platform/13d60000.ufs/by-name/radio" &&
	[ "$(grep -c 'copie de .* NON faite (G1' "$O")" = 3 ] &&
		ok "f root : decalages de zsuper, montages ro, 3 copies d'EFS non faites"
	n=$(grep -c '^essai:' "$O")
	[ "$(grep -c '^essai:' "$O")" = "$(grep -c '^essai: \(mkdir\|mount\|losetup\|copie\|chown\|chmod\|chgrp\|ln\)' "$O")" ] &&
		ok "f $n actions, toutes de la liste (mkdir, mount, losetup, copie, chown, chmod, chgrp, ln)" ||
		ko "f action inattendue : $(grep '^essai:' "$O" | grep -v '^essai: \(mkdir\|mount\|losetup\|copie\|chown\|chmod\|chgrp\|ln\)')"
	# APEX : ext4, même contenu que l'extraction du 2026-11-26 (si elle est là)
	for a in runtime i18n; do
		img=$T/c-f/var/apex/com.android.$a.img
		[ "$(od -An -tx1 -j1080 -N2 "$img" | tr -d ' \n')" = 53ef ] || { ko "f apex $a pas ext4"; continue; }
		ref=$EXTR/apex/$a/apex_payload.img
		if [ -s "$ref" ]; then
			cmp -s "$img" "$ref" && ok "f apex $a : apex_payload.img extrait, identique a celui du 2026-11-26" ||
				ko "f apex $a different de $ref"
		else
			ok "f apex $a : ext4 ($(stat -c %s "$img") octets)"
		fi
	done
else
	ko "f root (code $CODE) : $(cat "$T/f.err")"
fi

# g
envz g > /dev/null; touch "$T/c-g/etc/modem.on"
lance g load; g1=$(grep -o 'insmod [^ ]*zrn-modem-b1lte.ko sim=[01]' "$T/g.out")
envz g2 > /dev/null; touch "$T/c-g2/etc/modem.on"; echo sys_rev=0xaa > "$T/c-g2/etc/modem.hw"
lance g2 load; g2=$(grep -o 'insmod [^ ]*zrn-modem-b1lte.ko sim=[01] sys_rev=0xaa$' "$T/g2.out"); g2=${g2% sys_rev=0xaa}
envz g4 > /dev/null; touch "$T/c-g4/etc/modem.on" "$T/c-g4/etc/modem.hw"
lance g4 load; g4=$CODE
envz g5 > /dev/null; touch "$T/c-g5/etc/modem.on"; printf 'sys_rev=0x99\nsys_rev=0xaa\n' > "$T/c-g5/etc/modem.hw"
lance g5 load; g5=$CODE
envz g3 > /dev/null; touch "$T/c-g3/etc/modem.on" "$T/c-g3/var/loading"
lance g3 load; g3=$CODE
[ "${g1##*=}" = 1 ] && [ "${g2##*=}" = 0 ] && [ $g3 = 1 ] && ! grep -q insmod "$T/g3.out" &&
	[ $g4 = 1 ] && ! grep -q insmod "$T/g4.out" && [ $g5 = 1 ] && ! grep -q insmod "$T/g5.out" &&
	ok "g load : sim=1 par defaut, sim=0 sys_rev=0xaa avec modem.hw, refus sans sys_rev ou avec deux lignes, pas de second chargement apres « loading »" ||
	ko "g ($g1 / $g2 / code $g3 / $g4 / $g5)"

# h
envz h > /dev/null; touch "$T/c-h/etc/modem.on"
lance h up
[ $CODE = 0 ] && grep -qF "/vendor/bin/cbd -d -tss310 -bm -mm -P platform/13d60000.ufs/by-name/radio" "$T/h.out" &&
	grep -qF "LD_LIBRARY_PATH=/apex/com.android.i18n/lib64:/apex/com.android.runtime/lib64 (cbd)" "$T/h.out" &&
	ok "h up : cbd (ligne de init.baseband.rc)" || ko "h (code $CODE) $(cat "$T/h.err")"

# i
cp -r "$M" "$T/mnt-i"; rm "$T/mnt-i/vendor/lib64/libsec-ril.so"
envz i > /dev/null; touch "$T/c-i/etc/modem.on"
MNTC=$T/mnt-i lance i root
[ $CODE = 1 ] && grep -q 'absent : vendor/lib64/libsec-ril.so' "$T/i.err" &&
	ok "i libsec-ril.so absent : refuse" || ko "i (code $CODE) $(cat "$T/i.err")"

# j
cp -r "$M" "$T/mnt-j"; truncate -s 4096 "$T/mnt-j/system/system/apex/com.android.i18n.apex"
envz j > /dev/null; touch "$T/c-j/etc/modem.on"
MNTC=$T/mnt-j lance j root
[ $CODE = 1 ] && grep -q 'com.android.i18n' "$T/j.err" && [ ! -e "$T/c-j/var/apex/com.android.i18n.img" ] &&
	ok "j apex abime : refuse, rien laisse" || ko "j (code $CODE) $(cat "$T/j.err")"

# k
if cat "$T"/*.out | grep -E '^essai:' | grep -qiE 'sboot|bootloader|up_param|param|/dev/sdz[234]\b|of=/dev|dd '; then
	ko "k une commande nomme une partition de demarrage ou EFS : $(cat "$T"/*.out | grep -iE 'sboot|bootloader|param|sdz[234]|of=/dev|dd ' | head -3)"
else
	ok "k aucune commande ne nomme une partition de demarrage, EFS ou un dd"
fi

# l
[ "$(stat -c '%s %Y' "$SYSTEM")" = "$avant" ] && ok "l sauvegarde de system inchangee" || ko "l sauvegarde modifiee"

# bilan pour scripts/tests-rapides.sh (dernière ligne, « == N OK, N KO »)
[ $FAIL = 0 ] && echo "TEST_ZMODEM_B1LTE_OK ($SH)" || echo "TEST_ZMODEM_B1LTE_KO ($SH)"
echo "== $NOK OK, $NKO KO (test-zmodem-b1lte, $SH)"
[ $FAIL = 0 ]

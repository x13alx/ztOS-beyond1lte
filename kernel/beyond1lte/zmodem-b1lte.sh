#!/bin/sh
# Provenance : omonullos-beyondx (https://github.com/urinbayevoff/omonullos-beyondx, GPL-3.0), commit b05e159, kernel/beyondx/zmodem.sh
#
# zmodem-b1lte : modem LTE du Galaxy S10 (beyond1lte, S5000AP intégré) sous
# ztOS : module zrn-modem-b1lte.ko, racine Android en lecture seule depuis la
# partition `system` d'Evolution X (voie 1), puis cbd et rild-lite de Samsung
# dans cette racine. Adapté pour ztOS beyond1lte le 2026-12-06 (marche M2 de
# docs/etudes/etude-modem.md) depuis zmodem.sh de beyondx. CHANGÉ :
#   - partitions cherchées par PARTNAME, une seule par nom, taille vérifiée
#     (règle 12) ; EFS, SEC_EFS, CPEFS et radio doivent être en lecture seule
#     (zufs-b1lte) ;
#   - system, vendor, product, system_ext : partitions logiques de `system`
#     (décalages de zsuper-b1lte, relus à chaque fois), loop -r, montage ro ;
#   - APEX com.android.runtime et com.android.i18n : ce sont des .apex
#     (zip) sous Evolution X : apex_payload.img extrait une fois dans
#     /var/lib/zmodem/apex, monté en lecture seule ;
#   - rien du S5100 (ni pcie-exynos9820-ch1.ko, ni cpboot-daemon5g, ni
#     radio2, ni modem_boot_spi) ;
#   - éteint par défaut : rien ne se fait sans /etc/ztos/modem.on (comme
#     gpu.on) ; le module se charge en SIMULATION (sim=1 : aucune écriture
#     matérielle, zrn_sim.c) sauf si /etc/ztos/modem.hw existe ; cbd et la
#     RIL refusent de partir tant que le module est en simulation ;
#   - textes en français, en ASCII (console).
#
#   zmodem-b1lte parts   liste radio, efs, sec_efs, cpefs, system : nom,
#                        taille, lecture seule (lit /sys seulement)
#   zmodem-b1lte load    charge zrn-modem-b1lte.ko et zrn_drb.ko (une fois ;
#                        marque « loading » contre un second chargement
#                        après un plantage : on redémarre, jamais de rmmod)
#   zmodem-b1lte root    monte la racine Android dans /run/android
#   zmodem-b1lte props   zprops au premier plan (propriétés d'Android)
#   zmodem-b1lte ril     secril_config_svc puis rild-lite au premier plan
#   zmodem-b1lte up      load, root, puis cbd au premier plan
#   zmodem-b1lte down    arrête cbd, démonte la racine (le module reste)
#
# EFS, SEC_EFS et CPEFS ne sont JAMAIS écrits (garde-fou G1) : cbd et la RIL
# ne voient que des copies, faites une fois, sur le téléphone seulement, de
# la partition (en lecture seule) vers /var/lib/zmodem (root, 0600). Aucune
# copie ne quitte le téléphone. radio est lu, jamais écrit. Aucune partition
# de démarrage n'est ouverte (G3).
#
# Variables d'ESSAI (scripts/test-zmodem-b1lte.sh, sur le PC) :
#   ZMODEM_ESSAI=1    rien n'est fait : chaque commande qui changerait
#                     quelque chose (insmod, losetup, mount, chown, dd,
#                     chroot...) est écrite « essai: ... » sur la sortie ;
#                     les copies d'EFS ne sont ni faites ni lues
#   ZMODEM_SYS        à la place de /sys ; ZMODEM_ETC de /etc/ztos ;
#   ZMODEM_VAR        de /var/lib/zmodem ; ZMODEM_RUN de /run/zmodem ;
#   ZMODEM_ROOT       de /run/android ; ZMODEM_ZSUPER de zsuper ;
#   ZMODEM_ZPROPS     de /usr/local/bin/zprops ; ZMODEM_MODDIR du dossier
#                     des modules (/usr/local/lib/zboot) ;
#   ZMODEM_SUPER      un fichier (copie du début de `system`) donné à zsuper ;
#   ZMODEM_MNT        un dossier avec system/ vendor/ product/ system_ext/
#                     tenant lieu des partitions logiques montées
set -u
SYS=${ZMODEM_SYS:-/sys}
ETC=${ZMODEM_ETC:-/etc/ztos}
V=${ZMODEM_VAR:-/var/lib/zmodem}
RUN=${ZMODEM_RUN:-/run/zmodem}
R=${ZMODEM_ROOT:-/run/android}
MODDIR=${ZMODEM_MODDIR:-/usr/local/lib/zboot}
ZPROPS=${ZMODEM_ZPROPS:-/usr/local/bin/zprops}
ZSUPER=${ZMODEM_ZSUPER:-$(command -v zsuper || command -v zsuper-b1lte || echo /bin/zsuper)}
ESSAI=${ZMODEM_ESSAI:-0}
MOD=$MODDIR/zrn-modem-b1lte.ko
DRB=$MODDIR/zrn_drb.ko
MARK=$V/loading
# groupes de la RIL et de cbd (init.baseband.rc de Samsung, comme BX)
GROUPS_RIL=1001,2001,3003,9998,1005,1015,1028,2000,1000,1007

# PARTNAME et taille en octets (copies du 2026-11-21, MANIFEST 9/9 ;
# system : relevé du 2026-11-21, blockdev)
SIZES="radio 52428800
efs 20971520
sec_efs 20971520
cpefs 6291456
system 5976883200"
# partitions logiques de `system` et leur système de fichiers (Evolution X 11.11)
LOGIQUES="system ext4
vendor erofs
product ext4
system_ext ext4"
# fichiers sans lesquels ni cbd ni la RIL ne partent (relus le 2026-11-26)
REQUIS="vendor/bin/cbd
vendor/bin/secril_config_svc
vendor/lib64/libsec-ril.so
vendor/lib64/libril_sem.so
vendor/build.prop
system/system/build.prop
system/system/apex/com.android.runtime.apex
system/system/apex/com.android.i18n.apex"

log() {
	echo "zmodem: $*" >&2
	[ "$ESSAI" = 1 ] || { [ -w /dev/kmsg ] && echo "zboot| modem: $*" > /dev/kmsg; }
	return 0
}
die() { log "$*"; exit 1; }
# une commande qui change quelque chose : faite, ou écrite en essai
run() {
	if [ "$ESSAI" = 1 ]; then echo "essai: $*"; return 0; fi
	"$@"
}

allume() {
	[ -e "$ETC/modem.on" ] && return 0
	log "modem eteint ($ETC/modem.on absent) : rien n'est fait"
	exit 0
}

# part NOM : /dev/<x> de LA partition PARTNAME=NOM, taille vérifiée
part() {
	n=0 dev=
	for u in "$SYS"/class/block/*/uevent; do
		[ -r "$u" ] && grep -qx "PARTNAME=$1" "$u" || continue
		n=$((n + 1)); dev=$(sed -n 's/^DEVNAME=//p' "$u")
	done
	[ $n = 1 ] || { log "$n partitions PARTNAME=$1 (il en faut une)"; return 1; }
	want=$(echo "$SIZES" | sed -n "s/^$1 //p")
	got=$(( $(cat "$SYS/class/block/$dev/size") * 512 ))
	[ "$got" = "$want" ] || { log "$1 ($dev) : $got octets, attendu $want"; return 1; }
	if [ "$ESSAI" != 1 ]; then
		[ "$(blockdev --getsize64 "/dev/$dev")" = "$want" ] || { log "$1 : taille de /dev/$dev inattendue"; return 1; }
	fi
	echo "/dev/$dev"
}
# lecture seule (zufs) : obligatoire pour EFS, SEC_EFS, CPEFS, radio
lecture_seule() {
	d=${1#/dev/}
	[ "$(cat "$SYS/class/block/$d/ro" 2>/dev/null)" = 1 ] || return 1
	[ "$ESSAI" = 1 ] || [ "$(blockdev --getro "$1")" = 1 ]
}

parts() {
	bad=0
	echo "$SIZES" | { while read -r name size; do
		p=$(part "$name") || { bad=1; continue; }
		ro=non; lecture_seule "$p" && ro=oui
		echo "$name $p $size lecture_seule=$ro"
		[ $ro = oui ] || [ "$name" = system ] || bad=1
	done; exit $bad; }
}

load() {
	[ -e "$SYS/module/zrn_modem_b1lte" ] && { log "module deja charge"; return 0; }
	run mkdir -p "$V"
	if [ -e "$MARK" ]; then
		log "le dernier chargement n'a pas abouti : pas de nouvel essai ($MARK)"
		return 1
	fi
	sim=1 rev=; [ -e "$ETC/modem.hw" ] && sim=0
	[ $sim = 1 ] && log "module en simulation (sim=1) : aucune ecriture materielle"
	if [ $sim = 0 ]; then
		# révision de la carte donnée au CP (correctif 0002) : une seule
		# ligne « sys_rev=0xNN » dans modem.hw, sinon rien n'est chargé
		rev=$(sed -n 's/^sys_rev=\(0x[0-9a-f][0-9a-f]\)$/\1/p' "$ETC/modem.hw")
		[ -n "$rev" ] && [ "$(grep -c . "$ETC/modem.hw")" = 1 ] ||
			{ log "$ETC/modem.hw sans « sys_rev=0xNN » (une ligne) : rien n'est charge"; return 1; }
		log "module en mode REEL (sim=0, sys_rev=$rev, $ETC/modem.hw)"
	fi
	run touch "$MARK"; run sync
	run insmod "$MOD" sim=$sim ${rev:+sys_rev=$rev} || { log "le module ne s'est pas charge"; run rm -f "$MARK"; return 1; }
	run sleep 2
	run rm -f "$MARK"; run sync
	# /dev/drb pour la RIL
	[ -c /dev/drb ] || run insmod "$DRB" || log "zrn_drb.ko ne s'est pas charge"
	# ueventd.rc de Samsung : radio (1001) possède les périphériques du modem
	run chown 1000:1001 /dev/umts_boot0 /dev/umts_ipc0 /dev/umts_ipc1 /dev/umts_rfs0 \
		/dev/umts_csd /dev/umts_ramdump0 /dev/umts_cass /dev/ipc_loopback0
	run chown 1001:1001 /dev/umts_dm0 /dev/umts_router /dev/drb
	run chmod 0660 /dev/umts_boot0 /dev/umts_ipc0 /dev/umts_ipc1 /dev/umts_rfs0 \
		/dev/umts_csd /dev/umts_ramdump0 /dev/umts_cass /dev/umts_dm0 /dev/umts_router
}

en_simulation() {
	[ "$(cat "$SYS/module/zrn_modem_b1lte/parameters/sim" 2>/dev/null)" != N ]
}

# copie NOM FICHIER : une fois, de la partition en lecture seule ; jamais en essai
copie() {
	[ -s "$V/$2" ] && return 0
	p=$(part "$1") || return 1
	lecture_seule "$p" || { log "$1 n'est pas en lecture seule : pas de copie"; return 1; }
	if [ "$ESSAI" = 1 ]; then
		echo "essai: copie de $1 vers $V/$2 NON faite (G1 : seulement sur le telephone)"
		return 0
	fi
	( umask 077; dd if="$p" of="$V/$2.tmp" bs=1M status=none ) && mv "$V/$2.tmp" "$V/$2" ||
		{ rm -f "$V/$2.tmp"; log "copie de $1 impossible"; return 1; }
}

# apex NOM : apex_payload.img de system/apex/NOM.apex, extrait une fois
apex() {
	src=$MNT/system/system/apex/$1.apex
	dst=$V/apex/$1.img
	[ -s "$src" ] || { log "$1.apex absent"; return 1; }
	sum=$(sha256sum "$src" | cut -d' ' -f1)
	if [ -s "$dst" ] && [ "$(cat "$dst.source" 2>/dev/null)" = "$sum" ]; then
		echo "$dst"; return 0
	fi
	mkdir -p "$V/apex"
	if command -v unzip >/dev/null; then
		unzip -p "$src" apex_payload.img > "$dst.tmp"
	else
		bsdtar -xOf "$src" apex_payload.img > "$dst.tmp"
	fi || { rm -f "$dst.tmp"; log "$1 : apex_payload.img illisible"; return 1; }
	# ext4 : 0xef53 à l'octet 1080
	[ "$(od -An -tx1 -j1080 -N2 "$dst.tmp" | tr -d ' \n')" = 53ef ] ||
		{ rm -f "$dst.tmp"; log "$1 : apex_payload.img n'est pas un ext4"; return 1; }
	mv "$dst.tmp" "$dst" && echo "$sum" > "$dst.source"
	echo "$dst"
}

# monte une image (fichier ou partition + décalage) en lecture seule
monte_ro() {	# monte_ro SOURCE DECALAGE TYPE CIBLE
	run mkdir -p "$4"
	if [ "$ESSAI" = 1 ]; then
		echo "essai: losetup -r -o $2 <loop> $1 ; mount -t $3 -o ro <loop> $4"
		return 0
	fi
	mountpoint -q "$4" && return 0
	L=$(losetup -f) || { log "pas de loop libre"; return 1; }
	losetup -r -o "$2" "$L" "$1" || { log "losetup -r $1 a echoue"; return 1; }
	[ "$(blockdev --getro "$L")" = 1 ] || { losetup -d "$L"; log "$L n'est pas en lecture seule"; return 1; }
	mount -t "$3" -o ro "$L" "$4" || { losetup -d "$L"; log "montage de $4 impossible"; return 1; }
}

root() {
	if [ "$ESSAI" != 1 ] && mountpoint -q "$R/data" && [ -d "$R/system/bin" ]; then return 0; fi
	[ "$ESSAI" = 1 ] || { mountpoint -q "$R" && umount -Rl "$R"; }
	# --- partitions logiques de `system`, en lecture seule ---
	S=$(part system) || return 1
	if [ -n "${ZMODEM_SUPER:-}" ]; then tab=$("$ZSUPER" "$ZMODEM_SUPER"); else tab=$("$ZSUPER"); fi ||
		{ log "zsuper : metadonnees illisibles"; return 1; }
	MNT=${ZMODEM_MNT:-$RUN/mnt}
	echo "$LOGIQUES" | { while read -r name fs; do
		off=$(echo "$tab" | sed -n "s/^$name \([0-9]*\) [0-9]*$/\1/p")
		case "$off" in ''|*[!0-9]*) log "zsuper : pas de $name"; exit 1 ;; esac
		monte_ro "$S" "$off" "$fs" "$RUN/mnt/$name" || exit 1
	done; } || return 1
	for f in $REQUIS; do
		[ -s "$MNT/$f" ] || { log "absent : $f"; return 1; }
	done
	rt=$(apex com.android.runtime) && i18n=$(apex com.android.i18n) || return 1
	# --- la racine ---
	run mkdir -p "$R"
	run mount -t tmpfs -o mode=755,size=1m tmpfs "$R"
	run mkdir -p "$R/system" "$R/vendor" "$R/product" "$R/system_ext" \
		"$R/apex/com.android.runtime" "$R/apex/com.android.i18n" "$R/dev" "$R/proc" \
		"$R/sys" "$R/data" "$R/tmp" "$R/efs" "$R/mnt/vendor/efs" "$R/mnt/vendor/cpefs"
	run mount --bind "$MNT/system/system" "$R/system"
	run mount --bind "$MNT/vendor" "$R/vendor"
	run mount --bind "$MNT/product" "$R/product"
	run mount --bind "$MNT/system_ext" "$R/system_ext"
	monte_ro "$rt" 0 ext4 "$R/apex/com.android.runtime" || return 1
	monte_ro "$i18n" 0 ext4 "$R/apex/com.android.i18n" || return 1
	run mount --rbind /dev "$R/dev"
	run mount -t proc proc "$R/proc"
	run mount --rbind /sys "$R/sys"
	run mount --make-rslave "$R/dev"
	run mount --make-rslave "$R/sys"
	# init.vendor.rilcommon.rc : la RIL garde ses fichiers ici (USERDATA)
	run mkdir -p "$V/data/vendor/secradio" "$V/data/vendor/log/err" "$V/data/log" "$V/data/zril"
	run chown 1001:1001 "$V/data/vendor/secradio"
	run chmod 0770 "$V/data/vendor/secradio"
	run mount --bind "$V/data" "$R/data"
	run ln -s system/bin "$R/bin"
	run ln -s system/etc "$R/etc"
	# EFS, SEC_EFS, CPEFS : des copies (G1), jamais les partitions
	copie efs efs.img && copie sec_efs sec_efs.img && copie cpefs cpefs.img || return 1
	run mount -o loop,nosuid,nodev,noatime "$V/sec_efs.img" "$R/efs" || return 1
	run mount -o loop,nosuid,nodev,noatime "$V/efs.img" "$R/mnt/vendor/efs" || return 1
	run mount -o loop,nosuid,nodev,noatime "$V/cpefs.img" "$R/mnt/vendor/cpefs" || return 1
	# cbd -P platform/13d60000.ufs/by-name/radio, comme Samsung ; radio en lecture
	rad=$(part radio) && lecture_seule "$rad" || { log "radio introuvable ou pas en lecture seule"; return 1; }
	run mkdir -p /dev/block/platform/13d60000.ufs/by-name
	run ln -sf "$rad" /dev/block/platform/13d60000.ufs/by-name/radio
	run ln -sf "$rad" /dev/mbin0
	run chgrp 1001 "$rad"
	run chmod 0640 "$rad"
	log "racine android prete dans $R"
}

case "${1:-}" in
parts)	parts ;;
load)	allume; load ;;
root)	allume; root ;;
up)
	allume
	load && root || exit 1
	en_simulation && [ "$ESSAI" != 1 ] && die "module en simulation : cbd n'est pas lance"
	[ "$ESSAI" != 1 ] && pgrep -f -- "cbd -d -tss310" >/dev/null && exit 0
	# comme pour la RIL (15.7, voie L1) : sans /linkerconfig, le lieur ne
	# trouve les bibliotheques des APEX que par ce chemin
	export LD_LIBRARY_PATH=/apex/com.android.i18n/lib64:/apex/com.android.runtime/lib64
	[ "$ESSAI" != 1 ] || echo "essai: LD_LIBRARY_PATH=$LD_LIBRARY_PATH (cbd)"
	run chroot --groups=$GROUPS_RIL "$R" \
		/vendor/bin/cbd -d -tss310 -bm -mm -P platform/13d60000.ufs/by-name/radio
	;;
props)
	allume
	root || exit 1
	M=${ZMODEM_MNT:-$RUN/mnt}
	run "$ZPROPS" -p "$V/persist.prop" "$M/system/system/build.prop" \
		"$M/system_ext/etc/build.prop" "$M/vendor/build.prop" \
		"$M/vendor/odm/etc/build.prop" "$V/boot.prop"
	;;
ril)
	allume
	load && root || exit 1
	en_simulation && [ "$ESSAI" != 1 ] && die "module en simulation : la RIL n'est pas lancee"
	[ "$ESSAI" = 1 ] || [ -e /dev/__properties__ ] || die "zprops d'abord (zmodem-b1lte props)"
	[ "$ESSAI" = 1 ] || [ -x "$V/data/zril/rild-lite" ] || die "rild-lite absent ($V/data/zril)"
	export LD_LIBRARY_PATH=/apex/com.android.i18n/lib64:/apex/com.android.runtime/lib64
	run chroot --userspec=1001:1001 "$R" /vendor/bin/secril_config_svc NetworkConfig
	run chroot --groups=$GROUPS_RIL "$R" /data/zril/rild-lite
	# le code de retour reste au journal (2026-12-07 : rild-lite arrêté sans trace)
	c=$?; echo "# rild-lite : fin, code $c$([ $c -le 128 ] || echo " (signal $((c - 128)))")"
	;;
binder)
	# voie V2 (docs/etudes/etude-modem.md 17) : binderfs monté comme le fait l'init
	# d'Android (mount binder, chmod 0666, liens /dev/binder...). $R/dev est
	# /dev : rien n'est écrit sur le disque, tout disparaît au redémarrage.
	allume
	[ "$ESSAI" = 1 ] || grep -qw binder /proc/filesystems || die "noyau sans binder (BOOT construit sans BINDER=1)"
	if [ "$ESSAI" = 1 ] || ! mountpoint -q /dev/binderfs; then
		run mkdir -p /dev/binderfs
		run mount -t binder binder /dev/binderfs || die "montage de binderfs impossible"
	fi
	for b in binder hwbinder vndbinder; do
		[ "$ESSAI" = 1 ] || [ -c "/dev/binderfs/$b" ] || die "/dev/binderfs/$b absent"
		run chmod 0666 "/dev/binderfs/$b"
		run ln -sfn "binderfs/$b" "/dev/$b"
	done
	log "binderfs monte : /dev/binder, /dev/hwbinder, /dev/vndbinder"
	;;
svc)
	# une transaction d'essai vers le servicemanager : la liste des services
	# (outil « service » d'Android), 10 s au plus ; lecture seule
	allume
	root || exit 1
	run timeout 10 chroot "$R" /system/bin/sh -c "LD_LIBRARY_PATH=/apex/com.android.i18n/lib64:/apex/com.android.runtime/lib64 exec /system/bin/service list"
	;;
prop)
	# prop NOM VALEUR : une propriété d'Android, par le setprop de la racine
	allume
	root || exit 1
	case ${2:-}:${3:-} in servicemanager.ready:true) ;; *) die "prop : seul « servicemanager.ready true » est permis" ;; esac
	run chroot "$R" /system/bin/setprop "$2" "$3"
	;;
sm | smv | vsm)
	# servicemanager (/dev/binder) ou vndservicemanager (/dev/vndbinder)
	# d'Evolution X, au premier plan, avec le faux libselinux (zselinux.c).
	# smv : le binaire du vendor sur /dev/binder (il prend le périphérique en
	# argument), repli quand celui d'Android abandonne (2026-12-07, #83)
	allume
	root || exit 1
	[ "$ESSAI" = 1 ] || [ -e /dev/__properties__ ] || die "zprops d'abord (zmodem-b1lte props)"
	[ "$ESSAI" = 1 ] || [ -r "$V/data/zril/libzselinux.so" ] || die "libzselinux.so absent ($V/data/zril)"
	case $1 in
	sm) [ "$ESSAI" = 1 ] || [ -c /dev/binder ] || die "/dev/binder absent (zmodem-b1lte binder)"
		x="/system/bin/servicemanager" ;;
	smv) [ "$ESSAI" = 1 ] || [ -c /dev/binder ] || die "/dev/binder absent (zmodem-b1lte binder)"
		x="/vendor/bin/vndservicemanager /dev/binder" ;;
	*) [ "$ESSAI" = 1 ] || [ -c /dev/vndbinder ] || die "/dev/vndbinder absent (zmodem-b1lte binder)"
		x="/vendor/bin/vndservicemanager /dev/vndbinder" ;;
	esac
	run chroot "$R" /system/bin/sh -c "LD_LIBRARY_PATH=/apex/com.android.i18n/lib64:/apex/com.android.runtime/lib64 LD_PRELOAD=/data/zril/libzselinux.so exec $x"
	;;
down)
	run pkill -x cbd
	run pkill -x servicemanager
	run pkill -x vndservicemanager
	if [ "$ESSAI" = 1 ] || mountpoint -q /dev/binderfs; then
		run rm -f /dev/binder /dev/hwbinder /dev/vndbinder
		run umount /dev/binderfs
	fi
	# nos loops seulement (APEX et partitions logiques), pas ceux des autres
	loops=$(awk -v r="$R/apex/" -v m="$RUN/mnt/" \
		'index($2, r) == 1 || index($2, m) == 1 { if ($1 ~ /^\/dev\/loop/) print $1 }' /proc/mounts)
	run umount -R "$R" || run umount -Rl "$R"
	for n in system vendor product system_ext; do run umount "$RUN/mnt/$n"; done
	for l in $loops; do run losetup -d "$l"; done
	;;
*)	echo "usage : zmodem-b1lte parts|load|root|props|binder|sm|smv|vsm|svc|prop|ril|up|down" >&2; exit 2 ;;
esac

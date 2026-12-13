#!/bin/sh
# Provenance : omonullos-beyondx (https://github.com/urinbayevoff/omonullos-beyondx, GPL-3.0), commit b05e159, kernel/beyondx/zufs.sh
#
# zufs-b1lte : UFS interne du Galaxy S10 (beyond1lte), en LECTURE SEULE, sauf la
# racine de ztOS (PARTNAME=userdata) dans les modes root et lock.
# Adapté pour ztOS beyond1lte (étape 8, 2026-11-21) depuis zufs.sh de
# beyondx : mêmes contrôles d'horloges, même chargement du module ; RETIRÉS :
# « zufs root » et rootrw de l'original et « zufs check » (lisait le début
# d'une partition). AJOUTÉ : une mise en lecture seule faite par le noyau
# lui-même à l'apparition de chaque disque (/proc/sys/kernel/hotplug), puis
# une vérification par blockdev --getro.
# Modifié le 2026-11-22 (étape 7 du plan d'installation, section 2.4 de
# docs/procedures/installation-ztos.md, validée par x13alx) : modes « root » et « lock »
# réécrits pour ztOS ; rien de commun avec le « zufs root » de beyondx.
#
#   zufs          vérifie BLK_FSYS1, installe la protection, charge
#                 ufs-exynos9820.ko, met CHAQUE sd* en lecture seule,
#                 vérifie, liste
#   zufs ro       remet tout en lecture seule et revérifie
#   zufs list     liste : périphérique, nom (PARTNAME), taille, ro
#   zufs root     (initramfs, profil root) : comme « zufs », puis cherche LA
#                 partition PARTNAME=userdata (une seule, de USERDATA_SIZE
#                 octets), rend écrivables CETTE partition et SON disque
#                 SEULEMENT, et vérifie que tous les autres sd* restent en
#                 lecture seule. Au moindre écart : tout est remis en lecture
#                 seule, code 1. Le disque doit être écrivable pour que la
#                 partition le soit (noyau 7.1, get_disk_ro, blkdev.h l.821).
#   zufs lock     (racine, zufs-root.service, après systemd-remount-fs et
#                 l'agrandissement du premier démarrage) : remet le disque et
#                 userdata en lecture seule (le système de fichiers déjà monté
#                 continue d'écrire : bio_check_ro ne fait qu'avertir,
#                 blk-core.c l.523), puis vérifie getro=1 et ro=1 sur TOUS
#                 les sd*. Sinon code 1 (le service force le redémarrage).
#   zufs flash    (image de secours, pour zflash seulement ; étape 8,
#                 2026-11-22) : comme « zufs root », mais refuse si une
#                 partition de l'UFS est montée. « zufs ro » remet le verrou.
#   zufs flashok  (zflash, avant CHAQUE dd) : sans rien changer, vérifie que
#                 l'état de « zufs flash » tient toujours (userdata unique et
#                 de la bonne taille, exceptions de $RUN/zufs.rw, tout le
#                 reste en lecture seule) ; écrit alors en dernière ligne
#                 ZUFS_TARGET=/dev/<partition userdata>. Sinon code 1.
#   zufs system   (recovery, pour « zflash ecrire-system » seulement ;
#                 2026-12-12) : comme « zufs flash », mais la partition
#                 rendue écrivable est PARTNAME=system (une seule, de
#                 SYSTEM_SIZE octets), avec son disque. userdata reste en
#                 lecture seule, comme tout le reste.
#   zufs systemok (zflash, avant CHAQUE dd) : comme « flashok », pour
#                 l'état laissé par « zufs system ».
#                 flashok et systemok n'écrivent RIEN dans le journal du noyau
#                 quand tout est conforme (2026-12-12, recovery 1.2 : zdata les
#                 appelle à chaque relecture, plus de quarante fois par seconde
#                 pendant l'effacement) ; une alerte, elle, y va toujours.
#   zufs block    (appelé par le noyau, pas à la main) : un événement
#                 « add » d'un bloc sd* -> blockdev --setro tout de suite,
#                 sauf les deux noms laissés écrivables par « zufs root »
#                 (fichier $RUN/zufs.rw, retiré par « zufs lock »)
#
# Ce script ne lit JAMAIS le contenu d'un disque : seulement /sys et les
# ioctl de blockdev (BLKROSET, BLKROGET, BLKGETSIZE64). Rien n'est monté.
# Seul le noyau lit lui-même la table de partitions de chaque LU, LU de
# démarrage compris, quand il les découvre.
#
# Pourquoi tous les disques en lecture seule : EFS, et les LU de démarrage
# (sboot, bootloader...) sont sur ce composant (CLAUDE.md, règles 1, 2, 4).
# userdata est cherchée par son nom et sa taille, jamais par un chemin
# sdXN (règle 12).
#
# BLK_FSYS1 (zufs.sh de beyondx) : pas de domaine d'alimentation propre,
# mais ses horloges passent par deux portes de CMU_TOP et quatre de
# CMU_FSYS1 ; une lecture dans un bloc sans horloge bloque le bus sans
# message. Chaque lecture est donc notée d'abord dans /dev/pmsg0 (lisible
# après un reset du watchdog dans /sys/fs/pstore/pmsg-ramoops-0), et rien
# n'est chargé si une porte est fermée. Adresses : cmucal-sfr.c de Samsung
# (CMU_TOP 0x1a240000, CMU_FSYS1 0x13c00000), ufs-exynos.h (PMU
# UFS_PHY_CONTROL 0x724) ; hôte UFS 0x13d60000 (releves/06-live.dts l.7615,
# mêmes adresses que kernel/beyond1lte/exynos9820.dtsi).
#
# Variables de TEST seulement (scripts/test-zufs-b1lte.sh) : ZUFS_SYS (à la
# place de /sys), ZUFS_DEV (à la place de /dev ; les nœuds n'y sont alors
# pas des périphériques bloc), ZUFS_RUN (à la place de /run), ZUFS_HOTPLUG
# (à la place de /proc/sys/kernel/hotplug), ZUFS_MOUNTS (à la place de
# /proc/mounts), ZUFS_BB (à la place de /bin/busybox), ZUFS_KMSG (à la place
# de /dev/kmsg).
# Messages en ASCII.

SYS=${ZUFS_SYS:-/sys}
DEV=${ZUFS_DEV:-/dev}
RUN=${ZUFS_RUN:-/run}
HOTPLUG=${ZUFS_HOTPLUG:-/proc/sys/kernel/hotplug}
MOUNTS=${ZUFS_MOUNTS:-/proc/mounts}
BB=${ZUFS_BB:-/bin/busybox}
KMSG=${ZUFS_KMSG:-/dev/kmsg}
MOD=/lib/modules/zboot/ufs-exynos9820.ko
HOST=$SYS/bus/platform/devices/13d60000.ufs
RW=$RUN/zufs.rw	# « disque partition » laissés écrivables par zufs root
USERDATA_SIZE=119126622208	# sda31 « userdata », relevé du 2026-11-22 (blockdev)
SYSTEM_SIZE=5976883200	# « system », 11 673 600 secteurs (PIT du paquet HWC1 et relevé du 2026-12-12)

# --- appelé par le noyau pour chaque événement (kernel/hotplug) ---------
# argv[1] = sous-système ; ACTION et DEVNAME dans l'environnement. Le nœud
# /dev existe déjà (devtmpfs le crée avant l'événement).
if [ "$1" = block ]; then
	case "$ACTION:$DEVNAME" in
	add:sd*)
		keep=
		[ -r "$RW" ] && read -r keep < "$RW"
		case " $keep " in
		*" $DEVNAME "*)
			echo "zboot| zufs: $DEVNAME ajoute, laisse ecrivable (zufs root)" 2>/dev/null >> "$KMSG"
			;;
		*)
			if $BB blockdev --setro "$DEV/$DEVNAME" 2>/dev/null; then r=ok; else r=ECHEC; fi
			echo "zboot| zufs: $DEVNAME ajoute, setro $r" 2>/dev/null >> "$KMSG"
			;;
		esac
		;;
	esac
	exit 0
fi
USAGE="usage : zufs [ro|list|root|lock|flash|flashok|system|systemok]"
[ $# -le 1 ] || { echo "$USAGE" >&2; exit 2; }
case "$1" in ""|ro|list|root|lock|flash|flashok|system|systemok) ;; *) [ -z "$ACTION" ] && { echo "$USAGE" >&2; exit 2; }; exit 0 ;; esac
MODE=${1:-}
# la partition que le mode peut ouvrir : system pour system et systemok,
# userdata pour tous les autres ; jamais les deux à la fois
case "$MODE" in
system|systemok) TNAME=system TSIZE=$SYSTEM_SIZE ;;
*) TNAME=userdata TSIZE=$USERDATA_SIZE ;;
esac

pm() {
	echo "$*" > /dev/pmsg0 2>/dev/null
}

say() {
	echo "zufs: $*"
	echo "zboot| zufs: $*" 2>/dev/null >> "$KMSG"
}

# fine() : ce qui est conforme. Dans les modes de contrôle (flashok,
# systemok), rien n'en va au journal du noyau : seulement la sortie.
QUIET=
fine() {
	if [ -n "$QUIET" ]; then echo "zufs: $*"; else say "$*"; fi
}

rd() {	# rd <nom> <adresse> : lecture 32 bits, notée avant et après
	pm "rd $1 $2"
	v=$(devmem "$2" 32 2>/dev/null)
	echo "zufs: $1 [$2] = ${v:-?}"
	pm "  = ${v:-?}"
}

# un CLK_CON_GAT n'est fermé que si MANUAL (bit 20) est mis et CG_VALUE
# (bit 21) ne l'est pas ; sinon le matériel le fait tourner
gate_on() {
	[ -n "$1" ] && [ $(( ($1 >> 20) & 3 )) -ne 1 ]
}

stop() {
	say "$* ; le pilote UFS n'est PAS charge"
	pm "stop: $*"
	exit 1
}

isblk() {	# un nœud bloc (ou, en test seulement, un fichier du faux /dev)
	[ -b "$1" ] || { [ -n "${ZUFS_DEV:-}" ] && [ -e "$1" ]; }
}

setro() {	# chaque disque ET chaque partition, chacun son propre drapeau
	# (bx21 : une partition d'un disque ro se lit ro=1 sans le sien, et
	# redeviendrait inscriptible avec le disque)
	for b in "$SYS"/class/block/sd*; do
		[ -e "$b" ] || continue
		d=$DEV/${b##*/}
		isblk "$d" || continue
		blockdev --setro "$d"
	done
}

# checkro [NOMS] : 0 si chaque sd* est en lecture seule (BLKROGET et
# /sys/.../ro), sauf les NOMS, qui doivent au contraire être écrivables
checkro() {
	n=0 bad=0
	for b in "$SYS"/class/block/sd*; do
		[ -e "$b" ] || continue
		x=${b##*/}
		d=$DEV/$x
		n=$((n + 1))
		g=$(blockdev --getro "$d" 2>/dev/null)
		s=$(cat "$b/ro" 2>/dev/null)
		case " $1 " in
		*" $x "*) want=0 ;;
		*) want=1 ;;
		esac
		if [ "$g" != $want ] || [ "$s" != $want ]; then
			bad=$((bad + 1))
			say "ALERTE : $d getro=${g:-?} ro=${s:-?} (attendu $want)"
		fi
	done
	if [ $n -eq 0 ]; then say "aucun disque sd*"; return 1; fi
	if [ $bad -eq 0 ]; then
		if [ -z "$1" ]; then
			fine "$n disques et partitions, TOUS en lecture seule (getro=1, ro=1)"
		else
			fine "$n disques et partitions : $1 ecrivables, TOUS les autres en lecture seule"
		fi
		return 0
	fi
	say "ALERTE : $bad sur $n NON conformes : ne rien monter"
	return 1
}

list() {
	for b in "$SYS"/class/block/sd*; do
		[ -e "$b" ] || continue
		n=$(sed -n 's/^PARTNAME=//p' "$b/uevent")
		echo "${b##*/} ${n:--} $(( $(cat "$b/size") / 2048 )) Mo ro=$(cat "$b/ro")"
	done
}

# userdata : exactement UNE partition PARTNAME=userdata, de USERDATA_SIZE
# octets (BLKGETSIZE64 et /sys/.../size), partition d'un disque sd* présent.
# Pose UD (partition) et UDISK (disque) ; sinon message et code 1.
find_userdata() {
	UD= UDISK=
	n=0 p=
	for u in "$SYS"/class/block/sd*/uevent; do
		[ -r "$u" ] && grep -qx "PARTNAME=$TNAME" "$u" || continue
		n=$((n + 1))
		p=$(sed -n 's/^DEVNAME=//p' "$u")
	done
	[ $n = 1 ] || { say "ALERTE : $n partitions PARTNAME=$TNAME (il en faut une)"; return 1; }
	case "$p" in sd[a-z]*[0-9]) ;; *) say "ALERTE : $TNAME = '$p', nom inattendu"; return 1 ;; esac
	[ -e "$SYS/class/block/$p/partition" ] || { say "ALERTE : $p n'est pas une partition"; return 1; }
	isblk "$DEV/$p" || { say "ALERTE : $DEV/$p n'est pas un peripherique bloc"; return 1; }
	sz=$(blockdev --getsize64 "$DEV/$p" 2>/dev/null)
	[ "$sz" = $TSIZE ] || { say "ALERTE : $p fait ${sz:-?} octets, attendu $TSIZE"; return 1; }
	[ $(( $(cat "$SYS/class/block/$p/size") * 512 )) = $TSIZE ] ||
		{ say "ALERTE : taille de $p dans /sys differente"; return 1; }
	disk=${p%%[0-9]*}
	[ -d "$SYS/class/block/$disk/$p" ] && [ ! -e "$SYS/class/block/$disk/partition" ] &&
		isblk "$DEV/$disk" || { say "ALERTE : disque de $p introuvable ($disk)"; return 1; }
	UD=$p UDISK=$disk
	return 0
}

hotplug_ok() {	# la protection du noyau est-elle en place ?
	[ "$(cat "$HOTPLUG" 2>/dev/null)" = /bin/zufs ]
}

# échec du mode root : tout en lecture seule, plus rien d'écrivable
root_fail() {
	rm -f "$RW"
	setro
	checkro >/dev/null
	say "zufs $MODE : $* ; TOUT est remis en lecture seule"
	exit 1
}

# root (initramfs) et flash (zflash) : userdata et son disque écrivables
do_root() {
	hotplug_ok || root_fail "protection hotplug absente"
	if [ "$MODE" != root ] && grep -q "^$DEV/sd" "$MOUNTS" 2>/dev/null; then
		root_fail "une partition de l'UFS est montee"
	fi
	checkro || root_fail "un disque n'etait pas en lecture seule au depart"
	find_userdata || root_fail "$TNAME introuvable ou non conforme"
	# le hotplug doit laisser ces deux-là écrivables : noté AVANT le setrw
	mkdir -p "$RUN"
	echo "$UDISK $UD" > "$RW" || root_fail "impossible d'ecrire $RW"
	blockdev --setrw "$DEV/$UDISK" || root_fail "setrw de $UDISK refuse"
	blockdev --setrw "$DEV/$UD" || root_fail "setrw de $UD refuse"
	checkro "$UDISK $UD" || root_fail "etat apres setrw non conforme"
	say "zufs $MODE : $UD ($TNAME, $TSIZE octets) et son disque $UDISK ecrivables"
	exit 0
}

# flashok : rien n'est changé ; code 0 et ZUFS_TARGET=... seulement si
# l'état laissé par « zufs flash » tient toujours
do_flashok() {
	QUIET=1	# conforme : silence au journal du noyau ; les alertes y vont toujours
	hotplug_ok || { say "$MODE : protection hotplug absente"; exit 1; }
	find_userdata || { say "$MODE : $TNAME non conforme"; exit 1; }
	keep=
	[ -r "$RW" ] && read -r keep < "$RW"
	[ "$keep" = "$UDISK $UD" ] || { say "$MODE : exceptions '$keep', attendu '$UDISK $UD' (zufs flash ou system ?)"; exit 1; }
	checkro "$UDISK $UD" >/dev/null || { say "$MODE : etat non conforme"; exit 1; }
	echo "ZUFS_TARGET=$DEV/$UD"
	exit 0
}

# part_named NOM : la partition sd* de PARTNAME=NOM, s'il y en a exactement une
part_named() {
	pn= pc=0
	for u in "$SYS"/class/block/sd*/uevent; do
		[ -r "$u" ] && grep -qx "PARTNAME=$1" "$u" || continue
		pc=$((pc + 1))
		pn=$(sed -n 's/^DEVNAME=//p' "$u")
	done
	[ "$pc" = 1 ] && echo "$pn"
}

# root_source : d'où vient / (le dernier montage sur /, celui qui sert).
# Forme à une partition : / sur userdata. Forme B (0.5.2) : / sur system
# (EROFS ZR_SYS, lecture seule), les données (ZR_DATA) sur userdata, montée
# à part. Seulement un message : le verrou ne dépend pas de la forme.
root_source() {
	rsrc=
	[ ! -r "$MOUNTS" ] || while read -r rdev rmnt rrest; do
		[ "$rmnt" != / ] || rsrc=$rdev
	done < "$MOUNTS"
	rsys=$(part_named system)
	if [ "$rsrc" = "$DEV/$UD" ]; then
		say "/ est monte depuis $DEV/$UD (userdata, systeme et donnees sur une partition)"
	elif [ -n "$rsys" ] && [ "$rsrc" = "$DEV/$rsys" ] && grep -q "^$DEV/$UD " "$MOUNTS" 2>/dev/null; then
		say "/ est monte depuis $DEV/$rsys (system, lecture seule) ; donnees sur $DEV/$UD (userdata)"
	else
		say "remarque : / est monte depuis ${rsrc:-?}, ni userdata ($DEV/$UD) ni system avec userdata montee"
	fi
}

do_lock() {
	if ! hotplug_ok; then
		# la racine remet la protection si elle manque (elle ne fait qu'ajouter
		# des lectures seules), puis vérifie
		[ -w "$HOTPLUG" ] && echo /bin/zufs > "$HOTPLUG"
		hotplug_ok || say "ALERTE : protection hotplug absente et non reinstallable"
	fi
	lockbad=0
	find_userdata || { say "ALERTE : userdata non conforme ; tout est verrouille quand meme"; lockbad=1; }
	[ -z "$UD" ] || root_source

	rm -f "$RW"
	[ -z "$UD" ] || blockdev --setro "$DEV/$UD"
	[ -z "$UDISK" ] || blockdev --setro "$DEV/$UDISK"
	setro
	if checkro && hotplug_ok && [ $lockbad = 0 ]; then
		say "zufs lock : verrou en place"
		exit 0
	fi
	say "zufs lock : ECHEC du verrou"
	exit 1
}

case "$1" in
list) list; exit 0 ;;
ro) rm -f "$RW"; setro; checkro; exit $? ;;
lock) do_lock ;;
flashok|systemok) do_flashok ;;
esac

if [ -e "$HOST/driver" ]; then
	say "deja charge"
	setro
	case "$1" in root|flash|system) do_root ;; esac
	checkro; list
	exit 0
fi
pm "zufs $(cut -d' ' -f1 /proc/uptime)"

rd cmu_top.gate.fsys1_bus 0x1a242000
g1=$v
rd cmu_top.gate.fsys1_ufs_embd 0x1a242080
g2=$v
rd cmu_top.mux.fsys1_ufs_embd 0x1a241078
mux=$v
rd cmu_top.div.fsys1_ufs_embd 0x1a241864
div=$v
gate_on "$g1" && gate_on "$g2" || stop "une porte de CMU_TOP vers FSYS1 est fermee"
# ce que S-Boot laisse sur le S10 5G (bx20) : SELECT 3 (PLL_SHARED4 / 2),
# DIVRATIO 1 (/ 2) : 166,5625 MHz, la fréquence fixe du device tree (le
# pilote la recompare au tic de 1 us de l'hôte et refuse s'ils diffèrent)
[ $((mux & 3)) -eq 3 ] && [ $((div & 7)) -eq 1 ] ||
	say "UFS_EMBD n'est pas aux 166,5625 MHz habituels de S-Boot (mux $mux div $div)"

rd cmu_fsys1.mux.bus_user 0x13c00100
rd cmu_fsys1.mux.ufs_embd_user 0x13c00180
rd cmu_fsys1.gate.sysreg_pclk 0x13c02084
g3=$v
rd cmu_fsys1.gate.ufs_aclk 0x13c02094
g4=$v
rd cmu_fsys1.gate.ufs_unipro 0x13c02098
g5=$v
rd cmu_fsys1.gate.ufs_fmp 0x13c0209c
g6=$v
gate_on "$g3" && gate_on "$g4" && gate_on "$g5" && gate_on "$g6" ||
	stop "une porte de CMU_FSYS1 de l'hote UFS est fermee"

rd pmu.ufs_phy_ctrl 0x15860724
rd sysreg_fsys1.io_coherency 0x13c10700
rd ufs.hci.version 0x13d60008
rd ufs.hci.hcs 0x13d60030
rd ufs.vs.1us_to_cnt 0x13d6110c

# PROTECTION AVANT LE CHARGEMENT : le noyau appellera « zufs block » à
# l'apparition de chaque disque et de chaque partition
[ -w "$HOTPLUG" ] || stop "pas de /proc/sys/kernel/hotplug (CONFIG_UEVENT_HELPER)"
rm -f "$RW"	# aucune exception tant que zufs root ne l'a pas décidé
echo /bin/zufs > "$HOTPLUG"
hotplug_ok || stop "protection hotplug non installee"
say "protection installee : chaque sd* sera mis en lecture seule a son apparition"

pm "insmod ufs $*"
insmod "$MOD" || stop "insmod a echoue"
pm "insmod rendu $(cut -d' ' -f1 /proc/uptime)"
# runtime PM : le lien reste actif (niveau 0), comme beyondx
[ -w "$HOST/rpm_lvl" ] && echo 0 > "$HOST/rpm_lvl"

# ufshcd découvre les LU de façon asynchrone : en plus de la protection du
# noyau, setro toutes les 0,25 s pendant 10 s (comme beyondx)
i=0
while [ $i -lt 40 ]; do
	setro
	i=$((i + 1))
	sleep 0.25
done
setro
pm "zufs fin $(cut -d' ' -f1 /proc/uptime)"
dmesg | grep -i -E 'ufs|scsi|sd[a-f]|zufs' | tail -40
list
case "$1" in root|flash|system) do_root ;; esac
checkro

#!/bin/sh
# zdata : la partition des données de ztOS (ext4 d'étiquette ZR_DATA, dans
# PARTNAME=userdata), vue depuis la recovery. Écrit pour ztOS beyond1lte,
# 2026-12-12 (docs/recovery/plan-de-construction.md, section 14).
#
#   zdata etat              LECTURE SEULE. Dit si userdata porte un ext4
#                 d'étiquette ZR_DATA : « ZDATA valide » (code 0) ou
#                 « ZDATA absente » (code 3). Ne change aucun verrou, ne
#                 monte rien : lit 2 et 16 octets du superbloc.
#   zdata creer-userdata    crée les données SEULEMENT si elles sont
#                 absentes (première installation, ou userdata d'un autre
#                 système). Refus, code 4, si un ZR_DATA valide existe : on
#                 ne détruit jamais des données par ce mot.
#   zdata effacer-userdata  remise à zéro : efface et recrée, qu'il y ait
#                 des données ou non.
#   zdata console-etat      LECTURE SEULE (recovery 1.2, 2026-12-12). La
#                 console série de ztOS 0.5.2 (correctif 0114) ne démarre
#                 que si le témoin var/lib/ztos/console-serie.on existe dans
#                 les données. Monte les données en lecture seule (ro,noload :
#                 aucun rejeu de journal), lit, démonte ; aucun verrou changé.
#                 Codes : 0 « CONSOLE allumee », 5 « CONSOLE eteinte »,
#                 3 données absentes, 6 données jamais démarrées par ztOS
#                 (pas de .ztos-initialise), 1 illisible ou anormal (un lien
#                 ou autre chose qu'un dossier sur le chemin, un témoin qui
#                 n'est pas un fichier ordinaire).
#   zdata nv-etat           LECTURE SEULE (recovery 1.3, 2026-12-13). La copie
#                 de NV faite une fois par « zmodemd copie-nv » :
#                 var/lib/zmodem/nv/origine.bin et son origine.bin.md5 dans
#                 les données. Même montage que console-etat ; ne regarde que
#                 les noms, les types et les tailles (ls), JAMAIS le contenu
#                 (il porte l'IMEI). Codes : 0 « NV copiee » (origine.bin,
#                 fichier ordinaire de 1 048 576 octets, et un .md5 ordinaire
#                 non vide), 5 « NV pas copiee », 7 « NV pas conforme »
#                 (présente, mais lien, autre taille ou .md5 absent ou vide),
#                 3, 6 et 1 comme console-etat.
#   zdata console-on       pose le témoin (fichier ordinaire vide, 0644 ; le
#   zdata console-off       dossier var/lib/ztos, 0755, s'il manque) ou le
#                 retire, et RIEN d'autre. Mêmes refus que console-etat
#                 (codes 3, 6, 1), avant toute écriture : sur des données
#                 jamais démarrées, le premier démarrage remplacerait /var
#                 (pre-root-sysdata.sh) et le témoin serait perdu. Déjà dans
#                 l'état voulu : rien écrit, code 0. Ouverture comme
#                 creer-userdata (« zufs flash », cible revérifiée avant le
#                 montage et avant l'écriture), montage ext4
#                 rw,noatime,nosuid,nodev,noexec ; le montage lui-même écrit
#                 le superbloc et rejoue le journal, comme tout montage.
#                 Démontage, puis « zufs ro », à la fin, sur erreur et sur
#                 interruption. Si le démontage échoue : remontage en lecture
#                 seule, $RUN/zdata est gardé (plus aucun zdata ne démarre)
#                 et jamais effacé tant que quelque chose y est monté.
#   zdata usb-etat          LECTURE SEULE (2026-12-14, shell par USB) : le
#                 témoin var/lib/ztos/recovery-usb.demande, posé par ztOS
#                 (zrecovery-installation, root) quand il redémarre en
#                 recovery pour une installation depuis le PC. Comme
#                 console-etat : 0 « USB demande », 5 « USB pas demande »,
#                 3, 6 et 1.
#   zdata usb-effacer       retire ce témoin, et RIEN d'autre (comme
#                 console-off : mêmes gardes, même ouverture, relu absent).
#                 Lancé par /etc/zrecovery/usb-shell demande, qui n'ouvre le
#                 shell qu'une fois le témoin effacé.
#   zdata         (sans argument, ou mot inconnu) : usage, code 2, rien fait
#
# Créer, c'est : « zufs flash » (userdata et son disque seuls écrivables,
# refus si une partition de l'UFS est montée) ; effacement de TOUTE la
# partition par blkdiscard, en morceaux de 8 Gio de la fin vers le début,
# chacun relu (1 Mio par Gio et le dernier Mio) : la méthode de DISCARD de
# zflash, éprouvée sur le téléphone depuis la 0.4 ; puis mke2fs (ext4,
# étiquette ZR_DATA, à la taille de la partition) ; relecture de
# l'étiquette ; « zufs ro ». Le système de fichiers est vide : c'est le
# premier démarrage de ztOS qui y copie /etc, /var, /home et /root
# (pre-root-sysdata.sh).
#
# Gardes : la cible est celle de « zufs flashok » (PARTNAME=userdata unique,
# de 119 126 622 208 octets), revérifiée avant CHAQUE écriture, toujours la
# même partition sdXN (jamais un disque). Verrou remis à la fin, sur erreur
# et sur interruption. L'étape en cours est écrite pour l'écran de la
# recovery dans /run/zrecovery.etape (effacement, donnees-creees) ; le
# journal dans /run/zdata.journal, la console et /dev/kmsg.
#
# Variables de TEST seulement (scripts/test-zdata-b1lte.sh) : ZDATA_ZUFS,
# ZDATA_RUN, ZDATA_DEV, ZDATA_SYS, ZDATA_MKE2FS, ZDATA_DISCARD_MB,
# ZDATA_MOUNTS. Messages en ASCII.
set -uf
case "${1:-}:$#" in
etat:1|creer-userdata:1|effacer-userdata:1|console-etat:1|nv-etat:1|console-on:1|console-off:1|usb-etat:1|usb-effacer:1) MODE=$1 ;;
*) echo "usage : zdata etat | zdata creer-userdata | zdata effacer-userdata | zdata console-etat | zdata nv-etat | zdata console-on | zdata console-off | zdata usb-etat | zdata usb-effacer" >&2; exit 2 ;;
esac
ZUFS=${ZDATA_ZUFS:-/bin/zufs}
RUN=${ZDATA_RUN:-/run}
DEV=${ZDATA_DEV:-/dev}
SYS=${ZDATA_SYS:-/sys}
MKE2FS=${ZDATA_MKE2FS:-/bin/mke2fs}
MOUNTS=${ZDATA_MOUNTS:-/proc/mounts}
# le témoin de la console série, dans les données (= /var/lib/ztos/console-serie.on
# du système en marche ; docs/versions/052-etat.md, section 7.1)
TEMOIN_DIR=var/lib/ztos
TEMOIN=$TEMOIN_DIR/console-serie.on
# le témoin de la demande d'installation depuis le PC (shell par USB, 2026-12-14)
case $MODE in usb-*) TEMOIN=$TEMOIN_DIR/recovery-usb.demande ;; esac
DCH_MB=${ZDATA_DISCARD_MB:-8192}
DCH=$((DCH_MB * 1048576))
PSIZE=119126622208	# PARTNAME=userdata, relevé du 2026-11-22 (règle 12)
W=$RUN/zdata
JOURNAL=$RUN/zdata.journal
STEP=$RUN/zrecovery.etape
LABEL="5a 52 5f 44 41 54 41 00 00 00 00 00 00 00 00 00"	# ZR_DATA

log() {
	echo "zdata: $*"
	echo "$(date +%T) $*" >> "$JOURNAL"
	echo "zboot| zdata: $*" 2>/dev/null > /dev/kmsg
}
octets() {	# octets FICHIER DEBUT NOMBRE : en hexadécimal, séparés d'une espace
	echo $(od -v -An -tx1 -j "$2" -N "$3" "$1" 2>/dev/null)
}
# valide CHEMIN : superbloc ext (53 ef à 1024+56) d'étiquette ZR_DATA (à 1024+120)
valide() {
	[ "$(octets "$1" 1080 2)" = "53 ef" ] && [ "$(octets "$1" 1144 16)" = "$LABEL" ]
}
# 0.6 (revue du shell 13, défaut I3, 2026-12-14) : une lecture qui échoue ne
# veut pas dire « pas de données ». etat_donnees CHEMIN : 0 ZR_DATA lu ;
# 3 lu en entier, ce n'est pas ZR_DATA ; 1 ILLISIBLE (moins d'octets que
# demandé : erreur d'entrée-sortie, partition qui ne répond pas). Seul le
# code 3 autorise à créer des données ; 1 arrête tout, rien n'est écrit.
octets_lus() {	# octets_lus FICHIER DEBUT NOMBRE : octets, ou code 1 si lecture courte
	set -- "$(octets "$1" "$2" "$3")" "$3"
	set -- "$1" "$2" $1
	[ $(($# - 2)) = "$2" ] || return 1
	echo "$1"
}
etat_donnees() {
	m=$(octets_lus "$1" 1080 2) || return 1
	l=$(octets_lus "$1" 1144 16) || return 1
	[ "$m" = "53 ef" ] && [ "$l" = "$LABEL" ] && return 0
	return 3
}

# lecture : LA partition PARTNAME=userdata, par son nom et sa taille, sans
# rien changer ; pose P (son nom, sdXN lu dans uevent, jamais écrit en dur)
P=
userdata_lecture() {
	n=0 p=
	set +f
	for u in "$SYS"/class/block/sd*/uevent; do
		[ -r "$u" ] && grep -qx PARTNAME=userdata "$u" || continue
		n=$((n + 1))
		p=$(sed -n 's/^DEVNAME=//p' "$u")
	done
	set -f
	[ "$n" = 1 ] || { echo "zdata: $n partitions PARTNAME=userdata (il en faut une)" >&2; return 1; }
	case "$p" in sd[a-z]*[0-9]) ;; *) echo "zdata: userdata = '$p', nom inattendu" >&2; return 1 ;; esac
	[ -e "$SYS/class/block/$p/partition" ] || { echo "zdata: $p n'est pas une partition" >&2; return 1; }
	[ "$(blockdev --getsize64 "$DEV/$p" 2>/dev/null)" = "$PSIZE" ] ||
		{ echo "zdata: $p n'a pas la taille de userdata" >&2; return 1; }
	P=$p
}

# --- etat : rien n'est changé -------------------------------------------
if [ "$MODE" = etat ]; then
	userdata_lecture || exit 1
	etat_donnees "$DEV/$P"
	case $? in
	0) echo "ZDATA valide"; exit 0 ;;
	3) echo "ZDATA absente"; exit 3 ;;
	*) echo "ZDATA illisible : superbloc de $P non lu (rien n'est fait)" >&2; exit 1 ;;
	esac
fi

# --- la console série : le témoin dans les données montées ---------------
# dossier_sur CHEMIN : un vrai dossier, pas un lien
dossier_sur() { [ -d "$1" ] && [ ! -L "$1" ]; }
# console_lire RACINE : code 0 témoin présent, 5 absent, 6 données jamais
# démarrées, 1 anormal (RAISON dit pourquoi). Lit seulement.
RAISON=
console_lire() {
	r=$1
	if [ -L "$r/.ztos-initialise" ] || [ ! -f "$r/.ztos-initialise" ]; then
		RAISON="pas de .ztos-initialise : ztOS n'a jamais demarre sur ces donnees"; return 6
	fi
	for c in var var/lib; do
		dossier_sur "$r/$c" || { RAISON="$c n'est pas un dossier ordinaire (lien, fichier ou absent)"; return 1; }
	done
	if [ -L "$r/$TEMOIN_DIR" ] || { [ -e "$r/$TEMOIN_DIR" ] && [ ! -d "$r/$TEMOIN_DIR" ]; }; then
		RAISON="$TEMOIN_DIR n'est pas un dossier ordinaire"; return 1
	fi
	[ -e "$r/$TEMOIN_DIR" ] || { RAISON="pas de $TEMOIN_DIR"; return 5; }
	if [ -L "$r/$TEMOIN" ]; then RAISON="$TEMOIN est un lien"; return 1; fi
	if [ -e "$r/$TEMOIN" ] && [ ! -f "$r/$TEMOIN" ]; then RAISON="$TEMOIN n'est pas un fichier ordinaire"; return 1; fi
	[ -f "$r/$TEMOIN" ] && { RAISON="temoin present"; return 0; }
	RAISON="pas de temoin"; return 5
}
# nv_lire RACINE : la copie de NV de zmodemd (zmodem_nv.py, copie_nv :
# var/lib/zmodem/nv/origine.bin puis origine.bin.md5). Code 0 faite, 5 pas
# faite, 7 pas conforme, 6 données jamais démarrées, 1 anormal. Noms, types
# et tailles seulement (ls -lnd), jamais le contenu : il porte l'IMEI.
NV_DIR=var/lib/zmodem/nv
NV_TAILLE=1048576	# entrée NV de la TOC de radio (0x100000, etude-modem.md 1.3 ; TAILLE_NV de zmodem_boot.py)
taille() { ls -lnd "$1" 2>/dev/null | awk '{ print $5 }'; }
nv_lire() {
	r=$1
	if [ -L "$r/.ztos-initialise" ] || [ ! -f "$r/.ztos-initialise" ]; then
		RAISON="pas de .ztos-initialise : ztOS n'a jamais demarre sur ces donnees"; return 6
	fi
	for c in var var/lib; do
		dossier_sur "$r/$c" || { RAISON="$c n'est pas un dossier ordinaire (lien, fichier ou absent)"; return 1; }
	done
	for c in var/lib/zmodem $NV_DIR; do
		if [ -L "$r/$c" ] || { [ -e "$r/$c" ] && [ ! -d "$r/$c" ]; }; then
			RAISON="$c n'est pas un dossier ordinaire"; return 1
		fi
		[ -e "$r/$c" ] || { RAISON="pas de $c"; return 5; }
	done
	o=$r/$NV_DIR/origine.bin
	if [ ! -e "$o" ] && [ ! -L "$o" ]; then
		[ ! -e "$o.md5" ] || { RAISON="origine.bin.md5 sans origine.bin"; return 7; }
		RAISON="pas de origine.bin"; return 5
	fi
	[ ! -L "$o" ] && [ -f "$o" ] || { RAISON="origine.bin n'est pas un fichier ordinaire"; return 7; }
	t=$(taille "$o")
	[ "$t" = "$NV_TAILLE" ] || { RAISON="origine.bin : $t octets, $NV_TAILLE attendus"; return 7; }
	[ ! -L "$o.md5" ] && [ -f "$o.md5" ] && [ "$(taille "$o.md5")" != 0 ] ||
		{ RAISON="origine.bin.md5 absent, vide ou pas un fichier ordinaire"; return 7; }
	RAISON="origine.bin de $NV_TAILLE octets et son empreinte"; return 0
}
# monte DOSSIER : quelque chose est monté sur DOSSIER (champ 2 de /proc/mounts)
monte() { awk -v d="$1" '$2 == d { f = 1 } END { exit !f }' "$MOUNTS" 2>/dev/null; }

# --- tout ce qui suit a besoin de $W, un seul zdata à la fois -------------
[ ! -e "$W" ] || { echo "zdata: $W existe deja (zdata en cours ?)" >&2; exit 2; }
[ ! -e "$RUN/zflash" ] || { echo "zdata: zflash est en cours" >&2; exit 2; }
case "$MODE" in creer-userdata|effacer-userdata) [ -x "$MKE2FS" ] || { echo "zdata: $MKE2FS absent" >&2; exit 2; } ;; esac
M=$W/m
MONTE=
die() { log "ARRET : $*"; exit 1; }
# demonter : en cas de refus, remonté en lecture seule ; $W n'est jamais
# effacé tant que $M est monté (fin)
demonter() {
	sync
	if umount "$M" 2> "$W/umount.err"; then
		case $MODE in console-etat|nv-etat|usb-etat) ;; *) log "donnees demontees" ;; esac
	else
		log "ALERTE : demontage refuse ($(tail -n 1 "$W/umount.err")) : remontage en lecture seule"
		mount -o remount,ro "$M" 2>/dev/null || log "ALERTE : remontage en lecture seule refuse"
		MONTE=
		return 1
	fi
	MONTE=
}
fin() {
	[ -z "$MONTE" ] || demonter
	case $MODE in console-etat|nv-etat|usb-etat) ;; *)	# les lectures n'ont ouvert aucun verrou
		$ZUFS ro >> "$W/zufs.log" 2>&1 && log "verrou remis (zufs ro)" || log "ALERTE : zufs ro a echoue"
		tail -n 3 "$W/zufs.log" 2>/dev/null ;;
	esac
	if monte "$M"; then
		log "ALERTE : $M encore monte : $W garde, aucun zdata ne demarrera avant un redemarrage"
	else
		rm -rf "${W:?}"
	fi
}
mkdir -p "$W" || exit 2
trap fin EXIT
trap 'exit 1' INT TERM HUP

# --- console-etat, nv-etat et usb-etat : lecture seule, aucun verrou changé
case $MODE in console-etat|nv-etat|usb-etat)
	userdata_lecture || exit 1
	etat_donnees "$DEV/$P"
	case $? in
	0) ;;
	3) echo "ZDATA absente"; exit 3 ;;
	*) echo "ZDATA illisible : superbloc de $P non lu" >&2; exit 1 ;;
	esac
	mkdir -p "$M" || exit 1
	mount -t ext4 -o ro,noload,nosuid,nodev,noexec "$DEV/$P" "$M" 2> "$W/mount.err" ||
		{ echo "zdata: montage en lecture seule refuse : $(tail -n 1 "$W/mount.err")" >&2; exit 1; }
	MONTE=1
	;;
esac
if [ "$MODE" = nv-etat ]; then
	nv_lire "$M"; e=$?
	case $e in
	0) echo "NV copiee" ;;
	5) echo "NV pas copiee : $RAISON" ;;
	6) echo "ZDATA jamais demarree : $RAISON" ;;
	7) echo "NV pas conforme : $RAISON" ;;
	*) echo "NV illisible : $RAISON" ;;
	esac
	exit $e
fi
if [ "$MODE" = console-etat ]; then
	console_lire "$M"; e=$?
	case $e in
	0) echo "CONSOLE allumee" ;;
	5) echo "CONSOLE eteinte" ;;
	6) echo "ZDATA jamais demarree : $RAISON" ;;
	*) echo "CONSOLE illisible : $RAISON" ;;
	esac
	exit $e
fi
if [ "$MODE" = usb-etat ]; then
	console_lire "$M"; e=$?
	case $e in
	0) echo "USB demande" ;;
	5) echo "USB pas demande" ;;
	6) echo "ZDATA jamais demarree : $RAISON" ;;
	*) echo "USB illisible : $RAISON" ;;
	esac
	exit $e
fi

log "debut, $MODE"

TGT0= T=
# tgt : revérifie tout, juste avant chaque écriture ; pose T
tgt() {
	T=
	o=$($ZUFS flashok 2>&1) || { log "zufs flashok refuse : $(echo "$o" | tail -n 1)"; return 1; }
	T=$(echo "$o" | sed -n 's/^ZUFS_TARGET=//p')
	case "$T" in "$DEV"/sda|"$DEV"/sd[a-z]) T=; return 1 ;; "$DEV"/sd[a-z]*[0-9]) ;; *) T=; return 1 ;; esac
	n=${T##*/}
	case "$n" in *[!a-z0-9]*) T=; return 1 ;; esac
	[ -e "$SYS/class/block/$n/partition" ] || { T=; return 1; }
	[ -z "$TGT0" ] || [ "$T" = "$TGT0" ] || { log "la cible a change : $T"; T=; return 1; }
	[ "$(blockdev --getsize64 "$T" 2>/dev/null)" = "$PSIZE" ] || { log "$T : taille changee"; T=; return 1; }
	return 0
}

$ZUFS flash > "$W/zufs.log" 2>&1 || { tail -n 3 "$W/zufs.log"; die "zufs flash a echoue"; }
tgt || die "cible non conforme apres zufs flash"
TGT0=$T
log "cible $TGT0 ($PSIZE octets)"

# --- console-on, console-off : le témoin seul ------------------------------
if [ "$MODE" = console-on ] || [ "$MODE" = console-off ] || [ "$MODE" = usb-effacer ]; then
	valide "$TGT0" || { log "REFUS : pas de donnees ZR_DATA valides sur $TGT0 ; rien ecrit"; exit 3; }
	mkdir -p "$M" || die "dossier de montage"
	tgt || die "montage : cible non conforme"
	mount -t ext4 -o rw,noatime,nosuid,nodev,noexec "$T" "$M" 2> "$W/mount.err" ||
		die "montage des donnees refuse ($(tail -n 1 "$W/mount.err")) ; rien ecrit"
	MONTE=1
	log "donnees montees : $T sur $M"
	console_lire "$M"; e=$?
	case $e in
	0|5) ;;
	6) log "REFUS : $RAISON ; le premier demarrage remplacerait /var : rien ecrit"; exit 6 ;;
	*) log "REFUS : $RAISON ; rien ecrit"; exit 1 ;;
	esac
	if [ "$MODE" = usb-effacer ]; then
		if [ $e = 5 ]; then
			log "pas de demande d'installation : pas de temoin, rien ecrit"
		else
			tgt || die "ecriture : cible non conforme"
			rm -f "$M/$TEMOIN" || die "retrait du temoin refuse"
			console_lire "$M"; [ $? = 5 ] || die "temoin retire mais relu : $RAISON"
			log "demande d'installation lue : temoin $TEMOIN retire"
		fi
	elif [ "$MODE" = console-on ] && [ $e = 0 ]; then
		log "console deja allumee : le temoin $TEMOIN existe, rien ecrit"
	elif [ "$MODE" = console-off ] && [ $e = 5 ]; then
		log "console deja eteinte : pas de temoin, rien ecrit"
	elif [ "$MODE" = console-on ]; then
		tgt || die "ecriture : cible non conforme"
		if [ ! -e "$M/$TEMOIN_DIR" ]; then
			mkdir -m 0755 "$M/$TEMOIN_DIR" || die "creation de $TEMOIN_DIR refusee"
			log "dossier $TEMOIN_DIR cree (0755)"
		fi
		dossier_sur "$M/$TEMOIN_DIR" || die "$TEMOIN_DIR n'est pas un dossier ordinaire"
		( umask 022 && : > "$M/$TEMOIN" ) || die "pose du temoin refusee"
		console_lire "$M"; [ $? = 0 ] || die "temoin pose mais relu : $RAISON"
		log "console allumee : temoin $TEMOIN pose"
	else
		tgt || die "ecriture : cible non conforme"
		rm -f "$M/$TEMOIN" || die "retrait du temoin refuse"
		console_lire "$M"; [ $? = 5 ] || die "temoin retire mais relu : $RAISON"
		log "console eteinte : temoin $TEMOIN retire"
	fi
	demonter || exit 1
	exit 0
fi

if [ "$MODE" = creer-userdata ]; then
	etat_donnees "$TGT0"
	case $? in
	0) log "REFUS : des donnees ZR_DATA valides existent ; creer-userdata ne les detruit pas"; exit 4 ;;
	3) ;;
	*) log "REFUS : superbloc de $TGT0 illisible ; des donnees peuvent s'y trouver, rien n'est efface (I3)"; exit 1 ;;
	esac
fi
[ $((PSIZE % 1048576)) = 0 ] && [ "$DCH_MB" -ge 1 ] || die "taille de morceau incoherente"
Z1=$(dd if=/dev/zero bs=1M count=1 2>/dev/null | sha256sum | cut -d' ' -f1)

# effacement : morceaux de la fin vers le début (le superbloc en dernier),
# chacun relu ; le noyau rend 0 même si l'UFS refuse, seule la relecture le voit
echo effacement > "$STEP"
nb=$(((PSIZE + DCH - 1) / DCH))
k=$nb
while [ "$k" -gt 0 ]; do
	k=$((k - 1))
	off=$((k * DCH)); len=$DCH
	[ $((off + len)) -le "$PSIZE" ] || len=$((PSIZE - off))
	c="morceau $((k + 1))/$nb"
	tgt || die "effacement $c : cible non conforme"
	log "effacement $c : $off +$len octets sur $T"
	blkdiscard -o "$off" -l "$len" "$T" 2> "$W/discard.err" ||
		die "effacement $c refuse ($(tail -n 1 "$W/discard.err"))"
	m=$((off / 1048576)); e=$(((off + len) / 1048576))
	while :; do
		tgt || die "relecture $c : cible non conforme"
		s=$(dd if="$T" bs=1M skip="$m" count=1 2>/dev/null | sha256sum | cut -d' ' -f1)
		[ "$s" = "$Z1" ] || die "effacement $c : relecture non nulle a $m Mio (l'UFS n'a pas efface)"
		[ "$m" != $((e - 1)) ] || break
		m=$((m + 1024)); [ "$m" -lt "$e" ] || m=$((e - 1))
	done
done
log "effacement : $nb morceaux, $PSIZE octets, relus a zero"

# création : ext4 ZR_DATA à la taille de la partition
# -m 1 -O ^orphan_file : comme nos autres ext4 (ZR_ARCH) ; sans cela le profil
# intégré de mke2fs réserve 5 % des blocs, environ 5,5 Gio de userdata
echo donnees-creees > "$STEP"
tgt || die "creation : cible non conforme"
log "creation : mke2fs ext4 ZR_DATA sur $T"
"$MKE2FS" -q -F -t ext4 -m 1 -O ^orphan_file -L ZR_DATA -E nodiscard,lazy_itable_init=1,lazy_journal_init=1 "$T" > "$W/mke2fs.log" 2>&1 ||
	die "mke2fs a echoue : $(tail -n 1 "$W/mke2fs.log")"
sync
tgt || die "relecture : cible non conforme"
valide "$T" || die "relecture : pas de ZR_DATA apres mke2fs"
log "donnees creees : ext4 ZR_DATA sur $T, relu"
exit 0

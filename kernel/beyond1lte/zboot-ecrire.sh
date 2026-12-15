#!/bin/sh
# zboot-ecrire (PROPOSITION du shell 11) : la partition BOOT écrite par la
# recovery, sans Odin (docs/versions/06-boot-sans-odin.md, proposition A ;
# accordée par x13alx le 2026-12-14 à 13 h 45, aux conditions de la page).
# Écrite par le shell 11 parce que le shell 1 n'avait rien poussé à 14 h 40
# (suites 1 et 2 du shell 11) : les rôles s'inversent, le shell 1 la relit
# AVANT toute écriture réelle. Jamais lancée en réel par le shell 11 : ses
# essais se font contre de faux /sys et /dev (scripts/revue-zboot-ecrire/
# banc.sh).
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-14.
#
#   zboot-ecrire cible              trouve LA partition BOOT ; dernière ligne
#                                   « ZBOOT_CIBLE=/dev/<nom> » (code 0) ; tout
#                                   écart : code 1, aucune ligne ZBOOT_CIBLE
#   zboot-ecrire sec IMAGE          (DÉFAUT) vérifie l'image et la cible, dit
#                                   ce qu'il ferait, N'ÉCRIT RIEN (code 0)
#   zboot-ecrire garder             lit le BOOT en place dans
#                                   $RUN/zboot-ancien.img ; dernière ligne
#                                   « ZBOOT_ANCIEN=<sha256> ». Le PC le
#                                   rapatrie (même canal que zflash) et en
#                                   vérifie la sha256 AVANT d'écrire
#   zboot-ecrire ecrire-boot IMAGE SHA_ANCIEN
#                                   ÉCRIT : SEULEMENT avec ce mot, comme
#                                   « zflash ecrire-userdata ». Codes : 0 écrit
#                                   et relu identique ; 1 refus avant toute
#                                   écriture ; 4 écrit, relu différent, ancien
#                                   BOOT réécrit et relu identique ; 5 relu
#                                   différent et l'ancien non plus (BOOT
#                                   abîmé : retour par Odin, archive du BOOT
#                                   en place)
#   tout autre mot, ou un argument de plus : usage, code 2, rien fait
#
# LA CIBLE EST FIXÉE ICI, JAMAIS EN ARGUMENT. Toutes les conditions, sinon
# refus (code 1), revérifiées juste avant l'écriture :
#   1. l'unité principale est le disque qui porte LA partition PARTNAME
#      userdata (exactement une sur tout le système), sa partition n° 31,
#      et ce disque porte exactement 31 partitions (PIT relevé,
#      docs/materiel/rom-origine-analyse.md section 2) ;
#   2. la cible est LA partition dont PARTNAME est exactement « boot » (la
#      casse de userdata et system sous ztOS ; à confirmer par le relevé R11
#      du fichier « prêt » du shell 11) : exactement une sur tout le système,
#      AUCUNE autre de ce nom à la casse près (BOOT, Boot…), et c'est la
#      partition n° 14 de l'unité principale ;
#   3. c'est une partition (fichier « partition »), son nœud existe ;
#   4. sa taille vaut exactement 57 671 680 octets, dans /sys ET par
#      blockdev --getsize64 ;
#   5. son nom n'est pas sur la liste des refus (règle 2), redite voulue.
# Les partitions de démarrage (bootloader, bootloader2, cm…) sont sur une
# autre unité : elles sont hors d'atteinte d'une cible prise sur l'unité
# principale. Aucun chemin /dev/sdXN dans ce texte (règle 12).
#
# L'IMAGE : de 1 à 57 671 680 octets, en-tête « ANDROID! » (image de
# démarrage), sha256 calculée ; si IMAGE.sha256 existe (manifeste du PC), elle
# doit y être égale. Le mode réel EXIGE ce manifeste.
#
# L'ÉCRITURE (ecrire-boot), dans cet ordre (revue du shell 1, réserves R1 à
# R3, 06-s01-pret.md) :
#   1. cible et image vérifiées ;
#   2. l'ANCIEN BOOT est relu en entier dans $RUN/zboot-ancien.img : sa
#      sha256 doit être SHA_ANCIEN, celle que le PC a vérifiée sur sa copie
#      rapatriée après « garder » (R2 : /run est en mémoire, la copie du PC
#      est la seule qui survive à un redémarrage) ; sinon refus, rien écrit ;
#   3. la cible est revérifiée (mêmes conditions, même nom), le vidage des
#      caches doit être possible ; elle seule et son disque passent en
#      écriture (blockdev --setrw), tout est remis en lecture seule à la
#      sortie, quelle qu'elle soit (trap) ;
#   4. dd de l'image SUIVIE DE ZÉROS jusqu'à la fin de la partition (R3 :
#      rien ne reste de l'ancien BOOT, pied AVB compris), conv=fsync ;
#   5. tampons et cache de pages vidés (R1 : blockdev --flushbufs, puis
#      drop_caches), relecture de la partition entière, comparaison de la
#      sha256 ; écart : l'ancien BOOT est réécrit, vidé, relu.
# Journal : console et /dev/kmsg.
#
# Variables de TEST seulement (scripts/revue-zboot-ecrire/banc.sh) :
# ZBOOT_SYS (à la place de /sys), ZBOOT_DEV (de /dev), ZBOOT_RUN (de /run),
# ZBOOT_KMSG (de /dev/kmsg), ZBOOT_PROC (de /proc).
set -u
SYS=${ZBOOT_SYS:-/sys}
DEV=${ZBOOT_DEV:-/dev}
RUN=${ZBOOT_RUN:-/run}
KMSG=${ZBOOT_KMSG:-/dev/kmsg}
CACHES=${ZBOOT_PROC:-/proc}/sys/vm/drop_caches
BOOT_OCTETS=57671680
NOM=boot
MOT=ecrire-boot
# règle 2 et 06-boot-sans-odin.md section 2 : jamais une cible
REFUS="bootloader bootloader2 cm up_param param keystorage vbmeta recovery efs sec_efs radio cpefs ddi ect acpm ul_keys pit md5hdr dtb dtbo steady uh uhcfg system vendor product userdata"

dit() { echo "zboot-ecrire: $*"; { echo "zboot-ecrire: $*" > "$KMSG"; } 2>/dev/null || true; }
refus() { dit "REFUS : $*"; exit 1; }

partname() { sed -n 's/^PARTNAME=//p' "$1/uevent" 2>/dev/null | head -n 1; }
minus() { printf '%s' "$1" | tr 'A-Z' 'a-z'; }

# le disque qui porte la partition $1 (dossier /sys/class/block/<disque>/<partition>)
disque_de() {
	for d in "$SYS"/class/block/*/"$1"; do
		[ -d "$d" ] || continue
		d=${d%/*}; echo "${d##*/}"; return 0
	done
	return 1
}

# CIBLE et PRINCIPALE, ou refus
trouver() {
	nu=0 nb=0 nbc=0 u= b=
	for e in "$SYS"/class/block/*; do
		[ -f "$e/uevent" ] || continue
		n=$(partname "$e")
		[ -n "$n" ] || continue
		[ "$n" = userdata ] && { nu=$((nu + 1)); u=${e##*/}; }
		[ "$n" = "$NOM" ] && { nb=$((nb + 1)); b=${e##*/}; }
		[ "$(minus "$n")" = "$NOM" ] && nbc=$((nbc + 1))
	done
	[ "$nu" = 1 ] || refus "$nu partition(s) userdata : l'unité principale n'est pas connue sans doute"
	[ "$nb" = 1 ] || refus "$nb partition(s) « $NOM »"
	[ "$nbc" = 1 ] || refus "$nbc partitions nommées « $NOM » à la casse près"
	PRINCIPALE=$(disque_de "$u") || refus "disque de $u introuvable"
	db=$(disque_de "$b") || refus "disque de $b introuvable"
	[ "$db" = "$PRINCIPALE" ] || refus "$b est sur $db, pas sur l'unité principale ($PRINCIPALE)"
	[ -f "$SYS/class/block/$b/partition" ] || refus "$b n'est pas une partition"
	[ "$(cat "$SYS/class/block/$b/partition" 2>/dev/null)" = 14 ] || refus "$b n'est pas la partition n° 14 de son unité"
	[ "$(cat "$SYS/class/block/$u/partition" 2>/dev/null)" = 31 ] || refus "$u (userdata) n'est pas la partition n° 31 de son unité"
	np=0
	for e in "$SYS"/class/block/"$PRINCIPALE"/"$PRINCIPALE"*; do [ -d "$e" ] && np=$((np + 1)); done
	[ "$np" = 31 ] || refus "l'unité principale $PRINCIPALE porte $np partitions, 31 attendues"
	case " $REFUS " in *" $(minus "$(partname "$SYS/class/block/$b")") "*) refus "$b est sur la liste des refus" ;; esac
	[ -e "$DEV/$b" ] || refus "pas de nœud $DEV/$b"
	s=$(cat "$SYS/class/block/$b/size" 2>/dev/null)
	case $s in '' | *[!0-9]*) refus "taille de $b illisible" ;; esac
	[ $((s * 512)) = "$BOOT_OCTETS" ] || refus "$b : $((s * 512)) octets dans /sys, $BOOT_OCTETS attendus"
	g=$(blockdev --getsize64 "$DEV/$b" 2>/dev/null)
	[ "$g" = "$BOOT_OCTETS" ] || refus "$b : ${g:-?} octets par blockdev, $BOOT_OCTETS attendus"
	CIBLE=$DEV/$b
}

# l'image : TAILLE et SHA, ou refus ; $2 = « manifeste » : IMAGE.sha256 exigé
verifier_image() {
	[ -f "$1" ] || refus "image introuvable : $1"
	TAILLE=$(wc -c < "$1")
	[ "$TAILLE" -gt 0 ] && [ "$TAILLE" -le "$BOOT_OCTETS" ] || refus "image de $TAILLE octets (1 à $BOOT_OCTETS)"
	[ "$(head -c 8 "$1")" = "ANDROID!" ] || refus "en-tête « ANDROID! » absent : pas une image de démarrage"
	SHA=$(sha256sum "$1" | cut -d' ' -f1)
	if [ -f "$1.sha256" ]; then
		[ "$(cut -d' ' -f1 < "$1.sha256")" = "$SHA" ] || refus "empreinte différente de $1.sha256"
	elif [ "${2:-}" = manifeste ]; then
		refus "$1.sha256 absent : le mode réel exige l'empreinte du PC"
	fi
}

# sha256 de la partition entière, relue depuis l'UFS (R1) : tampons du
# périphérique et cache de pages vidés avant la lecture
relire() {
	sync
	blockdev --flushbufs "$CIBLE" 2>/dev/null || dit "flushbufs a rendu une erreur"
	echo 3 > "$CACHES" 2>/dev/null || dit "drop_caches a rendu une erreur"
	head -c "$BOOT_OCTETS" "$CIBLE" | sha256sum | cut -d' ' -f1
}
# l'image suivie de zéros jusqu'à la fin de la partition (R3)
pleine() { cat "$1"; head -c $((BOOT_OCTETS - $(wc -c < "$1"))) /dev/zero; }

# garder : l'ancien BOOT dans $RUN, sa sha256 ; ANCIEN
garder() {
	mkdir -p "$RUN" || refus "$RUN"
	head -c "$BOOT_OCTETS" "$CIBLE" > "$RUN/zboot-ancien.img" || refus "lecture de l'ancien BOOT impossible"
	[ "$(wc -c < "$RUN/zboot-ancien.img")" = "$BOOT_OCTETS" ] || refus "ancien BOOT lu incomplet"
	ANCIEN=$(sha256sum "$RUN/zboot-ancien.img" | cut -d' ' -f1)
	echo "$ANCIEN" > "$RUN/zboot-ancien.sha256"
	dit "ancien BOOT gardé : $RUN/zboot-ancien.img ($BOOT_OCTETS octets, sha256 $ANCIEN)"
}

ecrire() {	# ecrire IMAGE SHA_ANCIEN
	case $2 in *[!0-9a-f]* | '') refus "SHA_ANCIEN « $2 » : 64 chiffres hexadécimaux attendus" ;; esac
	[ ${#2} = 64 ] || refus "SHA_ANCIEN : 64 chiffres hexadécimaux attendus"
	trouver
	verifier_image "$1" manifeste
	premiere=$CIBLE
	# 2. l'ancien BOOT, relu : c'est celui dont le PC a la copie (R2)
	garder
	[ "$ANCIEN" = "$2" ] || refus "le BOOT en place ($ANCIEN) n'est pas celui que le PC a gardé ($2) : « garder », rapatrier, recommencer"
	ATTENDU=$(pleine "$1" | sha256sum | cut -d' ' -f1)
	# 3. la cible, revérifiée ; elle seule et son disque en écriture
	trouver
	[ "$CIBLE" = "$premiere" ] || refus "la cible a changé entre deux vérifications ($premiere, puis $CIBLE)"
	[ -w "$CACHES" ] || refus "$CACHES non inscriptible : la relecture ne prouverait rien (R1)"
	trap 'blockdev --setro "$CIBLE" 2>/dev/null; blockdev --setro "$DEV/$PRINCIPALE" 2>/dev/null' EXIT INT TERM
	blockdev --setrw "$DEV/$PRINCIPALE" && blockdev --setrw "$CIBLE" || refus "passage en écriture refusé"
	# 4. l'écriture : l'image, puis des zéros jusqu'à la fin
	dit "ECRIT $CIBLE : $1, $TAILLE octets (sha256 $SHA), puis $((BOOT_OCTETS - TAILLE)) octets à zéro"
	pleine "$1" | dd of="$CIBLE" bs=4096 conv=notrunc,fsync 2>/dev/null || dit "dd a rendu une erreur"
	# 5. relecture depuis l'UFS
	if [ "$(relire)" = "$ATTENDU" ]; then
		dit "relu identique (partition entière, sha256 $ATTENDU) : BOOT écrit"
		return 0
	fi
	dit "RELU DIFFERENT : l'ancien BOOT est réécrit"
	dd if="$RUN/zboot-ancien.img" of="$CIBLE" bs=4096 conv=notrunc,fsync 2>/dev/null
	if [ "$(relire)" = "$ANCIEN" ]; then
		dit "ancien BOOT réécrit et relu identique"
		exit 4
	fi
	dit "ANCIEN BOOT NON PLUS : BOOT abîmé, retour par Odin"
	exit 5
}

case ${1:-} in
cible)
	[ $# = 1 ] || { dit "usage : zboot-ecrire cible (aucun argument : la cible n'est jamais choisie de dehors)"; exit 2; }
	trouver
	dit "cible : ${CIBLE##*/}, PARTNAME $NOM, $BOOT_OCTETS octets, unité principale $PRINCIPALE"
	echo "ZBOOT_CIBLE=$CIBLE"
	;;
sec)
	[ $# = 2 ] || { dit "usage : zboot-ecrire sec IMAGE"; exit 2; }
	trouver
	verifier_image "$2"
	dit "SEC (rien n'est écrit) : image $2, $TAILLE octets, sha256 $SHA"
	dit "SEC : 1. « garder » : l'ancien BOOT ($CIBLE, $BOOT_OCTETS octets) dans $RUN/zboot-ancien.img, rapatrié et vérifié par le PC"
	dit "SEC : 2. relirait l'ancien BOOT, exigerait la sha256 vérifiée par le PC, revérifierait la cible et la passerait seule en écriture"
	dit "SEC : 3. écrirait l'image ($TAILLE octets) puis $((BOOT_OCTETS - TAILLE)) octets à zéro (dd conv=fsync)"
	dit "SEC : 4. viderait tampons et cache, relirait la partition entière, comparerait la sha256 ; écart : l'ancien BOOT serait réécrit et relu"
	dit "SEC : pour écrire : zboot-ecrire garder, puis zboot-ecrire $MOT IMAGE SHA_ANCIEN (avec IMAGE.sha256)"
	echo "ZBOOT_CIBLE=$CIBLE"
	;;
garder)
	[ $# = 1 ] || { dit "usage : zboot-ecrire garder"; exit 2; }
	trouver
	garder
	echo "ZBOOT_ANCIEN=$ANCIEN"
	;;
"$MOT")
	[ $# = 3 ] || { dit "usage : zboot-ecrire $MOT IMAGE SHA_ANCIEN"; exit 2; }
	ecrire "$2" "$3"
	echo "ZBOOT_CIBLE=$CIBLE"
	;;
*)
	dit "usage : zboot-ecrire cible | sec IMAGE | garder | $MOT IMAGE SHA_ANCIEN"
	exit 2 ;;
esac

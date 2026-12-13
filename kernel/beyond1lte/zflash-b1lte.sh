#!/bin/sh
# zflash : écrit l'image de ztOS (ext4 ZR_ARCH) dans USERDATA, depuis notre
# image de secours, en tranches de 256 Mio reçues par le réseau USB et
# relues. Méthode flash-root du S9 (omonullos-beyondx b05e159,
# scripts/flash-root.sh), ADAPTÉE ; décision 2 de docs/procedures/installation-ztos.md.
# Écrit pour ztOS beyond1lte, 2026-11-22 (étape 8 du plan d'installation).
#
#   zflash ecrire-userdata   écrit dans LA partition PARTNAME=userdata
#                 (zufs flash) : SEULEMENT avec ce mot, jamais par défaut
#   zflash ecrire-system     (recovery, 2026-12-12) : même protocole, mais
#                 dans LA partition PARTNAME=system (zufs system), pour le
#                 système en lecture seule (EROFS ZR_SYS). userdata n'est pas
#                 ouverte. DISCARD y est refusé (une partition de 5,7 Gio
#                 réécrite en entier par l'image n'en a pas besoin). L'étape
#                 en cours est écrite pour l'écran de la recovery dans
#                 /run/zrecovery.etape (attente, verification, ecriture I N,
#                 relecture). ANNULATION (recovery 1.2, 2026-12-12) : entre
#                 deux demandes du PC, zflash regarde toutes les 0,2 s si
#                 l'écran a posé /run/zrecovery.annuler. Tant que rien n'a été
#                 écrit dans la session (ni WIPE0, ni WRITE, ni DISCARD), il
#                 s'arrête : code 3, verrou remis (zufs ro). Après la première
#                 écriture, la demande est retirée, notée, et refusée. Une
#                 demande restée d'avant est retirée au démarrage.
#   zflash        (sans argument, ou mot inconnu) : usage, code 2, rien fait
#   zflash ram    TEST : même protocole sur un loop d'un fichier en RAM
#                 (/run/zflash-ram.img), refuse de démarrer si un disque sd*
#                 existe. Le fichier est GARDÉ à la sortie (il tient lieu de
#                 partition : reprise après coupure, vérification après
#                 coup) et réutilisé s'il a la bonne taille ; « rm » pour
#                 repartir de zéro
#
# Le PC (scripts/flash-userdata.sh, dans WSL) mène tout ; zflash attend ses
# demandes. Chaque demande : le PC se connecte au port 5560 et envoie une
# ligne « ZFLASH1 COMMANDE arguments » suivie, pour WRITE, de la tranche
# compressée (gzip : busybox n'a pas de décompresseur zstd) ; zflash sert
# ensuite sa réponse, une ligne, sur le port 5561. WSL est en NAT : c'est
# donc le téléphone qui écoute (nc -l), le PC qui se connecte.
#
#   MANIFEST taille n mio   + n lignes « i sha256 » : l'image annoncée.
#                Refus : taille pas multiple de la tranche, plus grande que
#                la partition, n < 2, liste incomplète.
#   HASH i       SHA-256 de la tranche i de la partition, comparée au
#                manifeste (ok/diff/zero). Sert à la reprise : une tranche
#                déjà identique n'est pas renvoyée.
#   WIPE0        met la tranche 0 à zéro (superbloc ext4 primaire, et celui
#                d'Android) et la relit
#   WRITE i sha  + données : refus si sha diffère du manifeste ; la tranche
#                reçue est décompressée et vérifiée AVANT d'écrire (une
#                tranche abîmée en route n'est jamais écrite) ; dd seek= ;
#                relecture ; réponse avec la SHA-256 relue.
#   DISCARD      (2026-11-23, docs/procedures/zflash-effacement.md, accord de x13alx pour
#                le coder et le tester à vide) efface TOUTE la partition
#                (blkdiscard, morceaux de 8 Gio) avant l'écriture de l'image.
#                Accepté seulement juste après MANIFEST (aucun HASH, WIPE0 ni
#                WRITE avant), une fois par session, et si la tranche 0 N'EST
#                PAS à zéro : une tranche 0 à zéro est une installation
#                interrompue (WIPE0 la pose en premier, WRITE 0 en dernier),
#                donc une REPRISE, où DISCARD est toujours refusé. Morceaux de
#                la FIN vers le début (la tranche 0 en dernier) ; chacun :
#                tgt, blkdiscard -o -l, journal, puis RELECTURE (1 Mio par Gio
#                et le dernier Mio du morceau) : le noyau rend 0 même si l'UFS
#                refuse en route, seule la relecture le voit. Après le
#                morceau 0 : tranches 0 et n-1 relues en entier. Relecture non
#                nulle ou échec : arrêt, plus aucun WIPE0 ni WRITE dans la
#                session, l'image n'est pas écrite ; la tranche 0 garde
#                l'ancien système de fichiers tant que le morceau 0 n'est pas
#                fait, donc une relance reste une installation neuve.
#   END          fin : verrou remis, zflash s'arrête.
#
# ORDRE (imposé ici, pas seulement par le PC) :
#   - WRITE i (i >= 1) seulement si la tranche 0 est à zéro (WIPE0 ou HASH 0
#     = zéro) : un transfert coupé ne laisse aucun système de fichiers
#     reconnaissable en tête de la partition ;
#   - WRITE 0 (le superbloc, l'étiquette ZR_ARCH) seulement quand TOUTES les
#     autres tranches sont relues identiques au manifeste, dans cette session.
#
# Gardes : la cible est « zufs flashok » (PARTNAME=userdata unique, de
# 119 126 622 208 octets, état de zufs flash intact ; en ecrire-system :
# « zufs systemok », PARTNAME=system unique, de 5 976 883 200 octets), revérifiée juste
# avant CHAQUE dd, et doit rester la même partition (/dev/sdXN, jamais un
# disque, jamais /dev/sda) ; aucune écriture au-delà de la partition.
# Verrou : « zufs ro » à la fin, sur erreur et sur interruption (trap).
# Journal de chaque tranche : console, /dev/kmsg et /run/zflash.journal.
#
# EMPREINTES (recovery 1.2, 2026-12-12 ; pistes 1, 2 et 7 de
# docs/etudes/etude-duree-installation.md) :
#   - /bin/zsha256 (kernel/beyond1lte/zsha256/, notre outil : instructions
#     SHA-2 du processeur, RELECTURE DIRECTE du stockage par O_DIRECT, jamais
#     le cache du noyau) calcule les empreintes, SEULEMENT s'il passe le
#     contrôle du démarrage : comparé à sha256sum de busybox sur des blocs
#     connus (vide, « abc » et sa valeur publiée, 55 à 65 octets, 1 Mio de
#     zéros, 1 Mio + 13 octets aléatoires, par fichier et par l'entrée
#     standard) et, en relecture directe, sur deux Mio de la cible (lecture
#     seule) : le Mio 0 et le Mio 7 × tranche (1792 sur le téléphone ; le
#     dernier Mio si la partition est plus petite). Tout écart, outil absent, ou interrupteur
#     /run/zflash-busybox présent (« touch /run/zflash-busybox » avant
#     l'installation) : busybox sha256sum, comme avant la 1.2, et le journal
#     le dit. Un échec de l'outil en route : busybox jusqu'à la fin de la
#     session, noté au journal.
#   - WRITE : la tranche reçue est décompressée UNE fois, dans $W/t (en RAM) ;
#     son empreinte est vérifiée, puis c'est ce fichier qui est écrit : l'octet
#     vérifié est l'octet écrit.
#   - l'empreinte de la tranche de zéros est une constante pour 256 Mio.
# DURÉES : chaque demande est notée avec sa durée, l'attente du PC qui la
# précède, et pour WRITE le détail (décompression, contrôle du transit,
# écriture, relecture) ; à END, les totaux de la session. Pour comparer avec
# les mesures du 2026-12-12 (11 min 9 s). Horloge : /proc/uptime.
#
# Variables de TEST seulement (scripts/test-zflash-b1lte.sh) : ZFLASH_NC,
# ZFLASH_ZUFS, ZFLASH_RUN, ZFLASH_DEV, ZFLASH_SYS, ZFLASH_PORT,
# ZFLASH_SLICE_MB, ZFLASH_RAM_MB, ZFLASH_DISCARD_MB, ZFLASH_ZSHA256 (à la
# place de /bin/zsha256). Messages en ASCII.
# Codes : 0 END complet ; 1 arrêt, erreur ou END incomplet ; 2 usage, rien
# fait ; 3 annulé par l'écran de la recovery, rien écrit.
set -uf
case "${1:-}:$#" in
ecrire-userdata:1) MODE=ufs CIBLE=userdata ZOPEN=flash ZOK=flashok ;;
ecrire-system:1) MODE=ufs CIBLE=system ZOPEN=system ZOK=systemok ;;
ram:1) MODE=ram CIBLE=ram ZOPEN= ZOK= ;;
*) echo "usage : zflash ecrire-userdata | zflash ecrire-system | zflash ram (essai en RAM)" >&2; exit 2 ;;
esac
SLICE_MB=${ZFLASH_SLICE_MB:-256}
SLICE=$((SLICE_MB * 1048576))
PORT=${ZFLASH_PORT:-5560}
RPORT=$((PORT + 1))
NC=${ZFLASH_NC:-nc}
ZUFS=${ZFLASH_ZUFS:-/bin/zufs}
RUN=${ZFLASH_RUN:-/run}
DEV=${ZFLASH_DEV:-/dev}
SYS=${ZFLASH_SYS:-/sys}
RAM_MB=${ZFLASH_RAM_MB:-1024}
DCH_MB=${ZFLASH_DISCARD_MB:-8192}	# morceaux de DISCARD
DCH=$((DCH_MB * 1048576))
W=$RUN/zflash
JOURNAL=$RUN/zflash.journal
ZSHA256=${ZFLASH_ZSHA256:-/bin/zsha256}
BBSW=$RUN/zflash-busybox	# l'interrupteur : présent, busybox sha256sum seulement
# centièmes de seconde depuis le démarrage du noyau (/proc/uptime ; 0 sans lui)
cs() {
	u=0.00
	read -r u _ 2>/dev/null < /proc/uptime
	c=${u#*.}; c=${c%"${c#??}"}
	echo $(( ${u%%.*} * 100 + ${c#0} ))
}
fmt() { printf '%d.%02d s' $(($1 / 100)) $(($1 % 100)); }
T0=$(cs)
TA=0 TH=0 TG=0 TC=0 TE=0 DET=	# totaux : attente du PC, relectures, décompression, transit, écriture
# l'étape en cours, pour l'écran de la recovery : seulement en ecrire-system
STEP=
[ "$CIBLE" != system ] || STEP=$RUN/zrecovery.etape
step() { [ -z "$STEP" ] || echo "$*" > "$STEP"; }
# la demande d'annulation de l'écran : seulement en ecrire-system
CANCEL=
[ "$CIBLE" != system ] || CANCEL=$RUN/zrecovery.annuler
WROTE=0	# une tranche a été écrite dans cette session : les HASH suivants sont la relecture
TOUCHED=0	# quoi que ce soit écrit dans la session (WIPE0, WRITE, DISCARD) : plus d'annulation
LP=	# le nc qui attend le PC, quand zflash regarde aussi la demande d'annulation
RAMIMG=$RUN/zflash-ram.img	# mode ram seulement, hors de $W : gardé

log() {
	echo "zflash: $*"
	echo "$(date +%T) $*" >> "$JOURNAL"
	echo "zboot| zflash: $*" 2>/dev/null > /dev/kmsg
}
die() { log "ARRET : $*"; exit 1; }

[ ! -e "$W" ] || { echo "zflash: $W existe deja (zflash en cours ?)" >&2; exit 2; }

TGT0= L= PSIZE=
fin() {
	[ -z "$LP" ] || kill "$LP" 2>/dev/null
	if [ "$MODE" = ufs ]; then
		$ZUFS ro >> "$W/zufs.log" 2>&1 && log "verrou remis (zufs ro)" || log "ALERTE : zufs ro a echoue"
		tail -n 3 "$W/zufs.log" 2>/dev/null
	elif [ -n "$L" ]; then
		blockdev --setrw "$L" 2>/dev/null; losetup -d "$L" && log "loop $L detache"
		log "fichier garde : $RAMIMG (rm $RAMIMG pour repartir de zero)"
	fi
	rm -rf "${W:?}"
}
mkdir -p "$W" || exit 2
[ -z "$CANCEL" ] || rm -f "$CANCEL"	# une demande d'avant n'annule jamais ce travail-ci
trap fin EXIT
trap 'exit 1' INT TERM HUP
log "debut, mode $MODE, tranches de $SLICE_MB Mio, ports $PORT/$RPORT"

# --- la cible ---------------------------------------------------------
# chemin : une partition sdXN de l'UFS (jamais un disque, jamais /dev/sda),
# ou, en mode ram, NOTRE loop
check_path() {
	p=$1
	if [ "$MODE" = ram ]; then
		[ "$p" = "$L" ] && losetup "$L" 2>/dev/null | grep -qF "$RAMIMG" || return 1
		return 0
	fi
	case "$p" in "$DEV"/sda|"$DEV"/sd[a-z]) return 1 ;; "$DEV"/sd[a-z]*[0-9]) ;; *) return 1 ;; esac
	n=${p##*/}
	case "$n" in *[!a-z0-9]*) return 1 ;; esac
	[ -e "$SYS/class/block/$n/partition" ] || return 1
	[ -z "$TGT0" ] || [ "$p" = "$TGT0" ] || return 1
	return 0
}
# tgt : revérifie tout, juste avant chaque dd ; pose T
tgt() {
	T=
	if [ "$MODE" = ufs ]; then
		o=$($ZUFS $ZOK 2>&1) || { log "zufs $ZOK refuse : $(echo "$o" | tail -n 1)"; return 1; }
		T=$(echo "$o" | sed -n 's/^ZUFS_TARGET=//p')
	else
		T=$L
		[ "$(blockdev --getro "$L")" = 0 ] || { log "$L en lecture seule"; return 1; }
	fi
	check_path "$T" || { log "chemin refuse : '$T'"; T=; return 1; }
	[ "$(blockdev --getsize64 "$T" 2>/dev/null)" = "$PSIZE" ] || { log "$T : taille changee"; T=; return 1; }
	return 0
}

if [ "$MODE" = ufs ]; then
	$ZUFS $ZOPEN > "$W/zufs.log" 2>&1 || { tail -n 3 "$W/zufs.log"; die "zufs $ZOPEN a echoue"; }
	PSIZE=119126622208	# PARTNAME=userdata, relevé du 2026-11-22 (règle 12)
	[ "$CIBLE" != system ] || PSIZE=5976883200	# PARTNAME=system, relevé du 2026-12-12
	tgt || die "cible non conforme apres zufs $ZOPEN"
	TGT0=$T
else
	set +f	# le seul motif du script (set -f partout ailleurs)
	for f in "$DEV"/sd* "$SYS"/class/block/sd*; do
		[ ! -e "$f" ] || die "$f existe : un disque est present, mode ram REFUSE"
	done
	set -f
	PSIZE=$((RAM_MB * 1048576))
	if [ -e "$RAMIMG" ]; then
		[ -f "$RAMIMG" ] && [ ! -L "$RAMIMG" ] && [ "$(stat -c %s "$RAMIMG")" = "$PSIZE" ] ||
			die "$RAMIMG existe mais n'est pas un fichier de $PSIZE octets"
		log "reprise : $RAMIMG existant garde"
	else
		truncate -s "$PSIZE" "$RAMIMG" || die "truncate"
	fi
	L=$(losetup -f) || die "pas de loop libre"
	case "$L" in /dev/loop[0-9]*) ;; *) L=; die "loop inattendu" ;; esac
	( : 1<> "$L" ) 2>/dev/null || { x=$L; L=; die "$x ne s'ouvre pas en ecriture"; }
	losetup "$L" "$RAMIMG" || { L=; die "losetup"; }
	# drapeau d'un --setro précédent (voir zverrou-b1lte.sh) : une fois
	[ "$(blockdev --getro "$L")" = 0 ] || blockdev --setrw "$L"
	tgt || die "loop non conforme"
	TGT0=$T
fi
log "cible $TGT0 ($PSIZE octets)"

# --- les empreintes : zsha256 contrôlé, sinon busybox --------------------
# $W/sha.outil présent : zsha256 en service (un fichier, pas une variable :
# rd_sha tourne dans $(...) et doit pouvoir le retirer)
hex64() { case "$1" in *[!0-9a-f]*) return 1 ;; esac; [ ${#1} = 64 ]; }
outil() { [ -e "$W/sha.outil" ]; }
outil_hs() {	# outil_hs RAISON : busybox jusqu'à la fin de la session
	rm -f "$W/sha.outil"
	log "empreinte : zsha256 en echec ($1) : busybox sha256sum desormais" >&2
}
sha_fichier() {	# sha_fichier F : SHA-256 du fichier F
	if outil; then
		s=$("$ZSHA256" "$1" 2>/dev/null) && hex64 "$s" && { echo "$s"; return 0; }
		outil_hs "fichier"
	fi
	sha256sum < "$1" | cut -d' ' -f1
}
controle_outil() {	# 0 : zsha256 conforme, mis en service
	if [ -e "$BBSW" ]; then log "empreinte : busybox sha256sum (interrupteur $BBSW present)"; return 1; fi
	if [ ! -x "$ZSHA256" ]; then log "empreinte : busybox sha256sum ($ZSHA256 absent)"; return 1; fi
	d=$W/st; mkdir "$d" || return 1
	: > "$d/vide"; printf abc > "$d/abc"
	dd if=/dev/zero of="$d/zero" bs=1M count=1 2>/dev/null
	head -c 1048589 /dev/urandom > "$d/alea"	# 1 Mio + 13 : non aligné
	for l in 55 56 63 64 65; do head -c $l "$d/alea" > "$d/a$l"; done
	k=0
	for f in vide abc a55 a56 a63 a64 a65 zero alea; do
		a=$(sha256sum < "$d/$f" | cut -d' ' -f1)
		b=$("$ZSHA256" "$d/$f" 2>/dev/null); c=$("$ZSHA256" < "$d/$f" 2>/dev/null)
		hex64 "$a" && [ "$b" = "$a" ] && [ "$c" = "$a" ] ||
			{ log "empreinte : busybox sha256sum (zsha256 differe sur le bloc $f : ${b:-rien} / ${c:-rien}, busybox $a)"; rm -rf "${d:?}"; return 1; }
		k=$((k + 1))
	done
	rm -rf "${d:?}"
	# « abc » : la valeur publiée (FIPS 180-2, annexe B.1), pour les deux
	[ "$(printf abc | "$ZSHA256" 2>/dev/null)" = ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad ] ||
		{ log "empreinte : busybox sha256sum (zsha256 ne retrouve pas la valeur publiee de abc)"; return 1; }
	# relecture directe : Mio 0 et Mio 7 × tranche de la cible, lecture seule
	tgt || return 1
	m2=$((SLICE_MB * 7))
	[ $((m2 * 1048576)) -lt "$PSIZE" ] || m2=$((PSIZE / 1048576 - 1))
	for m in 0 "$m2"; do
		a=$(dd if="$T" bs=1M skip="$m" count=1 2>/dev/null | sha256sum | cut -d' ' -f1)
		b=$("$ZSHA256" -r "$T" "$m" 1 2>/dev/null)
		hex64 "$a" && [ "$b" = "$a" ] ||
			{ log "empreinte : busybox sha256sum (relecture directe de zsha256 au Mio $m : ${b:-echec}, busybox $a)"; return 1; }
		k=$((k + 1))
	done
	: > "$W/sha.outil"
	log "empreinte : zsha256 ($("$ZSHA256" -i 2>/dev/null)), relecture directe ; controle contre busybox : $k blocs identiques"
}
controle_outil || true
if [ "$SLICE_MB" = 256 ]; then	# SHA-256 de 256 Mio de zéros (constante)
	ZSHA=a6d72ac7690f53be6ae46ba88506bd97302a093f7108472bd9efc3cefda06484
else
	ZSHA=$(dd if=/dev/zero bs=1M count="$SLICE_MB" 2>/dev/null | sha256sum | cut -d' ' -f1)
fi
Z1=30e14955ebf1352266dc2ff8067e68104607e750abb9d3b36582b8af909fcb58	# SHA-256 de 1 Mio de zéros
[ $((PSIZE % 1048576)) = 0 ] && [ "$DCH_MB" -ge 1024 ] && [ $((DCH % SLICE)) = 0 ] ||
	die "taille de partition ou de morceau incoherente"

# --- état de la session (en RAM) : $W/manifest, $W/v.<i> (tranche i relue
# identique), $W/z0 (tranche 0 relue à zéro), $W/fresh (MANIFEST reçu, rien
# d'autre depuis : DISCARD permis), $W/discarded (DISCARD commencé : une
# seule fois par session), $W/dbad (DISCARD en échec : plus aucun WIPE0 ni
# WRITE dans la session) -------------------------------------------------
N=0
want() { sed -n "s/^$1 //p" "$W/manifest"; }
rd_sha() {	# rd_sha i : SHA-256 de la tranche i, lue sur la cible
	tgt || return 1
	if outil; then	# relecture directe (O_DIRECT) : le stockage, pas le cache
		s=$("$ZSHA256" -r "$T" $(($1 * SLICE_MB)) "$SLICE_MB" 2>/dev/null) && hex64 "$s" && { echo "$s"; return 0; }
		outil_hs "relecture de la tranche $1"
	fi
	dd if="$T" bs=1M skip=$(($1 * SLICE_MB)) count="$SLICE_MB" iflag=fullblock 2>/dev/null |
		sha256sum | cut -d' ' -f1
}
# rd_sha chronométrée : pose S (l'empreinte) ; durée ajoutée aux relectures
rd_t() {
	t=$(cs)
	S=$(rd_sha "$1") || return 1
	t=$(( $(cs) - t )); TH=$((TH + t)); DET="$DET ; relecture $(fmt $t)"
}
idx_ok() {
	case "$1" in ""|*[!0-9]*) return 1 ;; esac
	[ "$N" -gt 0 ] && [ "$1" -lt "$N" ] && [ $((($1 + 1) * SLICE)) -le "$PSIZE" ]
}
missing() {	# tranches 1..N-1 pas encore relues identiques
	m= i=1
	while [ $i -lt "$N" ]; do [ -e "$W/v.$i" ] || m="$m $i"; i=$((i + 1)); done
	echo "${m# }"
}

do_manifest() {	# taille n mio
	N=0
	rm -f "$W"/v.* "$W/z0" "$W/manifest" "$W/fresh"
	case "$1$2$3" in ""|*[!0-9]*) R="ERR manifeste illisible"; return ;; esac
	[ "$3" = "$SLICE_MB" ] || { R="ERR tranche de $3 Mio, zflash attend $SLICE_MB"; return; }
	[ "$1" -le "$PSIZE" ] || { R="ERR image plus grande que la partition ($1 > $PSIZE)"; return; }
	[ $(($1 % SLICE)) = 0 ] || { R="ERR taille pas multiple de la tranche"; return; }
	[ $(($1 / SLICE)) = "$2" ] && [ "$2" -ge 2 ] || { R="ERR nombre de tranches incoherent"; return; }
	tail -c +"$HL" "$W/in" > "$W/m.tmp"
	i=0
	while [ $i -lt "$2" ]; do
		s=$(sed -n "s/^$i \([0-9a-f]\{64\}\)\$/\1/p" "$W/m.tmp")
		[ -n "$s" ] || { R="ERR manifeste : tranche $i absente"; return; }
		i=$((i + 1))
	done
	[ "$(grep -c . "$W/m.tmp")" = "$2" ] || { R="ERR manifeste : lignes en trop"; return; }
	mv "$W/m.tmp" "$W/manifest"
	N=$2
	step verification
	: > "$W/fresh"
	R="OK manifeste : $1 octets, $N tranches, cible $TGT0 ($PSIZE octets)"
}

do_hash() {	# i
	rm -f "$W/fresh"
	idx_ok "$1" || { R="ERR tranche '$1' hors de l'image"; return; }
	if [ "$WROTE" = 1 ]; then step relecture; else step verification; fi
	rd_t "$1" || { R="ERR cible non conforme"; return; }
	s=$S
	if [ "$s" = "$(want "$1")" ]; then
		: > "$W/v.$1"; R="HASH $1 $s ok"
	else
		rm -f "$W/v.$1"; R="HASH $1 $s diff"
		if [ "$1" = 0 ] && [ "$s" = "$ZSHA" ]; then : > "$W/z0"; R="HASH 0 $s zero"; fi
	fi
	[ "$1" != 0 ] || [ "$s" = "$ZSHA" ] || rm -f "$W/z0"
}

do_wipe0() {
	rm -f "$W/fresh"
	[ "$N" -gt 0 ] || { R="ERR pas de manifeste"; return; }
	[ ! -e "$W/dbad" ] || { R="ERR WIPE0 refuse : DISCARD en echec dans cette session"; return; }
	rm -f "$W/v.0" "$W/z0"
	tgt || { R="ERR cible non conforme"; return; }
	log "WIPE0 : tranche 0 mise a zero sur $T"
	TOUCHED=1
	t=$(cs)
	dd if=/dev/zero of="$T" bs=1M count="$SLICE_MB" conv=notrunc,fsync 2>/dev/null ||
		{ R="ERR dd (wipe0)"; return; }
	t=$(( $(cs) - t )); TE=$((TE + t)); DET=" ; ecriture $(fmt $t)"
	rd_t 0 || { R="ERR cible non conforme"; return; }
	s=$S
	if [ "$s" = "$ZSHA" ]; then : > "$W/z0"; R="WIPE0 $s ok"; else R="WIPE0 $s diff"; fi
}

do_write() {	# i sha
	rm -f "$W/fresh"
	[ ! -e "$W/dbad" ] || { R="ERR tranche $1 refusee : DISCARD en echec dans cette session"; return; }
	idx_ok "$1" || { R="ERR tranche '$1' hors de l'image ou de la partition"; return; }
	[ "$2" = "$(want "$1")" ] || { R="ERR tranche $1 : sha differente du manifeste"; return; }
	if [ "$1" = 0 ]; then
		m=$(missing)
		[ -z "$m" ] || { R="ERR tranche 0 refusee : tranches non verifiees : $m"; return; }
	else
		[ -e "$W/z0" ] || { R="ERR tranche $1 refusee : tranche 0 pas a zero (WIPE0 d'abord)"; return; }
	fi
	rm -f "$W/v.$1" "$W/t"
	# une seule décompression, en RAM : c'est ce fichier, vérifié, qui est écrit
	t=$(cs)
	tail -c +"$HL" "$W/in" | gunzip -c > "$W/t" 2>/dev/null
	rm -f "$W/in"	# 95 Mo de moins en RAM ; la boucle ne le relit plus
	t=$(( $(cs) - t )); TG=$((TG + t)); DET=" ; decompression $(fmt $t)"
	t=$(cs)
	s=$(sha_fichier "$W/t")
	t=$(( $(cs) - t )); TC=$((TC + t)); DET="$DET ; transit $(fmt $t)"
	[ "$s" = "$2" ] && [ "$(stat -c %s "$W/t")" = "$SLICE" ] ||
		{ rm -f "$W/t"; log "tranche $1 abimee en route ($s), rien ecrit"; R="BAD $1 transit"; return; }
	tgt || { rm -f "$W/t"; R="ERR cible non conforme"; return; }
	log "tranche $1 : ecriture sur $T a $(($1 * SLICE_MB)) Mio"
	WROTE=1 TOUCHED=1
	if [ "$1" = 0 ]; then step "ecriture $N $N"; else step "ecriture $1 $N"; fi
	t=$(cs)
	dd if="$W/t" of="$T" bs=1M seek=$(($1 * SLICE_MB)) count="$SLICE_MB" iflag=fullblock conv=notrunc,fsync 2>/dev/null ||
		{ rm -f "$W/t"; R="ERR dd (tranche $1)"; return; }
	rm -f "$W/t"
	t=$(( $(cs) - t )); TE=$((TE + t)); DET="$DET ; ecriture $(fmt $t)"
	[ "$1" != 0 ] || rm -f "$W/z0"
	rd_t "$1" || { R="ERR cible non conforme"; return; }
	s=$S
	if [ "$s" = "$2" ]; then : > "$W/v.$1"; R="WRITE $1 $s ok"; else R="WRITE $1 $s diff"; fi
}

rd_mib() {	# rd_mib m : SHA-256 du Mio numéro m de la cible
	tgt || return 1
	if outil; then
		s=$("$ZSHA256" -r "$T" "$1" 1 2>/dev/null) && hex64 "$s" && { echo "$s"; return 0; }
		outil_hs "relecture du Mio $1"
	fi
	dd if="$T" bs=1M skip="$1" count=1 2>/dev/null | sha256sum | cut -d' ' -f1
}
do_discard() {
	[ "$CIBLE" != system ] || { R="ERR DISCARD refuse : pas pour la partition system"; return; }
	[ "$N" -gt 0 ] || { R="ERR pas de manifeste"; return; }
	[ ! -e "$W/discarded" ] || { R="ERR DISCARD deja fait dans cette session"; return; }
	[ -e "$W/fresh" ] || { R="ERR DISCARD refuse : seulement juste apres MANIFEST (installation neuve)"; return; }
	rm -f "$W/fresh"
	s=$(rd_sha 0) || { R="ERR cible non conforme"; return; }
	[ "$s" != "$ZSHA" ] || { R="ERR DISCARD refuse : tranche 0 a zero, installation interrompue (reprise) : relancer sans --effacer-tout"; return; }
	: > "$W/discarded"
	: > "$W/dbad"	# retiré seulement à la fin, tout relu à zéro
	TOUCHED=1
	nb=$(((PSIZE + DCH - 1) / DCH))
	k=$nb
	while [ "$k" -gt 0 ]; do
		k=$((k - 1))
		off=$((k * DCH)); len=$DCH
		[ $((off + len)) -le "$PSIZE" ] || len=$((PSIZE - off))
		c="morceau $((k + 1))/$nb"
		tgt || { R="ERR DISCARD $c : cible non conforme, arret, image non ecrite"; return; }
		log "DISCARD $c : $off +$len octets sur $T"
		if ! blkdiscard -o "$off" -l "$len" "$T" 2> "$W/discard.err"; then
			e=$(tail -n 1 "$W/discard.err")
			R="ERR DISCARD $c refuse ($e) : arret, image non ecrite"; return
		fi
		# relecture : 1 Mio par Gio du morceau, et son dernier Mio
		m=$((off / 1048576)); e=$(((off + len) / 1048576))
		while :; do
			s=$(rd_mib "$m") || { R="ERR cible non conforme"; return; }
			[ "$s" = "$Z1" ] || { R="ERR DISCARD $c : relecture non nulle a $m Mio (l'UFS n'a pas efface, le noyau a dit succes) : arret, image non ecrite"; return; }
			[ "$m" != $((e - 1)) ] || break
			m=$((m + 1024)); [ "$m" -lt "$e" ] || m=$((e - 1))
		done
	done
	for i in 0 $((N - 1)); do
		s=$(rd_sha "$i") || { R="ERR cible non conforme"; return; }
		[ "$s" = "$ZSHA" ] || { R="ERR DISCARD : tranche $i relue non nulle, arret, image non ecrite"; return; }
	done
	rm -f "$W/dbad"; : > "$W/z0"
	R="DISCARD ok : $nb morceaux, $PSIZE octets, relus a zero"
}

# listen : attend la demande suivante du PC. En ecrire-system, regarde aussi
# toutes les 0,2 s la demande d'annulation de l'écran : acceptée (code 3,
# verrou remis par fin) seulement si rien n'a été écrit ; sinon retirée,
# notée, et le travail continue. Jamais pendant une demande : entre deux.
listen() {
	if [ -z "$CANCEL" ]; then
		$NC -l -p "$PORT" < /dev/null > "$W/in" 2>/dev/null
		return 0
	fi
	$NC -l -p "$PORT" < /dev/null > "$W/in" 2>/dev/null &
	LP=$!
	while kill -0 "$LP" 2>/dev/null; do
		if [ -e "$CANCEL" ]; then
			rm -f "$CANCEL"
			if [ "$TOUCHED" = 0 ]; then
				kill "$LP" 2>/dev/null
				wait "$LP" 2>/dev/null
				LP=
				log "ANNULE par l'ecran de la recovery : rien n'a ete ecrit"
				exit 3
			fi
			log "annulation refusee : l'ecriture a commence"
		fi
		sleep 0.2
	done
	wait "$LP" 2>/dev/null
	LP=
}

# --- la boucle ---------------------------------------------------------
log "pret : en attente du PC (scripts/flash-userdata.sh ou flash-systeme.sh) ; demarrage $(fmt $(( $(cs) - T0 )))"
step attente
while :; do
	rm -f "$W/in" "$W/out" "$W/t"
	t=$(cs)
	listen
	ta=$(( $(cs) - t )); TA=$((TA + ta))
	H=$(head -n 1 "$W/in")
	HL=$((${#H} + 2))	# premier octet après la ligne d'en-tête
	set -- $H
	R="ERR demande illisible" DET=
	td=$(cs)
	if [ "${1:-}" = ZFLASH1 ]; then
		case "${2:-}" in
		MANIFEST) do_manifest "${3:-}" "${4:-}" "${5:-}" ;;
		HASH) do_hash "${3:-}" ;;
		WIPE0) do_wipe0 ;;
		DISCARD) do_discard ;;
		WRITE) do_write "${3:-}" "${4:-}" ;;
		END) if [ "$N" -gt 0 ] && [ -e "$W/v.0" ] && [ -z "$(missing)" ]; then R="END complet"; else R="END incomplet"; fi ;;
		esac
	fi
	td=$(( $(cs) - td ))
	log "${2:-?} ${3:-} -> $R [$(fmt $td)$DET ; attente du PC $(fmt $ta)]"
	if [ "${2:-}" = END ]; then
		if outil; then e="zsha256 ($("$ZSHA256" -i 2>/dev/null))"; else e="busybox sha256sum"; fi
		log "durees de la session : total $(fmt $(( $(cs) - T0 ))) ; attente du PC et reception $(fmt $TA) ; relectures $(fmt $TH) ; decompression $(fmt $TG) ; controle du transit $(fmt $TC) ; ecriture $(fmt $TE) ; empreinte : $e"
	fi
	echo "$R" > "$W/out"
	$NC -l -p "$RPORT" < "$W/out" 2>/dev/null
	[ "${2:-}" != END ] || break
done
case "$R" in "END complet") exit 0 ;; *) exit 1 ;; esac

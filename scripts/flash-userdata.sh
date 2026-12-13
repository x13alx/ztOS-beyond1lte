#!/bin/bash
# Côté PC (WSL) de l'écriture de USERDATA : mène zflash (kernel/beyond1lte/
# zflash-b1lte.sh), lancé à la main sur le téléphone depuis notre image de
# secours par « zflash ecrire-userdata » (jamais par défaut ; « zflash ram »
# pour l'essai en RAM). Méthode flash-root du S9 (omonullos-beyondx b05e159,
# scripts/flash-root.sh), adaptée : décision 2 de docs/procedures/installation-ztos.md.
# Écrit pour ztOS beyond1lte, 2026-11-22 (étape 8).
#
#   bash scripts/flash-userdata.sh IMAGE.img
#   bash scripts/flash-userdata.sh --effacer-tout IMAGE.img
#
# --effacer-tout (2026-11-23, docs/procedures/zflash-effacement.md) : installation NEUVE
# seulement. Juste après le manifeste, DISCARD : le téléphone efface toute la
# partition (blkdiscard, morceaux de 8 Gio, de la fin vers le début) et relit
# des zéros ; puis WIPE0, puis la suite habituelle. Le téléphone refuse
# DISCARD lors d'une reprise (tranche 0 à zéro) : relancer alors SANS
# l'option. Après un refus de DISCARD (relecture non nulle), rien de l'image
# n'est écrit : décision de x13alx.
#
# IMAGE : l'ext4 ZR_ARCH NON compressé (pas le .zst), taille multiple de
# 256 Mio. Ordre :
#   1. manifeste (taille, SHA-256 de chaque tranche de 256 Mio) ;
#   2. HASH de chaque tranche de la partition : celles déjà identiques sont
#      sautées (reprise d'un transfert interrompu) ;
#   3. s'il reste des tranches 1..n-1 à écrire et que la tranche 0 n'est
#      pas à zéro : WIPE0 (plus aucun superbloc en tête de la partition) ;
#   4. chaque tranche 1..n-1 à écrire : envoi (gzip -1), relecture par le
#      téléphone, SHA-256 comparée à celle du PC ; 3 essais ;
#   5. vérification de TOUTES les tranches 1..n-1 (HASH) ;
#   6. la tranche 0 (superbloc, étiquette ZR_ARCH), EN DERNIER, 3 essais.
#      HASH 0 juste avant (« déjà identique ? », pour la reprise), SAUF si la
#      tranche 0 est connue à zéro dans cette session (WIPE0 ok, ou HASH 0
#      initial « zero ») : elle ne peut alors pas être déjà identique
#      (recovery 1.2, piste 7 de docs/etudes/etude-duree-installation.md) ;
#   7. vérification finale des tranches 1..n-1, puis END (le téléphone
#      remet le verrou, et refuse « END complet » si la tranche 0 n'a pas
#      été relue identique dans la session). La tranche 0 n'y est pas
#      relue une seconde fois : WRITE 0 ou HASH 0 vient de la relire (piste
#      7). Sur erreur aussi : END, pour remettre le verrou.
# Relancer la même commande après une coupure reprend où on en était.
#
# Le système en lecture seule (2026-12-12) : scripts/flash-systeme.sh appelle
# ce script avec ZFLASH_FORMAT=erofs. L'image est alors un EROFS d'étiquette
# ZR_SYS, destiné à « zflash ecrire-system » (partition system) ; sa taille
# n'a pas à être un multiple de la tranche : la dernière tranche est
# complétée par des zéros à l'envoi, le fichier n'est pas modifié.
# --effacer-tout est refusé dans ce format.
#
# Variables : ZFLASH_HOST (172.16.42.1), ZFLASH_PORT (5560, réponses sur
# 5561). Pour les tests seulement : ZFLASH_NC, ZFLASH_SLICE_MB,
# ZFLASH_LABEL (ZR_ARCH ; ZR_TEST pour l'essai en RAM), ZFLASH_TRIES,
# ZFLASH_WAIT, ZFLASH_REPLY_TRIES, ZFLASH_REPLY_IDLE (5 s).
set -uo pipefail
EFFACER=0
if [ "${1:-}" = --effacer-tout ]; then EFFACER=1; shift; fi
case "${1:-}" in -*) echo "option inconnue : $1" >&2; exit 2 ;; esac
IMG=${1:?usage : flash-userdata.sh [--effacer-tout] IMAGE.img}
HOST=${ZFLASH_HOST:-172.16.42.1}
PORT=${ZFLASH_PORT:-5560}
RPORT=$((PORT + 1))
NC=${ZFLASH_NC:-nc}
SLICE_MB=${ZFLASH_SLICE_MB:-256}
SLICE=$((SLICE_MB * 1048576))
FORMAT=${ZFLASH_FORMAT:-ext4}
case "$FORMAT" in ext4|erofs) ;; *) echo "ZFLASH_FORMAT inconnu : $FORMAT" >&2; exit 2 ;; esac
if [ "$FORMAT" = erofs ]; then LABEL=${ZFLASH_LABEL:-ZR_SYS}; else LABEL=${ZFLASH_LABEL:-ZR_ARCH}; fi
[ "$FORMAT" = ext4 ] || (( ! EFFACER )) || { echo "--effacer-tout : pas pour le systeme (erofs)" >&2; exit 2; }
TRIES=${ZFLASH_TRIES:-30}		# connexions à la demande
WAIT=${ZFLASH_WAIT:-1}			# secondes entre deux essais
RTRIES=${ZFLASH_REPLY_TRIES:-900}	# attente de la réponse (relecture : long)
RIDLE=${ZFLASH_REPLY_IDLE:-5}		# liaison de réponse muette : rendue après RIDLE s
TMP=$(mktemp -d)
DONE=0
die() { echo "flash-userdata: $*" >&2; exit 1; }

# --- l'image -------------------------------------------------------------
case "$IMG" in *.zst|*.gz|*.xz) die "image compressee : donner le .img ext4" ;; esac
[ -f "$IMG" ] && [ -s "$IMG" ] || die "pas d'image : $IMG"
RAW=$(stat -c %s "$IMG")	# taille du fichier
SIZE=$RAW			# taille annoncée au téléphone : multiple de la tranche
if [ "$FORMAT" = erofs ]; then
	(( RAW % 4096 == 0 )) || die "taille $RAW pas multiple de 4096"
	SIZE=$(( (RAW + SLICE - 1) / SLICE * SLICE ))
	# EROFS : nombre magique e2 e1 f5 e0 à l'octet 1024, étiquette (16 octets) à l'octet 1088
	[ "$(dd if="$IMG" bs=1 skip=1024 count=4 status=none | od -An -tx1 | tr -d ' \n')" = e2e1f5e0 ] ||
		die "pas un EROFS (nombre magique absent)"
	lab=$(dd if="$IMG" bs=1 skip=1088 count=16 status=none | tr -d '\0')
	[ "$lab" = "$LABEL" ] || die "pas un EROFS d'etiquette $LABEL (etiquette : '${lab:-aucune}')"
else
	(( SIZE % SLICE == 0 )) || die "taille $SIZE pas multiple de $SLICE_MB Mio"
	lab=$(dumpe2fs -h "$IMG" 2>/dev/null | sed -n 's/^Filesystem volume name: *//p')
	[ "$lab" = "$LABEL" ] || die "pas un ext4 d'etiquette $LABEL (etiquette : '${lab:-aucune}')"
fi
PAD=$(( SIZE - RAW ))		# zéros ajoutés à la dernière tranche (erofs seulement)
N=$(( SIZE / SLICE ))
(( N >= 2 )) || die "image trop petite ($N tranche)"
echo "image $IMG : $RAW octets, $FORMAT $LABEL, $N tranches de $SLICE_MB Mio ($PAD octets de zeros en fin) -> $HOST:$PORT"
# tranche i : SLICE octets exactement, la dernière complétée par des zéros
tranche() {
	dd if="$IMG" bs=1M skip=$(($1 * SLICE_MB)) count="$SLICE_MB" status=none
	if (( $1 == N - 1 && PAD > 0 )); then head -c "$PAD" /dev/zero; fi
}

: > "$TMP/manifest"
for ((i = 0; i < N; i++)); do
	s=$(tranche "$i" | sha256sum | cut -d' ' -f1)
	echo "$i $s" >> "$TMP/manifest"
	SHA[i]=$s
done

# --- une demande, une réponse -------------------------------------------------
# req COMMANDE [fichier de données] : affiche la ligne de réponse du téléphone
req() {
	{ echo "ZFLASH1 $1"; [ -z "${2:-}" ] || cat "$2"; } > "$TMP/req"
	local t=0
	until $NC -N "$HOST" "$PORT" < "$TMP/req" 2>/dev/null; do
		t=$((t + 1)); (( t < TRIES )) || { echo "ECHEC connexion"; return 1; }
		sleep "$WAIT"
	done
	# La réponse : une ligne sur RPORT. -w RIDLE (2026-11-24) : nc rend la main
	# RIDLE s après la dernière donnée reçue, même si le téléphone garde la
	# liaison ouverte (vu le 2026-11-24 : le téléphone avait répondu ERR à
	# DISCARD, le PC restait bloqué). Toutes les 30 s d'attente, une ligne sur
	# la sortie d'erreur dit ce qu'on attend.
	local r= u=0 t0=$SECONDS dit=$SECONDS
	while :; do
		r=$($NC -d -w "$RIDLE" "$HOST" "$RPORT" 2>/dev/null | head -n 1)
		[ -z "$r" ] || break
		u=$((u + 1)); (( u < RTRIES )) || { echo "ECHEC reponse"; return 1; }
		if (( SECONDS - dit >= 30 )); then
			dit=$SECONDS
			echo "  ... ${1%% *} : en attente de la reponse du telephone depuis $((SECONDS - t0)) s" >&2
		fi
		sleep "$WAIT"
	done
	# un refus s'affiche tout de suite, sur la sortie d'erreur aussi
	[[ $r != ERR* ]] || echo "REFUS du telephone (${1%% *}) : $r" >&2
	echo "$r"
}
# fin anormale (erreur, Ctrl+C) : END pour que zflash remette le verrou. Si
# la coupure tombe pendant une demande, le téléphone finit de la traiter
# puis attend de servir sa réponse sur RPORT : on la lit d'abord (sinon
# END serait refusé sur PORT), et on réessaie quelques fois.
finish() {
	if (( ! DONE )); then
		echo "fin anormale : END envoye pour remettre le verrou" >&2
		local k r
		for ((k = 0; k < ${ZFLASH_END_TRIES:-20}; k++)); do
			$NC -d -w 2 "$HOST" "$RPORT" > /dev/null 2>&1
			r=$(TRIES=1 RTRIES=10 req END)
			[[ $r == END* ]] && { echo "$r" >&2; break; }
			sleep "$WAIT"
		done
		[[ ${r:-} == END* ]] || echo "END non recu par zflash : Ctrl+C sur zflash (telnet) pour remettre le verrou" >&2
	fi
	rm -rf "${TMP:?}"
}
trap finish EXIT

ZERO=$(head -c "$SLICE" /dev/zero | sha256sum | cut -d' ' -f1)	# une tranche de zéros
Z0=0	# la tranche 0 est connue à zéro dans cette session (WIPE0 ok, ou HASH 0 « zero »)

r=$(req "MANIFEST $SIZE $N $SLICE_MB" "$TMP/manifest")
echo "$r"
[[ $r == OK* ]] || die "manifeste refuse"

# --- effacement complet (--effacer-tout) : avant toute autre demande --------
if (( EFFACER )); then
	echo "DISCARD : effacement de toute la partition puis relecture ($(date +%T))"
	r=$(req DISCARD); echo "$r"
	[[ $r == "DISCARD ok"* ]] || die "effacement refuse ou en echec : image NON ecrite"
	r=$(req WIPE0); echo "$r"
	[[ $r == "WIPE0 "*" ok" ]] || die "WIPE0 apres DISCARD a echoue"
	Z0=1
fi

# --- état de la partition ---------------------------------------------------
declare -a ST
todo=()
for ((i = 0; i < N; i++)); do
	r=$(req "HASH $i")
	set -- $r
	[ "${1:-}" = HASH ] && [ "${2:-}" = "$i" ] || die "reponse inattendue a HASH $i : $r"
	ST[i]=$4	# HASH i sha ok/diff/zero
	(( i == 0 )) || [ "$4" = ok ] || todo+=("$i")
done
[ "${ST[0]}" != zero ] || Z0=1
echo "partition : ${#todo[@]} tranche(s) 1..$((N - 1)) a ecrire, tranche 0 : ${ST[0]}"

# put i : envoie la tranche i, 3 essais ; 0 si relue identique
put() {
	tranche "$1" | gzip -1 -c > "$TMP/slice.gz"
	local try r
	for try in 1 2 3; do
		r=$(req "WRITE $1 ${SHA[$1]}" "$TMP/slice.gz")
		if [ "$r" = "WRITE $1 ${SHA[$1]} ok" ]; then
			printf '%3d/%d  ecrite et relue  %s\n' "$(($1 + 1))" "$N" "$(date +%T)"
			return 0
		fi
		echo "   tranche $1, essai $try : $r" >&2
		case "$r" in ERR*|ECHEC*) return 1 ;; esac
	done
	return 1
}

if (( ${#todo[@]} > 0 )); then
	if [ "${ST[0]}" != zero ]; then
		r=$(req WIPE0); echo "$r"
		[[ $r == "WIPE0 "*" ok" ]] || die "WIPE0 a echoue"
		Z0=1
	fi
	for i in "${todo[@]}"; do put "$i" || die "tranche $i : echec, arret"; done
fi
for ((i = 1; i < N; i++)); do
	r=$(req "HASH $i")
	[[ $r == "HASH $i "*" ok" ]] || die "verification avant la tranche 0 : $r"
done
echo "tranches 1..$((N - 1)) verifiees ; tranche 0 en dernier"
if (( Z0 )) && [ "${SHA[0]}" != "$ZERO" ]; then
	# à zéro dans cette session : ne peut pas être déjà identique, pas de HASH 0
	put 0 || die "tranche 0 : echec, arret"
else
	r=$(req "HASH 0")
	if [[ $r == "HASH 0 "*" ok" ]]; then echo "tranche 0 deja identique"; else put 0 || die "tranche 0 : echec, arret"; fi
fi
# la tranche 0 vient d'être relue identique (WRITE 0 ok ou HASH 0 ok) : 1..n-1
for ((i = 1; i < N; i++)); do
	r=$(req "HASH $i")
	[[ $r == "HASH $i "*" ok" ]] || die "verification finale : $r"
done
r=$(req END); echo "$r"
[ "$r" = "END complet" ] || die "fin : $r"
DONE=1
if [ "$FORMAT" = erofs ]; then
	echo "FLASH_SYSTEME_OK $N tranches verifiees ; verrou remis par zflash"
else
	echo "FLASH_USERDATA_OK $N tranches verifiees ; verrou remis par zflash"
fi

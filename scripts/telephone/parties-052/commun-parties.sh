# commun-parties.sh : partie commune des parties « micro » et « modem » de la
# séance groupée de la 0.5.2 (forme B). Écrit pour ztOS beyond1lte par x13alx,
# avec Claude (Anthropic), 2026-12-12, branche 052-micro-modem-seances.
# Lu par « . » depuis micro/micro.sh et modem/modem.sh, jamais lancé seul.
# Marche à suivre : docs/seances/parties-052-micro-modem.md.
#
# Contrat avec la séance groupée (à insérer, voir la marche à suivre) :
#   - chaque commande écrit UN fichier, $SORTIE/<nom>.txt, qui se termine
#     TOUJOURS par « == verdict : <nom> <RESULTAT> : <une ligne> » puis FIN ;
#     RESULTAT : CONFORME, ECART (fini, mais une valeur hors de l'attendu, à
#     montrer à x13alx), ARRET (une garde a arrêté la partie), INTERROMPU
#     (signal, ou sortie avant la fin) ;
#   - la même ligne de verdict est ajoutée à $SORTIE/verdicts.txt ;
#   - code de retour : 0 pour CONFORME, 1 sinon.
#   $SORTIE : PARTIES_SORTIE, sinon <dossier des parties>/sortie.
#
# Tout ce qui sort passe par masque.sed (suites de 9 chiffres ou plus,
# adresses MAC, lignes nommant IMEI, IMSI, ICCID, MSISDN, numéro de série) et
# le nom de la machine est remplacé par HOTE (règle 3).
#
# Gardes : PATH commence par garde/ (refus de i2cset, i2cget, i2ctransfer,
# dd, losetup, modprobe, rmmod, insmod, blockdev, btattach, btmgmt, fastboot,
# zflash, zdata ; mount et umount restreints, voir garde/mount). Les quelques
# actions voulues passent par les VRAIS programmes, appelés par leur chemin
# (vrai NOM), dans des fonctions qui vérifient leurs arguments.
#
# Variables d'ESSAI (scripts/test-parties-052-*.sh, sur le PC) :
#   PARTIES_ESSAI=1  autorise le lancement sans root ;
#   PARTIES_RACINE   préfixe de /sys, /proc, /run, /etc, /var, /dev ;
#   PARTIES_CHEMIN   PATH « système » (les faux programmes en tête).
set -u
PD=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SORTIE=${PARTIES_SORTIE:-$PD/sortie}
R=${PARTIES_RACINE:-}
ESSAI=${PARTIES_ESSAI:-0}
if [ "$ESSAI" != 1 ] && [ "$(id -u)" != 0 ]; then
	echo "REFUS : à lancer avec sudo" >&2
	exit 1
fi
mkdir -p "$SORTIE" || { echo "REFUS : $SORTIE impossible à créer" >&2; exit 1; }

CHEMIN_SYS=${PARTIES_CHEMIN:-/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin}
vrai() {	# vrai NOM : chemin du vrai programme, jamais celui de garde/
	local p
	p=$(PATH=$CHEMIN_SYS command -v "$1" 2>/dev/null) || return 1
	case $p in "$PD"/garde/*) return 1 ;; esac
	echo "$p"
}
export PATH=$PD/garde:$CHEMIN_SYS
export LC_ALL=C.UTF-8
export PARTIES_PD=$PD

HOTE=$(cat /proc/sys/kernel/hostname 2>/dev/null)
[ "$HOTE" = localhost ] && HOTE=
masque_cmd() {	# la commande de masquage, sur l'entrée standard
	if [ -n "$HOTE" ]; then
		sed -u -E -f "$PD/masque.sed" -e "s/(^|[^A-Za-z0-9_-])$HOTE([^A-Za-z0-9_-]|\$)/\\1HOTE\\2/g"
	else
		sed -u -E -f "$PD/masque.sed"
	fi
}
masque() { masque_cmd; }

# --- sortie, verdict ---
# sortie_vers NOM : tout ce qui suit va, masqué, à l'écran et dans
# $SORTIE/NOM.txt. Le tee dans sa propre session (setsid) : ni Ctrl+C ni la
# fermeture de la console ne l'atteignent (micro-m6.sh, 2026-12-11).
NOM_PARTIE= FICHIER_PARTIE= TEE_PID=
sortie_vers() {
	NOM_PARTIE=$1
	FICHIER_PARTIE=$SORTIE/$1.txt
	if [ -e "$FICHIER_PARTIE" ]; then
		mv -f "$FICHIER_PARTIE" "$FICHIER_PARTIE.$(date +%Y%m%d-%H%M%S).$$"
	fi
	: > "$FICHIER_PARTIE"
	exec 3>&1
	exec > >(exec setsid bash -c 'trap "" HUP INT; '"$(declare -f masque_cmd)"'; HOTE=$1 PD=$2; masque_cmd | tee -a "$3"' _ "$HOTE" "$PD" "$FICHIER_PARTIE") 2>&1
	TEE_PID=$!
	trap fin_partie EXIT
	trap 'SIGNAL=INT; exit 130' INT
	trap 'SIGNAL=TERM; exit 143' TERM
	trap 'SIGNAL=HUP; exit 129' HUP
}
ECARTS=0 ARRETS=0 FINI=0 SIGNAL= RESUME= PREMIER_ECART=
RETOUR_ARRIERE=:	# fonction appelée à la fin, quel que soit le résultat
dit() { echo "$*"; }
ok() { echo "ok     $*"; }
ecart() { echo "ECART  $*"; ECARTS=$((ECARTS + 1)); [ -n "$PREMIER_ECART" ] || PREMIER_ECART=$*; }
# ARRET : la raison devient la ligne du verdict
arret() { echo "ARRET  $*"; ARRETS=1; RESUME=$*; exit 1; }
resume() { RESUME="$*"; }	# la ligne du verdict
fin_partie() {
	local rc=$? r
	trap - EXIT INT TERM HUP
	$RETOUR_ARRIERE
	if [ -n "$SIGNAL" ]; then echo "interrompu : signal $SIGNAL"; r=INTERROMPU
	elif [ "$ARRETS" != 0 ]; then r=ARRET
	elif [ "$FINI" != 1 ]; then echo "interrompu : sortie avant la fin (code $rc)"; r=INTERROMPU
	elif [ "$ECARTS" != 0 ]; then r=ECART
	else r=CONFORME; fi
	[ "$r" = INTERROMPU ] && RESUME="interrompu${SIGNAL:+ (signal $SIGNAL)}${RESUME:+ ; $RESUME}"
	[ "$r" = ECART ] && RESUME="$ECARTS écart(s), dont : $PREMIER_ECART${RESUME:+ ; $RESUME}"
	local v="== verdict : $NOM_PARTIE $r : ${RESUME:-voir le fichier}"
	echo "$v"
	echo FIN
	printf '%s\n' "$v" | masque >> "$SORTIE/verdicts.txt"
	exec 1>&3 2>&3
	[ -n "$TEE_PID" ] && wait "$TEE_PID" 2>/dev/null
	[ -n "${SUDO_UID:-}" ] && chown -R "$SUDO_UID:${SUDO_GID:-$SUDO_UID}" "$SORTIE" 2>/dev/null
	sync
	[ "$r" = CONFORME ] && exit 0
	exit 1
}

un() { local l=; [ -r "$1" ] && IFS= read -r l < "$1" 2>/dev/null; printf '%s' "$l"; }
# noyau DEPUIS : le journal du noyau depuis l'instant DEPUIS (secondes epoch)
noyau() { journalctl -k -b --no-pager -o cat --since "@$1" 2>/dev/null; }
# ecran : 1 allumé, 0 éteint, ? inconnu (connecteur DSI, sinon dpms ; même
# ordre que la méthode de la séance 052-2, dbd2361)
ecran() {
	local f v
	for f in "$R"/sys/class/drm/card*-DSI-*/enabled; do
		v=$(un "$f")
		case $v in enabled) echo 1; return ;; disabled) echo 0; return ;; esac
	done
	for f in "$R"/sys/class/drm/card*-DSI-*/dpms; do
		v=$(un "$f")
		case $v in On) echo 1; return ;; Off|Standby|Suspend) echo 0; return ;; esac
	done
	echo '?'
}
# attend SECONDES COMMANDE... : vrai dès que la commande l'est (pas de 1 s)
PAS=${PARTIES_PAS:-1}
attend() {
	local n=$1 t=0; shift
	while ! "$@"; do
		[ "$t" -lt "$n" ] || return 1
		sleep "$PAS"; t=$((t + 1))
	done
}
contexte() {
	dit "date : $(date '+%F %T %Z')"
	dit "noyau : $(uname -r) $(uname -v)"
	dit "image : $(grep -hE '^(VERSION_ID|BUILD_ID)=' "$R/usr/lib/os-release" 2>/dev/null | tr '\n' ' ')"
	dit "paquet : $(cat "$PD/VERSION-PARTIES" 2>/dev/null || echo 'non construit (essai)')"
	if [ -r "$PD/SHA256SUMS" ]; then
		(cd "$PD" && sha256sum -c --quiet SHA256SUMS) || arret "sommes du paquet fausses (SHA256SUMS)"
		ok "sommes du paquet justes"
	fi
}

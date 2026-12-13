# commun.sh : partie commune des trois étapes de la séance de relevés 052-1
# (docs/materiel/releves-052-seance-1.md). Écrit pour ztOS beyond1lte par
# x13alx, avec Claude (Anthropic), 2026-12-12. Lu par « . », jamais lancé seul.
#
# LECTURE SEULE (règle 1). Ce fichier met en place les gardes :
#   - PATH commence par garde/ : devmem (lecture 32 bits, blocs connus),
#     i2ctransfer (pointeur puis lecture, registres effacés à la lecture
#     refusés), et un refus pour i2cset, i2cget, modprobe, insmod, rmmod,
#     mount, umount, losetup, blockdev, dd, btattach, btmgmt ;
#   - les variables de zbt-b1lte et de zmesure-b1lte pointent vers ces gardes ;
#   - zbt-b1lte ne lit pas l'EFS (ZB_EFS_PARTS sur un nom qui n'existe pas)
#     et n'écrit rien dans le journal du noyau (ZB_KMSG=/dev/null).
# Tout ce qui est écrit va dans le dossier de la séance (~/releve-052), sur
# les données ; rien dans /usr, /etc, /sys, /proc ni le matériel.
set -u
D=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
S=$D/sortie
[ "$(id -u)" = 0 ] || { echo "REFUS : à lancer avec sudo" >&2; exit 1; }
mkdir -p "$S/max" "$D/run/zmesure" || { echo "REFUS : $S impossible à créer" >&2; exit 1; }

CHEMIN_SYS=${SEANCE_CHEMIN:-/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin}
trouve() {	# trouve NOM : le vrai programme, jamais celui de garde/
	local p
	p=$(PATH=$CHEMIN_SYS command -v "$1" 2>/dev/null) || return 1
	case $p in "$D"/garde/*) return 1 ;; esac
	echo "$p"
}
VRAI_DEVMEM=$(trouve devmem) || VRAI_DEVMEM=
VRAI_I2CTRANSFER=$(trouve i2ctransfer) || VRAI_I2CTRANSFER=
export VRAI_DEVMEM VRAI_I2CTRANSFER
export PATH=$D/garde:$CHEMIN_SYS
export LC_ALL=C.UTF-8

# zbt-b1lte (branche 052-bluetooth, mode « lire ») : rien que des lectures
export ZB_DEVMEM=$D/garde/devmem ZB_MODPROBE=$D/garde/modprobe ZB_BTMGMT=$D/garde/btmgmt
export ZB_LOSETUP=$D/garde/losetup ZB_MOUNT=$D/garde/mount ZB_UMOUNT=$D/garde/umount
export ZB_BLOCKDEV=$D/garde/blockdev ZB_KMSG=/dev/null ZB_EFS_PARTS=aucune-partition-lue
export ZB_ZTOS=$D/ztos-vide ZB_RUN=$D/run
mkdir -p "$ZB_ZTOS"
# zmesure-b1lte (celui du système installé) : journal et état dans la séance
export ZM_DEVMEM=$D/garde/devmem ZM_RUN=$D/run/zmesure

HOTE=$(cat /proc/sys/kernel/hostname 2>/dev/null)
UTIL=${SUDO_USER:-metro}
MAISON=${SEANCE_MAISON:-$(getent passwd "$UTIL" | cut -d: -f6)}
# masque : adresses MAC et nom de la machine hors des relevés (règle 3)
masque() {
	if [ -n "$HOTE" ] && [ "$HOTE" != localhost ]; then
		sed -E -e 's/([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}/xx:xx:xx:xx:xx:xx/g' -e "s/(^|[^A-Za-z0-9_-])$HOTE([^A-Za-z0-9_-]|\$)/\\1HOTE\\2/g"
	else
		sed -E -e 's/([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}/xx:xx:xx:xx:xx:xx/g'
	fi
}
section() { echo; echo "######## $*"; }
# journal : jamais de nom de machine (sortie masquée par l'appelant)
jnl() { journalctl --no-pager "$@" 2>&1; }
# cable : 1 si l'entrée du chargeur est valide (zbatt-pub, CHGIN_DTLS), 0 sinon, ? inconnu
cable() { local o; o=$(cat "${SEANCE_ZBATT:-/run/zbatt}/online" 2>/dev/null); case $o in 0|1) echo "$o" ;; *) echo '?' ;; esac; }
# rend la séance à l'utilisateur (fichiers écrits par root dans son dossier)
rends() { [ -n "${SUDO_UID:-}" ] && chown -R "$SUDO_UID:${SUDO_GID:-$SUDO_UID}" "$D/sortie" "$D/run" 2>/dev/null; return 0; }

# relevés communs aux étapes
releve_max() {	# releve_max ETIQUETTE FICHIER
	( cd "$S/max" && bash "$D/tiers/releve-max77705.sh" "$1" ) 2>&1 | masque > "$2"
}
releve_bt() {	# releve_bt FICHIER
	{
		echo "zbt-b1lte de la branche 052-bluetooth (c557d63), mode lire ; EFS non lue (choix de la séance) ;"
		echo "/etc/ztos remplacé par un dossier vide (mode « dry », .hcd par défaut)"
		bash "$D/tiers/zbt-b1lte" lire
		echo "code de sortie : $?"
		section "/etc/ztos (noms seulement)"
		ls -la /etc/ztos 2>&1
		section "/proc/interrupts : lignes du CMGP, des broches et du chargeur"
		grep -iE 'gpm|15c3|pinctrl|wakeup|gpa1|gpa2|max77705|i2c' /proc/interrupts
	} 2>&1 | masque > "$1"
}
releve_demarrage() {	# releve_demarrage FICHIER
	{
		section "démarrages connus du journal"
		jnl --list-boots
		section "« Startup finished » de chaque démarrage"
		for b in $(journalctl --list-boots -q --no-pager 2>/dev/null | awk '{print $1}'); do
			echo "-- démarrage $b"
			jnl -b "$b" -o cat _PID=1 | grep -E 'Startup finished|Reached target graphical'
		done
		section "systemd-analyze (ce démarrage)"
		systemd-analyze 2>&1
		section "blame, 30 premiers"
		systemd-analyze blame --no-pager 2>&1 | head -30
		section "critical-chain"
		systemd-analyze critical-chain --no-pager 2>&1 | head -40
		section "repos C2 (zrepos-b1lte)"
		ls -la --time-style=full-iso /var/lib/zrepos-b1lte 2>&1
		systemctl show -p ActiveEnterTimestampMonotonic,InactiveExitTimestampMonotonic,ExecMainStatus zrepos-b1lte-ok.service 2>&1
		jnl -b -u zrepos-b1lte-ok.service -u zrepos-b1lte.service -o short-monotonic | tail -20
		section "unités en échec"
		systemctl --failed --no-legend --no-pager 2>&1
		echo "nombre : $(systemctl --failed --no-legend --no-pager 2>/dev/null | wc -l)"
	} 2>&1 | masque > "$1"
}
mesures_systeme() {	# mesures_systeme FICHIER : mémoire, processus, réveils (instantané)
	{
		section "uptime, charge"
		cat /proc/uptime /proc/loadavg
		section "free -m"
		free -m
		section "/proc/meminfo"
		cat /proc/meminfo
		section "15 processus les plus gros (RSS, Kio)"
		ps -eo rss,pid,comm --sort=-rss | head -16
		section "/proc/stat (ctxt, intr, processes)"
		grep -E '^(ctxt|processes|procs_running|btime)' /proc/stat
		awk '/^intr/ { print "intr total", $2 }' /proc/stat
		section "/proc/interrupts"
		cat /proc/interrupts
	} 2>&1 | masque > "$1"
}

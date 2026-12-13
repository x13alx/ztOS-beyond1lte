# commun.sh : partie commune des trois étapes de la séance de relevés 052-2
# (docs/materiel/releves-052-seance-2.md). Écrit pour ztOS beyond1lte par
# x13alx, avec Claude (Anthropic), 2026-12-12. Lu par « . », jamais lancé seul.
#
# LECTURE SEULE (règle 1), sous le BOOT #97. Ce fichier met en place les gardes :
#   - PATH commence par garde/ : devmem (lecture 32 bits, adresses connues
#     seulement), et un refus pour i2ctransfer, i2cset, i2cget, modprobe,
#     insmod, rmmod, mount, umount, losetup, blockdev, dd, btattach, btmgmt ;
#   - releve-bt-complement-b1lte et zmesure-b1lte passent par cette garde
#     (ZB_DEVMEM, ZM_DEVMEM).
# Tout ce qui est écrit va dans le dossier de la séance (/home/metro/releve-052-2), sur
# les données ; rien dans /usr, /etc, /sys, /proc ni le matériel.
set -u
D=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
S=$D/sortie
[ "$(id -u)" = 0 ] || { echo "REFUS : à lancer avec sudo" >&2; exit 1; }
mkdir -p "$S" "$D/run/zmesure" || { echo "REFUS : $S impossible à créer" >&2; exit 1; }

CHEMIN_SYS=${SEANCE_CHEMIN:-/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin}
trouve() {	# trouve NOM : le vrai programme, jamais celui de garde/
	local p
	p=$(PATH=$CHEMIN_SYS command -v "$1" 2>/dev/null) || return 1
	case $p in "$D"/garde/*) return 1 ;; esac
	echo "$p"
}
VRAI_DEVMEM=$(trouve devmem) || VRAI_DEVMEM=
export VRAI_DEVMEM
export PATH=$D/garde:$CHEMIN_SYS
export LC_ALL=C.UTF-8
# releve-bt-complement-b1lte (branche 052-bluetooth) et zmesure-b1lte (système)
export ZB_DEVMEM=$D/garde/devmem ZM_DEVMEM=$D/garde/devmem ZM_RUN=$D/run/zmesure
SYSF=${SEANCE_SYS:-/sys}
INTERRUPTS=${SEANCE_INTERRUPTS:-/proc/interrupts}

HOTE=$(cat /proc/sys/kernel/hostname 2>/dev/null)
# masque : adresses MAC et nom de la machine hors des relevés (règle 3)
masque() {
	if [ -n "$HOTE" ] && [ "$HOTE" != localhost ]; then
		sed -E -e 's/([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}/xx:xx:xx:xx:xx:xx/g' -e "s/(^|[^A-Za-z0-9_-])$HOTE([^A-Za-z0-9_-]|\$)/\\1HOTE\\2/g"
	else
		sed -E -e 's/([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}/xx:xx:xx:xx:xx:xx/g'
	fi
}
section() { echo; echo "######## $*"; }
# cable : 1 si l'entrée du chargeur est valide (zbatt-pub, CHGIN_DTLS), 0 sinon, ? inconnu
cable() { local o; o=$(cat "${SEANCE_ZBATT:-/run/zbatt}/online" 2>/dev/null); case $o in 0|1) echo "$o" ;; *) echo '?' ;; esac; }
RUNF=${SEANCE_RUN:-/run}
# L'état de l'écran (correction du 2026-12-12, étape 2 de 052-2 arrêtée à
# tort). L'appui court sur le bouton marche passe par ztMETRO (screen_set_how) :
# sortie Wayland coupée par un commit DRM (CRTC inactif), puis « screen off »
# vers zenergie-b1lte, qui publie screen=off dans /run/zenergie-b1lte.
# ztMETRO n'écrit JAMAIS bl_power : il reste à 0 écran éteint
# (docs/etudes/etude-ecran-eteint.md 1.1 et 1.3). Relevé sur le téléphone le
# 2026-12-07 (ecran.sh, releves/seance-recue/compte-rendu-seance1.txt), écran
# éteint : card1-DSI-1/enabled = disabled, dpms = Off, screen=off,
# bl_power = 0. L'ancienne règle (bl_power d'abord) donnait donc toujours 1.
# sources_ecran : les quatre sources, sur une ligne
sources_ecran() {
	local f en= dp= bl= sc
	for f in "$SYSF"/class/drm/card*-DSI-*/enabled; do
		[ -r "$f" ] || continue
		en=$(cat "$f" 2>/dev/null); dp=$(cat "${f%/enabled}/dpms" 2>/dev/null); break
	done
	for f in "$SYSF"/class/backlight/*/bl_power; do
		[ -r "$f" ] || continue
		bl=$(cat "$f" 2>/dev/null); break
	done
	sc=$(sed -n 's/^screen=//p' "$RUNF/zenergie-b1lte" 2>/dev/null | head -n 1)
	echo "enabled=${en:-?} dpms=${dp:-?} screen=${sc:-?} bl_power=${bl:-?}"
}
# ecran : 1 allumé, 0 éteint, ? inconnu. « enabled » du connecteur DSI, sinon
# son « dpms », sinon screen= de zenergie-b1lte ; bl_power n'est pas lu.
ecran() {
	local f v
	for f in "$SYSF"/class/drm/card*-DSI-*/enabled; do
		v=$(cat "$f" 2>/dev/null) || continue
		case $v in enabled) echo 1; return ;; disabled) echo 0; return ;; esac
	done
	for f in "$SYSF"/class/drm/card*-DSI-*/dpms; do
		v=$(cat "$f" 2>/dev/null) || continue
		case $v in On) echo 1; return ;; Off|Standby|Suspend) echo 0; return ;; esac
	done
	case $(sed -n 's/^screen=//p' "$RUNF/zenergie-b1lte" 2>/dev/null | head -n 1) in
	on) echo 1 ;; off) echo 0 ;; *) echo '?' ;;
	esac
}
# accord_ecran : vide si enabled, dpms et screen= disent la même chose (ou sont
# absents) ; sinon « <<< SOURCES EN DÉSACCORD »
accord_ecran() {
	local s x on=0 off=0
	s=$(sources_ecran)
	for x in $s; do
		case $x in enabled=enabled|dpms=On|screen=on) on=1 ;; enabled=disabled|dpms=Off|dpms=Standby|dpms=Suspend|screen=off) off=1 ;; esac
	done
	[ "$on$off" = 11 ] && echo "  <<< SOURCES EN DÉSACCORD"
	return 0
}
# rend la séance à l'utilisateur (fichiers écrits par root dans son dossier)
rends() { [ -n "${SUDO_UID:-}" ] && chown -R "$SUDO_UID:${SUDO_GID:-$SUDO_UID}" "$D/sortie" "$D/run" 2>/dev/null; return 0; }

# --- relevés communs ---

# Bluetooth (point 1) : releve-bt-complement-b1lte.sh de 052-bluetooth, tel quel
releve_bt() {	# releve_bt FICHIER
	{
		echo "releve-bt-complement-b1lte.sh de la branche 052-bluetooth (26f248c), tel quel"
		bash "$D/tiers/releve-bt-complement-b1lte.sh"
		echo "code de sortie : $?"
	} 2>&1 | masque > "$1"
}

# gpa1-6, ligne d'interruption du MAX77705 (point 2 ; 052-max77705.md, 9.12).
# Banc GPA1 du pinctrl ALIVE : 0x15850000 (06-live.dts l.12-14) + 0x20
# (scripts/patch-pinctrl-exynos9820.py l.24, de OM 20f4947 :
# GS101_PIN_BANK_EINTW(8, 0x020, "gpa1", 0x04, 0x08)) ; dans le banc, CON à
# +0x00 et DAT à +0x04 (linux-7.3.7 pinctrl-exynos-arm64.c l.65-68,
# exynos850_bank_type_alive, pris par GS101_PIN_BANK_EINTW, pinctrl-exynos.h
# l.228-237). Broche 6 : CON bits 27:24 (fonction, 0xf = EINT, 06-live.dts
# l.216-222), DAT bit 6 (niveau ; la ligne est active basse,
# max77705,irq-gpio = <0x135 0x06 0x01>). Lire CON et DAT ne change rien.
GPA1_CON=0x15850020 GPA1_DAT=0x15850024
releve_gpa1() {	# releve_gpa1 FICHIER : 5 lectures à 1 s
	{
		echo "gpa1 : CON $GPA1_CON, DAT $GPA1_DAT (lecture 32 bits seulement)"
		echo "online=$(cable) ecran=$(ecran) ($(sources_ecran))"
		local i c d
		for i in 1 2 3 4 5; do
			c=$(devmem $GPA1_CON 32 2>&1) d=$(devmem $GPA1_DAT 32 2>&1)
			case $c$d in 0x*0x*)
				echo "lecture $i ($(date '+%T')) : CON = $c ; DAT = $d ; gpa1-6 : fonction 0x$(printf %x $(((c >> 24) & 0xf))), niveau $(((d >> 6) & 1))" ;;
			*)	echo "lecture $i : illisible (CON : $c ; DAT : $d)" ;;
			esac
			[ $i = 5 ] || sleep "${SEANCE_PAS_GPA1:-1}"
		done
		echo "lecture : niveau 1 = ligne haute (aucune interruption en attente) ;"
		echo "          niveau 0 = ligne basse (le MAX77705 signale une interruption)"
		section "/proc/interrupts : gpa1"
		grep -E 'gpa1' "$INTERRUPTS" || echo "(aucune ligne)"
	} 2>&1 | masque > "$1"
}

# S3 : qui crée les processus (point 4), lecture seule de /proc
releve_s3() {	# releve_s3 FICHIER DUREE
	{
		echo "online=$(cable) ecran=$(ecran) au début ($(sources_ecran))"
		python3 -I -B "$D/s3-processus.py" "$2"
		echo "code de sortie : $?"
		echo "online=$(cable) ecran=$(ecran) à la fin ($(sources_ecran))"
	} 2>&1 | masque > "$1"
}

mesures_systeme() {	# mesures_systeme FICHIER : mémoire, processus, réveils (instantané)
	{
		section "uptime, charge"
		cat /proc/uptime /proc/loadavg
		section "free -m"
		free -m
		section "15 processus les plus gros (RSS, Kio)"
		ps -eo rss,pid,comm --sort=-rss | head -16
		section "/proc/stat (ctxt, intr, processes)"
		grep -E '^(ctxt|processes|procs_running|btime)' /proc/stat
		awk '/^intr/ { print "intr total", $2 }' /proc/stat
		section "veilles réussies (/sys/power/suspend_stats/success)"
		cat "$SYSF/power/suspend_stats/success" 2>&1
		section "/proc/interrupts"
		cat /proc/interrupts
	} 2>&1 | masque > "$1"
}

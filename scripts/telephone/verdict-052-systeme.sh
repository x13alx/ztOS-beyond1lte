#!/bin/bash
# Contrôle de ztOS 0.5.2 installé en GARDANT les données (forme B), depuis le
# système démarré. Écrit pour ztOS beyond1lte, 2026-12-12
# (docs/procedures/installation-052.md, contrôle S).
#
#   bash verdict-052-systeme.sh VERSION_ID NUMERO_BOOT [NUMERO_DANS_L_IMAGE]
#   VERSION_ID est celui d'os-release, AVEC l'étape : « 0.5.3.3-alpha », pas
#   « 0.5.3.3 » (scripts/verdict-052-systeme.ps1 le compose depuis VERSION).
#   ex. : bash verdict-052-systeme.sh 0.5.3.3-alpha 114
#         bash verdict-052-systeme.sh 0.5.1-alpha 97 94   (retour à la 0.5.1 forme B :
#         son image dit « #94 », écart E1 connu, corrigé seulement en 0.5.2)
#
# Tourne en metro, SANS sudo : lectures seulement (os-release, uname, /sys,
# findmnt, systemctl). Rien n'est écrit, rien n'est monté. Envoyé par
# scripts/verdict-052-systeme.ps1 sur la console série (ou collé à la main).
# Une seule ligne utile : « VERDICT systeme OK : … » ou « VERDICT systeme
# ARRET : … », code 0 ou 1. Le mot VERDICT est assemblé à l'exécution : l'écho
# du script par le terminal ne peut pas passer pour un verdict.
#
# Variables de TEST seulement (scripts/test-verdict-052.sh) : ZV_R (racine),
# ZV_FINDMNT, ZV_SYSTEMCTL, ZV_UNAME_R, ZV_UNAME_V, ZV_UPTIME, ZV_ATTENTE.
set -u
R=${ZV_R:-}
FINDMNT=${ZV_FINDMNT:-findmnt}
SYSTEMCTL=${ZV_SYSTEMCTL:-systemctl}
ATTENTE=${ZV_ATTENTE:-300}
V=VERD; V=${V}ICT
# une ligne vide d'abord : sur la console série, le verdict arrivait collé
# derrière l'invite, ses « > » et une séquence d'échappement (0.6, 2026-12-14)
ok() { echo; echo "$V systeme OK : $*"; exit 0; }
arret() { echo; echo "$V systeme ARRET : $*"; exit 1; }
[ $# = 2 ] || [ $# = 3 ] || arret "usage : verdict-052-systeme.sh VERSION_ID NUMERO_BOOT [NUMERO_DANS_L_IMAGE]"
VID=$1 NB=$2 NI=${3:-$2}
UR=${ZV_UNAME_R:-$(uname -r)}
UV=${ZV_UNAME_V:-$(uname -v)}

# partname DEV : PARTNAME de /dev/DEV (sdaNN), lu dans /sys
partname() { sed -n 's/^PARTNAME=//p' "$R/sys/class/block/$1/uevent" 2>/dev/null; }
# source SOURCE_FINDMNT -> nom du périphérique sans /dev ni [chemin]
dev_de() { local s=${1%%\[*}; echo "${s##*/}"; }

# 1. version et noyau : une seule source, os-release, comparée au noyau en marche
o=$R/etc/os-release
[ -r "$o" ] || arret "pas de /etc/os-release"
vid=$(sed -n 's/^VERSION_ID="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' "$o")
zk=$(sed -n 's/^ZTOS_KERNEL="\(.*\)"$/\1/p' "$o")
case "$vid" in
	"$VID") ;;
	"$VID"-*) arret "os-release dit VERSION_ID « $vid », attendu $VID : l'étape manque dans la valeur attendue (donner « $vid »)" ;;
	*) arret "os-release dit VERSION_ID « $vid », attendu $VID" ;;
esac
case "$UV" in "#$NB "*) ;; *) arret "noyau en marche « ${UV%% SMP*} », attendu #$NB (BOOT pas flashé ?)" ;; esac
[ "$zk" = "$UR #$NI" ] || arret "ZTOS_KERNEL « $zk », attendu « $UR #$NI » (noyau en marche #$NB ; paire BOOT/système désaccordée, écart E1)"
[ -d "$R/usr/lib/modules/$UR" ] || arret "pas de modules pour $UR dans le système"

# 2. la racine : EROFS en lecture seule, dans la partition system
set -- $($FINDMNT -n -o FSTYPE,OPTIONS,SOURCE / 2>/dev/null)
[ "${1:-}" = erofs ] || arret "/ est en « ${1:-?} », attendu erofs"
case ",${2:-}," in *,ro,*) ;; *) arret "/ n'est pas en lecture seule (${2:-?})" ;; esac
dr=$(dev_de "${3:-}")
[ "$(partname "$dr")" = system ] || arret "/ vient de $dr (PARTNAME « $(partname "$dr") »), attendu system"

# 3. les données : /var sur userdata, et GARDÉES (initialisées avant ce démarrage)
set -- $($FINDMNT -n -o SOURCE /var 2>/dev/null)
dv=$(dev_de "${1:-}")
[ "$(partname "$dv")" = userdata ] || arret "/var vient de « $dv », attendu la partition userdata"
t=$R/run/ztos/donnees/.ztos-initialise
[ -e "$t" ] || arret "pas de témoin .ztos-initialise dans les données"
up=${ZV_UPTIME:-$(cut -d' ' -f1 /proc/uptime)}; up=${up%.*}
now=$(date +%s); debut=$((now - up))
ti=$(stat -c %Y "$t")
[ "$ti" -lt "$debut" ] || arret "données initialisées PENDANT ce démarrage ($(date -d @"$ti" '+%F %T')) : elles n'ont pas été gardées"
quand=$(date -d @"$ti" '+%F %H:%M')

# 4. le verrou : tous les disques et partitions de l'UFS en lecture seule
n=0 rw=
for f in "$R"/sys/class/block/sd*/ro; do
	[ -r "$f" ] || continue
	n=$((n + 1))
	[ "$(cat "$f")" = 1 ] || { d=${f%/ro}; rw="$rw ${d##*/}"; }
done
[ "$n" -gt 0 ] || arret "aucun disque sd* vu dans /sys"
[ -z "$rw" ] || arret "écrivables :$rw (verrou de zufs non posé)"

# 5. les services : démarrage fini, aucune unité en échec
i=0
while :; do
	e=$($SYSTEMCTL is-system-running 2>/dev/null)
	case "$e" in starting|initializing) ;; *) break ;; esac
	[ "$i" -lt "$ATTENTE" ] || arret "démarrage pas fini après $ATTENTE s (état « $e »)"
	sleep 5; i=$((i + 5))
done
f=$($SYSTEMCTL --failed --no-legend --plain 2>/dev/null | awk '{print $1}' | tr '\n' ' ')
[ -z "${f// /}" ] || arret "unités en échec : $f"
[ "$e" = running ] || arret "état du système « $e »"

ok "ztOS $vid, noyau #$NB ($UR), / erofs ro ($dr = system), données gardées ($dv, initialisées le $quand), $n disques et partitions en ro=1, 0 unité en échec"

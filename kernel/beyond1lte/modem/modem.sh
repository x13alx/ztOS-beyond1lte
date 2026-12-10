#!/bin/sh
# modem.sh : la partie modem de la séance matérielle de la 0.5, sur le
# téléphone (BOOT normal #73), au bloc 5 du plan docs/seances/seance-materiel-05.md
# (branche materiel-05). Écrit pour ztOS beyond1lte le 2026-12-06
# (docs/etudes/etude-modem.md 15.8 ; R3 guidée par B3, décision de x13alx).
#
#   cd ~/modem-essai && sudo sh modem.sh lire         M3              ~/modem-lire.txt
#   cd ~/modem-essai && sudo sh modem.sh sim          M4              ~/modem-sim.txt
#   (redémarrage : le module en simulation ne s'enlève pas, G4)
#   cd ~/modem-essai && sudo sh modem.sh reel 0xaa    M5 à M7, M9     ~/modem-reel.txt
#       si lire a donné 0xa ; puis, si l'inscription est refusée, un
#       redémarrage et « reel 0xae »
#
# Chaque fichier se termine par « == resultat : CONFORME » ou « ARRET », puis
# « FIN ». Au premier écart : ARRET, rien de plus (plan, section 2).
#
# lire (M3), LECTURE SEULE, rien d'écrit nulle part sauf le fichier de sortie :
#   B1 tailles par PARTNAME et lecture seule (zmodem-b1lte parts) ; B2
#   CP_STATUS et CP_IN (PMU, devmem à deux arguments) ; B3 broches de
#   révision gpg1 (PERIC0 : CON, DAT, PUD), demi-octet haut, et les valeurs
#   de R3 qui en découlent (0xa : 0xaa, puis 0xae) ; B4 (gpg3, PERIC1) NON lu.
# sim (M4), AUCUNE écriture matérielle : module en simulation (sim=1),
#   /dev/umts_*, écritures simulées comptées ; racine Android (copies d'EFS,
#   SEC_EFS, CPEFS faites UNE fois, sur le téléphone, des partitions en
#   lecture seule, dans /var/lib/zmodem) ; zprops ; le lieur d'Android sans
#   /linkerconfig (15.7, voie L1). Écrit dans USERDATA : /var/lib/zmodem.
# reel (M5 à M7, et la réception d'un SMS de M9), ÉCRITURES (règle 11,
#   tableau 15.2 lignes 1 à 7) : deux « oui » sur /dev/tty, un avant le module
#   (ligne 1), un avant cbd (lignes 2 à 7) ; toute autre réponse arrête là. sys_rev donné à la main.
#
# Garde-fous : EFS, SEC_EFS, CPEFS jamais écrits (copies seulement, G1) ;
# aucune partition de démarrage nommée (G3) ; jamais de rmmod (G4) ; chaque
# ligne de sortie passe par masque() (suites de 9 chiffres ou plus, adresses
# MAC, lignes nommant imei/imsi/iccid/msisdn/serial) ; les journaux bruts de
# zprops, cbd, rild-lite, zcell et zsms restent dans /run/modem-essai
# (tmpfs, 0700), effacés au redémarrage ; à un ARRET de « reel » après la
# première écriture, leur fin et les messages du pilote sont joints à la
# sortie, par masque() eux aussi (diag).
#
# Variables d'ESSAI (scripts/test-modem-seance-b1lte.sh, sur le PC) :
#   MODEM_ESSAI=1  rien n'est fait : insmod, zmodem-b1lte (en essai),
#                  chroot, démons sont écrits « essai: ... » ; lectures dans
#                  MODEM_SYS (de /sys) et MODEM_DEVMEM (un faux devmem)
#   MODEM_OUI      la réponse à la question de « reel » (au lieu de /dev/tty)
#   MODEM_HOME     dossier des fichiers de sortie (défaut : celui de SUDO_USER)
set -u
D=$(cd "$(dirname "$0")" && pwd)
ESSAI=${MODEM_ESSAI:-0}
SYS=${MODEM_SYS:-/sys}
DEVMEM=${MODEM_DEVMEM:-devmem}
V=${MODEM_VAR:-/var/lib/zmodem}
ETC=${MODEM_ETC:-/run/ztos-modem}
J=${MODEM_RUN:-/run/modem-essai}
if [ -n "${MODEM_HOME:-}" ]; then H=$MODEM_HOME
elif [ -n "${SUDO_USER:-}" ]; then H=$(getent passwd "$SUDO_USER" | cut -d: -f6)
else H=$HOME; fi
PHASE=${1:-}
REV=${2:-}
# reel 0xNN [BINAIRE [RELEVE]] : BINAIRE neuf (rild-lite, par défaut) ou ancien
# (rild-lite-0006) ; RELEVE seance (par défaut : la sélection du réseau) ou
# lecture (zreseau.py suivi : aucune demande qui change un réglage)
RILD=${3:-neuf}; RELEVE=${4:-seance}
case $RILD:$RELEVE in neuf:seance | neuf:lecture | ancien:lecture | ancien:force | neuf:force | ancien:service | neuf:service) ;; *) echo "usage : sudo sh modem.sh reel 0xNN [neuf|ancien [seance|lecture|force|service]]" >&2; exit 2 ;; esac
case "$PHASE" in
lire|sim|reel) ;;
*) echo "usage : sudo sh modem.sh lire | sim | reel 0xNN" >&2; exit 2 ;;
esac
OUT=$H/modem-$PHASE.txt
FICHIERS="zmodem-b1lte zrn-modem-b1lte.ko zrn_drb.ko rild-lite zprops zcell.py zsend.py zsms.py zreseau.py boot-b1lte.prop"

# --- sortie : tout passe par masque() ---
masque() {
	sed -E -e '/[Ii][Mm][Ee][Ii]|[Ii][Mm][Ss][Ii]|[Ii][Cc][Cc][Ii][Dd]|[Mm][Ss][Ii][Ss][Dd][Nn]|[Ss][Ee][Rr][Ii][Aa][Ll]/d' \
		-e 's/[0-9]{9,}/[masque]/g' -e 's/([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}/[masque]/g'
}
dit() { printf '%s\n' "$*" | masque >> "$OUT.tmp"; }
NOK=0
ok() { NOK=$((NOK + 1)); dit "ok  $*"; }
fin() {	# fin CONFORME|ARRET
	dit "== $NOK ok"
	echo "== resultat : $1" >> "$OUT.tmp"
	echo FIN >> "$OUT.tmp"
	mv -f "$OUT.tmp" "$OUT"; sync
	[ -n "${SUDO_USER:-}" ] && chown "$SUDO_USER" "$OUT" 2>/dev/null
	echo "modem.sh $PHASE : $OUT ($1)"
	[ "$1" = CONFORME ]; exit $?
}
# diag : ce qu'il faut pour comprendre un ARRET de « reel », lectures seulement
ECRIT=0
diag() {
	dit "-- diagnostic (lectures)"
	for n in cbd rild-lite zprops servicemanager vndservicemanager; do
		# servicemanager : le nom exact (pgrep -f trouvait aussi vndservicemanager)
		if [ "$ESSAI" = 1 ]; then p=essai
		elif [ "$n" = servicemanager ]; then p=$(pgrep -x servicemanager 2>/dev/null | head -n 3 | tr '\n' ' ')
		elif [ "$n" = vndservicemanager ]; then p=$(pgrep -a -f '[v]ndservicemanager /dev/' 2>/dev/null | awk '{ print $1 " (" $NF ")" }' | head -n 3 | tr '\n' ' ')
		else p=$(pgrep -f "$n" 2>/dev/null | grep -vx "$$" | head -n 3 | tr '\n' ' '); fi
		dit "processus $n : ${p:-AUCUN}"
	done
	# pourquoi rild-lite s'est arrêté : tout ce qu'il a dit hors demandes et
	# réponses, son code de retour, et ce que le journal d'Android dit de lui
	dit "- ril.log, hors demandes et reponses (60 premieres lignes) :"
	grep -a -v '^[<>!] ' "$J/ril.log" 2>/dev/null | head -n 60 | cut -c1-300 | masque >> "$OUT.tmp"
	p=$(cat "$J/ril.pid" 2>/dev/null)
	dit "- zprops.log, lignes du pid de rild-lite (${p:-inconnu}) et traces d'abandon (80 dernieres) :"
	[ -z "$p" ] || grep -a -E "\($p\)|pid: $p," "$J/zprops.log" 2>/dev/null | grep -v 'Waited for' | tail -n 30 | cut -c1-300 | masque >> "$OUT.tmp"
	grep -a 'F/DEBUG' "$J/zprops.log" 2>/dev/null | grep -a -E 'pid: |Cmdline|signal |Abort message|#[01][0-9] pc' | tail -n 80 | cut -c1-260 | masque >> "$OUT.tmp"
	dit "CP_STATUS (0x15863004) = $(lit 0x15863004) ; CP_IN (0x15863024) = $(lit 0x15863024)"
	for n in zmodem cbd ril zprops binder sm svc smv vsm zcell zsms; do
		dit "- $n.log : $(grep -c '' "$J/$n.log" 2>/dev/null || echo absent) ligne(s), les 25 dernieres"
		tail -n 25 "$J/$n.log" 2>/dev/null | cut -c1-300 | masque >> "$OUT.tmp"
	done
	dit "- noyau (mif:, zrn-modem, cbd) depuis le debut : $(noyau | grep -cE 'mif: |zrn-modem|cbd') ligne(s), les 60 dernieres"
	noyau | grep -E 'mif: |zrn-modem|cbd' | tail -n 60 | sed 's/^\[[ 0-9.]*\] //' | cut -c1-300 | masque >> "$OUT.tmp"
}
arret() { dit "ARRET $*"; [ "$ECRIT" = 0 ] || diag; fin ARRET; }
run() {
	if [ "$ESSAI" = 1 ]; then echo "essai: $*" >> "$J/essai.log"; return 0; fi
	"$@"
}
# un démon en arrière-plan, journal brut dans $J seulement
fond() {	# fond NOM COMMANDE...
	n=$1; shift
	if [ "$ESSAI" = 1 ]; then echo "essai: (fond $n) $*" >> "$J/essai.log"; return 0; fi
	# setsid ne lance que des programmes : zm, une fonction, est remplacee
	# par sa commande (zprops jamais parti le 2026-12-07 : « setsid: failed to execute zm »)
	if [ "$1" = zm ]; then
		shift
		set -- env ZMODEM_ETC="$ETC" ZMODEM_MODDIR="$D" ZMODEM_ZPROPS="$D/zprops" ZMODEM_ESSAI="$ESSAI" ZMODEM_SYS="$SYS" ZMODEM_VAR="$V" sh "$D/zmodem-b1lte" "$@"
	fi
	setsid "$@" > "$J/$n.log" 2>&1 < /dev/null &
}
lit() {	# lit ADRESSE : registre 32 bits, en lecture seulement (deux arguments)
	"$DEVMEM" "$1" 32 2>/dev/null | tr 'A-F' 'a-f'
}
zm() {	# zmodem-b1lte avec nos dossiers ; son journal dans $J
	ZMODEM_ETC=$ETC ZMODEM_MODDIR=$D ZMODEM_ZPROPS=$D/zprops ZMODEM_ESSAI=$ESSAI \
		ZMODEM_SYS=$SYS ZMODEM_VAR=$V sh "$D/zmodem-b1lte" "$@"
}
attend() {	# attend SECONDES COMMANDE... : vrai dès que la commande l'est
	if [ "$ESSAI" = 1 ]; then echo "essai: attend $*" >> "$J/essai.log"; return 0; fi
	t=0
	while [ $t -lt "$1" ]; do
		( shift; "$@" ) && return 0
		sleep 2; t=$((t + 2))
	done
	return 1
}
# messages du noyau depuis le début de ce passage (marque posée dans kmsg)
noyau() { dmesg 2>/dev/null | sed -n "/modem.sh: debut $DEBUT/,\$p"; }

[ "$(id -u)" = 0 ] || { echo "modem.sh : a lancer avec sudo" >&2; exit 1; }
mkdir -p "$J" && chmod 0700 "$J"
: > "$OUT.tmp"
DEBUT=$(date +%s)
[ "$ESSAI" = 1 ] || echo "modem.sh: debut $DEBUT" > /dev/kmsg
dit "modem.sh $PHASE ${REV:+($REV) }$(date '+%Y-%m-%d %H:%M:%S')"

# --- contrôles communs ---
dit "-- controles"
for f in $FICHIERS; do [ -s "$D/$f" ] || arret "fichier absent : $f"; done
[ -s "$D/SUMS" ] || arret "SUMS absent"
(cd "$D" && sha256sum -c --quiet SUMS) > /dev/null 2>&1 || arret "empreintes (SUMS) differentes"
ok "empreintes (SUMS) conformes"
k=$(uname -r)
dit "noyau : $k $(uname -v | cut -d' ' -f1)"
s=$(systemctl is-enabled suspend.target 2>/dev/null)
[ "$s" = masked ] || arret "suspend.target « $s » : la veille doit rester masquee"
ok "suspend.target masque"
b=$(cat "$SYS/class/power_supply/battery/capacity" 2>/dev/null)
dit "batterie : ${b:-?} %"

if [ "$PHASE" = lire ]; then
	# --- M3 : lecture seule ---
	dit "-- M3 (lecture seule)"
	zm parts > "$J/parts.txt" 2>> "$J/zmodem.log" ||
		arret "B1 : $(grep -v lecture_seule=oui "$J/parts.txt" | cut -d' ' -f1,4 | tr '\n' ' ')"
	ok "B1 radio, efs, sec_efs, cpefs, system : taille et lecture seule conformes"
	st=$(lit 0x15863004); in=$(lit 0x15863024)
	dit "B2 CP_STATUS (0x15863004) = $st ; CP_IN (0x15863024) = $in"
	case "$st$in" in 0x*0x*) ;; *) arret "B2 : devmem illisible" ;; esac
	[ $(( st & 1 )) = 0 ] || arret "B2 CP_STATUS bit 0 a 1 : CP deja allume au demarrage de ztOS"
	ok "B2 CP eteint au demarrage de ztOS"
	con=$(lit 0x104300a0); dat=$(lit 0x104300a4); pud=$(lit 0x104300a8)
	dit "B3 gpg1 : CON = $con ; DAT = $dat ; PUD = $pud"
	case "$con$dat$pud" in 0x*0x*0x*) ;; *) arret "B3 : devmem illisible" ;; esac
	# bit 7 = gpg1-2, 6 = gpg1-3, 5 = gpg1-4, 4 = gpg1-5 (8.2 ; 1.5 (b))
	h=$(( ((dat >> 2) & 1) << 3 | ((dat >> 3) & 1) << 2 | ((dat >> 4) & 1) << 1 | ((dat >> 5) & 1) ))
	dit "B3 demi-octet haut de la revision (gpg1-2..5) : 0x$(printf '%x' $h)"
	# R3 guidée par B3 (décision de x13alx) : 0xa donne 0xaa puis 0xae ; une
	# entrée ou un tirage inattendus se notent, sans rien écrire (1.5 (b))
	[ $(( (con >> 8) & 0xffff )) = 0 ] && dit "B3 gpg1-2..5 en entree (CON)" ||
		dit "B3 remarque : gpg1-2..5 pas toutes en entree (CON) : valeur a prendre avec reserve"
	[ $(( (pud >> 8) & 0xffff )) = 0 ] && dit "B3 gpg1-2..5 sans tirage (PUD)" ||
		dit "B3 remarque : tirage actif sur gpg1-2..5 (PUD) : valeur a prendre avec reserve"
	if [ $h = 10 ]; then
		dit "B3 0xa : comme la regle supposee (revision 26 de S-Boot, 15.8)"
		dit "R3 : apres sim et un redemarrage, reel 0xaa ; puis reel 0xae si l'inscription est refusee"
	else
		dit "B3 remarque : 0x$(printf '%x' $h) et non 0xa : la regle supposee (15.8) ne tient pas"
		dit "R3 non propose : x13alx decide (repli : R1b)"
	fi
	ok "B3 lu"
	fin CONFORME
fi

[ -e "$SYS/module/zrn_modem_b1lte" ] && arret "module deja charge : redemarrer d'abord (G4)"

if [ "$PHASE" = sim ]; then
	# --- M4 : simulation ---
	dit "-- M4 (simulation : aucune ecriture materielle)"
	vm=$(modinfo -F vermagic "$D/zrn-modem-b1lte.ko" 2>/dev/null | cut -d' ' -f1); [ "$ESSAI" = 1 ] && vm=$k
	[ "$vm" = "$k" ] || arret "vermagic « $vm » different du noyau « $k »"
	ok "vermagic du module = noyau"
	run mkdir -p "$ETC"; run touch "$ETC/modem.on"; run rm -f "$ETC/modem.hw"
	zm load 2>> "$J/zmodem.log" || arret "chargement du module : $(tail -n 1 "$J/zmodem.log")"
	sim=$(cat "$SYS/module/zrn_modem_b1lte/parameters/sim" 2>/dev/null); [ "$ESSAI" = 1 ] && sim=Y
	[ "$sim" = Y ] || arret "sim = « $sim » (attendu Y)"
	ok "module charge en simulation (sim = Y)"
	n=0; for u in umts_boot0 umts_ipc0 umts_ipc1 umts_rfs0 umts_router umts_dm0 drb; do [ -c /dev/$u ] && n=$((n + 1)); done
	[ "$ESSAI" = 1 ] && n=7
	[ $n = 7 ] || arret "/dev : $n peripheriques sur 7 (umts_boot0, ipc0, ipc1, rfs0, router, dm0, drb)"
	ok "/dev : umts_boot0, ipc0, ipc1, rfs0, router, dm0, drb"
	dit "interfaces rmnet : $(ls "$SYS/class/net" 2>/dev/null | grep -c '^rmnet')"
	ns=$(noyau | grep -c 'zrn-modem: sim #'); nh=$(noyau | grep -c 'zrn-modem: hw:')
	dit "noyau : $ns ecritures simulees, $nh reelles"
	noyau | grep -E 'zrn-modem: (sim #|hw:)' | head -n 12 | sed 's/^\[[ 0-9.]*\] //' | masque >> "$OUT.tmp"
	[ "$nh" = 0 ] || arret "$nh ecritures reelles journalisees en simulation"
	ok "aucune ecriture reelle"
	zm root 2>> "$J/zmodem.log" || arret "racine : $(tail -n 1 "$J/zmodem.log")"
	ok "racine Android montee"
	for e in efs.img:20971520 sec_efs.img:20971520 cpefs.img:6291456; do
		f=${e%%:*}; w=${e##*:}; g=$(stat -c %s "$V/$f" 2>/dev/null); [ "$ESSAI" = 1 ] && g=$w
		[ "$g" = "$w" ] || arret "copie $f : taille ${g:-absente}, attendu $w"
	done
	ok "copies efs, sec_efs, cpefs : tailles conformes (contenu jamais lu)"
	run install -D -m 0755 "$D/rild-lite" "$V/data/zril/rild-lite"
	run install -m 0644 "$D/boot-b1lte.prop" "$V/boot.prop"
	fond zprops zm props
	attend 20 test -e /dev/__properties__ || arret "zprops : pas de /dev/__properties__ en 20 s ; $(tail -n 1 "$J/zprops.log")"
	ok "zprops : /dev/__properties__"
	# 15.7, voie L1 : le lieur sans /linkerconfig, avec LD_LIBRARY_PATH
	for x in /vendor/bin/cbd /vendor/bin/secril_config_svc /data/zril/rild-lite /vendor/lib64/libsec-ril.so; do
		if [ "$ESSAI" = 1 ]; then echo "essai: linker64 --list $x" >> "$J/essai.log"; ok "L1 $x (essai)"; continue; fi
		LD_LIBRARY_PATH=/apex/com.android.i18n/lib64:/apex/com.android.runtime/lib64 \
			chroot /run/android /system/bin/linker64 --list "$x" > "$J/ldd.txt" 2>&1
		m=$(grep -c 'not found\|cannot\|CANNOT' "$J/ldd.txt"); a=$(grep -c 'linker configuration\|config file' "$J/ldd.txt")
		[ "$m" = 0 ] || arret "L1 $x : $m bibliotheque(s) manquante(s) : $(grep 'not found' "$J/ldd.txt" | sed 's/.*"\(.*\)".*/\1/' | head -n 3 | tr '\n' ' ')"
		ok "L1 $x : bibliotheques trouvees ($a avertissement(s) du lieur)"
	done
	run pkill -f "$D/zprops"
	dit "module laisse charge (simulation) : redemarrer pour l'enlever (G4)"
	fin CONFORME
fi

# --- reel : M5 à M7, réception de M9 ---
dit "-- M5 a M7 (ECRITURES)"
case "$REV" in 0x[0-9a-f][0-9a-f]) ;; *) arret "revision « $REV » : il faut 0xNN (deux chiffres hexadecimaux, minuscules)" ;; esac
vm=$(modinfo -F vermagic "$D/zrn-modem-b1lte.ko" 2>/dev/null | cut -d' ' -f1); [ "$ESSAI" = 1 ] && vm=$k
[ "$vm" = "$k" ] || arret "vermagic « $vm » different du noyau « $k »"
cat <<EOF
ECRITURE 1 sur 2 (regle 11, docs/etudes/etude-modem.md 15.2, ligne 1) :
  module reel, sys_rev=$REV ; mailbox 0x15920000, INTCR1 <- 0xffff.
Taper oui pour ecrire, autre chose pour arreter :
EOF
# lit_oui : la réponse sur /dev/tty ; ni oui, ni non, ni vide (une faute de
# frappe) : la question une seconde fois
lit_oui() {
	read -r rep < /dev/tty
	case $rep in oui | non | '') ;; *) dit "reponse « $rep »"; printf 'Ni oui ni non. Taper oui ou non : '; read -r rep < /dev/tty ;; esac
}
if [ -n "${MODEM_OUI+x}" ]; then rep=$MODEM_OUI; else lit_oui; fi
[ "$rep" = oui ] || arret "pas d'accord (« $rep ») : rien n'est ecrit"
ok "accord de x13alx tape (1 sur 2)"
ECRIT=1
run mkdir -p "$ETC"; run touch "$ETC/modem.on"; run sh -c "echo sys_rev=$REV > '$ETC/modem.hw'"
zm load 2>> "$J/zmodem.log" || arret "chargement du module : $(tail -n 1 "$J/zmodem.log")"
ok "module charge (sim=0, sys_rev=$REV)"
zm root 2>> "$J/zmodem.log" || arret "racine : $(tail -n 1 "$J/zmodem.log")"
ok "racine Android montee"
# rild-lite et boot.prop de CE dossier, à chaque passage réel. Avant le
# 2026-12-07 ils n'étaient posés que par « sim » : le passage réel du matin a
# donc lancé l'ancien rild-lite, sans le correctif 0005 (aucune ligne « # V1 »
# au journal), alors que le dossier servi avait le nouveau.
case $RILD in ancien) BIN=rild-lite-0006 ;; *) BIN=rild-lite ;; esac
run install -D -m 0755 "$D/$BIN" "$V/data/zril/rild-lite"
run install -m 0644 "$D/boot-b1lte.prop" "$V/boot.prop"
if [ "$ESSAI" != 1 ]; then
	cmp -s "$D/$BIN" "$V/data/zril/rild-lite" || arret "rild-lite pose different de celui du dossier"
fi
ok "rild-lite du dossier pose ($BIN, $(sha256sum < "$D/$BIN" | cut -c1-12))"
fond zprops zm props
attend 20 test -e /dev/__properties__ || arret "zprops : pas de /dev/__properties__"
# Voie V2 (docs/etudes/etude-modem.md 17) : si le noyau a binder (BOOT construit avec
# BINDER=1), binderfs, puis servicemanager et vndservicemanager d'Evolution X
# AVANT la RIL, qui enregistre alors vraiment ses services (lignes « # V2 »).
# Sans binder : voie V1, le faux enregistrement de rild-lite (« # V1 »).
# Un servicemanager qui ne démarre pas arrête tout ici, avant l'écriture 2.
if grep -qw binder /proc/filesystems 2>/dev/null || [ "${MODEM_BINDER-}" = 1 ]; then
	run install -m 0644 "$D/libzselinux.so" "$V/data/zril/libzselinux.so"
	zm binder >> "$J/binder.log" 2>&1 || arret "binderfs : $(tail -n 1 "$J/binder.log")"
	# Sonde (2026-12-07, #83 : le servicemanager d'Android a abandonné, sans
	# raison au compte rendu, pendant que la RIL enregistrait son service ;
	# vndservicemanager, même faux, a tenu). Le servicemanager d'Android est
	# lancé, une transaction d'essai lui est envoyée (la liste des services) ;
	# s'il tient, il reste. Sinon ses lignes sont gardées ici, et le binaire du
	# vendor prend /dev/binder (repli).
	fond sm zm sm
	sm_pret() { grep -q 'setprop servicemanager.ready=true' "$J/zprops.log"; }
	if attend 20 sm_pret; then dit "sonde : servicemanager d'Android : pret"; else dit "sonde : servicemanager d'Android : pas pret en 20 s"; fi
	zm svc > "$J/svc.log" 2>&1; dit "sonde : liste des services : code $?, $(grep -c '' "$J/svc.log" 2>/dev/null) ligne(s)"
	[ "$ESSAI" = 1 ] || sleep 2
	if [ "$ESSAI" != 1 ] && pgrep -x servicemanager > /dev/null; then
		ok "binder : le servicemanager d'Android tient apres une transaction : il reste (voie V2)"
		SM=android
	else
		dit "sonde : le servicemanager d'Android ne tient pas ; ses lignes (sm.log, puis zprops.log) :"
		{ tail -n 8 "$J/sm.log" 2>/dev/null
		  grep -a -iE 'servicemanager|abort|Check failed|FATAL|F/|DEBUG|vintf|perfetto' "$J/zprops.log" 2>/dev/null | grep -v 'Waited for' | tail -n 40; } | cut -c1-300 | masque >> "$OUT.tmp"
		run pkill -x servicemanager
		fond smv zm smv
		smv_vivant() { pgrep -f 'vndservicemanager /dev/binder' > /dev/null; }
		attend 10 smv_vivant || arret "vndservicemanager sur /dev/binder ne tient pas : $(tail -n 3 "$J/smv.log" 2>/dev/null | tr '\n' ' ' | cut -c1-300)"
		zm prop servicemanager.ready true >> "$J/binder.log" 2>&1 || dit "sonde : servicemanager.ready pas pose"
		ok "binder : vndservicemanager du vendor sur /dev/binder (repli, voie V2)"
		SM=vendor
	fi
	fond vsm zm vsm
	BINDER=1
else
	dit "noyau sans binder : voie V1 (faux enregistrement du service dans rild-lite)"
	BINDER=0
fi
fond ril zm ril
attend 30 test -S /dev/socket/zril || arret "rild-lite ne repond pas"
ok "rild-lite : /dev/socket/zril"
# qui est vivant, à chaque moment (2026-12-07 : rild-lite arrêté entre ici et le relevé)
vivants() {
	[ "$ESSAI" != 1 ] || return 0
	dit "$1 : rild-lite $(pgrep -x rild-lite 2>/dev/null | head -n 1 | grep . || echo ARRETE) ; vndservicemanager sur /dev/binder $(pgrep -f '[v]ndservicemanager /dev/binder' 2>/dev/null | head -n 1 | grep . || echo ARRETE) ; lignes « # V2 » : $(grep -c '^# V2' "$J/ril.log" 2>/dev/null)"
}
[ "$ESSAI" = 1 ] || pgrep -x rild-lite 2>/dev/null | head -n 1 > "$J/ril.pid"
vivants "apres la socket de rild-lite"
cat <<EOF
ECRITURE 2 sur 2 (15.2, lignes 2 a 7, d'un bloc : cbd demarre le CP) :
  registres partages de la mailbox (sys_rev=$REV), AP2CP_CFG 0x15020000 <- 1,
  SMC 0x82001011 et 0x82000700, PMU CP_CTRL_S 0x15863014 bit 3 et
  CP_CONFIGURATION 0x15863000 bit 0 ; puis la RADIO PEUT EMETTRE.
Taper oui pour ecrire, autre chose pour arreter :
EOF
if [ -n "${MODEM_OUI2-${MODEM_OUI+x}}" ]; then rep=${MODEM_OUI2-$MODEM_OUI}; else lit_oui; fi
[ "$rep" = oui ] || arret "pas d'accord (« $rep ») : le CP n'est pas demarre ; redemarrer pour enlever le module"
ok "accord de x13alx tape (2 sur 2)"
fond cbd zm up
# le pilote dit « state changed (BOOTING -> ONLINE) » (modem_io_device.c) ;
# « new_state = » ne sert qu'a OFFLINE (modem_ctrl_s5000ap.c) : les deux sont lus
etats() { noyau | grep -oE 'state changed \([A-Z_]* -> [A-Z_]*\)|new_state ?[=:] ?[A-Z_]*' | sed -E 's/.*(-> |[=:] ?)//; s/\)//' | tr '\n' ' '; }
en_ligne() { noyau | grep -qE -- '-> ONLINE\)|new_state = ONLINE'; }
attend 120 en_ligne || arret "CP pas en ligne en 120 s ; etats : $(etats)"
ok "CP en ligne (ONLINE)"
dit "noyau : $(noyau | grep -c 'zrn-modem: hw:') ecritures reelles"
noyau | grep -iE 'zrn-modem: hw_rev|crash|CP_CRASH|silent' | head -n 8 | sed 's/^\[[ 0-9.]*\] //' | masque >> "$OUT.tmp"
fond zcell python3 "$D/zcell.py"
fond zsms python3 "$D/zsms.py"
ST=/run/ztoscorenetworking/status
champ() { sed -n "s/^$1=//p" "$ST" 2>/dev/null; }
# Jusqu'au 2026-12-07, « denied » arrêtait l'attente au premier relevé (68 s
# après le départ, un seul échantillon : « reg 13 rat 3 », juste après un
# premier « reg 0 ») : rien ne disait si le refus tenait. L'attente va
# maintenant à son terme (240 s) tant que l'état n'est pas home ou roaming, et
# chaque changement d'état est noté avec son heure. zcell ne relit l'état que
# toutes les 30 s : les messages spontanés de cette RIL portent un préfixe
# (« ! 2401002 »), que son motif « ! 1002 » ne reconnaît pas.
# Depuis le complément de x13alx (la carte est d'un autre opérateur que le
# premier réseau vu, 20810, qui la refuse : attendu, pas une panne) : le
# relevé est fait par zreseau.py, 240 s au plus : la carte (MCC et MNC
# seulement), le mode de sélection, le type préféré, l'état toutes les 10 s,
# et à 60 s la liste des réseaux visibles. Lectures seulement.
vivants "CP en ligne, avant le releve"
case $RELEVE in lecture) ZR=suivi ;; force) ZR=force ;; service) ZR=service ;; *) ZR=seance ;; esac
if [ "$ESSAI" = 1 ]; then echo "essai: python3 $D/zreseau.py $ZR" >> "$J/essai.log"; echo "VERDICT-RESEAU inscrit" > "$J/reseau.txt"
else echo "Releve du reseau : jusqu a 8 min (la recherche des reseaux peut durer 3 min sans rien afficher)"; python3 "$D/zreseau.py" $ZR > "$J/reseau.txt" 2>&1; fi
vivants "apres le releve"
masque < "$J/reseau.txt" | cut -c1-300 >> "$OUT.tmp"
RESEAU=$(sed -n 's/^VERDICT-RESEAU //p' "$J/reseau.txt" | tail -n 1)
for c in sim operator bars registered tech data; do dit "etat $c = $(champ $c)"; done
dit "rild-lite : $(grep -c '' "$J/ril.log" 2>/dev/null) lignes, dont erreurs (e!=0) : $(grep -cE ' e=[1-9]' "$J/ril.log" 2>/dev/null) ; lignes « # V1 » (faux enregistrement du service) : $(grep -c '^# V1' "$J/ril.log" 2>/dev/null) ; lignes « # V2 » (vrai enregistrement, binder) : $(grep -c '^# V2' "$J/ril.log" 2>/dev/null)"
case $RESEAU in
inscrit) ok "inscrit (zcell : $(champ registered), $(champ tech)) avec sys_rev=$REV" ;;
refuse) arret "inscription REFUSEE par le reseau de la carte, avec sys_rev=$REV" ;;
ailleurs) arret "pas inscrit en 240 s : le reseau courant n'est pas celui de la carte (pas un refus du reseau de la carte)" ;;
*) arret "pas inscrit en 240 s : aucun reseau courant (${RESEAU:-pas de verdict de zreseau.py})" ;;
esac
# M9 : un SMS envoyé AU téléphone par x13alx pendant cette fenêtre (compté, jamais lu)
IN=$V/sms/inbox.txt
n0=$(grep -c '' "$IN" 2>/dev/null); n0=${n0:-0}
echo "M9 : envoyer maintenant un SMS au S10 (120 s)"
recu() { [ "$(grep -c '' "$IN" 2>/dev/null || echo 0)" -gt "$n0" ]; }
attend 120 recu || arret "M9 aucun SMS recu en 120 s"
ok "M9 SMS recu (contenu non lu)"
dit "demons laisses lances (zcell, zsms, rild-lite, cbd) ; arret = redemarrage"
fin CONFORME

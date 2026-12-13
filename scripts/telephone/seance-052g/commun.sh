# commun.sh : partie commune de la séance groupée de la 0.5.2
# (docs/procedures/seance-052-groupee.md). Écrit pour ztOS beyond1lte par
# x13alx, avec Claude (Anthropic), 2026-12-12. Lu par run.sh, jamais lancé seul.
#
# LECTURE SEULE, sauf les écritures nommées (fonction « ecrit », une par
# écriture, chacune listée dans la procédure, section 2). Ce fichier pose les
# gardes :
#   - PATH commence par garde/ : devmem (lecture 32 bits, blocs connus
#     seulement), i2ctransfer (pointeur puis lecture, adresses de la MAX77705,
#     jamais un registre qui s'efface à la lecture), et un refus pour i2cset,
#     i2cget, modprobe, insmod, rmmod, mount, umount, losetup, blockdev, dd,
#     btattach ;
#   - zbt-b1lte (relevé « lire ») passe par la garde (ZB_DEVMEM, ZB_LOSETUP…).
# Ce qui est gardé va dans /home/metro/seance-052g/sortie (données) ; rien dans
# /usr, /sys, /proc ni le matériel, hors des écritures nommées.
#
# Chaque contrôle rend UNE ligne :
#   CONTROLE <partie>.<n> OK|ECART|ARRET : <ce qui a été vu>
# et la partie finit par :
#   VERDICT <partie> OK|ECART|ARRET : <n> OK, <n> ECART, <n> ARRET
# OK : comme attendu. ECART : différent, sans danger ; la séance continue,
# Claude l'analyse. ARRET : on s'arrête ; la procédure dit le retour.
# Les mots CONTROLE, VERDICT, QUESTION et ECRITURE sont assemblés à
# l'exécution : l'écho du script par le terminal ne peut pas passer pour eux.
#
# Variables d'ESSAI seulement (scripts/test-seance-052g.sh) : SG_CHEMIN,
# SG_SYS, SG_PROC, SG_RUN, SG_ETC, SG_VAR, SG_HOME, SG_USR, SG_UNAME_R, SG_UNAME_V, SG_PAS,
# SG_ATTENTE, SG_TTY, SG_ID.
set -u
S=$D/sortie
SYSF=${SG_SYS:-/sys}
PROCF=${SG_PROC:-/proc}
RUNF=${SG_RUN:-/run}
ETCF=${SG_ETC:-/etc}
VARF=${SG_VAR:-/var}
# interrupteurs de la 0.5.2 : témoins dans les données (décision de x13alx du
# 2026-12-12, comme la console série) : bt.on, bt.off, micro.off… La séance
# ne pose ni ne retire JAMAIS rien dans /etc/ztos : en forme B, /etc est en
# lecture seule et toute écriture y irait dans etc/modifie des données.
TEMOINS=$VARF/lib/ztos
HOME_METRO=${SG_HOME:-/home/metro}
USRF=${SG_USR:-/usr}
PAS=${SG_PAS:-1}
TTY=${SG_TTY:-/dev/tty}
UNAME_R=${SG_UNAME_R:-$(uname -r)}
UNAME_V=${SG_UNAME_V:-$(uname -v)}

W_C=CONTR; W_C=${W_C}OLE
W_V=VERD; W_V=${W_V}ICT
W_Q=QUEST; W_Q=${W_Q}ION
W_E=ECRIT; W_E=${W_E}URE
N_OK=0 N_EC=0 N_AR=0

ok() { N_OK=$((N_OK + 1)); echo "$W_C $P.$1 OK : $2"; }
ecart() { N_EC=$((N_EC + 1)); echo "$W_C $P.$1 ECART : $2"; }
arret() { N_AR=$((N_AR + 1)); echo "$W_C $P.$1 ARRET : $2"; }
pasfaite() { N_EC=$((N_EC + 1)); echo "$W_C $P.$1 ECART : PAS FAITE : $2"; }
verdict() {
	local r=OK
	[ "$N_EC" = 0 ] || r=ECART
	[ "$N_AR" = 0 ] || r=ARRET
	echo "$W_V $P $r : $N_OK OK, $N_EC ECART, $N_AR ARRET${1:+ ; $1}"
}
# ecrit ID TEXTE COMMANDE… : une écriture nommée (procédure, section 2), dite
# avant d'être faite, puis son code
ecrit() {
	local id=$1 t=$2 c
	shift 2
	echo "$W_E $id : $t"
	"$@"; c=$?
	echo "$W_E $id : code $c"
	return $c
}
# question ID TEXTE : demande o/n à x13alx (console : le lanceur PowerShell la
# pose dans sa fenêtre ; terminal : x13alx tape). Code 0 pour « o ».
question() {
	local r=
	echo "$W_Q $P.$1 : $2 (o/n)"
	read -r r < "$TTY" || r=
	echo "réponse : ${r:-(rien)}"
	case $r in o|O|oui|OUI) return 0 ;; *) return 1 ;; esac
}
section() { echo; echo "######## $*"; }
lit() { cat "$1" 2>/dev/null | head -n 1; }	# lit FICHIER : sa première ligne, ou rien
attends() { sleep "$(( $1 * PAS ))" 2>/dev/null || sleep "$1"; }

[ "${SG_ID:-$(id -u)}" = 0 ] || { echo "REFUS : à lancer avec sudo (sudo -n bash ~/seance-052g/run.sh $P)"; exit 1; }

CHEMIN_SYS=${SG_CHEMIN:-/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin}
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
# zbt-b1lte « lire » : devmem par la garde ; l'adresse dans /efs n'est pas lue
# (losetup et mount refusés : « adresse : introuvable », avant comme après)
export ZB_DEVMEM=$D/garde/devmem ZB_LOSETUP=$D/garde/losetup ZB_MOUNT=$D/garde/mount ZB_UMOUNT=$D/garde/umount
export ZB_SYS=$SYSF ZB_DONNEES=$TEMOINS ZB_ZTOS=$ETCF/ztos ZB_RUN=$RUNF ZB_CMDLINE=$PROCF/cmdline ZB_KMSG=/dev/null

HOTE=$(cat "$PROCF/sys/kernel/hostname" 2>/dev/null)
# masque : adresses MAC et nom de la machine hors des relevés (règle 3)
masque() {
	if [ -n "$HOTE" ] && [ "$HOTE" != localhost ]; then
		sed -u -E -e 's/([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}/xx:xx:xx:xx:xx:xx/g' -e "s/(^|[^A-Za-z0-9_-])$HOTE([^A-Za-z0-9_-]|\$)/\\1HOTE\\2/g"
	else
		sed -u -E -e 's/([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}/xx:xx:xx:xx:xx:xx/g'
	fi
}
rends() { [ -n "${SUDO_UID:-}" ] && chown -R "$SUDO_UID:${SUDO_GID:-$SUDO_UID}" "$S" 2>/dev/null; return 0; }

# --- lectures communes ---

cable() { case $(lit "$RUNF/zbatt/online") in 0) echo 0 ;; 1) echo 1 ;; *) echo '?' ;; esac; }
capacite() { local c; c=$(lit "$RUNF/zbatt/capacity"); case $c in ''|*[!0-9]*) echo -1 ;; *) echo "$c" ;; esac; }
# boot_attendu : le numéro du BOOT que l'image annonce (ZTOS_KERNEL de os-release)
boot_attendu() { sed -n 's/^ZTOS_KERNEL=".* #\([0-9]*\)"$/\1/p' "$ETCF/os-release" 2>/dev/null; }
boot_courant() { local v=${UNAME_V#\#}; echo "${v%% *}"; }
# journal du noyau de ce démarrage
noyau() { dmesg 2>/dev/null; }

# gpa1-6, ligne d'interruption de la MAX77705 (052-max77705.md 13.5) : CON
# 0x15850020 bits 27:24 (fonction), DAT 0x15850024 bit 6 (niveau, actif bas)
GPA1_CON=0x15850020 GPA1_DAT=0x15850024
# gpa1 : « FONCTION NIVEAU CON DAT », ou code 1
gpa1() {
	local c d
	c=$(devmem $GPA1_CON 32 2>/dev/null) && d=$(devmem $GPA1_DAT 32 2>/dev/null) || return 1
	case $c$d in 0x*0x*|0X*0X*) ;; *) return 1 ;; esac
	printf '%x %d %s %s\n' $(((c >> 24) & 0xf)) $(((d >> 6) & 1)) "$c" "$d"
}
# irq_max77705 : la somme des compteurs de la ligne « max77705 » de
# /proc/interrupts, « absente » sans ligne
irq_max77705() {
	awk '/max77705/ { n = 1; for (i = 2; i <= NF; i++) { if ($i ~ /^[0-9]+$/) s += $i; else break } }
		END { if (n) print s + 0; else print "absente" }' "$PROCF/interrupts" 2>/dev/null
}
nobody_cared() { noyau | grep -ci 'nobody cared'; }

# le relevé de la MAX77705 (052-max77705.md 2.3), tel quel, dans la sortie
# releve_max ETIQUETTE NOM : écrit $S/NOM.txt, code 1 s'il manque
releve_max() {
	local n
	( cd "$S" && sh "$D/tiers/releve-max77705.sh" "$1" > /dev/null 2>&1 )
	n=$(ls -t "$S"/releve-max77705-"$1"-*.txt 2>/dev/null | head -n 1)
	[ -n "$n" ] && [ -s "$n" ] || return 1
	mv -f "$n" "$S/$2.txt"
}
# reglages_max FICHIER : les lignes 0x66 et 0x36 sans les mesures de la jauge
# (0x05, 0x06, 0x09, 0x0a, 0x0b, 0x17 bougent seules)
reglages_max() { grep -E '^0x(66|36):' "$1" | grep -vE '^0x36:0x(05|06|09|0a|0b|17) '; }
# compare_max AVANT APRES : les lignes de réglage qui changent, « REG avant -> après »
compare_max() {
	join -a1 -a2 -e '-' -o 0,1.2,2.2 <(reglages_max "$1" | sort) <(reglages_max "$2" | sort) |
		awk '$2 != $3 { print $1, $2, "->", $3 }'
}
# la seule différence permise par l'accord de x13alx (052-max77705.md 12.1)
MAX_PERMIS='0x36:0x03 0xff01 -> 0xff00
0x66:0x23 0x07 -> 0x0f'

# zbt-b1lte « lire » par la garde, TOUJOURS la copie du paquet (celle de la
# branche, identique à celle de l'image 0.5.2 : contrôle systeme.s12) : même code avant et après
zbt_lire() {	# zbt_lire FICHIER
	local z=$D/tiers/zbt-b1lte
	bash "$z" lire 2>&1 | masque > "$1"
}
# valeur_bt FICHIER NOM : la valeur d'une ligne « NOM : ADRESSE = VALEUR »
valeur_bt() { awk -v n="$2" '{ i = index($0, " : 0x"); if (i && substr($0, 1, i - 1) == n) { split(substr($0, i + 3), a, " = "); print a[2]; exit } }' "$1"; }

# --- interrupteurs (témoins dans /var/lib/ztos) et redémarrage ---
# pose_temoin ID NOM : écriture nommée ID, fichier vide 0644 (crée le dossier
# 0755 s'il manque, comme StateDirectory=ztos) ; code 0 si présent après
pose_temoin() {
	[ -e "$TEMOINS/$2" ] && { echo "témoin $2 déjà présent : rien écrit"; return 0; }
	ecrit "$1" "pose $TEMOINS/$2 (fichier vide, dans les données)" install -D -m 0644 /dev/null "$TEMOINS/$2"
	[ -f "$TEMOINS/$2" ]
}
# retire_temoin ID NOM : écriture nommée ID ; code 0 si absent après
retire_temoin() {
	[ -e "$TEMOINS/$2" ] || { echo "témoin $2 déjà absent : rien écrit"; return 0; }
	[ -f "$TEMOINS/$2" ] && [ ! -L "$TEMOINS/$2" ] || { echo "témoin $2 n'est pas un fichier ordinaire : pas touché"; return 1; }
	ecrit "$1" "retire $TEMOINS/$2" rm -f -- "$TEMOINS/$2"
	[ ! -e "$TEMOINS/$2" ]
}
# redemarre ID : écriture nommée ID, redémarrage 10 s après la fin de la
# partie (le verdict a le temps de partir sur la console)
redemarre() {
	echo "$W_E $1 : redémarrage du téléphone dans 10 s"
	sync
	( sleep "${SG_ATTENTE_REBOOT:-10}"; ${SG_REBOOT:-systemctl reboot} ) < /dev/null > /dev/null 2>&1 &
}

eteint() {	# eteint ID : extinction du téléphone 10 s après (écriture nommée)
	echo "$W_E $1 : extinction du téléphone dans 10 s"
	sync
	( sleep "${SG_ATTENTE_REBOOT:-10}"; ${SG_POWEROFF:-systemctl poweroff} ) < /dev/null > /dev/null 2>&1 &
}

# p052 ID COMMANDE ARGS… : une commande des parties micro et modem du shell 11
# (052-micro-modem-seances, docs/seances/parties-052-micro-modem.md), lancée
# TELLE QUELLE depuis $D/parties-052, avec SES gardes (son PATH, son masque) ;
# sa sortie va dans $S/parties-052 (archivée avec la séance). Son verdict
# « == verdict : NOM RESULTAT : … » devient une ligne de contrôle :
# CONFORME -> OK ; ECART -> ECART ; ARRET, INTERROMPU ou rien -> ARRET.
p052() {
	local id=$1 c=$2 t v r l; shift 2
	t=$S/.p052-$$.txt
	PARTIES_SORTIE=$S/parties-052 PATH=$CHEMIN_SYS bash "$D/parties-052/$c" "$@" < /dev/null 2>&1 | tee "$t"
	v=$(grep -a '^== verdict : ' "$t" | tail -n 1)
	rm -f -- "$t"
	r=$(printf '%s\n' "$v" | awk '{ print $5 }') l=${v#== verdict : }
	case $r in
	CONFORME) ok "$id" "$l" ;;
	ECART) ecart "$id" "$l" ;;
	ARRET|INTERROMPU) arret "$id" "$l" ;;
	*) arret "$id" "$c $* : aucune ligne de verdict (sortie : $S/parties-052)" ;;
	esac
}

# interrupteurs de la séance hors de /var/lib/ztos. L'image livre ses propres
# fichiers dans /etc/ztos (clock.on, codec.on, dvfs.on, gov.on, gpu.on,
# lampe.on, micro.on, repos.on, rtc.on, session.env : layer.sh), aucun bt.* ni
# *.off : ceux-là, dans /etc/ztos, sont un écart ; dans etc/modifie/ztos des
# données (une écriture faite dans /etc), tout fichier est un écart. La séance
# n'écrit jamais ni dans l'un ni dans l'autre.
interrupteurs_etc() {
	local m=$RUNF/ztos/donnees/etc/modifie/ztos
	{
		(cd "$ETCF/ztos" 2>/dev/null && ls -1 -- bt.* *.off 2>/dev/null | sed "s|^|$ETCF/ztos/|")
		(cd "$m" 2>/dev/null && ls -1A 2>/dev/null | sed "s|^|$m/|")
	} | tr '\n' ' '
}

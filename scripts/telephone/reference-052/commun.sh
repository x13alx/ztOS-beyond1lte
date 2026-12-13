# commun.sh : partie commune du relevé de référence (ligne 6 de la 0.5.2,
# docs/procedures/releve-reference.md). Écrit pour ztOS beyond1lte par x13alx,
# avec Claude (Anthropic), 2026-12-12. Lu par « . », jamais lancé seul.
#
# LE MÊME PAQUET, TEL QUEL, sur la 0.5.1 (forme B, BOOT #97) et sur la 0.5.2 :
# il ne lit que ce que les deux ont (/proc, /sys, /run/zbatt de zbatt-pub,
# /run/zenergie-b1lte, le journal, zmesure-b1lte de l'image) ; ce qui n'existe
# que d'un côté (jauge tenue par le noyau, zones thermiques) est noté « absent »,
# jamais une erreur.
#
# LECTURE SEULE (règle 1). Gardes, sur le modèle des séances 052-1 et 052-2 :
#   - PATH commence par garde/ : devmem (lecture 32 bits, aux seuls blocs que
#     zmesure-b1lte lit), et un refus pour i2ctransfer, i2cset, i2cget,
#     modprobe, insmod, rmmod, mount, umount, losetup, blockdev, dd, btattach,
#     btmgmt ;
#   - zmesure-b1lte passe par cette garde (ZM_DEVMEM) et écrit son CSV et son
#     état dans le dossier du relevé (ZM_LOG, ZM_RUN), jamais dans /var/log.
# Tout ce qui est écrit va dans /home/metro/reference-052 (les données) ;
# rien dans /usr, /etc, /sys, /proc ni le matériel.
set -u
D=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
S=$D/sortie
[ "$(id -u)" = 0 ] || { echo "REFUS : à lancer avec sudo" >&2; exit 1; }
mkdir -p "$S" "$D/run/zmesure" || { echo "REFUS : $S impossible à créer" >&2; exit 1; }
# état de zmesure-b1lte créé vide d'avance (sinon « No such file » à la
# première mesure, comme à la séance 052-1, f99b2fc) ; dans notre dossier
[ -e "$D/run/zmesure/stat" ] || : > "$D/run/zmesure/stat"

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
export ZM_DEVMEM=$D/garde/devmem ZM_RUN=$D/run/zmesure ZM_LOG=$S/zmesure
SYSF=${SEANCE_SYS:-/sys}
RUNF=${SEANCE_RUN:-/run}
PROCF=${SEANCE_PROC:-/proc}
ZBATT=${SEANCE_ZBATT:-/run/zbatt}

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
jnl() { journalctl --no-pager "$@" 2>&1; }
# cable : 1 si l'entrée du chargeur est valide (zbatt-pub, CHGIN_DTLS), 0 sinon, ? inconnu
cable() { local o; o=$(cat "$ZBATT/online" 2>/dev/null); case $o in 0|1) echo "$o" ;; *) echo '?' ;; esac; }
# rend le relevé à l'utilisateur (fichiers écrits par root dans son dossier)
rends() { [ -n "${SUDO_UID:-}" ] && chown -R "$SUDO_UID:${SUDO_GID:-$SUDO_UID}" "$D/sortie" "$D/run" 2>/dev/null; return 0; }

# --- écran : méthode de la séance 052-2 (052-releves, dbd2361), REPRISE TELLE
# QUELLE : les trois fonctions ci-dessous sont comparées octet pour octet à
# celles de scripts/telephone/seance-052-2/commun.sh par construire.sh. Ne pas
# les modifier ici. ---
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
# --- fin de la méthode reprise ---

# --- compteurs du noyau, lus SANS créer de processus (read, builtin) ---
# compteurs : C_TOT, C_OCC (jiffies de tous les cœurs, total et occupés),
# C_CTXT, C_INTR, C_PROC (créations de processus et de fils depuis le
# démarrage), C_UP (/proc/uptime, centièmes de seconde)
compteurs() {
	local k a b c d e f g h _r
	C_TOT= C_OCC= C_CTXT= C_INTR= C_PROC= C_UP=
	while read -r k a b c d e f g h _r; do
		case $k in
		cpu) C_TOT=$((a + b + c + d + ${e:-0} + ${f:-0} + ${g:-0} + ${h:-0})); C_OCC=$((C_TOT - d - ${e:-0})) ;;
		ctxt) C_CTXT=$a ;;
		intr) C_INTR=$a ;;
		processes) C_PROC=$a ;;
		esac
	done < "$PROCF/stat"
	read -r a _r < "$PROCF/uptime"
	C_UP=${a/./}; C_UP=$((10#$C_UP))
}
procs() { local k a _r; while read -r k a _r; do [ "$k" = processes ] && { echo "$a"; return; }; done < "$PROCF/stat"; }
# un FICHIER : première ligne, par read (sans processus) ; vide si absent
un() { local l=; [ -r "$1" ] && IFS= read -r l < "$1" 2>/dev/null; printf '%s' "$l"; }

# luminosite : brightness/max_brightness (actual) de chaque rétroéclairage ;
# le courant écran allumé en dépend : la même aux deux relevés
luminosite() {
	local b n o=
	for b in "$SYSF"/class/backlight/*; do
		[ -r "$b/brightness" ] || continue
		n=${b##*/}
		o="$o$n $(un "$b/brightness")/$(un "$b/max_brightness") (actual $(un "$b/actual_brightness")) "
	done
	printf '%s' "${o:-absente}"
}
# contexte : de quelle version il s'agit (sans identifiant : ni ligne de
# commande entière, ni numéro de série ; seulement les zboot.*)
contexte() {
	section "contexte"
	date '+%F %T %Z'
	uname -r
	uname -v
	grep -E '^(VERSION|VERSION_ID|BUILD_ID|ZTOS_KERNEL)=' /etc/os-release 2>&1
	echo "zboot.* de la ligne de commande : $(tr ' ' '\n' < "$PROCF/cmdline" 2>/dev/null | grep '^zboot\.' | paste -sd' ')"
	echo "racine : $(findmnt -no SOURCE,FSTYPE,OPTIONS / 2>&1)"
	echo "zbatt : online=$(cable) capacity=$(un "$ZBATT/capacity") status=$(un "$ZBATT/status") voltage_now=$(un "$ZBATT/voltage_now") current_now=$(un "$ZBATT/current_now")"
	if [ -d "$SYSF/class/power_supply/max170xx_battery" ]; then
		echo "jauge : tenue par le noyau (max170xx_battery) ; zbatt-pub la relit là"
	else
		echo "jauge : lue par zbatt-pub en I2C (pas de max170xx_battery)"
	fi
	echo "ecran=$(ecran) $(sources_ecran)$(accord_ecran)"
	echo "luminosite : $(luminosite)"
	echo "zmesure-b1lte :$(command -v zmesure-b1lte || echo ABSENT) $(sha256sum "$(command -v zmesure-b1lte 2>/dev/null)" 2>/dev/null | cut -c1-16)"
	echo "minuteur de zmesure : $(systemctl is-active zmesure-b1lte.timer 2>/dev/null)"
	echo "devmem : ${VRAI_DEVMEM:-ABSENT}"
	echo "paquet : $(cd "$D" && cat VERSION-PAQUET 2>/dev/null)"
}

# --- 1. durée du démarrage, d'après le journal et systemd ---
releve_demarrage() {	# releve_demarrage FICHIER
	{
		section "état du système"
		systemctl is-system-running 2>&1
		section "systemd-analyze (ce démarrage)"
		systemd-analyze 2>&1
		section "« Startup finished » et graphical.target (journal de ce démarrage)"
		jnl -b -o short-monotonic _PID=1 | grep -E 'Startup finished|Reached target .*[Gg]raphical'
		section "noyau : première et dernière ligne de l'initramfs (zboot|)"
		jnl -k -b -o short-monotonic | grep -E 'zboot\|' | sed -n '1p;$p'
		section "blame, 25 premiers"
		systemd-analyze blame --no-pager 2>&1 | head -25
		section "critical-chain (graphical.target)"
		systemd-analyze critical-chain --no-pager graphical.target 2>&1 | head -40
		section "repos C2 (zrepos-b1lte-ok), si présent"
		systemctl show -p ActiveEnterTimestampMonotonic,ExecMainStatus zrepos-b1lte-ok.service 2>&1
		section "greetd, ztMETRO"
		systemctl show -p ActiveEnterTimestampMonotonic greetd.service 2>&1
		section "unités en échec"
		systemctl --failed --no-legend --no-pager 2>&1
		echo "nombre : $(systemctl --failed --no-legend --no-pager 2>/dev/null | wc -l)"
	} 2>&1 | masque > "$1"
}

# --- 2. mémoire : totale, réservée, noyau, services, processus ---
releve_memoire() {	# releve_memoire FICHIER
	{
		section "uptime"
		cat "$PROCF/uptime"
		section "free -m"
		free -m
		section "/proc/meminfo"
		cat "$PROCF/meminfo"
		section "noyau : ligne « Memory: » du démarrage (mémoire vue, réservée, code, données)"
		jnl -k -b -o cat | grep -E '^Memory: |Reserved memory: |reserved mem' | head -40
		section "/proc/iomem : mémoire vive (System RAM) et zones réservées"
		grep -E 'System RAM|reserved' "$PROCF/iomem" 2>&1 | sed 's/^ *//' | head -60
		section "arbre matériel : reserved-memory (nom, taille en octets ; « dyn » = taille seule)"
		zones_reservees
		section "mémoire de chaque service (cgroup memory.current, Kio), 30 premiers"
		for f in "$SYSF"/fs/cgroup/system.slice/*.service/memory.current "$SYSF"/fs/cgroup/user.slice/*/memory.current "$SYSF"/fs/cgroup/user.slice/*/*/memory.current; do
			[ -r "$f" ] || continue
			n=${f#"$SYSF"/fs/cgroup/}; n=${n%/memory.current}
			echo "$(( $(un "$f") / 1024 )) $n"
		done | sort -rn | head -30
		section "tranches (system, user, init) : memory.current, Kio"
		for f in "$SYSF"/fs/cgroup/system.slice/memory.current "$SYSF"/fs/cgroup/user.slice/memory.current "$SYSF"/fs/cgroup/init.scope/memory.current; do
			[ -r "$f" ] || continue
			n=${f#"$SYSF"/fs/cgroup/}
			echo "$(( $(un "$f") / 1024 )) ${n%/memory.current}"
		done
		section "20 processus les plus gros (RSS, PSS si lisible, Kio)"
		ps -eo rss,pid,comm --sort=-rss | head -21 | while read -r r p c; do
			[ "$r" = RSS ] && { echo "RSS PSS PID NOM"; continue; }
			ps_=$(awk '/^Pss:/ {print $2}' "$PROCF/$p/smaps_rollup" 2>/dev/null)
			echo "$r ${ps_:-?} $p $c"
		done
		section "nombre de processus et de fils"
		echo "processus : $(ls -d "$PROCF"/[0-9]* 2>/dev/null | wc -l)"
		echo "fils : $(ls -d "$PROCF"/[0-9]*/task/[0-9]* 2>/dev/null | wc -l)"
	} 2>&1 | masque > "$1"
}
zones_reservees() {	# nom et taille de chaque nœud de /reserved-memory (DT, lecture seule)
	local R=$PROCF/device-tree/reserved-memory n ac sc mots i
	[ -d "$R" ] || { echo "absent"; return; }
	ac=$(od -An -tu4 --endian=big "$R/#address-cells" 2>/dev/null | tr -d ' '); ac=${ac:-2}
	sc=$(od -An -tu4 --endian=big "$R/#size-cells" 2>/dev/null | tr -d ' '); sc=${sc:-2}
	for n in "$R"/*/; do
		n=${n%/}
		if [ -r "$n/reg" ]; then
			mots=($(od -An -tu4 --endian=big -v "$n/reg" 2>/dev/null))
			for ((i = 0; i + ac + sc <= ${#mots[@]}; i += ac + sc)); do
				local z=0 j
				for ((j = 0; j < sc; j++)); do z=$((z * 4294967296 + mots[i + ac + j])); done
				echo "$z ${n##*/}"
			done
		elif [ -r "$n/size" ]; then
			mots=($(od -An -tu4 --endian=big -v "$n/size" 2>/dev/null))
			local z=0 j
			for ((j = 0; j < ${#mots[@]}; j++)); do z=$((z * 4294967296 + mots[j])); done
			echo "$z ${n##*/} dyn"
		fi
	done | sort -rn | awk '{ t += $1; print } END { printf "%d TOTAL (%d Mio, zones « dyn » comprises)\n", t, t / 1048576 }'
}

# --- 3. phase de mesure : écran dans un état donné, câble débranché ---
# phase NOM ECRAN_ATTENDU : POSE secondes pour que le courant se pose, puis
# N échantillons à PAS secondes. Pendant la fenêtre, le script ne fait que
# « sleep », des lectures par read et ecran() ; ses propres créations de
# processus sont comptées et retranchées. zmesure-b1lte (températures) est
# lancé avant et après la fenêtre, jamais dedans.
# Écrit $S/<NOM>.txt (journal de la phase), $S/<NOM>-irq-{debut,fin}.txt,
# et une ligne de résumé dans $S/resume.txt.
POSE=${SEANCE_POSE:-60}
PAS=${SEANCE_PAS:-30}
N=${SEANCE_N:-20}
phase() {
	local nom=$1 att=$2 P=$S/$1.txt i e c ua uv cap st p0 p1 propres=0 bon=0 sm=0 nm=0 mn= mx= ond=0
	local t0 tot0 occ0 ctxt0 intr0 proc0 cap0 uv0
	echo "== phase $nom (écran attendu : $att), $(date '+%F %T')" > "$P"
	echo "   $POSE s de pose, puis $N échantillons à $PAS s ; luminosité : $(luminosite)" >> "$P"
	sleep "$POSE"
	ZM_LOG=$S/zmesure-$nom zmesure-b1lte mesure >> "$P" 2>&1
	cp "$PROCF/interrupts" "$S/$nom-irq-debut.txt" 2>/dev/null
	compteurs; t0=$C_UP tot0=$C_TOT occ0=$C_OCC ctxt0=$C_CTXT intr0=$C_INTR proc0=$C_PROC
	cap0=$(un "$ZBATT/capacity") uv0=$(un "$ZBATT/voltage_now")
	for ((i = 1; i <= N; i++)); do
		sleep "$PAS"
		p0=$(procs)
		e=$(ecran) c=$(un "$ZBATT/online") ua=$(un "$ZBATT/current_now") uv=$(un "$ZBATT/voltage_now")
		cap=$(un "$ZBATT/capacity") st=$(un "$ZBATT/status")
		[ "$e" = "$att" ] && bon=$((bon + 1))
		[ "$c" = 1 ] && ond=$((ond + 1))
		if [[ $ua =~ ^-?[0-9]+$ ]]; then
			ua=$((ua / 1000)); sm=$((sm + ua)); nm=$((nm + 1))
			{ [ -z "$mn" ] || [ "$ua" -lt "$mn" ]; } && mn=$ua
			{ [ -z "$mx" ] || [ "$ua" -gt "$mx" ]; } && mx=$ua
		fi
		printf '   %2d %s ecran=%s online=%s courant=%s mA tension=%s mV niveau=%s %% %s%s%s\n' "$i" "$(date '+%T')" "$e" "$c" "$ua" "$((${uv:-0} / 1000))" "$cap" "$st" \
			"$([ "$e" = "$att" ] || echo "  <<< ÉCRAN $( [ "$e" = 1 ] && echo ALLUMÉ || echo ÉTEINT ) ($(sources_ecran))")" "$([ "$c" = 1 ] && echo '  <<< CÂBLE BRANCHÉ')" >> "$P"
		p1=$(procs)
		# ce passage (sous-shells, cat, sed, head, date…) et le sleep qui le précède
		propres=$((propres + p1 - p0 + 1))
	done
	compteurs
	local dt=$((C_UP - t0)) dtot=$((C_TOT - tot0)) docc=$((C_OCC - occ0)) dproc=$((C_PROC - proc0))
	cp "$PROCF/interrupts" "$S/$nom-irq-fin.txt" 2>/dev/null
	ZM_LOG=$S/zmesure-$nom zmesure-b1lte mesure >> "$P" 2>&1
	[ "$dt" -gt 0 ] || dt=1
	[ "$dtot" -gt 0 ] || dtot=1
	local net=$((dproc - propres)); [ "$net" -lt 0 ] && net=0
	local moy=; [ "$nm" -gt 0 ] && moy=$((sm / nm))
	{
		echo "-- résultat de la phase $nom"
		echo "   durée de la fenêtre : $((dt / 100)).$(printf %02d $((dt % 100))) s ; écran comme attendu ($( [ "$att" = 1 ] && echo allumé || echo éteint )) sur $bon échantillons sur $N ; câble branché sur $ond"
		echo "   processeur occupé (tous les cœurs, /proc/stat) : $((docc * 1000 / dtot / 10)).$((docc * 1000 / dtot % 10)) %"
		echo "   créations de processus : $dproc en tout, dont $propres par ce script ; autres : $net, soit $((net * 100 * 10 / dt / 10)).$((net * 100 * 10 / dt % 10))/s"
		echo "   changements de contexte : $(((C_CTXT - ctxt0) * 100 / dt))/s ; interruptions : $(((C_INTR - intr0) * 100 / dt))/s"
		echo "   courant (zbatt-pub, republié toutes les 60 s ; négatif = décharge) : moyenne ${moy:-?} mA, min ${mn:-?}, max ${mx:-?} ($nm lectures)"
		echo "   niveau : ${cap0:-?} % -> $(un "$ZBATT/capacity") % ; tension : $((${uv0:-0} / 1000)) -> $(($(un "$ZBATT/voltage_now") / 1000)) mV ; état : $(un "$ZBATT/status")"
		echo "   températures (zmesure-b1lte, début puis fin) :"
		temperatures "$S/zmesure-$nom/mesures.csv"
		echo "   interruptions, 12 premières de la fenêtre (nombre, ligne) :"
		irq_ecart "$S/$nom-irq-debut.txt" "$S/$nom-irq-fin.txt" | head -12 | sed 's/^/     /'
	} >> "$P"
	{
		printf '%s ecran=%s/%s cpu=%s%% procs_s=%s ctxt_s=%s intr_s=%s courant_ma=%s niveau=%s->%s t=%s\n' "$nom" "$bon" "$N" \
			"$((docc * 1000 / dtot / 10)).$((docc * 1000 / dtot % 10))" "$((net * 100 * 10 / dt / 10)).$((net * 100 * 10 / dt % 10))" \
			"$(((C_CTXT - ctxt0) * 100 / dt))" "$(((C_INTR - intr0) * 100 / dt))" "${moy:-?}" "${cap0:-?}" "$(un "$ZBATT/capacity")" \
			"$(temperatures "$S/zmesure-$nom/mesures.csv" | tail -n 1 | sed 's/^ *fin : //; s/ /,/g')"
	} >> "$S/resume.txt"
	PHASE_BON=$bon
}
temperatures() {	# temperatures CSV : t_little, t_mid, t_big, t_g3d (et bat_temp_c) de la 1re et de la dernière ligne
	awk -F, 'NR == 1 { for (i = 1; i <= NF; i++) c[$i] = i; next }
		{ l[++n] = $0 }
		END {
			if (n < 1 || !("t_little" in c)) { print "     (aucune mesure de zmesure-b1lte)"; exit }
			split(l[1], a, ","); split(l[n], b, ",")
			printf "     debut : little=%s mid=%s big=%s g3d=%s batterie=%s\n", a[c["t_little"]], a[c["t_mid"]], a[c["t_big"]], a[c["t_g3d"]], a[c["bat_temp_c"]]
			printf "     fin : little=%s mid=%s big=%s g3d=%s batterie=%s\n", b[c["t_little"]], b[c["t_mid"]], b[c["t_big"]], b[c["t_g3d"]], b[c["bat_temp_c"]]
		}' "$1" 2>/dev/null || echo "     (aucune mesure de zmesure-b1lte)"
}
irq_ecart() {	# irq_ecart DEBUT FIN : interruptions survenues, par ligne, les plus nombreuses d'abord
	awk 'FNR == 1 { if (NR == 1) { nc = NF } ; next }
		{ k = $1; s = 0; for (i = 2; i <= nc + 1 && $i ~ /^[0-9]+$/; i++) s += $i
		  d = ""; for (j = i; j <= NF; j++) d = d " " $j
		  if (FILENAME == ARGV[1]) a[k] = s; else { b[k] = s; nom[k] = d } }
		END { for (k in b) if (b[k] - a[k] > 0) printf "%d %s%s\n", b[k] - a[k], k, nom[k] }' "$1" "$2" 2>/dev/null | sort -rn
}

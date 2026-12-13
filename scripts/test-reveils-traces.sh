#!/bin/bash
# test-reveils-traces.sh : même trace avant et après la suppression des
# lancements de programmes inutiles (docs/etudes/etude-reveils.md, section 6 ;
# décision de x13alx du 2026-12-12 : mêmes lectures, mêmes rythmes, mêmes
# écritures). Écrit pour ztOS beyond1lte, 2026-12-12. Sans téléphone, sans
# root : tout se passe dans un dossier temporaire (mktemp -d, effacé à la fin).
#
# Lancement (WSL, depuis la racine du dépôt) :
#   bash scripts/test-reveils-traces.sh AVANT
# AVANT : un dossier qui contient le dépôt à l'état « avant » (8a87972, partie
# de la branche 052-reveils). Depuis Git Bash, à la racine du dépôt :
#   wsl --exec mkdir -p /tmp/rv-base
#   git archive 8a87972 | MSYS_NO_PATHCONV=1 wsl --exec tar -x -C /tmp/rv-base
#   wsl --exec bash scripts/test-reveils-traces.sh /tmp/rv-base
# Durée : environ 1 min.
#
# Principe. Chaque script tourne deux fois, l'ancien (AVANT) puis le nouveau
# (ce dépôt), dans le MÊME dossier, remis à neuf, avec les mêmes faux
# matériels. Chaque faux (devmem, i2cget, i2cset, i2ctransfer, nmcli, zacpm,
# systemctl, sleep) note son appel et ses arguments, dans l'ordre, dans une
# trace. Le faux sleep ne dort pas : il note aussi le contenu des fichiers
# publiés (ce que les scripts écrivent dans /run), joue les événements prévus
# à son N-ième appel (câble débranché, chaleur…), puis arrête le script
# (KILL, ou TERM pour le chemin d'abandon de zchg). La trace complète, la
# sortie et le journal du noyau (faux /dev/kmsg) des deux passages doivent
# être identiques. Écarts attendus et annoncés : aucun, sauf le cas
# « zgov-g3d-illisible » (section 6 de l'étude), montré à part, et le cas
# « zchg-reel-con1-vide » (2026-12-12, arrêt par TERM ; écart contre 8a87972
# comme contre 2ddc258), et (2026-12-12, zbatt et dry, verrou de l'ADC en
# fichier) « zchg-dry-term-lecture », « zbatt-con1-vide », « zbatt-term-lecture ».
# L'état du verrou /run/adc.lock à la fin de chaque passage est comparé aussi.
#
# Le nombre de processus créés par chaque passage (compteur « processes » de
# /proc/stat, autour du seul passage) est affiché, avant et après : il compte
# aussi les faux matériels, les mêmes des deux côtés.
set -u
AVANT=${1:?usage : test-reveils-traces.sh DOSSIER_AVANT}
[ -f "$AVANT/kernel/beyond1lte/zchg-b1lte.sh" ] || { echo "AVANT : $AVANT ne contient pas le dépôt" >&2; exit 2; }
APRES=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
D=$T/w		# le dossier de travail, le même pour les deux passages
ok=0 ko=0
bon() { echo "OK  $1"; ok=$((ok + 1)); }
mauvais() { echo "KO  $1"; ko=$((ko + 1)); }

# --- le faux matériel : un seul script, appelé sous plusieurs noms
mkdir -p "$T/bin"
cat > "$T/bin/fake" <<'EOF'
#!/bin/sh
n=${0##*/}
S=$ZT_ST
echo "$n $*" >> "$S/trace"
case $n in
devmem)
	a=$(($1))
	if [ $# -ge 3 ]; then
		[ "$a" = $((0x15c40004)) ] && echo $(($3 & 0xf)) > "$S/ch"
		exit 0
	fi
	# ZT_TERM_CON1 : TERM au script (et au sous-shell appelant, comme le TERM
	# de groupe de systemctl stop) à la 1re lecture de CON1, verrou tenu
	if [ -n "${ZT_TERM_CON1:-}" ] && [ "$a" = $((0x15c40000)) ] && [ ! -e "$S/term_fait" ]; then
		: > "$S/term_fait"; kill -TERM "$(cat "$S/pid")" "$PPID" 2>/dev/null
	fi
	if [ "$a" = $((0x15c40008)) ]; then echo $((0x80000000 | $(cat "$S/raw$(cat "$S/ch")"))); exit 0; fi
	if [ -f "$S/mem/$a" ]; then cat "$S/mem/$a"; else echo 0x00000000; fi ;;
i2cget)
	f=$S/i2c/$3_$4${5:+_$5}
	[ -f "$S/i2c/echec_$3_$4" ] && exit 1
	if [ -f "$f" ]; then cat "$f"; else echo 0x00; fi ;;
i2cset)
	v=$(printf 0x%02x "$5")
	[ "$3:$4" = 0x69:0xbd ] && v=$(printf 0x%02x $(($5 & ~3)))
	echo "$v" > "$S/i2c/$3_$4" ;;
i2ctransfer)
	r=$3; r=${r#w1@}
	f=$S/i2c/${r}_$4_r2
	[ -f "$f" ] && cat "$f" || exit 1 ;;
nmcli) cat "$S/nmcli" 2>/dev/null ;;
systemctl) exit 0 ;;
zacpm)
	case "$1 $2" in
	"dvfs table")
		echo "PERMIS little 403 650 851 1053 1248 1456 1690 1950"
		echo "PERMIS mid 520 728 936 1222 1534 1820 2080 2314"
		echo "PERMIS big 520 728 936 1378 1690 2002 2314 2730"
		echo "PERMIS g3d 156 260 377 455 572 702" ;;
	"dvfs mode") cat "$S/dvfsmode" 2>/dev/null || echo dry ;;
	"dvfs set") case $4 in *[!0-9]* | '') echo "refuse : $4"; exit 2 ;; esac ;;
	esac ;;
poweroff) echo "POWEROFF" >> "$S/trace" ;;
sleep)
	k=$(( $(cat "$S/nsleep" 2>/dev/null || echo 0) + 1 )); echo "$k" > "$S/nsleep"
	for f in $ZT_SNAP; do
		[ -e "$f" ] || { echo "  ${f##*/}: (absent)" >> "$S/trace"; continue; }
		if [ -d "$f" ]; then echo "  ${f##*/}/: $(stat -c %a "$f")" >> "$S/trace"
		else echo "  ${f##*/} ($(stat -c %a "$f")): $(tr '\n' '|' < "$f")" >> "$S/trace"; fi
	done
	[ -f "$S/hook.$k" ] && . "$S/hook.$k"
	if [ "$k" -ge "${ZT_STOP:-999999}" ]; then kill "-${ZT_SIG:-KILL}" "$(cat "$S/pid")" 2>/dev/null; fi
	exit 0 ;;
esac
exit 0
EOF
chmod +x "$T/bin/fake"
for n in devmem i2cget i2cset i2ctransfer nmcli systemctl zacpm poweroff sleep; do ln -s fake "$T/bin/$n"; done

procs() { awk '$1 == "processes" { print $2 }' /proc/stat; }

# passe VERSION SHELL COPIE ARGS… : lance COPIE (déjà posée dans $D) ; le PID
# du script est celui du shell lancé (exec), pour le faux sleep ; trace,
# sortie et journal gardés dans $T/res.VERSION, le PID du script remplacé par
# « PID » (/run/zchg.pid change d'un lancement à l'autre) ; PROCS_VERSION =
# processus créés
passe() {
	local v=$1 sh=$2 copie=$3 p0 p1; shift 3
	p0=$(procs)
	( env PATH="$T/bin:$PATH" ZT_ST="$D/st" timeout 60 "$sh" -c 'echo $$ > "$ZT_ST/pid"; exec "$0" "$@"' "$sh" "$copie" "$@" > "$D/out" 2>&1 ) 2>/dev/null
	p1=$(procs)
	eval "PROCS_$v=$((p1 - p0))"
	{
		echo "=== trace"; cat "$D/st/trace"
		echo "=== sortie"; cat "$D/out"
		echo "=== journal du noyau"; cat "$D/kmsg" 2>/dev/null
		echo "=== verrou de l'ADC à la fin : $([ -e "$D/run/adc.lock" ] && echo pris || echo libre)"
	} | sed -e "s#$D#D#g" -e "s/\\b$(cat "$D/st/pid")\\b/PID/g" -e 's/[0-9]\{10\}-PID-/EPOCH-PID-/g' > "$T/res.$v"
}
# compare NOM [ecart] : les deux passages, identiques (ou différents, annoncé)
compare() {
	local n=$1 attendu=${2:-egal} l s
	l=$(grep -c '' "$T/res.avant")
	s=$(grep -c '^sleep ' "$T/res.avant")
	if cmp -s "$T/res.avant" "$T/res.apres"; then
		# les faux matériels sont appelés autant de fois des deux côtés : la
		# différence, divisée par le nombre de sleep (les tours), est le
		# nombre de lancements retirés par tour
		if [ "$attendu" = egal ]; then bon "$n : trace identique ($l lignes, $s sleep) ; processus créés : $PROCS_avant avant, $PROCS_apres après, $(( (PROCS_avant - PROCS_apres) * 10 / (s > 0 ? s : 1) )) dixièmes de moins par sleep"
		else mauvais "$n : écart annoncé, mais traces identiques"; fi
	else
		if [ "$attendu" = egal ]; then
			mauvais "$n : traces différentes"; diff "$T/res.avant" "$T/res.apres" | head -40
		else
			bon "$n : écart annoncé, le voici (processus : $PROCS_avant avant, $PROCS_apres après)"
			diff "$T/res.avant" "$T/res.apres" | sed 's/^/    /' | head -20
		fi
	fi
	cp "$T/res.avant" "$T/$n.avant"; cp "$T/res.apres" "$T/$n.apres"
}
neuf() { rm -rf "${D:?}"; mkdir -p "$D/st/i2c" "$D/st/mem" "$D/run"; : > "$D/st/trace"; }

# ===================================================================
# zchg : copie sous dash, chemins redirigés (comme test-zchg-b1lte.sh)
zchg_copie() {	# zchg_copie SOURCE
	sed -e "s#/proc/cmdline#$D/cmdline#; s#/proc/sys/kernel/random/boot_id#$D/boot_id#; s#> /dev/kmsg#>> $D/kmsg#; s#/run/#$D/run/#g; s#/sys/bus#$D/sys/bus#; s#/sys/class/power_supply#$D/sys/class/power_supply#" "$1" > "$D/z.sh"
}
# zchg_etat CMDLINE BC CC : registres de S-Boot (comme test-chg-man-b1lte.sh),
# câble, NTC à 30 °C (1828 / 1787 / 1816), VCELL 4000 mV
zchg_etat() {
	echo "console=tty0 $1" > "$D/cmdline"; echo boot > "$D/boot_id"
	mkdir -p "$D/sys/bus/platform/devices/15d60000.i2c/i2c-7"
	local i=$D/st/i2c
	echo 0x23 > "$i/0x69_0xc0"; echo 0x52 > "$i/0x69_0xb9"; echo 0x05 > "$i/0x69_0xb7"
	echo 0x13 > "$i/0x69_0xbb"; echo 0x0c > "$i/0x69_0xbd"; echo 0x08 > "$i/0x69_0xc3"
	echo "$2" > "$i/0x25_0x08"; echo "$3" > "$i/0x25_0x0a"; echo 0x20 > "$i/0x25_0x06"
	printf '0x%04x\n' $((4000 * 1000000 / 78125)) > "$i/0x36_0x09_w"
	echo 1828 > "$D/st/raw4"; echo 1787 > "$D/st/raw3"; echo 1816 > "$D/st/raw1"; echo 0 > "$D/st/ch"
}
zchg_cas() {	# zchg_cas NOM STOP SIGNAL CMDLINE BC CC [HOOKS : « N:commande »…]
	local nom=$1 stop=$2 sig=$3 cl=$4 bc=$5 cc=$6 v src h; shift 6
	for v in avant apres; do
		if [ $v = avant ]; then src=$AVANT; else src=$APRES; fi
		neuf; zchg_etat "$cl" "$bc" "$cc"
		for h; do echo "${h#*:}" > "$D/st/hook.${h%%:*}"; done
		zchg_copie "$src/kernel/beyond1lte/zchg-b1lte.sh"
		ZT_TERM_CON1=${TERM_CON1:-} ZT_STOP=$stop ZT_SIG=$sig ZT_SNAP="$D/run/zchg.arret $D/run/zchg.pid $D/run/zchg.attente" passe $v dash "$D/z.sh"
	done
	compare "$nom" "${ECART:-egal}"
}
# zbatt (2026-12-12) : /bin/zbatt, une lecture, sous SHELL ; ECART, TERM_CON1
# et PREP (commande jouée avant chaque passage) comme pour zchg_cas
zbatt_cas() {	# zbatt_cas NOM SHELL
	local nom=$1 sh=$2 v src
	for v in avant apres; do
		if [ $v = avant ]; then src=$AVANT; else src=$APRES; fi
		neuf; zchg_etat "" 0x00 0x00
		[ -n "${PREP:-}" ] && eval "$PREP"
		sed -e "s#/sys/bus#$D/sys/bus#; s#/run/#$D/run/#g" "$src/kernel/beyond1lte/zbatt.sh" > "$D/zb.sh"
		ZT_TERM_CON1=${TERM_CON1:-} ZT_SNAP= passe $v "$sh" "$D/zb.sh"
	done
	compare "$nom" "${ECART:-egal}"
}
echo "== zchg"
I=$D/st/i2c
zchg_cas zchg-dry-secteur 13 KILL "zboot.chg=dry" 0x83 0x71
zchg_cas zchg-reel-pc 37 KILL "zboot.chg=reel" 0x81 0x71
zchg_cas zchg-reel-debranche 40 KILL "zboot.chg=reel" 0x81 0x71 "8:echo 0x00 > $I/0x25_0x08" "20:echo 0x81 > $I/0x25_0x08"
zchg_cas zchg-reel-chaud 30 KILL "zboot.chg=reel" 0x81 0x71 "7:echo 1001 > $D/st/raw4" "19:echo 0x00 > $I/0x25_0x08" "20:echo 1828 > $D/st/raw4" "25:echo 0x81 > $I/0x25_0x08"
zchg_cas zchg-reel-term 16 TERM "zboot.chg=reel" 0x83 0x71
zchg_cas zchg-reel-ecriture-refusee 13 KILL "zboot.chg=reel" 0x81 0x71 "1:echo x > $I/echec_0x69_0xb9"
zchg_cas zchg-dry-vcell-noyau 13 KILL "zboot.chg=dry" 0x83 0x71 "1:mkdir -p $D/sys/class/power_supply/max170xx_battery; echo 3987500 > $D/sys/class/power_supply/max170xx_battery/voltage_now"
# Écart annoncé (2026-12-12, arrêt par TERM, test-chg-man O9 / N / Q5) : CON1
# de l'ADC lu vide (devmem tué par le TERM de groupe) dès le 2e tour. Avant :
# « $(( $(devmem …) | 1 )) » vide, erreur fatale de dash, zchg mort sans son
# piège (ni arrêt ni référence). Après : CON1 non écrit, verrou rendu, santé
# ntc, arrêt de condition, puis TERM : arrêt par le piège.
ECART=ecart zchg_cas zchg-reel-con1-vide 13 TERM "zboot.chg=reel" 0x81 0x71 "1:: > $D/st/mem/$((0x15c40000))"
# dry et TERM (2026-12-12, décision de x13alx) : TERM hors de la lecture de
# l'ADC, trace identique (mort par TERM comme avant) ; TERM pendant la lecture
# (verrou tenu), écart annoncé : avant, verrou de l'ADC laissé ; après, rendu.
zchg_cas zchg-dry-term 13 TERM "zboot.chg=dry" 0x83 0x71
TERM_CON1=1 ECART=ecart zchg_cas zchg-dry-term-lecture 99 TERM "zboot.chg=dry" 0x83 0x71
echo "== zbatt (/bin/zbatt)"
# lecture normale : trace, sortie et verrou identiques, sous dash et bash ;
# écarts annoncés : CON1 lu vide (avant : erreur fatale du sous-shell, adc
# vide ; après : CON1 non écrit, adc -1) et TERM pendant la lecture (avant :
# verrou laissé ; après : rendu, zbatt mort par TERM)
zbatt_cas zbatt-lecture-dash dash
zbatt_cas zbatt-lecture-bash bash
PREP=": > \$D/st/mem/$((0x15c40000))" ECART=ecart zbatt_cas zbatt-con1-vide dash
TERM_CON1=1 ECART=ecart zbatt_cas zbatt-term-lecture dash

# ===================================================================
# zgov-b1lte : 12 passes de /proc/stat rejouées (charge qui monte, reste,
# redescend), mode d'énergie, chaleur, fréquence voulue du G3D
zgov_stat() {	# 8 cœurs, cumul ; CH = charge en pour cent par passe
	mkdir -p "$D/stat" "$D/up"
	local p=0 c u i ch
	declare -A U I
	for ch in 5 10 95 95 60 30 10 5 5 80 40 5; do
		{
			echo "cpu  0 0 0 0 0 0 0 0 0 0"
			for c in 0 1 2 3 4 5 6 7; do
				u=$(( ${U[$c]:-0} + ch * (c + 1) / 8 )); i=$(( ${I[$c]:-0} + 100 - ch * (c + 1) / 8 ))
				U[$c]=$u I[$c]=$i
				echo "cpu$c $u 0 0 $i 0 0 0 0 0 0"
			done
		} > "$D/stat/$p"
		printf '%d.%02d 0.00\n' $((100 + p)) 0 > "$D/up/$p"
		p=$((p + 1))
	done
}
zgov_cas() {	# zgov_cas NOM [ecart] [HOOKS…] ; mode simulation sauf « on » posé par un hook 0
	local nom=$1 attendu=$2 v src h; shift 2
	for v in avant apres; do
		if [ $v = avant ]; then src=$AVANT; else src=$APRES; fi
		neuf; mkdir -p "$D/conf"; echo "console=tty0 quiet" > "$D/cmdline"; zgov_stat
		for h; do
			if [ "${h%%:*}" = 0 ]; then eval "${h#*:}"; else echo "${h#*:}" > "$D/st/hook.${h%%:*}"; fi
		done
		ZT_SNAP="$D/run/zgov-b1lte $D/run/zgov-b1lte.temps" ZV_CMDLINE=$D/cmdline ZV_CONF=$D/conf ZV_RUN=$D/run \
			ZV_STAT=$D/stat ZV_ZACPM=$T/bin/zacpm ZV_KMSG=$D/kmsg ZV_UPTIME=$D/up ZV_PAUSE=1 \
			passe $v bash "$src/devices/samsung-beyond1lte/overlay/usr/local/sbin/zgov-b1lte" run
	done
	compare "$nom" "$attendu"
}
echo "== zgov-b1lte"
R=$D/run
zgov_cas zgov-simulation egal
zgov_cas zgov-on-energie-chaleur-g3d egal "0:: > $D/conf/gov.on; echo on > $D/st/dvfsmode; echo 455 > $R/zgpu-b1lte.g3d" \
	"3:printf 'mode=economie\nmouvement=0\n' > $R/zenergie-b1lte" "5:: > $R/zthermal.hot" "7:rm -f $R/zthermal.hot; printf 'mode=performance\nmouvement=999999\n' > $R/zenergie-b1lte" \
	"9:echo 156 > $R/zgpu-b1lte.g3d"
zgov_cas zgov-cmdline-off egal "0:echo 'console=tty0 zboot.gov=off' > $D/cmdline"
zgov_cas zgov-cmdline-on-mot egal "0:echo 'zboot.gov=on.x zboot.gov=onx' > $D/cmdline"
zgov_cas zgov-arret-en-route egal "4:: > $D/conf/gov.off"
zgov_cas zgov-g3d-illisible ecart "0:echo abc > $R/zgpu-b1lte.g3d"

# ===================================================================
# zbatt-pub : jauge par I2C, puis par le noyau ; câble débranché et rebranché
zbatt_cas() {	# zbatt_cas NOM noyau|i2c STOP [HOOKS…]
	local nom=$1 src_fg=$2 stop=$3 v src h; shift 3
	for v in avant apres; do
		if [ $v = avant ]; then src=$AVANT; else src=$APRES; fi
		neuf; mkdir -p "$D/sys/bus/platform/devices/15d60000.i2c/i2c-7" "$D/zbatt"
		echo "0xc9 0x0c" > "$I/0x36_0x18_r2"; echo "0x00 0x5c" > "$I/0x36_0x06_r2"
		echo "0x9a 0xc8" > "$I/0x36_0x09_r2"; echo "0x30 0x01" > "$I/0x36_0x0a_r2"
		echo 0x60 > "$I/0x69_0xb3"; echo 0x01 > "$I/0x69_0xb4"
		if [ "$src_fg" = noyau ]; then
			local P=$D/sys/class/power_supply/max170xx_battery
			mkdir -p "$P"; echo 92 > "$P/capacity"; echo 4012000 > "$P/voltage_now"; echo -150000 > "$P/current_now"; echo 3273000 > "$P/charge_full_design"
		fi
		for h; do echo "${h#*:}" > "$D/st/hook.${h%%:*}"; done
		ZT_STOP=$stop ZT_SNAP="$D/zbatt $D/zbatt/capacity $D/zbatt/voltage_now $D/zbatt/current_now $D/zbatt/online $D/zbatt/status" \
			ZB_SYS=$D/sys ZBATT_DIR=$D/zbatt passe $v dash "$src/devices/samsung-beyond1lte/overlay/usr/local/bin/zbatt-pub"
	done
	compare "$nom"
}
echo "== zbatt-pub"
zbatt_cas zbatt-i2c-cable i2c 34 "4:echo 0x00 > $I/0x69_0xb3" "16:echo 0x60 > $I/0x69_0xb3; echo 0x04 > $I/0x69_0xb4" "25:echo 0x00 0x02 > $I/0x36_0x06_r2" "28:echo x > $I/echec_0x69_0xb3"
zbatt_cas zbatt-noyau noyau 24 "5:echo 91 > $D/sys/class/power_supply/max170xx_battery/capacity" "8:echo abc > $D/sys/class/power_supply/max170xx_battery/current_now" "12:rm $D/sys/class/power_supply/max170xx_battery/voltage_now"

# ===================================================================
# zthermal : TOP et SUB à 42 °C (passe de 2 s), puis 55 °C (passe de 1 s),
# puis 42 ; calibration c25 = 50, c85 = 110, sans le bit « two »
tmu() {	# tmu DEGRÉS_TOP DEGRÉS_SUB : les mots de codes des deux blocs
	local o c
	c=$((50 + $1 - 25)); for o in 0x84 0x88 0x8c 0x90 0x94 0x98; do echo $((c | c << 16)) > "$D/st/mem/$((0x10090000 + o))"; done
	c=$((50 + $2 - 25)); for o in 0x84 0x88 0x8c 0x90 0x94; do echo $((c | c << 16)) > "$D/st/mem/$((0x100A0000 + o))"; done
}
tmu_calib() {
	local s
	for s in 0 1 2 3 4 5 6 7 8 9 10; do echo $((50 | 110 << 9)) > "$D/st/mem/$((0x10090000 + 4 * s))"; echo $((50 | 110 << 9)) > "$D/st/mem/$((0x100A0000 + 4 * s))"; done
	echo 7 > "$D/st/mem/$((0x10022048))"; echo 7 > "$D/st/mem/$((0x1002204c))"
}
echo "== zthermal"
for v in avant apres; do
	if [ $v = avant ]; then src=$AVANT; else src=$APRES; fi
	neuf; tmu_calib; tmu 42 41
	echo "tmu 55 58" > "$D/st/hook.4"; echo "tmu 42 66" > "$D/st/hook.8"; echo "tmu 40 40" > "$D/st/hook.11"
	# le hook est lu par le faux sleep, un sh : tmu doit y exister
	sed -i "1a tmu() { local o c; c=\$((50 + \$1 - 25)); for o in 0x84 0x88 0x8c 0x90 0x94 0x98; do echo \$((c | c << 16)) > \"$D/st/mem/\$((0x10090000 + o))\"; done; c=\$((50 + \$2 - 25)); for o in 0x84 0x88 0x8c 0x90 0x94; do echo \$((c | c << 16)) > \"$D/st/mem/\$((0x100A0000 + o))\"; done; }" "$T/bin/fake"
	sed -e "s#/run/#$D/run/#g; s#> /dev/kmsg#>> $D/kmsg#; s#/proc/sysrq-trigger#$D/sysrq#" "$src/kernel/beyond1lte/zthermal.sh" > "$D/zt.sh"
	ZT_STOP=14 ZT_SNAP="$D/run/zthermal.hot" passe $v dash "$D/zt.sh"
	sed -i '2d' "$T/bin/fake"
done
compare zthermal-42-55-42

# ===================================================================
# zgpu-b1lte veille : G3D à 50, 70 (palier chaud, 156 MHz), 58 (retour), 81
echo "== zgpu-b1lte"
for v in avant apres; do
	if [ $v = avant ]; then src=$AVANT; else src=$APRES; fi
	neuf; tmu_calib; tmu 40 50; mkdir -p "$D/conf"; echo "console=tty0" > "$D/cmdline"
	sed -i "1a tmu() { local o c; c=\$((50 + \$1 - 25)); for o in 0x84 0x88 0x8c 0x90 0x94 0x98; do echo \$((c | c << 16)) > \"$D/st/mem/\$((0x10090000 + o))\"; done; c=\$((50 + \$2 - 25)); for o in 0x84 0x88 0x8c 0x90 0x94; do echo \$((c | c << 16)) > \"$D/st/mem/\$((0x100A0000 + o))\"; done; }" "$T/bin/fake"
	echo "tmu 40 70" > "$D/st/hook.3"; echo "tmu 40 58" > "$D/st/hook.6"; echo "tmu 40 81" > "$D/st/hook.8"; echo "tmu 40 50" > "$D/st/hook.9"
	O=$src/devices/samsung-beyond1lte/overlay
	ZT_SNAP="$D/run/zgpu-b1lte.g3d" ZG_CMDLINE=$D/cmdline ZG_CONF=$D/conf ZG_RUN=$D/run ZG_ETAT=$D/etat ZG_SYS=$D/sys \
		ZG_KMSG=$D/kmsg ZG_DEVMEM=$T/bin/devmem ZG_TOURS=11 ZG_LIB=$O/usr/local/lib/ztos/zgarde-b1lte \
		passe $v bash "$O/usr/local/sbin/zgpu-b1lte" veille
	sed -i '2d' "$T/bin/fake"
done
compare zgpu-veille-50-70-58-81

# ===================================================================
# zlowbatt veille : bas sans chargeur, chargeur branché, de nouveau bas
# jusqu'à l'extinction ; puis valeurs vieilles et illisibles
zlow_cas() {	# zlow_cas NOM STOP [HOOKS…]
	local nom=$1 stop=$2 v src h; shift 2
	for v in avant apres; do
		if [ $v = avant ]; then src=$AVANT; else src=$APRES; fi
		neuf; mkdir -p "$D/zbatt"; echo 3 > "$D/zbatt/capacity"; echo 0 > "$D/zbatt/online"
		for h; do echo "${h#*:}" > "$D/st/hook.${h%%:*}"; done
		ZT_STOP=$stop ZT_SNAP= ZBATT_DIR=$D/zbatt ZL_ARRET=$T/bin/poweroff ZL_CTL="$D/ctl/*" ZL_KMSG=$D/kmsg \
			passe $v dash "$src/devices/samsung-beyond1lte/overlay/usr/local/bin/zlowbatt" veille
	done
	compare "$nom"
}
echo "== zlowbatt"
zlow_cas zlowbatt-bas-chargeur-bas 20 "2:echo 1 > $D/zbatt/online" "4:echo 0 > $D/zbatt/online"
zlow_cas zlowbatt-vieux-illisible 8 "0:" "1:touch -d '-5 minutes' $D/zbatt/capacity" "3:echo x3 > $D/zbatt/capacity" "5:printf '4' > $D/zbatt/capacity; echo 0 > $D/zbatt/online"

# ===================================================================
# zwifi-signal : signal 80, 40, inconnu, puis lien coupé ; droits du dossier
# et du fichier notés à chaque passage
echo "== zwifi-signal"
for v in avant apres; do
	if [ $v = avant ]; then src=$AVANT; else src=$APRES; fi
	neuf; mkdir -p "$D/sys/class/net/wlan0"; echo 1 > "$D/sys/class/net/wlan0/carrier"
	printf ' :45\n*:80\n :20\n' > "$D/st/nmcli"
	echo "printf '*:40\n' > $D/st/nmcli" > "$D/st/hook.2"; echo ": > $D/st/nmcli" > "$D/st/hook.3"
	echo "echo 0 > $D/sys/class/net/wlan0/carrier" > "$D/st/hook.4"; echo "rm -rf $D/run/zwifi-signal; echo 1 > $D/sys/class/net/wlan0/carrier; printf '*:55\n' > $D/st/nmcli" > "$D/st/hook.5"
	ZT_STOP=7 ZT_SNAP="$D/run/zwifi-signal $D/run/zwifi-signal/status" ZS_NMCLI=$T/bin/nmcli ZS_SYS=$D/sys ZS_RUN=$D/run/zwifi-signal \
		passe $v bash "$src/devices/samsung-beyond1lte/overlay/usr/local/sbin/zwifi-signal"
done
compare zwifi-80-40-inconnu-coupe

echo "== $ok OK, $ko KO"
[ "$ko" -eq 0 ]

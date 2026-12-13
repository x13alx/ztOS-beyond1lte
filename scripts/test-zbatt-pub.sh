#!/bin/bash
# test-zbatt-pub : zbatt-pub (devices/samsung-beyond1lte/overlay/usr/local/bin)
# en SIMULATION sur le PC, sans root et sans téléphone. Écrit pour ztOS
# beyond1lte, 2026-11-22 (lot E, étape 2).
#
# De faux i2ctransfer et i2cget, en tête du PATH, répondent à partir d'une
# table de registres et notent chaque appel ; de faux i2cset et devmem notent
# l'appel et échouent (tout appel = KO). Un faux sysfs donne le bus i2c-7.
# Le script tourne sous dash et sous bash appelé « sh » (le /bin/sh de
# l'image), avec --once (un tour), puis en boucle.
#
# Vérifie : les conversions (valeurs relevées sous ztOS, décharge, 16 codes
# CHG_DTLS, CHGIN_DTLS, limites), l'effacement sur lecture ratée (rien de
# périmé), DesignCap (message, non bloquant), le bus absent (rien publié,
# nouvel essai), la liste blanche (lire16 et lire8 refusent tout le reste,
# sans aucun appel I2C), chaque appel noté parmi les 6 formes permises, zéro
# i2cset ou devmem, aucun .tmp laissé ; puis sh -n, shellcheck -s sh,
# systemd-analyze verify ; enfin le rendu de bout en bout : le /run/zbatt
# produit, passé à scripts/test-ztmetro-patches.sh --zbatt-seul (ZBATT_RUN ;
# depuis le 2026-11-26 : les mêmes rendus *-zbattpub, sans le reste de la série).
#
# Complété le 2026-12-06 (version corrective de la 0.5, interface-051) : le
# câble relu chaque seconde entre deux tours (CHGIN_DTLS seul) ; branché ou
# débranché, un tour complet aussitôt ; la jauge seule attend son tour.
#
# Usage : scripts/test-zbatt-pub.sh [--sans-rendu]
# Variables : ROOTFS (racine arm64 de l'image, défaut ~/src/b1-image/root).
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
S=$SRC/devices/samsung-beyond1lte/overlay/usr/local/bin/zbatt-pub
U=$SRC/devices/samsung-beyond1lte/overlay/etc/systemd/system/zbatt-pub.service
ROOTFS=${ROOTFS:-$HOME/src/b1-image/root}
RENDU=1
[ "${1:-}" = --sans-rendu ] && RENDU=0
T=$(mktemp -d); trap 'jobs -p | xargs -r kill 2>/dev/null || :; rm -rf "${T:?}"' EXIT

ok=0 ko=0
pass() { echo "OK  $*"; ok=$((ok + 1)); }
fail() { echo "KO  $*"; ko=$((ko + 1)); }
[ "$(id -u)" != 0 ] || { echo "à lancer SANS root"; exit 1; }
[ -s "$S" ] && [ -s "$U" ] || { echo "zbatt-pub ou son unité absent"; exit 1; }

# --- faux outils ---
mkdir -p "$T/bin" "$T/regs" "$T/sys/bus/platform/devices/15d60000.i2c/i2c-7"
cat > "$T/bin/i2ctransfer" <<'EOF'
#!/bin/sh
echo "i2ctransfer $*" >> "$ZB_LOG"
[ $# -eq 5 ] && [ "$1" = -y ] && [ "$5" = r2 ] || exit 1
case $3 in w1@*) a=${3#w1@} ;; *) exit 1 ;; esac
[ -r "$ZB_REGS/$a-$4" ] || exit 1
v=$(cat "$ZB_REGS/$a-$4")
[ -e "$ZB_REGS/mal" ] && { echo "0x12"; exit 0; }	# réponse tronquée
printf '0x%02x 0x%02x\n' $((v & 255)) $(((v >> 8) & 255))
EOF
cat > "$T/bin/i2cget" <<'EOF'
#!/bin/sh
echo "i2cget $*" >> "$ZB_LOG"
[ $# -eq 4 ] && [ "$1" = -y ] || exit 1
[ -r "$ZB_REGS/$3-$4" ] || exit 1
printf '0x%02x\n' $(($(cat "$ZB_REGS/$3-$4") & 255))
EOF
for x in i2cset devmem; do
	# shellcheck disable=SC2016 # le texte du faux outil, développé par lui
	printf '#!/bin/sh\necho "INTERDIT %s $*" >> "$ZB_LOG"\nexit 1\n' "$x" > "$T/bin/$x"
done
chmod 755 "$T/bin"/*
: > "$T/log"
export ZB_LOG=$T/log ZB_REGS=$T/regs ZB_SYS=$T/sys ZBATT_DIR=$T/run/zbatt

# regs SOC VCELL CURRENT DESIGNCAP D0 D1 : la table ; « - » : registre illisible
regs() {
	local n v
	n=0
	for v in "$@"; do
		f=("0x36-0x06" "0x36-0x09" "0x36-0x0a" "0x36-0x18" "0x69-0xb3" "0x69-0xb4")
		if [ "$v" = - ]; then rm -f "$T/regs/${f[$n]}"; else echo "$v" > "$T/regs/${f[$n]}"; fi
		n=$((n + 1))
	done
}
un_tour() { PATH=$T/bin:$PATH $SH "$S" --once > "$T/out" 2>&1; }
val() { if [ -e "$ZBATT_DIR/$1" ]; then cat "$ZBATT_DIR/$1"; else echo ABSENT; fi; }
attend() {	# attend DESCRIPTION capacity voltage_now current_now online status
	local d=$1 got want
	shift
	got="$(val capacity)|$(val voltage_now)|$(val current_now)|$(val online)|$(val status)"
	want="$1|$2|$3|$4|$5"
	if [ "$got" = "$want" ]; then pass "[$SHN] $d : $got"; else fail "[$SHN] $d : $got (attendu $want)"; fi
}
attend_un() {	# attend_un DESCRIPTION FICHIER VALEUR
	local got
	got=$(val "$2")
	if [ "$got" = "$3" ]; then pass "[$SHN] $1 : $2 = $got"; else fail "[$SHN] $1 : $2 = $got (attendu $3)"; fi
}
sortie() {	# sortie oui|non DESCRIPTION MOTIF : le motif dans la sortie du script
	local a=$1 d=$2 r=non
	grep -qF -- "$3" "$T/out" && r=oui
	if [ "$r" = "$a" ]; then pass "[$SHN] $d"; else fail "[$SHN] $d (« $3 » : $r)"; sed 's/^/    /' "$T/out"; fi
}

cas() {
	rm -rf "$ZBATT_DIR"
	echo "== conversions, sous $SHN"
	# relevé sous ztOS (console-b1-ztos.log l.42-44) : 100 %, 4332 mV, +67 mA,
	# entrée valide, pleine (CHG_DTLS 3, BAT_DTLS 3)
	regs 0x6400 0xd89a 214 0x0cc9 0x60 0x33; un_tour
	attend "relevé du 2026-11-22 (100 %, 4332 mV, +67 mA, pleine)" 100 4332031 66875 1 Full
	sortie non "DesignCap 0x0cc9 : aucun message" DesignCap
	sortie oui "journal : bus et période" "bus i2c-7, lecture toutes les 10 s"
	regs 0x2a80 0xbe00 0xfc00 0x0cc9 0x00 0x01; un_tour
	attend "décharge : 42,5 %, 3800 mV, -320 mA, câble absent (CHG_DTLS 1 ignoré)" 42 3800000 -320000 0 Discharging
	regs 0x6400 0xd89a 0x7fff 0x0cc9 0x60 0x33; un_tour
	attend_un "courant maximal positif" current_now 10239687
	regs 0x6400 0xd89a 0x8000 0x0cc9 0x60 0x33; un_tour
	attend_un "courant maximal négatif" current_now -10240000
	echo "== CHG_DTLS (0xb4, bits 3:0), entrée valide, sous $SHN"
	local d e
	for d in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
		case $d in
		0 | 1 | 2) e=Charging ;; 3 | 4) e=Full ;; 5 | 6 | 7) e="Not charging" ;;
		8 | 10 | 11) e=Discharging ;; *) e=ABSENT ;;
		esac
		regs 0x6400 0xd89a 214 0x0cc9 0x60 $((0x70 | d)); un_tour
		attend_un "CHG_DTLS $d (BAT_DTLS 7 autour)" status "$e"
	done
	echo "== CHGIN_DTLS (0xb3, bits 6:5), sous $SHN"
	for d in 0x00:0 0x20:0 0x40:0 0x60:1 0x9f:0 0xff:1; do
		regs 0x6400 0xd89a 214 0x0cc9 "${d%:*}" 0x01; un_tour
		attend_un "DETAILS_00 ${d%:*}" online "${d#*:}"
	done
	echo "== limites, sous $SHN"
	regs 0x6500 0xd89a 214 0x0cc9 0x60 0x01; un_tour
	attend_un "RepSOC 101 % : inconnu" capacity ABSENT
	regs 0x64ff 0xd89a 214 0x0cc9 0x60 0x01; un_tour
	attend_un "RepSOC 100,99 % : 100" capacity 100
	regs 0x0000 0x0000 214 0x0cc9 0x60 0x01; un_tour
	attend "RepSOC 0 % gardé, VCELL 0 : tension inconnue" 0 ABSENT 66875 1 Charging
	regs 0x6400 0xffff 214 0x0cc9 0x60 0x01; un_tour
	attend_un "VCELL 0xffff (5119 mV) : inconnue" voltage_now ABSENT
	regs 0x6400 32000 214 0x0cc9 0x60 0x01; un_tour
	attend_un "VCELL 2500 mV : gardée" voltage_now 2500000
	regs 0x6400 31999 214 0x0cc9 0x60 0x01; un_tour
	attend_un "VCELL 2499 mV : inconnue" voltage_now ABSENT
	regs 0x6400 57600 214 0x0cc9 0x60 0x01; un_tour
	attend_un "VCELL 4500 mV : gardée" voltage_now 4500000
	regs 0x6400 57613 214 0x0cc9 0x60 0x01; un_tour
	attend_un "VCELL 4501 mV : inconnue" voltage_now ABSENT
	echo "== lectures ratées : rien de périmé, sous $SHN"
	regs 0x6400 0xd89a 214 0x0cc9 0x60 0x33; un_tour
	attend "tout lisible" 100 4332031 66875 1 Full
	regs 0x6400 - 214 0x0cc9 0x60 0x33; un_tour
	attend "VCELL illisible : voltage_now effacé, le reste gardé" 100 ABSENT 66875 1 Full
	regs 0x6400 0xd89a 214 0x0cc9 - 0x33; un_tour
	attend "DETAILS_00 illisible : online et status effacés" 100 4332031 66875 ABSENT ABSENT
	regs 0x6400 0xd89a 214 0x0cc9 0x60 -; un_tour
	attend "DETAILS_01 illisible, entrée valide : status effacé" 100 4332031 66875 1 ABSENT
	regs 0x6400 0xd89a 214 0x0cc9 0x00 -; un_tour
	attend "DETAILS_01 illisible, câble absent : Discharging" 100 4332031 66875 0 Discharging
	regs - - - 0x0cc9 - -; un_tour
	attend "tout illisible : rien" ABSENT ABSENT ABSENT ABSENT ABSENT
	sortie oui "journal : « rien (lectures ratées) »" "publié : rien (lectures ratées)"
	regs 0x6400 0xd89a 214 0x0cc9 0x60 0x33; touch "$T/regs/mal"; un_tour; rm "$T/regs/mal"
	attend "réponse I2C tronquée (un seul octet) : jauge inconnue" ABSENT ABSENT ABSENT 1 Full
	echo "== DesignCap, sous $SHN"
	regs 0x6400 0xd89a 214 0x0d48 0x60 0x33; un_tour
	sortie oui "DesignCap 0x0d48 : message" "DesignCap 3400 mAh, attendu 3273 (0x0cc9)"
	attend "DesignCap 0x0d48 : publication quand même" 100 4332031 66875 1 Full
	regs 0x6400 0xd89a 214 - 0x60 0x33; un_tour
	sortie oui "DesignCap illisible : message" "DesignCap illisible : publication quand même"
	attend "DesignCap illisible : publication quand même" 100 4332031 66875 1 Full
	echo "== bus absent, sous $SHN"
	regs 0x6400 0xd89a 214 0x0cc9 0x60 0x33
	rmdir "$ZB_SYS/bus/platform/devices/15d60000.i2c/i2c-7"
	local avant
	avant=$(wc -l < "$ZB_LOG")
	un_tour
	attend "bus absent : tout effacé" ABSENT ABSENT ABSENT ABSENT ABSENT
	sortie oui "bus absent : message" "pas de bus I2C pour 15d60000.i2c : rien de publié, nouvel essai dans 60 s"
	if [ "$(wc -l < "$ZB_LOG")" = "$avant" ]; then pass "[$SHN] bus absent : aucun appel I2C"; else fail "[$SHN] bus absent : appels I2C"; fi
	mkdir "$ZB_SYS/bus/platform/devices/15d60000.i2c/i2c-7"
	echo "== liste blanche, sous $SHN"
	local a
	for a in "lire16 0x36 0x00" "lire16 0x36 0x35" "lire16 0x36 0x08" "lire16 0x69 0x06" "lire16 0x25 0x06" \
		"lire8 0x69 0xb0" "lire8 0x69 0xb2" "lire8 0x69 0xbd" "lire8 0x25 0x08" "lire8 0x36 0x06" "lire8 0x69 0xB3"; do
		avant=$(wc -l < "$ZB_LOG")
		# shellcheck disable=SC2016 # $1 et $2 : ceux du sh -c
		if ZBATT_PUB_LIB=1 PATH=$T/bin:$PATH $SH -c '. "$1"; BUS=7; '"$a"' > /dev/null; echo "rc=$?"' _ "$S" > "$T/out" 2>&1 &&
			grep -qx 'rc=1' "$T/out" && grep -q 'refusée (hors liste)' "$T/out" && [ "$(wc -l < "$ZB_LOG")" = "$avant" ]; then
			pass "[$SHN] $a : refusée, sans appel I2C"
		else
			fail "[$SHN] $a : pas refusée"; sed 's/^/    /' "$T/out"
		fi
	done
	echo "== en boucle (période 1 s), sous $SHN"
	rm -rf "$ZBATT_DIR"
	regs 0x6400 0xd89a 214 0x0cc9 0x60 0x33
	ZB_PERIODE=1 PATH=$T/bin:$PATH $SH "$S" > "$T/out" 2>&1 &
	local p=$! k=0
	until [ "$(val capacity)" = 100 ] || [ $k -ge 50 ]; do sleep 0.1; k=$((k + 1)); done
	regs 0x3200 0xd89a 214 0x0cc9 0x60 0x01
	k=0
	until [ "$(val capacity)" = 50 ] || [ $k -ge 50 ]; do sleep 0.1; k=$((k + 1)); done
	sleep 1.2
	kill "$p"; wait "$p" 2>/dev/null || true
	attend "boucle : valeurs suivies (100 puis 50 %, Charging)" 50 4332031 66875 1 Charging
	if [ "$(grep -c 'publié :' "$T/out")" = 1 ]; then pass "[$SHN] boucle : un seul message « publié » (rien de nouveau ensuite)"
	else fail "[$SHN] boucle : messages « publié » répétés"; sed 's/^/    /' "$T/out"; fi
	echo "== le câble entre deux tours (tour toutes les 60 s, câble chaque seconde), sous $SHN"
	rm -rf "$ZBATT_DIR"
	regs 0x6400 0xd89a 214 0x0cc9 0x60 0x33
	ZB_PERIODE=60 PATH=$T/bin:$PATH $SH "$S" > "$T/out" 2>&1 &
	p=$! k=0
	until [ "$(val online)" = 1 ] || [ $k -ge 50 ]; do sleep 0.1; k=$((k + 1)); done
	attend "câble : premier tour (branché, pleine)" 100 4332031 66875 1 Full
	sortie oui "journal : câble chaque seconde" "câble toutes les 1 s"
	# débranché, et la jauge bouge aussi : le tour fait tout de suite la publie
	regs 0x5000 0xbe00 0xfc00 0x0cc9 0x00 0x01
	k=0
	until [ "$(val online)" = 0 ] || [ $k -ge 30 ]; do sleep 0.1; k=$((k + 1)); done
	if [ $k -lt 30 ]; then pass "[$SHN] câble débranché vu en $((k * 100)) ms (au plus 3 s), pas au tour de 60 s"
	else fail "[$SHN] câble débranché pas vu en 3 s"; fi
	attend "câble débranché : tour complet aussitôt" 80 3800000 -320000 0 Discharging
	regs 0x5000 0xbe00 0xfc00 0x0cc9 0x60 0x01
	k=0
	until [ "$(val online)" = 1 ] || [ $k -ge 30 ]; do sleep 0.1; k=$((k + 1)); done
	if [ $k -lt 30 ]; then pass "[$SHN] câble rebranché vu en $((k * 100)) ms (au plus 3 s)"
	else fail "[$SHN] câble rebranché pas vu en 3 s"; fi
	attend_un "câble rebranché : status relu" status Charging
	# la jauge seule change, pas le câble : rien avant le tour suivant
	regs 0x3200 0xbe00 0xfc00 0x0cc9 0x60 0x01
	sleep 2.5
	attend_un "jauge seule changée : attendue au tour de 60 s, pas avant" capacity 80
	kill "$p"; wait "$p" 2>/dev/null || true
	echo "== bus absent puis présent (attente 1 s), sous $SHN"
	rm -rf "$ZBATT_DIR"
	rmdir "$ZB_SYS/bus/platform/devices/15d60000.i2c/i2c-7"
	ZB_ATTENTE=1 PATH=$T/bin:$PATH $SH "$S" > "$T/out" 2>&1 &
	p=$!
	sleep 1.5
	attend_un "bus absent au démarrage : rien" capacity ABSENT
	mkdir "$ZB_SYS/bus/platform/devices/15d60000.i2c/i2c-7"
	k=0
	until [ "$(val capacity)" = 50 ] || [ $k -ge 50 ]; do sleep 0.1; k=$((k + 1)); done
	kill "$p"; wait "$p" 2>/dev/null || true
	attend_un "bus revenu : publié au nouvel essai" capacity 50
	if [ -z "$(find "$ZBATT_DIR" -name '.*.tmp')" ]; then pass "[$SHN] aucun .tmp laissé"; else fail "[$SHN] .tmp laissés"; fi
	cas_noyau
}

# fps CAPACITY VOLTAGE_NOW CURRENT_NOW CHARGE_FULL_DESIGN : le faux
# power_supply du noyau (marche 2 de la 0.5.2) ; « - » : attribut absent
fps() {
	local n=0 v f=(capacity voltage_now current_now charge_full_design)
	mkdir -p "$PS"
	for v in "$@"; do
		if [ "$v" = - ]; then rm -f "$PS/${f[$n]}"; else echo "$v" > "$PS/${f[$n]}"; fi
		n=$((n + 1))
	done
}
# cas_noyau : la jauge tenue par le noyau (BOOT MAX77705=1) : lue dans
# power_supply, plus jamais par I2C ; le chargeur (0x69) toujours par I2C
cas_noyau() {
	PS=$ZB_SYS/class/power_supply/max170xx_battery
	echo "== jauge tenue par le noyau (power_supply max170xx_battery), sous $SHN"
	rm -rf "$ZBATT_DIR"
	# registres I2C de la jauge volontairement FAUX : ils ne doivent pas servir
	regs 0x0100 0x0000 0 0x0001 0x60 0x33
	fps 100 4332031 66875 3273000
	local avant
	avant=$(wc -l < "$ZB_LOG")
	un_tour
	attend "noyau : mêmes valeurs que par I2C (relevé du 2026-11-22)" 100 4332031 66875 1 Full
	sortie oui "noyau : source dite au journal" "jauge lue par le noyau ("
	sortie non "noyau : DesignCap 3273000 µAh, aucun message" DesignCap
	if sed -n "$((avant + 1)),\$p" "$ZB_LOG" | grep -q '0x36'; then fail "[$SHN] noyau : la jauge encore lue par I2C"
	else pass "[$SHN] noyau : aucune lecture I2C de la jauge (0x36)"; fi
	if sed -n "$((avant + 1)),\$p" "$ZB_LOG" | grep -q 'i2cget -y 7 0x69 0xb3'; then pass "[$SHN] noyau : le chargeur (0x69) toujours lu par I2C"
	else fail "[$SHN] noyau : chargeur pas lu"; fi
	fps 42 3800000 -320000 3273000; regs 0x0100 0x0000 0 0x0001 0x00 0x01; un_tour
	attend "noyau : décharge, courant négatif" 42 3800000 -320000 0 Discharging
	fps 101 2499999 abc 3400000; regs 0x0100 0x0000 0 0x0001 0x60 0x33; un_tour
	attend "noyau : capacity 101, 2499 mV, courant illisible : inconnus" ABSENT ABSENT ABSENT 1 Full
	sortie oui "noyau : DesignCap 3400 mAh, message" "DesignCap 3400 mAh (noyau), attendu 3273"
	fps 0 4500999 -0 -; un_tour
	attend "noyau : 0 % gardé, 4500 mV gardé, « -0 » refusé" 0 4500999 ABSENT 1 Full
	sortie oui "noyau : charge_full_design absent, message" "DesignCap illisible (noyau)"
	fps 050 4501000 1-2 3273000; un_tour
	attend "noyau : zéro de tête refusé, 4501 mV inconnu, « 1-2 » refusé" ABSENT ABSENT ABSENT 1 Full
	fps - - - -; un_tour
	attend "noyau : attributs absents : jauge inconnue, câble lu" ABSENT ABSENT ABSENT 1 Full
	rm -rf "${PS:?}"
	regs 0x6400 0xd89a 214 0x0cc9 0x60 0x33; un_tour
	attend "noyau parti (BOOT sans la marche 2) : retour aux lectures I2C" 100 4332031 66875 1 Full
	sortie oui "sans noyau : source dite au journal" "jauge lue par I2C (0x36)"
}

# bash appelé « sh » : le /bin/sh de l'image (Arch : /usr/bin/sh -> bash), en
# mode POSIX ; dash : un sh strict. Pas busybox sh : ses applets passent avant
# le PATH (i2cget, i2ctransfer), les faux outils ne seraient jamais appelés.
mkdir -p "$T/shbin"
ln -s "$(command -v bash)" "$T/shbin/sh"
for SHN in dash "bash (sh)"; do
	case $SHN in dash) SH=dash ;; *) SH=$T/shbin/sh ;; esac
	cas
done

echo "== accès I2C notés ($(wc -l < "$ZB_LOG") appels)"
grep -vE '^(i2ctransfer -y 7 w1@0x36 0x(06|09|0a|18) r2|i2cget -y 7 0x69 0xb[34])$' "$ZB_LOG" > "$T/hors" || true
if [ -s "$T/hors" ]; then fail "appels hors des 6 formes permises :"; sed 's/^/    /' "$T/hors"
else pass "chaque appel est l'une des 6 lectures permises"; fi
sort "$ZB_LOG" | uniq -c | sed 's/^/    /'
if grep -q INTERDIT "$ZB_LOG"; then fail "i2cset ou devmem appelé"; else pass "aucun i2cset, aucun devmem"; fi

echo "== forme"
if sh -n "$S"; then pass "sh -n"; else fail "sh -n"; fi
if "$T/shbin/sh" -n "$S"; then pass "bash (sh) -n"; else fail "bash (sh) -n"; fi
if [ "$(readlink "$ROOTFS/usr/bin/sh" 2>/dev/null)" = bash ]; then pass "/bin/sh de l'image = bash (le shell essayé)"
else fail "/bin/sh de l'image n'est pas bash : $(readlink "$ROOTFS/usr/bin/sh" 2>/dev/null)"; fi
D=$T/sc
mkdir -p "$D"
if (cd "$D" && apt-get download shellcheck libnuma1 > /dev/null 2>&1 && for f in *.deb; do dpkg-deb -x "$f" x; done); then
	if LD_LIBRARY_PATH=$D/x/usr/lib/x86_64-linux-gnu "$D/x/usr/bin/shellcheck" -s sh "$S"; then pass "shellcheck -s sh : aucune remarque"
	else fail "shellcheck -s sh"; fi
else
	echo "SAUTÉ shellcheck (téléchargement impossible)"
fi
if command -v systemd-analyze > /dev/null; then
	V=$T/vroot
	mkdir -p "$V/etc/systemd/system" "$V/usr/local/bin" "$V/usr/local/sbin" "$V/usr/lib/systemd"
	# les unités de base de systemd (sysinit.target…), celles du PC
	cp -a /usr/lib/systemd/system "$V/usr/lib/systemd/"
	install -m644 "$U" "$SRC/devices/samsung-beyond1lte/overlay/etc/systemd/system/zboot-guards.service" "$V/etc/systemd/system/"
	install -m755 "$S" "$V/usr/local/bin/zbatt-pub"
	install -m755 "$SRC/devices/samsung-beyond1lte/overlay/usr/local/sbin/zboot-guards" "$V/usr/local/sbin/"
	if systemd-analyze verify --root="$V" zbatt-pub.service > "$T/verify" 2>&1 && ! grep -q . "$T/verify"; then
		pass "systemd-analyze verify : aucune remarque"
	else
		fail "systemd-analyze verify :"; sed 's/^/    /' "$T/verify"
	fi
else
	echo "SAUTÉ systemd-analyze (absent)"
fi

if [ "$RENDU" = 1 ]; then
	echo "== de bout en bout : /run/zbatt produit -> ztMETRO (test-ztmetro-patches.sh --zbatt-seul)"
	SH=dash SHN=dash
	rm -rf "$ZBATT_DIR"
	regs 0x2a80 0xbe00 0xfc00 0x0cc9 0x00 0x01; un_tour
	attend "/run/zbatt du rendu (42 %, décharge)" 42 3800000 -320000 0 Discharging
	for f in "$ZBATT_DIR"/*; do echo "    ${f##*/} = $(cat "$f")"; done
	if ZBATT_RUN=$ZBATT_DIR bash "$SRC/scripts/test-ztmetro-patches.sh" --zbatt-seul > "$T/ztm" 2>&1; then
		pass "test-ztmetro-patches.sh --zbatt-seul : $(tail -n 1 "$T/ztm")"
	else
		fail "test-ztmetro-patches.sh --zbatt-seul"; grep -E '^KO|rror' "$T/ztm" | sed 's/^/    /'
	fi
	grep -E 'zbattpub' "$T/ztm" | sed 's/^/    /'
fi
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]

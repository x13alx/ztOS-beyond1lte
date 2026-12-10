#!/bin/bash
# test-zlowbatt : zlowbatt (devices/samsung-beyond1lte/overlay/usr/local/bin)
# en SIMULATION sur le PC, sans root et sans téléphone. Écrit pour ztOS
# beyond1lte, 2026-11-23 (lot G).
#
# Un faux /run/zbatt (capacity, online), un faux « sleep » en tête du PATH qui
# fait avancer un scénario (une ligne par appel : « CAP ONLINE », « - » pour
# effacer les fichiers, « = » pour n'y rien changer ; scénario fini : le
# script est arrêté), une fausse commande d'extinction (ZL_ARRET : note
# POWEROFF), un faux /dev/kmsg, une vraie FIFO ztmetro.ctl lue en tâche de
# fond (les notifications reçues). De faux i2cget, i2cset, i2ctransfer et
# devmem notent tout appel (= KO).
#
# Vérifie : demarrage (bas sans chargeur -> extinction ; chargeur, seuil,
# fichiers absents, vieux, illisibles -> rien) ; veille (extinction après
# ZL_TOURS lectures basses, un seul avertissement par descente, compte remis
# à zéro par le chargeur ou la remontée, « on ne sait pas » n'éteint jamais) ;
# une FIFO sans lecteur ne bloque pas ; rien d'écrit dans /run/zbatt ; puis
# sh -n, shellcheck -s sh, systemd-analyze verify des deux unités.
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
O=$SRC/devices/samsung-beyond1lte/overlay
S=$O/usr/local/bin/zlowbatt
T=$(mktemp -d); trap 'jobs -p | xargs -r kill 2>/dev/null || :; rm -rf "${T:?}"' EXIT
ok=0 ko=0
pass() { echo "OK  $*"; ok=$((ok + 1)); }
fail() { echo "KO  $*"; ko=$((ko + 1)); }
[ "$(id -u)" != 0 ] || { echo "à lancer SANS root"; exit 1; }
[ -s "$S" ] || { echo "zlowbatt absent"; exit 1; }
NOTE="notify Battery almost empty|The phone will turn off in one minute. Plug in the charger."

# --- faux outils ---
mkdir -p "$T/bin" "$T/shbin"
for o in i2cget i2cset i2ctransfer i2cdetect devmem; do
	printf '#!/bin/sh\necho "INTERDIT %s $*" >> "%s/interdit"\nexit 1\n' "$o" "$T" > "$T/bin/$o"
done
cat > "$T/bin/sleep" <<EOF
#!/bin/sh
n=\$(cat "$T/c/n" 2>/dev/null || echo 0); n=\$((n + 1)); echo \$n > "$T/c/n"
l=\$(sed -n "\${n}p" "$T/c/scen")
if [ -z "\$l" ]; then kill -TERM "\$PPID"; exit 0; fi
case \$l in
-) rm -f "$T/c/zbatt/capacity" "$T/c/zbatt/online" ;;
=) ;;
*) set -- \$l; echo "\$1" > "$T/c/zbatt/capacity"; echo "\$2" > "$T/c/zbatt/online" ;;
esac
EOF
printf '#!/bin/sh\necho POWEROFF >> "%s/c/poweroff"\n' "$T" > "$T/bin/fausse-extinction"
chmod 755 "$T/bin"/*
ln -s "$(command -v bash)" "$T/shbin/sh"

# cas SH MODE ETAT_INITIAL SCENARIO [VAR=valeur…] : ETAT « CAP ONLINE », « - »
# (rien) ou « vieux CAP ONLINE » (fichiers datés de 2 minutes) ; SCENARIO :
# lignes séparées par « ; ». Résultat : $RC, $POWEROFF, $NOTES, $T/c/out.
cas() {
	local sh=$1 mode=$2 init=$3 scen=$4 f; shift 4
	rm -rf "${T:?}/c"; mkdir -p "$T/c/zbatt" "$T/c/run/user/1000"
	case $init in
	-) ;;
	vieux*) f=${init#vieux }; echo "${f% *}" > "$T/c/zbatt/capacity"; echo "${f#* }" > "$T/c/zbatt/online"
		touch -d "@$(( $(date +%s) - 120 ))" "$T/c/zbatt/capacity" "$T/c/zbatt/online" ;;
	*) echo "${init% *}" > "$T/c/zbatt/capacity"; echo "${init#* }" > "$T/c/zbatt/online" ;;
	esac
	tr ';' '\n' <<<"$scen" | sed 's/^ *//; s/ *$//; /^$/d' > "$T/c/scen"
	mkfifo "$T/c/run/user/1000/ztmetro.ctl"
	if [ "${SANS_LECTEUR:-0}" = 0 ]; then
		cat 0<>"$T/c/run/user/1000/ztmetro.ctl" > "$T/c/notes" &
		LECTEUR=$!
	else
		LECTEUR=
	fi
	RC=0
	env PATH="$T/bin:$PATH" ZBATT_DIR="$T/c/zbatt" ZL_ARRET="$T/bin/fausse-extinction" \
		ZL_CTL="$T/c/run/user/*/ztmetro.ctl" ZL_KMSG="$T/c/kmsg" ZL_TOURS=3 ZL_ATTENTE=3 "$@" \
		timeout 60 "$sh" "$S" "$mode" > "$T/c/out" 2>&1 || RC=$?
	sleep 0.2 2>/dev/null || :	# (le vrai sleep : la FIFO lue jusqu'au bout)
	[ -z "$LECTEUR" ] || { kill "$LECTEUR" 2>/dev/null; wait "$LECTEUR" 2>/dev/null || :; }
	POWEROFF=$(grep -c POWEROFF "$T/c/poweroff" 2>/dev/null || :)
	NOTES=$(grep -c . "$T/c/notes" 2>/dev/null || :)
	POWEROFF=${POWEROFF:-0} NOTES=${NOTES:-0}
	# rien d'autre que capacity et online dans le faux /run/zbatt
	f=$(find "$T/c/zbatt" -mindepth 1 ! -name capacity ! -name online)
	[ -z "$f" ] || fail "[$SHN] fichiers écrits dans /run/zbatt : $f"
}
# verdict DESCRIPTION RC POWEROFF NOTES [MOTIF du journal]
verdict() {
	local d=$1 rc=$2 p=$3 n=$4 m=${5:-}
	if [ "$RC" = "$rc" ] && [ "$POWEROFF" = "$p" ] && [ "$NOTES" = "$n" ] &&
		{ [ -z "$m" ] || grep -qF -- "$m" "$T/c/out"; }; then
		pass "[$SHN] $d"
	else
		fail "[$SHN] $d : code $RC (attendu $rc), extinctions $POWEROFF ($p), avertissements $NOTES ($n)${m:+, « $m » dans le journal ?}"
		sed 's/^/      /' "$T/c/out"
	fi
}

tout() {
	echo "== [$SHN] demarrage"
	cas "$SH" demarrage "4 0" ""
	verdict "4 % sans chargeur : extinction, pas d'interface" 0 1 0 "l'interface n'est pas lancée"
	if grep -qF "zboot| lowbatt: extinction : 4 % sans chargeur" "$T/c/kmsg"; then pass "[$SHN] message dans /dev/kmsg"
	else fail "[$SHN] message absent de /dev/kmsg"; fi
	cas "$SH" demarrage "0 0" ""
	verdict "0 % sans chargeur : extinction" 0 1 0
	cas "$SH" demarrage "4 1" ""
	verdict "4 % sur chargeur : démarrage normal" 0 0 0
	cas "$SH" demarrage "5 0" ""
	verdict "5 % sans chargeur (le seuil, non compris) : démarrage normal" 0 0 0
	cas "$SH" demarrage "60 0" ""
	verdict "60 % sans chargeur : démarrage normal" 0 0 0
	cas "$SH" demarrage - "-;-;-;-;-"
	verdict "/run/zbatt absent : démarrage normal après l'attente" 0 0 0 "démarrage normal"
	cas "$SH" demarrage - "-;4 0"
	verdict "/run/zbatt publié après 2 s, 4 % sans chargeur : extinction" 0 1 0
	cas "$SH" demarrage "vieux 4 0" "=;=;=;="
	verdict "valeurs vieilles de 2 minutes (zbatt-pub arrêté) : rien" 0 0 0
	cas "$SH" demarrage "abc 0" "=;=;=;="
	verdict "capacity illisible : rien" 0 0 0
	cas "$SH" demarrage "150 0" "=;=;=;="
	verdict "capacity 150 : rien" 0 0 0
	cas "$SH" demarrage "4 2" "=;=;=;="
	verdict "online inattendu (2) : rien" 0 0 0
	cas "$SH" demarrage "-4 0" "=;=;=;="
	verdict "capacity négative : rien" 0 0 0
	cas "$SH" "" "4 0" ""
	verdict "sans argument : usage, code 2" 2 0 0 "usage"

	echo "== [$SHN] veille"
	cas "$SH" veille "4 0" "4 0;4 0;4 0"
	verdict "3 lectures basses de suite : un avertissement, puis extinction" 0 1 1 "(3/3)"
	if [ "$(head -n 1 "$T/c/notes")" = "$NOTE" ]; then pass "[$SHN] texte de l'avertissement"
	else fail "[$SHN] avertissement : « $(head -n 1 "$T/c/notes") »"; fi
	cas "$SH" veille "4 0" "4 0;4 1;4 0;4 0;50 0;4 0"
	verdict "chargeur, puis remontée : compte remis à zéro, pas d'extinction, 3 avertissements" 143 0 3 "remis à zéro"
	cas "$SH" veille "4 0" "-;4 0;4 0"
	verdict "une lecture inconnue au milieu : le compte reste, extinction" 0 1 1
	cas "$SH" veille - "-;-;-;-;-;-"
	verdict "/run/zbatt absent : jamais d'extinction" 143 0 0
	cas "$SH" veille "vieux 0 0" "=;=;=;=;="
	verdict "valeurs vieilles de 2 minutes : jamais d'extinction" 143 0 0
	cas "$SH" veille "5 0" "5 0;5 0;5 0;5 0"
	verdict "5 % sans chargeur : rien" 143 0 0
	cas "$SH" veille "0 1" "0 1;0 1;0 1;0 1"
	verdict "0 % sur chargeur : rien" 143 0 0
	cas "$SH" veille "30 0" "20 0;10 0;6 0;4 0;3 0;2 0"
	verdict "descente de 30 à 2 % : un avertissement à 4 %, extinction à 2 %" 0 1 1 "(3/3)"
	SANS_LECTEUR=1 cas "$SH" veille "4 0" "4 0;4 0"
	verdict "file ztmetro.ctl sans lecteur : pas de blocage, extinction" 0 1 0
}

for SHN in dash "bash (sh)"; do
	case $SHN in dash) SH=dash ;; *) SH=$T/shbin/sh ;; esac
	command -v "$SH" > /dev/null || { echo "SAUTÉ $SHN (absent)"; continue; }
	tout
done

echo "== accès matériel"
if [ -s "$T/interdit" ]; then fail "outils matériels appelés :"; sed 's/^/    /' "$T/interdit"
else pass "aucun i2cget, i2cset, i2ctransfer, i2cdetect ni devmem appelé"; fi

echo "== forme"
if sh -n "$S"; then pass "sh -n"; else fail "sh -n"; fi
if "$T/shbin/sh" -n "$S"; then pass "bash (sh) -n"; else fail "bash (sh) -n"; fi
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
	cp -a /usr/lib/systemd/system "$V/usr/lib/systemd/"
	for u in zlowbatt zlowbatt-boot zbatt-pub zboot-guards; do
		install -m644 "$O/etc/systemd/system/$u.service" "$V/etc/systemd/system/"
	done
	install -m755 "$S" "$V/usr/local/bin/zlowbatt"
	install -m755 "$O/usr/local/bin/zbatt-pub" "$V/usr/local/bin/zbatt-pub"
	install -m755 "$O/usr/local/sbin/zboot-guards" "$V/usr/local/sbin/"
	if systemd-analyze verify --root="$V" zlowbatt.service zlowbatt-boot.service > "$T/verify" 2>&1 && ! grep -q . "$T/verify"; then
		pass "systemd-analyze verify (zlowbatt, zlowbatt-boot) : aucune remarque"
	else
		fail "systemd-analyze verify :"; sed 's/^/    /' "$T/verify"
	fi
else
	echo "SAUTÉ systemd-analyze (absent)"
fi

echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]

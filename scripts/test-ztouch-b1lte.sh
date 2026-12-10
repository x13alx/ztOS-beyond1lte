#!/bin/bash
# test-ztouch-b1lte.sh : test à vide de kernel/beyond1lte/ztouch-b1lte.sh, sur le
# PC, sans téléphone. Ajouté pour ztOS beyond1lte (2026-11-21).
#
# Lancement (WSL, depuis la racine du dépôt) :
#   bash scripts/test-ztouch-b1lte.sh
# Depuis Windows (PowerShell, à la racine du dépôt) :
#   wsl -e bash scripts/test-ztouch-b1lte.sh
# Il faut : bash, dash, sed, grep, coreutils (mktemp, timeout, mkfifo).
#
# Principe : ztouch-b1lte.sh tourne sous dash, avec ZTOUCH_CMDLINE,
# ZTOUCH_SYS, ZTOUCH_ZACPM et ZTOUCH_RUN pointant dans un dossier temporaire
# (mktemp -d, effacé à la fin). Rien n'est écrit dans le vrai /sys.
#   - faux zacpm-b1lte : note « zacpm touch on|off » ; peut échouer sur touch on ;
#   - faux sysfs : bind et unbind sont des FIFO lues par un faux noyau (une
#     boucle en arrière-plan). Sur bind, il note « bind », puis selon le cas
#     ajoute « s6sy761 1-0048: probe with driver s6sy761 failed with error E »
#     au faux dmesg, ou crée le lien devices/1-0048/driver. Sur unbind, il
#     note « unbind » et retire le lien ;
#   - faux dmesg (contient déjà l'échec -110 du démarrage, comme sur le
#     téléphone : il ne doit pas être compté) ; faux sleep (note « sleep 1 »
#     et « sleep 0.3 », attend 0,01 s).
#
# Cas :
#   a  pas de zboot.acpm : rien (aucun zacpm, aucun bind), code 1
#   b  zboot.acpm=read : rien, code 1
#   c  on, probe réussi du premier coup
#   d  on, -110 puis réussite : touch off, 1 s, touch on, bind
#   e  on, -110 trois fois : 3 essais, rails coupés, code 1
#   f  on, autre erreur (-22) : pas de nouvel essai, rails coupés, code 1
#   g  déjà lié : rien, code 0
#   h  off alors que lié : unbind, puis touch off
#   i  zacpm-b1lte touch on échoue : aucun bind, touch off, code 1
#   j  verrou déjà pris : rien, code 1
#   k  arguments invalides : rien, code 2
#   l  bus I2C du tactile absent (1-0048 inexistant) : rien, code 1
set -e
cd "$(dirname "$0")/.."
Z=$PWD/kernel/beyond1lte/ztouch-b1lte.sh
[ -f "$Z" ] || { echo "ztouch-b1lte.sh introuvable" >&2; exit 1; }
T=$(mktemp -d)
trap 'kill $(jobs -p) 2>/dev/null || true; rm -rf "${T:?}"' EXIT
FAIL=0
ok() { echo "  OK   $1"; }
ko() { echo "  ECHEC $1"; FAIL=1; }

mkdir -p "$T/bin"
cat > "$T/bin/zacpm-b1lte" <<'EOF'
#!/bin/sh
echo "zacpm $*" >> "$C/log"
[ "$*" = "touch on" ] && [ -e "$C/zacpm-fail" ] && exit 1
exit 0
EOF
cat > "$T/bin/dmesg" <<'EOF'
#!/bin/sh
cat "$C/dmesg.txt"
EOF
cat > "$T/bin/sleep" <<'EOF'
#!/bin/sh
case "$1" in 1|0.3) echo "sleep $1" >> "$C/log" ;; esac
exec /bin/sleep 0.01
EOF
chmod +x "$T/bin/"*

# kernel <nombre d'échecs> <erreur> : faux noyau pour bind et unbind
kernel() {
	(
		n=0
		while :; do
			read -r d < "$S/bus/i2c/drivers/s6sy761/bind" || continue
			echo "bind $d" >> "$C/log"
			n=$((n + 1))
			if [ $n -le "$1" ]; then
				echo "[  $n.0] s6sy761 $d: probe with driver s6sy761 failed with error $2" >> "$C/dmesg.txt"
			else
				ln -s ../../drivers/s6sy761 "$S/bus/i2c/devices/$d/driver"
			fi
		done
	) &
	(
		while :; do
			read -r d < "$S/bus/i2c/drivers/s6sy761/unbind" || continue
			echo "unbind $d" >> "$C/log"
			rm -f "$S/bus/i2c/devices/$d/driver"
		done
	) &
}

# setup <nom> <ligne de commande>
setup() {
	kill $(jobs -p) 2>/dev/null || true
	wait 2>/dev/null || true
	C=$T/$1
	S=$C/sys
	export C
	mkdir -p "$S/bus/i2c/drivers/s6sy761" "$S/bus/i2c/devices/1-0048" "$C/run"
	mkfifo "$S/bus/i2c/drivers/s6sy761/bind" "$S/bus/i2c/drivers/s6sy761/unbind"
	echo "$2" > "$C/cmdline"
	echo "[    0.918125] s6sy761 1-0048: probe with driver s6sy761 failed with error -110" > "$C/dmesg.txt"
	: > "$C/log"
}

run() {	# run <args...> : code dans RC, sortie dans OUT
	set +e
	OUT=$(PATH=$T/bin:$PATH ZTOUCH_CMDLINE=$C/cmdline ZTOUCH_SYS=$S \
		ZTOUCH_ZACPM=$T/bin/zacpm-b1lte ZTOUCH_RUN=$C/run \
		timeout 20 dash "$Z" "$@" 2>&1)
	RC=$?
	set -e
	LOG=$(paste -sd ',' "$C/log")
}

expect() {	# expect <cas> <code> <journal attendu>
	if [ "$RC" = "$2" ]; then ok "$1 : code $RC"; else ko "$1 : code $RC (attendu $2)"; echo "$OUT" | sed 's/^/        /'; fi
	if [ "$LOG" = "$3" ]; then ok "$1 : sequence [$LOG]"; else ko "$1 : sequence [$LOG] (attendu [$3])"; fi
}

bound() { [ -L "$S/bus/i2c/devices/1-0048/driver" ]; }
ON="console=tty0 zboot.rescue=1 zboot.acpm=on"

echo "a : pas de zboot.acpm"
setup a "console=tty0 zboot.rescue=1"; kernel 0 -110
run on; expect a 1 ""
echo "$OUT" | grep -q "zboot.acpm n'est pas on" && ok "a : message" || ko "a : message [$OUT]"

echo "b : zboot.acpm=read"
setup b "console=tty0 zboot.acpm=read"; kernel 0 -110
run on; expect b 1 ""
run off; expect "b (off)" 1 ""

echo "c : premier essai reussi"
setup c "$ON"; kernel 0 -110
run on; expect c 0 "zacpm touch on,sleep 0.3,bind 1-0048"
bound && ok "c : lie" || ko "c : pas lie"
echo "$OUT" | grep -q "pilote lie (essai 1)" && ok "c : message" || ko "c : message [$OUT]"

echo "d : -110 puis reussite"
setup d "$ON"; kernel 1 -110
run on; expect d 0 "zacpm touch on,sleep 0.3,bind 1-0048,zacpm touch off,sleep 1,zacpm touch on,sleep 0.3,bind 1-0048"
bound && ok "d : lie" || ko "d : pas lie"
echo "$OUT" | grep -q "pilote lie (essai 2)" && ok "d : message" || ko "d : message [$OUT]"

echo "e : -110 trois fois"
setup e "$ON"; kernel 9 -110
R="zacpm touch on,sleep 0.3,bind 1-0048"
run on; expect e 1 "$R,zacpm touch off,sleep 1,$R,zacpm touch off,sleep 1,$R,zacpm touch off"
bound && ko "e : lie" || ok "e : pas lie"
echo "$OUT" | grep -q "echec apres 3 essais" && ok "e : message" || ko "e : message [$OUT]"

echo "f : autre erreur (-22)"
setup f "$ON"; kernel 9 -22
run on; expect f 1 "zacpm touch on,sleep 0.3,bind 1-0048,zacpm touch off"
echo "$OUT" | grep -q "erreur -22" && ok "f : message" || ko "f : message [$OUT]"

echo "g : deja lie"
setup g "$ON"; kernel 0 -110
ln -s ../../drivers/s6sy761 "$S/bus/i2c/devices/1-0048/driver"
run on; expect g 0 ""

echo "h : off alors que lie"
setup h "$ON"; kernel 0 -110
ln -s ../../drivers/s6sy761 "$S/bus/i2c/devices/1-0048/driver"
run off; expect h 0 "unbind 1-0048,zacpm touch off"
bound && ko "h : encore lie" || ok "h : delie"

echo "i : zacpm-b1lte touch on echoue"
setup i "$ON"; kernel 0 -110
touch "$C/zacpm-fail"
run on; expect i 1 "zacpm touch on,zacpm touch off"

echo "j : verrou deja pris"
setup j "$ON"; kernel 0 -110
mkdir "$C/run/ztouch-b1lte.lock"
run on; expect j 1 ""
[ -d "$C/run/ztouch-b1lte.lock" ] && ok "j : verrou d'un autre laisse en place" || ko "j : verrou efface"

echo "k : arguments invalides"
setup k "$ON"; kernel 0 -110
run; expect "k (aucun)" 2 ""
run marche; expect "k (marche)" 2 ""
run on off; expect "k (on off)" 2 ""
[ -d "$C/run/ztouch-b1lte.lock" ] && ko "k : verrou laisse" || ok "k : pas de verrou"

echo "l : bus I2C du tactile absent (muic arrete avant i2c-exynos5)"
setup l "$ON"; kernel 0 -110
rmdir "$S/bus/i2c/devices/1-0048"
run on; expect l 1 ""
echo "$OUT" | grep -q "1-0048 absent" && ok "l : message" || ko "l : message [$OUT]"

echo
if [ $FAIL = 0 ]; then echo "TOUT OK"; else echo "ECHECS"; exit 1; fi

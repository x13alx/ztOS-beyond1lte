#!/bin/bash
# test-s16-bouton : essai (< 15 s, dans WSL, natif) de mm-sonde, l'outil qui
# fait vis-à-vis d'un service « ModemManager » ce que fait PipeWire quand le
# bouton d'un casque décroche ou raccroche (shell 16, vague 2, lot 3 ;
# docs/versions/06-s16-bouton-casque.md). Faux service sur un bus privé.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
command -v dbus-run-session >/dev/null || { echo "dbus-run-session absent"; echo "== 0 OK, 1 KO"; exit 1; }
if pkg-config --exists libsystemd 2>/dev/null; then
	cflags=$(pkg-config --cflags libsystemd); libs=$(pkg-config --libs libsystemd)
else	# même repli que test-applis-bt.sh : en-têtes de la racine arm64, lib du poste
	racine="${ZT_RACINE_ARM64:-$HOME/src/b1-image/root}"
	mkdir -p "$T/inc/systemd"; cp "$racine"/usr/include/systemd/*.h "$T/inc/systemd/"
	cflags="-I$T/inc"; libs=$(ls /usr/lib/"$(uname -m)"-linux-gnu/libsystemd.so.0)
fi
# shellcheck disable=SC2086
gcc -std=gnu11 -O1 -g -Wall -Wextra -Werror ${SAN_FLAGS:-} $cflags -o "$T/mm-sonde" "$SRC/applis/commun/tests/mm-sonde.c" $libs \
	|| { echo "KO  compilation"; echo "== 0 OK, 1 KO"; exit 1; }

cat > "$T/essai.sh" <<'EOF'
set -u
S=$1
ok=0; ko=0
cas() {	# cas NOM CODE MOTIF -- ARGS
	local n=$1 c=$2 m=$3 s r; shift 4
	s=$("$S" --session "$@" 2>&1); r=$?
	echo "$s" >> "$TOUT"
	if [ "$r" = "$c" ] && grep -qE -- "$m" <<<"$s"; then ok=$((ok+1)); echo "OK  $n"
	else ko=$((ko+1)); echo "KO  $n (code $r)"; sed 's/^/      /' <<<"$s" | tail -6; fi
}
TOUT=$(mktemp)
"$S" --faux 30 --appel > /dev/null &
F=$!
for _ in $(seq 50); do busctl --user status org.freedesktop.ModemManager1 > /dev/null 2>&1 && break; sleep 0.1; done
cas "verifier : tout conforme" 0 "== [0-9]+ OK, 0 KO, 0 AV" -- verifier
cas "verifier : Voice sur le modem" 0 "OK  interface Voice" -- verifier
cas "etat : un appel entrant qui sonne" 0 "etat=sonne_ici numero=\+X{11}" -- etat
cas "etat : indicateurs du casque (callsetup=1)" 0 "casque : call=0 callsetup=1" -- etat
"$S" --session suivre 3 > "$T_SUIVI" 2>&1 &
P=$!
sleep 0.5
cas "decrocher : Accept sur l'appel qui sonne" 0 "^Accept .*/Call/1 : ok$" -- decrocher
cas "etat : en cours (call=1)" 0 "casque : call=1 callsetup=0" -- etat
cas "decrocher sans appel qui sonne : refus (CME 3)" 1 "aucun appel qui sonne" -- decrocher
cas "raccrocher : Hangup sur l'appel en cours" 0 "^Hangup .*/Call/1 : ok$" -- raccrocher
cas "etat : plus d'appel" 0 "casque : call=0 callsetup=0" -- etat
cas "raccrocher sans appel : refus (CME 3)" 1 "aucun appel" -- raccrocher
wait "$P"
if grep -q "signal StateChanged .*/Call/1 sonne_ici -> en_cours" "$T_SUIVI" && grep -q "signal CallDeleted .*/Call/1" "$T_SUIVI"; then
	ok=$((ok+1)); echo "OK  suivre : StateChanged (iiu) et CallDeleted vus comme PipeWire"
else ko=$((ko+1)); echo "KO  suivre"; sed 's/^/      /' "$T_SUIVI"; fi
if grep -q "600000000" "$TOUT" "$T_SUIVI"; then ko=$((ko+1)); echo "KO  un numéro en clair"
else ok=$((ok+1)); echo "OK  aucun numéro en clair"; fi
if busctl --user call org.freedesktop.ModemManager1 /org/freedesktop/ModemManager1/Modem/0 \
	org.freedesktop.ModemManager1.Modem.Voice CreateCall 'a{sv}' 1 number s 112 > /dev/null 2>&1; then
	ko=$((ko+1)); echo "KO  le faux accepte CreateCall"
else ok=$((ok+1)); echo "OK  CreateCall refusé (pas de numérotation depuis un casque)"; fi
kill "$F" 2> /dev/null; wait "$F" 2> /dev/null
cas "service absent : KO dit, code 1" 1 "KO  GetManagedObjects" -- verifier
rm -f "$TOUT"
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
EOF
T_SUIVI=$T/suivi.txt dbus-run-session -- bash "$T/essai.sh" "$T/mm-sonde"

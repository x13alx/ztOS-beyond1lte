#!/bin/bash
# test-zcodec-ecran-b1lte.sh : essai à vide de zcodec-ecran
# (kernel/beyond1lte/son/zcodec-ecran.c : l'écran publié par zenergie-b1lte ->
# paramètre codec_screen du pilote du son). Écrit pour ztOS beyond1lte par
# x13alx, avec Claude (Anthropic), 2026-12-12, branche 06-son ; étude :
# docs/etudes/etude-son-jack.md, section 4.
#
# Rapide, natif (gcc de WSL) : le démon tourne contre une fausse racine
# (--racine : run/, sys/), le paramètre est un fichier ordinaire.
#   bash scripts/test-zcodec-ecran-b1lte.sh      (dans WSL)
set -u
ICI=$(cd "$(dirname "$0")" && pwd)
S=$ICI/../kernel/beyond1lte/son/zcodec-ecran.c
T=$(mktemp -d /tmp/zcodec-ecran.XXXXXX)
PID=
trap '[ -n "$PID" ] && kill "$PID" 2>/dev/null; rm -rf "${T:?}"' EXIT
OK=0 KO=0
pass() { OK=$((OK + 1)); echo "OK $*"; }
fail() { KO=$((KO + 1)); echo "KO $*"; }
P=/sys/module/snd_zrn_abox_b1lte/parameters/codec_screen

if gcc -std=gnu11 -O2 -Wall -Wextra -o "$T/z" "$S" 2> "$T/gcc.log" && [ ! -s "$T/gcc.log" ]; then
	pass "compilation native, sans avertissement (gcc -Wall -Wextra)"
else
	fail "compilation"; sed 's/^/    /' "$T/gcc.log" | head -20; echo "== $OK OK, $KO KO"; exit 1
fi

publie() {	# publie ECRAN [MOUVEMENT] : comme zenergie-b1lte (fichier .new puis mv)
	printf 'mode=standard\nscreen=%s\nmouvement=%s\n' "$1" "${2:-0}" > "$R/run/zenergie-b1lte.new"
	mv -f "$R/run/zenergie-b1lte.new" "$R/run/zenergie-b1lte"
	sleep 0.3
}
lance() {	# lance [options] : démon en fond, journal dans $R/log
	"$T/z" --racine "$R" "$@" 2> "$R/log" &
	PID=$!
	sleep 0.3
}
arrete() {
	kill "$PID"; wait "$PID"; CODE=$?; PID=
}
nouvelle() {
	R=$T/r$1
	mkdir -p "$R/run" "$R/sys/module/snd_zrn_abox_b1lte/parameters" "$R/sys/class/drm/card0-DSI-1"
	: > "$R$P"
}

# 1. départ sans publication : l'écran lu dans le connecteur DSI
nouvelle 1
echo disabled > "$R/sys/class/drm/card0-DSI-1/enabled"
lance
[ "$(cat "$R$P")" = off ] && pass "départ sans zenergie : DSI « disabled » -> off" || fail "départ DSI : « $(cat "$R$P") »"
publie on
[ "$(cat "$R$P")" = on ] && pass "screen=on publié par mv -> on" || fail "screen=on : « $(cat "$R$P") »"
n=$(grep -c ' <- ' "$R/log")
publie on 1234; publie on 5678
[ "$(grep -c ' <- ' "$R/log")" = "$n" ] && pass "republication sans changement d'écran (animations) : rien d'écrit" || fail "écriture en trop"
: > "$R/run/autre.new"; mv "$R/run/autre.new" "$R/run/autre"; sleep 0.3
[ "$(grep -c ' <- ' "$R/log")" = "$n" ] && pass "autre fichier de /run : ignoré" || fail "autre fichier"
publie off
[ "$(cat "$R$P")" = off ] && pass "screen=off -> off" || fail "screen=off"
printf 'mode=standard\nscreen=peut-etre\n' > "$R/run/zenergie-b1lte.new"; mv -f "$R/run/zenergie-b1lte.new" "$R/run/zenergie-b1lte"; sleep 0.3
[ "$(cat "$R$P")" = off ] && pass "valeur inconnue : rien de changé" || fail "valeur inconnue"
arrete
[ "$CODE" = 0 ] && grep -q '^zcodec-ecran: arret$' "$R/log" && pass "SIGTERM : arrêt propre, code 0" || fail "arrêt : code $CODE"

# 2. départ avec publication ; inconnu partout : allumé
nouvelle 2
publie off
lance
[ "$(cat "$R$P")" = off ] && pass "départ : /run/zenergie-b1lte lu une fois (off)" || fail "départ publié"
arrete
nouvelle 3
lance
[ "$(cat "$R$P")" = on ] && pass "départ sans rien : allumé (le codec de trop plutôt qu'un jack jamais vu)" || fail "départ inconnu"
arrete

# 3. pilote absent, puis présent : réessayé au changement suivant, sans sondage
nouvelle 4
rm -f "$R$P"
publie on
lance
grep -q 'non ecrit' "$R/log" && [ ! -e "$R$P" ] && pass "paramètre absent : noté, rien créé" || fail "paramètre absent"
: > "$R$P"
publie off
[ "$(cat "$R$P")" = off ] && pass "paramètre revenu : écrit au changement suivant" || fail "reprise"
arrete

# 4. simulation : rien d'écrit
nouvelle 5
publie on
lance --simulation
[ ! -s "$R$P" ] && grep -q "ecrirait on dans $P" "$R/log" && pass "--simulation : journal seul, paramètre intact" || fail "simulation"
arrete

# 5. le source : ni matériel ni sondage
code=$(grep -vE '^[[:space:]]*(/?\*|//)' "$S")
! grep -qE 'devmem|i2c|zacpm|/dev/mem|ioctl' <<<"$code" && pass "aucun accès au matériel (ni devmem, ni i2c, ni zacpm, ni ioctl)" || fail "accès au matériel"
! grep -qE 'sleep|timerfd|alarm\(' <<<"$code" && grep -q 'poll(pf, 2, -1)' <<<"$code" && pass "aucun sondage : poll sans délai sur inotify et signaux" || fail "sondage"
echo "== $OK OK, $KO KO"
[ "$KO" = 0 ]

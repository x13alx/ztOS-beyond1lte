#!/bin/bash
# test-son-alarme-b1lte.sh : les sons d'alarme faits par synthèse
# (scripts/son-alarme.py) et leur fragment de couche
# (devices/samsung-beyond1lte/couche.d/80-s14-alarme.sh). Écrit pour ztOS
# beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-14, branche
# 06-s14-son (0.6, suite 1, lot 2).
#   bash scripts/test-son-alarme-b1lte.sh      (dans WSL, quelques secondes)
set -u
ICI=$(cd "$(dirname "$0")" && pwd)
G=$ICI/son-alarme.py
C=$ICI/../devices/samsung-beyond1lte/couche.d/80-s14-alarme.sh
A=$ICI/test-son-alarme-mesure.py
T=$(mktemp -d /tmp/son-alarme.XXXXXX)
trap 'rm -rf "${T:?}"' EXIT
OK=0 KO=0
pass() { OK=$((OK + 1)); echo "OK $*"; }
fail() { KO=$((KO + 1)); echo "KO $*"; }
fin() { echo "== $OK OK, $KO KO"; [ "$KO" = 0 ]; exit; }

python3 -I "$G" "$T/a" > "$T/sortie" 2>&1 && pass "générateur lancé" || { fail "générateur : $(cat "$T/sortie")"; fin; }
[ "$(ls "$T/a" | sort | tr '\n' ' ')" = "ztos-alarme-douce.wav ztos-alarme-vive.wav ztos-alarme.wav " ] &&
	pass "trois fichiers, dont ztos-alarme.wav (le nom que zalarmd cherche d'abord)" || fail "fichiers : $(ls "$T/a")"
python3 -I "$G" "$T/b" > /dev/null 2>&1
(cd "$T/a" && sha256sum *) > "$T/h1"; (cd "$T/b" && sha256sum *) > "$T/h2"
cmp -s "$T/h1" "$T/h2" && pass "déterministe : mêmes octets à deux constructions" || fail "deux constructions différentes"
python3 -I "$A" "$T/a" > "$T/mesures" 2>&1; r=$?
sed 's/^/    /' "$T/mesures"
[ "$r" = 0 ] && pass "format WAV PCM 16 bits, 48 000 Hz, 2 voies identiques ; durées 3,0 / 2,4 / 1,5 s ; crête -3 dBFS (±0,1) ; boucle sans clic (début et fin au silence) ; pas de continu ; énergie dans 400 Hz à 4 kHz" ||
	fail "mesures des sons"
! grep -qE '(^|[^.])open\(|urllib|subprocess|random' "$G" && pass "générateur : ne lit aucun fichier, n'appelle rien, aucun hasard" || fail "générateur : entrée ou hasard"
python3 -I "$G" > /dev/null 2>&1; [ $? = 2 ] && pass "sans dossier : usage, code 2" || fail "usage"

# le fragment de la couche, comme layer.sh le lit (règles de fragments.md)
[ -f "$C" ] && pass "fragment couche.d/80-s14-alarme.sh présent" || { fail "fragment absent"; fin; }
! grep -nE '^[^#[:space:]}]' "$C" | grep -vE '^[0-9]+:[a-z0-9_]+\(\) \{$' | grep -q . && pass "fragment : rien hors des fonctions" || fail "fragment : code hors fonction"
grep -qx 'pose_s14_alarme() {' "$C" && grep -qx 'controle_s14_alarme() {' "$C" && pass "fragment : pose_s14_alarme et controle_s14_alarme" || fail "fragment : fonctions"
R=$T/racine; mkdir -p "$R/usr/local/bin"
# comme layer.sh : overlay-son posé en 644
install -m644 "$ICI/../devices/samsung-beyond1lte/overlay-son/usr/local/bin/zson-alarme" "$R/usr/local/bin/zson-alarme"
DEVROOT=$ICI/..
die() { echo "die : $*"; exit 1; }
dans_R() { :; }
# shellcheck source=/dev/null
. "$C"
( pose_s14_alarme ) > "$T/pose" 2>&1 && pass "pose dans une fausse racine" || fail "pose : $(cat "$T/pose")"
controle_s14_alarme "$R" && pass "contrôle de la racine posée : bon" || fail "contrôle refuse la racine posée"
cp -a "$R" "$T/r2"; rm "$T/r2/usr/local/share/sounds/ztos/alarm/ztos-alarme.wav"
! controle_s14_alarme "$T/r2" && pass "contrôle refuse : ztos-alarme.wav absent" || fail "contrôle accepte sans ztos-alarme.wav"
cp -a "$R" "$T/r3"; printf 'pas un wav' > "$T/r3/usr/local/share/sounds/ztos/alarm/ztos-alarme-vive.wav"
! controle_s14_alarme "$T/r3" && pass "contrôle refuse : un fichier qui n'est pas un WAV" || fail "contrôle accepte un faux WAV"
cp -a "$R" "$T/r4"; rm "$T/r4/usr/local/share/sounds/ztos/alarm/ztos-alarme-douce.wav"; ln -s /dev/null "$T/r4/usr/local/share/sounds/ztos/alarm/ztos-alarme-douce.wav"
! controle_s14_alarme "$T/r4" && pass "contrôle refuse : un lien" || fail "contrôle accepte un lien"
[ -x "$R/usr/local/bin/zson-alarme" ] && pass "pose : zson-alarme rendu exécutable (overlay-son le pose en 644)" || fail "zson-alarme pas exécutable"
cp -a "$R" "$T/r5"; chmod 644 "$T/r5/usr/local/bin/zson-alarme"
! controle_s14_alarme "$T/r5" && pass "contrôle refuse : zson-alarme pas exécutable" || fail "contrôle accepte zson-alarme en 644"
fin

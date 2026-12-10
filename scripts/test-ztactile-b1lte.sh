#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-06
# test-ztactile-b1lte : essai à vide de ztactile-b1lte (T1 de
# docs/etudes/etude-ecran-eteint.md, section 7 ; branche ecran-eteint-051, 0.5.1).
# Sans root, sans téléphone : faux /sys (entrée de 1-0048, une deuxième
# entrée tactile, connecteur DSI), faux /proc/cmdline, faux /etc/ztos.
#
# Lancement (WSL, depuis la racine du dépôt) :
#   wsl -e bash scripts/test-ztactile-b1lte.sh
#
#   A simulation par défaut : rien n'est écrit, « ecrirait » au journal ;
#   B réel (zboot.tactile=on, puis tactile.on) : off écrit 1, on écrit 0,
#     SEULEMENT dans l'entrée de 1-0048 ;
#   C off refusé écran allumé (enabled, puis dpms) ; on toujours ;
#   D cas d'arrêt : pas d'entrée, deux entrées, argument faux, verrou tenu ;
#   E rien d'autre ne change dans le faux /sys (empreinte de tout l'arbre).
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
S=$SRC/devices/samsung-beyond1lte/overlay/usr/local/sbin/ztactile-b1lte
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
ok=0 ko=0
attendu() {	# attendu oui|non DESCRIPTION COMMANDE…
	local a=$1 d=$2 r; shift 2
	if "$@"; then r=oui; else r=non; fi
	if [ "$r" = "$a" ]; then echo "OK  $d"; ok=$((ok + 1)); else echo "KO  $d (accepté : $r, attendu $a)"; ko=$((ko + 1)); fi
}
command -v flock >/dev/null || { echo "flock absent"; exit 1; }

# racine NOM ECRAN : faux arbre ; ECRAN = enabled|disabled|dpms-On|dpms-Off|aucun
racine() {
	local r=$T/$1
	rm -rf "$r"; mkdir -p "$r/sys/bus/i2c/devices/1-0048/input/input2" "$r/sys/class/input/input3" \
		"$r/conf" "$r/run" "$r/sys/class/drm/card0-DSI-1"
	echo 0 > "$r/sys/bus/i2c/devices/1-0048/input/input2/inhibited"
	echo 0 > "$r/sys/class/input/input3/inhibited"	# une autre entrée : jamais touchée
	echo "console=ttySAC0 zboot.acpm=on" > "$r/cmdline"
	case $2 in
	enabled|disabled) echo "$2" > "$r/sys/class/drm/card0-DSI-1/enabled" ;;
	dpms-*) echo "${2#dpms-}" > "$r/sys/class/drm/card0-DSI-1/dpms" ;;
	esac
	: > "$r/kmsg"
	echo "$r"
}
lance() {	# lance RACINE ARG… : le script avec les variables de test ; sortie dans RACINE/out, code dans RACINE/code
	local r=$1; shift
	ZTACTILE_SYS=$r/sys ZTACTILE_CMDLINE=$r/cmdline ZTACTILE_CONF=$r/conf ZTACTILE_RUN=$r/run ZTACTILE_KMSG=$r/kmsg \
		bash "$S" "$@" > "$r/out" 2>&1
	echo $? > "$r/code"
}
inh() { cat "$1/sys/bus/i2c/devices/1-0048/input/input2/inhibited"; }
autre() { cat "$1/sys/class/input/input3/inhibited"; }
empreinte() { (cd "$1/sys" && find . -type f -exec sha256sum {} + | sort); }

echo "== A. simulation par défaut"
r=$(racine a disabled); avant=$(empreinte "$r"); lance "$r" off
attendu oui "off : code 0, inhibited reste 0" bash -c '[ "$(cat "$1/code")" = 0 ] && [ "$2" = 0 ]' _ "$r" "$(inh "$r")"
attendu oui "off : « ecrirait inhibited=1 » au journal et dans kmsg" bash -c 'grep -qF "ztactile[simulation]: ecrirait inhibited=1 (etait 0)" "$1/out" && grep -qF "zboot| ztactile[simulation]: ecrirait inhibited=1" "$1/kmsg"' _ "$r"
attendu oui "off : faux /sys inchangé" test "$(empreinte "$r")" = "$avant"
echo 1 > "$r/sys/bus/i2c/devices/1-0048/input/input2/inhibited"; lance "$r" on
attendu oui "on (inhibited à 1) : « ecrirait inhibited=0 », rien d'écrit" bash -c 'grep -qF "ecrirait inhibited=0 (etait 1)" "$1/out" && [ "$2" = 1 ]' _ "$r" "$(inh "$r")"
echo "console=ttySAC0 zboot.tactile=onx" > "$r/cmdline"; echo 0 > "$r/sys/bus/i2c/devices/1-0048/input/input2/inhibited"; lance "$r" off
attendu oui "zboot.tactile=onx : toujours simulation" bash -c 'grep -qF "[simulation]" "$1/out" && [ "$2" = 0 ]' _ "$r" "$(inh "$r")"

echo "== B. réel"
for cle in cmdline conf; do
	r=$(racine b-$cle disabled)
	if [ $cle = cmdline ]; then echo "console=ttySAC0 zboot.tactile=on zboot.acpm=on" > "$r/cmdline"; else : > "$r/conf/tactile.on"; fi
	lance "$r" off
	attendu oui "$cle : off écrit 1 dans l'entrée de 1-0048, code 0" bash -c '[ "$(cat "$1/code")" = 0 ] && [ "$2" = 1 ] && grep -qF "ztactile[reel]: inhibited 0, maintenant 1" "$1/out"' _ "$r" "$(inh "$r")"
	attendu oui "$cle : l'autre entrée tactile reste à 0" test "$(autre "$r")" = 0
	lance "$r" off
	attendu oui "$cle : off de nouveau : « deja a 1 », code 0" bash -c '[ "$(cat "$1/code")" = 0 ] && grep -qF "inhibited deja a 1" "$1/out"' _ "$r"
	echo enabled > "$r/sys/class/drm/card0-DSI-1/enabled"; lance "$r" on
	attendu oui "$cle : on écrit 0, code 0" bash -c '[ "$(cat "$1/code")" = 0 ] && [ "$2" = 0 ] && grep -qF "inhibited 1, maintenant 0" "$1/out"' _ "$r" "$(inh "$r")"
done

echo "== C. écran allumé : off ne fait rien ; on toujours"
for e in enabled dpms-On; do
	r=$(racine c-$e $e); : > "$r/conf/tactile.on"; lance "$r" off
	attendu oui "$e : off refusé (« l'ecran est allume »), inhibited reste 0, code 0" bash -c '[ "$(cat "$1/code")" = 0 ] && [ "$2" = 0 ] && grep -qF "mais l'"'"'ecran est allume" "$1/out"' _ "$r" "$(inh "$r")"
done
for e in dpms-Off aucun; do
	r=$(racine c-$e $e); : > "$r/conf/tactile.on"; lance "$r" off
	attendu oui "$e : off écrit 1" test "$(inh "$r")" = 1
done
r=$(racine c-on-allume enabled); : > "$r/conf/tactile.on"; echo 1 > "$r/sys/bus/i2c/devices/1-0048/input/input2/inhibited"; lance "$r" on
attendu oui "écran allumé : on écrit 0 (la vitre revient toujours)" test "$(inh "$r")" = 0
# l'ordre « on » puis « off » en retard : l'écran est allumé, le off ne gagne pas
r=$(racine c-course enabled); : > "$r/conf/tactile.on"; lance "$r" on; lance "$r" off
attendu oui "course : on puis un off en retard, écran allumé : la vitre reste vivante" test "$(inh "$r")" = 0

echo "== D. arrêts"
r=$(racine d-sans disabled); : > "$r/conf/tactile.on"; rm -r "$r/sys/bus/i2c/devices/1-0048/input"; avant=$(empreinte "$r"); lance "$r" off
attendu oui "1-0048 sans entrée (pilote non lié) : code 1, rien d'écrit" bash -c '[ "$(cat "$1/code")" = 1 ] && grep -qF "sans entree" "$1/out"' _ "$r"
attendu oui "1-0048 sans entrée : faux /sys inchangé" test "$(empreinte "$r")" = "$avant"
r=$(racine d-deux disabled); : > "$r/conf/tactile.on"; mkdir -p "$r/sys/bus/i2c/devices/1-0048/input/input9"; echo 0 > "$r/sys/bus/i2c/devices/1-0048/input/input9/inhibited"; lance "$r" off
attendu oui "deux entrées sous 1-0048 : code 1, aucune écrite" bash -c '[ "$(cat "$1/code")" = 1 ] && [ "$(cat "$2/input2/inhibited")$(cat "$2/input9/inhibited")" = 00 ]' _ "$r" "$r/sys/bus/i2c/devices/1-0048/input"
for a in "" "veille" "on off"; do
	r=$(racine d-arg disabled); : > "$r/conf/tactile.on"
	# shellcheck disable=SC2086
	lance "$r" $a
	attendu oui "argument « $a » : code 2, rien d'écrit" bash -c '[ "$(cat "$1/code")" = 2 ] && [ "$2" = 0 ]' _ "$r" "$(inh "$r")"
done
r=$(racine d-verrou disabled); : > "$r/conf/tactile.on"; mkdir -p "$r/run"
( flock 9; sleep 4 ) 9>"$r/run/verrou" &
sleep 0.3; t0=$(date +%s.%N); lance "$r" off; t1=$(date +%s.%N); wait
attendu oui "verrou tenu 4 s : code 1 après environ 2 s, rien d'écrit" bash -c '[ "$(cat "$1/code")" = 1 ] && [ "$2" = 0 ] && grep -qF "verrou occupe" "$1/out" && awk -v a="$3" -v b="$4" "BEGIN{d=b-a; exit !(d>1.8 && d<3.5)}"' _ "$r" "$(inh "$r")" "$t0" "$t1"
r=$(racine d-attend disabled); : > "$r/conf/tactile.on"; mkdir -p "$r/run"
( flock 9; sleep 0.5 ) 9>"$r/run/verrou" &
sleep 0.1; lance "$r" off; wait
attendu oui "verrou tenu 0,5 s : il attend, puis écrit 1" bash -c '[ "$(cat "$1/code")" = 0 ] && [ "$2" = 1 ]' _ "$r" "$(inh "$r")"

echo "== E. lecture du script"
code=$(grep -v '^[[:space:]]*#' "$S")
attendu oui "cibles des redirections : l'entrée, kmsg, le verrou" test "$(grep -oE '[0-9]?>+ *"[^"]*"' <<<"$code" | sed -E 's/^[0-9]?>+ *//' | sort -u | tr '\n' ' ')" = '"$F" "$KMSG" "$RUN/verrou" '
attendu oui "ni devmem, ni i2c, ni zacpm, ni bind, ni systemctl" bash -c '! grep -qiE "devmem|i2cset|i2ctransfer|zacpm|bind|modprobe|rmmod|systemctl" <<<"$1"' _ "$code"
attendu oui "bash -n" bash -n "$S"

echo "---"
if [ "$ko" -eq 0 ]; then echo "TOUT OK ($ok contrôles)"; else echo "$ko KO, $ok OK"; exit 1; fi

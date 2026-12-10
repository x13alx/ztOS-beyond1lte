#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-06
# test-ecran-b1lte : essai à vide de scripts/ecran.sh (docs/etudes/etude-ecran-eteint.md,
# section 6). Sans root, sans téléphone, sans compilation : faux /sys, faux
# /run, faux devmem qui note chaque appel, faux sleep qui éteint l'écran au
# bon moment.
#
# Lancement (WSL, depuis la racine du dépôt) :
#   wsl -e bash scripts/test-ecran-b1lte.sh
#
#   A le script lu : lecture seule (aucune redirection vers /sys ou /run,
#     devmem toujours à deux arguments, aucune adresse hors de DECON_F et
#     DSIM0), syntaxe ;
#   B un relevé complet joué : ~/ecran.txt finit par FIN, les deux phases,
#     courant moyen, déclenchement, DECON occupé, FRAME_COUNT par seconde,
#     DPHY_STATUS ; devmem n'a reçu que des lectures ;
#   C les arrêts : écran jamais éteint, écran jamais allumé, devmem illisible
#     (registres « illisible », FIN quand même), câble branché signalé.
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
E=$SRC/scripts/ecran.sh
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
ok=0 ko=0
attendu() {	# attendu oui|non DESCRIPTION COMMANDE…
	local a=$1 d=$2 r; shift 2
	if "$@"; then r=oui; else r=non; fi
	if [ "$r" = "$a" ]; then echo "OK  $d"; ok=$((ok + 1)); else echo "KO  $d (accepté : $r, attendu $a)"; ko=$((ko + 1)); fi
}

echo "== A. ecran.sh, lu"
code=$(grep -v '^[[:space:]]*#' "$E")
attendu oui "syntaxe (bash -n)" bash -n "$E"
attendu oui "aucune redirection vers /sys, /run ou /proc" bash -c '! grep -qE ">>? *\"?\\\$(SYS|RUN|PROC)|>>? */(sys|run|proc)/" <<<"$1"' _ "$code"
attendu oui "aucun echo ni tee vers /sys ou /run" bash -c '! grep -qE "tee[^|]*(\\\$SYS|\\\$RUN|/sys/|/run/)" <<<"$1"' _ "$code"
attendu oui "devmem appelé en un seul endroit, à deux arguments (ADRESSE 32)" bash -c '[ "$(grep -c "\$DEVMEM" <<<"$1")" = 1 ] && grep -qF "\$SUDO \$DEVMEM \"\$1\" 32 2>/dev/null" <<<"$1"' _ "$code"
attendu oui "adresses nommées : DECON_F (0x19030000 à 0x190302a0) et DSIM0 (0x19080000 à 0x19080020) seulement" bash -c '[ -z "$(grep -oE "0x1[0-9a-fA-F]{7}" <<<"$1" | grep -vE "^0x19030(000|060|070|214|2a0)$|^0x19080(000|00c|018|01c|020)$")" ]' _ "$code"
attendu oui "écrit ~/ecran.txt par défaut et finit par FIN" bash -c 'grep -qF "OUT=\${EC_OUT:-\$HOME/ecran.txt}" "$1" && [ "$(grep -v "^[[:space:]]*#" "$1" | grep -v "^\$" | tail -n 1)" = "dit FIN" ]' _ "$E"
attendu oui "chaque arrêt écrit aussi FIN" bash -c '[ "$(grep -c "ARRET" <<<"$1")" = "$(grep -c "ARRET.*dit FIN; exit 1" <<<"$1")" ]' _ "$code"

# fausse racine : /sys, /run, /proc, devmem, sleep
racine() {	# racine DOSSIER ECRAN_DEPART ; fichier $1/ecran = on|off
	local d=$1
	mkdir -p "$d/sys/class/drm/card0-DSI-1" "$d/sys/class/backlight/bx-panel" "$d/sys/module/bx_decon/parameters" \
		"$d/sys/class/input/input3" "$d/run/zbatt" "$d/proc" "$d/bin"
	echo "$2" > "$d/ecran"
	printf 'Connected\n' > "$d/sys/class/drm/card0-DSI-1/status"
	printf 'On\n' > "$d/sys/class/drm/card0-DSI-1/dpms"
	printf '0\n' > "$d/sys/class/backlight/bx-panel/bl_power"
	printf '291\n' > "$d/sys/class/backlight/bx-panel/brightness"
	printf '291\n' > "$d/sys/class/backlight/bx-panel/actual_brightness"
	for p in bl_dry pitch_dry panel_dcs panel_sleep timing; do printf 'N\n' > "$d/sys/module/bx_decon/parameters/$p"; done
	printf 'sec_ts\n' > "$d/sys/class/input/input3/name"; printf '0\n' > "$d/sys/class/input/input3/inhibited"
	printf -- '-440000\n' > "$d/run/zbatt/current_now"; printf 'Discharging\n' > "$d/run/zbatt/status"
	printf '62\n' > "$d/run/zbatt/capacity"; printf '0\n' > "$d/run/zbatt/online"
	printf 'mode=standard\nscreen=on\nmouvement=0\n' > "$d/run/zenergie-b1lte"
	printf '0.30 0.25 0.20 1/300 1234\n' > "$d/proc/loadavg"
	# DRM « enabled » suit le fichier ecran (lien vers lui, contenu traduit au sleep)
	cat > "$d/bin/devmem" <<'EOF'
#!/bin/bash
echo "$*" >> "$EC_D/devmem.log"
[ -e "$EC_D/devmem.ko" ] && exit 1
[ $# -eq 2 ] && [ "$2" = 32 ] || { echo "ecriture refusee" >&2; exit 9; }
n=$(cat "$EC_D/n" 2>/dev/null || echo 0); n=$((n + 1)); echo $n > "$EC_D/n"
case $1 in
0x19030000) [ $((n % 2)) -eq 0 ] && echo 0x00000003 || echo 0x00000023 ;;
0x19030070) echo 0x00001281 ;;
0x190302a0) printf '0x%08x\n' $((1000 + n * 12)) ;;
0x1908001c) echo 0x0000010f ;;
*) echo 0x00000000 ;;
esac
EOF
	cat > "$d/bin/sleep" <<'EOF'
#!/bin/bash
# un « appui sur Power » : l'écran passe à off quand le script l'attend
n=$(cat "$EC_D/s" 2>/dev/null || echo 0); n=$((n + 1)); echo $n > "$EC_D/s"
if [ -e "$EC_D/power" ] && grep -q "appui COURT" "$EC_D/home/ecran.txt" 2>/dev/null; then
	echo off > "$EC_D/ecran"; rm -f "$EC_D/power"; printf -- '-430000\n' > "$EC_D/run/zbatt/current_now"
fi
v=$(cat "$EC_D/ecran"); [ "$v" = on ] && echo enabled > "$EC_D/sys/class/drm/card0-DSI-1/enabled" || echo disabled > "$EC_D/sys/class/drm/card0-DSI-1/enabled"
EOF
	chmod +x "$d/bin/devmem" "$d/bin/sleep"
	[ "$2" = on ] && echo enabled > "$d/sys/class/drm/card0-DSI-1/enabled" || echo disabled > "$d/sys/class/drm/card0-DSI-1/enabled"
	mkdir -p "$d/home"
}
joue() {	# joue DOSSIER : lance ecran.sh dans la fausse racine
	local d=$1
	EC_D=$d EC_SYS=$d/sys EC_RUN=$d/run EC_PROC=$d/proc EC_DEVMEM=$d/bin/devmem EC_SUDO= \
		EC_OUT=$d/home/ecran.txt EC_SLEEP=$d/bin/sleep EC_ATTENTE=5 HOME=$d/home \
		bash "$E" > "$d/sortie" 2>&1 && echo 0 > "$d/code" || echo $? > "$d/code"
}

echo "== B. un relevé complet, joué à vide"
d=$T/b; racine "$d" on; touch "$d/power"
export EC_D=$d
joue "$d"
R=$d/home/ecran.txt
attendu oui "code 0" test "$(cat "$d/code")" = 0
attendu oui "~/ecran.txt finit par FIN" test "$(tail -n 1 "$R")" = FIN
attendu oui "phase A, écran on, puis phase B, écran off" bash -c 'awk "/^== A : écran on/{a=NR} /^== B : écran off/{b=NR} END{exit !(a && b && a<b)}" "$1"' _ "$R"
attendu oui "courant moyen A -440000 µA, B -430000 µA" bash -c 'grep -qF "A courant moyen : -440000 µA (6 lectures)" "$1" && grep -qF "B courant moyen : -430000 µA (6 lectures)" "$1"' _ "$R"
attendu oui "rétroéclairage relevé (bl_power, brightness, actual_brightness)" bash -c '[ "$(grep -cE "backlight/bx-panel/(bl_power|brightness|actual_brightness) = " "$1")" = 6 ]' _ "$R"
attendu oui "DRM, paramètres de bx_decon, tactile, zenergie relevés" bash -c 'grep -qF "class/drm/card0-DSI-1/enabled = " "$1" && grep -qF "module/bx_decon/parameters/panel_sleep = N" "$1" && grep -qF "sec_ts : inhibited = 0" "$1" && grep -qF "zenergie-b1lte = " "$1"' _ "$R"
attendu oui "déclenchement TE décodé (0x1281 : actif, démasqué)" grep -qF "A déclenchement TE : actif, démasqué (0x00001281)" "$R"
attendu oui "DECON occupé : 50 sur 100" grep -qF "A DECON occupé : 50 sur 100 lectures" "$R"
attendu oui "FRAME_COUNT : trames par seconde calculées" grep -qE "A FRAME_COUNT : 0x[0-9a-f]{8} puis 0x[0-9a-f]{8} en 5 s, soit [0-9]+ par seconde" "$R"
attendu oui "DPHY_STATUS décodé (0x10f)" grep -qF "DSIM DPHY_STATUS 0x0000010f : voies de données à l'arrêt 15/15, horloge à l'arrêt 1, ULPS horloge 0" "$R"
attendu oui "les 9 registres nommés, dans les deux phases" bash -c '[ "$(grep -cE "^  (GLOBAL_CONTROL|SHADOW_REG_UPDATE_REQ|HW_SW_TRIG_CONTROL|DATA_PATH_CONTROL_0|FRAME_COUNT|LINK_STATUS1|MIPI_STATUS|DPHY_STATUS|CLK_CTRL) \(0x" "$1")" = 18 ]' _ "$R"
attendu oui "devmem : seulement des lectures (ADRESSE 32)" bash -c '[ -s "$1" ] && ! grep -qvE "^0x190(30(000|060|070|214|2a0)|80(00c|018|01c|020)) 32$" "$1"' _ "$d/devmem.log"
attendu oui "faux /sys et /run inchangés (hors enabled, que le faux sleep tient)" bash -c 'test "$(cat "$1/sys/class/backlight/bx-panel/brightness")" = 291 && test "$(cat "$1/run/zbatt/online")" = 0 && test "$(cat "$1/sys/module/bx_decon/parameters/panel_sleep")" = N' _ "$d"

echo "== C. arrêts"
d=$T/c1; racine "$d" on; export EC_D=$d; joue "$d"
attendu oui "écran jamais éteint : ARRET, FIN, code 1" bash -c 'grep -q "^ARRET : l.écran n.a pas été vu éteint" "$1/home/ecran.txt" && test "$(tail -n 1 "$1/home/ecran.txt")" = FIN && test "$(cat "$1/code")" = 1' _ "$d"
d=$T/c2; racine "$d" off; export EC_D=$d; joue "$d"
attendu oui "écran jamais allumé : ARRET, FIN, aucun relevé" bash -c 'grep -q "^ARRET : l.écran n.est pas vu allumé" "$1/home/ecran.txt" && test "$(tail -n 1 "$1/home/ecran.txt")" = FIN && ! grep -q "^== A" "$1/home/ecran.txt"' _ "$d"
d=$T/c3; racine "$d" on; touch "$d/power" "$d/devmem.ko"; printf '1\n' > "$d/run/zbatt/online"; export EC_D=$d; joue "$d"
attendu oui "devmem illisible : « illisible », FIN quand même" bash -c 'grep -qF "GLOBAL_CONTROL (0x19030000) = illisible" "$1/home/ecran.txt" && grep -qF "FRAME_COUNT : illisible" "$1/home/ecran.txt" && test "$(tail -n 1 "$1/home/ecran.txt")" = FIN' _ "$d"
attendu oui "câble branché signalé" grep -qF "ATTENTION : câble branché" "$d/home/ecran.txt"

echo "---"
if [ "$ko" -eq 0 ]; then echo "TOUT OK ($ok contrôles)"; else echo "$ko KO, $ok OK"; exit 1; fi

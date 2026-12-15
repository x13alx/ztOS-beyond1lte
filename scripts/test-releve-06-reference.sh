#!/bin/bash
# test-releve-06-reference.sh : essai à vide du relevé de référence de la 0.6
# (scripts/telephone/releve-06-reference.sh), sans téléphone. Écrit pour ztOS
# beyond1lte, 2026-12-14 (0.6, shell 2).
#   1. le texte : syntaxe, lecture seule (aucune écriture, aucun sudo, rien de
#      lancé ni d'arrêté), borne assemblée ;
#   2. les fonctions de calcul sur un FAUX /proc dont les compteurs avancent
#      d'une quantité connue : réveils et tics par processus, globaux,
#      interruptions, masquage ;
#   3. le relevé entier sur ce Linux (fenêtres de 1 s) : sections, ordre, borne ;
#   4. le parcours d'une appli (APPLIS=1) : un processus lancé à la consigne
#      « OUVRE », arrêté à la consigne « FERME » (seulement le processus de cet
#      essai, par son numéro).
# Dans WSL : bash scripts/test-releve-06-reference.sh. Sans root. 40 s environ.
set -u
ICI=$(cd "$(dirname "$0")" && pwd)
S=$ICI/telephone/releve-06-reference.sh
T=$(mktemp -d /tmp/releve-06.XXXXXX)
APPLI=
nettoie() {
	[ -n "$APPLI" ] && kill "$APPLI" 2>/dev/null
	rm -rf "${T:?}"
}
trap nettoie EXIT
OK=0 KO=0
verifie() { if eval "$2"; then OK=$((OK + 1)); echo "OK $1"; else KO=$((KO + 1)); echo "KO $1"; fi; }

# ---------- 1. le texte ----------
verifie "syntaxe" 'bash -n "$S"'
# le code sans commentaires, sans les redirections permises ni les textes à chevrons
sed -e 's/^[[:space:]]*#.*$//' -e 's/2>&1//g' -e 's/2>\/dev\/null//g' -e 's/>\/dev\/null//g' \
	-e 's/<MAC>//g' -e 's/<N>//g' -e 's/ -> / vers /g' "$S" > "$T/code"
verifie "lecture seule : aucune redirection vers un fichier" '! grep -nE "(^|[^-<=0-9])>>?[[:space:]]*[\"/\$~.A-Za-z]" "$T/code"'
verifie "lecture seule : ni sudo, ni devmem, ni rm, mv, cp, tee, dd, mkdir, touch, chmod, kill, mount" '! grep -nwE "sudo|devmem|rm|mv|cp|tee|dd|mkdir|touch|chmod|chown|kill|pkill|mount|umount|insmod|modprobe|rfkill" "$T/code"'
verifie "lecture seule : systemctl seulement en lecture (is-active, is-system-running, --failed)" '! grep -n "systemctl" "$T/code" | grep -vE "systemctl (is-active|is-system-running|--failed)"'
verifie "rien de sensible n est lu : ni journal, ni zmodemd, ni ligne de commande entière, ni numéros de série" '! grep -nE "journalctl|dmesg|/run/zmodemd|serialno|androidboot|/efs|cat /proc/cmdline|ip (addr|link)|bluetoothctl" "$T/code"'
verifie "la ligne de commande du noyau : seulement les mots zboot.*" '[ "$(grep -c "/proc/cmdline" "$T/code")" = 1 ] && grep "/proc/cmdline" "$T/code" | grep -qF "< /proc/cmdline | grep '"'"'^zboot\.'"'"'"'
verifie "borne assemblée à l exécution (absente du texte), affichée après le masque" '! grep -q "FIN_RELEVE_06_REFERENCE\"\?$" "$T/code" && tail -n 1 "$S" | grep -qx "echo \"\$F\"" && grep -q "^} < /dev/null 2>&1 | masque$" "$S"'
verifie "l entrée du relevé est /dev/null (le script arrive par l entrée de bash -s : rien ne doit la lire)" 'grep -q "^} < /dev/null " "$S"'

# ---------- 2. les fonctions, sur un faux /proc ----------
# shellcheck disable=SC1090
( RELEVE_06_FONCTIONS=1; . "$S" >/dev/null 2>&1; declare -f masque ecart2 photo globaux irq un ) > "$T/fonctions.sh"
verifie "les fonctions se chargent sans lancer le relevé" '[ "$(grep -c "^[a-z0-9_]* ()" "$T/fonctions.sh")" = 6 ]'
# faux_proc V1 N1 V1B T1 V2 T2 CTXT INTR PROC OCC IRQ : un processus 100 à deux fils
# (nom du fil principal « appli », du second « [pango] »), un processus 200
faux_proc() {
	local p=$T/proc; rm -rf "${p:?}"; mkdir -p "$p/100/task/100" "$p/100/task/101" "$p/200/task/200"
	printf 'Name:\tappli\nTgid:\t100\nPid:\t100\nvoluntary_ctxt_switches:\t%s\nnonvoluntary_ctxt_switches:\t%s\n' "$1" "$2" > "$p/100/task/100/status"
	printf 'Name:\t[pango]\nTgid:\t100\nPid:\t101\nvoluntary_ctxt_switches:\t%s\nnonvoluntary_ctxt_switches:\t0\n' "$3" > "$p/100/task/101/status"
	printf 'Name:\tdemon\nTgid:\t200\nPid:\t200\nvoluntary_ctxt_switches:\t%s\nnonvoluntary_ctxt_switches:\t0\n' "$5" > "$p/200/task/200/status"
	# /proc/PID/stat : champs 14 et 15 = utime et stime ; nom entre parenthèses, avec une espace
	echo "100 (mon appli) S 1 100 100 0 -1 4194304 10 0 0 0 $4 5 0 0 20 0 2 0 100 1000 100" > "$p/100/stat"
	echo "200 (demon) S 1 200 200 0 -1 4194304 10 0 0 0 $6 0 0 0 20 0 1 0 100 1000 100" > "$p/200/stat"
	printf 'cpu  %s 0 0 1000 0 0 0 0 0 0\ncpu0 1 0 0 1 0 0 0 0 0 0\nintr %s 1 2 3\nctxt %s\nprocesses %s\n' "${10}" "$8" "$7" "$9" > "$p/stat"
	printf '           CPU0       CPU1\n 11:   %s   10   GICv3  30 Level     arch_timer\n 55:   7   0   GICv3  99 Level     i2c-exynos5\nIPI0:   3   4   Rescheduling interrupts\n' "${11}" > "$p/interrupts"
}
f() { ( . "$T/fonctions.sh"; RELEVE_06_PROC=$T/proc; PR=$T/proc; "$@" ); }
faux_proc 1000 7 50 40 300 9 5000 80000 900 2000 100
p0=$(f photo); g0=$(f globaux); i0=$(f irq)
faux_proc 1060 9 90 55 300 9 5800 81200 912 2150 400
p1=$(f photo); g1=$(f globaux); i1=$(f irq)
verifie "photo : une ligne P par processus (fils sommés, nom du fil principal) et une ligne C par processus" \
	'[ "$(grep "^P 100 " <<<"$p1")" = "P 100 1150 9 2 appli" ] && [ "$(grep "^P 200 " <<<"$p1")" = "P 200 300 0 1 demon" ] && [ "$(grep "^C 100 " <<<"$p1")" = "C 100 60 mon appli" ] && [ "$(grep -c . <<<"$p1")" = 4 ]'
r=$(f ecart2 "$(awk '$1 == "P" { print $2, $3, $4, $5, $6 }' <<<"$p0")" "$(awk '$1 == "P" { print $2, $3, $4, $5, $6 }' <<<"$p1")")
verifie "réveils par processus : 60 + 40 = 100 pour l appli ; le démon immobile n est pas listé" '[ "$r" = "100 100 9 2 appli" ]'
r=$(f ecart2 "$(awk '$1 == "C" { print $2, $3, $4 }' <<<"$p0")" "$(awk '$1 == "C" { print $2, $3, $4 }' <<<"$p1")")
verifie "temps processeur par processus : 15 tics pour l appli" '[ "$r" = "15 100 mon" ] || [ "$r" = "15 100 mon appli" ]'
r=$(f ecart2 "$g0" "$g1" | tr '\n' ' ')
verifie "globaux : intr 1200, ctxt 800, tot 150, occ 150, processes 12, les plus grands d abord" '[ "$r" = "1200 intr 800 ctxt 150 tot 150 occ 12 processes " ] || [ "$r" = "1200 intr 800 ctxt 150 occ 150 tot 12 processes " ]'
r=$(f ecart2 "$i0" "$i1")
verifie "interruptions : seule la ligne qui a bougé (11:, +300, avec son nom)" 'grep -q "^300 11: .*arch_timer$" <<<"$r" && [ "$(grep -c . <<<"$r")" = 1 ]'
r=$(printf 'wlan0 AA:BB:CC:DD:EE:FF imei 356789104321987 court 1234567890123 fin\n' | f masque)	# (adresse inventée, admise par publier-vitrine.sh ; en majuscules : la casse aussi est masquée)
verifie "masque : adresse MAC et suite de 14 chiffres ou plus masquées, 13 chiffres gardés" '[ "$r" = "wlan0 <MAC> imei <N> court 1234567890123 fin" ]'

# ---------- 3. le relevé entier, sur ce Linux ----------
D=1 bash "$S" > "$T/sortie.txt" 2> "$T/erreurs.txt"; rc=$?
verifie "relevé entier : code 0, rien sur la sortie d erreur" '[ "$rc" = 0 ] && [ ! -s "$T/erreurs.txt" ]'
verifie "dernière ligne : la borne, seule" '[ "$(tail -n 1 "$T/sortie.txt")" = FIN_RELEVE_06_REFERENCE ] && [ "$(grep -c FIN_RELEVE_06_REFERENCE "$T/sortie.txt")" = 1 ]'
attendu="contexte
démarrage
mémoire :
mémoire par service
processus :
mémoire de la session
températures
fréquences
fenêtre 1
fenêtre 2
fin :"
bon=1; n=0
while IFS= read -r a; do
	n=$((n + 1)); l=$(grep '^===== ' "$T/sortie.txt" | sed -n "${n}p")
	case "$l" in "===== $a"*) ;; *) bon=0; echo "   section $n : « $l », attendu « $a… »" ;; esac
done <<<"$attendu"
verifie "les onze sections, dans l ordre" '[ "$bon" = 1 ] && [ "$(grep -c "^===== " "$T/sortie.txt")" = 11 ]'
verifie "chaque fenêtre : globaux, interruptions, softirqs, réveils et tics par processus, compte des processus" \
	'[ "$(grep -c "^-- globaux" "$T/sortie.txt")" = 2 ] && [ "$(grep -c "^-- interruptions" "$T/sortie.txt")" = 2 ] && [ "$(grep -c "^-- réveils par processus" "$T/sortie.txt")" = 2 ] && [ "$(grep -c "^-- temps processeur par processus" "$T/sortie.txt")" = 2 ] && [ "$(grep -c "^-- processus présents : [0-9]* avant, [0-9]* après" "$T/sortie.txt")" = 2 ]'
verifie "fenêtre : des tics ont été comptés (ligne « tot »)" 'sed -n "/^===== fenêtre 1/,/^-- interruptions/p" "$T/sortie.txt" | grep -qE "^[0-9]+ tot$"'
verifie "mémoire de la session : l en-tête, puis au moins un processus avec son PSS" 'sed -n "/^===== mémoire de la session/,/^===== températures/p" "$T/sortie.txt" | grep -qE "^[0-9]+ [^ ]+ [0-9]+ [0-9]+ [0-9]+ "'
verifie "aucune adresse MAC ni suite de 14 chiffres dans la sortie" '! grep -qE "([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}|[0-9]{14,}" "$T/sortie.txt"'
verifie "sans APPLIS : aucune consigne" '! grep -q "^CONSIGNE" "$T/sortie.txt"'

# ---------- 4. le parcours d une appli ----------
: > "$T/appli.txt"
# le guetteur est lancé AVANT le relevé : il fait partie des processus « d avant »
( for _ in $(seq 1 240); do
	if grep -q "OUVRE UNE APPLI" "$T/appli.txt" && [ ! -e "$T/appli.pid" ]; then sleep 300 & echo $! > "$T/appli.pid"; fi
	if grep -q "FERME L.APPLI" "$T/appli.txt" && [ -s "$T/appli.pid" ]; then kill "$(cat "$T/appli.pid")" 2>/dev/null; break; fi
	sleep 0.5
done ) &
guetteur=$!
APPLIS=1 D=1 POSE=1 bash "$S" > "$T/appli.txt" 2>&1; rc=$?
APPLI=$(cat "$T/appli.pid" 2>/dev/null); wait "$guetteur" 2>/dev/null
verifie "APPLIS=1 : code 0, borne en dernière ligne" '[ "$rc" = 0 ] && [ "$(tail -n 1 "$T/appli.txt")" = FIN_RELEVE_06_REFERENCE ]'
o=$(grep -n "^CONSIGNE 1/1 : OUVRE UNE APPLI" "$T/appli.txt" | cut -d: -f1); c=$(grep -n "^CONSIGNE 1/1 : FERME L.APPLI" "$T/appli.txt" | cut -d: -f1)
verifie "APPLIS=1 : les deux consignes, une fois chacune, dans l ordre (ouvre, puis ferme)" '[ "$(grep -c "^CONSIGNE" "$T/appli.txt")" = 2 ] && [ -n "$o" ] && [ -n "$c" ] && [ "$o" -lt "$c" ]'
verifie "APPLIS=1 : le processus lancé est vu comme l appli (sleep, son numéro)" 'grep -q "^===== appli 1 : processus neufs : .*sleep($APPLI)" "$T/appli.txt"'
verifie "APPLIS=1 : mémoire de la session et une fenêtre, appli ouverte" 'grep -q "^-- mémoire de la session, appli ouverte" "$T/appli.txt" && grep -q "^===== fenêtre appli 1, ouverte" "$T/appli.txt"'
verifie "APPLIS=1 : la fermeture est vue" 'grep -qE "^appli 1 : fermée après [0-9]+ s$" "$T/appli.txt"'
APPLI=

echo "== $OK OK, $KO KO"
[ "$KO" = 0 ]

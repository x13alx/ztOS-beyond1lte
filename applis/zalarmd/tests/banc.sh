#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Banc de zalarmd, sans téléphone et sans RTC. Écrit pour ztOS beyond1lte,
# 2026-12-14 (ligne 6.8 de la 0.6, etude-06-horloge.md § 6, lot H7).
#
#   applis/zalarmd/tests/banc.sh [--rapide]
#   (par scripts/test-zalarmd.sh, qui pose d'abord le banc natif du shell 3)
#
# Le vrai service tourne, en variante de banc (-DZA_BANC) : son heure murale
# est décalée par un fichier, ce qui permet de la faire sauter sans toucher
# à l'heure du PC. Tout le reste est le code de l'image : minuteries du
# noyau, base SQLite, socket, tube de ztMETRO (un faux), tuile, lecteur de
# son (un faux). Rien n'est écrit hors d'un dossier temporaire.
#
# Il compile lui-même ce qu'il essaie, dans son dossier temporaire : le
# programme de l'image, sa variante de banc et l'essai unitaire.
#
# Natif (gcc du PC), sans root. Durée : environ 2 min ; --rapide : les
# parties sans attente seulement (5 s).
#
# ZA_SANITIZE : options en plus pour tout ce qui est compilé (par exemple
# « -fsanitize=address,undefined -fno-omit-frame-pointer » ou
# « -fsanitize=thread ») ; tout rapport d'un sanitizer dans le journal du
# service est alors une faute (section « sanitizers », à la fin).
set -u

ICI=$(cd "$(dirname "$0")/.." && pwd)
RAPIDE=
[ "${1:-}" = --rapide ] && RAPIDE=1
T=$(mktemp -d); trap 'fin_du_banc' EXIT
B=$T/b
mkdir -p "$B/banc"
CC=${CC:-cc}
SAN=${ZA_SANITIZE:-}
DRAPEAUX="-O2 -g -std=c11 -D_GNU_SOURCE -Wall -Wextra -Wshadow -Wformat=2 -Werror $SAN"
[ -n "$SAN" ] && DRAPEAUX="${DRAPEAUX/-O2/-O1}"
export ASAN_OPTIONS="detect_leaks=1:abort_on_error=0:halt_on_error=0:log_path=$T/san"
export UBSAN_OPTIONS="print_stacktrace=1:halt_on_error=0:log_path=$T/san"
export TSAN_OPTIONS="halt_on_error=0:log_path=$T/san"
SRC_D=$(ls "$ICI"/*.c | grep -v '/zalarm\.c$')
# les pièces communes dont zalarmd se sert (zc-base, zc-util), avec les
# options du Makefile commun : elles ne sont pas à nous, pas de -Werror
COMMUN=$ICI/../commun
DRAPEAUX="$DRAPEAUX -I$COMMUN"
mkdir -p "$B/commun"
# shellcheck disable=SC2086
$CC -O2 -g -std=c11 -D_GNU_SOURCE -Wall $SAN -I"$COMMUN" -c -o "$B/commun/zc-base.o" "$COMMUN/zc-base.c" &&
	$CC -O2 -g -std=c11 -D_GNU_SOURCE -Wall $SAN -I"$COMMUN" -c -o "$B/commun/zc-util.o" "$COMMUN/zc-util.c" &&
	$CC $DRAPEAUX -o "$B/zalarmd" $SRC_D "$B/commun/zc-base.o" "$B/commun/zc-util.o" -lsqlite3 &&
	$CC $DRAPEAUX -DZA_BANC -o "$B/banc/zalarmd" $SRC_D "$B/commun/zc-base.o" "$B/commun/zc-util.o" -lsqlite3 &&
	$CC $DRAPEAUX -o "$B/banc/zalarm" "$ICI/zalarm.c" "$ICI/champs.c" &&
	$CC $DRAPEAUX -I"$ICI" -o "$B/banc/test-echeance" "$ICI/tests/test-echeance.c" "$ICI/echeance.c" "$ICI/champs.c" "$ICI/temps.c" ||
	{ echo "banc : compilation en échec"; echo "== 0 OK, 1 KO"; exit 1; }
PID=
FAUTES=0
ESSAIS=0

fin_du_banc() {
	[ -n "$PID" ] && kill -9 "$PID" 2>/dev/null
	[ -n "${PID_CTL:-}" ] && kill "$PID_CTL" 2>/dev/null
	[ -n "${PID_VEILLE:-}" ] && kill "$PID_VEILLE" 2>/dev/null
	if [ "$FAUTES" -ne 0 ]; then
		echo "---- journal du service ----"; cat "$T/journal"
		echo "---- tube de ztMETRO ----"; cat "$T/ctl.log"
	fi
	rm -rf "${T:?}"
}

export XDG_RUNTIME_DIR=$T/run XDG_DATA_HOME=$T/donnees HOME=$T/maison
export ZALARMD_BANC_DECALAGE=$T/decalage ZALARMD_BANC_BOOTID=$T/bootid
export ZALARMD_BANC_ETC=$T/etc ZALARMD_BANC_SYNC=$T/synchronise ZALARMD_BANC_ZCLOCK=$T/zclock
export ZALARMD_BANC_SONS=$T/sons ZALARMD_BANC_JOUEUR=$T/joueur ZALARMD_BANC_MODEM=$T/modem/status
export ZALARMD_BANC_VIBLOG=$T/vib.log	# le vibreur : une ligne « vibre » au lieu du moteur
unset TZ LISTEN_FDS LISTEN_PID
export LANG=fr_FR.UTF-8	# le français par défaut ; les autres langues par la configuration (12 ter)
mkdir -p "$T/run" "$T/maison/.config/ztmetro" "$T/etc" "$T/sons" "$T/modem"
chmod 700 "$T/run"
echo Europe/Paris > "$T/etc/fuseau"
echo 0 > "$T/decalage"
echo demarrage-un > "$T/bootid"
: > "$T/sons/ztos-alarme.wav"; : > "$T/sons/autre.wav"
: > "$T/journal"; : > "$T/ctl.log"; : > "$T/son.log"; : > "$T/vib.log"
# le faux lecteur : note ce qu'on lui demande, puis « joue » longtemps ; en
# panne (fichier joueur.panne), il note « panne » et s'arrête en faute (Z1)
printf '#!/bin/bash\nif [ -e "%s/joueur.panne" ]; then echo panne >> "%s"; sleep 0.3; exit 1; fi\necho "joue $*" >> "%s"\nexec -a "joueur-%s" sleep 600\n' \
	"$T" "$T/son.log" "$T/son.log" "$T" > "$T/joueur"
chmod +x "$T/joueur"
# le faux ztMETRO : un tube tenu ouvert, tout ce qui y arrive est noté
mkfifo -m 600 "$T/run/ztmetro.ctl"
exec 9<>"$T/run/ztmetro.ctl"
cat <&9 >> "$T/ctl.log" &
PID_CTL=$!

bon() { ESSAIS=$((ESSAIS + 1)); }
faute() { ESSAIS=$((ESSAIS + 1)); FAUTES=$((FAUTES + 1)); echo "FAUTE : $*"; }
# verifie LIBELLE COMMANDE… : la commande doit réussir
verifie() { local quoi=$1; shift; if "$@" > /dev/null 2>&1; then bon; else faute "$quoi"; fi; }
# egal LIBELLE VU VOULU
egal() { if [ "$2" = "$3" ]; then bon; else faute "$1 : « $2 » au lieu de « $3 »"; fi; }
z() { "$B/banc/zalarm" "$@"; }
# champ LIGNE CLE : la valeur d'un champ
champ() { printf '%s\n' "$1" | tr '|' '\n' | sed -n "s/^$2=//p" | head -n 1; }
etat() { champ "$(z status | head -n 1)" "$1"; }
alarme() { champ "$(z list | grep "^id=$1|")" "$2"; }
minuteur() { champ "$(z timer list | grep "^id=$1|")" "$2"; }
# attend SECONDES COMMANDE… : vrai dès que la commande réussit
attend() {
	local fin=$((SECONDS + $1)); shift
	until "$@" > /dev/null 2>&1; do
		[ "$SECONDS" -ge "$fin" ] && return 1
		sleep 0.1
	done
}
sonne() { [ "$(etat sonne)" = "$1" ]; }
dans() { grep -q -F -- "$1" "$2"; }
# le faux lecteur de ce banc tourne-t-il ? (son nom porte le dossier du banc)
joue_encore() { pgrep -f "^joueur-$T" > /dev/null; }
muet() { ! joue_encore; }
epoch() { TZ=$1 date -d "$2" +%s; }
# regle FUSEAU "AAAA-MM-JJ HH:MM:SS" : l'heure du service saute à cet instant
regle() {
	echo $(($(epoch "$1" "$2") - $(date +%s))) > "$T/decalage.neuf"
	mv "$T/decalage.neuf" "$T/decalage"
	if [ -n "$PID" ]; then kill -USR1 "$PID"; sleep 0.3; fi
}
lance() {
	"$B/banc/zalarmd" "$@" 2>> "$T/journal" &
	PID=$!
	attend 5 z version || faute "le service ne répond pas"
}
# tue [SIGNAL] : arrête le service, garde son code dans CODE
tue() {
	kill "-${1:-TERM}" "$PID"
	wait "$PID" 2> /dev/null; CODE=$?
	PID=
}
# lance_par_socket : comme systemd, le socket est donné au service (LISTEN_FDS)
lance_par_socket() {
	python3 - "$XDG_RUNTIME_DIR/zalarmd.sock" "$B/banc/zalarmd" 2>> "$T/journal" <<'PY' &
import os, socket, sys
chemin, prog = sys.argv[1], sys.argv[2]
try:
    os.unlink(chemin)
except FileNotFoundError:
    pass
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.bind(chemin)
s.listen(8)
if s.fileno() != 3:
    os.dup2(s.fileno(), 3)
os.set_inheritable(3, True)
os.environ["LISTEN_FDS"] = "1"
os.environ["LISTEN_PID"] = str(os.getpid())
os.execv(prog, [prog])
PY
	PID=$!
}
sql() { python3 -c 'import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); print(c.execute(sys.argv[2]).fetchone()[0]); c.commit()' "$T/donnees/ztos/zalarmd/zalarmd.db" "$1"; }

echo "== 0. essai unitaire"
"$B/banc/test-echeance" || FAUTES=$((FAUTES + 1))

echo "== 1. lancement, état, base"
regle Europe/Paris "2027-01-04 06:59:50"	# un lundi
lance
egal "version" "$(champ "$(z version | head -n 1)" version)" 1
egal "aucune alarme" "$(etat prochaine)" 0
egal "rien ne sonne" "$(etat sonne)" 0
egal "heure non sûre" "$(etat heure_sure)" 0
: > "$T/synchronise"
egal "heure sûre (timesyncd)" "$(etat heure_sure)" 1
rm -f "${T:?}/synchronise"
printf 'mode=on\netat=regle\n' > "$T/zclock"
egal "heure sûre (zclock-b1lte)" "$(etat heure_sure)" 1
echo "   réveil depuis la veille sur ce PC : $(etat reveil)"
if [ "$(id -u)" != 0 ]; then
	egal "sans CAP_WAKE_ALARM : status le dit" "$(etat reveil)" sans-droit
	verifie "sans CAP_WAKE_ALARM : le journal le dit" dans "IMPOSSIBLE, CAP_WAKE_ALARM refusée" "$T/journal"
fi
verifie "aucune échéance : pas de fichier pour la veille" test ! -e "$T/run/zalarmd-prochaine"
egal "droits de la base" "$(stat -c %a "$T/donnees/ztos/zalarmd/zalarmd.db")" 600
egal "droits du dossier" "$(stat -c %a "$T/donnees/ztos/zalarmd")" 700
egal "droits du socket" "$(stat -c %a "$T/run/zalarmd.sock")" 600
egal "version du schéma" "$(sql 'PRAGMA user_version')" 1
egal "mode du journal" "$(sql 'PRAGMA journal_mode')" wal
verifie "pas de fichier WAL au repos" test ! -e "$T/donnees/ztos/zalarmd/zalarmd.db-wal"

echo "== 2. refus"
egal "heure fausse" "$(z set h=25 m=0 | tail -n 1)" "err h"
egal "heure absente" "$(z set m=0 | tail -n 1)" "err h"
egal "son en option" "$(z set h=1 m=1 son=-x | tail -n 1)" "err son"
egal "son dans un dossier relatif" "$(z set h=1 m=1 son=a/b.wav | tail -n 1)" "err son"
egal "date passée" "$(z set h=1 m=1 date=20200101 | tail -n 1)" "err passe"
egal "date et jours" "$(z set h=1 m=1 date=20280101 jours=1 | tail -n 1)" "err date"
egal "date fausse" "$(z set h=1 m=1 date=20270230 | tail -n 1)" "err date"
egal "classe pas encore faite" "$(z set h=1 m=1 classe=rappel | tail -n 1)" "err classe"
egal "champ inconnu" "$(z set h=1 m=1 truc=1 | tail -n 1)" "err champ"
egal "clé réservée" "$(z set h=1 m=1 'cle=#9' | tail -n 1)" "err cle"
egal "propriétaire faux" "$(z set h=1 m=1 proprio=A/B | tail -n 1)" "err proprio"
egal "alarme inconnue" "$(z delete id=999 | tail -n 1)" "err inconnue"
egal "commande inconnue" "$(z bidon | tail -n 1)" "err commande"
egal "rien d'écrit par les refus" "$(etat alarmes)" 0

if [ -z "$RAPIDE" ]; then
echo "== 3. alarme répétée : sonne, se tait, reportée, arrêtée"
R=$(z set h=7 m=0 jours=1 "libelle=Réveil | test" report=10)
egal "création" "$(champ "$R" id)" 1
egal "prochaine sonnerie" "$(champ "$R" prochaine)" "$(epoch Europe/Paris '2027-01-04 07:00:00')"
egal "libellé gardé" "$(alarme 1 libelle)" "Réveil %7C test"
egal "clé donnée par le service" "$(alarme 1 cle)" "#1"
verifie "tuile : heure" dans "value=07:00" "$T/run/ztos-live/zthorloge"
verifie "tuile : jour et date" dans "line=lundi 4" "$T/run/ztos-live/zthorloge"
verifie "fichier pour la veille : l'alarme" dans "alarme=$(epoch Europe/Paris '2027-01-04 07:00:00')" "$T/run/zalarmd-prochaine"
verifie "fichier pour la veille : l'état du réveil" grep -qE '^reveil=(alarm|sans-droit|sans-rtc|rtc-sans-reveil)$' "$T/run/zalarmd-prochaine"
verifie "elle sonne à 07:00" attend 15 sonne a1
verifie "écran rallumé" dans "screen on" "$T/ctl.log"
verifie "écran d'alarme demandé" dans "alarm_screen a1" "$T/ctl.log"
verifie "son lancé au volume de la sonnerie" attend 3 dans "joue --volume 0.70 $T/sons/ztos-alarme.wav" "$T/son.log"
verifie "vibreur lancé (vib=1, défaut)" attend 3 dans vibre "$T/vib.log"
egal "status : vibreur en marche" "$(etat vib)" 1
egal "son en cours" "$(etat son)" 1
egal "snooze refusé hors sonnerie d'une autre" "$(z snooze id=999 | tail -n 1)" "err inconnue"
z quiet > /dev/null
egal "quiet : le son se tait" "$(etat son)" 0
egal "quiet : elle reste à l'écran" "$(etat sonne)" a1
verifie "quiet : le lecteur est arrêté" attend 3 muet
egal "report" "$(z snooze id=1 | tail -n 1)" ok
egal "reportée : ne sonne plus" "$(etat sonne)" 0
verifie "écran d'alarme rendu" dans "alarm_screen end" "$T/ctl.log"
REP=$(alarme 1 reporte)
verifie "reportée de 10 min" test "$REP" -ge "$(epoch Europe/Paris '2027-01-04 07:10:00')" -a "$REP" -le "$(epoch Europe/Paris '2027-01-04 07:10:20')"
egal "prochaine = le report" "$(etat prochaine)" "$REP"
regle Europe/Paris "2027-01-04 07:09:57"
verifie "elle resonne après le report" attend 30 sonne a1
egal "arrêt" "$(z stop id=1 | tail -n 1)" ok
egal "arrêtée : ne sonne plus" "$(etat sonne)" 0
egal "répétée : reste active" "$(alarme 1 active)" 1
egal "prochaine : lundi suivant" "$(alarme 1 prochaine)" "$(epoch Europe/Paris '2027-01-11 07:00:00')"
egal "stop refusé hors sonnerie" "$(z stop id=1 | tail -n 1)" "err etat"
verifie "tuile : le lundi suivant" dans "line=lundi 11" "$T/run/ztos-live/zthorloge"

echo "== 4. sauts d'heure"
regle Europe/Paris "2027-01-11 07:05:00"
verifie "sautée de 5 min : sonne quand même" attend 3 sonne a1
z stop id=1 > /dev/null
: > "$T/ctl.log"
regle Europe/Paris "2027-01-18 09:00:00"
sleep 0.5
egal "sautée de 2 h : ne sonne pas" "$(etat sonne)" 0
verifie "sautée de 2 h : notification" dans "notify Horloge|Réveil   test|L'alarme de 07:00 n'a pas sonné." "$T/ctl.log"
egal "après une manquée : lundi suivant" "$(alarme 1 prochaine)" "$(epoch Europe/Paris '2027-01-25 07:00:00')"
regle Europe/Paris "2027-01-18 06:00:00"
egal "heure reculée : rien ne sonne" "$(etat sonne)" 0
egal "heure reculée : l'alarme du jour n'est pas sautée" "$(alarme 1 prochaine)" "$(epoch Europe/Paris '2027-01-18 07:00:00')"

echo "== 5. alarme d'une fois, son choisi, volume"
printf 'ring_volume = 40\n' > "$T/maison/.config/ztmetro/config"
: > "$T/son.log"
regle Europe/Paris "2027-01-18 06:00:57"
R=$(z set h=6 m=1 son=autre.wav libelle=Une)
ID=$(champ "$R" id)
egal "une fois : prochaine" "$(champ "$R" prochaine)" "$(epoch Europe/Paris '2027-01-18 06:01:00')"
verifie "une fois : sonne" attend 15 sonne "a$ID"
verifie "son choisi, volume réglé" attend 3 dans "joue --volume 0.40 $T/sons/autre.wav" "$T/son.log"
z stop "id=$ID" > /dev/null
egal "une fois : désactivée après l'arrêt" "$(alarme "$ID" active)" 0
egal "une fois : plus de prochaine" "$(alarme "$ID" prochaine)" 0
# volume de sonnerie à zéro : l'alarme sonne quand même ; son disparu : son par défaut
printf 'ring_volume = 0\n' > "$T/maison/.config/ztmetro/config"
: > "$T/son.log"
regle Europe/Paris "2027-01-18 06:01:57"
z set "id=$ID" m=2 active=1 son=disparu.wav > /dev/null
verifie "réactivée : sonne" attend 15 sonne "a$ID"
verifie "volume plancher, son par défaut" attend 3 dans "joue --volume 0.50 $T/sons/ztos-alarme.wav" "$T/son.log"
egal "suppression pendant la sonnerie" "$(z delete "id=$ID" | tail -n 1)" ok
egal "supprimée : ne sonne plus" "$(etat sonne)" 0
rm -f "${T:?}/maison/.config/ztmetro/config"

echo "== 6. changement de fuseau"
echo America/New_York > "$T/etc/fuseau.neuf"; mv "$T/etc/fuseau.neuf" "$T/etc/fuseau"
verifie "07:00 devient 07:00 à New York" attend 3 test "$(alarme 1 prochaine)" = "$(epoch America/New_York '2027-01-18 07:00:00')"
echo Europe/Paris > "$T/etc/fuseau.neuf"; mv "$T/etc/fuseau.neuf" "$T/etc/fuseau"
verifie "retour à Paris" attend 3 test "$(alarme 1 prochaine)" = "$(epoch Europe/Paris '2027-01-18 07:00:00')"

echo "== 7. phases de son : 5 min, puis reprise seule, trois fois au plus"
tue
egal "arrêt propre" "$CODE" 0
verifie "tuile retirée à l'arrêt" test ! -e "$T/run/ztos-live/zthorloge"
: > "$T/son.log"
regle Europe/Paris "2027-01-18 06:59:58"
z_report() { ZALARMD_BANC_SON_MS=1500 ZALARMD_BANC_MINUTE_MS=1000 lance; }
z_report
egal "alarmes relues au lancement" "$(etat alarmes)" 1
z set id=1 report=1 > /dev/null
verifie "sonne" attend 15 sonne a1
sleep 13
egal "quatre phases de son en tout" "$(grep -c joue "$T/son.log")" 4
egal "puis silence" "$(etat son)" 0
egal "toujours à l'écran" "$(etat sonne)" a1
z set id=1 report=10 > /dev/null
z stop id=1 > /dev/null

echo "== 8. service tué pendant la sonnerie, puis relancé"
tue
regle Europe/Paris "2027-01-25 06:59:58"
lance
verifie "sonne" attend 15 sonne a1
verifie "le lecteur tourne" attend 3 joue_encore
tue KILL
verifie "le lecteur ne survit pas au service" attend 3 muet
lance
egal "relancé : la sonnerie reprend" "$(etat sonne)" a1
egal "relancé : le son aussi" "$(etat son)" 1
z stop id=1 > /dev/null
# tué, puis relancé trop tard : la sonnerie n'est pas reprise
regle Europe/Paris "2027-02-01 06:59:58"
verifie "sonne" attend 15 sonne a1
tue KILL
regle Europe/Paris "2027-02-01 07:30:00"
lance
egal "relancé 30 min après : plus de sonnerie" "$(etat sonne)" 0
egal "et la suivante est armée" "$(alarme 1 prochaine)" "$(epoch Europe/Paris '2027-02-08 07:00:00')"

echo "== 8 bis. un appel passe avant l'alarme"
modem() { printf 'modem=en ligne\ncall=%s\n' "$1" > "$T/modem/status.neuf"; mv "$T/modem/status.neuf" "$T/modem/status"; }
modem active
regle Europe/Paris "2027-02-08 06:59:58"
verifie "elle sonne pendant l'appel" attend 15 sonne a1
sleep 1
egal "appel en cours : pas de son" "$(etat son)" 0
egal "appel en cours : status le dit" "$(etat appel)" 1
verifie "appel en cours : le journal le dit" dans "appel en cours : le son de l'alarme se tait" "$T/journal"
modem idle
verifie "appel fini : le son reprend" attend 5 sh -c "[ \"\$(\"$B/banc/zalarm\" status | tr '|' '\\n' | sed -n 's/^son=//p')\" = 1 ]"
egal "appel fini : status" "$(etat appel)" 0
z stop id=1 > /dev/null
modem active
egal "au repos, l'appel ne compte pas" "$(etat appel)" 0
modem idle

echo "== 8 ter. lecteur en panne pendant la sonnerie (revue Z1), écriture en base refusée (Z5)"
: > "$T/son.log"; : > "$T/ctl.log"
z set id=1 vib=0 > /dev/null
: > "$T/joueur.panne"
regle Europe/Paris "2027-02-15 06:59:58"
verifie "elle sonne" attend 15 sonne a1
verifie "quatre essais du lecteur : le premier, puis trois relances à 2 s" attend 15 \
	sh -c "[ \$(grep -c panne '$T/son.log') -ge 4 ]"
sleep 1
egal "pas plus de quatre essais" "$(grep -c panne "$T/son.log")" 4
verifie "« sans son » dit à l'écran" dans "notify Horloge|Alarme sans son|" "$T/ctl.log"
verifie "« sans son » dit au journal" dans "abandon ; vibreur en secours" "$T/journal"
egal "vibreur en secours (vib=0 pour cette alarme)" "$(etat vib)" 1
egal "la sonnerie reste" "$(etat sonne)" a1
rm -f "${T:?}/joueur.panne"
# Z5 : la base refuse d'écrire pendant l'arrêt de la sonnerie
DB=$T/donnees/ztos/zalarmd/zalarmd.db
chmod 400 "$DB"
z stop id=1 > /dev/null
egal "écriture refusée : status le dit" "$(etat base)" retard
verifie "écriture refusée : le journal le dit" dans "base : écriture refusée" "$T/journal"
# (ouverte en lecture seule, SQLite a créé -wal et -shm en 0400 aussi)
chmod 600 "$DB" "$DB-wal" "$DB-shm" 2> /dev/null
z status > /dev/null
egal "base rattrapée au prochain événement" "$(etat base)" ok
verifie "rattrapage dit au journal" dans "base : état réécrit, rattrapée" "$T/journal"
egal "l'arrêt est bien en base" "$(sql 'SELECT sonne_le FROM alarme WHERE id = 1')" 0
z set id=1 vib=1 > /dev/null

echo "== 9. minuteurs"
R=$(z timer set duree=2 libelle=Thé)
egal "minuteur créé" "$(champ "$R" id)" 1
egal "démarrage" "$(z timer start id=1 | tail -n 1)" ok
egal "en marche" "$(minuteur 1 etat)" 1
verifie "tuile : minuteur" dans "line=minuteur : fin à" "$T/run/ztos-live/zthorloge"
verifie "tuile : marque de lecture" dans "badge=play" "$T/run/ztos-live/zthorloge"
verifie "il sonne" attend 6 sonne m1
verifie "écran demandé" dans "alarm_screen m1" "$T/ctl.log"
egal "arrêt du minuteur" "$(z timer stop id=1 | tail -n 1)" ok
egal "revenu à zéro" "$(minuteur 1 etat)" 0
egal "stop refusé hors sonnerie" "$(z timer stop id=1 | tail -n 1)" "err etat"
# un saut d'heure ne change pas un minuteur
z timer set id=1 duree=4 > /dev/null
z timer start id=1 > /dev/null
DEBUT=$SECONDS
regle Europe/Paris "2027-02-01 12:00:00"
egal "saut de 4 h 30 : il ne sonne pas" "$(etat sonne)" 0
FIN=$(minuteur 1 fin)
verifie "saut d'heure : l'heure de fin affichée suit" test "$FIN" -ge "$(epoch Europe/Paris '2027-02-01 12:00:01')" -a "$FIN" -le "$(epoch Europe/Paris '2027-02-01 12:00:05')"
verifie "il sonne à son heure" attend 8 sonne m1
verifie "après 4 s environ, pas avant" test $((SECONDS - DEBUT)) -ge 3
# relancer depuis la sonnerie, pause, ajout, remise à zéro
z timer set id=1 libelle=Long > /dev/null
egal "durée refusée pendant la sonnerie" "$(z timer set id=1 duree=100 | tail -n 1)" "err etat"
z timer reset id=1 > /dev/null
z timer set id=1 duree=100 > /dev/null
z timer start id=1 > /dev/null
egal "pause" "$(z timer pause id=1 | tail -n 1)" ok
egal "en pause" "$(minuteur 1 etat)" 2
REST=$(minuteur 1 restant_ms)
verifie "restant gardé" test "$REST" -gt 98000 -a "$REST" -le 100000
z timer add id=1 s=60 > /dev/null
egal "une minute de plus" "$(minuteur 1 restant_ms)" $((REST + 60000))
egal "pause refusée en pause" "$(z timer pause id=1 | tail -n 1)" "err etat"
z timer start id=1 > /dev/null
egal "repris" "$(minuteur 1 etat)" 1
# le service redémarre, même démarrage du téléphone : le minuteur continue
tue KILL
lance
egal "service relancé : minuteur en marche" "$(minuteur 1 etat)" 1
REST2=$(minuteur 1 restant_ms)
verifie "service relancé : restant juste" test "$REST2" -gt 150000 -a "$REST2" -le $((REST + 60000))
# le téléphone redémarre : repli sur l'heure murale
tue KILL
echo demarrage-deux > "$T/bootid"
lance
egal "téléphone redémarré : minuteur en marche" "$(minuteur 1 etat)" 1
REST3=$(minuteur 1 restant_ms)
verifie "téléphone redémarré : restant d'après l'heure murale" test "$REST3" -gt 140000 -a "$REST3" -le $((REST + 60000))
# le téléphone redémarre après la fin : une notification, pas de sonnerie
tue KILL
echo demarrage-trois > "$T/bootid"
: > "$T/ctl.log"
regle Europe/Paris "2027-02-01 13:00:00"
lance
egal "fini pendant l'arrêt : à zéro" "$(minuteur 1 etat)" 0
egal "fini pendant l'arrêt : pas de sonnerie" "$(etat sonne)" 0
verifie "fini pendant l'arrêt : notification" dans "notify Horloge|Long|Le minuteur s'est terminé pendant l'arrêt." "$T/ctl.log"
egal "suppression" "$(z timer delete id=1 | tail -n 1)" ok
R=$(z timer set duree=60)
egal "l'identifiant n'est pas redonné" "$(champ "$R" id)" 2
z timer delete id=2 > /dev/null

fi

echo "== 10. replace : les échéances d'un autre propriétaire, d'un coup"
N_HORLOGE=$(z list proprio=zthorloge | grep -c '^id=')
R=$(printf 'cle=ev1|h=8|m=0|date=20270301|libelle=Rendez-vous\ncle=ev2|h=9|m=30|jours=3\n' | z replace proprio=ztcalendrier)
egal "deux échéances inscrites" "$(printf '%s\n' "$R" | head -n 1)" "n=2"
egal "liste par propriétaire" "$(z list proprio=ztcalendrier | grep -c '^id=')" 2
egal "celles de l'Horloge intactes" "$(z list proprio=zthorloge | grep -c '^id=')" "$N_HORLOGE"
ID2=$(champ "$(z list proprio=ztcalendrier | grep 'cle=ev2|')" id)
R=$(printf 'cle=ev2|h=9|m=45\ncle=ev3|h=1|m=1|classe=rappel\n' | z replace proprio=ztcalendrier | tail -n 1)
egal "une ligne fausse : tout est refusé" "$R" "err classe ligne=2"
egal "rien n'a changé" "$(z list proprio=ztcalendrier | grep -c 'm=30\|date=20270301')" 2
R=$(printf 'cle=ev2|h=9|m=45\n' | z replace proprio=ztcalendrier | head -n 1)
egal "remplacement" "$R" "n=1"
egal "ev1 retirée" "$(z list proprio=ztcalendrier | grep -c '^id=')" 1
egal "ev2 garde son identifiant" "$(champ "$(z list proprio=ztcalendrier)" id)" "$ID2"
egal "ev2 modifiée" "$(champ "$(z list proprio=ztcalendrier)" m)" 45
egal "modification par propriétaire et clé" "$(z set proprio=ztcalendrier cle=ev2 m=50 | tail -n 1)" ok
egal "pas de doublon" "$(z list proprio=ztcalendrier | grep -c '^id=')" 1
egal "suppression par propriétaire et clé" "$(z delete proprio=ztcalendrier cle=ev2 | tail -n 1)" ok
egal "en base : celles de l'Horloge seulement" "$(sql 'SELECT COUNT(*) FROM alarme')" "$N_HORLOGE"

if [ -z "$RAPIDE" ]; then
echo "== 11. watch, et aucun réveil au repos"
z watch > "$T/veille.log" &
PID_VEILLE=$!
attend 3 dans ok "$T/veille.log"
z set id=1 libelle=Matin > /dev/null
verifie "watch : alarmes" attend 3 dans "changed alarms" "$T/veille.log"
z timer set duree=30 > /dev/null
verifie "watch : minuteurs" attend 3 dans "changed timers" "$T/veille.log"
kill "$PID_VEILLE"; PID_VEILLE=
sleep 0.3
bascules() { awk '/ctxt_switches/ { n += $2 } END { print n }' "/proc/$PID/status"; }
AVANT=$(bascules)
sleep 3
egal "alarme armée, 3 s : aucun réveil du processus" "$(bascules)" "$AVANT"

echo "== 12. sortie au repos (socket donné par systemd)"
tue
lance_par_socket
verifie "lancé par socket" attend 5 z version
sleep 0.5
verifie "une alarme active : il reste" kill -0 "$PID"
z set id=1 active=0 > /dev/null
parti() { ! kill -0 "$PID" 2> /dev/null; }
verifie "il sort dans les 5 s" attend 5 parti
wait "$PID"; CODE=$?; PID=
egal "plus rien d'actif : il sort" "$CODE" 0
verifie "sortie annoncée" dans "au repos : sortie" "$T/journal"
lance_par_socket
verifie "il sort dans les 5 s" attend 5 parti
wait "$PID"; CODE=$?; PID=
egal "relancé sans rien à armer : il sort" "$CODE" 0
lance
sleep 0.5
verifie "sans systemd : il reste" kill -0 "$PID"
tue

fi
if [ -n "$PID" ]; then tue; fi

echo "== 12 bis. tuile : format de l'heure, une seule échéance, retrait"
lance
TU=$T/run/ztos-live/zthorloge
R=$(z set h=5 m=7 cle=essai-tuile libelle=Tuile)
ID=$(champ "$R" id)
verifie "tuile : 24 h" dans "value=05:07" "$TU"
verifie "tuile : le jour, jamais « demain »" grep -qE '^line=(lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche) [0-9]+$' "$TU"
verifie "tuile : le libellé" dans "line=Tuile" "$TU"
verifie "tuile : trois lignes au plus" test "$(grep -c '^line=' "$TU")" -le 3
printf 'clock = 12\n' > "$T/maison/.config/ztmetro/config"
z status > /dev/null
verifie "tuile : 12 h avec AM/PM" dans "value=5:07 AM" "$TU"
printf 'clock = 12\nclock_ampm = no\n' > "$T/maison/.config/ztmetro/config"
z status > /dev/null
verifie "tuile : 12 h sans AM/PM" grep -qx 'value=5:07' "$TU"
echo "== 12 ter. tuile dans la langue du système"
JOURS_EN='(Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday)'
JOURS_DE='(Montag|Dienstag|Mittwoch|Donnerstag|Freitag|Samstag|Sonntag)'
printf 'language = en\n' > "$T/maison/.config/ztmetro/config"
z status > /dev/null
verifie "anglais : titre" dans "title=next alarm" "$TU"
verifie "anglais (États-Unis) : 12 h d'office" dans "value=5:07 AM" "$TU"
verifie "anglais : le jour" grep -qE "^line=$JOURS_EN [0-9]+\$" "$TU"
printf 'language = en-GB\n' > "$T/maison/.config/ztmetro/config"
z status > /dev/null
verifie "anglais (Royaume-Uni) : 24 h d'office" dans "value=05:07" "$TU"
printf 'language = de\n' > "$T/maison/.config/ztmetro/config"
z status > /dev/null
verifie "allemand : titre" dans "title=nächster Wecker" "$TU"
verifie "allemand : le jour" grep -qE "^line=$JOURS_DE [0-9]+\$" "$TU"
printf 'language = de\nclock = 12\n' > "$T/maison/.config/ztmetro/config"
z status > /dev/null
verifie "allemand, 12 h demandé" dans "value=5:07 AM" "$TU"
printf 'language = xx\n' > "$T/maison/.config/ztmetro/config"
z status > /dev/null
verifie "langue inconnue : anglais" dans "title=next alarm" "$TU"
R2=$(z timer set duree=600 libelle=Oeufs); MID=$(champ "$R2" id); z timer start "id=$MID" > /dev/null
verifie "anglais : ligne du minuteur" grep -qE '^line=timer: ends at [0-9]+:[0-9]{2} (AM|PM)$' "$TU"
printf 'language = fr\n' > "$T/maison/.config/ztmetro/config"
z status > /dev/null
verifie "français : ligne du minuteur" grep -qE '^line=minuteur : fin à [0-9]{2}:[0-9]{2}$' "$TU"
z timer delete "id=$MID" > /dev/null
rm -f "${T:?}/maison/.config/ztmetro/config"
z delete "id=$ID" > /dev/null
verifie "tuile : l'alarme d'essai n'y est plus" sh -c "! grep -q 'line=Tuile' '$TU' 2>/dev/null"
tue

echo "== 13. base d'un schéma plus récent"
sql 'PRAGMA user_version = 99' > /dev/null
"$B/banc/zalarmd" 2>> "$T/journal"; CODE=$?
egal "refus, code 3" "$CODE" 3
egal "base intacte" "$(sql 'SELECT COUNT(*) FROM alarme')" "$N_HORLOGE"

echo "== 15. base abîmée (revue Z3) : mise de côté, jamais supprimée, dite, service vivant"
DB=$T/donnees/ztos/zalarmd/zalarmd.db
printf 'ceci n est pas une base SQLite, abimee au milieu\n' > "$DB"
: > "$T/ctl.log"
lance
verifie "le service répond" z version
egal "repart d'une base neuve" "$(etat alarmes)" 0
verifie "dit à l'écran" dans "notify Horloge|Alarmes à régler de nouveau|La liste des alarmes était abîmée" "$T/ctl.log"
verifie "la base abîmée est gardée de côté" sh -c "ls '$T/donnees/ztos/zalarmd/' | grep -q '^zalarmd.db.abimee-'"
verifie "gardée telle quelle (rien effacé)" sh -c "grep -q 'ceci n est pas une base' '$T'/donnees/ztos/zalarmd/zalarmd.db.abimee-*"
verifie "la nouvelle base est saine" test "$(sql 'PRAGMA quick_check')" = ok

echo "== 16. heure non sûre au démarrage (revue Z2) : rien de manqué ni désactivé"
rm -f "${T:?}/zclock" "${T:?}/synchronise"
egal "heure non sûre" "$(etat heure_sure)" 0
regle Europe/Paris "2027-03-01 12:00:00"
R=$(z set h=7 m=0 libelle=Unefois)
ID=$(champ "$R" id)
PROCH=$(champ "$R" prochaine)
egal "une fois, demain 07:00" "$PROCH" "$(epoch Europe/Paris '2027-03-02 07:00:00')"
tue
: > "$T/ctl.log"
regle Europe/Paris "2027-03-05 12:00:00"	# trois jours d'avance : une RTC fausse
lance
egal "trois jours trop tôt : toujours active" "$(alarme "$ID" active)" 1
egal "status : en attente de l'heure" "$(etat attente_heure)" 1
verifie "pas de notification « manquée »" sh -c "! grep -q 'Unefois' '$T/ctl.log'"
verifie "dit au journal" dans "heure non sûre : alarme $ID en retard" "$T/journal"
regle Europe/Paris "2027-03-01 12:05:00"	# l'heure corrigée (saut en arrière)
egal "heure corrigée : toujours active" "$(alarme "$ID" active)" 1
egal "heure corrigée : elle sonnera à son heure" "$(alarme "$ID" prochaine)" "$PROCH"
egal "plus d'attente" "$(etat attente_heure)" 0
# heure sûre et toujours en retard : là, elle est bien manquée
regle Europe/Paris "2027-03-05 12:00:00"
printf 'mode=on\netat=regle\n' > "$T/zclock"
z status > /dev/null
verifie "heure sûre : manquée, notifiée" attend 5 dans "Unefois" "$T/ctl.log"
egal "heure sûre : une fois, désactivée" "$(alarme "$ID" active)" 0
tue

echo "== 16 bis. l'alarme toujours audible (Z8, contrat zson-alarme du shell 14)"
printf '#!/bin/bash\necho "$1" >> "%s"\n[ "$1" = debut ] && echo zrn-speakers\nexit 0\n' "$T/zson.log" > "$T/zson-alarme"
chmod +x "$T/zson-alarme"
: > "$T/zson.log"; : > "$T/son.log"
ZALARMD_BANC_ZSON=$T/zson-alarme lance
regle Europe/Paris "2027-03-08 06:59:58"
R=$(z set h=7 m=0 jours=127 libelle=Audible); ID=$(champ "$R" id)
verifie "elle sonne" attend 15 sonne "a$ID"
verifie "joue sur le haut-parleur donné" attend 3 dans "joue --target zrn-speakers --volume" "$T/son.log"
egal "« debut » demandé une fois" "$(grep -c '^debut$' "$T/zson.log")" 1
z stop "id=$ID" > /dev/null
verifie "« fin » à l'arrêt" attend 3 grep -qx fin "$T/zson.log"
egal "« fin » une seule fois" "$(grep -c '^fin$' "$T/zson.log")" 1
z delete "id=$ID" > /dev/null
tue
printf '#!/bin/bash\nexit 1\n' > "$T/zson-alarme"
: > "$T/son.log"
ZALARMD_BANC_ZSON=$T/zson-alarme lance
regle Europe/Paris "2027-03-15 06:59:58"
R=$(z set h=7 m=0 jours=127 libelle=Sans) ; ID=$(champ "$R" id)
verifie "sortie absente : elle sonne quand même" attend 15 sonne "a$ID"
verifie "sortie absente : joue sans cible" attend 3 dans "joue --volume" "$T/son.log"
z stop "id=$ID" > /dev/null
z delete "id=$ID" > /dev/null
tue

if [ -z "$RAPIDE" ]; then
echo "== 17. endurance : 200 alarmes et 50 minuteurs croisés, sauts d'heure et de fuseau"
# l'heure du service, en époque UTC
maintenant_banc() { echo $(($(date +%s) + $(cat "$T/decalage"))); }
# les alarmes actives qui ne sonnent pas ont leur prochaine sonnerie dans le futur
alarmes_fausses() {
	z list | grep '^id=' | awk -F'|' -v now="$(maintenant_banc)" '{
		delete v; for (i = 1; i <= NF; i++) { k = $i; sub(/=.*/, "", k); x = $i; sub(/^[^=]*=/, "", x); v[k] = x }
		if (v["active"] == 1 && v["sonne"] == 0 && v["prochaine"] + 0 <= now) print v["id"] }' | wc -l
}
# minuteurs : en marche, une échéance ; en pause, un restant
minuteurs_faux() {
	z timer list | grep '^id=' | awk -F'|' '{
		delete v; for (i = 1; i <= NF; i++) { k = $i; sub(/=.*/, "", k); x = $i; sub(/^[^=]*=/, "", x); v[k] = x }
		if ((v["etat"] == 1 && v["fin_boot_ms"] + 0 <= 0) || (v["etat"] == 2 && v["restant_ms"] + 0 <= 0)) print v["id"] }' | wc -l
}
# arrête tout ce qui sonne (alarmes et minuteurs)
tout_arreter() {
	local id
	for id in $(z list | grep '^id=' | grep '|sonne=1' | sed 's/^id=\([0-9]*\).*/\1/'); do z stop "id=$id" > /dev/null; done
	for id in $(z timer list | grep '^id=' | grep '|etat=3|' | sed 's/^id=\([0-9]*\).*/\1/'); do z timer stop "id=$id" > /dev/null; done
}
coherent() {
	verifie "$1 : service vivant" kill -0 "$PID"
	egal "$1 : alarmes actives sans prochaine sonnerie future" "$(alarmes_fausses)" 0
	egal "$1 : minuteurs incohérents" "$(minuteurs_faux)" 0
	egal "$1 : 200 alarmes" "$(z list | grep -c '^id=')" 200
	egal "$1 : 50 minuteurs" "$(z timer list | grep -c '^id=')" 50
}
regle Europe/Paris "2027-04-01 08:00:00"
lance
DEBUT_END=$SECONDS
for i in $(seq 1 99); do
	z set "h=$((i % 24))" "m=$((i * 7 % 60))" "jours=$((i * 37 % 128))" "libelle=E$i" > /dev/null || faute "endurance : set $i"
done
for i in $(seq 1 100); do
	printf 'cle=c%d|h=%d|m=%d|jours=%d|libelle=C%d\n' "$i" $(((i + 5) % 24)) $((i * 11 % 60)) $(((i * 53 + 1) % 128)) "$i"
done > "$T/cal.txt"
egal "100 échéances d'un autre propriétaire" "$(z replace proprio=ztcalendrier < "$T/cal.txt" | head -n 1)" "n=100"
egal "la 201e alarme est refusée" "$(z set h=1 m=1 | tail -n 1)" "err plein"
for i in $(seq 1 50); do
	R=$(z timer set "duree=$(((i * 97) % 5000 + 30))" "libelle=M$i")
	z timer start "id=$(champ "$R" id)" > /dev/null
done
egal "le 51e minuteur est refusé" "$(z timer set duree=10 | tail -n 1)" "err plein"
for id in $(z timer list | grep '^id=' | sed 's/^id=\([0-9]*\).*/\1/' | awk 'NR % 3 == 0'); do z timer pause "id=$id" > /dev/null; done
for id in $(z timer list | grep '^id=' | sed 's/^id=\([0-9]*\).*/\1/' | awk 'NR % 5 == 0'); do z timer add "id=$id" s=60 > /dev/null; done
coherent "après la création"
regle Europe/Paris "2027-04-04 08:00:00"	# trois jours en avant : des centaines d'occurrences passées
sleep 1
coherent "trois jours en avant"
tout_arreter
echo America/New_York > "$T/etc/fuseau.neuf"; mv "$T/etc/fuseau.neuf" "$T/etc/fuseau"
sleep 1
coherent "fuseau de New York"
tout_arreter
echo Europe/Paris > "$T/etc/fuseau.neuf"; mv "$T/etc/fuseau.neuf" "$T/etc/fuseau"
regle Europe/Paris "2027-04-02 20:00:00"	# un jour et demi en arrière
sleep 1
coherent "en arrière"
tout_arreter
regle Europe/Paris "2027-10-31 01:59:50"	# juste avant l'heure doublée
sleep 12
coherent "heure d'hiver"
tout_arreter
egal "base saine" "$(sql 'PRAGMA quick_check')" ok
RSS=$(awk '/VmRSS/ { print $2 }' "/proc/$PID/status")
[ -z "$SAN" ] && verifie "mémoire du service raisonnable ($RSS Ko)" test "$RSS" -lt 30000	# (les sanitizers la gonflent)
echo "   endurance : $((SECONDS - DEBUT_END)) s, mémoire $RSS Ko"
tue
fi

echo "== 14. programme de l'image"
egal "aucun crochet de banc dans le programme de l'image" "$(grep -c ZALARMD_BANC "$B/zalarmd")" 0
verifie "les crochets sont dans celui du banc" grep -q ZALARMD_BANC "$B/banc/zalarmd"
verifie "version" "$B/zalarmd" --version

if [ -n "$SAN" ]; then
	echo "== sanitizers ($SAN)"
	N_SAN=$(cat "$T"/san.* 2> /dev/null | grep -c -E 'ERROR: (Address|Leak|Thread)Sanitizer|WARNING: ThreadSanitizer|runtime error:')
	egal "aucun rapport des sanitizers" "$N_SAN" 0
	[ "$N_SAN" != 0 ] && cat "$T"/san.* | head -60
fi

echo "banc de zalarmd${RAPIDE:+ (rapide)} : $ESSAIS essais, $FAUTES faute(s)"
echo "== $((ESSAIS - FAUTES)) OK, $FAUTES KO"
[ "$FAUTES" -eq 0 ]

#!/bin/bash
# revue-s23-zalarmd : cas de banc de la revue croisée du shell 16 sur
# applis/zalarmd/ (shell 23 ; vague 2, lot 4 ; docs/versions/06-s16-pret.md,
# « Revue du shell 23 »). Écrit le 2026-12-14. Ne modifie rien du shell 23 :
# compile sa variante de banc (-DZA_BANC) dans un dossier temporaire et la
# fait tourner, avec la même méthode que son banc (heure murale décalée par
# un fichier, faux lecteur, faux tube de ztMETRO).
#
#   scripts/revue-s23-zalarmd.sh RACINE
#   RACINE : un arbre de la branche 06-s23-horloge (applis/zalarmd,
#   applis/commun) ; par exemple « git archive origin/06-s23-horloge | tar -x ».
#
# Chaque cas dit « DÉFAUT MONTRÉ » (le défaut de la revue se reproduit) ou
# « NON REPRODUIT ». Code 0 dans les deux cas : c'est une démonstration, pas
# un essai du lot (il n'est dans aucune liste des essais rapides).
#   1. le lecteur meurt pendant une sonnerie : le son ne revient pas avant la
#      reprise automatique, et personne n'est prévenu ;
#   2. heure fausse au démarrage (en avance), heure non sûre : une alarme d'une
#      fois est déclarée manquée et désactivée ; l'heure corrigée, elle reste
#      perdue ;
#   3. base abîmée : le service sort en faute, sans rien dire à l'écran.
set -u
R=${1:?usage : revue-s23-zalarmd.sh RACINE}
ICI=$R/applis/zalarmd
COMMUN=$R/applis/commun
[ -f "$ICI/main.c" ] && [ -f "$COMMUN/zc-base.c" ] || { echo "RACINE sans applis/zalarmd ou applis/commun"; exit 2; }
T=$(mktemp -d)
PID=; PID_CTL=
trap '[ -n "$PID" ] && kill -9 "$PID" 2>/dev/null; [ -n "$PID_CTL" ] && kill "$PID_CTL" 2>/dev/null; pkill -f "^joueur-$T" 2>/dev/null; rm -rf "${T:?}"' EXIT
B=$T/b; mkdir -p "$B"
# les en-têtes et la bibliothèque de SQLite du banc natif du shell 3, comme test-zalarmd.sh
if [ -x "$R/scripts/banc-natif.sh" ] && v=$("$R/scripts/banc-natif.sh" env 2> /dev/null); then eval "$v"; fi
D="-O2 -std=c11 -D_GNU_SOURCE -I$COMMUN"
cc $D -c -o "$B/zc-base.o" "$COMMUN/zc-base.c" && cc $D -c -o "$B/zc-util.o" "$COMMUN/zc-util.c" &&
	cc $D -DZA_BANC -o "$B/zalarmd" $(ls "$ICI"/*.c | grep -v '/zalarm\.c$') "$B/zc-base.o" "$B/zc-util.o" -lsqlite3 &&
	cc $D -o "$B/zalarm" "$ICI/zalarm.c" "$ICI/champs.c" || { echo "compilation en échec"; exit 2; }

montre=0; non=0
resultat() { if [ "$1" = oui ]; then montre=$((montre+1)); echo "DÉFAUT MONTRÉ : $2"; else non=$((non+1)); echo "NON REPRODUIT : $2"; fi; }
z() { "$B/zalarm" "$@"; }
champ() { printf '%s\n' "$1" | tr '|' '\n' | sed -n "s/^$2=//p" | head -n 1; }
etat() { champ "$(z status 2>/dev/null | head -n 1)" "$1"; }
alarme() { champ "$(z list 2>/dev/null | grep "^id=$1|")" "$2"; }
attend() { local fin=$((SECONDS + $1)); shift; until "$@" > /dev/null 2>&1; do [ "$SECONDS" -ge "$fin" ] && return 1; sleep 0.1; done; }

neuf() {	# un banc vierge ; $1 : le faux lecteur (« bon » ou « meurt »)
	[ -n "$PID" ] && kill -9 "$PID" 2>/dev/null; PID=
	[ -n "$PID_CTL" ] && kill "$PID_CTL" 2>/dev/null; PID_CTL=
	pkill -f "^joueur-$T" 2>/dev/null
	rm -rf "${T:?}/c"; mkdir -p "$T/c/run" "$T/c/maison/.config/ztmetro" "$T/c/etc" "$T/c/sons"; chmod 700 "$T/c/run"
	export XDG_RUNTIME_DIR=$T/c/run XDG_DATA_HOME=$T/c/donnees HOME=$T/c/maison LANG=fr_FR.UTF-8
	export ZALARMD_BANC_DECALAGE=$T/c/decalage ZALARMD_BANC_BOOTID=$T/c/bootid ZALARMD_BANC_ETC=$T/c/etc
	export ZALARMD_BANC_SYNC=$T/c/synchronise ZALARMD_BANC_ZCLOCK=$T/c/zclock
	export ZALARMD_BANC_SONS=$T/c/sons ZALARMD_BANC_JOUEUR=$T/c/joueur ZALARMD_BANC_SON_MS=60000
	unset TZ LISTEN_FDS LISTEN_PID
	echo Europe/Paris > "$T/c/etc/fuseau"; echo 0 > "$T/c/decalage"; echo demarrage-un > "$T/c/bootid"
	: > "$T/c/sons/ztos-alarme.wav"; : > "$T/c/journal"; : > "$T/c/ctl.log"; : > "$T/c/son.log"
	if [ "$1" = meurt ]; then	# lance, « joue » 0,3 s puis sort en faute (PipeWire absent, sortie occupée…)
		printf '#!/bin/bash\necho "joue $*" >> "%s"\nexec -a "joueur-%s" bash -c "sleep 0.3; exit 1"\n' "$T/c/son.log" "$T" > "$T/c/joueur"
	else
		printf '#!/bin/bash\necho "joue $*" >> "%s"\nexec -a "joueur-%s" sleep 600\n' "$T/c/son.log" "$T" > "$T/c/joueur"
	fi
	chmod +x "$T/c/joueur"
	mkfifo -m 600 "$T/c/run/ztmetro.ctl"
	( exec 9<>"$T/c/run/ztmetro.ctl"; exec cat <&9 >> "$T/c/ctl.log" ) < /dev/null > /dev/null 2>&1 &
	PID_CTL=$!
}
regle() {	# l'heure du service saute à cet instant (Europe/Paris)
	echo $(($(TZ=Europe/Paris date -d "$1" +%s) - $(date +%s))) > "$T/c/decalage"
	[ -n "$PID" ] && { kill -USR1 "$PID"; sleep 0.3; }
}
lance() { "$B/zalarmd" "$@" < /dev/null > /dev/null 2>> "$T/c/journal" & PID=$!; attend 5 z version; }
arrete() { [ -n "$PID" ] && { kill -TERM "$PID"; wait "$PID" 2>/dev/null; CODE=$?; PID=; }; }

# 1. le lecteur meurt pendant la sonnerie
neuf meurt
regle "2027-01-04 06:59:57"
lance
z set h=7 m=0 > /dev/null
attend 10 bash -c '[ "$(champ "$1" sonne)" != 0 ] && [ -n "$(champ "$1" sonne)" ]' _ "$(z status | head -n 1)" || attend 10 sh -c "\"$B/zalarm\" status | grep -q 'sonne=a'"
sleep 4	# le lecteur est mort depuis 3,7 s ; la phase de son dure 60 s
nb=$(wc -l < "$T/c/son.log"); son=$(etat son); sonne=$(etat sonne)
notif=$(grep -c "^notify" "$T/c/ctl.log")
echo "    (lecteur lancé $nb fois ; status : sonne=$sonne son=$son ; notifications : $notif)"
if [ "$sonne" != 0 ] && [ "$son" = 0 ] && [ "$nb" = 1 ] && [ "$notif" = 0 ]; then
	resultat oui "1. l'alarme sonne (écran), le lecteur est mort, il n'est pas relancé, aucune notification : silence jusqu'à la reprise après report"
else
	resultat non "1. lecteur mort pendant la sonnerie"
fi
arrete

# 2. heure fausse (en avance) au démarrage, heure non sûre
neuf bon
regle "2027-01-04 10:00:00"
lance
R=$(z set h=7 m=0 date=20270105 libelle=Avion); ID=$(champ "$(printf '%s\n' "$R" | head -n 1)" id)
arrete
regle "2027-01-07 10:00:00"	# RTC fausse de 3 jours au démarrage, pas de synchronisation
lance
a1=$(alarme "$ID" active); hs=$(etat heure_sure)
regle "2027-01-04 10:05:00"; : > "$T/c/synchronise"	# l'heure est corrigée, sûre
a2=$(alarme "$ID" active); p2=$(alarme "$ID" prochaine)
echo "    (heure_sure=$hs ; après le démarrage à l'heure fausse : active=$a1 ; heure corrigée : active=$a2 prochaine=$p2)"
if [ "$hs" = 0 ] && [ "$a1" = 0 ] && [ "$a2" = 0 ] && [ "$p2" = 0 ]; then
	resultat oui "2. une alarme d'une fois (demain 07:00) est perdue : désactivée pendant l'heure non sûre, pas rendue quand l'heure est corrigée"
else
	resultat non "2. heure fausse au démarrage"
fi
arrete

# 3. base abîmée
neuf bon
regle "2027-01-04 10:00:00"
lance
z set h=7 m=0 jours=127 > /dev/null
arrete
BASE=$T/c/donnees/ztos/zalarmd/zalarmd.db
[ -f "$BASE" ] && head -c 4096 /dev/urandom > "$BASE" && rm -f "$BASE-wal" "$BASE-shm"
"$B/zalarmd" < /dev/null > /dev/null 2>> "$T/c/journal" & P=$!; sleep 1.5
if kill -0 "$P" 2>/dev/null; then vivant=1; kill -9 "$P"; wait "$P" 2>/dev/null; code=-; else vivant=0; wait "$P"; code=$?; fi
notif=$(grep -c "^notify" "$T/c/ctl.log")
echo "    (service vivant=$vivant code=$code ; notifications : $notif ; journal : $(grep -c . "$T/c/journal") lignes)"
if [ "$vivant" = 0 ] && [ "$code" = 1 ] && [ "$notif" = 0 ]; then
	resultat oui "3. base abîmée : le service sort (code 1, systemd le relance toutes les 2 s puis abandonne), aucune alarme ne sonnera, rien à l'écran"
else
	resultat non "3. base abîmée"
fi
echo "== $montre défaut(s) montré(s), $non non reproduit(s)"
exit 0

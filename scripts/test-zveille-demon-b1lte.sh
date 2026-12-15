#!/bin/bash
# test-zveille-demon-b1lte.sh : essais à vide du démon zveille
# (kernel/beyond1lte/veille/zveille.c), la veille légère de la 0.6
# (docs/versions/06-journal-s12.md, lot 3). À ne pas confondre avec
# test-zveille-b1lte.sh, qui essaie l'ancien crochet zveille-b1lte.sh (V1).
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12.
# Sans téléphone, sans root : zveille compilé pour le PC, tous ses chemins
# sous une racine factice (--racine), /sys/power/state un simple fichier
# (« freeze » écrit dedans au lieu de dormir).
#
# Lancement (WSL, racine du dépôt) : bash scripts/test-zveille-demon-b1lte.sh
# Durée : environ 20 s.
#
#   V1 sans témoin : sort, ne touche à rien
#   V2 témoin : interrupteur zt_veille du noyau mis à 1 au départ, à 0 à
#      l'arrêt ; absent (noyau sans le correctif) : dit, rien créé
#   V3 écran allumé au départ : ne dort pas
#   V4 écran éteint (file) : dort après le délai, par wakeup_count puis freeze
#   V5 écran rallumé avant la fin du délai : ne dort pas
#   V6 inhibiteur block sur sleep : retenu ; retiré : dort (inotify)
#   V7 inhibiteur delay, ou block sur shutdown seulement : ne retient pas
#   V8 son en cours : retenu ; fini : dort
#   V9 alarme dans moins de 60 s : retenu ; reportée : dort
#   V10 démarrage récent (--grace) : retenu
#   V11 --simulation : « dormirait », /sys/power/state jamais écrit
#   V12 --pour : dort pendant l'essai, puis reste éveillé
#   V13 SIGUSR1 : dit ce qui le retient
#   V14 sans sondage : écran allumé, aucun réveil du processus en 2 s
#   V15 écran publié par zenergie-b1lte (/run/zenergie-b1lte, posé par mv) :
#       éteint puis rallumé, suivi sans la file ; au départ, la publication
#       prime sur le connecteur DSI
#   V16 chien de garde du SoC pas au noyau (s3c2410_wdt non lié) : ne dort
#       jamais ; crochet absent : ne dort pas
#   V17 crochet : « pre » avant wakeup_count, « post » après chaque gel ;
#       pre en échec : post appelé, pas de gel ; écran rallumé pendant pre :
#       post appelé, pas de gel ; --simulation : crochet jamais appelé
#   V18 échéances de zalarmd (/run/user/UID/zalarmd-prochaine) : alarme ou
#       minuteur dans moins de 60 s : retenu ; session ouverte après le
#       départ suivie ; échéance armée sans réveil possible : retenu
#   V19 câble branché, batterie à 43 °C ou plus (sonde) : retenu (la garde
#       de chaleur et zchg seraient gelés)
set -u
cd "$(dirname "$0")/.."
SRC=kernel/beyond1lte/veille/zveille.c
T=$(mktemp -d)
PIDZ=
trap '[ -n "$PIDZ" ] && kill "$PIDZ" 2>/dev/null; rm -rf "${T:?}"' EXIT
NOK=0 NKO=0
ok() { echo "  ok  $*"; NOK=$((NOK + 1)); }
ko() { echo "  KO  $*"; NKO=$((NKO + 1)); }
chk() { if eval "$1"; then ok "$2"; else ko "$2"; fi; }

# ZV_CFLAGS : options en plus (scripts/test-sanitiseurs-s12.sh : ASan, UBSan)
# shellcheck disable=SC2086
gcc -std=gnu11 -O2 -Wall -Wextra -Wshadow -Werror ${ZV_CFLAGS:-} -o "$T/zveille" "$SRC" || { echo "compilation impossible" >&2; exit 2; }
[ -z "${ZV_CFLAGS:-}" ] || echo "  (compilé avec : $ZV_CFLAGS)"
R=$T/r
prep() {	# prep [écran : enabled|disabled]
	rm -rf "${R:?}"; mkdir -p "$R/var/lib/ztos" "$R/sys/power" "$R/run/systemd/inhibit" "$R/run/zveille" \
		"$R/sys/class/drm/card0-DSI-1" "$R/proc/asound/card0/pcm0p/sub0"
	# l'interrupteur du noyau (scripts/patch-cpuidle-s2idle.py), né à 0
	mkdir -p "$R/sys/module/kernel/parameters"; echo 0 > "$R/sys/module/kernel/parameters/zt_veille"
	echo legere > "$R/var/lib/ztos/veille.on"
	echo 42 > "$R/sys/power/wakeup_count"; : > "$R/sys/power/state"; echo 77 > "$R/sys/power/pm_wakeup_irq"
	echo "${1:-enabled}" > "$R/sys/class/drm/card0-DSI-1/enabled"
	echo closed > "$R/proc/asound/card0/pcm0p/sub0/status"
	# K2 : le pilote du chien de garde lié ; le crochet de veille (factice)
	mkdir -p "$R/sys/bus/platform/drivers/s3c2410-wdt/10050000.watchdog" "$R/usr/local/lib/zveille"
	printf '#!/bin/sh
echo "$1 $2" >> %s/crochet.log
[ "$1" = pre ] && [ -e %s/pre.echec ] && exit 1
[ "$1" = pre ] && [ -e %s/pre.allume ] && echo "screen on" > %s/run/zveille/ctl
exit 0
' "$R" "$R" "$R" "$R" > "$R/usr/local/lib/zveille/crochet"
	chmod +x "$R/usr/local/lib/zveille/crochet"
	: > "$T/log"
}
lance() { "$T/zveille" --racine "$R" --delai 0.3 --apres 0.4 --grace 0 --relance 0.4 "$@" > "$T/log" 2>&1 & PIDZ=$!; sleep 0.3; }
arrete() { [ -n "$PIDZ" ] && { kill "$PIDZ" 2>/dev/null; wait "$PIDZ" 2>/dev/null; }; PIDZ=; }
ctl() { echo "$1" > "$R/run/zveille/ctl"; }
dodos() { grep -c 'a dormi\|dormirait' "$T/log"; }
etat() { cat "$R/sys/module/kernel/parameters/zt_veille" 2>/dev/null; }

echo "### V1, V2 : témoin"
prep disabled; rm "$R/var/lib/ztos/veille.on"
"$T/zveille" --racine "$R" > "$T/log" 2>&1; rc=$?
chk '[ $rc = 0 ] && grep -q "coupé" "$T/log" && [ "$(etat)" = 0 ] && [ ! -e "$R/run/zveille/ctl" ] && [ ! -s "$R/sys/power/state" ]' "V1 sans témoin : sort (code $rc), rien de touché"
prep enabled; lance
chk '[ "$(etat)" = 1 ] && grep -q "interrupteur zt_veille posé" "$T/log"' "V2 témoin : interrupteur zt_veille mis à 1"
arrete
chk '[ "$(etat)" = 0 ] && grep -q "interrupteur zt_veille retiré" "$T/log"' "V2 arrêt : interrupteur remis à 0"
prep enabled; rm "$R/sys/module/kernel/parameters/zt_veille"; lance
chk 'grep -q "interrupteur zt_veille ABSENT" "$T/log" && grep -q "ne gèlera pas les minuteries" "$T/log" && [ ! -e "$R/sys/module/kernel/parameters/zt_veille" ]' "V2 noyau sans le correctif : dit, fichier pas créé"
arrete

echo "### V3 à V5 : écran"
prep enabled; lance; sleep 0.8
chk '[ "$(dodos)" = 0 ] && [ ! -s "$R/sys/power/state" ]' "V3 écran allumé au départ : ne dort pas"
ctl "screen off"; sleep 0.6
chk '[ "$(dodos)" -ge 1 ] && grep -q freeze "$R/sys/power/state" && grep -q "temps gelé, réveillé par l.interruption 77" "$T/log"' "V4 écran éteint : dort après le délai (freeze, durée et temps gelé dits, réveil lu : 77)"
arrete
prep enabled; lance; ctl "screen off"; sleep 0.1; ctl "screen on"; sleep 0.6
chk '[ "$(dodos)" = 0 ]' "V5 écran rallumé avant la fin du délai : ne dort pas"
arrete

echo "### V6, V7 : inhibiteurs de logind"
prep disabled
printf 'WHAT=sleep:shutdown\nWHO=ztMETRO\nWHY=lecture\nMODE=block\n' > "$R/run/systemd/inhibit/1.ref"
lance; sleep 0.6
chk '[ "$(dodos)" = 0 ] && grep -q "inhibiteur de ztMETRO" "$T/log"' "V6 inhibiteur block sur sleep : retenu, dit par qui"
rm "$R/run/systemd/inhibit/1.ref"; sleep 0.3
chk '[ "$(dodos)" -ge 1 ]' "V6 inhibiteur retiré : dort (inotify, sans attente)"
arrete
prep disabled
printf 'WHAT=sleep\nWHO=a\nMODE=delay\n' > "$R/run/systemd/inhibit/2.ref"
printf 'MODE=block\nWHO=b\nWHAT=shutdown\n' > "$R/run/systemd/inhibit/3.ref"
lance; sleep 0.6
chk '[ "$(dodos)" -ge 1 ]' "V7 inhibiteur delay, ou block sur shutdown : ne retient pas"
arrete

echo "### V8, V9 : son et alarme"
prep disabled; echo "state: RUNNING" > "$R/proc/asound/card0/pcm0p/sub0/status"
lance; sleep 0.6
chk '[ "$(dodos)" = 0 ] && grep -q "éveillé : son" "$T/log"' "V8 son en cours : retenu"
echo closed > "$R/proc/asound/card0/pcm0p/sub0/status"; sleep 0.6
chk '[ "$(dodos)" -ge 1 ]' "V8 son fini : dort (au plus --relance après)"
arrete
prep disabled; echo $(( $(date +%s) + 30 )) > "$R/run/zveille/alarme"
lance; sleep 0.6
chk '[ "$(dodos)" = 0 ] && grep -q "alarme dans" "$T/log"' "V9 alarme dans 30 s : retenu"
echo $(( $(date +%s) + 600 )) > "$R/run/zveille/alarme"; sleep 0.3
chk '[ "$(dodos)" -ge 1 ]' "V9 alarme reportée à 10 min : dort (inotify)"
arrete

echo "### V18 : échéances de zalarmd (demande du shell 23, 06-s23-reveil.md § 2)"
# zalarmd pose son fichier par renommage : on fait de même
pose_zal() {	# pose_zal UID alarme minuteur reveil
	mkdir -p "$R/run/user/$1"
	printf 'alarme=%s\nminuteur=%s\nreveil=%s\n' "$2" "$3" "$4" > "$R/run/user/$1/.z"
	mv "$R/run/user/$1/.z" "$R/run/user/$1/zalarmd-prochaine"
}
maint() { date +%s; }
prep disabled; pose_zal 1000 $(( $(maint) + 30 )) 0 alarm
lance; sleep 0.6
chk '[ "$(dodos)" = 0 ] && grep -q "alarme dans" "$T/log"' "V18 alarme de zalarmd dans 30 s : retenu"
pose_zal 1000 $(( $(maint) + 600 )) 0 alarm; sleep 0.4
chk '[ "$(dodos)" -ge 1 ]' "V18 reportée à 10 min, réveil possible : dort (inotify sur la session)"
arrete
prep enabled; lance
pose_zal 1001 0 $(( $(maint) + 20 )) alarm	# session ouverte après le départ
ctl "screen off"; sleep 0.6
chk '[ "$(dodos)" = 0 ] && grep -q "alarme dans" "$T/log"' "V18 minuteur dans 20 s, session ouverte après le départ : retenu"
pose_zal 1001 0 0 alarm; sleep 0.4
chk '[ "$(dodos)" -ge 1 ]' "V18 minuteur arrêté : dort (dossier de la session suivi)"
arrete
prep disabled; pose_zal 1000 $(( $(maint) + 600 )) 0 sans-droit
lance; sleep 0.6
chk '[ "$(dodos)" = 0 ] && grep -q "réveil impossible (reveil=sans-droit)" "$T/log"' "V18 alarme dans 10 min, reveil=sans-droit : retenu, dit pourquoi"
rm "$R/run/user/1000/zalarmd-prochaine"; sleep 0.4
chk '[ "$(dodos)" -ge 1 ]' "V18 plus rien d'armé (fichier retiré) : dort"
arrete
prep disabled; pose_zal 1000 $(( $(maint) - 100 )) 0 sans-droit
lance; sleep 0.6
chk '[ "$(dodos)" -ge 1 ]' "V18 échéance passée, reveil=sans-droit : ne retient pas"
arrete

echo "### V19 : câble et batterie chaude (revue de la garde de température)"
alim() {	# alim NOM TYPE ONLINE
	mkdir -p "$R/sys/class/power_supply/$1"
	echo "$2" > "$R/sys/class/power_supply/$1/type"; echo "$3" > "$R/sys/class/power_supply/$1/online"
}
prep disabled; alim max77705-charger USB 1; alim battery Battery 1
lance; sleep 0.6
chk '[ "$(dodos)" = 0 ] && grep -q "câble branché (max77705-charger)" "$T/log"' "V19 câble branché : retenu, dit lequel"
arrete
prep disabled; alim max77705-charger USB 0; alim battery Battery 1
lance; sleep 0.6
chk '[ "$(dodos)" -ge 1 ]' "V19 câble débranché (online 0 ; la batterie « online » ne compte pas) : dort"
arrete
prep disabled; mkdir -p "$R/run/zsonde"; echo 431 > "$R/run/zsonde/batterie"
lance; sleep 0.6
chk '[ "$(dodos)" = 0 ] && grep -q "batterie à 43,1 °C" "$T/log"' "V19 batterie à 43,1 °C : retenu"
arrete
prep disabled; mkdir -p "$R/run/zsonde"; echo 429 > "$R/run/zsonde/batterie"
lance; sleep 0.6
chk '[ "$(dodos)" -ge 1 ]' "V19 batterie à 42,9 °C : dort"
arrete

echo "### V10 à V13"
prep disabled; "$T/zveille" --racine "$R" --delai 0.1 --grace 100000000 > "$T/log" 2>&1 & PIDZ=$!; sleep 0.6
chk '[ "$(dodos)" = 0 ] && grep -q "démarrage récent" "$T/log"' "V10 démarrage récent : retenu"
arrete
prep disabled; lance --simulation; sleep 0.6
chk '[ "$(dodos)" -ge 1 ] && grep -q dormirait "$T/log" && [ ! -s "$R/sys/power/state" ]' "V11 simulation : « dormirait », state jamais écrit"
arrete
prep disabled; lance --pour 1; sleep 1.6; n1=$(dodos); sleep 0.8
chk '[ "$n1" -ge 1 ] && [ "$(dodos)" = "$n1" ] && grep -q "essai fini" "$T/log"' "V12 --pour 1 : $n1 sommeil(s) pendant l'essai, plus rien après"
arrete
prep enabled; lance; kill -USR1 "$PIDZ"; sleep 0.2
chk 'grep -q "état : écran allumé" "$T/log"' "V13 SIGUSR1 : dit ce qui le retient"

echo "### V14 : sans sondage"
c1=$(awk '/^voluntary_ctxt_switches/ {print $2}' "/proc/$PIDZ/status"); sleep 2
c2=$(awk '/^voluntary_ctxt_switches/ {print $2}' "/proc/$PIDZ/status")
chk '[ "$c1" = "$c2" ]' "V14 écran allumé : aucun réveil du processus en 2 s ($c1 -> $c2)"
arrete

echo "### V15 : écran publié par zenergie-b1lte"
pub() { printf 'mode=standard\nscreen=%s\nmouvement=0\n' "$1" > "$R/run/zenergie-b1lte.new"; mv -f "$R/run/zenergie-b1lte.new" "$R/run/zenergie-b1lte"; }
prep enabled; lance; sleep 0.2; pub off; sleep 0.6; n1=$(dodos); pub on; sleep 0.3; n2=$(dodos); sleep 0.5
chk '[ "$n1" -ge 1 ] && [ "$(dodos)" = "$n2" ] && grep -q "écran éteint" "$T/log" && grep -q "écran allumé" "$T/log"' "V15 publication screen=off : dort ($n1) ; screen=on : plus de sommeil"
arrete
prep enabled; pub off; lance; sleep 0.6
chk '[ "$(dodos)" -ge 1 ]' "V15 au départ : screen=off publié prime sur le DSI allumé"
arrete
rm -f "$R/run/zenergie-b1lte"

echo "### V16 : chien de garde du SoC au noyau, crochet présent"
prep disabled; rmdir "$R/sys/bus/platform/drivers/s3c2410-wdt/10050000.watchdog"; lance; sleep 0.8
chk '[ "$(dodos)" = 0 ] && grep -q "pas au noyau" "$T/log" && [ ! -s "$R/sys/power/state" ] && [ ! -e "$R/crochet.log" ]' "V16 s3c2410_wdt non lié : ne dort pas, crochet non appelé"
arrete
prep disabled; rm -f "$R/usr/local/lib/zveille/crochet"; lance; sleep 0.8
chk '[ "$(dodos)" = 0 ] && grep -q "crochet de veille absent" "$T/log" && [ ! -s "$R/sys/power/state" ]' "V16 crochet absent : ne dort pas"
arrete

echo "### V17 : crochet autour du gel"
prep disabled; lance; sleep 0.5; n=$(dodos); arrete
c=$(tr '
' '|' < "$R/crochet.log" 2>/dev/null)
chk '[ "$n" -ge 1 ] && case "$c" in "pre suspend|post suspend|"*) true ;; *) false ;; esac && [ "$(grep -c "^pre" "$R/crochet.log")" = "$(grep -c "^post" "$R/crochet.log")" ]' "V17 pre puis post autour de chaque gel ($n gel(s) ; ${c:0:40})"
prep disabled; : > "$R/pre.echec"; lance; sleep 0.5
chk '[ "$(dodos)" = 0 ] && [ ! -s "$R/sys/power/state" ] && grep -q "^post" "$R/crochet.log" && grep -q "crochet pre : code 1" "$T/log"' "V17 pre en échec : post appelé, pas de gel"
arrete
prep disabled; : > "$R/pre.allume"; lance; sleep 0.5
chk '[ "$(dodos)" = 0 ] && [ ! -s "$R/sys/power/state" ] && [ "$(grep -c "^pre" "$R/crochet.log")" = "$(grep -c "^post" "$R/crochet.log")" ]' "V17 écran rallumé pendant pre : post appelé, pas de gel"
arrete
prep disabled; lance --simulation; sleep 0.5
chk '[ "$(dodos)" -ge 1 ] && [ ! -e "$R/crochet.log" ]' "V17 --simulation : crochet jamais appelé"
arrete

echo
if [ "$NKO" = 0 ]; then echo "TOUT OK ($NOK contrôles)"; else echo "$NKO KO, $NOK OK"; exit 1; fi

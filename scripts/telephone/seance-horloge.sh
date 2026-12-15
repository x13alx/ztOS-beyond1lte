#!/bin/bash
# seance-horloge : la séance de l'Horloge et de zalarmd sur le téléphone
# (ztOS 0.6, shell 23, vague 2 lot 4). Marche à suivre :
# docs/seances/seance-horloge-06.md. Envoyé en metro par
# scripts\pilote-b1lte.ps1 (H1, H2, H3) ou scripts\releve-systeme.ps1
# -Entete MARCHE=Hn. Écrit pour ztOS beyond1lte, 2026-12-14.
#
#   MARCHE=H1  état, lecture seule (aucune alarme posée)                 1 min
#   MARCHE=H2  une alarme à +2 min et un minuteur de 20 s, téléphone      6 min
#              éveillé : sonnerie, son, quiet, report, arrêt ; tout retiré
#   MARCHE=H3  zalarmd tué pendant une sonnerie : systemd le relance,     5 min
#              la sonnerie reprend ; tout retiré
#   MARCHE=H4  réveil depuis la veille (s2idle) : une alarme à +3 min,    6 min
#              systemctl suspend, le téléphone doit se réveiller et sonner.
#              SEULEMENT après H1 « reveil=alarm » et la veille du shell 12 ;
#              le noyau écrit l'alarme 0 de la RTC (règle 11 : valeurs en
#              service, zrtc-b1lte mode alarme ; accord de séance de x13alx du
#              2026-12-14, 13 h 30)
#
# Ce que le script ne fait jamais : écrire dans /sys ou /dev, lire l'heure de
# la RTC (une lecture est une écriture RUDR au PMIC), toucher une partition.
# Il ne garde rien : chaque alarme et chaque minuteur posés sont retirés,
# même en cas d'arrêt (piège EXIT). Dernière ligne : « == resultat Hn :
# CONFORME » ou « … : ARRET (raison) ».
export LC_ALL=C XDG_RUNTIME_DIR=/run/user/$(id -u)
MARCHE=${MARCHE:-H1}
POSES=()	# « a ID » ou « m ID » : à retirer à la fin
ECARTS=0

t() { echo; echo "===== $*"; }
ok() { echo "ok  $*"; }
ecart() { echo "ECART  $*"; ECARTS=$((ECARTS + 1)); }
arret() { echo "== resultat $MARCHE : ARRET ($*)"; exit 1; }
champ() { printf '%s\n' "$1" | tr '|' '\n' | sed -n "s/^$2=//p" | head -n 1; }
etat() { champ "$(zalarm status 2>/dev/null | head -n 1)" "$1"; }
range() {
	for p in "${POSES[@]}"; do
		set -- $p
		if [ "$1" = a ]; then zalarm delete "id=$2" > /dev/null 2>&1; else zalarm timer delete "id=$2" > /dev/null 2>&1; fi
	done
	[ ${#POSES[@]} -gt 0 ] && echo "(rangé : ${#POSES[@]} échéance(s) d'essai retirée(s))"
}
trap range EXIT
# attend SECONDES CMD… : vrai dès que la commande réussit
attend() {
	local fin=$((SECONDS + $1)); shift
	until "$@" > /dev/null 2>&1; do
		[ "$SECONDS" -ge "$fin" ] && return 1
		sleep 1
	done
}
sonne() { [ "$(etat sonne)" = "$1" ]; }
pid_zalarmd() { pgrep -u "$(id -u)" -x zalarmd | head -n 1; }
# une alarme d'une fois, à l'heure locale dans N minutes pleines (marge de 20 s au moins)
alarme_dans() {
	local n=$1 s
	s=$(date +%S)
	[ "${s#0}" -gt 40 ] && n=$((n + 1))
	local h m
	h=$(date -d "+$n min" +%H); m=$(date -d "+$n min" +%M)
	R=$(zalarm set "h=$((10#$h))" "m=$((10#$m))" jours=0 "libelle=Séance $MARCHE" report=1) || arret "set refusé : $R"
	ID=$(champ "$R" id)
	POSES+=("a $ID")
	echo "alarme $ID pour $h:$m (prochaine=$(champ "$R" prochaine))"
}

t "contexte"
date -u +%FT%TZ; uname -r; uname -v | cut -c1-40
command -v zalarm > /dev/null || arret "zalarm absent : image sans zalarmd"
systemctl --user is-enabled zalarmd.socket zalarmd.service 2>&1 | tr '\n' ' '; echo "(activation)"
systemctl --user is-active zalarmd.socket 2>&1

t "H1 : le service et son droit de réveil"
V=$(zalarm version 2>&1 | head -n 1)
[ "$(champ "$V" version)" = 1 ] && ok "zalarmd répond : $V" || arret "zalarmd ne répond pas : $V"
S=$(zalarm status | head -n 1); echo "status : $S"
P=$(pid_zalarmd)
if [ -n "$P" ]; then
	grep -E '^Cap(Eff|Amb|Prm)' "/proc/$P/status"
	if [ $(( 0x$(sed -n 's/^CapEff:\t*//p' "/proc/$P/status") >> 35 & 1 )) = 1 ]; then
		ok "CAP_WAKE_ALARM effectif dans zalarmd"
	else
		ecart "CAP_WAKE_ALARM absent de zalarmd (AmbientCapabilities de l'unité non passée)"
	fi
else
	ecart "zalarmd ne tourne pas après « version » (activation par socket ?)"
fi
R=$(champ "$S" reveil)
[ "$R" = alarm ] && ok "réveil depuis la veille : prêt" || ecart "reveil=$R : une alarme ne sortira pas le téléphone de la veille"
journalctl --user -u zalarmd -b --no-pager 2>/dev/null | grep -E 'réveil depuis la veille|lancé|refus' | tail -n 5
ls /sys/class/rtc/ 2>/dev/null | tr '\n' ' '; echo "(rtc)"
cat /sys/class/rtc/rtc0/name 2>/dev/null
[ -e /sys/class/rtc/rtc0/wakealarm ] && ok "rtc0/wakealarm présent" || ecart "rtc0/wakealarm absent"
cat /sys/class/rtc/rtc0/device/power/wakeup /sys/class/rtc/rtc0/power/wakeup 2>/dev/null | head -n 1
cat /sys/power/mem_sleep 2>/dev/null
ls -l "$XDG_RUNTIME_DIR/zalarmd-prochaine" "$XDG_RUNTIME_DIR/ztos-live/zthorloge" 2>&1 | sed 's/^/  /'
ls ~/.local/share/ztos/zalarmd/ 2>&1 | sed 's/^/  base : /'

if [ "$MARCHE" = H2 ]; then
	t "H2 : alarme, téléphone éveillé (x13alx : écouter et regarder l'écran)"
	echo "ALERTE ECOUTE : une alarme va sonner dans 2 à 3 min, au haut-parleur, au volume de la sonnerie"
	alarme_dans 2
	cat "$XDG_RUNTIME_DIR/ztos-live/zthorloge" 2>/dev/null | sed 's/^/  tuile : /'
	cat "$XDG_RUNTIME_DIR/zalarmd-prochaine" 2>/dev/null | sed 's/^/  veille : /'
	attend 200 sonne "a$ID" && ok "elle sonne ($(date +%T))" || arret "elle n'a pas sonné"
	sleep 2
	[ "$(etat son)" = 1 ] && pgrep -a pw-play | head -n 1 && ok "son lancé (pw-play)" || ecart "pas de son (pw-play absent ?)"
	sleep 8
	zalarm quiet > /dev/null; sleep 1
	[ "$(etat son)" = 0 ] && [ "$(etat sonne)" = "a$ID" ] && ok "quiet : le son se tait, la sonnerie reste" || ecart "quiet"
	zalarm snooze "id=$ID" > /dev/null && ok "report d'une minute" || ecart "snooze refusé"
	attend 100 sonne "a$ID" && ok "elle resonne après le report ($(date +%T))" || ecart "pas de seconde sonnerie"
	zalarm stop "id=$ID" > /dev/null && ok "arrêtée" || ecart "stop refusé"
	[ "$(etat sonne)" = 0 ] && ok "plus rien ne sonne" || ecart "sonne encore : $(etat sonne)"
	t "H2 : minuteur de 20 s"
	R=$(zalarm timer set duree=20 "libelle=Séance $MARCHE") || arret "timer set refusé"
	MID=$(champ "$R" id); POSES+=("m $MID")
	zalarm timer start "id=$MID" > /dev/null
	attend 40 sonne "m$MID" && ok "le minuteur sonne ($(date +%T))" || ecart "le minuteur n'a pas sonné"
	zalarm timer stop "id=$MID" > /dev/null && ok "minuteur arrêté" || ecart "timer stop"
fi

if [ "$MARCHE" = H3 ]; then
	t "H3 : zalarmd tué pendant la sonnerie"
	alarme_dans 2
	attend 200 sonne "a$ID" || arret "elle n'a pas sonné"
	P=$(pid_zalarmd); echo "zalarmd $P tué (SIGKILL)"
	kill -9 "$P"
	attend 20 sh -c "[ -n \"\$(pgrep -u $(id -u) -x zalarmd)\" ] && [ \"\$(pgrep -u $(id -u) -x zalarmd)\" != $P ]" \
		&& ok "relancé par systemd ($(pid_zalarmd))" || ecart "pas relancé (Restart=on-failure)"
	attend 20 sonne "a$ID" && ok "la sonnerie a repris" || ecart "la sonnerie n'a pas repris"
	[ "$(pgrep -c -u "$(id -u)" pw-play)" -le 1 ] && ok "un seul lecteur de son" || ecart "un lecteur de l'ancien service traîne"
	zalarm stop "id=$ID" > /dev/null
fi

if [ "$MARCHE" = H4 ]; then
	t "H4 : réveil depuis la veille"
	[ "$(etat reveil)" = alarm ] || arret "reveil=$(etat reveil) : H4 n'a pas de sens"
	grep -q s2idle /sys/power/mem_sleep 2>/dev/null || arret "pas de s2idle"
	A=$(cat /sys/power/suspend_stats/success 2>/dev/null)
	alarme_dans 3
	echo "ALERTE VEILLE : le téléphone s'endort maintenant ; il doit se réveiller et sonner vers $(date -d '+3 min' +%H:%M)"
	sleep 5
	sudo -n systemctl suspend || arret "suspend refusé"
	attend 300 sonne "a$ID" && ok "réveillé et sonne ($(date +%T))" || ecart "pas de sonnerie après la veille"
	B=$(cat /sys/power/suspend_stats/success 2>/dev/null)
	echo "suspend_stats/success : $A -> $B"
	[ -n "$B" ] && [ "$B" != "$A" ] && ok "une veille a eu lieu" || ecart "aucune veille comptée"
	journalctl -k -b --no-pager 2>/dev/null | grep -iE 'PM: suspend|wakeup|rtc' | tail -n 8
	zalarm stop "id=$ID" > /dev/null
fi

t "fin"
[ "$ECARTS" = 0 ] && echo "== resultat $MARCHE : CONFORME" || echo "== resultat $MARCHE : ARRET ($ECARTS écart(s))"
echo FIN_PILOTE

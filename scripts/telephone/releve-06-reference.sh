#!/bin/bash
# releve-06-reference.sh : mesures de référence de la 0.6, le même relevé
# AVANT (sur ztOS 0.5.3.3) et APRÈS (sur la 0.6), pour comparer : démarrage,
# mémoire (globale, par service, PSS de la session), réveils et temps
# processeur par processus sur deux fenêtres, interruptions, températures,
# fréquences, et, avec APPLIS=N, le coût au repos de N applications ouvertes
# une à une. Écrit pour ztOS beyond1lte, 2026-12-14 (0.6, shell 2 ; protocole :
# docs/etudes/etude-06-bancs-outils.md, 9.4 ; tableau des résultats :
# docs/materiel/releve-reference-06.md).
#
# LECTURE SEULE, en metro, SANS sudo : /proc, /sys, /run/zbatt, systemctl,
# systemd-analyze, ps, free. Rien n'est écrit sur le téléphone (tout reste dans
# des variables du shell), rien n'est lancé ni fermé. Ni la ligne de commande
# du noyau entière, ni l'état de zmodemd, ni le journal ne sont lus ; adresses
# MAC et suites de 14 chiffres ou plus sont masquées avant l'envoi.
#
# Envoyé par la console série (PowerShell, racine du dépôt, PuTTY fermé) :
#   powershell -ExecutionPolicy Bypass -File scripts\releve-systeme.ps1 -Script releve-06-reference.sh -Borne FIN_RELEVE_06_REFERENCE -Attente 400
# coût des applis (le script demande d'ouvrir puis de fermer chaque appli) :
#   … -Entete "APPLIS=6" -Alerte "CONSIGNE" -AlerteLigne -Attente 1800
# Ou à la main sur le téléphone : bash releve-06-reference.sh
#
# Variables : D (durée d'une fenêtre, 60 s), APPLIS (0), POSE (20 s : temps
# laissé à une appli pour se poser). Durée : 2 fenêtres, soit 2 min 20 s
# environ ; 2 min de plus par appli.
set -u
D=${D:-60}
PR=${RELEVE_06_PROC:-/proc}	# essai à vide seulement (scripts/test-releve-06-reference.sh) : faux /proc pour photo, globaux, irq
F=FIN_; F=${F}RELEVE_06_REFERENCE	# borne assemblée : l'écho du script ne la contient pas
masque() { sed -u -E -e 's/([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}/<MAC>/g' -e 's/[0-9]{14,}/<N>/g'; }
session() { pgrep -u "$(id -u)" | sort; }
section() { echo; echo "===== $*"; }
un() { local l=; [ -r "$1" ] && IFS= read -r l < "$1" 2>/dev/null; printf '%s' "$l"; }
ecran() {
	local f v
	for f in /sys/class/drm/card*-DSI-*/enabled; do v=$(un "$f"); case $v in enabled) echo 1; return ;; disabled) echo 0; return ;; esac; done
	for f in /sys/class/drm/card*-DSI-*/dpms; do v=$(un "$f"); case $v in On) echo 1; return ;; Off|Standby|Suspend) echo 0; return ;; esac; done
	echo '?'
}
# photo : « P tgid volontaires involontaires fils nom » (somme sur les fils du
# processus ; le nom est celui du fil principal) et « C pid tics nom » (utime + stime)
photo() {
	awk '
		function range() { if (t != "") { v[t] += a; n[t] += b; f[t]++; if (p == t || !(t in nom)) nom[t] = c } }
		FNR == 1 { range(); t = ""; p = ""; a = 0; b = 0 }
		/^Name:/ { c = $2 }
		/^Tgid:/ { t = $2 }
		/^Pid:/ { p = $2 }
		/^voluntary_ctxt_switches:/ { a = $2 }
		/^nonvoluntary_ctxt_switches:/ { b = $2 }
		END { range(); for (t in v) print "P", t, v[t], n[t], f[t], nom[t] }' "$PR"/[0-9]*/task/[0-9]*/status 2>/dev/null
	awk '{ p = $1; c = $0; sub(/^[0-9]+ \(/, "", c); sub(/\) .*$/, "", c); r = $0; sub(/^.*\) /, "", r); split(r, x, " ")
		print "C", p, x[12] + x[13], c }' "$PR"/[0-9]*/stat 2>/dev/null
}
globaux() { awk '$1 == "cpu" { t = 0; for (i = 2; i <= 9; i++) t += $i; print "tot", t; print "occ", t - $5 - $6 }
	$1 == "ctxt" || $1 == "intr" || $1 == "processes" { print $1, $2 }' "$PR/stat"; }
irq() { awk 'NR == 1 { nc = NF; next } { s = 0; for (i = 2; i <= nc + 1 && $i ~ /^[0-9]+$/; i++) s += $i; d = ""; for (j = i; j <= NF; j++) d = d " " $j; print $1, s, d }' "$PR/interrupts"; }
ecart2() {	# ecart2 AVANT APRES : « écart clé reste », les plus grands d'abord
	awk 'NR == FNR { a[$1] = $2; next } { e = $2 - a[$1]; if (e > 0) { r = ""; for (i = 3; i <= NF; i++) r = r " " $i; print e, $1 r } }' <(printf '%s\n' "$1") <(printf '%s\n' "$2") | sort -rn
}
fenetre() {	# fenetre NOM : D secondes sans rien lancer, puis les écarts
	local p0 p1 g0 g1 i0 i1 s0 s1 u0 u1 e0 e1 c0 c1
	e0=$(ecran); c0=$(un /run/zbatt/current_now)
	p0=$(photo); g0=$(globaux); i0=$(irq); s0=$(cat /proc/softirqs); read -r u0 _ < /proc/uptime
	sleep "$D"
	p1=$(photo); g1=$(globaux); i1=$(irq); s1=$(cat /proc/softirqs); read -r u1 _ < /proc/uptime
	e1=$(ecran); c1=$(un /run/zbatt/current_now)
	section "fenêtre $1 : $D s demandées, de $u0 à $u1 s ; écran $e0 -> $e1 ; courant zbatt $c0 -> $c1 µA (republié une fois par minute)"
	echo "-- globaux (écart sur la fenêtre : tot et occ en tics de tous les cœurs ; ctxt, intr, processes)"
	ecart2 "$g0" "$g1"
	echo "-- interruptions, 15 premières lignes (écart, ligne, nom)"
	ecart2 "$i0" "$i1" | head -n 15
	echo "-- softirqs TIMER, HRTIMER, SCHED, RCU (avant, puis après ; une colonne par cœur)"
	printf '%s\n' "$s0" | grep -E 'TIMER|SCHED|RCU'; printf '%s\n' "$s1" | grep -E 'TIMER|SCHED|RCU'
	echo "-- réveils par processus, 30 premiers (écart des changements de contexte VOLONTAIRES, tgid, involontaires, fils, nom)"
	ecart2 "$(printf '%s\n' "$p0" | awk '$1 == "P" { print $2, $3, $4, $5, $6 }')" "$(printf '%s\n' "$p1" | awk '$1 == "P" { print $2, $3, $4, $5, $6 }')" | head -n 30
	echo "-- temps processeur par processus, 20 premiers (écart en tics de 10 ms, pid, nom)"
	ecart2 "$(printf '%s\n' "$p0" | awk '$1 == "C" { print $2, $3, $4 }')" "$(printf '%s\n' "$p1" | awk '$1 == "C" { print $2, $3, $4 }')" | head -n 20
	echo "-- processus présents : $(printf '%s\n' "$p0" | grep -c '^P ') avant, $(printf '%s\n' "$p1" | grep -c '^P ') après"
}
memoire_session() {	# PSS de chaque processus de la session (smaps_rollup se lit sans root pour les siens)
	local p
	echo "pid nom fils Rss Pss Pss_Anon Pss_File Pss_Shmem Prive(USS) Swap (Kio)"
	for p in $(pgrep -u "$(id -u)"); do
		[ -r "/proc/$p/smaps_rollup" ] || continue
		awk -v p="$p" -v n="$(un "/proc/$p/comm")" -v f="$(ls "/proc/$p/task" 2>/dev/null | wc -l)" '
			/^Rss:/ { r = $2 } /^Pss:/ { s = $2 } /^Pss_Anon:/ { a = $2 } /^Pss_File:/ { fi = $2 } /^Pss_Shmem:/ { sh = $2 }
			/^Private_(Clean|Dirty):/ { u += $2 } /^Swap:/ { w = $2 }
			END { print p, n, f, r, s, a, fi, sh, u, w }' "/proc/$p/smaps_rollup" 2>/dev/null
	done | sort -k5 -rn
}
# une_appli K N : attend qu'une appli s'ouvre (processus neufs de la session, vus
# à deux passages de suite), la laisse se poser, relève sa mémoire et une fenêtre,
# puis attend sa fermeture. Rien n'est lancé ni fermé par le script.
une_appli() {
	local avant vus neufs t=0 p reste
	avant=$(session); vus=
	echo "CONSIGNE $1/$2 : OUVRE UNE APPLI sur le téléphone (une seule), puis ne touche plus à rien"
	while [ "$t" -lt 120 ]; do
		sleep 2; t=$((t + 2))
		neufs=$(comm -13 <(printf '%s\n' "$avant") <(session))
		p=$(comm -12 <(printf '%s\n' "$vus") <(printf '%s\n' "$neufs"))
		[ -n "$p" ] && break
		vus=$neufs
	done
	[ -n "$p" ] || { echo "appli $1 : aucun processus neuf en 120 s"; return 1; }
	sleep "${POSE:-20}"
	neufs=$(comm -13 <(printf '%s\n' "$avant") <(session))
	sleep 2
	neufs=$(comm -12 <(printf '%s\n' "$neufs") <(session))
	section "appli $1 : processus neufs : $(for p in $neufs; do printf '%s(%s) ' "$(un "/proc/$p/comm")" "$p"; done)"
	echo "-- mémoire de la session, appli ouverte et posée (à comparer au relevé sans appli : lignes de l'appli et de ztmetro)"
	memoire_session | head -n 16
	fenetre "appli $1, ouverte, au premier plan, sans y toucher"
	echo "CONSIGNE $1/$2 : FERME L'APPLI (retour à l'accueil, puis fermeture dans le sélecteur)"
	t=0
	while [ "$t" -lt 120 ]; do
		reste=; for p in $neufs; do [ -d "/proc/$p" ] && reste=1; done
		[ -z "$reste" ] && break
		sleep 2; t=$((t + 2))
	done
	echo "appli $1 : $([ -z "$reste" ] && echo "fermée après $t s" || echo 'TOUJOURS LÀ après 120 s')"
	sleep 5
}
# essai à vide seulement : les fonctions sans le relevé (le script est alors lu par « . »)
[ "${RELEVE_06_FONCTIONS:-0}" = 1 ] && return 0
{
	section "contexte"
	date '+%F %T %Z'
	grep -E '^(PRETTY_NAME|VERSION_ID|ZTOS_KERNEL)=' /etc/os-release
	uname -rv
	cat /proc/uptime
	echo "zboot.* : $(tr ' ' '\n' < /proc/cmdline | grep '^zboot\.' | paste -sd' ')"
	echo "ecran=$(ecran)"
	for b in /sys/class/backlight/*; do [ -r "$b/brightness" ] && echo "luminosite ${b##*/} $(un "$b/brightness")/$(un "$b/max_brightness")"; done
	echo "zbatt : online=$(un /run/zbatt/online) capacity=$(un /run/zbatt/capacity) status=$(un /run/zbatt/status) voltage_now=$(un /run/zbatt/voltage_now) current_now=$(un /run/zbatt/current_now)"
	echo "minuteur zmesure : $(systemctl is-active zmesure-b1lte.timer 2>&1)"
	section "démarrage (systemd-analyze, ce démarrage)"
	systemctl is-system-running 2>&1
	systemd-analyze 2>&1
	systemd-analyze blame --no-pager 2>&1 | head -n 25
	systemd-analyze critical-chain --no-pager graphical.target 2>&1 | head -n 30
	echo "unités en échec : $(systemctl --failed --no-legend --no-pager 2>/dev/null | wc -l)"
	systemctl --failed --no-legend --no-pager 2>&1 | head -n 10
	section "mémoire : free -m, /proc/meminfo"
	free -m
	cat /proc/meminfo
	section "mémoire par service (cgroup memory.current, Kio), 30 premiers, puis les tranches"
	for f in /sys/fs/cgroup/system.slice/*.service/memory.current /sys/fs/cgroup/user.slice/*/memory.current /sys/fs/cgroup/user.slice/*/*/memory.current /sys/fs/cgroup/user.slice/*/*/*/memory.current; do
		[ -r "$f" ] || continue
		n=${f#/sys/fs/cgroup/}; echo "$(( $(un "$f") / 1024 )) ${n%/memory.current}"
	done | sort -rn | head -n 30
	for f in /sys/fs/cgroup/system.slice/memory.current /sys/fs/cgroup/user.slice/memory.current /sys/fs/cgroup/init.scope/memory.current; do
		[ -r "$f" ] && echo "$(( $(un "$f") / 1024 )) ${f#/sys/fs/cgroup/}"
	done
	section "processus : 30 plus gros (RSS Kio, pid, utilisateur, nom), nombre de processus et de fils"
	ps -eo rss,pid,user,comm --sort=-rss | head -n 31
	echo "processus : $(ls -d /proc/[0-9]* | wc -l) ; fils : $(ls -d /proc/[0-9]*/task/[0-9]* 2>/dev/null | wc -l)"
	section "mémoire de la session (PSS, sans root)"
	memoire_session
	section "températures : zones thermiques du noyau et alimentations (lecture de /sys seulement)"
	for z in /sys/class/thermal/thermal_zone*; do [ -r "$z/temp" ] && echo "${z##*/} $(un "$z/type") $(un "$z/temp") mode=$(un "$z/mode")"; done
	ls /sys/class/thermal/ 2>&1 | tr '\n' ' '; echo
	for a in /sys/class/power_supply/*; do
		[ -d "$a" ] || continue
		echo "${a##*/} : type=$(un "$a/type") status=$(un "$a/status") capacity=$(un "$a/capacity") temp=$(un "$a/temp") current_now=$(un "$a/current_now") current_avg=$(un "$a/current_avg") voltage_now=$(un "$a/voltage_now")"
	done
	section "fréquences (cpufreq : régulateur, fréquence, temps par palier) et états de repos (cpuidle, cœurs 0, 4, 6)"
	for p in /sys/devices/system/cpu/cpufreq/policy*; do
		[ -d "$p" ] || continue
		echo "${p##*/} : $(un "$p/scaling_governor") $(un "$p/scaling_cur_freq") kHz (min $(un "$p/scaling_min_freq"), max $(un "$p/scaling_max_freq"))"
		tr '\n' ';' < "$p/stats/time_in_state" 2>/dev/null; echo
	done
	for c in 0 4 6; do for s in /sys/devices/system/cpu/cpu$c/cpuidle/state*; do
		[ -d "$s" ] && echo "cpu$c ${s##*/} $(un "$s/name") usage=$(un "$s/usage") time_us=$(un "$s/time")"
	done; done
	fenetre "1 (état trouvé)"
	fenetre "2 (même état, pour la dispersion)"
	# coût au repos d'une appli ouverte : APPLIS=N (0 par défaut : partie sautée)
	k=0
	while [ "$k" -lt "${APPLIS:-0}" ]; do k=$((k + 1)); une_appli "$k" "${APPLIS:-0}"; done
	section "fin : écran $(ecran), $(date '+%T')"
} < /dev/null 2>&1 | masque
echo "$F"

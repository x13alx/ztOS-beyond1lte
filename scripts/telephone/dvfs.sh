#!/bin/sh
# dvfs.sh : la suite de la DVFS des grappes (marches D3 et D4 de
# docs/procedures/procedure-dvfs.md), d'un bloc, sur ztOS 0.5, avec un relevé AVANT et
# APRÈS : fréquences (PLL), temps par fréquence, courant de la batterie,
# températures. Écrit pour ztOS beyond1lte par x13alx, avec Claude
# (Anthropic), 2026-12-06, décision de x13alx du même jour (branche dvfs-051).
#
#   sh ~/dvfs-essai/dvfs.sh      (en utilisateur ; sudo demandé une fois)
#
# Écrit UN seul fichier, ~/dvfs.txt, terminé par FIN (même en cas d'arrêt).
# Durée : environ 30 min (5 + 2 + 10 + 10 + 1). CÂBLE DÉBRANCHÉ, téléphone
# posé, sans y toucher ; l'écran peut s'éteindre (Power) après chaque « oui ».
# Un son court à la fin.
#
# Règle 11 : la liste EXACTE de ce qui sera écrit est affichée, et rien
# n'est écrit avant que x13alx tape « oui » ; un 2e « oui » avant le
# gouverneur. Tout autre mot : retour au niveau de S-Boot, puis fin.
#
# AVANT (lecture seule ; un écart : arrêt sans rien écrire) :
#   noyau 0.5, ni zboot.dvfs ni zboot.gov sur la ligne de commande ; aucun
#   /etc/ztos/gov.* ni dvfs.* (ni dvfs.plafonds : plafonds = niveaux de
#   S-Boot) ; zgov-b1lte.service arrêté ; zboot-guards actif, zthermal en
#   marche, chien de garde relancé (« wdt: alive » < 2 min), pas de /run/zboot.nopet ; /usr/bin/zacpm-b1lte et la
#   copie de zgov-b1lte identiques au dépôt (SHA256SUMS de
#   scripts/prepare-dvfs-b1lte.sh) ; batterie en décharge, 30 % ou plus.
#   /etc/ztos/dvfs.read (fichier) : « dvfs table » (niveaux, tensions,
#   lignes PERMIS : le point 6 de D1, pas encore relevé) et « dvfs etat »
#   (PLL). Attendu : INIT 1053 / 1222 / 1378 MHz, sans ATTENTION ; FREQ
#   idem. Puis 5 min de relevés (courant toutes les 10 s, températures).
# D3 (« oui ») : little un niveau sous 1053 puis 1053 ; little, mid, big au
#   plancher, l'un après l'autre ; essai B : 10 min aux planchers ; retour
#   aux niveaux de S-Boot. Chaque requête : zacpm-b1lte dvfs set (liste
#   blanche, PLL relu, code 0 attendu).
# D4 (« oui ») : zgov-b1lte (la copie de la séance : temps par niveau) en
#   marche 10 min, plafonds = niveaux de S-Boot, ZV_G3D=0 (aucune requête
#   pour le G3D) ; son interrupteur gov.on est dans /run/dvfs-essai (JAMAIS
#   /etc/ztos/gov.on : rien ne démarre au prochain démarrage) ; arrêt par
#   gov.off, puis retour aux niveaux de S-Boot.
# APRÈS : « dvfs etat » (1053 / 1222 / 1378 attendus), températures,
#   récapitulatif (courant moyen, températures, charge, temps par fréquence)
#   pour l'avant, l'essai B et le gouverneur.
# Arrêts (vérifiés à chaque relevé) : LITTLE, MID, BIG ou ISP >= 85,0 °C,
# G3D >= 80,0 °C (docs/procedures/procedure-dvfs.md 1), /run/zthermal.hot, gouverneur
# arrêté seul (/run/zgov-b1lte.arret). Une requête qui rend 1 (APM muette)
# ou 3 (PLL non conforme), ou un arrêt de chaleur : PLUS AUCUNE requête,
# fichiers retirés, « REDÉMARRE le téléphone » (S-Boot repose ses fréquences ; les
# tensions du PMIC, elles, peuvent rester : non vérifié, LDO18M est resté).
# Une requête refusée (2) : retour aux niveaux de S-Boot, puis fin.
#
# Variables de test (scripts/test-dvfs-telephone.sh ; aucune sur le
# téléphone) : DV_A, DV_OUT, DV_ZACPM, DV_CONF, DV_RUN, DV_BAT, DV_STAT,
# DV_CMDLINE, DV_UPTIME, DV_TTY, DV_MIN (secondes par minute, 60), DV_PAS (10),
# DV_NOYAU (motif de uname -r).
set -u
A=${DV_A:-$HOME/dvfs-essai}
OUT=${DV_OUT:-$HOME/dvfs.txt}
ZACPM=${DV_ZACPM:-/usr/bin/zacpm-b1lte}
CONF=${DV_CONF:-/etc/ztos}
RUN=${DV_RUN:-/run}
BAT=${DV_BAT:-/run/zbatt}
STAT=${DV_STAT:-/proc/stat}
CMDLINE=${DV_CMDLINE:-/proc/cmdline}
UPTIME=${DV_UPTIME:-/proc/uptime}
TTY=${DV_TTY:-/dev/tty}
MIN=${DV_MIN:-60}
PAS=${DV_PAS:-10}
NOYAU=${DV_NOYAU:-*-ztos0.5*-beyond1lte}
GOVCONF=$RUN/dvfs-essai
# ztOS 0.5.1 : gov.on et dvfs.on sont posés dans l'image et zgov-b1lte.service
# tourne. Pour la séance : avec un « oui », le service est arrêté et les deux
# fichiers sont mis de côté ICI (pas dans /run : un redémarrage en pleine
# séance ne les perd pas), puis remis à la fin, toujours (fin). Le gouverneur
# de l'image repart au redémarrage suivant.
COTE=$CONF/seance-dvfs
IMAGE051= DE_COTE= POSE_ON= POSE_READ=
ECARTS=0
ECRIT=		# 1 dès la première requête envoyée
BLOQUE=		# 1 : plus aucune requête (APM, PLL, chaleur)
GOVPID= VEILLEUR= RETOUR_FAIT=
SB_LITTLE=1053 SB_MID=1222 SB_BIG=1378	# niveaux de S-Boot (D1, 2026-12-04)

: > "$OUT"
w() { echo "$*" >> "$OUT"; }
dit() { echo "$*"; w "$*"; }
ok() { w "ok     $*"; }
ko() { w "ECART  $*"; ECARTS=$((ECARTS + 1)); }
chk() { case "$2" in $3) ok "$1 : $2" ;; *) ko "$1 : « $2 » (attendu $3)" ;; esac; }
# proche LIBELLÉ VU MHZ : VU à 1 % près de MHZ (le PLL donne des MHz entiers)
proche() {
	if [ -n "$2" ] && awk -v v="$2" -v f="$3" 'BEGIN { d = v - f; if (d < 0) d = -d; exit !(d * 100 <= f) }'; then
		ok "$1 : $2 MHz"; else ko "$1 : « $2 » MHz (attendu $3)"; fi
}
s() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
attendu() { sed -n "s/^\([0-9a-f]\{64\}\)  $1\$/\1/p" "$A/SHA256SUMS" 2>/dev/null; }
existe() { if [ -e "$1" ] || [ -L "$1" ]; then echo present; else echo absent; fi; }
oui() {	# oui <question> : 0 seulement si x13alx tape exactement « oui »
	printf '%s\nTape oui pour continuer (tout autre mot arrete) : ' "$1"
	read -r r <&3 || r=
	# ni oui, ni non, ni vide (une faute de frappe) : la question une seconde fois
	case $r in oui | non | '') ;; *) w "reponse : « $r »"; printf 'Ni oui ni non. Tape oui ou non : '; read -r r <&3 || r= ;; esac
	w "question : $1 ; reponse : « $r »"
	[ "$r" = oui ]
}

# --- fin : toujours (trap) ---
# remettre : gov.on et dvfs.on de l'image (0.5.1) remis à leur place
remettre() {
	sudo -n mv "$COTE/gov.on" "$COTE/dvfs.on" "$CONF/" && sudo -n rmdir "$COTE" && DE_COTE=
	if [ "$(existe "$CONF/gov.on") $(existe "$CONF/dvfs.on") $(existe "$COTE")" = "present present absent" ]; then
		ok "gov.on et dvfs.on de l'image remis"
		dit "REDEMARRE le telephone : le gouverneur de la 0.5.1 (zgov-b1lte.service) repart au demarrage."
	else
		ko "gov.on et dvfs.on de l'image PAS remis (ils sont dans $COTE)"
		dit "A FAIRE A LA MAIN : sudo mv $COTE/gov.on $COTE/dvfs.on $CONF/ ; sudo rmdir $COTE"
	fi
}
fin() {
	rc=$?
	trap - EXIT INT TERM HUP
	gov_stop
	# interruption après des requêtes (Ctrl+C, refus) : niveaux de S-Boot remis
	if [ -n "$ECRIT" ] && [ -z "$BLOQUE" ] && [ -z "$RETOUR_FAIT" ]; then retour "fin" || ko "retour en fin : echec"; fi
	# seulement ce que la séance a posé : sur une 0.5.1, dvfs.on peut être celui de l'image
	[ -z "$POSE_ON" ] || sudo -n rm -f "$CONF/dvfs.on"
	[ -z "$POSE_READ" ] || sudo -n rm -f "$CONF/dvfs.read"
	sudo -n rm -rf "${GOVCONF:?}"
	[ -z "$DE_COTE" ] || remettre
	w "fichiers : dvfs.on $(existe "$CONF/dvfs.on"), dvfs.read $(existe "$CONF/dvfs.read"), $GOVCONF $(existe "$GOVCONF")"
	if [ -n "$BLOQUE" ]; then
		dit "REDEMARRE le telephone (S-Boot repose ses frequences ; tensions du PMIC : non verifie) : des requetes ont pu laisser les grappes sous le niveau de S-Boot."
	fi
	[ -z "$VEILLEUR" ] || kill "$VEILLEUR" 2>/dev/null
	# « ecarts : 0 » ne vaut que si la dernière ligne utile est atteinte
	# (FINI=1) ou si un ARRET a été dit ; sinon : INTERROMPU (2026-12-11)
	if [ -n "$SIGNAL" ]; then w "interrompu : signal $SIGNAL"; w "== resultat : INTERROMPU"
	elif [ "$FINI" != 1 ] && [ "$ARRETE" != 1 ]; then w "interrompu : sortie avant la fin (code $rc)"; w "== resultat : INTERROMPU"; fi
	w "ecarts : $ECARTS"
	w "fin $(date '+%F %T'), code $rc"
	echo FIN >> "$OUT"
	exit "$rc"
}
FINI=0 ARRETE=0 SIGNAL=
trap fin EXIT
trap 'w "interrompu (signal)"; SIGNAL=INT; exit 130' INT
trap 'w "interrompu (signal)"; SIGNAL=TERM; exit 143' TERM
trap 'w "interrompu (signal)"; SIGNAL=HUP; exit 129' HUP
exec 3< "$TTY"	# les réponses de x13alx (« oui »)

arret() { dit "ARRET : $*"; ARRETE=1; exit 1; }

# --- relevés ---
zacpm() { sudo -n "$ZACPM" "$@"; }
# temps_zones : « LITTLE 452 MID 441 … » en dixièmes de °C (ztemp, ligne 1)
temps_zones() {
	sudo -n ztemp 2>/dev/null | head -n 1 | awk '{
		for (i = 1; i < NF; i++) if ($i ~ /^(LITTLE|MID|BIG|G3D|ISP)$/) {
			v = $(i + 1); sub(/\./, "", v); printf "%s %d ", $i, v + 0 }
	}'
}
# trop_chaud ZONES : le motif d'arrêt, vide si rien
trop_chaud() {
	echo "$1" | awk '{
		for (i = 1; i < NF; i += 2) {
			lim = ($i == "G3D") ? 800 : 850
			if ($(i + 1) >= lim) printf "%s %d,%d C >= %d C ; ", $i, $(i + 1) / 10, $(i + 1) % 10, lim / 10
		}
	}'
}
cpu_jiffies() { awk '$1 == "cpu" { print $2 + $3 + $4 + $5 + $6 + $7 + $8 + $9, $5 + $6; exit }' "$STAT"; }
# gov_vivant : le sudo du gouverneur tourne (par /proc : il appartient à root,
# kill -0 ne dirait rien ; un zombie n'est plus vivant)
gov_vivant() { [ -n "$GOVPID" ] && [ -r "/proc/$GOVPID/status" ] && ! grep -q '^State:[[:space:]]*Z' "/proc/$GOVPID/status"; }

# wdt_vivant : « oui » si la dernière ligne « zboot| wdt: alive, N reloads » du
# noyau a moins de 2 min. La boucle est un sous-shell de zboot-guards, qui SOURCE
# wdt-pet.sh : aucun processus ne porte ce nom (constat du 2026-12-07). Heures
# monotones : un réglage de l'horloge ne trompe pas. Une ligne d'arrêt
# (« reloads stop », « leaving it alone ») après elle : non.
wdt_vivant() {
	sudo -n journalctl -k -b -o short-monotonic --no-pager 2>/dev/null |
		awk -v up="$(cut -d. -f1 "$UPTIME")" '
			/ zboot\| wdt: alive, [0-9]+ reloads$/ { l = $0; sub(/^\[ */, "", l); t = l + 0; vu = 1 }
			/ zboot\| wdt: .*(reloads stop|leaving it alone)/ { vu = 0 }
			END { a = up - t; print (vu && a < 120 && a > -10) ? "oui" : "non" }'
}

# mesure ÉTIQUETTE MINUTES : relevés toutes les PAS s ; résumé dans
# RES_<étiquette> ; arrêt sur un critère
mesure() {
	m=$1 fin_s=$(($2 * MIN)) t=0 n=0 somme=0 imin= imax= tmax= branche=
	set -- $(cpu_jiffies); j0=$1 i0=$2
	w "== mesure $m : $(( fin_s / MIN )) min ($(date +%T))"
	while :; do
		c=$(cat "$BAT/current_now" 2>/dev/null); st=$(cat "$BAT/status" 2>/dev/null)
		z=$(temps_zones)
		w "$m $(date +%T) : courant ${c:-?} uA, $st, niveau $(cat "$BAT/capacity" 2>/dev/null) % ; $z$( [ -f "$RUN/zgov-b1lte" ] && gov_vivant && tr '\n' ' ' < "$RUN/zgov-b1lte")"
		case "$c" in ''|*[!0-9-]*) ;; *)
			n=$((n + 1)) somme=$((somme + c))
			{ [ -z "$imin" ] || [ "$c" -lt "$imin" ]; } && imin=$c
			{ [ -z "$imax" ] || [ "$c" -gt "$imax" ]; } && imax=$c ;;
		esac
		if [ "$st" != Discharging ] && [ -z "$branche" ]; then branche=1; ko "$m : batterie « $st » (cable branche ?) : courant fausse"; fi
		chaud=$(trop_chaud "$z")
		[ -e "$RUN/zthermal.hot" ] && chaud="$chaud$RUN/zthermal.hot present ; "
		if [ -n "$chaud" ]; then BLOQUE=1; ko "chaleur : $chaud"; sudo -n ztemp -a >> "$OUT" 2>&1; arret "chaleur pendant $m ($chaud)"; fi
		if [ -n "$GOVPID" ]; then
			[ ! -e "$RUN/zgov-b1lte.arret" ] || { BLOQUE=1; ko "zgov-b1lte : $(cat "$RUN/zgov-b1lte.arret")"; arret "le gouverneur s'est arrete seul"; }
			gov_vivant || { BLOQUE=1; ko "zgov-b1lte ne tourne plus"; arret "le gouverneur s'est arrete seul"; }
		fi
		zmax=$(echo "$z" | awk '{ for (i = 1; i < NF; i += 2) if ($(i + 1) > m) m = $(i + 1); print m + 0 }')
		{ [ -z "$tmax" ] || [ "$zmax" -gt "$tmax" ]; } && tmax=$zmax
		[ "$t" -ge "$fin_s" ] && break
		sleep "$PAS"; t=$((t + PAS))
	done
	set -- $(cpu_jiffies)
	dj=$(($1 - j0)) di=$(($2 - i0)) cpu=?
	[ "$dj" -gt 0 ] && cpu=$(((dj - di) * 1000 / dj))
	[ "$cpu" = ? ] || cpu="$((cpu / 10)),$((cpu % 10))"
	moy=?; [ "$n" -gt 0 ] && moy=$((somme / n / 1000))
	r="courant moyen $moy mA (min $(( ${imin:-0} / 1000 )), max $(( ${imax:-0} / 1000 )), $n releves) ; temperature max $(( ${tmax:-0} / 10 )),$(( ${tmax:-0} % 10 )) C ; processeur $cpu %"
	w "$m : $r"; w "ztemp -a fin de $m :"; sudo -n ztemp -a >> "$OUT" 2>&1
	eval "RES_$m=\$r"
}

# etat : FREQ des quatre domaines (PLL), dans le fichier ; ETAT_<grappe>
etat() {
	e=$(zacpm dvfs etat 2>&1); r=$?
	echo "$e" >> "$OUT"
	[ $r = 0 ] || { ko "dvfs etat : code $r"; return 1; }
	for g in little mid big g3d; do
		eval "ETAT_$g=\$(echo \"\$e\" | awk -v g=$g '\$1 == \"FREQ\" && \$2 == g { print \$3 }')"
	done
	w "frequences ($1) : little ${ETAT_little:-?}, mid ${ETAT_mid:-?}, big ${ETAT_big:-?}, g3d ${ETAT_g3d:-?} MHz"
}

# demande GRAPPE MHZ : une requête ; 0 faite, 2 refusée, 1 en échec (APM
# muette, verrou, PLL non conforme : BLOQUE, plus aucune requête)
demande() {
	[ -z "$BLOQUE" ] || return 1
	ECRIT=1
	o=$(zacpm dvfs set "$1" "$2" 2>&1); r=$?
	echo "$o" | sed 's/^/  /' >> "$OUT"
	case $r in
	0) ok "set $1 $2 : $(echo "$o" | grep -o 'PLL relu [0-9]* MHz' | tail -n 1)"; return 0 ;;
	2) ko "set $1 $2 : REFUSE par zacpm-b1lte (code 2)"; return 2 ;;
	*) BLOQUE=1; ko "set $1 $2 : code $r (1 : APM muette ou verrou ; 3 : PLL non conforme)"; return 1 ;;
	esac
}

# retour RAISON : les trois grappes au niveau de S-Boot, puis relecture
retour() {
	RETOUR_FAIT=1
	w "== retour aux niveaux de S-Boot ($1)"
	for g in little mid big; do
		eval "f=\$SB_$(echo $g | tr a-z A-Z)"
		demande "$g" "$f" || { BLOQUE=1; return 1; }
	done
	etat "apres retour" || return 1
	proche "retour : little" "${ETAT_little:-}" $SB_LITTLE
	proche "retour : mid" "${ETAT_mid:-}" $SB_MID
	proche "retour : big" "${ETAT_big:-}" $SB_BIG
}

gov_stop() {
	[ -n "$GOVPID" ] || return 0
	sudo -n touch "$GOVCONF/gov.off" 2>/dev/null
	n=0; while gov_vivant && [ $n -lt 10 ]; do sleep 1; n=$((n + 1)); done
	if gov_vivant; then sudo -n pkill -f "$A/zgov-b1lte run"; w "zgov-b1lte tue apres 10 s"; fi
	wait "$GOVPID" 2>/dev/null
	w "zgov-b1lte arrete ($(date +%T)) ; son journal :"
	sed 's/^/  /' "$A/zgov.log" >> "$OUT" 2>/dev/null
	GOVPID=
}

# temps_par_frequence : $RUN/zgov-b1lte.temps en pour cent, par grappe
temps_par_frequence() {
	[ -s "$RUN/zgov-b1lte.temps" ] || { w "temps par frequence : pas de $RUN/zgov-b1lte.temps"; return; }
	w "temps par frequence (zgov-b1lte, MHz : s, %) :"
	awk '{ t[$1] += $3; l[NR] = $0 } END {
		for (i = 1; i <= NR; i++) { split(l[i], a, " ")
			printf "  %-6s %5d MHz : %7.1f s, %5.1f %%\n", a[1], a[2], a[3] / 1000, t[a[1]] ? 100 * a[3] / t[a[1]] : 0 }
	}' "$RUN/zgov-b1lte.temps" >> "$OUT"
}

# ======================================================================
w "dvfs.sh $(date '+%F %T')"
sudo -v || arret "sudo refuse"
( while :; do sleep 60; sudo -n -v 2>/dev/null; done ) &
VEILLEUR=$!

w "== avant (lecture seule)"
chk "noyau" "$(uname -r)" "$NOYAU"
w "noyau : $(uname -v)"
chk "ni zboot.dvfs ni zboot.gov" "$(grep -oE 'zboot\.(dvfs|gov)=[a-z]*' "$CMDLINE" | tr '\n' ' ')" ''
# un reste d'une séance coupée par un redémarrage (0.5.1) : remis d'abord
if [ -d "$COTE" ]; then
	DE_COTE=1; remettre
	arret "gov.on et dvfs.on de l'image etaient restes de cote (seance coupee) : relance la seance apres un redemarrage"
fi
# 0.5.1 : gov.on ET dvfs.on, vides, viennent de l'image ; un seul des deux, ou
# un fichier non vide : écart, comme avant
if [ -f "$CONF/gov.on" ] && [ -f "$CONF/dvfs.on" ] && [ ! -s "$CONF/gov.on" ] && [ ! -s "$CONF/dvfs.on" ]; then
	IMAGE051=1
	ok "image 0.5.1 : gov.on et dvfs.on poses d'office"
	for f in gov.off dvfs.off dvfs.read dvfs.plafonds; do chk "$CONF/$f" "$(existe "$CONF/$f")" absent; done
	chk "zgov-b1lte.service (0.5.1)" "$(systemctl is-active zgov-b1lte.service 2>/dev/null)" '*active'
else
	for f in gov.on gov.off dvfs.on dvfs.off dvfs.read dvfs.plafonds; do chk "$CONF/$f" "$(existe "$CONF/$f")" absent; done
	chk "zgov-b1lte.service" "$(systemctl is-active zgov-b1lte.service 2>/dev/null)" inactive
fi
chk "zboot-guards" "$(systemctl is-active zboot-guards.service 2>/dev/null)" active
chk "zthermal en marche" "$(pgrep -f zthermal >/dev/null && echo oui || echo non)" oui
# démarrage récent : la première ligne vient au bout d'une minute
n=0; while [ "$(wdt_vivant)" != oui ] && [ $n -lt 15 ]; do sleep $((MIN / 12)); n=$((n + 1)); done
chk "chien de garde relance (wdt: alive depuis moins de 2 min)" "$(wdt_vivant)" oui
chk "/run/zboot.nopet" "$(existe "$RUN/zboot.nopet")" absent
chk "zthermal.hot" "$(existe "$RUN/zthermal.hot")" absent
chk "zacpm-b1lte identique au depot" "$(s "$ZACPM")" "$(attendu zacpm-b1lte)"
chk "zgov-b1lte de la seance" "$(s "$A/zgov-b1lte")" "$(attendu zgov-b1lte)"
[ -n "$IMAGE051" ] || chk "pas d'autre zgov-b1lte en marche" "$(pgrep -f 'zgov-b1lte run' >/dev/null && echo oui || echo non)" non
ST=$(cat "$BAT/status" 2>/dev/null); CAP=$(cat "$BAT/capacity" 2>/dev/null)
chk "batterie en decharge (cable debranche)" "$ST" Discharging
if [ "${CAP:-0}" -ge 30 ] 2>/dev/null; then ok "batterie : $CAP %"; else ko "batterie : « $CAP » % (30 ou plus)"; fi
w "mode d'energie : $(grep '^mode=' "$RUN/zenergie-b1lte" 2>/dev/null || echo 'non publie')"
if [ -d /sys/devices/system/cpu/cpu0/cpuidle ]; then
	w "NOTE etats de repos presents ($(ls /sys/devices/system/cpu/cpu0/cpuidle | tr '\n' ' ')) : la comparaison melange C2 et DVFS"
else w "etats de repos : aucun (ni C2 ni cpuidle, comme la seance energie)"; fi
w "luminosite : $(cat /sys/class/backlight/*/brightness 2>/dev/null | tr '\n' ' ')"
[ "$ECARTS" = 0 ] || arret "$ECARTS ecart(s) avant toute lecture de la DVFS : rien n'a ete ecrit"

# 0.5.1 : le gouverneur de l'image arrêté et ses deux fichiers mis de côté
if [ -n "$IMAGE051" ]; then
	oui "ztOS 0.5.1 : arreter zgov-b1lte.service et mettre de cote gov.on et dvfs.on ($COTE) le temps de la seance ? Ils sont remis a la fin ; le gouverneur repart au redemarrage." ||
		arret "pas de « oui » : rien n'a ete ecrit"
	sudo -n systemctl stop zgov-b1lte.service || arret "arret de zgov-b1lte.service refuse : rien n'a ete ecrit"
	n=0; while pgrep -f 'zgov-b1lte run' >/dev/null && [ $n -lt 30 ]; do sleep 1; n=$((n + 1)); done
	if pgrep -f 'zgov-b1lte run' >/dev/null; then arret "zgov-b1lte tourne encore apres 30 s : rien n'a ete mis de cote"; fi
	sudo -n mkdir "$COTE" && DE_COTE=1 && sudo -n mv "$CONF/gov.on" "$CONF/dvfs.on" "$COTE/" ||
		arret "mise de cote de gov.on et dvfs.on impossible"
	chk "mode DVFS (fichiers de l'image de cote)" "$(zacpm dvfs mode 2>&1)" dry
	chk "pas d'autre zgov-b1lte en marche" "$(pgrep -f 'zgov-b1lte run' >/dev/null && echo oui || echo non)" non
	w "NOTE 0.5.1 : le gouverneur de l'image vient d'etre arrete ; les frequences de depart sont celles qu'il a laissees (lues plus bas), pas forcement celles de S-Boot"
	[ "$ECARTS" = 0 ] || arret "$ECARTS ecart(s) apres la mise de cote"
fi

POSE_READ=1
sudo -n touch "$CONF/dvfs.read" || arret "$CONF/dvfs.read impossible"
chk "mode DVFS" "$(zacpm dvfs mode 2>&1)" read
T=$(zacpm dvfs table 2>&1); r=$?
w "dvfs table (code $r) :"; echo "$T" >> "$OUT"
[ $r = 0 ] || ko "dvfs table : code $r"
echo "$T" | grep -q 'ATTENTION\|illisible\|incoherent' && ko "dvfs table : ATTENTION, illisible ou incoherent"
for v in "little $SB_LITTLE" "mid $SB_MID" "big $SB_BIG" "g3d 156"; do
	set -- $v
	chk "INIT $1" "$(echo "$T" | awk -v g="$1" '$1 == "INIT" && $2 == g { print $3 }')" "$2"
done
permis() { echo "$T" | awk -v g="$1" '$1 == "PERMIS" && $2 == g { for (i = 3; i <= NF; i++) printf "%s%s", $i, (i < NF ? " " : ""); print "" }'; }
P_little=$(permis little) P_mid=$(permis mid) P_big=$(permis big)
PL_little=$(echo $P_little | cut -d' ' -f1) PL_mid=$(echo $P_mid | cut -d' ' -f1) PL_big=$(echo $P_big | cut -d' ' -f1)
SOUS=$(echo $P_little | tr ' ' '\n' | awk -v s=$SB_LITTLE '$1 < s { r = $1 } END { print r }')
w "permis : little $P_little ; mid $P_mid ; big $P_big"
w "planchers : little ${PL_little:-?}, mid ${PL_mid:-?}, big ${PL_big:-?} ; little sous $SB_LITTLE : ${SOUS:-?} MHz"
chk "plafond little = S-Boot" "$(echo $P_little | awk '{ print $NF }')" $SB_LITTLE
chk "plafond mid = S-Boot" "$(echo $P_mid | awk '{ print $NF }')" $SB_MID
chk "plafond big = S-Boot" "$(echo $P_big | awk '{ print $NF }')" $SB_BIG
case "${PL_little:-x}${PL_mid:-x}${PL_big:-x}${SOUS:-x}" in *x*) ko "planchers ou niveau sous S-Boot illisibles" ;; esac
etat "avant" || arret "dvfs etat en echec"
proche "PLL little" "${ETAT_little:-}" $SB_LITTLE
proche "PLL mid" "${ETAT_mid:-}" $SB_MID
proche "PLL big" "${ETAT_big:-}" $SB_BIG
proche "PLL g3d" "${ETAT_g3d:-}" 156
[ "$ECARTS" = 0 ] || arret "$ECARTS ecart(s) : rien n'a ete ecrit"
mesure avant 5
w "temps par frequence avant : 100 % aux niveaux de S-Boot ($SB_LITTLE / $SB_MID / $SB_BIG MHz ; aucune requete, ni cpufreq)"
etat "fin de l'avant" || arret "dvfs etat en echec"

tee -a "$OUT" <<EOF
== Ce qui sera ECRIT apres « oui » (D3, essai B) :
  1. $CONF/dvfs.on (fichier) : zacpm-b1lte en mode DVFS « on ».
  2. Requetes FREQ_REQ {domaine, kHz, 0, 0} sur le canal 0 de l'APM, par
     zacpm-b1lte dvfs set (liste blanche, PLL relu apres chacune), une a la
     fois, 30 s entre deux (temperatures relevees) :
       little $SB_LITTLE -> $SOUS -> $SB_LITTLE ;
       little -> $PL_little ; mid -> $PL_mid ; big -> $PL_big (planchers).
  3. Essai B : 10 min aux planchers, rien d'autre.
  4. Retour : little $SB_LITTLE, mid $SB_MID, big $SB_BIG (niveaux de S-Boot).
  Aucune requete pour le G3D. Aucune tension envoyee (l'APM la choisit).
Rien d'autre. Ensuite, un 2e « oui » pour le gouverneur (D4).
EOF
oui "D3 : envoyer ces requetes a l'APM ?" || arret "pas de « oui » : rien n'a ete ecrit"

echo "dvfs-essai: debut D3 $(date +%T)" | sudo -n tee /dev/kmsg >/dev/null
POSE_ON=1
sudo -n touch "$CONF/dvfs.on" || arret "$CONF/dvfs.on impossible"
chk "mode DVFS" "$(zacpm dvfs mode 2>&1)" on
[ "$ECARTS" = 0 ] || arret "mode DVFS pas « on » : rien n'a ete envoye"
dit "== D3 ($(date +%T)) : ne touche pas au telephone (environ 13 min)."
pause30() {
	sleep $((MIN / 2)); ch=$(trop_chaud "$(temps_zones)")
	[ -z "$ch" ] || { BLOQUE=1; ko "chaleur : $ch"; arret "chaleur pendant D3"; }
}
D3=ok
for v in "little $SOUS" "little $SB_LITTLE" "little $PL_little" "mid $PL_mid" "big $PL_big"; do
	set -- $v
	demande "$1" "$2"; r=$?
	[ $r = 1 ] && arret "requete $1 $2 MHz en echec"
	[ $r = 2 ] && { D3=refus; break; }
	etat "apres set $1 $2" || { BLOQUE=1; arret "dvfs etat en echec"; }
	eval "vu=\${ETAT_$1:-}"
	proche "PLL $1 apres set $2" "$vu" "$2"
	pause30
done
if [ "$D3" = ok ]; then mesure essaiB 10; else w "essai B saute (requete refusee)"; fi
retour "fin de D3" || arret "retour aux niveaux de S-Boot en echec"
[ "$D3" = ok ] || arret "D3 interrompue par un refus : niveaux de S-Boot remis"

tee -a "$OUT" <<EOF
== Ce qui sera ECRIT apres « oui » (D4, gouverneur) :
  1. $GOVCONF/gov.on (en memoire, efface au redemarrage ; jamais $CONF/gov.on).
  2. zgov-b1lte de la seance ($A/zgov-b1lte) en marche 10 min, une passe par
     seconde : requetes par zacpm-b1lte dvfs set, little/mid/big entre le
     plancher et le niveau de S-Boot ($SB_LITTLE / $SB_MID / $SB_BIG, aucun
     dvfs.plafonds) ; ZV_G3D=0 : aucune requete pour le G3D.
  3. Arret par $GOVCONF/gov.off, puis retour : little $SB_LITTLE, mid $SB_MID,
     big $SB_BIG.
Rien d'autre.
EOF
if oui "D4 : lancer le gouverneur 10 min ?"; then
	echo "dvfs-essai: debut D4 $(date +%T)" | sudo -n tee /dev/kmsg >/dev/null
	sudo -n mkdir -p "$GOVCONF" && sudo -n touch "$GOVCONF/gov.on" || arret "$GOVCONF/gov.on impossible"
	: > "$A/zgov.log"
	sudo -n env ZV_CONF="$GOVCONF" ZV_RUN="$RUN" ZV_ZACPM="$ZACPM" ZV_G3D=0 bash "$A/zgov-b1lte" run < /dev/null >> "$A/zgov.log" 2>&1 &
	GOVPID=$! RETOUR_FAIT=
	sleep 5
	if ! gov_vivant; then
		BLOQUE=1
		if [ -e "$RUN/zgov-b1lte.arret" ]; then ko "zgov-b1lte : $(cat "$RUN/zgov-b1lte.arret")"; arret "le gouverneur s'est arrete seul"; fi
		ko "zgov-b1lte ne demarre pas"; arret "gouverneur"
	fi
	grep -q 'zgov-b1lte\[on\]' "$A/zgov.log" && ok "zgov-b1lte en mode on" || ko "zgov-b1lte pas en mode on : $(head -n 3 "$A/zgov.log" | tr '\n' ' ')"
	dit "== D4 ($(date +%T)) : ne touche pas au telephone (10 min)."
	mesure gouverneur 10
	gov_stop
	temps_par_frequence
	retour "fin de D4" || arret "retour aux niveaux de S-Boot en echec"
else
	w "D4 non lancee (pas de « oui ») : grappes deja aux niveaux de S-Boot"
fi

w "== apres"
sudo -n rm -f "$CONF/dvfs.on"
chk "mode DVFS (dvfs.on retire)" "$(zacpm dvfs mode 2>&1)" read
etat "apres" || ko "dvfs etat apres"
w "ztemp -a apres :"; sudo -n ztemp -a >> "$OUT" 2>&1
w "== recapitulatif"
w "  avant (niveaux de S-Boot)   : ${RES_avant:-?}"
w "  essai B (trois planchers)    : ${RES_essaiB:-?}"
w "  gouverneur (zgov-b1lte, D4)  : ${RES_gouverneur:-non lance}"
for f in /usr/share/sounds/*/stereo/*.oga /usr/share/sounds/*/*.oga; do
	[ -f "$f" ] || continue
	timeout 10 pw-play "$f" 2>/dev/null; break
done
dit "Fin : niveaux de S-Boot remis, dvfs.on retire. Le releve est dans $OUT."
FINI=1

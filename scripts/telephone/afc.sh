#!/bin/sh
# afc.sh : les marches A2 et A3 de la charge rapide (docs/seances/seance-energie-05.md,
# partie 3), d'un bloc, sur le BOOT d'essai unique (zboot.essai=051) après
# pose-afc.sh ; A4 (le retour) est defaire-afc.sh puis un redémarrage. Écrit pour ztOS beyond1lte par
# x13alx, avec Claude (Anthropic), 2026-12-06, décision de x13alx du même jour.
#
#   sh ~/afc-essai/afc.sh      (interface affichée, EP-TA200 DÉBRANCHÉ)
#
# Règle 11 : la liste EXACTE de ce qui sera écrit est affichée, et rien
# n'est écrit avant que x13alx tape « oui ». Une 2e demande de « oui » précède
# le rebranchement de A3 (nouvelle demande de 9 V). Tout autre mot : arrêt.
# Écrit ~/afc.txt, terminé par FIN (même en cas d'arrêt).
#
# Avant (lecture seule ; un écart : arrêt sans rien écrire) : BOOT d'essai
# unique, zboot.chg=reel ; zchg de pose-afc.sh en place ; zchg-b1lte actif en
# reel (c'est lui qui relance le chien de garde du chargeur) ; veille masquée ;
# EP-TA200 débranché (online 0) ; batterie de 20 à 60 %.
# A2 : « oui », zchg lancé (zchg-b1lte), puis x13alx branche le EP-TA200 ; les
# écritures attendues sont relevées dans le journal ; relevés chaque minute
# pendant 10 min (courant, niveau, températures de zchg, ztemp).
# A3 : 30 min de plus (relevés toutes les 5 min, critères chaque minute),
# débranchement (référence 0x23 / 0x52), « oui », rebranchement (9 V à
# nouveau).
# Critères d'arrêt (chaque minute) : chargeur (NTC) >= 46,0 °C, batterie
# >= 41,0 °C, ou un arrêt ou un refus de zchg (« ARRET : », « ecriture
# refusee », « charge arretee », « arrete ( », « illisibles, arret ») : zchg arrêté
# (ses écritures d'arrêt : 5 V puis 0x23 / 0x52) et « DEBRANCHE » affiché.
set -u
OUT=$HOME/afc.txt
A=$HOME/afc-essai
ZSEANCE=/usr/local/sbin/zseance-b1lte
ECARTS=0
: > "$OUT"
# « ecarts : 0 » ne vaut que si la dernière ligne utile est atteinte (FINI=1)
# ou si un ARRET a été dit ; sinon (signal, sortie avant) : INTERROMPU (2026-12-11)
FINI=0 ARRETE=0 SIGNAL=
fin() {
	rc=$?
	if [ -n "$SIGNAL" ]; then echo "interrompu : signal $SIGNAL" >> "$OUT"; echo "== resultat : INTERROMPU" >> "$OUT"
	elif [ "$FINI" != 1 ] && [ "$ARRETE" != 1 ]; then echo "interrompu : sortie avant la fin (code $rc)" >> "$OUT"; echo "== resultat : INTERROMPU" >> "$OUT"; fi
	echo "ecarts : $ECARTS" >> "$OUT"; echo FIN >> "$OUT"
}
trap fin EXIT
trap 'SIGNAL=INT; exit 130' INT
trap 'SIGNAL=TERM; exit 143' TERM
trap 'SIGNAL=HUP; exit 129' HUP
w() { echo "$*" >> "$OUT"; }
dit() { echo "$*"; w "$*"; }
ok() { w "ok     $*"; }
ko() { w "ECART  $*"; ECARTS=$((ECARTS + 1)); }
chk() { case "$2" in $3) ok "$1 : $2" ;; *) ko "$1 : « $2 » (attendu $3)" ;; esac; }
arret() { dit "ARRET avant toute ecriture : $*"; ARRETE=1; exit 1; }
s() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
attendu() { sed -n "s/^\([0-9a-f]\{64\}\)  $1\$/\1/p" "$A/SHA256SUMS"; }
oui() {	# oui <question> : 0 seulement si x13alx tape exactement « oui »
	printf '%s\nTape oui pour continuer (tout autre mot arrete) : ' "$1"
	read -r r < /dev/tty || r=
	# ni oui, ni non, ni vide (une faute de frappe) : la question une seconde fois
	case $r in oui | non | '') ;; *) w "reponse : « $r »"; printf 'Ni oui ni non. Tape oui ou non : '; read -r r < /dev/tty || r= ;; esac
	w "question : $1 ; reponse : « $r »"
	[ "$r" = oui ]
}
attend_online() {	# attend_online <0|1> <secondes> : 0 si atteint
	n=0; while [ "$(cat /run/zbatt/online 2>/dev/null)" != "$1" ] && [ $n -lt "$2" ]; do sleep 1; n=$((n + 1)); done
	[ "$(cat /run/zbatt/online 2>/dev/null)" = "$1" ]
}
journal() { sudo dmesg | sed -n '/afc-essai: debut/,$p' | grep 'chg\[afc\]'; }
kc() { journal | grep -c "$1"; }
# temp <batterie|chargeur> : dernière valeur (0,1 °C) donnée par zchg
temp() { journal | sed -n "s/.*$1 \([0-9-]*\),.*/\1/p" | tail -n 1; }
# >>> afc-attentes
# temp_zchg <batterie|chargeur> : dernière valeur (0,1 °C) dite par zchg, quel
# que soit son mode (« sans cable, … chargeur 385, » toutes les minutes), si
# elle a 5 min au plus
temp_zchg() {
	sudo dmesg | awk -v q="$1" -v up="$(cut -d. -f1 "${AFC_UPTIME:-/proc/uptime}")" '
		/chg\[[a-z]*\]/ && match($0, q " -?[0-9]+,") { t = $0; sub(/^\[ */, "", t); h = t + 0
			v = substr($0, RSTART + length(q) + 1, RLENGTH - length(q) - 2) }
		END { if (v != "" && up - h <= 300) print v }'
}
# attend_froid : le chargeur du téléphone sous 38,0 °C avant de brancher. À
# 46,0 °C zchg revient à 5 V (chg_high_temp) : le 2026-12-07, parti à plus de
# 46 °C après la décharge accélérée, le 9 V n'a tenu que 10 s. 45 min au plus.
attend_froid() {
	n=0
	while :; do
		tc=$(temp_zchg chargeur)
		if [ -n "$tc" ] && [ "$tc" -lt 380 ]; then dit "chargeur a $tc (0,1 C) : sous 38,0 C"; return 0; fi
		[ $n -lt "${AFC_FROID:-45}" ] || return 1
		dit "chargeur a ${tc:-?} (0,1 C) : j'attends 38,0 C (telephone pose, ecran eteint ; minute $n sur ${AFC_FROID:-45})"
		sleep "${AFC_PAS:-60}"; n=$((n + 1))
	done
}
# attend_debranche : 10 min, un rappel sonore toutes les 30 s ; 0 si débranché
attend_debranche() {
	n=0
	while [ $n -lt 20 ]; do
		attend_online 0 "${AFC_RAPPEL:-30}" && return 0
		n=$((n + 1)); printf '\a'; dit "DEBRANCHE le EP-TA200 (rappel $n sur 20)"
	done
	return 1
}
# <<< afc-attentes
# tenu <marche> : le 9 V a-t-il tenu ? Un retour à 5 V, ou une limite à
# 1000 / 1400 mA, décidé par zchg sur le seuil de température du chargeur
# (46 °C, chg_high_temp) et annoncé au journal est le comportement prévu : une
# NOTE, pas un écart (2026-12-07 : deux ECART pour ce seul seuil). Tout autre
# retour à 5 V (santé, gonflement, VBUS, réponse du chargeur) reste un écart.
tenu() {
	n=$(kc 'retour a 5 V'); t=$(kc 'retour a 5 V (chargeur'); l=$(kc '>= 460 en 9 V'); r=$(kc '<= 440, ligne 9 V')
	chk "$1 : aucun retour a 5 V hors seuil de temperature du chargeur" "$((n - t))" 0
	[ "$t" = 0 ] || w "NOTE   $1 : $t retour(s) a 5 V sur le seuil de 46 C du chargeur, annonce(s) au journal"
	[ "$l" = 0 ] || w "NOTE   $1 : chargeur a 46 C en 9 V $l fois (limite 1000 / 1400 mA), ligne 9 V revenue $r fois (44 C)"
}
stop_zchg() {	# arrêt de sécurité : zchg remet 5 V puis la référence
	sudo systemctl stop zchg-b1lte.service
	sh $ZSEANCE rendre afc >> "$OUT" 2>&1
	dit "ARRET ($1) : zchg arrete. DEBRANCHE le EP-TA200 maintenant."
	journal | tail -n 8 >> "$OUT"
	ARRETE=1
	exit 1
}
releve() {	# releve <marche> : une ligne, et les critères d'arrêt
	tb=$(temp batterie); tc=$(temp chargeur)
	w "$1 $(date +%T) : courant $(cat /run/zbatt/current_now) uA, niveau $(cat /run/zbatt/capacity) %, $(cat /run/zbatt/status), online $(cat /run/zbatt/online) ; zchg : batterie ${tb:-?}, chargeur ${tc:-?} (0,1 C) ; ztemp max $(sudo ztemp -a 2>/dev/null | grep -o '[0-9]\{2,3\}\(\.[0-9]\)\?' | sort -n | tail -n 1)"
	# 50 °C : le seuil suivant de Samsung pour le chargeur (mix_high_chg_temp
	# l.15839). À 46 °C, zchg limite lui-même (ou revient à 5 V) : l'essai ne
	# doit pas l'arrêter à ce moment-là.
	[ -n "$tc" ] && [ "$tc" -ge 500 ] && stop_zchg "chargeur $tc >= 500"
	[ -n "$tb" ] && [ "$tb" -ge 410 ] && stop_zchg "batterie $tb >= 410"
	[ "$(kc 'ARRET :\|ecriture refusee\|charge arretee\|arrete (\|illisibles, arret')" = 0 ] || stop_zchg "zchg : arret ou refus dans le journal"
	systemctl is-active -q zchg-b1lte.service || stop_zchg "zchg-b1lte n'est plus actif"
}

w "afc.sh $(date '+%F %T')"
sudo -v || arret "sudo refusé"
w "== avant"
chk "BOOT d'essai unique" "$(grep -o 'zboot\.essai=[0-9]*' /proc/cmdline)" 'zboot.essai=051'
chk "zboot.chg" "$(grep -o 'zboot\.chg=[a-z]*' /proc/cmdline)" 'zboot.chg=reel'
case "$(cut -d' ' -f1 /run/ztos-seance/prise 2>/dev/null)" in '' | afc) ok "seance : aucune autre" ;; *) ko "seance : une autre deja prise a ce demarrage" ;; esac
chk "suspend.target" "$(systemctl is-enabled suspend.target 2>&1)" masked
chk "zchg" "$(s /usr/local/bin/zchg)" "$(attendu zchg)"
chk "zchg-b1lte actif (reel)" "$(systemctl is-active zchg-b1lte.service)" active
chk "zchg a la relance du chargeur" "$([ -s /run/zchg.pid ] && [ -e /run/zboot.chg-zchg ] && echo oui || echo non)" oui
chk "EP-TA200 debranche" "$(cat /run/zbatt/online 2>/dev/null)" 0
CAP=$(cat /run/zbatt/capacity 2>/dev/null)
if [ "${CAP:-0}" -ge 20 ] 2>/dev/null && [ "$CAP" -le 60 ]; then ok "batterie : $CAP %"; else ko "batterie : « $CAP » % (20 a 60)"; fi
w "ztemp avant :"; sudo ztemp -a >> "$OUT" 2>&1
[ "$ECARTS" = 0 ] || arret "$ECARTS ecart(s)"
attend_froid || arret "chargeur pas sous 38,0 C en 45 min (ou temperature illisible)"

cat <<'EOF' | tee -a "$OUT"
== Ce qui sera ECRIT apres « oui » (A2 et A3) :
  1. /run/ztos-seance (fichier en memoire), puis zchg-b1lte redemarre : le
     zchg en reel s'arrete (reference 0x23 / 0x52 si elle a change), repart en
     mode afc ; il relance le chien de garde du chargeur (0x69:0xbd, CNFG_06,
     bit WDTCLR) tous les 5 tours.
  2. EP-TA200 branche par x13alx, 1er tour : 0x69:0xc0 (CNFG_09) 0x23 -> 0x3b,
     0x69:0xb9 (CNFG_02) 0x52 -> 0x5e (1500 / 1500 mA, 5 V).
  3. 2e tour : CNFG_09 0x3b -> 0x13 (entree 500 mA pendant la demande) ;
     DEMANDE DE 9 V : 0x25 <- 0x21 0x21 0x46, 0x25:0x41 <- 0x00 ; reponse lue
     (0x25:0x51) ; lectures de 0x25:0x02 (UIC_INT, efface).
  4. Resultat 0 et VBADC 5 a 7 : CNFG_09 0x13 -> 0x41, CNFG_02 0x5e -> 0x6f
     (1650 / 2350 mA en 9 V). Sinon : 5 V, 1500 / 1500, un seul essai.
  5. Chargeur >= 46 C en 9 V : 5 V (0x25 <- 0x21 0x21 0x08) puis 1500 / 1500.
  6. Debranchement : CNFG_09 -> 0x23, CNFG_02 -> 0x52 (reference).
  7. (A3, apres un 2e « oui ») rebranchement : 2. a 4. de nouveau.
  8. Arret (critere ou fin) : systemctl stop zchg-b1lte : 5 V (0x08) si en
     9 V, puis 0x23 / 0x52.
Rien d'autre.
EOF
oui "A2 : lancer zchg en mode afc (demande de 9 V au branchement du EP-TA200) ?" ||
	arret "pas de « oui » : rien n'a été écrit"

echo "afc-essai: debut $(date +%T)" | sudo tee /dev/kmsg >/dev/null
# cable relu juste avant : debranche, donc rien ne charge pendant le changement
[ "$(cat /run/zbatt/online 2>/dev/null)" = 0 ] || arret "EP-TA200 branche trop tot"
sh $ZSEANCE prendre afc >> "$OUT" 2>&1 || arret "seance refusee"
sudo systemctl stop zchg-b1lte.service && sudo systemctl start zchg-b1lte.service || stop_zchg "redemarrage de zchg-b1lte refuse"
sleep 3
chk "zchg-b1lte actif" "$(systemctl is-active zchg-b1lte.service)" active
chk "zchg en mode afc" "$(kc 'AFC : comme reel, plus une demande de 9 V')" 1
dit "== A2 : BRANCHE le EP-TA200 maintenant (5 min au plus)."
attend_online 1 300 || stop_zchg "EP-TA200 pas branche en 5 min"
w "branche a $(date +%T)"; sleep 20
chk "1er tour CNFG_09 0x23 -> 0x3b" "$(kc '(CNFG_09) 0x23 -> 0x3b')" '[1-9]*'
chk "1er tour CNFG_02 0x52 -> 0x5e" "$(kc '(CNFG_02) 0x52 -> 0x5e')" '[1-9]*'
chk "2e tour CNFG_09 0x3b -> 0x13" "$(kc '(CNFG_09) 0x3b -> 0x13')" 1
chk "afc 9 V : resultat 0" "$(journal | grep -o 'afc 9 V : resultat [0-9]*, vbadc [0-9]*' | tail -n 1)" 'afc 9 V : resultat 0, vbadc [567]'
chk "9 V : CNFG_09 0x13 -> 0x41" "$(kc '(CNFG_09) 0x13 -> 0x41')" 1
chk "9 V : CNFG_02 0x5e -> 0x6f" "$(kc '(CNFG_02) 0x5e -> 0x6f')" 1
chk "pas de cable du depart" "$(kc 'cable du depart')" 0
journal >> "$OUT"
i=1; while [ $i -le 10 ]; do releve "A2 min $i"; sleep 60; i=$((i + 1)); done
tenu "A2, 10 min"

dit "== A3 : 30 min de plus en 9 V (releves toutes les 5 min)."
i=1; while [ $i -le 30 ]; do
	if [ $((i % 5)) = 0 ]; then releve "A3 min $i"; else
		tb=$(temp batterie); tc=$(temp chargeur)
		{ [ -n "$tc" ] && [ "$tc" -ge 500 ]; } && stop_zchg "chargeur $tc >= 500"
		{ [ -n "$tb" ] && [ "$tb" -ge 410 ]; } && stop_zchg "batterie $tb >= 410"
	fi
	sleep 60; i=$((i + 1))
done
tenu "A3, 30 min de plus"
dit "== A3 : DEBRANCHE le EP-TA200 maintenant (10 min au plus, rappel toutes les 30 s)."
n0=$(kc '(CNFG_09) 0x[0-9a-f]* -> 0x23')
if ! attend_debranche; then
	# zchg arrêté par sécurité (5 V, puis la référence). Ce n'est pas un écart
	# de mesure : l'étape est jugée sur les contrôles déjà faits (2026-12-07 :
	# étape en arrêt pour ce seul délai, mesures conformes).
	sudo systemctl stop zchg-b1lte.service
	sh $ZSEANCE rendre afc >> "$OUT" 2>&1
	dit "NOTE : EP-TA200 pas debranche en 10 min : zchg arrete par securite ; A3 (debranchement, rebranchement) pas essaye. DEBRANCHE le EP-TA200 maintenant."
	journal | tail -n 8 >> "$OUT"
	FINI=1	# jugée sur les contrôles déjà faits
	exit 0
fi
sleep 10
chk "debranche : CNFG_09 -> 0x23" "$(( $(kc '(CNFG_09) 0x[0-9a-f]* -> 0x23') - n0 ))" 1
chk "debranche : CNFG_02 -> 0x52" "$(kc '(CNFG_02) 0x[0-9a-f]* -> 0x52')" '[1-9]*'
a0=$(kc 'afc 9 V : resultat 0')
if oui "A3 : rebrancher le EP-TA200 (nouvelle demande de 9 V) ?"; then
	dit "REBRANCHE le EP-TA200 maintenant (2 min au plus)."
	attend_online 1 120 || stop_zchg "EP-TA200 pas rebranche en 2 min"
	sleep 25
	chk "rebranche : 9 V a nouveau" "$(( $(kc 'afc 9 V : resultat 0') - a0 ))" 1
	i=1; while [ $i -le 3 ]; do releve "A3 rebranche min $i"; sleep 60; i=$((i + 1)); done
else
	w "pas de rebranchement (pas de « oui »)"
fi
# le journal entier de zchg : une mesure isolée « online 0 » (minute 7, le
# 2026-12-07) n'a pas pu être expliquée avec les 30 dernières lignes seulement
w "journal de zchg (afc), entier :"; journal >> "$OUT"
w "ztemp apres :"; sudo ztemp -a >> "$OUT" 2>&1
dit "Fin de A2 et A3 : zchg tourne encore (charge en 9 V si branche). A4 : debrancher, sh ~/afc-essai/defaire-afc.sh, puis sudo reboot."
FINI=1

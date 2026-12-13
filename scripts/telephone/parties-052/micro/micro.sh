#!/bin/bash
# micro.sh : partie MICRO de la séance groupée de la 0.5.2 (forme B).
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12,
# branche 052-micro-modem-seances. Plan : versions/contenu-052.md, section 4 ;
# versions/052-etat.md, section 1. Marche à suivre :
# docs/seances/parties-052-micro-modem.md.
#
#   sudo bash micro/micro.sh gain            micro-gain   (1 min environ)
#   sudo bash micro/micro.sh veille          micro-veille (3 min environ)
#   sudo bash micro/micro.sh veille-systeme  micro-veille, avec une vraie
#        veille du système (systemctl suspend) : SEULEMENT avec l'accord exprès
#        de x13alx (la veille n'est pas en service en 0.5.2 ; voir la marche à
#        suivre). La console série est coupée pendant la veille.
#
# Sur la 0.5.2 INSTALLÉE : module du son avec cap_gain (48) et les compteurs
# cap_ldo_*, /etc/ztos/codec.on de l'image, source « Micros » (zrn-micros).
# LECTURE SEULE, sauf ce que la capture fait d'elle-même : le pilote écrit le
# codec et allume puis éteint LDO18M par zacpm-b1lte (décisions de x13alx du
# 2026-12-11 : cap_gain=48, codec.on dans l'image). Le script ne pose ni ne
# retire aucun fichier de /etc/ztos ni de /var/lib/ztos, ne charge ni ne retire aucun module,
# n'écrit aucun registre. Les enregistrements vont dans /dev/shm (mémoire)
# et sont effacés aussitôt mesurés : rien n'est gardé ni envoyé, sauf les
# niveaux. Retour en arrière : rien à défaire (aucun état posé) ; en cas
# d'écart sur LDO18M, « codec.off » est PROPOSÉ à x13alx, jamais posé ici.
#
# Variables d'ESSAI en plus de commun-parties.sh : PARTIES_UID (utilisateur de
# la session), PARTIES_SHM, PARTIES_SECONDES (5), PARTIES_SECONDES_VEILLE (3),
# PARTIES_ATTENTE_OFF (30), PARTIES_ATTENTE_ECRAN (120), PARTIES_VEILLE (60),
# PARTIES_ATTENTE_REVEIL (600).
. "$(dirname "$0")/../commun-parties.sh"
CMD=${1:-}
case $CMD in
gain) sortie_vers micro-gain ;;
veille|veille-systeme) sortie_vers micro-veille ;;
*) echo "usage : micro.sh gain | veille | veille-systeme" >&2; exit 2 ;;
esac

MOD=snd_zrn_abox_b1lte
P=$R/sys/module/$MOD/parameters
Z=$R/etc/ztos
ZD=$R/var/lib/ztos	# 0.5.2 : témoins codec.* aussi dans les données, lus d'abord (0b43306)
SHM=${PARTIES_SHM:-/dev/shm}
SEC=${PARTIES_SECONDES:-5}
SECV=${PARTIES_SECONDES_VEILLE:-3}
ATT_OFF=${PARTIES_ATTENTE_OFF:-30}
ATT_ECRAN=${PARTIES_ATTENTE_ECRAN:-120}
VEILLE=${PARTIES_VEILLE:-60}
ATT_REVEIL=${PARTIES_ATTENTE_REVEIL:-600}
AVANT=${PARTIES_AVANT:-3}
GAIN_ATTENDU=48 MIC_ATTENDU=12
WAV=

# --- l'utilisateur de la session (PipeWire est à lui) ---
U=${PARTIES_UID:-}
if [ -z "$U" ]; then
	for s in "$R"/run/user/*/pipewire-0; do [ -S "$s" ] && { U=$(stat -c %u "$s"); break; }; done
fi
NOMU=$(getent passwd "${U:-x}" 2>/dev/null | cut -d: -f1)
[ "$ESSAI" = 1 ] && NOMU=${NOMU:-essai}

param() { local v; v=$(un "$P/$1"); echo "${v:-?}"; }
compteur() { echo "$(param cap_ldo_on) $(param cap_ldo_off) $(param cap_ldo_failed)"; }
ldo18() {	# LDO18M lu par l'ACPM (lecture du PMIC, zacpm-b1lte de l'image)
	zacpm-b1lte codec etat 2>&1 | sed -n 's/.*LDO18M (0x57[^)]*) : lu \(0x[0-9a-f][0-9a-f]\).*/\1/p' | tail -n 1
}
ldo_eteint() { local v; v=$(ldo18); [ -n "$v" ] && [ "$(((v >> 6) & 3))" = 0 ]; }
capture_existe() { [ "$(grep -c ': capture' "$R/proc/asound/pcm" 2>/dev/null)" -ge 1 ]; }
capture_fermee() {
	local f v n=0
	for f in "$R"/proc/asound/card*/pcm1c/sub0/status; do
		[ -r "$f" ] || continue
		n=1; v=$(un "$f")
		[ "$v" = closed ] || return 1
	done
	[ "$n" = 1 ]
}
source_micros() { [ "$(timeout 10 runuser -u "$NOMU" -- env XDG_RUNTIME_DIR=/run/user/$U pw-dump 2>/dev/null | grep -c '"node.name": "zrn-micros"')" -ge 1 ]; }
niv() {	# niv TEXTE MICRO CLE : une valeur de niveaux.py
	sed -n "s/^NIVEAU $2 .*$3=\\(-\\{0,1\\}[0-9.]*\\).*/\\1/p" <<<"$1" | head -n 1
}
# plus_petit A B : A < B (décimaux)
plus_petit() { awk -v a="$1" -v b="$2" 'BEGIN { exit !(a + 0 < b + 0) }'; }
off_atteint() { [ "$(param cap_ldo_off)" -ge "$1" ] 2>/dev/null; }

# capture NOM SECONDES : enregistre par la source « Micros », mesure, efface ;
# NIV reçoit les niveaux ; attend ensuite la fermeture (cap_ldo_off + 1)
capture() {
	local o0; o0=$(param cap_ldo_off)
	WAV=$SHM/partie-micro-$1.wav
	rm -f "$WAV"
	timeout -s INT $(($2 + 1)) runuser -u "$NOMU" -- env XDG_RUNTIME_DIR=/run/user/$U \
		pw-record --target zrn-micros --rate 48000 --channels 2 --format s32 "$WAV" 2>&1 | tail -n 3
	NIV=$(python3 -I "$PD/micro/niveaux.py" "$WAV" $(($2 - 1)) 2>&1)
	rm -f "$WAV"
	[ ! -e "$WAV" ] || arret "$WAV pas effacé"
	WAV=
	echo "$NIV" | sed 's/^/   /'
	grep -q '^PROBLEME' <<<"$NIV" && arret "enregistrement $1 inexploitable"
	ok "enregistrement $1 mesuré puis effacé (rien gardé, rien envoyé)"
	if attend "$ATT_OFF" off_atteint $((o0 + 1)); then ok "fermeture vue (cap_ldo_off $o0 -> $(param cap_ldo_off))"
	else ecart "pas de fermeture en $ATT_OFF s (cap_ldo_off reste $(param cap_ldo_off))"; fi
}
efface_wav() { [ -n "$WAV" ] && rm -f "$WAV"; return 0; }
RETOUR_ARRIERE=efface_wav

# --- 1. contrôles communs (rien d'écrit) ---
dit "micro.sh $CMD"
contexte
[ -n "$U" ] && [ -n "$NOMU" ] || arret "pas de session avec PipeWire (/run/user/*/pipewire-0)"
ok "session de $NOMU ($U)"
[ -d "$P" ] || arret "module du son absent ($P)"
[ "$(param cap_gain)" = "$GAIN_ATTENDU" ] || arret "cap_gain $(param cap_gain), $GAIN_ATTENDU attendu (pas la 0.5.2 ?)"
[ "$(param mic_gain)" = "$MIC_ATTENDU" ] || arret "mic_gain $(param mic_gain), $MIC_ATTENDU attendu"
[ "$(param mic_mode)" = 3 ] || arret "mic_mode $(param mic_mode), 3 attendu (micro.on)"
ok "cap_gain $GAIN_ATTENDU, mic_gain $MIC_ATTENDU, mic_mode 3"
for f in "$ZD/codec.off" "$Z/codec.off"; do [ ! -e "$f" ] || arret "${f#$R} posé : les micros sont coupés"; done
for f in "$ZD/codec.on" "$ZD/codec.read" "$ZD/codec.dry"; do [ ! -e "$f" ] || dit "témoin des données : ${f#$R} (lu avant /etc/ztos)"; done
[ -f "$Z/codec.on" ] || arret "pas de codec.on (celui de l'image est attendu)"
m=$(zacpm-b1lte codec mode 2>/dev/null)
[ "$m" = on ] || arret "zacpm-b1lte codec mode : « $m », on attendu"
ok "codec.on présent, pas de codec.off, mode du codec : on"
capture_existe || arret "pas de capture dans /proc/asound/pcm"
ok "capture : $(grep ': capture' "$R/proc/asound/pcm" | head -n 1)"
capture_fermee || arret "une capture est déjà ouverte (pcm1c) : ferme l'application qui enregistre"
source_micros || arret "source « Micros » (zrn-micros) absente de PipeWire"
ok "source « Micros » présente, aucune capture ouverte"
c0=$(compteur)
dit "compteur au départ (on off failed) : $c0"
l=$(ldo18)
ldo_eteint || arret "LDO18M lu ${l:-illisible}, éteint attendu (0x28)"
ok "LDO18M relu éteint ($l)"

if [ "$CMD" = gain ]; then
	T0=$(date +%s)
	# --- 2. voix normale ---
	dit ""
	dit ">>> Dans 3 s : PARLE NORMALEMENT pendant $SEC s, à 30 cm du bas du téléphone <<<"
	sleep "$AVANT"
	capture normal "$SEC"
	N=$NIV
	# --- 3. voix forte ---
	dit ""
	dit ">>> Dans 3 s : PARLE FORT pendant $SEC s, à 30 cm du bas du téléphone <<<"
	sleep "$AVANT"
	capture fort "$SEC"
	F=$NIV
	# --- 4. journal, compteur, LDO18M ---
	j=$(noyau "$T0")
	g=$(grep -c 'snd-zrn-abox-b1lte: codec mics on .*gain +24\.0 dB' <<<"$j")
	[ "$g" -ge 2 ] && ok "journal : « codec mics on (… gain +24.0 dB) » $g fois" || ecart "journal : « gain +24.0 dB » $g fois, 2 attendues"
	grep -E 'snd-zrn-abox-b1lte: (capture|codec mics on|codec id)' <<<"$j" | tail -n 8 | sed 's/^/   /'
	read -r on0 off0 f0 <<<"$c0"; read -r on1 off1 f1 <<<"$(compteur)"
	if [ "$((on1 - on0))" = 2 ] && [ "$((off1 - off0))" = 2 ] && [ "$f1" = "$f0" ]; then ok "compteur +2 / +2, failed inchangé ($on1 $off1 $f1)"
	else ecart "compteur $c0 -> $on1 $off1 $f1 (+2 / +2 / +0 attendus)"; fi
	l=$(ldo18)
	ldo_eteint && ok "LDO18M relu éteint après les captures ($l)" || ecart "LDO18M lu ${l:-illisible} après les captures : allumé ; /var/lib/ztos/codec.off à proposer à x13alx"
	# --- verdict ---
	for mic in dmic1 dmic2; do
		c=$(niv "$N" $mic crete)
		plus_petit "$c" -85 && ecart "$mic muet en voix normale (crête $c dBFS)"
		plus_petit "$c" -34 && ! plus_petit "$c" -85 && ecart "$mic crête $c dBFS en voix normale : pas plus que la séance 6 (+6 dB) ; le gain est-il appliqué ?"
		s=$(niv "$F" $mic sature)
		plus_petit 0.1 "$s" && ecart "$mic sature à $s % en voix forte : au-delà de 0,1 %, cap_gain à revoir (36, +18 dB), décision de x13alx"
	done
	resume "normal dmic1 $(niv "$N" dmic1 crete)/$(niv "$N" dmic1 efficace) dmic2 $(niv "$N" dmic2 crete)/$(niv "$N" dmic2 efficace) dBFS ; fort sature $(niv "$F" dmic1 sature)/$(niv "$F" dmic2 sature) % ; compteur $c0 -> $(compteur) ; LDO18M ${l:-?}"
	FINI=1
	exit 0
fi

# ====================== micro-veille ======================
# --- 2. capture de 3 s avant la veille ---
dit ""
dit ">>> Dans 3 s : PARLE pendant $SECV s (capture d'avant la veille) <<<"
sleep "$AVANT"
T1=$(date +%s)
capture avant "$SECV"
read -r on0 off0 f0 <<<"$c0"; c1=$(compteur); read -r on1 off1 f1 <<<"$c1"
[ "$((on1 - on0))" = 1 ] && [ "$((off1 - off0))" = 1 ] && [ "$f1" = "$f0" ] && ok "compteur +1 / +1, failed $f1 ($c1)" ||
	ecart "compteur $c0 -> $c1 (+1 / +1 / +0 attendus)"
grep -q 'zacpm-b1lte codec off: done' <<<"$(noyau "$T1")" && ok "journal : « codec off: done »" || ecart "pas de « codec off: done » au journal"
l=$(ldo18)
ldo_eteint || arret "LDO18M lu ${l:-illisible} après la fermeture : allumé AVANT la veille ; proposer /var/lib/ztos/codec.off à x13alx"
ok "LDO18M relu éteint après la fermeture ($l)"

# --- 3. la veille ---
s0=$(un "$R/sys/power/suspend_stats/success")
dit ""
dit ">>> ÉTEINS L'ÉCRAN (appui court sur le bouton marche), puis ne touche plus à rien. <<<"
ecran_eteint() { [ "$(ecran)" = 0 ]; }
ecran_allume() { [ "$(ecran)" = 1 ]; }
attend "$ATT_ECRAN" ecran_eteint || arret "écran pas vu éteint en $ATT_ECRAN s (ecran=$(ecran))"
T2=$(date +%s)
ok "écran éteint à $(date '+%T')"
if [ "$CMD" = veille-systeme ]; then
	dit ">>> Veille du système demandée (systemctl suspend). Attends 1 min, puis réveille le téléphone (appui court). <<<"
	dit "    La console série est coupée pendant la veille ; la suite s'écrit dans le fichier."
	systemctl suspend 2>&1 | sed 's/^/   /'
	veille_faite() { [ "$(un "$R/sys/power/suspend_stats/success")" -gt "${s0:-0}" ] 2>/dev/null; }
	attend "$ATT_REVEIL" veille_faite || arret "aucune veille vue en $ATT_REVEIL s (suspend_stats/success ${s0:-?} -> $(un "$R/sys/power/suspend_stats/success"))"
	ok "veille du système faite et réveil (suspend_stats/success ${s0:-?} -> $(un "$R/sys/power/suspend_stats/success"))"
else
	t=0
	while [ "$t" -lt "$VEILLE" ]; do
		sleep "$PAS"; t=$((t + 1))
		[ "$(ecran)" = 0 ] || { ecart "écran rallumé après $t s (sur $VEILLE)"; break; }
	done
	[ "$t" -ge "$VEILLE" ] && ok "écran resté éteint $VEILLE s"
	dit ""
	dit ">>> RALLUME L'ÉCRAN (appui court sur le bouton marche). <<<"
fi
attend 300 ecran_allume || arret "écran pas vu rallumé en 300 s"
ok "écran rallumé à $(date '+%T')"
s1=$(un "$R/sys/power/suspend_stats/success")
if [ "${s1:-0}" -gt "${s0:-0}" ] 2>/dev/null; then dit "veille du système : oui (suspend_stats/success ${s0:-?} -> $s1)"
else dit "veille du système : non (suspend_stats/success ${s0:-?} -> ${s1:-?}) ; attendu en 0.5.2, où la veille n'est pas en service"; fi

# --- 4. après le réveil : écart = ARRET, codec.off proposé à x13alx ---
c2=$(compteur)
[ "$c2" = "$c1" ] || arret "compteur $c1 -> $c2 pendant la veille : le codec a été allumé ; proposer /var/lib/ztos/codec.off à x13alx"
ok "compteur inchangé pendant la veille ($c2)"
l=$(ldo18)
ldo_eteint || arret "LDO18M lu ${l:-illisible} après le réveil : allumé ; proposer /var/lib/ztos/codec.off à x13alx"
ok "LDO18M toujours éteint après le réveil ($l)"
e=$(noyau "$T2" | grep -E 'snd-zrn-abox-b1lte:.*([Ee]rror|FAILED|[Ff]ail|timeout|refused)|codec id ffff')
[ -z "$e" ] || { echo "$e" | tail -n 10 | sed 's/^/   /'; arret "erreurs du codec au journal pendant la veille ; proposer /var/lib/ztos/codec.off à x13alx"; }
ok "journal du noyau sans erreur du codec pendant la veille"

# --- 5. nouvelle capture ---
dit ""
dit ">>> Dans 3 s : PARLE pendant $SECV s (capture d'après la veille) <<<"
sleep "$AVANT"
T3=$(date +%s)
capture apres "$SECV"
A=$NIV
j=$(noyau "$T3")
grep -q 'codec id 6371' <<<"$j" && ok "le codec répond (codec id 6371)" || ecart "pas de « codec id 6371 » au journal après la veille"
for mic in dmic1 dmic2; do
	c=$(niv "$A" $mic crete)
	plus_petit "$c" -85 && ecart "$mic muet après la veille (crête $c dBFS)"
done
c3=$(compteur); read -r on3 off3 f3 <<<"$c3"; read -r on2 off2 f2 <<<"$c2"
[ "$((on3 - on2))" = 1 ] && [ "$((off3 - off2))" = 1 ] && [ "$f3" = "$f2" ] && ok "compteur +1 / +1 après la veille ($c3)" ||
	ecart "compteur $c2 -> $c3 (+1 / +1 / +0 attendus)"
l=$(ldo18)
ldo_eteint && ok "LDO18M relu éteint après la dernière fermeture ($l)" || ecart "LDO18M lu ${l:-illisible} après la dernière fermeture : allumé ; /var/lib/ztos/codec.off à proposer à x13alx"
resume "veille $( [ "${s1:-0}" -gt "${s0:-0}" ] 2>/dev/null && echo 'du système' || echo 'écran éteint seul') ; compteur $c0 -> $c1 -> $c2 -> $c3 ; LDO18M ${l:-?} ; après : dmic1 $(niv "$A" dmic1 crete) dmic2 $(niv "$A" dmic2 crete) dBFS"
FINI=1
exit 0

#!/bin/bash
# Banc de scripts/telephone/seance-son-appel.sh (séance du son des appels),
# sans téléphone : syntaxe, gardes, et ses trois programmes Python lancés
# contre le zmodemd de la branche (kernel/beyond1lte/modem/zmodemd) :
#  - la simulation de M1 : S1 à S10, octets et paramètres exacts ;
#  - essai.py de M3 : mêmes étapes, faites pour de bon sur un faux démon
#    (messages relevés, paramètres écrits dans un dossier temporaire) ;
#  - les bips de M2 (formats, durée, canal droit seul).
# Écrit pour ztOS beyond1lte, 2026-12-13. Lancement (WSL, quelques secondes) :
#   bash scripts/test-seance-son-appel.sh
set -u
R=$(cd "$(dirname "$0")/.." && pwd)
S=$R/scripts/telephone/seance-son-appel.sh
Z=$R/kernel/beyond1lte/modem/zmodemd
T=$(mktemp -d)
trap 'rm -rf -- "${T:?}"' EXIT
OK=0 KO=0
chk() { local m=$1; shift; if "$@" >/dev/null 2>&1; then echo "OK  $m"; OK=$((OK + 1)); else echo "KO  $m"; KO=$((KO + 1)); fi; }
# bloc N : le N-ième programme Python du script (<<-'PY' … PY), tabulations ôtées
bloc() { awk -v n="$1" '/<<-.PY.$/ { k++; if (k == n) { on = 1; next } } on && /^\t*PY$/ { exit } on { sub(/^\t+/, ""); print }' "$S"; }

chk "syntaxe bash" bash -n "$S"
chk "rm -rf gardés par \${…:?}" bash -c "! grep -E 'rm -rf' '$S' | grep -vq ':?}'"
chk "aucune écriture sous /etc, /var ou /usr" bash -c "! grep -nE '(tee|>|install|cp -a [^ ]+) +\"?/(etc|var|usr)/' '$S'"
chk "aucun dd, aucune partition" bash -c "! grep -nE '(^|[^a-z])dd |/dev/block' '$S'"
chk "M1 sans vss_cp=1" grep -q 'recharge "seance_son=1 vss_cp=0 call_mode=1$VOIES"' "$S"
chk "M2 vss_cp=1 sans appel (call_mode=0)" grep -q 'recharge "seance_son=1 vss_cp=1 call_mode=0"' "$S"
chk "M3 et M4 vss_cp=1 call_mode=2" grep -q 'recharge "seance_son=1 vss_cp=1 call_mode=2$VOIES"' "$S"
chk "vss_cp=1 seulement en M2 et dans prepare_appel" test "$(grep -c 'recharge "seance_son=1 vss_cp=1' "$S")" = 2
chk "remise : pilote rechargé sans clé" grep -q 'recharge ""' "$S"
chk "remise : clés relues comme au départ (\$D0)" grep -q 'cles $D0 && ok "pilote rechargé comme au démarrage' "$S"
chk "départ : N 0 0 par défaut (#114)" grep -q "D0='N 0 0'" "$S"
chk "départ 0.6 : allumé (N 1 2, call_libre Y, call_voies 1) ou coupé (N 0 0 N 0), sinon arrêt" grep -q '"N 1 2 Y 1"|"N 0 0 N 0") ok' "$S"
chk "trap de remise posé avant la première écriture" bash -c "awk '/^principal\(\) \{/ { p = 1 } p && /trap remise EXIT/ { t = NR } p && /(recharge \"seance_son|prepare_appel \|\|)/ && !r { r = NR } END { exit !(t && r && t < r) }' '$S'"
chk "prepare_appel appelé seulement depuis principal (après le trap)" bash -c "awk '/^principal\(\) \{/ { p = 1 } !p && /^[^#]*prepare_appel \|\|/ { exit 1 }' '$S'"
chk "BOOT #114 exigé, ou un pilote avec call_voies" bash -c "grep -q '\*\" #114 \"\*' '$S' && grep -q 'if \[ -e \"\$P/call_voies\" \]; then' '$S'"
# 2026-12-14 (0.6, shell 14) : M4, et un seul code PIN par marche
chk "call_voies allumé par la séance seulement si le pilote l'a" bash -c "grep -q \"VOIES=' call_voies=1'\" '$S' && test \"\$(grep -v '^[[:space:]]*#' '$S' | grep -c 'call_voies=1')\" = 1"
chk "0.6 : l'état du son des appels de ce démarrage est dit" grep -q 'cat /run/zson-b1lte.appel' "$S"
chk "M4 refusé sans call_voies et mic_gain_hp" grep -q '\[ -n "$VOIES" \] && \[ -e "$P/mic_gain_hp" \] ||' "$S"
chk "M4 refusé hors des micros en réel (mic_mode 3)" grep -q '\[ "$MIC0" = 3 \] || { arret "mic_mode=$MIC0 : M4' "$S"
chk "M4 : ordre ton, +6 dB, +10 dB, haut-parleur à 0 dB" bash -c "awk '
	/^\tM4\)/ { on = 1 } on && /^\t\t;;/ { on = 0 }
	on && /ecrit mic_tone 1 && ecrit mic_gain 12/ { a = NR }
	on && /appel_m4 1 / { b = NR } on && /ecrit mic_tone 0 &&/ { c = NR }
	on && /appel_m4 2 / { d = NR } on && /ecrit mic_gain 20 &&/ { e = NR }
	on && /appel_m4 3 / { f = NR } on && /ecrit mic_gain 12 && ecrit mic_gain_hp 0 && tube \"speaker on\"/ { g = NR }
	on && /appel_m4 4 / { h = NR }
	END { exit !(a && a < b && b < c && c < d && d < e && e < f && f < g && g < h) }' '$S'"
chk "M4 : gains de Samsung seulement (12, 20, 0 ; rien au-dessus de 20)" bash -c "! grep -oE 'ecrit mic_gain(_hp)? [0-9]+' '$S' | grep -vE ' (0|12|20)$'"
chk "M4 : mic_tone remis à 0 en fin de marche" bash -c "awk '/^\tM4\)/ { on = 1 } on && /^\t\tecrit mic_tone 0$/ { ok = 1 } on && /^\t\t;;/ { on = 0 } END { exit !ok }' '$S'"
chk "M4 : micros relus rendus après chaque appel" grep -q '\[ "$(par mic)" = 0 \] && ok "appel $1 : micros rendus' "$S"
chk "aucune écriture de mic=1 par le script (le pilote ouvre les micros)" bash -c "! grep -nE 'ecrit mic [01]|> *\"?\$P/mic\"?( |$)' '$S'"
chk "remise : le zmodemd de l'image n'est plus relancé" bash -c "! sed -n '/^remise() {/,/^}/p' '$S' | grep -q 'systemctl start'"
chk "remise : alerte de redémarrage après M3 et M4" bash -c "sed -n '/^remise() {/,/^}/p' '$S' | grep -q 'alerte \"MARCHE FINIE : REDEMARRE LE TELEPHONE'"
chk "remise : pilote rechargé sans clé avant l'alerte" bash -c "sed -n '/^remise() {/,/^}/p' '$S' | awk '/recharge \"\"/ { a = NR } /MARCHE FINIE/ { b = NR } END { exit !(a && b && a < b) }'"
chk "batterie : la jauge du noyau (max170xx_battery, #114) d'abord, puis battery" grep -qF 'for f in /sys/class/power_supply/max170xx_battery/capacity /sys/class/power_supply/battery/capacity; do' "$S"
# 2026-12-15 (M2 dite en ARRET à tort, vu par le shell 1) : noyau() sans
# longueur rend tout ; avec une longueur, les N dernières lignes
sed -n '/^noyau() {/,/^}/p' "$S" > "$T/noyau.sh"
mkdir -p "$T/bin"
{ printf '#!/bin/bash\nshift\n'; printf 'awk %s\n' "'BEGIN { print \"x snd-zrn-abox-b1lte: VSS from the CP at 0xf7800000\"; for (i = 0; i < 200; i++) print \"x i2c 38-0040: snd-zrn-abox-b1lte: amp \" i }'"; } > "$T/bin/sudo"
chmod +x "$T/bin/sudo"
chk "noyau : sans longueur, la ligne du VSS trouvée même suivie de 200 lignes des amplis" bash -c ". '$T/noyau.sh'; PATH='$T/bin':\$PATH; noyau 0 | grep -q 'VSS from the CP at 0xf7800000'"
chk "noyau : avec une longueur, seulement les N dernières" bash -c ". '$T/noyau.sh'; PATH='$T/bin':\$PATH; [ \"\$(noyau 0 40 | wc -l)\" = 40 ]"
# 2026-12-15, M3 de 3 h 15 : zmodemd mort au lancement (SonDAppel prend un
# argument de plus), 3 min sans alerte. Suite des alertes rejouée, faux modem.
{ sed -n '/^alerte() {/p' "$S"; sed -n '/^attend_geste() {/,/^}/p;/^en_ligne() {/,/^}/p;/^inscription() {/,/^}/p' "$S"; } > "$T/alertes.sh"
cat > "$T/faux.sh" <<'FAUX'
A=ZALERTE_
n=0
# faux temps : chaque « sleep » est une seconde ; l'état change à l'heure dite
sleep() { n=$((n + 1)); [ -n "${QUAND:-}" ] && [ "$n" -ge "$QUAND" ] && echo "$QUOI" > "$ST"; return 0; }
FAUX
chk "geste attendu : l'alerte dite au début, puis REDITE toutes les 30 s" bash -c ". '$T/faux.sh'; . '$T/alertes.sh'; ST='$T/etat1'; : > \$ST; QUAND=65 QUOI=call=active; o=\$(attend_geste call=active 180 'APPELLE LE S10'); [ \"\$(echo \"\$o\" | grep -c '^ZALERTE_ APPELLE LE S10')\" = 1 ] && [ \"\$(echo \"\$o\" | grep -c '^ZALERTE_ TOUJOURS EN ATTENTE, .* s : APPELLE LE S10')\" = 2 ]"
chk "geste attendu qui ne vient pas : la fin est DITE (jamais en silence)" bash -c ". '$T/faux.sh'; . '$T/alertes.sh'; ST='$T/etat2'; : > \$ST; o=\$(attend_geste call=active 40 'APPELLE LE S10'); r=\$?; [ \$r = 1 ] && echo \"\$o\" | tail -n 1 | grep -q '^ZALERTE_ RIEN VU EN 40 s (APPELLE LE S10) : LA MARCHE S.ARRETE, NE FAIS PLUS RIEN'"
chk "raccroché pas fait : la fin propre est dite (le S10 raccroche lui-même)" bash -c ". '$T/faux.sh'; . '$T/alertes.sh'; ST='$T/etat3'; : > \$ST; attend_geste call=idle 60 'RACCROCHE' 'PAS RACCROCHE EN 60 s : LE S10 RACCROCHE LUI-MEME, NE FAIS RIEN' | tail -n 1 | grep -q 'LE S10 RACCROCHE LUI-MEME'"
chk "code PIN : l'alerte redite toutes les 30 s tant que la carte l'attend" bash -c ". '$T/faux.sh'; . '$T/alertes.sh'; ST='$T/etat4'; echo sim=pin > \$ST; QUAND=70 QUOI=registered=home; [ \"\$(inscription essai | grep -c '^ZALERTE_ TAPE LE CODE PIN')\" = 3 ]"
mkdir -p "$T/bin2"
printf '#!/bin/sh\necho failed\nexit 3\n' > "$T/bin2/systemctl"
printf '#!/bin/sh\nshift\necho "TypeError: init() takes from 2 to 3 positional arguments but 4 were given"\n' > "$T/bin2/sudo"
chmod +x "$T/bin2/systemctl" "$T/bin2/sudo"
chk "zmodemd de la séance mort au lancement : dit en quelques secondes avec sa dernière ligne (pas 150 s de silence)" bash -c ". '$T/faux.sh'; . '$T/alertes.sh'; PATH='$T/bin2':\$PATH; o=\$(en_ligne essai.service 0); r=\$?; [ \$r = 1 ] && [ \$n -le 3 ] && echo \"\$o\" | grep -q 'arrêté (failed) après 3 s' && echo \"\$o\" | grep -q TypeError"
chk "M3 : une alerte « rien à faire » pendant le démarrage du modem, et l'arrêt dit en alerte" bash -c "grep -q 'alerte \"ATTENDS : LE MODEM DE LA SEANCE DEMARRE' '$S' && grep -q \"alerte \\\"ARRET : LE MODEM DE LA SEANCE N'A PAS DEMARRE\" '$S'"
chk "M3 et M4 : décroché et raccroché par attend_geste (plus d'attente muette)" bash -c "[ \"\$(grep -c 'attend_geste .call=active. 180' '$S')\" = 2 ] && [ \"\$(grep -c 'attend_geste .call=idle. 60' '$S')\" = 2 ] && ! grep -qE '^[[:space:]]*if !? ?attend .call=(active|idle).' '$S'"
# 2026-12-15, M3 simple (consigne de 3 h 35) : un état à la fois, une question
# oui/non après chacun, rien n'avance sans la réponse
{ sed -n '/^alerte() {/p;/^etat() {/p' "$S"
  echo 'arret() { echo "ARRET $*"; ARRETS=1; }'
  echo "REP=$T/reponse; REPONSES= ECARTS="
  sed -n '/^question() {/,/^}/p;/^diag() {/,/^}/p;/^en_appel() {/,/^}/p;/^m3_simple() {/,/^}/p' "$S"; } > "$T/m3.sh"
cat > "$T/fauxm3.sh" <<'FAUX'
A=ZALERTE_
n=0
# faux temps ; les réponses de x13alx arrivent à la seconde QUAND, toutes à la fois
sleep() { n=$((n + 1)); [ "$n" -ge "${QUAND:-1}" ] && printf '%b' "${REPONSES_MAX:-}" > "$REP"; return 0; }
tube() { echo "TUBE $1"; }
par() { echo "${MIC:-0}"; }
P=/nulle/part
FAUX
chk "question : rien n'avance sans la réponse ; redite toutes les 30 s ; réponse notée avec l'attendu" bash -c ". '$T/fauxm3.sh'; . '$T/m3.sh'; QUAND=65 REPONSES_MAX='Q1 O\n'; o=\$(question Q1 O 'ENTENDS-TU'); [ \"\$(echo \"\$o\" | grep -c '^ZALERTE_ QUESTION Q1, TOUJOURS EN ATTENTE')\" = 2 ] && echo \"\$o\" | grep -qx 'reponse Q1 : O (attendu O) : ENTENDS-TU'"
chk "question : une réponse autre que l'attendue est un ÉCART noté" bash -c ". '$T/fauxm3.sh'; . '$T/m3.sh'; REPONSES_MAX='Q2 n\n'; question Q2 O 'MUET' > '$T/q2'; grep -qx 'ECART reponse Q2 : N (attendu O) : MUET' '$T/q2'"
chk "question : la réponse d'une autre question ne compte pas" bash -c ". '$T/fauxm3.sh'; . '$T/m3.sh'; QUAND=1 REPONSES_MAX='Q1 O\n'; o=\$(question Q3 O 'X'); echo \"\$o\" | grep -q '^ARRET pas de réponse à Q3 en 600 s' && echo \"\$o\" | grep -q \"^ZALERTE_ PAS DE REPONSE A LA QUESTION Q3 EN 10 MIN : LA MARCHE S'ARRETE\""
ST3=$T/etat-m3; echo call=active > "$ST3"
chk "M3 simple, micros absents : 5 états annoncés dans l'ordre, sortie et micro par mots explicites, 7 questions, réponses résumées" bash -c ". '$T/fauxm3.sh'; . '$T/m3.sh'; ST='$ST3'; REPONSES_MAX='Q1 O\nQ2 O\nQ3 O\nQ4 O\nQ5 O\nQ6 O\nQ7 N\n'; m3_simple > '$T/m3a' 2>&1; [ \"\$(grep -oE '^ZALERTE_ ETAT [0-9] SUR 5' '$T/m3a' | tr '\n' ' ')\" = 'ZALERTE_ ETAT 1 SUR 5 ZALERTE_ ETAT 2 SUR 5 ZALERTE_ ETAT 3 SUR 5 ZALERTE_ ETAT 4 SUR 5 ZALERTE_ ETAT 5 SUR 5 ' ] && [ \"\$(grep '^TUBE' '$T/m3a' | tr '\n' ' ')\" = 'TUBE speaker off TUBE speaker on TUBE speaker off TUBE mute off TUBE mute on TUBE mute off ' ] && [ \"\$(grep -c '^reponse Q' '$T/m3a')\" = 7 ] && grep -qx '== reponses de M3 : Q1=O Q2=O Q3=O Q4=O Q5=O Q6=O Q7=N' '$T/m3a' && ! grep -q ECART '$T/m3a'"
chk "M3 simple : jamais la bascule du bouton (« speaker » seul), toujours on ou off" bash -c "! sed -n '/^m3_simple() {/,/^}/p' '$S' | grep -qE 'tube \"(speaker|mute)\"'"
chk "M3 simple : chaque état suivi d'une question (aucun état sans question)" bash -c "[ \"\$(sed -n '/^m3_simple() {/,/^}/p' '$S' | grep -c '^[[:space:]]*etat ')\" = 7 ] && [ \"\$(sed -n '/^m3_simple() {/,/^}/p' '$S' | grep -c '^[[:space:]]*question ')\" = 9 ]"
chk "M3 simple, micros allumés : l'iPhone doit entendre micro ouvert (Q6 O), rien micro coupé (Q7 N)" bash -c ". '$T/fauxm3.sh'; . '$T/m3.sh'; ST='$ST3'; MIC=1; REPONSES_MAX='Q1 O\nQ2 O\nQ3 O\nQ4 O\nQ5 O\nQ6 O\nQ7 O\n'; m3_simple > '$T/m3b' 2>&1; grep -q 'ETAT 4 SUR 5 : LE MICRO DU S10 EST OUVERT. PARLE DANS LE BAS DU S10' '$T/m3b' && grep -qx 'ECART reponse Q7 : O (attendu N) : L.IPHONE T.ENTEND-IL' '$T/m3b' && [ \"\$ECARTS\" = ' Q7' ]"
chk "M3 simple : l'appel fini en route, les états qui restent sont sautés et c'est dit" bash -c ". '$T/fauxm3.sh'; . '$T/m3.sh'; ST='$T/etat-fini'; echo call=idle > \$ST; o=\$(m3_simple); echo \"\$o\" | grep -q \"^ZALERTE_ L'APPEL S'EST FINI : LES ETATS QUI RESTENT SONT SAUTES\" && ! echo \"\$o\" | grep -q '^TUBE'"
chk "résultat : une réponse inattendue donne « ECART (reponses : …) », pas CONFORME" grep -qF 'echo "ECART (reponses :$ECARTS)"' "$S"
# 3 h 45, la forme de x13alx pour toutes les séances : aucun délai qui fait
# avancer sans lui ; chaque état annonce ce qui est attendu ; la mesure se
# fait pendant la question
chk "M3 : aucune attente minutée entre les états (ni diag, ni sleep) ; call_diag pendant la question" bash -c "! sed -n '/^m3_simple() {/,/^}/p' '$S' | grep -qE '^[[:space:]]*(diag|sleep) ' && sed -n '/^m3_simple() {/,/^}/p' '$S' | grep -q 'local QDIAG=1' && grep -q 'echo \"call_diag : ' <(sed -n '/^question() {/,/^}/p' '$S')"
chk "M3 : chaque état annonce où le son doit sortir, ou l'état du micro" bash -c "[ \"\$(sed -n '/^m3_simple() {/,/^}/p' '$S' | grep -cE 'etat [0-9] \\\$nb_etats \"(LE SON DOIT|LE MICRO DU S10 EST)')\" = 7 ]"
chk "M3 : le raccroché attend x13alx 10 min (plus 60 s qui faisaient raccrocher le S10 sans lui)" bash -c "grep -q \"attend_geste 'call=idle' 600 \\\"RACCROCHE DEPUIS L'IPHONE\\\"\" '$S' && ! grep -q \"attend_geste 'call=idle' 60 \" '$S'"
# M2 : les bips ne partent qu'après « prêt », une question après chacun
{ cat "$T/m3.sh"; sed -n '/^sons() {/,/^}/p' "$S"; } > "$T/m2.sh"
cat > "$T/fauxm2.sh" <<'FAUX'
bips() { :; }
timeout() { shift; "$@"; }
pw-play() { echo "BIP $2"; }
amixer() { echo ": values=off"; }
pw-dump() { :; }
SHM=$T_SHM
FAUX
mkdir -p "$T/shm"; : > "$T/shm/droite.wav"
chk "M2 (fausses réponses O) : bip en bas puis à l'écouteur, chacun après « prêt » et suivi de sa question" bash -c ". '$T/fauxm3.sh'; T_SHM='$T/shm'; . '$T/fauxm2.sh'; . '$T/m2.sh'; REPONSES_MAX='M2-avant-1 O\nM2-avant-2 O\nM2-avant-3 O\nM2-avant-4 O\n'; sons 'avant, pilote' > '$T/m2a' 2>&1; grep -E '^(reponse|BIP|ECART)' '$T/m2a' | sed 's/ :.*//; s/ (attendu.*//' | tr '\n' ' ' | grep -qx 'reponse M2-avant-1 BIP zrn-speakers reponse M2-avant-2 reponse M2-avant-3 BIP zrn-ecouteur reponse M2-avant-4 '"
chk "M2 (fausse réponse N : bip pas entendu à l'écouteur) : écart noté, dit tel quel" bash -c ". '$T/fauxm3.sh'; T_SHM='$T/shm'; . '$T/fauxm2.sh'; . '$T/m2.sh'; REPONSES_MAX='M2-apres-1 O\nM2-apres-2 O\nM2-apres-3 O\nM2-apres-4 N\n'; sons 'après, vss_cp=1' > '$T/m2b' 2>&1; grep -q '^ECART reponse M2-apres-4 : N (attendu O) : AS-TU ENTENDU LE BIP EN HAUT' '$T/m2b' && [ \"\$ECARTS\" = ' M2-apres-4' ]"
chk "M2 : sans « prêt », aucun bip ne part (la marche s'arrête et le dit)" bash -c ". '$T/fauxm3.sh'; T_SHM='$T/shm'; . '$T/fauxm2.sh'; . '$T/m2.sh'; o=\$(sons 'avant, pilote'); ! echo \"\$o\" | grep -q '^BIP' && echo \"\$o\" | grep -q 'PAS DE REPONSE A LA QUESTION M2-avant-1'"
chk "M4 : chaque appel annonce son état, un geste, puis une question (attendu O), sans attente minutée" bash -c "a=\$(sed -n '/^appel_m4() {/,/^}/p' '$S'); echo \"\$a\" | grep -q 'etat \"\$1\" 4 \"\$3\" \"\$4\"' && echo \"\$a\" | grep -q 'QDIAG=1 question \"M4-\$1\" \"\$5\" \"\$6\"' && ! echo \"\$a\" | grep -q 'sleep 5' && [ \"\$(grep -c '^[[:space:]]*appel_m4 [1-4] \".*\" \".*\" \".*\" O \"' '$S')\" = 4 ]"
chk "juge : une réponse inattendue est un écart dans toutes les marches (partie commune)" bash -c "sed -n '/def commun(/,/def pilote_06/p' '$R/scripts/juge-seance-son.py' | grep -q \"ECART reponse \""
chk "essai.py : SonDAppel avec les arguments en plus du zmodemd installé (zson_bt…)" grep -q "_init(self, d, abox, \*autres, \*\*nommes)" "$S"
chk "filet : l'essai arrêté de lui-même relance l'original" grep -q "test -e \$E/remise || systemctl start --no-block \$ORIG" "$S"
chk "code PIN : l'état attendu (sim=pin puis sim=ready), jamais lu ni envoyé" bash -c "grep -q \"grep -qx 'sim=pin'\" '$S' && grep -q \"grep -qx 'sim=ready'\" '$S' && ! grep -niE 'pin [0-9]|unlock|05:02' '$S'"
chk "programmes Python : 4 blocs" test "$(grep -c "<<-'PY'" "$S")" = 4

# --- 1. bips (bloc 1)
bloc 1 > "$T/bips.py"
chk "bips : lancés" python3 -I "$T/bips.py" "$T"
chk "bips : droite.wav stéréo 3 s, canal gauche nul" python3 -I -c '
import array, sys, wave
w = wave.open(sys.argv[1] + "/droite.wav")
assert (w.getnchannels(), w.getsampwidth(), w.getframerate(), w.getnframes()) == (2, 2, 48000, 144000)
a = array.array("h", w.readframes(144000))
assert max(abs(x) for x in a[0::2]) == 0 and 4000 < max(abs(x) for x in a[1::2]) < 4200
' "$T"
chk "bips : mono.wav 3 s" python3 -I -c '
import sys, wave
w = wave.open(sys.argv[1] + "/mono.wav")
assert (w.getnchannels(), w.getnframes()) == (1, 144000)
' "$T"

# --- 2. simulation de M1 (bloc 3) contre le zmodemd de la branche
bloc 3 > "$T/sim.py"
python3 -I "$T/sim.py" "$Z" > "$T/sim.txt" 2>&1
echo "--- simulation M1 :"; sed 's/^/    /' "$T/sim.txt"
for l in 'ipc=1 0 0xa0' 'call_speaker=0' 'call=1' '09:09 EXEC 01' '09:02 SET 00' '09:03 SET 0100' '09:01 SET 0104' \
	'call_speaker=1' '09:03 SET 0600' '09:01 SET 1104' '09:02 SET 01' '09:09 EXEC 00' 'call=0'; do
	chk "simulation : $l" grep -q "$l" "$T/sim.txt"
done
chk "simulation : 17 étapes, rien envoyé" grep -q '^17 etapes simulees' "$T/sim.txt"
# suite 1 : le SonDAppel de la 0.6 passe en réel quand le pilote a call_libre ;
# la simulation de M1 le force en simulation, sur un dossier du pilote absent
chk "simulation : forcée (son_d_appel = simulation), pilote absent : rien ne peut être écrit" bash -c "
	grep -q \"son_d_appel installe : simulation ; pilote : /run/zseance-son/pas-de-pilote\" '$T/sim.txt' &&
	bloc 3 2>/dev/null; awk '/<<-.PY.\$/ { k++ } k == 3 && /zd.Reglages.son_d_appel = .simulation./ { ok = 1 } END { exit !ok }' '$S'"
chk "simulation : ordre S1, S2, S3, S4 à S7" python3 -I -c '
import sys
t = open(sys.argv[1]).read()
p = [t.index(x) for x in ("ipc=1 0 0xa0", "call_speaker=0", "call=1", "09:09 EXEC 01", "09:02 SET 00", "09:03 SET 0100", "09:01 SET 0104")]
assert p == sorted(p)
f = t.index("S10")
assert t.index("09:09 EXEC 00", f) < t.index("call=0", f)
' "$T/sim.txt"

# --- 3. essai.py de M3 (bloc 4) : mêmes étapes, faites, sur un faux démon
bloc 4 > "$T/essai.py"
mkdir -p "$T/abox"
chk "essai.py : étapes faites pour de bon (faux démon)" python3 -I -c '
import os, sys, types
sys.path.insert(0, sys.argv[1])
import zmodemd as zd
ZD, ABOX, ESSAI = sys.argv[1:4]
envoyes, journal = [], []
def faux_main(argv):
    d = types.SimpleNamespace(commandes={}, journal=journal.append, oreille=types.SimpleNamespace(suit=lambda: None))
    def envoie(g, i, t, donnees=b"", sur_reponse=None, **k):
        envoyes.append("%02x:%02x %d %s" % (g, i, t, donnees.hex()))
        sur_reponse and sur_reponse(0x8000)
        return len(envoyes)
    d.envoie = envoie
    # comme Demon.__init__ (zmodemd.py : SonDAppel(self, abox, zson_bt)) :
    # trois arguments, faute vue en M3 le 15 à 3 h 15 (banc à deux avant)
    s = zd.SonDAppel(d, ABOX, getattr(zd, "ZSON_BT_APPEL", None))
    assert zd.Reglages.son_d_appel == "reel", zd.Reglages.son_d_appel
    for p in ("ipc", "call_speaker", "call"):
        open(os.path.join(ABOX, p), "w").close()
    s.en_ligne()
    assert open(os.path.join(ABOX, "ipc")).read() == "1 0 0xa0\n"
    s.suit("incoming"); assert not envoyes
    s.suit("active")
    assert open(os.path.join(ABOX, "call")).read() == "1\n"
    assert envoyes == ["09:09 1 01", "09:02 3 00", "09:03 3 0100", "09:01 3 0104"], envoyes
    d.commandes["speaker"](["on"])
    assert open(os.path.join(ABOX, "call_speaker")).read() == "1\n"
    assert envoyes[4:] == ["09:03 3 0600", "09:01 3 1104"], envoyes
    d.commandes["speaker"](["off"]); d.commandes["mute"](["on"]); d.commandes["mute"](["off"])
    assert envoyes[6:] == ["09:03 3 0100", "09:01 3 0104", "09:02 3 01", "09:02 3 00"], envoyes
    s.suit("idle")
    assert envoyes[10:] == ["09:09 1 00"] and open(os.path.join(ABOX, "call")).read() == "0\n"
    assert any("REEL pour ce lancement" in l for l in journal)
    assert not any("refuse (accord" in l for l in journal), journal
    assert any("reponse a 09:09 : 0x8000" in l for l in journal)
    os.remove(os.path.join(ABOX, "call"))
    return 0
zd.main = faux_main
sys.argv = [ESSAI, "demon"]
exec(compile(open(sys.argv[0]).read(), sys.argv[0], "exec"))
' "$Z" "$T/abox" "$T/essai.py"
chk "essai.py : refus du pilote journalisé, pas d'exception" python3 -I -c '
import sys, types
sys.path.insert(0, sys.argv[1])
import zmodemd as zd
ZD, ABOX, ESSAI = sys.argv[1:4]
j = []
def faux_main(argv):
    d = types.SimpleNamespace(commandes={}, journal=j.append, envoie=lambda *a, **k: None,
                              oreille=types.SimpleNamespace(suit=lambda: None))
    s = zd.SonDAppel(d, ABOX + "/absent")
    s.en_ligne(); s.suit("active")
    assert any("refuse par le pilote" in l for l in j) and any("NON envoye" in l for l in j), j
    return 0
zd.main = faux_main
sys.argv = [ESSAI, "demon"]
exec(compile(open(sys.argv[0]).read(), sys.argv[0], "exec"))
' "$Z" "$T" "$T/essai.py"

echo "== $OK OK, $KO KO"
[ "$KO" = 0 ]

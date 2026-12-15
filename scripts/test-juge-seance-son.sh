#!/bin/bash
# test-juge-seance-son.sh : le juge des séances du son (scripts/juge-seance-son.py)
# contre des sorties bonnes (scripts/juge-seance-son-essais/M1..M4-bon.txt)
# et des sorties fausses fabriquées ici, une faute à la fois. Écrit pour ztOS
# beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-14, branche
# 06-s14-son (0.6, suite 2, lot 1).
#   bash scripts/test-juge-seance-son.sh      (dans WSL, une seconde)
set -u
ICI=$(cd "$(dirname "$0")" && pwd)
J=$ICI/juge-seance-son.py
E=$ICI/juge-seance-son-essais
T=$(mktemp -d /tmp/juge-son.XXXXXX)
trap 'rm -rf "${T:?}"' EXIT
OK=0 KO=0
pass() { OK=$((OK + 1)); echo "OK $*"; }
fail() { KO=$((KO + 1)); echo "KO $*"; }
juge() { python3 -I "$J" "$@" > "$T/sortie" 2>&1; }

# 1. les quatre sorties bonnes
juge "$E"/M1-bon.txt "$E"/M2-bon.txt "$E"/M3-bon.txt "$E"/M4-bon.txt; r=$?
[ "$r" = 0 ] && [ "$(grep -c ': conforme$' "$T/sortie")" = 4 ] && pass "M1 à M4 bonnes : quatre « conforme », code 0" || { fail "sorties bonnes"; cat "$T/sortie"; }

# 2. une faute à la fois : FICHIER, CHANGEMENT (sed), TEXTE ATTENDU DANS L'ÉCART
faute() {
	local f=$1 s=$2 attendu=$3 quoi=$4
	sed "$s" "$E/$f" > "$T/faux.txt"
	cmp -s "$E/$f" "$T/faux.txt" && { fail "$quoi : la faute n'a rien changé (essai faux)"; return; }
	juge "$T/faux.txt"; r=$?
	if [ "$r" = 1 ] && grep -qF -- "$attendu" "$T/sortie"; then pass "$quoi"
	else fail "$quoi"; sed 's/^/    /' "$T/sortie"; fi
}
faute M1-bon.txt 's/^FIN_SEANCE_SON$//' "sortie entière (borne de fin)" "sortie coupée (pas de borne de fin) : écart"
faute M1-bon.txt 's/== resultat M1 : CONFORME/== resultat M1 : ARRET/' "résultat de la marche : attendu CONFORME, lu ARRET" "résultat ARRET : écart"
faute M1-bon.txt 's/^ok  VSS du CP pas projeté.*$/ARRET le VSS du CP a été projeté/' "arrêt du script : attendu aucun, lu le VSS du CP a été projeté" "ARRET du script : dit tel quel"
faute M1-bon.txt 's/^ok  pilote : seance_son=Y vss_cp=0 call_mode=1$/ok  pilote : seance_son=Y vss_cp=1 call_mode=1/' "pilote rechargé en simulation, vss_cp : attendu 0, lu 1" "M1 : vss_cp=1 en simulation : clé, attendu, lu"
faute M1-bon.txt 's/call sim #5: \(.*\) (not written)$/call #5: \1 (written)/' "rien envoyé ni écrit en simulation" "M1 : une écriture faite en simulation : écart"
faute M2-bon.txt 's/mark=00000000 nsrc0=0/mark=deadbeef nsrc0=0/' "call_diag sans appel, mark : attendu 00000000, lu deadbeef" "M2 : marque du VSS pas remise à zéro : valeur lue"
faute M2-bon.txt '0,/micro dmic1 : crête -17.9/s//micro dmic1 : crête -40.0/' "micro dmic1 : crête après la projection : attendu -18.4 dBFS ± 3, lu -40.0 dBFS" "M2 : micro bien plus faible après la projection"
faute M2-bon.txt '0,/pw-play écouteur : code 0/!{/pw-play écouteur : code 0/d}' "bip à l écouteur, avant et après : attendu 2 fois « code 0 »" "M2 : le second bip à l'écouteur manque"
faute M2-bon.txt '0,/pw-play haut-parleur : code 0/!{s/pw-play haut-parleur : code 0/pw-play haut-parleur : code 124/}' "bip au haut-parleur, avant et après" "M2 : le bip au haut-parleur échoue après la projection"
faute M3-bon.txt 's/rx=4210/rx=0/; s/rx=12/rx=0/' "voix reçue jusqu à l ABOX (rx de call_diag, quand l iPhone parle) : attendu > 0, lu 0" "M3 : rx nul : la voix reçue n'arrive pas"
faute M3-bon.txt 's/tx=3150/tx=0/; s/tx=2900/tx=0/' "voix envoyée (tx de call_diag, quand on parle au S10) : attendu > 0, lu 0" "M3 (0.6) : tx nul : la voix envoyée ne part pas"
faute M3-bon.txt 's/sfr+0044 <- 00009188 (written)/sfr+0044 <- 00009111 (written)/' "NSRC0 et NSRC1 sur UAIF0 (ROUTE_CTRL1) : attendu 0x00000088 sous le masque 0x000000ff, lu 0x00009111" "M3 (0.6) : ROUTE_CTRL1 faux : registre, attendu, lu"
faute M3-bon.txt 's/NSRC1 converters: sfr+0300 <- 00008110/NSRC1 converters: sfr+0300 <- 00008890/' "convertisseurs de la voie montante (SPUM_CTRL0) : attendu 0x00000110 sous le masque 0x00000990, lu 0x00008890" "M3 (0.6) : SPUM_CTRL0 faux"
faute M3-bon.txt 's/IN_CALL: ipc 1 ch 0 type 80 (0x2 0 0) (sent, 0)/IN_CALL: ipc 1 ch 0 type 80 (0x2 0 0) (sent, -110)/' "message au DSP : attendu « (sent, 0) »" "M3 : un message refusé par le DSP"
faute M3-bon.txt 's/WDMA1_EN=On (set, 0)/WDMA1_EN=On (set, -22)/' "contrôle du DSP : attendu « (set, 0) »" "M3 (0.6) : un contrôle du DSP refusé"
faute M3-bon.txt 's/^ok  appel fini (call=idle)$/ok  appel fini (call=idle)\nzmodemd: modem perdu : canal ferme/' "le CP tient l appel : attendu aucune ligne" "M3 : le CP tombe pendant l'appel"
faute M3-bon.txt '/tx: sources as found/d' "à la fin : sources rendues comme trouvées" "M3 (0.6) : routes pas rendues à la fin"
# 2026-12-15, M3 simple : réponses de x13alx et état des amplis dans call_diag
# (fabriquée depuis M3-bon : un état « écouteur », un « haut-parleur »)
sed -e '0,/^call_diag : call=1 /s/^\(call_diag : call=1 .*\)$/\1 amp_bot=0 amp_rcv=1p/' \
    -e '0,/^call_diag : call=1 .*vi2=[0-9-]*$/s/^\(call_diag : call=1 .*vi2=[0-9-]*\)$/\1 amp_bot=1p amp_rcv=0/' \
    -e 's/^ok  appel décroché (call=active)$/&\nZALERTE_ ETAT 1 SUR 5 : ECOUTEUR. X\nreponse Q1 : O (attendu O) : A\nreponse Q2 : O (attendu O) : B\nreponse Q3 : O (attendu O) : C\nreponse Q4 : O (attendu O) : D\nreponse Q5 : O (attendu O) : E\nreponse Q6 : O (attendu -) : F\nreponse Q7 : N (attendu N) : G/' \
    "$E/M3-bon.txt" > "$T/M3s.txt"
juge "$T/M3s.txt"; r=$?
[ "$r" = 0 ] && grep -q ': conforme$' "$T/sortie" && [ "$(grep -c 'amp_rcv=1p\|amp_bot=1p' "$T/M3s.txt")" = 2 ] &&
	pass "M3 simple bonne (7 réponses attendues, écouteur puis haut-parleur par leur protection) : conforme" || { fail "M3 simple bonne"; cat "$T/sortie"; }
faute_m3s() {	# comme faute, sur la M3 simple fabriquée
	sed "$1" "$T/M3s.txt" > "$T/faux.txt"; juge "$T/faux.txt"; r=$?
	if [ "$r" = 1 ] && grep -qF -- "$2" "$T/sortie"; then pass "$3"; else fail "$3"; sed 's/^/    /' "$T/sortie"; fi
}
faute_m3s 's/^reponse Q2 : O (attendu O) : B$/ECART reponse Q2 : N (attendu O) : B/' "ce que x13alx a entendu : attendu la réponse attendue, lu Q2 : N (attendu O) : B" "M3 simple : une réponse inattendue de x13alx est un écart, dit tel quel"
faute_m3s '/^reponse Q5 /d' "réponse de x13alx à Q5" "M3 simple : une réponse manquante est un écart"
faute_m3s 's/amp_rcv=1p/amp_rcv=0/' "écouteur joué par sa protection pendant l appel : attendu une ligne « amp_rcv=1p », lu aucune" "M3 : l'écouteur jamais allumé (défaut de M3 du 15 décembre) : écart"
faute M4-bon.txt 's/gain +10.0 dB)/gain +6.0 dB)/' "micros de l appel 3 : attendu gain +10.0 dB, lu" "M4 : gain du troisième appel faux"
faute M4-bon.txt '/^ok  appel 2 : micros rendus/d' "appel 2 : micros rendus" "M4 : micros pas rendus après un appel"
# 2 bis. la forme du lanceur du shell 1 (releves/pilote/) : chaque ligne précédée de l'heure
sed 's/^/14:16:49 /' "$E/M1-bon.txt" > "$T/pilote-m1.txt"
juge "$T/pilote-m1.txt"; [ $? = 0 ] && grep -q ': M1 : conforme$' "$T/sortie" && pass "sortie du lanceur pilote (heure devant chaque ligne) : lue, conforme" || { fail "forme du lanceur"; cat "$T/sortie"; }
sed 's/^/14:16:07 /; s/^14:16:07 ok  pilote : seance_son=Y vss_cp=0 call_mode=1$/14:16:07 ARRET batterie ? % (30 % au moins)/' "$E/M1-bon.txt" > "$T/pilote-arret.txt"
juge "$T/pilote-arret.txt"; [ $? = 1 ] && grep -q "arrêt du script : attendu aucun, lu batterie ? % (30 % au moins)" "$T/sortie" && pass "sortie du lanceur avec un ARRET : l'arrêt dit tel quel" || { fail "ARRET préfixé"; cat "$T/sortie"; }

# 3. pas une sortie de séance, fichier absent, deux fichiers dont un faux
printf 'bonjour\n' > "$T/autre.txt"
juge "$T/autre.txt"; [ $? = 1 ] && grep -q "pas une sortie de séance" "$T/sortie" && pass "un fichier qui n'est pas une sortie de séance : dit" || fail "fichier étranger"
juge "$T/absent.txt"; [ $? = 1 ] && grep -q "illisible" "$T/sortie" && pass "fichier absent : illisible, compté" || fail "fichier absent"
sed 's/^FIN_SEANCE_SON$//' "$E/M2-bon.txt" > "$T/faux2.txt"
juge "$E/M1-bon.txt" "$T/faux2.txt"; [ $? = 1 ] && grep -q 'M1-bon.txt : M1 : conforme' "$T/sortie" && pass "deux sorties, une fausse : code 1 (une marche non conforme), l'autre dite conforme" || fail "deux sorties"
python3 -I "$J" > /dev/null 2>&1; [ $? = 255 ] && pass "sans fichier : usage, code 255" || fail "usage"
! grep -qE '(^|[^.])open\([^)]*["'"'"'][wa]|subprocess|socket|urllib' "$J" && pass "le juge n'écrit rien, ne lance rien, n'envoie rien" || fail "le juge écrit ou lance quelque chose"
echo "== $OK OK, $KO KO"
[ "$KO" = 0 ]

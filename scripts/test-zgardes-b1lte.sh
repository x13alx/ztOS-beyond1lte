#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-06, ztOS 0.5 (branche systeme-05)
#
# test-zgardes-b1lte.sh : la garde commune zgarde-b1lte (seuils de la coupure
# d'alimentation, compte des échecs) et zgardes-b1lte (avertir : une
# notification par garde retenue, dans une vraie FIFO lue par un faux
# ztMETRO ; « Charging stopped » de zchg, une fois par arrêt ; reprise :
# seuls « bloque » et « echecs » retirés), dans des
# dossiers temporaires. Rien sur le téléphone, aucun root. Les gardes
# elles-mêmes : test-zgpu-b1lte.sh, test-zwlan-b1lte.sh, test-zson-b1lte.sh ;
# leur branchement : test-controles-couche-b1lte.sh (controle_gardes).
#   bash scripts/test-zgardes-b1lte.sh
set -u
cd "$(dirname "$0")/.." || exit 1
D=$PWD/devices/samsung-beyond1lte/overlay
LIB=$D/usr/local/lib/ztos/zgarde-b1lte
ZGS=$D/usr/local/sbin/zgardes-b1lte
[ -f "$LIB" ] && [ -f "$ZGS" ] || { echo "zgarde-b1lte ou zgardes-b1lte introuvable" >&2; exit 1; }
T=$(mktemp -d)
LECTEUR=
fin_lecteur() {	# la boucle ET son cat (bloqué sur la FIFO)
	[ -n "$LECTEUR" ] || return 0
	kill -STOP "$LECTEUR" 2>/dev/null
	pkill -P "$LECTEUR" 2>/dev/null
	kill "$LECTEUR" 2>/dev/null; kill -CONT "$LECTEUR" 2>/dev/null
	wait "$LECTEUR" 2>/dev/null
	LECTEUR=
}
trap 'fin_lecteur; rm -rf "${T:?}"' EXIT
ok=0 ko=0
pass() { echo "OK  $*"; ok=$((ok + 1)); }
fail() { echo "KO  $*"; ko=$((ko + 1)); }

echo "--- zgarde-b1lte : la coupure d'alimentation (a) et les deux échecs (b)"
lib() {	# lib COMMANDE… : la bibliothèque chargée, puis la commande ; sync et kmsg neutres
	ZGARDE_SYNC=true ZGARDE_KMSG=$T/kmsg bash -c '. "$1"; shift; "$@"' _ "$LIB" "$@"
}
m=$T/m; mkdir -p "$m"
marque() { printf '2026-12-05 10:00:00\n%s\n' "$1" > "$m/en-cours"; }
for c in "oui:batterie capacity=0 online=0 voltage_now=3300000" "oui:batterie capacity=10 online=1 voltage_now=3800000" \
		"non:batterie capacity=11 online=0 voltage_now=3800000" "oui:batterie capacity=60 online=0 voltage_now=3400000" \
		"non:batterie capacity=60 online=0 voltage_now=3400001" "non:batterie capacity=60 online=0 voltage_now=0" \
		"non:batterie capacity=60 online=? voltage_now=?" "oui:batterie capacity=5 online=? voltage_now=?" \
		"non:batterie inconnue" "non:"; do
	marque "${c#*:}"
	if lib zgarde_alim "$m/en-cours"; then r=oui; else r=non; fi
	[ "$r" = "${c%%:*}" ] && pass "zgarde_alim « ${c#*:} » : $r" || fail "zgarde_alim « ${c#*:} » : $r"
done
echo "2026-12-05 10:00:00" > "$m/en-cours"
lib zgarde_alim "$m/en-cours" && fail "marque d'avant la 0.5 (date seule) : coupure" || pass "marque d'avant la 0.5 (date seule) : pas une coupure (compté)"
e=$T/e; mkdir -p "$e"; echo "2026-12-05 10:00:00" > "$e/en-cours"
[ "$(lib zgarde_echec "$e" "raison x")" = essai ] && [ "$(cat "$e/echecs")" = 1 ] && [ ! -e "$e/en-cours" ] && [ ! -e "$e/bloque" ] &&
	pass "1er échec : essai, echecs 1, marque retirée" || fail "1er échec : $(ls "$e")"
echo "2026-12-06 08:00:00" > "$e/en-cours"
[ "$(lib zgarde_echec "$e" "raison y")" = bloque ] && [ ! -e "$e/echecs" ] && [ ! -e "$e/en-cours" ] &&
	[ "$(cat "$e/bloque")" = "2026-12-06 08:00:00 ; raison y ; 2 échecs de suite" ] &&
	pass "2e échec de suite : bloque (date du démarrage raté, raison, compte), echecs retiré" || fail "2e échec : $(cat "$e/bloque" 2>/dev/null)"
rm -f "$e/bloque"; echo 1 > "$e/echecs"; lib zgarde_leve "$e"
[ ! -e "$e/echecs" ] && pass "garde levée : le compte remis à zéro" || fail "levée : $(ls "$e")"
echo x > "$e/echecs"; echo "2026-12-06 09:00:00" > "$e/en-cours"
[ "$(lib zgarde_echec "$e" r)" = essai ] && pass "compte illisible : repart de 0 (1er échec)" || fail "compte illisible"
rm -f "$e"/*; marque "batterie capacity=2 online=0 voltage_now=3200000"; cp "$m/en-cours" "$e/en-cours"; echo 1 > "$e/echecs"
[ "$(lib zgarde_reste "$e" r)" = alim ] && [ "$(cat "$e/echecs")" = 1 ] && grep -q capacity=2 "$e/coupure" && [ ! -e "$e/en-cours" ] &&
	pass "zgarde_reste, batterie à 2 % : alim, compte inchangé, marque gardée dans « coupure »" || fail "reste alim : $(ls "$e")"
# la batterie de la marque : /run/zbatt récent, sinon « batterie inconnue » (attente bornée)
b=$T/zbatt; mkdir -p "$b"; echo 42 > "$b/capacity"; echo 1 > "$b/online"; echo 3876000 > "$b/voltage_now"
[ "$(ZGARDE_BATT=$b lib zgarde_batt)" = "batterie capacity=42 online=1 voltage_now=3876000" ] && pass "zgarde_batt : /run/zbatt récent" || fail "zgarde_batt"
echo abc > "$b/voltage_now"
[ "$(ZGARDE_BATT=$b lib zgarde_batt)" = "batterie capacity=42 online=1 voltage_now=?" ] && pass "zgarde_batt : tension illisible : « ? »" || fail "zgarde_batt ?"
s=$SECONDS; r=$(ZGARDE_BATT=$T/nulle-part ZGARDE_ATTENTE=2 lib zgarde_batt)
[ "$r" = "batterie inconnue" ] && [ $((SECONDS - s)) -ge 2 ] && [ $((SECONDS - s)) -le 4 ] &&
	pass "zgarde_batt : /run/zbatt absent : « batterie inconnue » après l'attente bornée (2 s)" || fail "zgarde_batt absent : $r"
f=$T/f; mkdir -p "$f"
ZGARDE_BATT=$b ZGARDE_SYNC=true bash -c '. "$1"; zgarde_marque "$2"' _ "$LIB" "$f"
[ "$(wc -l < "$f/en-cours")" = 2 ] && sed -n 1p "$f/en-cours" | grep -qE '^20[0-9]{2}-[0-9]{2}-[0-9]{2} [0-9:]{8}$' &&
	pass "zgarde_marque : la date, puis la batterie" || fail "zgarde_marque : $(cat "$f/en-cours")"

echo "--- zgardes-b1lte avertir"
zgs() {	# zgs ARG : zgardes-b1lte dans des dossiers temporaires ; sortie dans $T/sortie
	ZGS_ETAT=$T/etat ZGS_RUN=$T/run ZGS_LIB=$LIB ZGS_ATTENTE=${ATT:-5} ZGARDE_CTL="$T/run/user/*/ztmetro.ctl" \
		ZGARDE_PAS=${PAS:-0.1} ZGARDE_APRES=${APRES:-0} ZGARDE_SYNC=true ZGARDE_KMSG=$T/kmsg \
		timeout 30 bash "$ZGS" "$@" > "$T/sortie" 2>&1
	echo $? > "$T/code"
}
lecteur() {	# un faux ztMETRO : lit sa FIFO dès qu'elle existe, note ce qu'il reçoit
	: > "$T/recu"
	(c=$T/run/user/1000/ztmetro.ctl
	 while :; do if [ -p "$c" ]; then cat "$c" >> "$T/recu"; else sleep 0.05; fi; done) < /dev/null > /dev/null 2>&1 &
	LECTEUR=$!
}
neuf() { rm -rf "${T:?}/run" "${T:?}/etat"; mkdir -p "$T/run" "$T/etat"; : > "$T/kmsg"; : > "$T/recu"; }
textes() {	# textes GARDE : la ligne attendue dans la file
	bash -c 'eval "$(sed -n "/^REPRISE=/p;/^titre() {/,/^}/p;/^texte() {/,/^}/p" "$1")"; echo "notify $(titre "$2")|$(texte "$2")"' _ "$ZGS" "$1"
}
neuf; zgs avertir
[ "$(cat "$T/code")" = 0 ] && grep -q "aucune garde n'a retenu son pilote" "$T/sortie" && [ ! -s "$T/recu" ] &&
	pass "aucune garde retenue : rien envoyé, code 0" || fail "aucune : $(cat "$T/sortie")"
neuf; : > "$T/run/zgpu-b1lte.bloque"; : > "$T/run/zson-b1lte.bloque"
mkdir -p "$T/run/user/1000"; mkfifo "$T/run/user/1000/ztmetro.ctl"; lecteur; zgs avertir; sleep 0.3; fin_lecteur
[ "$(cat "$T/recu")" = "$(textes zgpu-b1lte; textes zson-b1lte)" ] && [ "$(cat "$T/code")" = 0 ] &&
	[ "$(grep -c 'avertissement montré dans ztMETRO (1 session(s))' "$T/kmsg")" = 2 ] &&
	pass "GPU et son retenus : deux notifications (GPU puis son), compte rendu dans dmesg" || fail "deux : « $(cat "$T/recu") » $(cat "$T/sortie")"
neuf; : > "$T/run/zwlan-b1lte.bloque"
mkdir -p "$T/run/user/1000"; mkfifo "$T/run/user/1000/ztmetro.ctl"; lecteur; s=$SECONDS; APRES=2 zgs avertir; d=$((SECONDS - s)); sleep 0.3; fin_lecteur
[ "$(cat "$T/recu")" = "$(textes zwlan-b1lte)" ] && [ "$d" -ge 2 ] &&
	pass "Wi-Fi retenu : sa notification, ZGARDE_APRES s après la file (session laissée démarrer)" || fail "wifi : « $(cat "$T/recu") » ${d} s"
neuf; : > "$T/run/zgpu-b1lte.bloque"; : > "$T/run/zwlan-b1lte.bloque"; s=$SECONDS; ATT=5 PAS=0.2 zgs avertir; d=$((SECONDS - s))
[ "$(cat "$T/code")" = 0 ] && grep -q "avertissement non montré : aucune file de ztMETRO après 5 tour(s) (GPU not loaded)" "$T/kmsg" &&
	grep -q "avertissement non montré : aucune file de ztMETRO après 1 tour(s) (Wi-Fi not loaded)" "$T/kmsg" && [ "$d" -le 3 ] &&
	pass "pas de ztMETRO : attente bornée une seule fois, « non montré » dans dmesg, code 0" || fail "sans file : $(cat "$T/kmsg") ${d} s"
for g in zgpu-b1lte zwlan-b1lte zson-b1lte zrepos-b1lte; do
	l=$(textes "$g"); ti=${l#notify }; ti=${ti%%|*}; tx=${l#*|}
	[ "$(printf %s "$ti" | wc -c)" -le 47 ] && [ "$(printf %s "$tx" | wc -c)" -le 199 ] && grep -qF "menu, hold the curtain 3 s, then slide it down" <<<"$tx" &&
		pass "$g : titre <= 47 octets, texte <= 199, la reprise par le menu dite" || fail "$g : « $ti » « $tx »"
done

echo "--- zgardes-b1lte avertir : « Charging stopped » (/run/zchg.arret, écrit par zchg)"
arret() { printf '%s %s\n%s\n' "$1" "$2" "$3" > "$T/run/zchg.arret"; }
avec_file() { mkdir -p "$T/run/user/1000"; [ -p "$T/run/user/1000/ztmetro.ctl" ] || mkfifo "$T/run/user/1000/ztmetro.ctl"; lecteur; }
neuf; arret 1765000000-42-1 condition "sdp (Rp 3A), sante overheat"; avec_file; zgs avertir; sleep 0.3; fin_lecteur
[ "$(cat "$T/recu")" = "$(textes zchg-condition)" ] && [ "$(cat "$T/run/zchg.arret.montre")" = 1765000000-42-1 ] &&
	grep -q "charge arrêtée (condition) : sdp (Rp 3A), sante overheat" "$T/kmsg" && [ "$(cat "$T/code")" = 0 ] &&
	pass "arrêt de condition : « Charging stopped » et son texte (rebrancher), raison dans dmesg, id noté montré" || fail "condition : « $(cat "$T/recu") » $(cat "$T/kmsg")"
avec_file; zgs avertir; sleep 0.3; fin_lecteur
[ ! -s "$T/recu" ] && [ "$(cat "$T/code")" = 0 ] && pass "même arrêt, service relancé : rien de plus" || fail "doublon : « $(cat "$T/recu") »"
arret 1765000100-42-2 fin "sdp (Rp 3A), sante overheat ; arret de condition 4, apres 3 reprises"
avec_file; zgs avertir; sleep 0.3; fin_lecteur
[ "$(cat "$T/recu")" = "$(textes zchg-fin)" ] && [ "$(cat "$T/run/zchg.arret.montre")" = 1765000100-42-2 ] &&
	pass "nouvel arrêt, définitif : son texte (jusqu'au prochain démarrage)" || fail "fin : « $(cat "$T/recu") »"
neuf; : > "$T/run/zson-b1lte.bloque"; arret 1765000200-7-1 condition "ta (Rp 3A), sante good, gonflement none, froid 2"
avec_file; zgs avertir; sleep 0.3; fin_lecteur
[ "$(cat "$T/recu")" = "$(textes zson-b1lte; textes zchg-condition)" ] && pass "garde retenue et charge arrêtée : les deux, la garde d'abord" || fail "deux : « $(cat "$T/recu") »"
neuf; arret 1765000300-7-1 autre "x"; avec_file; zgs avertir; sleep 0.3; fin_lecteur
[ ! -s "$T/recu" ] && [ ! -e "$T/run/zchg.arret.montre" ] && pass "genre inconnu dans /run/zchg.arret : rien envoyé" || fail "genre inconnu : « $(cat "$T/recu") »"
for g in zchg-condition zchg-fin; do
	l=$(textes "$g"); ti=${l#notify }; ti=${ti%%|*}; tx=${l#*|}
	[ "$ti" = "Charging stopped" ] && [ "$(printf %s "$tx" | wc -c)" -le 199 ] && ! grep -q '|' <<<"$tx" &&
		pass "$g : « Charging stopped », texte <= 199 octets ($(printf %s "$tx" | wc -c))" || fail "$g : « $ti » « $tx »"
done

echo "--- zgardes-b1lte reprise"
neuf
for g in zgpu-b1lte zwlan-b1lte zson-b1lte zrepos-b1lte; do
	mkdir -p "$T/etat/$g"; echo x > "$T/etat/$g/bloque"; echo 1 > "$T/etat/$g/echecs"; echo y > "$T/etat/$g/coupure"
done
echo z > "$T/etat/zgpu-b1lte/en-cours"; mkdir -p "$T/etat/autre"; echo x > "$T/etat/autre/bloque"
zgs reprise
[ "$(cat "$T/code")" = 0 ] && [ -z "$(find "$T/etat/zgpu-b1lte" "$T/etat/zwlan-b1lte" "$T/etat/zson-b1lte" "$T/etat/zrepos-b1lte" -name bloque -o -name echecs)" ] &&
	[ -e "$T/etat/zgpu-b1lte/en-cours" ] && [ "$(find "$T/etat" -name coupure | wc -l)" = 4 ] && [ -e "$T/etat/autre/bloque" ] &&
	grep -q "reprise : 8 marque(s) retirée(s)" "$T/kmsg" &&
	pass "reprise : « bloque » et « echecs » des quatre gardes retirés ; en-cours, coupure et autres dossiers intacts" || fail "reprise : $(find "$T/etat" -type f) $(cat "$T/kmsg")"
neuf; zgs reprise
[ "$(cat "$T/code")" = 0 ] && grep -q "reprise : 0 marque(s)" "$T/kmsg" && pass "reprise sans rien à retirer (dossiers absents) : code 0" || fail "reprise vide : $(cat "$T/sortie")"
neuf; zgs; [ "$(cat "$T/code")" = 2 ] && pass "sans argument : usage, code 2" || fail "usage"
ZGS_LIB=$T/nulle-part bash "$ZGS" reprise > /dev/null 2>&1; [ $? = 1 ] && pass "bibliothèque absente : code 1, rien fait" || fail "sans bibliothèque"
grep -vE '^[[:space:]]*#' "$ZGS" "$LIB" | grep -qiE 'devmem|i2c|modprobe|rmmod|systemctl|> *"?/sys' &&
	fail "accès matériel ou systemctl dans zgardes-b1lte ou zgarde-b1lte" || pass "ni accès matériel ni systemctl (hors commentaires)"

echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]

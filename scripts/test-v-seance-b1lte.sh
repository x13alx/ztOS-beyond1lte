#!/bin/bash
# test-v-seance-b1lte : essai à vide (< 20 s) de scripts/telephone/v.sh, la
# séance du verrou de gph0 d'un bloc. Écrit pour ztOS beyond1lte par x13alx,
# avec Claude (Anthropic), 2026-12-07. Sans root, rien sur le téléphone : de
# faux pose.sh, gph.sh, veille.sh, gph-lampe.sh et defaire.sh, qui écrivent
# leur compte rendu et notent leur passage ; faux sudo et faux curl.
#
#   scripts/test-v-seance-b1lte.sh
#
# A : tout conforme : l'ordre des six scripts, l'empreinte passée à pose.sh,
#     « oui » donné aux deux scripts qui le demandent, sept comptes rendus
#     envoyés, résumé en trois lignes, code 0 ;
# B : pas de « oui » au départ, ou pas le BOOT d'essai : rien ne tourne ;
# C : ECART dans la veille, ARRET du son, compte rendu sans FIN, « n » au son
#     ou à la lampe, câble resté branché : defaire.sh, la raison, arrêt, envoi.
set -u
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
V=$SRC/scripts/telephone/v.sh
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0 ko=0
pass() { echo "OK  $*"; ok=$((ok + 1)); }
fail() { echo "KO  $*"; ko=$((ko + 1)); }
egal() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 : attendu [$2], obtenu [$3]"; fi; }
vrai() { local n=$1; shift; if "$@"; then pass "$n"; else fail "$n"; fi; }

neuf() {	# faux téléphone ; FAUTE_<script> : une ligne à écrire dans son compte rendu
	rm -rf "${T:?}/h" "${T:?}/d" "${T:?}/batt"; mkdir -p "$T/h" "$T/d" "$T/batt"
	echo "console=tty0 zboot.chg=reel zboot.veille=essai" > "$T/cmdline"
	echo Discharging > "$T/batt/status"; : > "$T/passages"; : > "$T/envois"
	for s in pose gph veille gph-lampe defaire; do
		cat > "$T/d/$s.sh" <<EOS
#!/bin/sh
echo "$s \${1-} nouveau=\${ZV_NOUVEAU-}" >> $T/passages
o=\$HOME/$s.txt
case $s in gph) echo "gph.sh \$1 date" >> \$o; [ "\$1" != avant ] || { read -r r; echo "reponse \$r" >> $T/passages; } ;; gph-lampe) : > \$o; read -r r; echo "reponse \$r" >> $T/passages ;; *) : > \$o ;; esac
[ ! -f $T/faute-$s\${1:+-\$1} ] || cat $T/faute-$s\${1:+-\$1} >> \$o
echo "ecarts : 0" >> \$o
[ -f $T/sansfin-$s ] || echo "FIN\${1:+ \$1}" >> \$o
EOS
	done
	printf '#!/bin/sh\necho "$*" >> %s/envois\nexit 0\n' "$T" > "$T/curl"; chmod +x "$T/curl"
	rm -f "$T"/faute-* "$T"/sansfin-*
}
lance() {	# lance RÉPONSES… : une par ligne, lues sur le faux terminal
	printf '%s\n' "$@" > "$T/tty"
	HOME=$T/h V_DOSSIER=$T/d V_TTY=$T/tty V_CMDLINE=$T/cmdline V_BATT=$T/batt V_ATTENTE=${ATT:-2} V_SUDO=true V_CURL=$T/curl \
		ZV_NOUVEAU=abc123 V_PC=192.0.2.1 sh "$V" > "$T/ecran" 2>&1; RC=$?
}
passes() { grep -v '^reponse' "$T/passages" | cut -d' ' -f1,2 | sed 's/ $//' | paste -sd'|'; }
# réponses d'un passage conforme : oui, Entrée, o, Entrée, Entrée, Entrée, o, Entrée, o
BON="oui||o|||||o||o"
conforme() { IFS='|' read -r -a r <<<"$BON"; lance "${r[@]}"; }

echo "--- A : tout conforme"
neuf; lance oui "" o "" "" "" o "" o
egal "A1 code 0" 0 "$RC"
egal "A2 ordre : pose, gph avant, veille, gph apres, gph-lampe, defaire" "pose|gph avant|veille|gph apres|gph-lampe|defaire" "$(passes)"
vrai "A3 empreinte passée à pose.sh" grep -qx "pose  nouveau=abc123" "$T/passages"
egal "A4 « oui » donné à gph.sh avant et à gph-lampe.sh, par le script" 2 "$(grep -c '^reponse oui$' "$T/passages")"
egal "A5 comptes rendus envoyés au PC (pose, gph, veille, gph-lampe, defaire, v)" 6 "$(grep -c 'http://192.0.2.1:8765/recu/verrou-' "$T/envois")"
vrai "A6 résumé en trois lignes" bash -c 'grep -q "^1. Son avant la veille : entendu en bas et en haut$" "$1" && grep -q "^2. Veille : reussie, 0 ecart$" "$1" && grep -q "^3. Son apres le reveil : entendu en bas et en haut ; lampe : allumee$" "$1"' _ "$T/ecran"
egal "A7 cinq arrêts avec bannière avant un geste, plus FINI" "ECOUTE|DEBRANCHE LE CABLE|VEILLE|ECOUTE|REGARDE LA LAMPE|FINI" "$(sed -n 's/^####   //p' "$T/ecran" | paste -sd'|')"
vrai "A8 v.txt terminé par FIN, retour par Odin rappelé" bash -c 'grep -qx FIN "$1/h/v.txt" && grep -q "Odin, case AP seule, ztos-0.5-root.tar" "$1/ecran"' _ "$T"

echo "--- B : rien ne tourne"
neuf; lance non
egal "B1 pas de « oui » : code 1, aucun script lancé" "1 " "$RC $(passes)"
neuf; echo "console=tty0 zboot.chg=reel" > "$T/cmdline"; lance oui
egal "B2 pas le BOOT d'essai : code 1, aucun script lancé, pas même defaire" "1 " "$RC $(passes)"
neuf; rm "$T/d/veille.sh"; lance oui
egal "B3 un script manque : code 1, aucun script lancé" "1 " "$RC $(passes)"

echo "--- C : arrêt au premier écart"
neuf; echo "ECART  Wi-Fi : « disconnected » (attendu connected)" > "$T/faute-veille"; lance oui "" o "" "" "" o "" o
egal "C1 ECART dans la veille : code 1, defaire lancé, rien après" "1 pose|gph avant|veille|defaire" "$RC $(passes)"
vrai "C1 la raison en une phrase, sous la bannière ARRET" bash -c 'grep -q "^####   ARRET$" "$1" && grep -q "^la veille : ECART  Wi-Fi : « disconnected »" "$1"' _ "$T/ecran"
vrai "C1 résumé et envoi faits quand même" bash -c 'grep -q "^2. Veille : faite, avec un ecart$" "$1/ecran" && [ "$(grep -c verrou- "$1/envois")" -ge 4 ]' _ "$T"
neuf; echo "ARRET : 1 ecart(s) : rien n'a été fait" > "$T/faute-gph-avant"; lance oui "" o
egal "C2 ARRET de gph.sh avant : defaire, arrêt" "1 pose|gph avant|defaire" "$RC $(passes)"
neuf; : > "$T/sansfin-pose"; lance oui
egal "C3 pose.txt sans FIN : defaire, arrêt" "1 pose|defaire" "$RC $(passes)"
neuf; lance oui "" n
egal "C4 « n » au son avant : defaire, arrêt avant la veille" "1 pose|gph avant|defaire" "$RC $(passes)"
vrai "C4 résumé : PAS entendu" grep -q "^1. Son avant la veille : PAS entendu$" "$T/ecran"
neuf; lance oui "" o "" "" "" o "" n
egal "C5 « n » à la lampe : code 1, defaire" "1 pose|gph avant|veille|gph apres|gph-lampe|defaire" "$RC $(passes)"
vrai "C5 résumé : lampe PAS allumee" grep -q "lampe : PAS allumee$" "$T/ecran"
neuf; echo Charging > "$T/batt/status"; ATT=2 lance oui "" o ""
egal "C6 câble resté branché : pas de veille, defaire" "1 pose|gph avant|defaire" "$RC $(passes)"
neuf; echo "ECART  gph0 CON : 0x00002022" > "$T/faute-gph-apres"; lance oui "" o "" "" "" o
egal "C7 ECART après le réveil (SPI17 perdu) : arrêt avant la lampe" "1 pose|gph avant|veille|gph apres|defaire" "$RC $(passes)"
vrai "syntaxe : sh -n v.sh" sh -n "$V"
vrai "v.sh : ni devmem, ni modprobe, ni insmod, ni systemctl (tout passe par les scripts de la séance)" bash -c '! grep -v "^[[:space:]]*#" "$1" | grep -qE "devmem|modprobe|insmod|systemctl|i2cset"' _ "$V"

echo "== test-v-seance-b1lte : $ok OK, $ko KO"
[ "$ko" = 0 ]

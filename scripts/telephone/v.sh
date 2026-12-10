#!/bin/sh
# v.sh : la séance du verrou de gph0 d'un bloc, sur le BOOT d'essai
# (zboot.veille=essai ; docs/seances/seance-gph0-051.md). Demande de x13alx du 2026-12-07 :
# trop long à taper sur le clavier du téléphone. Enchaîne, sans rien y changer,
# pose.sh, gph.sh avant, veille.sh, gph.sh apres, gph-lampe.sh et defaire.sh de
# ~/veille-essai (etape0.sh est déjà fait sur le BOOT normal). Écrit pour ztOS
# beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-07, ztOS 0.5.1.
#
#   sh ~/v          (dans le Terminal du téléphone)
#
# - un écran d'explication, puis UN « oui » qui vaut accord pour toutes les
#   écritures de la séance (pose, remise à zéro des amplis, veille, lampe) ;
# - à chaque geste de x13alx, un arrêt : une bannière, une phrase, Entrée ;
# - au premier ECART ou ARRET d'un compte rendu, ou à un « n » : defaire.sh,
#   la raison en une phrase, les comptes rendus envoyés, arrêt ;
# - à la fin : defaire.sh, les comptes rendus envoyés au PC, trois lignes.
# Compte rendu de ce script : ~/v.txt. Aucune écriture matérielle ici : tout
# passe par les scripts de ~/veille-essai.
#
# Posés quand le script est servi (jamais dans le dépôt) : @NOUVEAU@,
# l'empreinte du module du son corrigé ; @PC@, l'adresse du PC.
# Variables (essais à vide) : V_DOSSIER, V_TTY, V_CMDLINE, V_BATT, V_ATTENTE,
# V_SUDO, V_CURL.
set -u
NOUVEAU=${ZV_NOUVEAU:-@NOUVEAU@}
PC=${V_PC:-@PC@}
D=${V_DOSSIER:-$HOME/veille-essai}
TTY=${V_TTY:-/dev/tty}
CMDLINE=${V_CMDLINE:-/proc/cmdline}
BATT=${V_BATT:-/run/zbatt}
ATTENTE=${V_ATTENTE:-60}
SUDO=${V_SUDO-sudo}
CURL=${V_CURL:-curl}
OUT=$HOME/v.txt
POSE= GARDE= R_AVANT="pas fait" R_VEILLE="pas faite" R_APRES="pas fait" R_LAMPE="pas faite"

exec 3< "$TTY"
: > "$OUT"
w() { echo "$*" >> "$OUT"; }
dit() { echo "$*"; w "$*"; }
banniere() {	# banniere TITRE PHRASE
	echo
	echo "########################################"
	echo "####"
	echo "####   $1"
	echo "####"
	echo "########################################"
	echo
	echo "$2"
	w "== $1 : $2"
}
entree() { printf '\n>>> appuie sur Entree '; read -r _x <&3 || true; echo; }
question() {	# question TEXTE : 0 si « o »
	printf '\n>>> %s (o/n) : ' "$1"; read -r _r <&3 || _r=
	case $_r in o | O | oui) w "question : $1 ; reponse : oui"; return 0 ;; esac
	w "question : $1 ; reponse : « $_r »"; return 1
}
envoyer() {
	[ -n "$PC" ] && [ "$PC" != "@PC""@" ] || { dit "adresse du PC absente : comptes rendus gardes dans ~"; return; }
	n=0
	for f in etape0 pose gph veille gph-lampe defaire v; do
		[ -f "$HOME/$f.txt" ] || continue
		if $CURL -fsS --max-time 30 -T "$HOME/$f.txt" "http://$PC:8765/recu/verrou-$f.txt" >/dev/null 2>&1; then n=$((n + 1))
		else echo "  pas envoye : $f.txt (il reste dans ~)"; fi
	done
	echo "comptes rendus envoyes au PC : $n"
}
defaire() {
	[ -n "$POSE" ] || return 0
	echo "Je defais ce que la seance a pose..."
	sh "$D/defaire.sh" >/dev/null 2>&1 <&3
	w "defaire.sh : code $?, $(grep -c '^ECART' "$HOME/defaire.txt" 2>/dev/null) ecart(s)"
	POSE=
}
resume() {
	echo
	echo "1. Son avant la veille : $R_AVANT"
	echo "2. Veille : $R_VEILLE"
	echo "3. Son apres le reveil : $R_APRES ; lampe : $R_LAMPE"
	w "resume : son avant $R_AVANT ; veille $R_VEILLE ; son apres $R_APRES ; lampe $R_LAMPE"
}
fin() {	# fin CODE
	[ -z "$GARDE" ] || kill "$GARDE" 2>/dev/null
	defaire
	resume
	echo "Reste a faire : Odin, case AP seule, ztos-0.5-root.tar (retour au BOOT normal)."
	w "FIN"
	envoyer
	exit "$1"
}
echec() {	# echec RAISON : la raison en une phrase, tout est défait, arrêt
	banniere "ARRET" "$1"
	echo "La seance s'arrete ici. Rien d'autre n'est fait."
	fin 1
}
# juge FICHIER [MOTIF_DE_DEBUT] ETAPE : arrêt au premier ECART ou ARRET du
# compte rendu (depuis la dernière ligne MOTIF_DE_DEBUT, s'il est donné), ou
# s'il n'est pas terminé
juge() {
	if [ $# = 3 ]; then p=$(awk -v m="$2" 'index($0, m) == 1 { t = "" } { t = t $0 "\n" } END { printf "%s", t }' "$HOME/$1" 2>/dev/null); e=$3
	else p=$(cat "$HOME/$1" 2>/dev/null); e=$2; fi
	l=$(printf '%s\n' "$p" | grep -m1 '^ECART\|^ARRET')
	[ -z "$l" ] || echec "$e : $(printf '%s' "$l" | cut -c1-150)"
	printf '%s\n' "$p" | tail -n 1 | grep -q '^FIN' || echec "$e : compte rendu ~/$1 pas termine"
}

# --- contrôles avant tout ---
grep -qw 'zboot\.veille=essai' "$CMDLINE" ||
	{ banniere "ARRET" "Ce n'est pas le BOOT d'essai du verrou (zboot.veille=essai absent). Rien n'a ete fait."; w FIN; exit 1; }
for f in pose.sh gph.sh veille.sh gph-lampe.sh defaire.sh; do
	[ -f "$D/$f" ] || { banniere "ARRET" "Il manque $f dans $D. Rien n'a ete fait."; w FIN; exit 1; }
done
case $NOUVEAU in '@NOUVEAU''@' | '') banniere "ARRET" "Empreinte du module absente du script. Rien n'a ete fait."; w FIN; exit 1 ;; esac

# --- l'explication, et le seul « oui » ---
clear 2>/dev/null || true
cat <<'EOF'
SEANCE DU VERROU (environ 10 minutes)

Ce qu'on verifie : que le son, la veille et la lampe marchent encore
quand le pilote des broches (PERIC) est actif.

Ce que le script fait, dans l'ordre :
  1. il pose ce qu'il faut pour la veille ;
  2. il joue des sons, remet les deux amplis a zero, rejoue des sons ;
  3. il met le telephone en veille ;
  4. il rejoue un son ;
  5. il allume la lampe 3 secondes ;
  6. il defait tout et envoie les comptes rendus au PC.

Ce que tu fais : ecouter, debrancher le cable quand c'est demande,
attendre 2 minutes pendant la veille puis un appui court sur Power,
regarder la lampe. A chaque fois le script s'arrete et te le dit.

Ton « oui » ci-dessous vaut accord pour toutes les ecritures de la
seance : la pose, la remise a zero des amplis, la veille, la lampe.
EOF
printf '\n>>> Tape oui pour commencer (tout autre mot : rien n est fait) : '
read -r rep <&3 || rep=
w "accord : « $rep »"
[ "$rep" = oui ] || { echo "Pas de oui : rien n'a ete fait."; w FIN; exit 1; }

$SUDO -v <&3 || { banniere "ARRET" "sudo refuse. Rien n'a ete fait."; w FIN; exit 1; }
# sudo gardé ouvert pendant la séance (aucune autre demande de mot de passe)
( while :; do sleep 50; $SUDO -n -v 2>/dev/null || exit 0; done ) &
GARDE=$!
rm -f "$HOME/gph.txt"

# --- 1. la pose ---
echo "1/5 : je pose ce qu'il faut pour la veille..."
POSE=1
ZV_NOUVEAU=$NOUVEAU sh "$D/pose.sh" >/dev/null 2>&1 <&3
juge pose.txt "la pose"

# --- 2. le son avant ---
banniere "ECOUTE" "Des sons vont jouer pendant 1 minute : un son, un silence de 45 s (les amplis sont remis a zero), puis deux sons. Ecoute le haut-parleur du BAS et l'ecouteur du HAUT."
entree
echo "2/5 : sons en cours, ne touche a rien (1 minute)..."
echo oui | sh "$D/gph.sh" avant >/dev/null 2>&1
juge gph.txt "gph.sh avant" "le son avant la veille"
if question "Son entendu en bas ET en haut ?"; then R_AVANT="entendu en bas et en haut"
else R_AVANT="PAS entendu"; echec "le son avant la veille n'a pas ete entendu en bas et en haut"; fi

# --- 3. la veille ---
banniere "DEBRANCHE LE CABLE" "Debranche le cable USB maintenant."
entree
n=0
while [ "$(cat "$BATT/status" 2>/dev/null)" != Discharging ] && [ $n -lt "$ATTENTE" ]; do
	[ $((n % 10)) -ne 0 ] || echo "j'attends que le telephone voie le cable debranche..."
	sleep 1; n=$((n + 1))
done
[ "$(cat "$BATT/status" 2>/dev/null)" = Discharging ] || echec "le cable est encore vu branche apres $ATTENTE s"
banniere "VEILLE" "L'ecran va s'eteindre dans quelques secondes. ATTENDS 2 MINUTES, puis fais UN APPUI COURT sur Power. Apres le reveil, attends : le script continue seul (1 a 2 minutes)."
entree
echo "3/5 : veille..."
sh "$D/veille.sh" >/dev/null 2>&1 <&3
R_VEILLE="faite, avec un ecart"
juge veille.txt "la veille"
R_VEILLE="reussie, 0 ecart"

# --- 4. le son après ---
banniere "ECOUTE" "Un son va jouer. Ecoute le BAS et le HAUT."
entree
echo "4/5 : son..."
sh "$D/gph.sh" apres >/dev/null 2>&1 <&3
juge gph.txt "gph.sh apres" "le son apres le reveil"
if question "Son entendu en bas ET en haut ?"; then R_APRES="entendu en bas et en haut"
else R_APRES="PAS entendu"; echec "le son apres le reveil n'a pas ete entendu en bas et en haut"; fi

# --- 5. la lampe ---
banniere "REGARDE LA LAMPE" "Pose le telephone ecran contre la table, flash vers le plafond. La lampe va s'allumer 3 secondes, dans 10 secondes environ."
entree
echo "5/5 : lampe..."
echo oui | sh "$D/gph-lampe.sh" >/dev/null 2>&1
R_LAMPE="faite, avec un ecart"
juge gph-lampe.txt "la lampe"
if question "Lampe allumee 3 secondes, puis eteinte ?"; then R_LAMPE="allumee"
else R_LAMPE="PAS allumee"; echec "la lampe ne s'est pas allumee"; fi

banniere "FINI" "Tout est conforme. Je defais et j'envoie les comptes rendus."
fin 0

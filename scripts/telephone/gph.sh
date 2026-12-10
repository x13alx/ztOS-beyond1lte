#!/bin/sh
# gph.sh : sur le BOOT d'essai du verrou de gph0 (PERIC=1, HUB=1, FLASH=1,
# VEILLE=essai ; docs/seances/seance-gph0-051.md), les contrôles du son par gpiolib,
# avant et après la veille. Écrit pour ztOS beyond1lte par x13alx, avec
# Claude (Anthropic), 2026-12-07, ztOS 0.5.1.
#
#   sh ~/veille-essai/gph.sh avant     avant la veille (après pose.sh)
#   sh ~/veille-essai/gph.sh apres     après veille.sh
#
# Ajoute une partie à ~/gph.txt, terminée par « FIN avant » ou « FIN apres ».
# Lecture seule (paramètres du module, journal du noyau, quatre registres de
# PERIC1 lus par devmem à deux arguments), sauf ce qui est voulu :
#   - des sons courts (les deux amplis : haut-parleur du bas et écouteur) ;
#   - en mode avant, après un « oui » : amp_rescue=1, la remise à zéro des
#     deux amplis (nRESET gph1-1/2 à 0 puis à 1, bus gph0-6/7), comme à la
#     sonde, cette fois par gpiolib. La protection se recharge ensuite
#     (30 s et plus) : le premier son qui suit peut être perdu.
# Jamais : devmem à trois arguments, veille, modprobe, rmmod.
# Attendu (releves/06-live.dts l.3236-3259 et 2943-2950, pinctrl-samsung.h
# l.61-65) : CON de gph0 = 0x....2222 pour gph0-0..3 (SPI17, fonction 2) et 0
# pour gph0-6/7 au repos (entrée) ; PUD de gph0-6/7 = 0 ; gph1-1/2 en sortie
# (1) à 1 (amplis hors remise à zéro).
# À FAIRE avant la reprise (x13alx, 2026-12-07) : la sortie n'est pas stéréo, une
# seule joue à la fois, choisie dans le bandeau de lecture. Jouer le son sur le
# haut-parleur du bas, puis sur l'écouteur, et demander à x13alx pour chacun.
set -u
R=${GPH_RACINE:-}
OUT=${GPH_SORTIE:-$HOME}/gph.txt
P=$R/sys/module/snd_zrn_abox_b1lte/parameters
DEVMEM=${GPH_DEVMEM:-sudo devmem}
DMESG=${GPH_DMESG:-sudo dmesg}
SUDO=${GPH_SUDO-sudo}
ATTENTE=${GPH_ATTENTE:-45}
MODE=${1-}
ECARTS=0
case $MODE in avant | apres) ;; *) echo "usage : gph.sh avant|apres" >&2; exit 2 ;; esac
trap 'echo "ecarts : $ECARTS" >> "$OUT"; echo "FIN $MODE" >> "$OUT"' EXIT
w() { echo "$*" >> "$OUT"; }
ok() { w "ok     $*"; }
ko() { w "ECART  $*"; ECARTS=$((ECARTS + 1)); }
chk() { case "$2" in $3) ok "$1 : $2" ;; *) ko "$1 : « $2 » (attendu $3)" ;; esac; }
arret() { w "ARRET : $*"; exit 1; }
par() { cat "$P/$1" 2>/dev/null || echo absent; }
masque() {	# masque LIBELLÉ ADRESSE MASQUE ATTENDU
	v=$($DEVMEM "$2" 32 2>/dev/null)
	case $v in 0x*) ;; *) ko "$1 : illisible ($2)"; return ;; esac
	if [ $((v & $3)) = $(($4)) ]; then ok "$1 : $v (bits $3 = $4)"; else ko "$1 : $v (bits $3 attendus à $4)"; fi
}
son() {
	[ -z "${GPH_SANS_SON-}" ] || { w "son $1 : sauté (essai à vide)"; return; }
	f=$(ls /usr/share/sounds/*/stereo/*.oga /usr/share/sounds/*/*.oga /usr/share/sounds/*/*.wav 2>/dev/null | head -n 1)
	if [ -z "$f" ]; then w "son $1 : aucun fichier dans /usr/share/sounds"; return; fi
	timeout 10 pw-play "$f"; w "son $1 : $f, code $?"
}
etat() {	# les contrôles communs
	chk "pilote de PERIC1 lie" "$([ -e "$R/sys/bus/platform/drivers/samsung-pinctrl/10830000.pinctrl" ] && echo lie || echo 'pas lie')" lie
	chk "chemin des broches du son (gph_path)" "$(par gph_path)" gpiolib
	chk "gph_direct" "$(par gph_direct)" 0
	masque "gph0 CON : SPI17 en fonction 2, bus des amplis au repos" 0x108300e0 0xff00ffff 0x00002222
	masque "gph0 PUD : bus des amplis sans tirage" 0x108300e8 0xff000000 0
	masque "gph1 CON : nRESET des amplis en sortie" 0x10830100 0x00000ff0 0x00000110
	masque "gph1 DAT : amplis hors remise a zero" 0x10830104 0x00000006 0x00000006
	J=$($DMESG)
	chk "journal : le son passe par gpiolib" "$(echo "$J" | grep -c 'gph: PERIC1 has a driver: the amps. pins through gpiolib')" 1
	chk "journal : aucune erreur des broches, du bus ni des amplis" \
		"$(echo "$J" | grep -c -E 'snd-zrn-abox-b1lte: gph: gph[01]-[0-9]+ not set up \(-?[0-9]+\)|should not be sleeping|i2c-38.*(timeout|stuck)|38-004[01].*(error|fail)')" 0
	chk "dernier montage des amplis (amp_rescue_ret)" "$(par amp_rescue_ret)" 0
	w "son : dsp_state $(par dsp_state), amp_rescues $(par amp_rescues), amps_kept $(par amps_kept)"
}

w "gph.sh $MODE $(date '+%F %T')"
$SUDO -v 2>/dev/null || arret "sudo refusé"
chk "zboot.veille" "$(grep -o 'zboot\.veille=[a-z]*' "$R/proc/cmdline")" 'zboot.veille=essai'
etat
if [ "$MODE" = avant ]; then
	[ "$ECARTS" = 0 ] || arret "$ECARTS ecart(s) : rien n'a été fait"
	son 1
	R0=$(par amp_rescues)
	printf 'Remise a zero des deux amplis par gpiolib (amp_rescue=1) ? oui/non : '
	read -r rep
	case $rep in
	oui)
		echo 1 | $SUDO tee "$P/amp_rescue" >/dev/null || ko "amp_rescue : code $?"
		chk "amp_rescues" "$(par amp_rescues)" "$((R0 + 1))"
		w "attente de $ATTENTE s : la protection des amplis se recharge"
		sleep "$ATTENTE"
		son 2
		sleep 3
		son 3
		w "== apres la remise a zero"
		etat
		;;
	*) w "REFUS : amp_rescue pas fait (reponse « $rep »)"; ko "remise a zero des amplis pas faite" ;;
	esac
	w "a noter par x13alx : son 1 et son 3 entendus en bas ET dans l'ecouteur (oui/non) ; le son 2 peut etre perdu"
	w "suite : cable debranche, sh ~/veille-essai/veille.sh"
else
	chk "veille reussie au moins une fois" "$(cat "$R/sys/power/suspend_stats/success" 2>/dev/null)" '[1-9]*'
	chk "amplis gardes pendant la veille (amps_kept)" "$(par amps_kept)" '[1-9]*'
	son 4
	w "a noter par x13alx : son 4 entendu en bas ET dans l'ecouteur (oui/non)"
	w "suite : la lampe, sh ~/veille-essai/gph-lampe.sh ; puis defaire.sh et le retour au BOOT normal"
fi

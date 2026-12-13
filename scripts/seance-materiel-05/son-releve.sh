#!/bin/bash
# son-releve.sh : les deux haut-parleurs sur ztOS 0.5.1, LECTURE SEULE.
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-10,
# branche modem-052 (écart du 2026-12-10 : l'écouteur plus fort que le
# haut-parleur du bas ; docs/etudes/son-etude.md, section 11). Accord de x13alx
# pour ces lectures, séance 5.
#
#   bash son-releve.sh        (utilisateur ordinaire, dans sa session : sudo
#                              demandé au début) -> ~/son-releve.txt
#   bash ~/z son              (seul, hors séance : le même, puis le relevé
#                              envoyé au PC, releves/seance-recue/son-releve-*.txt)
#
# Refonte du 2026-12-11 (consigne de x13alx, après la séance 6 : le son de gauche
# a joué pendant que le texte défilait, puis un Ctrl+C a été noté CONFORME) :
#  - UNE question au départ, « Pret a lancer la serie de tests du son ? o/n » :
#    rien ne se lit ni ne joue avant le « o » ; « n » : PAS FAITE ;
#  - puis toute la série d'une traite ;
#  - à chaque question de côté : « r » rejoue le son ; Entrée seule ou « p » :
#    pause (Entrée pour reprendre, le son est alors rejoué) ;
#  - Ctrl+C arrête : « == resultat : INTERROMPU », jamais CONFORME.
#
# 1. Côté physique de chaque canal : 3 s de son à gauche seul, puis 3 s à
#    droite seul ; après chacun, la question « haut, bas ou les deux ? » (sur
#    le terminal). Attendu : gauche = haut (écouteur, 0x41), droite = bas
#    (0x40).
# 2. Pendant 3 s à 100 Hz, puis 3 s à 1 kHz (les deux canaux) : la protection
#    des deux CS35L40 (dsp_diag : température, gain de surveillance, réduction,
#    compteurs) et les registres de volume (0x6000), de gain (0x6c04) et de
#    boost (0x2018) de chaque ampli.
#
# Volume modéré : un sinus à -20 dBFS (amplitude 0,1), joué par pw-play vers
# « Haut-parleurs » (zrn-speakers) sans changer la sortie par défaut ni aucun
# volume ; au-dessus, le plafond du pilote (vol_max) reste en place.
#
# N'écrit RIEN dans l'ampli, le DSP ou le pilote : aucun paramètre du module,
# aucun contrôle ALSA, aucun réglage de PipeWire. Seules lectures : les
# paramètres du module (/sys/module), amixer cget, wpctl et pactl en lecture,
# le journal du noyau, et le fichier « registers » du regmap de chaque ampli
# (debugfs, lu jusqu'au registre cherché seulement). Ces registres-là sont
# servis par le cache du regmap : c'est la dernière valeur écrite par le
# pilote, pas une relecture du composant. Les sons sont fabriqués dans un
# dossier temporaire, effacé à la fin. Aucun identifiant n'est lu ni écrit.
#
# Le résultat est « CONFORME » seulement si le relevé est allé au bout (FINI=1,
# dernière ligne) : il ne juge pas le son. Les lignes « CONSTAT » résument ;
# « ARRET » seulement si une lecture prévue n'a pas pu se faire (ou si
# « Écouteur » est la sortie choisie : le bas est alors éteint, rien ne serait
# comparable) ; « INTERROMPU » sur Ctrl+C, Terminal fermé ou sortie avant la
# fin ; « PAS FAITE » (et une ligne REFUS) si x13alx répond « n » au départ. Le
# fichier finit TOUJOURS par FIN.
#
# Variables d'ESSAI (scripts/test-son-releve-b1lte.sh) : SON_P (paramètres du
# module), SON_DBG (racine du regmap dans debugfs), SON_TTY (les réponses),
# SON_INVITE (où la question est affichée), SON_SORTIE, SON_DUREE (secondes par son).

P=${SON_P:-/sys/module/snd_zrn_abox_b1lte/parameters}
DBG=${SON_DBG:-/sys/kernel/debug/regmap}
TTY=${SON_TTY:-/dev/tty}
INVITE=${SON_INVITE:-/dev/tty}
SORTIE=${SON_SORTIE:-$HOME/son-releve.txt}
DUREE=${SON_DUREE:-3}
PUITS=zrn-speakers
ARRETS=0

sudo -v || { echo "sudo refusé : rien n'est fait" >&2; exit 2; }
T=$(mktemp -d "${TMPDIR:-/tmp}/son-releve.XXXXXX") || exit 2
exec 3<"$TTY" || exit 2
# le tee dans sa propre session (setsid) : ni Ctrl+C ni la fermeture du
# Terminal ne l'atteignent, le résultat arrive toujours au fichier (un trap ''
# dans la substitution ne tient pas à l'exec : vérifié le 2026-12-11)
exec > >(exec setsid tee "$SORTIE") 2>&1

FINI=0 SIGNAL='' PASFAIT=0
fin() {
	local rc=$? r
	rm -rf --one-file-system "${T:?}"
	if [ -n "$SIGNAL" ]; then echo "interrompu : signal $SIGNAL"; r=INTERROMPU
	elif [ "$PASFAIT" = 1 ]; then r="PAS FAITE"
	elif [ "$ARRETS" != 0 ]; then r=ARRET
	elif [ "$FINI" = 1 ]; then r=CONFORME
	else echo "interrompu : sortie avant la fin (code $rc)"; r=INTERROMPU; fi
	echo "== resultat : $r"
	echo FIN
	sync
}
trap fin EXIT
trap 'SIGNAL=INT; exit 130' INT
trap 'SIGNAL=TERM; exit 143' TERM
trap 'SIGNAL=HUP; exit 129' HUP
section() { echo; echo "== $*"; }
constat() { echo "CONSTAT $*"; }
arret() { echo "ARRET $*"; ARRETS=1; }
param() { cat "$P/$1" 2>&1; }
lance() { if command -v "$1" >/dev/null 2>&1; then timeout 10 "$@" 2>&1; else echo "($1 absent de l'image)"; fi; }

# son FICHIER FRÉQUENCE CANAUX : 48 kHz, 16 bits, stéréo, DUREE s, -20 dBFS ;
# CANAUX g, d ou gd
son() {
	python3 -I - "$1" "$2" "$3" "$DUREE" <<'EOF'
import math, struct, sys, wave
f, hz, ch, s = sys.argv[1], float(sys.argv[2]), sys.argv[3], float(sys.argv[4])
n = int(48000 * s)
with wave.open(f, 'wb') as w:
    w.setnchannels(2); w.setsampwidth(2); w.setframerate(48000)
    b = bytearray()
    for i in range(n):
        # 10 ms de montée et de descente : pas de claquement
        e = min(1.0, i / 480, (n - 1 - i) / 480)
        v = int(3277 * e * math.sin(2 * math.pi * hz * i / 48000))
        b += struct.pack('<hh', v if 'g' in ch else 0, v if 'd' in ch else 0)
    w.writeframes(bytes(b))
EOF
}
joue() { pw-play --target "$PUITS" "$1" 2>&1; }

# le regmap d'un ampli (adresse 0040 ou 0041) dans debugfs
regdir() { sudo sh -c "ls -d '$DBG'/*-$1* 2>/dev/null" | head -n 1; }
# reg DOSSIER REGISTRE (hexadécimal, minuscules, sans 0 en tête) : la valeur, ou rien
reg() {
	sudo awk -v a="$2" '
	function apres(x, y) { return length(x) != length(y) ? length(x) > length(y) : x > y }
	{ r = $1; sub(/:$/, "", r); sub(/^0+/, "", r); r = tolower(r)
	  if (r == a) { print $2; exit }
	  if (apres(r, a)) exit }' "$1/registers" 2>/dev/null
}
db() { awk -v v="$1" 'BEGIN { printf "%.3f dB", v / 8 }'; }
registres() {	# registres NOM ADRESSE
	local d v g f b
	d=$(regdir "$2")
	if [ -z "$d" ]; then arret "$1 : regmap absent de debugfs ($DBG)"; return; fi
	v=$(reg "$d" 6000)
	if [ -n "$v" ]; then
		f=$(( (0x$v >> 3) & 0x7ff )); [ $f -lt 1024 ] || f=$((f - 2048))
		echo "$1 AMP_DIG_VOL_CTRL 0x6000 = 0x$v : volume numerique $f ($(db $f))"
	else arret "$1 : 0x6000 illisible"; fi
	v=$(reg "$d" 6c04)
	if [ -n "$v" ]; then g=$(( (0x$v >> 5) & 0x1f )); echo "$1 AMP_GAIN_CTRL 0x6c04 = 0x$v : AMP PCM Gain $g"
	else arret "$1 : 0x6c04 illisible"; fi
	v=$(reg "$d" 2018)
	if [ -n "$v" ]; then b=$(( (0x$v >> 4) & 3 )); echo "$1 PWR_CTRL2 0x2018 = 0x$v : boost BST_EN $b ($([ $b = 0 ] && echo coupe || echo actif)), ampli $(( 0x$v & 1 ))"
	else arret "$1 : 0x2018 illisible"; fi
}
# diag : dsp_diag en une ligne par ampli, la température en °C (valeur / 16384)
diag() {
	local l
	l=$(param dsp_diag)
	echo "dsp_diag : $l"
	tr '|' '\n' <<<"$l" | while read -r a r; do
		t=$(grep -o ' temp=[0-9]*' <<<" $r" | cut -d= -f2)
		[ -n "$t" ] || continue
		echo "  ${a%:} : temperature $(awk -v v="$t" 'BEGIN { printf "%.1f", v / 16384 }') C ; $(grep -oE '(gain|reduce|overtemp|overexc|mute|state)=[^ ]*' <<<"$r" | tr '\n' ' ')"
	done
}
# question NOM FICHIER : « haut, bas ou les deux ? » après le son FICHIER ;
# « r » le rejoue ; Entrée seule ou « p » : pause, puis le son rejoué ; une
# réponse qui ne va pas : reposée. Sur la sortie : la réponse seulement.
question() {
	local r
	while :; do
		printf '%s : haut, bas ou les deux ? (haut / bas / deux / rien ; r = rejouer ; Entree ou p = pause) ' "$1" >> "$INVITE"
		read -r r <&3 || { echo "sans reponse"; return; }
		case $r in
		haut | bas | rien) echo "$r"; return ;;
		deux | les-deux | "les deux") echo les-deux; return ;;
		r) echo "$1 : rejoue (r)" >&2; joue "$2" >&2 || echo "NOTE pw-play $1 : le son rejoue n a pas joue" >&2 ;;
		"" | p)
			echo "$1 : pause" >&2
			printf '%s' "PAUSE : Entree pour reprendre (le son sera rejoue) " >> "$INVITE"
			read -r _ <&3 || { echo "sans reponse"; return; }
			echo "$1 : reprise, rejoue" >&2; joue "$2" >&2 || echo "NOTE pw-play $1 : le son rejoue n a pas joue" >&2 ;;
		*) echo "reponse « $r » : ni haut, ni bas, ni deux, ni rien, ni r, ni p" >&2 ;;
		esac
	done
}

# la seule question du départ : rien ne se lit ni ne joue avant le « o »
while :; do
	printf '%s' "Pret a lancer la serie de tests du son ? o/n " >> "$INVITE"
	read -r r <&3 || r=n
	case $r in
	o | O | oui) echo "x13alx : pret (o)"; break ;;
	n | N | non) echo "REFUS son-releve : pas lance (reponse « $r »)"; PASFAIT=1; exit 0 ;;
	*) echo "reponse « $r » : o ou n" ;;
	esac
done

section "son-releve.sh : $(date '+%F %T') (lecture seule)"
uname -v
grep '^VERSION=' /etc/os-release

section "module du son"
if [ ! -d "$P" ]; then arret "module snd_zrn_abox_b1lte absent : rien a relever"; exit 0; fi
for m in dry dsp_state dsp_cal_result vol_max vol_cap dsp_vol_boost gain_dual_bot gain_dual_rcv gain_handset_rcv \
	amp_mask amp_dsp dsp_run_reinit dsp_fs_errata dsp_cal_r dsp_cal_r_rcv dsp_cal_ambient graph; do
	echo "$m = $(param $m)"
done
section "controles ALSA (lecture)"
lance amixer -c ZrnAboxB1lte cget name='Speaker Playback Volume'
eo=$(lance amixer -c ZrnAboxB1lte cget name='Earpiece Only')
echo "$eo"
section "PipeWire (lecture)"
echo "sortie par defaut : $(lance pactl get-default-sink)"
echo "volume de Haut-parleurs : $(lance wpctl get-volume "$(pactl list short sinks 2>/dev/null | awk -v p=$PUITS '$2 == p { print $1 }')")"
pactl list short sinks 2>&1 | awk -v p=$PUITS '$2 == p' | grep -q . || arret "sortie $PUITS absente de PipeWire"
section "journal du noyau : gains ecrits et calibrage"
sudo journalctl -k -b --no-pager 2>/dev/null | grep -E 'snd-zrn-abox-b1lte|cs35l4' | grep -E 'AMP PCM Gain|protection running|calibrat|vol_cap|stays off' | tail -n 12
if grep -q 'values=on' <<<"$eo"; then
	arret "« Ecouteur » est la sortie choisie (Earpiece Only) : le haut-parleur du bas est eteint. Choisir « Haut-parleurs » dans le bandeau, puis relancer"
fi
[ "$ARRETS" = 0 ] || exit 0

section "1. cote physique de chaque canal ($DUREE s chacun, -20 dBFS)"
son "$T/g.wav" 440 g && son "$T/d.wav" 440 d || { arret "sons non fabriques (python3)"; exit 0; }
echo "son a GAUCHE seul (440 Hz)"; joue "$T/g.wav" || arret "pw-play gauche"
rg=$(question "gauche" "$T/g.wav")
echo "reponse gauche : $rg"
echo "son a DROITE seul (440 Hz)"; joue "$T/d.wav" || arret "pw-play droite"
rd=$(question "droite" "$T/d.wav")
echo "reponse droite : $rd"
if [ "$rg" = haut ] && [ "$rd" = bas ]; then constat "canaux : gauche en haut (ecouteur), droite en bas, comme prevu"
elif [ "$rg" = bas ] && [ "$rd" = haut ]; then constat "canaux INVERSES : gauche en bas, droite en haut (son-etude.md 11.2, point 2)"
else constat "canaux : gauche « $rg », droite « $rd » (attendu : haut, puis bas)"; fi

section "2. protection et registres pendant le son"
for hz in 100 1000; do
	son "$T/s$hz.wav" "$hz" gd || { arret "son de $hz Hz non fabrique"; continue; }
	echo
	echo "-- $hz Hz, les deux canaux, $DUREE s"
	joue "$T/s$hz.wav" > "$T/joue.txt" & j=$!
	sleep 1
	diag
	registres bas 0040
	registres ecouteur 0041
	sleep 1
	echo "(une seconde plus tard)"
	diag
	wait $j || { cat "$T/joue.txt"; arret "pw-play $hz Hz"; }
done
section "apres les sons"
diag
constat "dsp_state $(param dsp_state) ; vol_max $(param vol_max), vol_cap $(param vol_cap)"
FINI=1

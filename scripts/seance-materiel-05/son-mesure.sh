#!/bin/bash
# son-mesure.sh : l'écart de niveau entre les deux haut-parleurs, mesuré au
# sonomètre, LECTURE SEULE. Écrit pour ztOS beyond1lte par x13alx, avec
# Claude (Anthropic), 2026-12-12, branche 052-interface (point 9 des retours
# d'interface de la 0.5.1 ; docs/etudes/son-etude.md, section 11.8, « la
# mesure objective, pour x13alx »).
#
#   bash son-mesure.sh        (utilisateur ordinaire, dans sa session ;
#                              aucun sudo) -> ~/son-mesure.txt
#
# Ce que x13alx fait : un sonomètre sur un AUTRE appareil, en dB(A) ; le S10 à
# plat sur une table, écran vers le haut ; le sonomètre fixé à 30 cm au-dessus
# du milieu de l'écran, à la même distance des deux haut-parleurs, et pas
# bougé entre les mesures. Après chaque son, il tape le niveau moyen lu.
#
# Ce que fait le script, d'une traite après un « o » au départ :
#  0. 5 s de silence : le bruit de la pièce ;
#  1. trois fois de suite : 1 kHz à GAUCHE seul (l'écouteur, en haut), puis à
#     DROITE seul (le bas) ; puis un bruit rose à gauche seul, puis à droite
#     seul. DUREE s chacun (5 par défaut), à -20 dBFS au plus.
#  Après chaque son : « niveau lu en dB(A) ? » (un nombre, la virgule ou le
#  point ; « r » rejoue le son ; Entrée seule ou « p » : pause, puis le son
#  rejoué).
#  À la fin, pour chaque son : la moyenne à gauche, à droite, et l'écart
#  gauche moins droite en dB. Un écart positif : l'écouteur plus fort.
#  « CONSTAT noye » si un niveau n'est pas d'au moins 10 dB au-dessus du bruit
#  de la pièce (la mesure ne vaut alors rien : monter le volume du système
#  dans le bandeau, puis refaire).
#
# Joué par pw-play vers « Haut-parleurs » (zrn-speakers), sans changer la
# sortie par défaut ni aucun volume ; le plafond du pilote (vol_max) reste en
# place. N'écrit RIEN : aucun paramètre du module, aucun contrôle ALSA, aucun
# réglage de PipeWire, aucun registre. Lectures : les paramètres du module
# (/sys/module), amixer cget, pactl et wpctl en lecture. Si « Écouteur » est la
# sortie choisie (Earpiece Only à on), le bas est éteint : ARRET avant tout son.
# Les sons sont fabriqués dans un dossier temporaire, effacé à la fin.
#
# Résultat : « CONFORME » seulement si la série est allée au bout (FINI=1,
# dernière ligne) ; il ne juge pas le son. « ARRET » si une lecture prévue n'a
# pas pu se faire ; « INTERROMPU » sur Ctrl+C, Terminal fermé ou sortie avant
# la fin ; « PAS FAITE » si x13alx répond « n » au départ. Toujours FIN à la fin.
#
# Variables d'ESSAI (scripts/test-son-mesure-b1lte.sh) : SON_P, SON_TTY,
# SON_INVITE, SON_SORTIE, SON_DUREE, comme son-releve.sh.

P=${SON_P:-/sys/module/snd_zrn_abox_b1lte/parameters}
TTY=${SON_TTY:-/dev/tty}
INVITE=${SON_INVITE:-/dev/tty}
SORTIE=${SON_SORTIE:-$HOME/son-mesure.txt}
DUREE=${SON_DUREE:-5}
PUITS=zrn-speakers
TOURS=3
ARRETS=0

T=$(mktemp -d "${TMPDIR:-/tmp}/son-mesure.XXXXXX") || exit 2
exec 3<"$TTY" || exit 2
# le tee dans sa propre session : ni Ctrl+C ni la fermeture du Terminal ne
# l'atteignent, le résultat arrive toujours au fichier (comme son-releve.sh)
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
lance() { if command -v "$1" >/dev/null 2>&1; then timeout 10 "$@" 2>&1; else echo "($1 absent de l'image)"; fi; }
joue() { pw-play --target "$PUITS" "$1" 2>&1; }

# fabrique FICHIER SORTE CANAUX : 48 kHz, 16 bits, stéréo, DUREE s ; SORTE
# 1000 (un sinus) ou rose (bruit rose, filtre de Paul Kellet, graine fixe) ;
# crête à -20 dBFS (3277) pour les deux ; CANAUX g, d ou rien (le silence)
fabrique() {
	python3 -I - "$1" "$2" "$3" "$DUREE" <<'EOF'
import math, random, struct, sys, wave
f, sorte, ch, s = sys.argv[1], sys.argv[2], sys.argv[3], float(sys.argv[4])
n = int(48000 * s)
if sorte == 'rose':
    r = random.Random(12)
    b0 = b1 = b2 = b3 = b4 = b5 = b6 = 0.0
    x = []
    for i in range(n):
        w = r.uniform(-1, 1)
        b0 = 0.99886 * b0 + w * 0.0555179; b1 = 0.99332 * b1 + w * 0.0750759
        b2 = 0.96900 * b2 + w * 0.1538520; b3 = 0.86650 * b3 + w * 0.3104856
        b4 = 0.55000 * b4 + w * 0.5329522; b5 = -0.7616 * b5 - w * 0.0168980
        x.append(b0 + b1 + b2 + b3 + b4 + b5 + b6 + w * 0.5362); b6 = w * 0.115926
    k = 1.0 / max(abs(v) for v in x)
else:
    x = [math.sin(2 * math.pi * float(sorte) * i / 48000) for i in range(n)]
    k = 1.0
with wave.open(f, 'wb') as w:
    w.setnchannels(2); w.setsampwidth(2); w.setframerate(48000)
    b = bytearray()
    for i in range(n):
        e = min(1.0, i / 480, (n - 1 - i) / 480)	# 10 ms de montée et de descente
        v = max(-3277, min(3277, int(3277 * e * k * x[i])))
        b += struct.pack('<hh', v if 'g' in ch else 0, v if 'd' in ch else 0)
    w.writeframes(bytes(b))
EOF
}

# niveau NOM FICHIER : le niveau lu, tapé par x13alx (« 62,5 » donne 62.5) ;
# « r » rejoue ; Entrée seule ou « p » : pause, puis le son rejoué
niveau() {
	local r
	while :; do
		printf '%s : niveau lu en dB(A) ? (un nombre ; r = rejouer ; Entree ou p = pause) ' "$1" >> "$INVITE"
		read -r r <&3 || { echo "$1 : plus de reponse" >&2; echo "?"; return; }
		r=${r//,/.}
		case $r in
		r | R) echo "$1 : rejoue (r)" >&2; [ -z "$2" ] || joue "$2" >&2 || echo "NOTE pw-play $1 : pas joue" >&2 ;;
		'' | p | P)
			echo "$1 : pause" >&2
			printf '%s' "PAUSE : Entree pour reprendre " >> "$INVITE"
			read -r _ <&3
			echo "$1 : reprise" >&2; [ -z "$2" ] || joue "$2" >&2 || echo "NOTE pw-play $1 : pas joue" >&2 ;;
		*)
			if [[ $r =~ ^[0-9]{1,3}(\.[0-9]{1,2})?$ ]] && awk -v v="$r" 'BEGIN { exit !(v >= 10 && v <= 140) }'; then
				echo "$r"; return
			fi
			echo "$1 : reponse « $r » : un nombre de dB(A), entre 10 et 140" >&2 ;;
		esac
	done
}

# la seule question du départ : rien ne se lit ni ne joue avant le « o »
while :; do
	printf '%s' "Sonometre en place (30 cm au-dessus du milieu de l'ecran) : lancer la mesure ? o/n " >> "$INVITE"
	read -r r <&3 || r=n
	case $r in
	o | O | oui) echo "x13alx : pret (o)"; break ;;
	n | N | non) echo "REFUS son-mesure : pas lance (reponse « $r »)"; PASFAIT=1; exit 0 ;;
	*) echo "reponse « $r » : o ou n" ;;
	esac
done

section "son-mesure.sh : $(date '+%F %T') (lecture seule, sonometre)"
uname -v
grep '^VERSION=' /etc/os-release

section "etat du son (lecture)"
if [ ! -d "$P" ]; then arret "module snd_zrn_abox_b1lte absent : rien a mesurer"; exit 0; fi
for m in vol_max vol_cap dsp_vol_boost gain_dual_bot gain_dual_rcv amp_mask amp_dsp dsp_state; do
	echo "$m = $(cat "$P/$m" 2>&1)"
done
lance amixer -c ZrnAboxB1lte cget name='Speaker Playback Volume'
eo=$(lance amixer -c ZrnAboxB1lte cget name='Earpiece Only')
echo "$eo"
echo "sortie par defaut : $(lance pactl get-default-sink)"
echo "volume de Haut-parleurs : $(lance wpctl get-volume "$(pactl list short sinks 2>/dev/null | awk -v p=$PUITS '$2 == p { print $1 }')")"
pactl list short sinks 2>&1 | awk -v p=$PUITS '$2 == p' | grep -q . || arret "sortie $PUITS absente de PipeWire"
if grep -q 'values=on' <<<"$eo"; then
	arret "« Ecouteur » est la sortie choisie (Earpiece Only) : le haut-parleur du bas est eteint. Choisir « Haut-parleurs » dans le bandeau, puis relancer"
fi
[ "$ARRETS" = 0 ] || exit 0

for s in "1000 g" "1000 d" "rose g" "rose d"; do
	set -- $s
	fabrique "$T/$1-$2.wav" "$1" "$2" || { arret "sons non fabriques (python3)"; exit 0; }
done

section "0. bruit de la piece ($DUREE s de silence)"
sleep "$DUREE"
bruit=$(niveau "bruit")
echo "bruit de la piece : $bruit dB(A)"

section "1. $TOURS tours : 1 kHz puis bruit rose, gauche seul puis droite seul ($DUREE s, -20 dBFS au plus)"
: > "$T/niveaux"
for ((t = 1; t <= TOURS; t++)); do
	for s in "1000 g gauche" "1000 d droite" "rose g gauche" "rose d droite"; do
		set -- $s
		nom="tour $t, $( [ "$1" = rose ] && echo "bruit rose" || echo "1 kHz" ), $3"
		echo "son : $nom"
		joue "$T/$1-$2.wav" || arret "pw-play $nom"
		v=$(niveau "$nom" "$T/$1-$2.wav")
		echo "niveau $nom : $v dB(A)"
		echo "$1 $2 $v" >> "$T/niveaux"
	done
done

section "2. moyennes et ecart (gauche = ecouteur, en haut ; droite = bas)"
for sorte in 1000 rose; do
	nom=$([ "$sorte" = rose ] && echo "bruit rose" || echo "1 kHz")
	awk -v s="$sorte" -v nom="$nom" -v bruit="$bruit" '
		$1 == s && $3 != "?" { n[$2]++; m[$2] += $3; if ($3 - bruit < 10) noye = 1 }
		$1 == s && $3 == "?" { manque = 1 }
		END {
			if (manque || !n["g"] || !n["d"]) { printf "ARRET %s : niveaux manquants\n", nom; exit }
			g = m["g"] / n["g"]; d = m["d"] / n["d"]
			printf "%s : gauche %.1f dB(A), droite %.1f dB(A) (moyennes de %d et %d)\n", nom, g, d, n["g"], n["d"]
			e = g - d; sens = (e > 0) ? "l ecouteur plus fort" : ((e < 0) ? "le bas plus fort" : "egaux")
			printf "CONSTAT %s : ecart gauche - droite %+.1f dB (%s)\n", nom, e, sens
			if (bruit != "?" && noye) printf "CONSTAT noye %s : un niveau a moins de 10 dB au-dessus du bruit (%s dB(A)) : monter le volume du systeme, puis refaire\n", nom, bruit
		}' "$T/niveaux"
done | tee "$T/bilan"
grep -q '^ARRET' "$T/bilan" && ARRETS=1
FINI=1

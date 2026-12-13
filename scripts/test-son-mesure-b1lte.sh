#!/bin/bash
# Essai à vide de scripts/seance-materiel-05/son-mesure.sh (052-interface,
# point 9 ; docs/etudes/son-etude.md, section 11.8), dans WSL, sans root, en
# quelques secondes : faux pw-play, amixer, pactl, wpctl ; faux paramètres du
# module. Rien de réel. Écrit pour ztOS beyond1lte par x13alx, avec Claude
# (Anthropic), 2026-12-12.
#
#   scripts/test-son-mesure-b1lte.sh
#
#   a  série complète : bruit 35, puis 12 niveaux ; moyennes, écart gauche -
#      droite par son, signe expliqué ; CONFORME, FIN ; aucun sudo
#   b  « r » rejoue le son (13 sons), Entrée met en pause puis rejoue (14)
#   c  réponse fausse reposée ; « 62,5 » lu 62.5 ; hors de 10 à 140 refusé
#   d  « Écouteur » choisi : ARRET, aucun son
#   e  « n » au départ : PAS FAITE, rien lu ni joué
#   f  niveaux à moins de 10 dB du bruit : CONSTAT noye
#   g  les sons : 1 kHz et bruit rose, gauche seul puis droite seul, 48 kHz,
#      16 bits, crête à -20 dBFS au plus, vers zrn-speakers ; dossier effacé
#   h  rien d'écrit : amixer seulement cget ; le script sans aucune écriture
#   i  Ctrl+C pendant un son : INTERROMPU, jamais CONFORME, FIN
#   j  module absent : ARRET, FIN, aucun son
set -u
cd "$(dirname "$0")/.."
SM=$PWD/scripts/seance-materiel-05/son-mesure.sh
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-mesure.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
NOK=0 NKO=0
ok() { NOK=$((NOK + 1)); echo "  ok  $*"; }
ko() { NKO=$((NKO + 1)); echo "  KO  $*"; }
F=$T/son-mesure.txt
chk() { if eval "$2"; then ok "$1"; else ko "$1"; sed 's/^/      /' "$F" | tail -n 40; fi; }

mkdir -p "$T/bin" "$T/joues" "$T/tmp"
cat > "$T/bin/sudo" <<'EOF'
#!/bin/sh
echo "sudo $*" >> "$ZT/appels"; exit 1
EOF
cat > "$T/bin/pw-play" <<'EOF'
#!/bin/sh
echo "pw-play $*" >> "$ZT/appels"
n=$(ls "$ZT/joues" | wc -l); eval "f=\${$#}"; cp "$f" "$ZT/joues/$n-${f##*/}"
[ ! -e "$ZT/ctrlc" ] || { rm "$ZT/ctrlc"; kill -INT 0; sleep 1; }
EOF
cat > "$T/bin/amixer" <<'EOF'
#!/bin/sh
echo "amixer $*" >> "$ZT/appels"
case "$*" in *Earpiece*) echo "  : values=$EO" ;; *) echo "  : values=624,624" ;; esac
EOF
cat > "$T/bin/pactl" <<'EOF'
#!/bin/sh
echo "pactl $*" >> "$ZT/appels"
case "$*" in get-default-sink) echo zrn-speakers ;; "list short sinks") printf '57\tzrn-speakers\tPipeWire\ts16le 2ch 48000Hz\tIDLE\n' ;; esac
EOF
cat > "$T/bin/wpctl" <<'EOF'
#!/bin/sh
echo "wpctl $*" >> "$ZT/appels"; echo "Volume: 0.66"
EOF
cat > "$T/bin/sleep" <<'EOF'
#!/bin/sh
exec /bin/sleep 0.05
EOF
chmod +x "$T"/bin/*
export PATH=$T/bin:$PATH ZT=$T SON_P=$T/p SON_SORTIE=$F SON_INVITE=$T/invite SON_DUREE=0.2 TMPDIR=$T/tmp EO=off
module() {
	rm -rf --one-file-system "${T:?}/p"; mkdir -p "$T/p"
	for m in vol_max:-96 vol_cap:-96 dsp_vol_boost:0 gain_dual_bot:17 gain_dual_rcv:17 amp_mask:3 amp_dsp:3 dsp_state:'bot:running rcv:running'; do
		echo "${m#*:}" > "$T/p/${m%%:*}"
	done
}
lance() {	# lance RÉPONSES...
	: > "$T/appels"; : > "$T/invite"; rm -f "$T"/joues/*
	printf '%s\n' "$@" > "$T/tty"
	SON_TTY=$T/tty setsid -w bash "$SM" > "$T/sortie" 2>&1; sleep 0.2
}
# un tour : 1 kHz gauche, droite, rose gauche, droite
TOUR="64 58 61 57"

echo "== son-mesure.sh"
module; lance o 35 $TOUR 64.5 58.5 61 57 63,5 57,5 61 57
chk 'a  bruit, 12 niveaux relevés dans l ordre' "grep -qx 'bruit de la piece : 35 dB(A)' '$F' && [ \$(grep -c '^niveau tour' '$F') = 12 ] && grep -qx 'niveau tour 1, 1 kHz, gauche : 64 dB(A)' '$F' && grep -qx 'niveau tour 3, bruit rose, droite : 57 dB(A)' '$F'"
chk 'a  moyennes et écarts (1 kHz +6.0 dB, rose +4.0 dB), l écouteur plus fort' \
	"grep -qx '1 kHz : gauche 64.0 dB(A), droite 58.0 dB(A) (moyennes de 3 et 3)' '$F' && grep -qx 'CONSTAT 1 kHz : ecart gauche - droite +6.0 dB (l ecouteur plus fort)' '$F' && grep -qx 'CONSTAT bruit rose : ecart gauche - droite +4.0 dB (l ecouteur plus fort)' '$F'"
chk 'a  CONFORME, FIN, sans « noye »' "[ \"\$(tail -n 2 '$F' | head -n 1)\" = '== resultat : CONFORME' ] && [ \"\$(tail -n 1 '$F')\" = FIN ] && ! grep -q '^ARRET\|noye' '$F'"
chk 'a  aucun sudo ; 12 sons, tous vers zrn-speakers' "! grep -q '^sudo' '$T/appels' && [ \$(grep -c '^pw-play --target zrn-speakers ' '$T/appels') = 12 ] && [ \$(grep -c '^pw-play' '$T/appels') = 12 ]"
chk 'a  la question des niveaux affichée 13 fois, pas dans le relevé' "[ \$(grep -o 'niveau lu en dB(A)' '$T/invite' | wc -l) = 13 ] && ! grep -q 'niveau lu en dB(A) ?' '$F'"
cat > "$T/wav.py" <<'EOF'
import struct, sys, wave
for f in sys.argv[1:]:
    w = wave.open(f); n = w.getnframes(); d = w.readframes(n)
    s = struct.unpack('<%dh' % (2 * n), d)
    print(f.rsplit('/', 1)[-1], w.getnchannels(), w.getframerate(), w.getsampwidth(), n, max(abs(x) for x in s[0::2]), max(abs(x) for x in s[1::2]))
EOF
python3 -I "$T/wav.py" "$T"/joues/*.wav > "$T/wavs" 2>&1
chk 'g  1 kHz puis rose, gauche seul puis droite seul ; 48 kHz, 16 bits, 0,2 s ; crête 3277 au plus' \
	"grep -qE '^0-1000-g.wav 2 48000 2 9600 32[0-9][0-9] 0\$' '$T/wavs' && grep -qE '^1-1000-d.wav 2 48000 2 9600 0 32[0-9][0-9]\$' '$T/wavs' && grep -qE '^2-rose-g.wav 2 48000 2 9600 [0-9]+ 0\$' '$T/wavs' && grep -qE '^3-rose-d.wav 2 48000 2 9600 0 [0-9]+\$' '$T/wavs' && ! awk '\$6 > 3277 || \$7 > 3277' '$T/wavs' | grep -q ."
chk 'g  dossier temporaire effacé' "[ -z \"\$(ls '$T/tmp')\" ]"
chk 'h  amixer seulement cget' "! grep '^amixer' '$T/appels' | grep -qv ' cget '"
chk 'h  le script ne contient aucune écriture' \
	"! grep -vE '^[[:space:]]*#' '$SM' | grep -nE 'sudo|cset|sset|wpctl +set|pactl +set|pw-cli|pw-metadata|(^|[^a-z])dd |> *\"?\\\$P|tee +[^(]*/sys|echo .*> */sys|modprobe|rmmod|insmod'"
module; lance o 35 r $TOUR '' '' $TOUR $TOUR
chk 'b  « r » rejoue, Entrée : pause puis rejoue (14 sons) ; série au bout' "[ \$(grep -c '^pw-play' '$T/appels') = 14 ] && grep -q ': rejoue (r)' '$F' && grep -q ': pause' '$F' && grep -q 'PAUSE : Entree pour reprendre' '$T/invite' && grep -qx '== resultat : CONFORME' '$F'"
module; lance o 35 hein 200 62,5 58 61 57 $TOUR $TOUR
chk 'c  réponse fausse et hors bornes reposées ; « 62,5 » lu 62.5' "[ \$(grep -c 'entre 10 et 140' '$F') = 2 ] && grep -qx 'niveau tour 1, 1 kHz, gauche : 62.5 dB(A)' '$F' && grep -qx '== resultat : CONFORME' '$F'"
EO=on; module; lance o 35 $TOUR $TOUR $TOUR
chk 'd  Écouteur choisi : ARRET, aucun son' "grep -q '^ARRET « Ecouteur » est la sortie choisie' '$F' && ! grep -q '^pw-play' '$T/appels' && grep -qx '== resultat : ARRET' '$F' && [ \"\$(tail -n 1 '$F')\" = FIN ]"
EO=off; module; lance n
chk 'e  « n » au départ : PAS FAITE, rien lu ni joué' "grep -q '^REFUS son-mesure' '$F' && grep -qx '== resultat : PAS FAITE' '$F' && ! grep -q '^pw-play\|^amixer\|^pactl' '$T/appels'"
module; lance o 55 $TOUR $TOUR $TOUR
chk 'f  bruit à 55 : CONSTAT noye pour les deux sons' "[ \$(grep -c '^CONSTAT noye' '$F') = 2 ] && grep -qx '== resultat : CONFORME' '$F'"
module; touch "$T/ctrlc"; lance o 35 $TOUR $TOUR $TOUR
chk 'i  Ctrl+C pendant le premier son : INTERROMPU, FIN' "grep -q '^interrompu : signal INT' '$F' && grep -qx '== resultat : INTERROMPU' '$F' && ! grep -q 'CONFORME' '$F' && [ \"\$(tail -n 1 '$F')\" = FIN ]"
rm -rf --one-file-system "${T:?}/p"; lance o 35
chk 'j  module absent : ARRET, FIN, aucun son' "grep -q '^ARRET module snd_zrn_abox_b1lte absent' '$F' && ! grep -q '^pw-play' '$T/appels' && [ \"\$(tail -n 1 '$F')\" = FIN ]"

echo "== $NOK OK, $NKO KO (test-son-mesure)"
[ $NKO = 0 ]

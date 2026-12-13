#!/bin/bash
# Essai à vide de scripts/seance-materiel-05/son-releve.sh (modem-052,
# docs/etudes/son-etude.md section 11), dans WSL, sans root, en quelques
# secondes : faux sudo, pw-play, amixer, pactl, wpctl, journalctl ; faux
# paramètres du module et faux regmap de debugfs. Rien de réel.
#
#   scripts/test-son-releve-b1lte.sh
#
#   a  relevé complet : réponses haut puis bas, « comme prevu » ; températures
#      en °C ; registres décodés (volume -96 = -12 dB, gain 17, boost du bas
#      actif, de l'écouteur coupé) ; deux lectures par son ; CONFORME, FIN
#   b  réponses bas puis haut : « canaux INVERSES »
#   c  une réponse fausse, puis « deux » : question reposée une fois, « les-deux »
#   d  « Écouteur » choisi (Earpiece Only on) : ARRET, aucun son joué
#   e  module absent : ARRET, FIN, aucun son
#   f  regmap absent de debugfs : ARRET pour les registres, le reste va au bout
#   g  les sons : gauche seul, droite seul, puis 100 Hz et 1 kHz sur les deux,
#      à -20 dBFS, tous vers zrn-speakers ; dossier temporaire effacé
#   h  rien d'écrit : amixer seulement cget ; sudo seulement -v, ls, awk,
#      journalctl ; ni cset, ni set-*, ni écriture dans /sys
set -u
cd "$(dirname "$0")/.."
SR=$PWD/scripts/seance-materiel-05/son-releve.sh
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-son.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
NOK=0 NKO=0
ok() { NOK=$((NOK + 1)); echo "  ok  $*"; }
ko() { NKO=$((NKO + 1)); echo "  KO  $*"; }
F=$T/son-releve.txt
chk() { if eval "$2"; then ok "$1"; else ko "$1"; sed 's/^/      /' "$F" | tail -n 40; fi; }

mkdir -p "$T/bin" "$T/joues"
cat > "$T/bin/sudo" <<'EOF'
#!/bin/sh
echo "sudo $*" >> "$ZT/appels"
[ "$1" = -v ] && exit 0
exec "$@"
EOF
cat > "$T/bin/pw-play" <<'EOF'
#!/bin/sh
echo "pw-play $*" >> "$ZT/appels"
n=$(ls "$ZT/joues" | wc -l); eval "f=\${$#}"; cp "$f" "$ZT/joues/$n-${f##*/}"
# Ctrl+C au milieu : le signal à tout le groupe, comme le Terminal (script lancé par setsid)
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
cat > "$T/bin/journalctl" <<'EOF'
#!/bin/sh
echo "journalctl $*" >> "$ZT/appels"
echo "snd-zrn-abox-b1lte 6-0040: zrn: bottom speaker: AMP PCM Gain 17 (stereo, stock dual-speaker)"
echo "snd-zrn-abox-b1lte 6-0041: zrn: earpiece: AMP PCM Gain 17 (stereo, stock dual-speaker)"
EOF
chmod +x "$T"/bin/*
export PATH=$T/bin:$PATH ZT=$T SON_P=$T/p SON_DBG=$T/dbg SON_SORTIE=$F SON_INVITE=$T/invite SON_DUREE=0.2 TMPDIR=$T/tmp
mkdir -p "$T/tmp"
module() {
	rm -rf --one-file-system "${T:?}/p" "${T:?}/dbg"; mkdir -p "$T/p" "$T/dbg/6-0040" "$T/dbg/6-0041"
	for m in dry:0 dsp_state:'bot:running rcv:running' dsp_cal_result:'bot 8470 rcv 8992' vol_max:-96 vol_cap:-96 \
		dsp_vol_boost:0 gain_dual_bot:17 gain_dual_rcv:17 gain_handset_rcv:16 amp_mask:3 amp_dsp:3 dsp_run_reinit:0 \
		dsp_fs_errata:0 dsp_cal_r:8470 dsp_cal_r_rcv:8992 dsp_cal_ambient:23 graph:1; do
		echo "${m#*:}" > "$T/p/${m%%:*}"
	done
	echo 'bot: hb=120 state=0 temp=393216 calset=2 maxtemp=376832 maxexc=0 overtemp=0 overexc=0 mute=0 power=10 ipeak=5 vpeak=7 gain=4194304 reduce=0 rx=08,08,18,19,28,20,1b pwr2=0021 rate=0,0,0 resync=1 | rcv: hb=118 state=0 temp=376832 calset=2 maxtemp=376832 maxexc=0 overtemp=0 overexc=0 mute=0 power=9 ipeak=4 vpeak=6 gain=4194304 reduce=0 rx=08,08,18,19,28,20,1b pwr2=0001 rate=0,0,0 resync=1' > "$T/p/dsp_diag"
	printf '%s\n' '002014: 00000000' '002018: 00000021' '00201c: 00000000' '006000: 00003d00' '006c04: 00000220' '006c08: 00000000' > "$T/dbg/6-0040/registers"
	printf '%s\n' '002014: 00000000' '002018: 00000001' '00201c: 00000000' '006000: 00003d00' '006c04: 00000220' '006c08: 00000000' > "$T/dbg/6-0041/registers"
}
lance() {	# lance RÉPONSES...
	: > "$T/appels"; : > "$T/invite"; rm -f "$T"/joues/*
	printf '%s\n' "$@" > "$T/tty"
	SON_TTY=$T/tty setsid -w bash "${SRX:-$SR}" > "$T/sortie" 2>&1; echo $? > "$T/code"; sleep 0.2
}

echo "== son-releve.sh"
export EO=off
module; lance o haut bas
chk 'a  réponses haut puis bas : comme prévu' "grep -q '^reponse gauche : haut' '$F' && grep -q '^reponse droite : bas' '$F' && grep -q '^CONSTAT canaux : gauche en haut (ecouteur), droite en bas, comme prevu' '$F'"
chk 'a  températures en °C, gain et réduction' "grep -q '^  bot : temperature 24.0 C ; state=0 overtemp=0 overexc=0 mute=0 gain=4194304 reduce=0' '$F' && grep -q '^  rcv : temperature 23.0 C' '$F'"
chk 'a  registres : volume -96 (-12 dB), gain 17, boost du bas actif, de l écouteur coupé' \
	"grep -q '^bas AMP_DIG_VOL_CTRL 0x6000 = 0x00003d00 : volume numerique -96 (-12.000 dB)' '$F' && grep -q '^ecouteur AMP_GAIN_CTRL 0x6c04 = 0x00000220 : AMP PCM Gain 17' '$F' && grep -q '^bas PWR_CTRL2 0x2018 = 0x00000021 : boost BST_EN 2 (actif), ampli 1' '$F' && grep -q '^ecouteur PWR_CTRL2 0x2018 = 0x00000001 : boost BST_EN 0 (coupe), ampli 1' '$F'"
chk 'a  deux lectures de la protection par son, plus une après' "[ \$(grep -c '^dsp_diag : ' '$F') = 5 ] && [ \$(grep -c '^bas AMP_GAIN_CTRL' '$F') = 2 ]"
chk 'a  paramètres et journal relevés' "grep -qx 'vol_cap = -96' '$F' && grep -qx 'dsp_run_reinit = 0' '$F' && grep -q 'earpiece: AMP PCM Gain 17' '$F'"
chk 'a  CONFORME, FIN' "[ \"\$(tail -n 2 '$F' | head -n 1)\" = '== resultat : CONFORME' ] && [ \"\$(tail -n 1 '$F')\" = FIN ] && ! grep -q '^ARRET' '$F'"
chk 'a  la question est affichée deux fois, pas dans le relevé' "[ \$(grep -o 'haut, bas ou les deux' '$T/invite' | wc -l) = 2 ] && ! grep -q 'haut, bas ou les deux' '$F'"
chk 'g  quatre sons, tous vers zrn-speakers' "[ \$(grep -c '^pw-play --target zrn-speakers ' '$T/appels') = 4 ] && [ \$(grep -c '^pw-play' '$T/appels') = 4 ]"
cat > "$T/wav.py" <<'EOF'
import struct, sys, wave
for f in sys.argv[1:]:
    w = wave.open(f); n = w.getnframes(); d = w.readframes(n)
    s = struct.unpack('<%dh' % (2 * n), d)
    print(f.rsplit('/', 1)[-1], w.getnchannels(), w.getframerate(), w.getsampwidth(), n, max(abs(x) for x in s[0::2]), max(abs(x) for x in s[1::2]))
EOF
python3 -I "$T/wav.py" "$T"/joues/*.wav > "$T/wavs" 2>&1
chk 'g  gauche seul, droite seul, puis les deux ; 48 kHz, 16 bits, 0,2 s, -20 dBFS au plus' \
	"grep -qE '^0-g.wav 2 48000 2 9600 32[0-9][0-9] 0\$' '$T/wavs' && grep -qE '^1-d.wav 2 48000 2 9600 0 32[0-9][0-9]\$' '$T/wavs' && grep -qE '^2-s100.wav 2 48000 2 9600 32[0-9][0-9] 32[0-9][0-9]\$' '$T/wavs' && grep -qE '^3-s1000.wav 2 48000 2 9600' '$T/wavs' && ! awk '\$6 > 3277 || \$7 > 3277' '$T/wavs' | grep -q ."
chk 'g  dossier temporaire effacé' "[ -z \"\$(ls '$T/tmp')\" ]"
chk 'h  amixer seulement cget ; sudo seulement -v, ls, awk, journalctl' \
	"! grep '^amixer' '$T/appels' | grep -qv ' cget ' && ! grep '^sudo' '$T/appels' | grep -qvE '^sudo (-v|sh -c ls -d |awk |journalctl )'"
chk 'h  le script ne contient aucune écriture' \
	"! grep -nE 'cset|sset|wpctl +set|pactl +set|pw-cli|pw-metadata|(^|[^a-z])dd |> *\"?\\\$P|tee +[^(]*/sys|echo .*> */sys|modprobe|rmmod|insmod' '$SR'"
module; lance o bas haut
chk 'b  réponses bas puis haut : canaux INVERSES' "grep -q '^CONSTAT canaux INVERSES' '$F' && grep -qx '== resultat : CONFORME' '$F'"
module; lance o hein deux rien
chk 'c  réponse fausse : question reposée, « les-deux », puis « rien »' \
	"grep -q '^reponse gauche : les-deux' '$F' && grep -q 'ni haut, ni bas' '$F' && grep -q '^reponse droite : rien' '$F' && [ \$(grep -o 'haut, bas ou les deux' '$T/invite' | wc -l) = 3 ]"
EO=on; module; lance o haut bas
chk 'd  Écouteur choisi : ARRET, aucun son' "grep -q '^ARRET « Ecouteur » est la sortie choisie' '$F' && ! grep -q '^pw-play' '$T/appels' && [ \"\$(tail -n 1 '$F')\" = FIN ] && grep -qx '== resultat : ARRET' '$F'"
EO=off; module; rm -rf --one-file-system "${T:?}/p"; lance o haut bas
chk 'e  module absent : ARRET, FIN, aucun son' "grep -q '^ARRET module snd_zrn_abox_b1lte absent' '$F' && ! grep -q '^pw-play' '$T/appels' && [ \"\$(tail -n 1 '$F')\" = FIN ]"
module; rm -rf --one-file-system "${T:?}/dbg/6-0041"; lance o haut bas
chk 'f  regmap de l écouteur absent : ARRET, le reste au bout' \
	"grep -q '^ARRET ecouteur : regmap absent de debugfs' '$F' && grep -q '^bas AMP_GAIN_CTRL' '$F' && [ \$(grep -c '^pw-play' '$T/appels') = 4 ] && grep -qx '== resultat : ARRET' '$F' && [ \"\$(tail -n 1 '$F')\" = FIN ]"


# 2026-12-11 : une seule question au départ ; r, p, Entrée ; jamais CONFORME interrompu
module; lance n
chk 'i  « n » au départ : rien lu ni joué, REFUS, PAS FAITE' "grep -q '^REFUS son-releve : pas lance' '$F' && grep -qx '== resultat : PAS FAITE' '$F' && [ \"\$(tail -n 1 '$F')\" = FIN ] && ! grep -q '^pw-play\|^amixer\|^pactl' '$T/appels' && ! grep -q '^== module du son' '$F'"
module; lance hein o haut bas
chk 'i  « o » demandé avant tout : une réponse fausse reposée, puis la série' "[ \$(grep -o 'Pret a lancer la serie de tests du son' '$T/invite' | wc -l) = 2 ] && grep -qx '== resultat : CONFORME' '$F'"
module; lance o r haut bas
chk 'j  « r » rejoue le son de gauche (5 sons), puis la réponse' "[ \$(grep -c '^pw-play' '$T/appels') = 5 ] && grep -q '^gauche : rejoue (r)' '$F' && grep -q '^reponse gauche : haut' '$F' && grep -qx '== resultat : CONFORME' '$F'"
module; lance o p '' haut '' '' bas
chk 'k  « p » et Entrée : pause, puis le son rejoué ; réponses gardées' "[ \$(grep -c '^gauche : pause' '$F') = 1 ] && [ \$(grep -c '^droite : pause' '$F') = 1 ] && [ \$(grep -c '^pw-play' '$T/appels') = 6 ] && grep -q '^reponse gauche : haut' '$F' && grep -q '^reponse droite : bas' '$F' && grep -q 'PAUSE : Entree pour reprendre' '$T/invite' && grep -qx '== resultat : CONFORME' '$F'"
module; touch "$T/ctrlc"; lance o haut bas
chk 'l  Ctrl+C pendant le son de gauche : INTERROMPU, jamais CONFORME, FIN' "grep -q '^interrompu : signal INT' '$F' && grep -qx '== resultat : INTERROMPU' '$F' && ! grep -q 'resultat : CONFORME' '$F' && [ \"\$(tail -n 1 '$F')\" = FIN ] && ! grep -q '^reponse gauche' '$F'"
module; sed '$d' "$SR" > "$T/court.sh"; SRX=$T/court.sh lance o haut bas
chk 'm  sortie avant la dernière ligne utile (FINI=1 ôté) : INTERROMPU' "[ \"\$(tail -n 1 '$SR')\" = FINI=1 ] && grep -q '^interrompu : sortie avant la fin' '$F' && grep -qx '== resultat : INTERROMPU' '$F' && [ \"\$(tail -n 1 '$F')\" = FIN ]"

echo "== $NOK OK, $NKO KO (test-son-releve)"
[ $NKO = 0 ]

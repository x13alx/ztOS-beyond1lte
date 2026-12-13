#!/bin/bash
# test-seance-052-2.sh : essai à vide du paquet de la séance de relevés 052-2
# (scripts/telephone/seance-052-2), dans WSL, contre de faux fichiers.
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12.
#
#   bash scripts/test-seance-052-2.sh PAQUET
#
# PAQUET : le dossier « paquet » fait par construire.sh. Lancé sous
# « unshare -r » (root dans un espace de noms, sans droit réel) : rien ne
# touche le PC. Moins d'une minute (S3 réduit à 2 s).
set -u
PAQ=$(cd "${1:?usage : test-seance-052-2.sh PAQUET}" && pwd)
REPO=$(cd "$(dirname "$0")/.." && pwd)
ZMESURE=$REPO/devices/samsung-beyond1lte/overlay/usr/local/sbin/zmesure-b1lte
if [ "$(id -u)" != 0 ]; then exec unshare -r bash "$0" "$@"; fi
T=$(mktemp -d /tmp/test-seance-052-2.XXXXXX)
ok=0 ko=0
OK() { ok=$((ok + 1)); echo "OK  $*"; }
KO() { ko=$((ko + 1)); echo "KO  $*"; }
verifie() { local m=$1; shift; if "$@" >/dev/null 2>&1; then OK "$m"; else KO "$m"; fi; }
refuse() { local m=$1; shift; if "$@" >/dev/null 2>&1; then KO "$m (accepté)"; else OK "$m"; fi; }
egal() { if [ "$2" = "$3" ]; then OK "$1"; else KO "$1 : attendu « $2 », obtenu « $3 »"; fi; }

# --- faux programmes et faux fichiers : chaque appel est noté ---
F=$T/faux; mkdir -p "$F" "$T/zbatt" "$T/sys/class/backlight/panneau" "$T/sys/class/drm/card1-DSI-1" "$T/run" "$T/proc"
# l'écran comme sur le téléphone (relevé du 2026-12-07) : connecteur DSI et
# screen= de zenergie-b1lte changent, bl_power reste à 0 dans les deux cas
allume() { echo enabled > "$T/sys/class/drm/card1-DSI-1/enabled"; echo On > "$T/sys/class/drm/card1-DSI-1/dpms"; printf 'mode=standard
screen=on
mouvement=0
' > "$T/run/zenergie-b1lte"; }
eteint() { echo disabled > "$T/sys/class/drm/card1-DSI-1/enabled"; echo Off > "$T/sys/class/drm/card1-DSI-1/dpms"; printf 'mode=standard
screen=off
mouvement=0
' > "$T/run/zenergie-b1lte"; }
echo connected > "$T/sys/class/drm/card1-DSI-1/status"; echo 0 > "$T/sys/class/backlight/panneau/bl_power"; allume
cat > "$F/devmem" <<'EOF'
#!/bin/sh
# faux devmem : refuse toute écriture (et la note), répond selon l'adresse
echo "$*" >> "$JOURNAL_FAUX"
[ $# -eq 2 ] && [ "$2" = 32 ] || { echo "ECRITURE $*" >> "$JOURNAL_FAUX"; exit 1; }
case $1 in
0x15850020) echo 0x0F000000 ;;			# gpa1-6 en EINT (0xf)
0x15850024) echo 0x00000040 ;;			# gpa1-6 haute
0x108400c4) echo "0x0000000${FAUX_USI_CON:-1}" ;;	# USI en reset, comme sous #97
0x1080209c|0x10802098) echo 0x00200000 ;;	# portes ouvertes
*) echo 0x00000000 ;;
esac
EOF
cat > "$F/journalctl" <<'EOF'
#!/bin/sh
exit 0
EOF
cp "$ZMESURE" "$F/zmesure-b1lte"
chmod 755 "$F"/*
printf ' 70:          4          0  gpa2   4 Edge      Power\n 71:          0          0  gpa1   6 Level     max77705\n' > "$T/proc/interrupts"
export JOURNAL_FAUX=$T/appels.log
: > "$JOURNAL_FAUX"
export SEANCE_CHEMIN=$F:/usr/sbin:/usr/bin:/sbin:/bin SEANCE_ZBATT=$T/zbatt SEANCE_SYS=$T/sys SEANCE_RUN=$T/run
export SUDO_USER=root SUDO_UID=0 SUDO_GID=0
export PATH=$SEANCE_CHEMIN

# --- 1. syntaxe ---
for f in "$PAQ"/*.sh "$PAQ"/tiers/*; do verifie "bash -n ${f#$PAQ/}" bash -n "$f"; done
for f in "$PAQ"/garde/*; do verifie "sh -n ${f#$PAQ/}" sh -n "$f"; done
verifie "python : s3-processus.py analysé" python3 -I -c 'import ast,sys; ast.parse(open(sys.argv[1]).read())' "$PAQ/s3-processus.py"
egal "tiers : releve-bt-complement-b1lte.sh = 052-bluetooth 26f248c" \
	97451b77093f800eca1089e352c71ea17dbc0da57f4cd6d741da934263076431 "$(sha256sum < "$PAQ/tiers/releve-bt-complement-b1lte.sh" | cut -d' ' -f1)"

# --- 2. la garde devmem seule ---
G=$PAQ/garde
export VRAI_DEVMEM=$F/devmem
for a in 0x15850020 0x15850024 0x15850040 0x1585004c 0x15850708 0x15850908 0x15850a08 \
	0x1080209c 0x10802098 0x108400c4 0x108400c8 0x10840000 0x10840038 0x10090000 0x100a0010 0x10022048 0x15862104 0x1a240140; do
	verifie "devmem : lecture $a" "$G/devmem" $a 32
done
verifie "devmem : lecture en décimal" "$G/devmem" $((0x15850024)) 32
for a in 0x10840010 0x10840014 0x10840018 0x1084001c 0x10840020 0x10840024; do
	refuse "devmem : port $a (lire vide ou efface)" "$G/devmem" $a 32
done
refuse "devmem : gpa1 PUD 0x15850028 (non demandé)" "$G/devmem" 0x15850028 32
refuse "devmem : CMGP 0x15c30930 (pas dans cette séance)" "$G/devmem" 0x15c30930 32
refuse "devmem : 0x13100000" "$G/devmem" 0x13100000 32
refuse "devmem : écriture (3 arguments)" "$G/devmem" 0x15850024 32 0x0
refuse "devmem : largeur 8" "$G/devmem" 0x15850024 8
refuse "devmem : caractères" "$G/devmem" '0x1;rm' 32
for n in i2ctransfer i2cset i2cget modprobe insmod rmmod mount umount losetup blockdev dd btattach btmgmt; do
	refuse "refus : $n" "$G/$n" -y 1 2 3
done
verifie "devmem : aucune écriture parvenue au faux" sh -c "! grep -q ECRITURE '$JOURNAL_FAUX'"

# --- 3. contrôle L de 052-bluetooth, à travers la garde ---
: > "$JOURNAL_FAUX"
out=$(ZB_DEVMEM=$G/devmem ZB_PROC=$T/proc bash "$PAQ/tiers/releve-bt-complement-b1lte.sh" 2>&1)
egal "L1 aucune écriture (devmem toujours « ADRESSE 32 »)" 0 "$(grep -c ECRITURE "$JOURNAL_FAUX")"
egal "L2 adresses lues : gpa2 (7), portes (2), USI (2)" \
	"0x10802098 0x1080209c 0x108400c4 0x108400c8 0x15850040 0x15850044 0x15850048 0x1585004c 0x15850708 0x15850908 0x15850a08" \
	"$(cut -d' ' -f1 "$JOURNAL_FAUX" | sort -u | paste -sd' ')"
grep -q '^port : USI en reset' <<< "$out" && OK "L3 USI en reset : le port n'est pas lu" || KO "L3 port lu alors que l'USI est en reset"
egal "L4 jamais URXH, UERSTAT, UTRSTAT, UFSTAT, UMSTAT" 0 "$(grep -cE '^0x108400(10|14|18|1c|24) ' "$JOURNAL_FAUX")"
refuse "L5 aucun refus de la garde" grep -q REFUS <<< "$out"
: > "$JOURNAL_FAUX"
out=$(FAUX_USI_CON=0 ZB_DEVMEM=$G/devmem ZB_PROC=$T/proc bash "$PAQ/tiers/releve-bt-complement-b1lte.sh" 2>&1)
verifie "L6 USI sorti du reset : le port est lu" grep -q '^port UINTM' <<< "$out"
refuse "L7 USI sorti du reset : aucun refus de la garde" grep -q REFUS <<< "$out"
egal "L8 USI sorti du reset : jamais 0x10 à 0x24, aucune écriture" 0 "$(grep -cE '^0x108400(10|14|18|1c|20|24) |ECRITURE' "$JOURNAL_FAUX")"
unset VRAI_DEVMEM

# --- 4. S3 seul, contre un générateur de processus (vrai /proc, 2 s) ---
bash -c 'exec -a s3generateur bash -c "while :; do /bin/true; sleep 0.05; done"' &
GEN=$!
sleep 0.3
python3 -I -B "$PAQ/s3-processus.py" 2 > "$T/s3.out" 2>&1
kill "$GEN" 2>/dev/null; wait "$GEN" 2>/dev/null
verifie "S3 : créations selon le noyau" grep -q '^créations selon le noyau' "$T/s3.out"
verifie "S3 : le générateur est trouvé comme parent" grep -qE "^bash\[$GEN\] : [0-9]+ ; .*(true|sleep)" "$T/s3.out"
verifie "S3 : couverture calculée" grep -q 'couverture' "$T/s3.out"
verifie "S3 : enfants récoltés par le générateur" grep -qE "bash\[$GEN\]\$" "$T/s3.out"

# --- 5. étape 1, câble branché, écran allumé ---
P=$T/releve-052-2; cp -a "$PAQ" "$P"
echo 1 > "$T/zbatt/online"; echo 80 > "$T/zbatt/capacity"; echo Charging > "$T/zbatt/status"
allume
: > "$JOURNAL_FAUX"
SEANCE_DUREE_S3=2 SEANCE_PAS_GPA1=0 SEANCE_INTERRUPTS=$T/proc/interrupts bash "$P/etape1-cable.sh" > "$T/etape1.out" 2>&1
verifie "étape 1 : fin" grep -q "FIN DE L'ÉTAPE 1" "$T/etape1.out"
for f in 1.0-contexte 1a-bt-complement 1b-gpa1-cable 1c-s3-ecran-allume 1d-systeme-cable; do
	verifie "étape 1 : $f.txt" test -s "$P/sortie/$f.txt"
done
verifie "étape 1 : Bluetooth, code 0" grep -q "code de sortie : 0" "$P/sortie/1a-bt-complement.txt"
verifie "étape 1 : gpa1-6 lu (fonction 0xf, niveau 1), 5 lectures" test "$(grep -c 'fonction 0xf, niveau 1' "$P/sortie/1b-gpa1-cable.txt")" = 5
verifie "étape 1 : gpa1 dans /proc/interrupts" grep -q 'max77705' "$P/sortie/1b-gpa1-cable.txt"
verifie "étape 1 : S3 écran allumé noté" grep -q "ecran=1 au début" "$P/sortie/1c-s3-ecran-allume.txt"
verifie "étape 1 : contexte, les quatre sources de l'écran" grep -q "^ecran=1 (enabled=enabled dpms=On screen=on bl_power=0)$" "$P/sortie/1.0-contexte.txt"

# --- 5b. ecran() : la règle, cas par cas (bl_power n'est jamais lu) ---
lit() { bash -c '. "$1/commun.sh"; ecran' _ "$P" 2>/dev/null; }
allume; egal "ecran : DSI enabled, bl_power 0 : 1" 1 "$(lit)"
eteint; egal "ecran : DSI disabled, bl_power resté à 0 (cas du téléphone) : 0" 0 "$(lit)"
echo 4 > "$T/sys/class/backlight/panneau/bl_power"; allume; egal "ecran : bl_power 4 sans effet, DSI enabled : 1" 1 "$(lit)"; echo 0 > "$T/sys/class/backlight/panneau/bl_power"
eteint; mv "$T/sys/class/drm/card1-DSI-1/enabled" "$T/en"; egal "ecran : sans enabled, dpms Off : 0" 0 "$(lit)"
mv "$T/sys/class/drm/card1-DSI-1/dpms" "$T/dp"; egal "ecran : sans DRM, screen=off : 0" 0 "$(lit)"
rm -f "$T/run/zenergie-b1lte"; egal "ecran : aucune source : ?" "?" "$(lit)"
mv "$T/en" "$T/sys/class/drm/card1-DSI-1/enabled"; mv "$T/dp" "$T/sys/class/drm/card1-DSI-1/dpms"
eteint; printf 'screen=on
' > "$T/run/zenergie-b1lte"
egal "accord_ecran : DSI disabled et screen=on signalés" "  <<< SOURCES EN DÉSACCORD" "$(bash -c '. "$1/commun.sh"; accord_ecran' _ "$P" 2>/dev/null)"
eteint; egal "accord_ecran : sources d'accord, rien" "" "$(bash -c '. "$1/commun.sh"; accord_ecran' _ "$P" 2>/dev/null)"
allume
verifie "étape 1 : S3 fait" grep -q '^créations selon le noyau' "$P/sortie/1c-s3-ecran-allume.txt"
refuse "étape 1 : aucun REFUS de garde" grep -rq "REFUS" "$P/sortie"
verifie "étape 1 : aucune écriture parvenue au faux devmem" sh -c "! grep -q ECRITURE '$JOURNAL_FAUX'"
H=$(cat /proc/sys/kernel/hostname)
refuse "étape 1 : nom de machine masqué" grep -rqw -- "$H" "$P/sortie"

# --- 6. étape 2 : refus avec câble, arrêt si l'écran reste allumé, puis repos ---
SEANCE_POSE=0 SEANCE_PAS=0 SEANCE_N=3 bash "$P/repos.sh" > "$T/r1.out" 2>&1
verifie "étape 2 : refuse si le câble est branché" grep -q "ARRÊT : le chargeur voit encore" "$T/r1.out"
echo 0 > "$T/zbatt/online"; echo Discharging > "$T/zbatt/status"
SEANCE_ATTENTE_ECRAN=2 SEANCE_POSE=0 SEANCE_PAS=0 SEANCE_N=3 bash "$P/repos.sh" > "$T/r2.out" 2>&1
r=$?
verifie "étape 2 : écran resté allumé : ARRÊT" grep -q "ARRÊT : écran pas vu éteint (ecran=1 ; enabled=enabled dpms=On screen=on bl_power=0)" "$T/r2.out"
egal "étape 2 : écran resté allumé : code 1" 1 "$r"
refuse "étape 2 : écran resté allumé : aucune mesure" test -e "$P/sortie/mesures-repos/mesures.csv"
# écran éteint 1 s après le départ (appui sur le bouton marche) ; bl_power reste à 0
( sleep 1; eteint ) &
SEANCE_ATTENTE_ECRAN=10 SEANCE_POSE=0 SEANCE_PAS=0 SEANCE_N=3 SEANCE_DUREE_S3=1 SEANCE_PAS_GPA1=0 SEANCE_INTERRUPTS=$T/proc/interrupts ZM_SYS=$T/sys \
	bash "$P/repos.sh" > "$T/r3.out" 2>&1
wait
L=$P/sortie/2-repos.txt
verifie "étape 2 : écran éteint détecté" grep -q "^-- écran éteint après" "$L"
verifie "étape 2 : TERMINÉ, 3 mesures écran éteint" grep -q "écran éteint à 3 mesures sur 3" "$L"
egal "étape 2 : chaque ligne note câble, écran et les quatre sources" 3 "$(grep -cE '^   mesure [0-9]+/3 à .* : online=0 ecran=0 \(enabled=disabled dpms=Off screen=off bl_power=0\)$' "$L")"
verifie "étape 2 : sources notées à l'écran éteint" grep -q '^-- écran éteint après .*enabled=disabled dpms=Off screen=off bl_power=0' "$L"
egal "étape 2 : 3 mesures dans le CSV" 3 "$(($(wc -l < "$P/sortie/mesures-repos/mesures.csv") - 1))"
egal "étape 2 : colonne ecran du CSV à 0" "0 0 0" "$(tail -n +2 "$P/sortie/mesures-repos/mesures.csv" | awk -F, '{print $NF}' | paste -sd' ')"
verifie "étape 2 : résumé zmesure" grep -q "Mesures sur 20m" "$L"
verifie "étape 2 : S3 écran éteint" grep -q "ecran=0 au début" "$P/sortie/2b-s3-ecran-eteint.txt"
verifie "étape 2 : gpa1-6 sans câble" grep -q "online=0" "$P/sortie/2c-gpa1-sans-cable.txt"
verifie "étape 2 : veilles relevées" grep -q "suspend_stats" "$P/sortie/2a-systeme-fin.txt"
# écran rallumé pendant les mesures : la ligne le signale
allume
( sleep 1; eteint; sleep 2; allume ) &
SEANCE_ATTENTE_ECRAN=10 SEANCE_POSE=0 SEANCE_PAS=2 SEANCE_N=3 SEANCE_DUREE_S3=1 SEANCE_PAS_GPA1=0 SEANCE_INTERRUPTS=$T/proc/interrupts ZM_SYS=$T/sys \
	bash "$P/repos.sh" > "$T/r4.out" 2>&1
wait
verifie "étape 2 : écran rallumé signalé sur la ligne" grep -q "ecran=1 (enabled=enabled dpms=On screen=on bl_power=0)  <<< ÉCRAN ALLUMÉ" "$L"
refuse "étape 2 : pas « 3 sur 3 » si l'écran s'est rallumé" grep -q "écran éteint à 3 mesures sur 3" "$L"

# --- 7. étape 3 : archive relisible ---
echo 1 > "$T/zbatt/online"
bash "$P/etape3-fin.sh" > "$T/etape3.out" 2>&1
verifie "étape 3 : fin" grep -q "FIN DE LA SÉANCE" "$T/etape3.out"
sed -n '/^=== DEBUT ARCHIVE$/,/^=== FIN ARCHIVE$/p' "$T/etape3.out" | sed '1d;$d' | base64 -d > "$T/archive.tgz" 2>/dev/null
s=$(sed -n 's/^sha256 \([0-9a-f]*\) .*/\1/p' "$T/etape3.out")
verifie "étape 3 : empreinte de l'archive" test "$(sha256sum < "$T/archive.tgz" | cut -d' ' -f1)" = "$s"
for f in 1a-bt-complement 1b-gpa1-cable 1c-s3-ecran-allume 2-repos 2b-s3-ecran-eteint 2c-gpa1-sans-cable 3.0-contexte; do
	verifie "étape 3 : archive contient $f.txt" sh -c "tar -tzf '$T/archive.tgz' | grep -q 'sortie/$f.txt'"
done
refuse "étapes : aucun REFUS de garde dans la sortie" grep -rq "REFUS" "$P/sortie"
refuse "étapes : nom de machine masqué" grep -rqw -- "$H" "$P/sortie"

# --- 8. relecture statique : aucune écriture dans les scripts de la séance ---
for f in "$PAQ"/*.sh; do
	sed 's/#.*//' "$f" > "$T/code"
	refuse "${f##*/} : ni i2c, ni modprobe, ni insmod, ni bind, ni dd" grep -nE '(^|[^a-z_/-])(i2cset|i2ctransfer|i2cget|modprobe|insmod|rmmod|dd|losetup|btattach)([^a-z_-]|$)|/bind|unbind|>[[:space:]]*/(sys|proc)/|>[[:space:]]*/dev/[^n]' "$T/code"
	refuse "${f##*/} : devmem jamais à 3 arguments" grep -nE 'devmem[^|;]* 32 +0x' "$T/code"
	refuse "${f##*/} : pas de mount" grep -nE '(^|[[:space:];(])mount ' "$T/code"
done
sed 's/#.*//' "$PAQ/s3-processus.py" > "$T/code"
refuse "s3-processus.py : n'ouvre qu'en lecture, ne lance rien" grep -nE "open\([^)]*'[wax+]|subprocess|os\.(system|popen|exec|spawn|fork|kill|write|remove|unlink)|socket" "$T/code"
egal "s3-processus.py : un seul open, en 'rb'" 1 "$(grep -c "open(chemin, 'rb')" "$T/code")"
echo "BILAN : $ok OK, $ko KO"
rm -rf "${T:?}"
[ "$ko" = 0 ]

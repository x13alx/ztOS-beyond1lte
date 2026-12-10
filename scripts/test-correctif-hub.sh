#!/bin/bash
# test-correctif-hub : essai rapide (< 5 s) de scripts/extraire-correctif-hub.py.
# Écrit pour ztOS beyond1lte, 2026-12-06 (marche H0). Sans root, sans réseau.
#
#   scripts/test-correctif-hub.sh
#
# A : le vrai correctif de SAM (a412cfa) : CORRECTIF_OK, 486 enregistrements,
#     relu identique au texte des chaînes C, le pilote de B0 le découperait pareil.
# B : pièges sur une copie du .h (ZT_CORRECTIF_SOURCE) : chacun doit être refusé,
#     sans fichier écrit.
# C : sortie dans le dépôt refusée.
# Variables : SAM (défaut ~/src/samsung-ref/k9820), TMPDIR.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SAM=${SAM:-$HOME/src/samsung-ref/k9820}
X="$SRC/scripts/extraire-correctif-hub.py"
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }

# A
H="$T/beyond.h"
git -C "$SAM" show a412cfa:drivers/sensorhub/brcm/bbdpl/r_os/bbd_patch_file_beyond.h > "$H" || { echo "KO  SAM illisible"; exit 1; }
out=$(python3 -I "$X" "$T/a.patch" "$SAM" a412cfa 2>&1)
case $out in CORRECTIF_OK*enregistrements=486*) OK "A1 vrai correctif : ${out%% sha256*}";; *) KO "A1 $out";; esac
python3 -I - "$H" "$T/a.patch" <<'EOF' && OK "A2 texte = chaînes C concaténées" || KO "A2 texte différent"
import re, sys
h = open(sys.argv[1]).read()
t = ''.join(m.replace('\\n', '\n') for m in re.findall(r'"((?:[^"\\]|\\n)*)"', h))
sys.exit(0 if open(sys.argv[2]).read() == t else 1)
EOF
grep -q '^<AsicVersion=0x004775B0>$' "$T/a.patch" && OK "A3 AsicVersion dans le fichier" || KO "A3 AsicVersion"

# B : pièges
piege() {  # nom, expression sed appliquée au .h, motif attendu dans l'erreur
	local nom=$1 expr=$2 motif=$3 e
	sed "$expr" "$H" > "$T/p.h"
	rm -f "$T/p.patch"
	e=$(ZT_CORRECTIF_SOURCE="$T/p.h" python3 -I "$X" "$T/p.patch" 2>&1)
	if [ $? -ne 0 ] && [ ! -e "$T/p.patch" ] && [[ $e == *"$motif"* ]]; then
		OK "B $nom refusé ($motif)"
	else
		KO "B $nom : $e"
	fi
}
piege asic        's/AsicVersion=0x004775B0/AsicVersion=0x004773B0/' 'AsicVersion'
piege longueur    's/BlobLength=445094/BlobLength=445093/' 'BlobLength'
piege adresse     's/PatchAddress=0x00800161/PatchAddress=0x00800160/' 'PatchAddress'
piege format      's/FormatVersion=0x00010003/FormatVersion=0x00010002/' 'FormatVersion'
piege nom         's/Name=bcm_sensorhub_a1/Name=bcm_sensorhub_b1/' 'Name'
piege tronque     '$d' 'blob'
piege hexa        '20s/^"\(.\)/"Z/' 'hexadécimal'
piege apres       '$a "<Autre=1>\\n"' 'après'
piege f1          's/<Blob=F1940300/<Blob=F2940300/' '0xF1'
piege nonchaine   '5s/^"/X"/' 'chaîne C'
piege double      '12a "<AsicVersion=0x004775B0>\\n"' 'AsicVersion'

# C : sortie dans le dépôt
e=$(python3 -I "$X" "$SRC/releves/piege.patch" "$SAM" a412cfa 2>&1)
[ $? -ne 0 ] && [ ! -e "$SRC/releves/piege.patch" ] && [[ $e == *"dans le dépôt"* ]] && OK "C sortie dans le dépôt refusée" || KO "C $e"
e=$(python3 -I "$X" "$SRC" "$SAM" a412cfa 2>&1)
[ $? -ne 0 ] && [[ $e == *"dans le dépôt"* ]] && OK "C racine du dépôt refusée" || KO "C racine : $e"

echo "== $ok OK, $ko KO (test-correctif-hub)"
[ "$ko" = 0 ]

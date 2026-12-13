#!/bin/bash
# test-seance-052-1.sh : essai à vide du paquet de la séance de relevés 052-1
# (scripts/telephone/seance-052-1), dans WSL, contre de faux fichiers.
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12.
#
#   bash scripts/test-seance-052-1.sh PAQUET
#
# PAQUET : le dossier « paquet » fait par construire.sh. Lancé sous
# « unshare -r » (root dans un espace de noms, sans droit réel) : rien ne
# touche le PC. Quelques secondes.
set -u
PAQ=$(cd "${1:?usage : test-seance-052-1.sh PAQUET}" && pwd)
REPO=$(cd "$(dirname "$0")/.." && pwd)
ZMESURE=$REPO/devices/samsung-beyond1lte/overlay/usr/local/sbin/zmesure-b1lte
if [ "$(id -u)" != 0 ]; then exec unshare -r bash "$0" "$@"; fi
T=$(mktemp -d /tmp/test-seance-052-1.XXXXXX)
ok=0 ko=0
OK() { ok=$((ok + 1)); echo "OK  $*"; }
KO() { ko=$((ko + 1)); echo "KO  $*"; }
verifie() { local m=$1; shift; if "$@" >/dev/null 2>&1; then OK "$m"; else KO "$m"; fi; }
refuse() { local m=$1; shift; if "$@" >/dev/null 2>&1; then KO "$m (accepté)"; else OK "$m"; fi; }

# --- faux programmes : chaque appel est noté ---
F=$T/faux; mkdir -p "$F" "$T/zbatt" "$T/maison"
cat > "$F/devmem" <<'EOF'
#!/bin/sh
echo "devmem $*" >> "$JOURNAL_FAUX"
[ $# -eq 2 ] || { echo "ECRITURE devmem $*" >> "$JOURNAL_FAUX"; exit 1; }
echo 0x00000001
EOF
cat > "$F/i2ctransfer" <<'EOF'
#!/bin/sh
echo "i2ctransfer $*" >> "$JOURNAL_FAUX"
case $5 in r2) echo "0x34 0x12" ;; *) echo 0x5a ;; esac
EOF
cat > "$F/journalctl" <<'EOF'
#!/bin/sh
echo "journalctl $*" >> "$JOURNAL_FAUX"
case "$*" in
*--list-boots*-q*) echo " 0 abc 2026-12-12" ;;
*--list-boots*) echo "IDX BOOT ID FIRST"; echo "  0 abc 2026-12-12" ;;
*) echo "[   14.300000] $(cat /proc/sys/kernel/hostname) kernel: zboot|pre-root: essai aa:bb:cc:dd:ee:ff"
   echo "Startup finished in 14.5s (kernel) + 2min 30.9s (userspace) = 2min 45.4s." ;;
esac
EOF
cat > "$F/systemctl" <<'EOF'
#!/bin/sh
echo "systemctl $*" >> "$JOURNAL_FAUX"
case "$*" in *is-system-running*) echo running ;; *--failed*) ;; *is-enabled*) echo disabled; exit 1 ;; *is-active*) echo inactive; exit 3 ;; *) echo "faux systemctl $*" ;; esac
EOF
cat > "$F/systemd-analyze" <<'EOF'
#!/bin/sh
echo "Startup finished in 14.5s (kernel) + 1min 0.1s (userspace) = 1min 14.6s"
EOF
cp "$ZMESURE" "$F/zmesure-b1lte"
chmod 755 "$F"/*
export JOURNAL_FAUX=$T/appels.log
: > "$JOURNAL_FAUX"
export SEANCE_CHEMIN=$F:/usr/sbin:/usr/bin:/sbin:/bin SEANCE_ZBATT=$T/zbatt SEANCE_MAISON=$T/maison
export SUDO_USER=root SUDO_UID=0 SUDO_GID=0
export PATH=$SEANCE_CHEMIN

# --- 1. syntaxe ---
for f in "$PAQ"/*.sh "$PAQ"/tiers/*; do verifie "bash -n ${f#$PAQ/}" bash -n "$f"; done
for f in "$PAQ"/garde/*; do verifie "sh -n ${f#$PAQ/}" sh -n "$f"; done

# --- 2. les gardes seules ---
G=$PAQ/garde
export VRAI_DEVMEM=$F/devmem VRAI_I2CTRANSFER=$F/i2ctransfer
verifie "devmem : lecture CMGP 0x15c30930" "$G/devmem" 0x15c30930 32
verifie "devmem : lecture en décimal (forme de zbt-b1lte)" "$G/devmem" $((0x15c30930)) 32
verifie "devmem : TMU TOP" "$G/devmem" 0x10090000 32
refuse "devmem : écriture (3 arguments)" "$G/devmem" 0x15c30930 32 0x1
refuse "devmem : largeur 8" "$G/devmem" 0x15c30930 8
refuse "devmem : un seul argument" "$G/devmem" 0x15c30930
refuse "devmem : bloc hors liste (0x15860000 ? non : 0x1586 permis) 0x11000000" "$G/devmem" 0x11000000 32
refuse "devmem : sboot ou UFS, 0x13100000" "$G/devmem" 0x13100000 32
refuse "devmem : caractères" "$G/devmem" '0x1;rm' 32
verifie "i2ctransfer : 0x66:0x00 r1" "$G/i2ctransfer" -y 5 w1@0x66 0x00 r1
verifie "i2ctransfer : 0x36:0x06 r2" "$G/i2ctransfer" -y 5 w1@0x36 0x06 r2
verifie "i2ctransfer : 0x25:0x06 r1" "$G/i2ctransfer" -y 5 w1@0x25 0x06 r1
refuse "i2ctransfer : 0x66:0x22 INTSRC" "$G/i2ctransfer" -y 5 w1@0x66 0x22 r1
refuse "i2ctransfer : 0x66:0x24 SYSTEM_INT" "$G/i2ctransfer" -y 5 w1@0x66 0x24 r1
refuse "i2ctransfer : 0x69:0xb0 CHG_INT" "$G/i2ctransfer" -y 5 w1@0x69 0xb0 r1
for r in 0x02 0x03 0x04 0x05; do refuse "i2ctransfer : 0x25:$r" "$G/i2ctransfer" -y 5 w1@0x25 $r r1; done
refuse "i2ctransfer : écriture w2" "$G/i2ctransfer" -y 5 w2@0x66 0x02 0x01
refuse "i2ctransfer : r2 hors jauge" "$G/i2ctransfer" -y 5 w1@0x66 0x00 r2
refuse "i2ctransfer : -f" "$G/i2ctransfer" -f 5 w1@0x66 0x00 r1
refuse "i2ctransfer : autre adresse 0x67" "$G/i2ctransfer" -y 5 w1@0x67 0x00 r1
refuse "i2ctransfer : 6 arguments" "$G/i2ctransfer" -y 5 w1@0x66 0x00 r1 x
for n in i2cset i2cget modprobe insmod rmmod mount umount losetup blockdev dd btattach btmgmt; do
	refuse "refus : $n" "$G/$n" -y 1 2 3
done
unset VRAI_DEVMEM VRAI_I2CTRANSFER

# --- 3. étape 1, sans bus i2c (le relevé du MAX77705 refuse proprement) ---
P=$T/releve-052; cp -a "$PAQ" "$P"
echo 1 > "$T/zbatt/online"; echo 80 > "$T/zbatt/capacity"; echo Charging > "$T/zbatt/status"
bash "$P/etape1-cable.sh" > "$T/etape1.out" 2>&1
verifie "étape 1 : fin" grep -q "FIN DE L'ÉTAPE 1" "$T/etape1.out"
for f in 1.0-contexte 1a-max77705-cable 1b-bt-lire 1c-zmesure-cable 1c-systeme-cable 1d-demarrage-avant 1e-fonds; do
	verifie "étape 1 : $f.txt" test -s "$P/sortie/$f.txt"
done
verifie "étape 1 : MAX77705 refuse sans bus 15d60000" grep -q "bus 15d60000.i2c introuvable" "$P/sortie/1a-max77705-cable.txt"
verifie "étape 1 : zbt lire a tourné" grep -q "CMGP EINT ouverts" "$P/sortie/1b-bt-lire.txt"
verifie "étape 1 : zbt lire, code 0" grep -q "code de sortie : 0" "$P/sortie/1b-bt-lire.txt"
verifie "étape 1 : EFS non lue" grep -q "adresse : introuvable" "$P/sortie/1b-bt-lire.txt"
refuse "étape 1 : aucun REFUS de garde" grep -rq "REFUS" "$P/sortie/1b-bt-lire.txt" "$P/sortie/1c-zmesure-cable.txt"
verifie "étape 1 : 3 mesures zmesure" test "$(($(wc -l < "$P/sortie/mesures-cable/mesures.csv") - 1))" = 3
verifie "étape 1 : MAC masquée" grep -q "xx:xx:xx:xx:xx:xx" "$P/sortie/1d-demarrage-avant.txt"
refuse "étape 1 : aucune MAC en clair" grep -rqiE "aa:bb:cc:dd:ee:ff" "$P/sortie"
H=$(cat /proc/sys/kernel/hostname)
refuse "étape 1 : nom de machine masqué" grep -rqw -- "$H" "$P/sortie"
verifie "étape 1 : rien écrit hors de la séance (devmem toujours à 2 arguments)" sh -c "! grep -q ECRITURE '$JOURNAL_FAUX'"
verifie "étape 1 : devmem appelé (zbt et zmesure passent par la garde)" grep -q "^devmem 0x15c30" "$JOURNAL_FAUX"

# --- 4. relevé du MAX77705 sur un faux bus (copie du script, chemins remplacés) ---
mkdir -p "$T/sys/i2c-7/dev15d60000.i2c" "$T/dev"
ln -s "$T/sys/i2c-7/dev15d60000.i2c" "$T/sys/i2c-7-lien"
mkdir -p "$T/sysbus" && ln -s "$T/sys/15d60000.i2c/i2c-7" "$T/sysbus/i2c-7" && mkdir -p "$T/sys/15d60000.i2c/i2c-7"
: > "$T/dev/i2c-7"
sed -e "s#/sys/bus/i2c/devices#$T/sysbus#g" -e "s#/dev/i2c-#$T/dev/i2c-#g" "$P/tiers/releve-max77705.sh" > "$T/max-faux.sh"
: > "$JOURNAL_FAUX"
( cd "$T" && PATH=$P/garde:$SEANCE_CHEMIN VRAI_I2CTRANSFER=$F/i2ctransfer bash "$T/max-faux.sh" cable ) > "$T/max.out" 2>&1
verifie "MAX77705 : relevé fait sur le faux bus" grep -q "==== FIN" "$T/max.out"
refuse "MAX77705 : aucun refus de la garde" grep -q REFUS "$T/max.out"
refuse "MAX77705 : aucun « ?? »" grep -q '??' "$T/max.out"
verifie "MAX77705 : toutes les lectures sont w1@…r1|r2" sh -c "! grep -v -E '^i2ctransfer -y 7 w1@0x(66|69|36|25) 0x[0-9a-f]{2} r[12]\$' '$JOURNAL_FAUX'"
for r in 0x66\ 0x22 0x66\ 0x24 0x69\ 0xb0 0x25\ 0x02 0x25\ 0x03 0x25\ 0x04 0x25\ 0x05; do
	set -- $r; refuse "MAX77705 : $1:$2 jamais lu" grep -q "w1@$1 $2 " "$JOURNAL_FAUX"
done
verifie "MAX77705 : 80 lectures" test "$(wc -l < "$JOURNAL_FAUX")" = 80

# --- 5. étape 2 : refus avec câble, puis sans câble (attentes réduites) ---
: > "$JOURNAL_FAUX"
SEANCE_ATTENTE=0 SEANCE_PAS=0 SEANCE_N=3 bash "$P/sans-cable.sh" > "$T/etape2-cable.out" 2>&1
verifie "étape 2 : refuse si le câble est branché" grep -q "ARRÊT : le chargeur voit encore" "$T/etape2-cable.out"
echo 0 > "$T/zbatt/online"; echo Discharging > "$T/zbatt/status"
SEANCE_ATTENTE=0 SEANCE_PAS=0 SEANCE_N=3 bash "$P/sans-cable.sh" > "$T/etape2.out" 2>&1
verifie "étape 2 : TERMINÉ" grep -q "TERMINÉ" "$P/sortie/2-sans-cable.txt"
verifie "étape 2 : 3 mesures" test "$(($(wc -l < "$P/sortie/mesures-sans-cable/mesures.csv") - 1))" = 3
verifie "étape 2 : résumé zmesure" grep -q "Mesures sur 15m" "$P/sortie/2-sans-cable.txt"
verifie "étape 2 : relevés système début et fin" test -s "$P/sortie/2c-systeme-fin.txt"
verifie "étape 2 : MAX77705 sans-cable tenté" test -s "$P/sortie/2a-max77705-sans-cable.txt"

# --- 6. étape 3 : archive relisible ---
echo 1 > "$T/zbatt/online"
bash "$P/etape3-apres-redemarrage.sh" > "$T/etape3.out" 2>&1
verifie "étape 3 : fin" grep -q "FIN DE LA SÉANCE" "$T/etape3.out"
sed -n '/^=== DEBUT ARCHIVE$/,/^=== FIN ARCHIVE$/p' "$T/etape3.out" | sed '1d;$d' | base64 -d > "$T/archive.tgz" 2>/dev/null
s=$(sed -n 's/^sha256 \([0-9a-f]*\) .*/\1/p' "$T/etape3.out")
verifie "étape 3 : empreinte de l'archive" test "$(sha256sum < "$T/archive.tgz" | cut -d' ' -f1)" = "$s"
verifie "étape 3 : archive complète" sh -c "tar -tzf '$T/archive.tgz' | grep -q 3x-comparaisons.txt && tar -tzf '$T/archive.tgz' | grep -q 2-sans-cable.txt && tar -tzf '$T/archive.tgz' | grep -q 1e-fonds.txt"
verifie "étape 3 : comparaisons" grep -q "identiques" "$P/sortie/3x-comparaisons.txt"
refuse "étapes : aucun REFUS de garde dans la sortie" grep -rq "garde .*REFUS" "$P/sortie"

# --- 7. relecture statique : aucune écriture dans les scripts de la séance ---
for f in "$PAQ"/*.sh; do
	sed 's/#.*//' "$f" > "$T/code"
	refuse "${f##*/} : ni i2cset, ni modprobe, ni insmod, ni bind, ni dd" grep -nE '(^|[^a-z_/-])(i2cset|modprobe|insmod|rmmod|dd|losetup|btattach)([^a-z_-]|$)|/bind|unbind|>[[:space:]]*/(sys|proc)/|>[[:space:]]*/dev/[^n]' "$T/code"
	refuse "${f##*/} : devmem jamais à 3 arguments" grep -nE 'devmem[^|;]* 32 +0x' "$T/code"
	refuse "${f##*/} : pas de mount" grep -nE '(^|[[:space:];(])mount ' "$T/code"
done
echo "BILAN : $ok OK, $ko KO"
rm -rf "${T:?}"
[ "$ko" = 0 ]

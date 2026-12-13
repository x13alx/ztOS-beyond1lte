#!/bin/bash
# test-parties-052-modem.sh : essai à vide de la partie MODEM de la séance
# groupée de la 0.5.2 (scripts/telephone/parties-052/modem/modem.sh), contre
# un FAUX MODEM. Tourne pour de vrai : le lanceur de l'image
# (devices/samsung-beyond1lte/overlay/usr/local/sbin/zmodemd-b1lte, par ses
# variables ZM_*) et le code de zmodemd (scripts/faux-zmodemd-052.py : vrai
# Demon, Nv, copie_nv, cherche_partition ; faux matériel et faux CP). Faux :
# systemctl (start, stop, is-active, kill de l'unité zmodemd-b1lte@), journal
# (de l'unité et du noyau), insmod, blockdev --getro, mount, modinfo, /sys,
# /dev, /proc. Écrit pour ztOS beyond1lte, 2026-12-12.
# Dans WSL (Python) : bash scripts/test-parties-052-modem.sh. Sans root.
set -u
ICI=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d /tmp/parties-modem.XXXXXX)
# fin : seulement les faux démons de CET essai (pid notés), jamais un motif
nettoie() {
	local f p
	for f in "$T"/unit-*.pid; do p=$(cat "$f" 2>/dev/null); [ -n "$p" ] && kill "$p" 2>/dev/null; done
	[ "${GARDE_ESSAI:-0}" = 1 ] && { echo "essai gardé : $T"; return; }
	rm -rf "${T:?}"
}
trap nettoie EXIT
OK=0 KO=0
verifie() { if eval "$2"; then OK=$((OK + 1)); echo "OK $1"; else KO=$((KO + 1)); echo "KO $1"; fi; }
IMEI=356789104321987 IMSI=208150123456789 ICCID=8933150123456789012
KREL=7.3.7-ztos-essai

# --- faux programmes ---
F=$T/faux; mkdir -p "$F"
cp "$ICI/../devices/samsung-beyond1lte/overlay/usr/local/sbin/zmodemd-b1lte" "$F/zmodemd-b1lte"
cat > "$F/modinfo" <<EOF
#!/bin/sh
echo "\${FAUX_VERMAGIC:-$KREL} SMP preempt mod_unload aarch64"
EOF
cat > "$F/insmod" <<'EOF'
#!/bin/sh
echo "$*" >> "$FAUX_T/insmod.log"
R=$PARTIES_RACINE; M=$R/sys/module/zrn_modem_b1lte/parameters
mkdir -p "$M" "$R/dev"
echo -1 > "$M/sys_rev"
for a in "$@"; do case $a in
sim=1) echo Y > "$M/sim"; echo "zrn-modem: sim #1: pmu 0x15860000 <- 0x00000001 (not written)" >> "$FAUX_T/noyau.txt" ;;
sim=0) echo N > "$M/sim"; echo "zrn-modem: hw: pmu 0x15860000 <- 0x00000001" >> "$FAUX_T/noyau.txt" ;;
sys_rev=*) echo $(( ${a#sys_rev=} )) > "$M/sys_rev" ;;
esac; done
for p in umts_boot0 umts_ipc0 umts_rfs0; do ln -sf /dev/null "$R/dev/$p"; done
EOF
cat > "$F/blockdev" <<'EOF'
#!/bin/sh
echo "$*" >> "$FAUX_T/blockdev.log"
[ "$1" = --getro ] || exit 1
cat "$PARTIES_RACINE/sys/class/block/${2##*/}/ro"
EOF
cat > "$F/mount" <<'EOF'
#!/bin/sh
echo "$*" >> "$FAUX_T/mount.log"
cp "$FAUX_T/efs-contenu/nv_data.bin" "$6/nv_data.bin"
EOF
cat > "$F/umount" <<'EOF'
#!/bin/sh
echo "$*" >> "$FAUX_T/mount.log"
rm -f "$1/nv_data.bin"
EOF
# journalctl : -u UNITE -> le journal de l'unité (format short-unix) ; -k -> le noyau
cat > "$F/journalctl" <<'EOF'
#!/bin/sh
u=
while [ $# -gt 0 ]; do [ "$1" = -u ] && u=$2; shift; done
if [ -n "$u" ]; then cat "$FAUX_T/unit-${u#zmodemd-b1lte@}.log" 2>/dev/null; else cat "$FAUX_T/noyau.txt" 2>/dev/null; fi
EOF
# systemctl : l'unité zmodemd-b1lte@MODE (Type=simple) lance le vrai lanceur
cat > "$F/systemctl" <<'EOF'
#!/bin/bash
c=$1; shift
[ "${1:-}" = --quiet ] && shift
[ "${1#--signal=}" != "$1" ] && { s=${1#--signal=}; shift; }
u=${1:-}; m=${u#zmodemd-b1lte@}; P=$FAUX_T/unit-$m.pid
vivant() { local p; p=$(cat "$P" 2>/dev/null); [ -n "$p" ] && kill -0 "$p" 2>/dev/null; }
case $c in
start)
	vivant && exit 0
	rm -f "$P"
	setsid bash -c 'exec > >(while IFS= read -r l; do printf "%(%s)T.000000 hote zmodemd-b1lte[1]: %s\n" -1 "$l"; done >> "$FAUX_T/unit-$1.log") 2>&1 < /dev/null
		zmodemd-b1lte demarrer "$1" & echo $! > "$FAUX_T/unit-$1.pid"; wait' _ "$m" > /dev/null 2>&1 &
	for i in $(seq 1 50); do [ -s "$P" ] && exit 0; sleep 0.1; done; exit 1 ;;
stop)
	p=$(cat "$P" 2>/dev/null); [ -n "$p" ] || exit 0
	kill -TERM "$p" 2>/dev/null
	for i in $(seq 1 100); do kill -0 "$p" 2>/dev/null || { rm -f "$P"; exit 0; }; sleep 0.1; done; exit 1 ;;
is-active) vivant ;;
kill) vivant && kill -"$s" "$(cat "$P")" ;;
*) exit 1 ;;
esac
EOF
cat > "$F/pgrep" <<'EOF'
#!/bin/sh
[ -n "${FAUX_RIVAL:-}" ] && [ "$2" = "$FAUX_RIVAL" ] && { echo 4242; exit 0; }
exit 1
EOF
chmod +x "$F"/*

# --- faux téléphone ---
R=$T/r
racine() {	# un téléphone neuf en 0.5.2 : module pas chargé, rien dans /var, verrou de zufs
	rm -rf "${R:?}"; mkdir -p "$R/dev" "$R/proc/self" "$R/run" "$R/var/lib" "$R/etc" "$R/sys/class/drm/card0-DSI-1" "$R/usr/lib/modules/$KREL/extra"
	: > "$R/proc/self/mounts"; : > "$R/proc/cmdline"
	echo disabled > "$R/sys/class/drm/card0-DSI-1/enabled"
	bloc() { mkdir -p "$R/sys/class/block/$1"; printf 'MAJOR=8\nDEVNAME=%s\nPARTNAME=%s\n' "$1" "$2" > "$R/sys/class/block/$1/uevent"; echo "$3" > "$R/sys/class/block/$1/size"; echo "$4" > "$R/sys/class/block/$1/ro"; }
	bloc sda5 boot 131072 0
	bloc sda20 radio 102400 1
	bloc sda21 efs 40960 1
	bloc sda22 sec_efs 40960 1
	bloc sda23 cpefs 12288 1
	cp "$T/radio.img" "$R/dev/sda20"
	cp "$T/efs.img" "$R/dev/sda21"
	echo fauxmodule > "$R/usr/lib/modules/$KREL/extra/zrn-modem-b1lte.ko"
	: > "$T/noyau.txt"; : > "$T/insmod.log"; : > "$T/blockdev.log"; : > "$T/mount.log"; rm -f "$T"/unit-*
}
redemarre() {	# ce que fait un redémarrage : module retiré, /run vidé, unité arrêtée
	local f p
	for f in "$T"/unit-*.pid; do p=$(cat "$f" 2>/dev/null); [ -n "$p" ] && kill "$p" 2>/dev/null; done
	sleep 0.3
	rm -rf "${R:?}/sys/module" "$R/dev/umts_"* "$R/run"/*; rm -f "$T"/unit-*; : > "$T/insmod.log"; : > "$T/noyau.txt"
}
python3 -I - "$ICI" "$T" "$IMEI" <<'EOF'
import importlib.util, os, sys
ici, t, imei = sys.argv[1:]
spec = importlib.util.spec_from_file_location('tz', os.path.join(ici, 'test-zmodemd.py'))
tz = importlib.util.module_from_spec(spec); spec.loader.exec_module(tz)
tz.TOC = [x if x[0] != 'NV' else ('NV', 0, 0x45600000, 0x100000) for x in tz.TOC]
os.rename(tz.fausse_radio(t), os.path.join(t, 'radio.img'))
os.makedirs(os.path.join(t, 'efs-contenu'))
with open(os.path.join(t, 'efs-contenu', 'nv_data.bin'), 'wb') as f:
    f.write((imei.encode() * 70000)[:0x100000])
with open(os.path.join(t, 'efs.img'), 'wb') as f:
    f.write(os.urandom(4096))
EOF

# --- le paquet, comme pour la séance groupée ---
bash "$ICI/telephone/parties-052/construire-parties.sh" "$T/p" > "$T/construire.txt" 2>&1
verifie "construire : paquet fait, sans zmodemd ni module (ceux de l'image)" '[ -s "$T/p/SHA256SUMS" ] && [ -x "$T/p/modem/modem.sh" ] && [ ! -e "$T/p/modem/zmodemd" ] && ! ls "$T/p/modem" | grep -q "\.ko$"'
verifie "construire : gardes posées (insmod, blockdev, dd refusés)" '[ -x "$T/p/garde/insmod" ] && [ -x "$T/p/garde/blockdev" ] && [ -x "$T/p/garde/dd" ]'

S=$T/p/sortie
export FAUX_T=$T PARTIES_ESSAI=1 PARTIES_RACINE=$R PARTIES_CHEMIN=$F:$PATH \
	PARTIES_ZMODEMD="python3 -I $ICI/faux-zmodemd-052.py" PARTIES_UNAME_R=$KREL \
	PARTIES_POIGNEE_MIN=1 PARTIES_DELAI_INSCRIT=20 PARTIES_DELAI_SIGNAL=10 PARTIES_DELAI_EN_LIGNE=20 \
	PARTIES_DELAI_CARTE=20 PARTIES_DELAI_SIM=30 FAUX_POIGNEE=2 \
	ZM_CMDLINE=$R/proc/cmdline ZM_SYS=$R/sys ZM_DEV=$R/dev ZM_ETAT=$R/var/lib/zmodem ZM_MODULES=$R/usr/lib/modules \
	ZM_KREL=$KREL ZM_DEMON=$ICI/faux-zmodemd-052.py ZM_INSMOD=$F/insmod ZM_BLOCKDEV=$F/blockdev ZM_SYNC=true \
	ZM_KMSG=/dev/null ZM_ATTENTE=5
lance() { FAUX_MODEM=$1 bash "$T/p/modem/modem.sh" "${@:2}" > "$T/console.txt" 2>&1; }
verdict() { tail -n 2 "$S/$1.txt" | head -n 1; }
fini() { [ "$(tail -n 1 "$S/$1.txt")" = FIN ] && grep -q "^== verdict : $1 $2 : " "$S/$1.txt"; }
actif() { local p; p=$(cat "$T/unit-$1.pid" 2>/dev/null); [ -n "$p" ] && kill -0 "$p" 2>/dev/null; }
statut() { sed -n "s/^$1=//p" "$R/run/ztoscorenetworking/status" 2>/dev/null; }

# ---------- prepare ----------
racine
lance conforme prepare; rc=$?
verifie "prepare : CONFORME, code 0" 'fini modem-prepare CONFORME && [ $rc = 0 ]'
verifie "prepare : T1 TOC lue, NV 1048576, pas de copie d'origine" 'grep -q "T1 : TOC lue sur radio, NV de 1048576 octets" "$S/modem-prepare.txt"'
verifie "prepare : verrous de zufs constatés, rien mis en lecture seule ni en écriture" 'grep -q "radio, efs, sec_efs, cpefs : trouvées par leur nom" "$S/modem-prepare.txt" && ! grep -q -- "--setro\|--setrw" "$T/blockdev.log"'
verifie "prepare : état du lanceur de l'image montré" 'grep -q "efs sda21 lecture_seule=oui" "$S/modem-prepare.txt"'
verifie "prepare : T3 copie d'origine faite, octets d'EFS" 'cmp -s "$R/var/lib/zmodem/nv/origine.bin" "$T/efs-contenu/nv_data.bin"'
verifie "prepare : EFS lu par le seul montage permis (ro,noload), puis démonté" 'grep -q "^-t ext4 -o ro,noload,nosuid,nodev,noexec $R/dev/sda21 $R/run/zmodemd/efs$" "$T/mount.log" && grep -q "^$R/run/zmodemd/efs$" "$T/mount.log"'
verifie "prepare : EFS inchangé, empreinte jamais affichée" 'cmp -s "$R/dev/sda21" "$T/efs.img" && grep -q "EFS identique avant et après" "$S/modem-prepare.txt" && ! grep -q "$(sha256sum < "$T/efs.img" | cut -c1-16)" "$S/modem-prepare.txt"'
verifie "prepare : copie de travail contrôlée (verifie)" 'grep -q "zmodemd verifie : copie de travail contrôlée" "$S/modem-prepare.txt" && [ -s "$R/var/lib/zmodem/nv/nv_data.bin" ]'
verifie "prepare : T1 n'a rien laissé dans /var (dossier vide de /run)" '[ -d "$R/run/zseance-modem/t1-vide" ] && [ "$(cd "$R/var/lib/zmodem" && find . -type f | sort | tr "\n" " ")" = "./nv/nv_data.bin ./nv/nv_data.bin.md5 ./nv/origine.bin ./nv/origine.bin.md5 " ]'
verifie "prepare : aucun module chargé, aucune unité" '[ ! -s "$T/insmod.log" ] && ! ls "$T"/unit-* >/dev/null 2>&1'
lance conforme prepare
verifie "prepare relancé : CONFORME, « déjà préparé », origine inchangée" 'fini modem-prepare CONFORME && grep -q "déjà préparé" "$S/modem-prepare.txt" && cmp -s "$R/var/lib/zmodem/nv/origine.bin" "$T/efs-contenu/nv_data.bin"'
verifie "prepare relancé : l'ancien fichier gardé à côté" '[ "$(ls "$S" | grep -c "^modem-prepare.txt.")" -ge 1 ]'
echo x > "$R/var/lib/zmodem/SEC_EFS.img"
lance conforme prepare; rc=$?
verifie "T2 : contenu inattendu dans /var/lib/zmodem : ARRET, rien effacé" 'fini modem-prepare ARRET && [ -e "$R/var/lib/zmodem/SEC_EFS.img" ] && grep -q "SEC_EFS.img 2" "$S/modem-prepare.txt" && [ $rc = 1 ]'
racine; echo 0 > "$R/sys/class/block/sda21/ro"
lance conforme prepare
verifie "efs pas en lecture seule (verrou absent) : ARRET, pas de copie, rien changé" 'fini modem-prepare ARRET && grep -q "efs (sda21) n.est pas en lecture seule" "$S/modem-prepare.txt" && [ ! -e "$R/var/lib/zmodem/nv/origine.bin" ] && [ "$(cat "$R/sys/class/block/sda21/ro")" = 0 ]'
racine; echo 100000 > "$R/sys/class/block/sda20/size"
lance conforme prepare
verifie "règle 12 : radio de mauvaise taille : ARRET" 'fini modem-prepare ARRET && [ ! -e "$R/var/lib/zmodem/nv/origine.bin" ]'
racine; mkdir -p "$R/sys/class/block/sdb3"; printf 'PARTNAME=efs\n' > "$R/sys/class/block/sdb3/uevent"; echo 40960 > "$R/sys/class/block/sdb3/size"; echo 1 > "$R/sys/class/block/sdb3/ro"
lance conforme prepare
verifie "règle 12 : deux partitions efs : ARRET, pas de copie" 'fini modem-prepare ARRET && [ ! -e "$R/var/lib/zmodem/nv/origine.bin" ]'
racine
FAUX_RIVAL=cbd lance conforme prepare
verifie "propriétaire unique : cbd tourne : ARRET" 'fini modem-prepare ARRET && grep -q "déjà tenu par : cbd" "$S/modem-prepare.txt"'

# ---------- gardes, usage ----------
verifie "garde : dd refusé" '! PATH=$T/p/garde:$PATH dd if=/dev/zero of=/dev/null count=1 2>/dev/null'
verifie "garde : insmod direct refusé" '! PATH=$T/p/garde:$PATH insmod /x.ko 2>/dev/null'
verifie "garde : mount d'autre chose refusé" '! PARTIES_EFS=$R/dev/sda21 VRAI_MOUNT=$F/mount "$T/p/garde/mount" -t ext4 -o rw $R/dev/sda21 $R/run/zmodemd/efs 2>/dev/null'
verifie "garde : mount d'une autre partition refusé" '! PARTIES_EFS=$R/dev/sda21 VRAI_MOUNT=$F/mount "$T/p/garde/mount" -t ext4 -o ro,noload,nosuid,nodev,noexec $R/dev/sda5 $R/run/zmodemd/efs 2>/dev/null'
verifie "garde : umount d'autre chose refusé" '! VRAI_UMOUNT=$F/umount "$T/p/garde/umount" /data 2>/dev/null'
verifie "usage : reel sans le mot demarrer-modem refusé (code 2)" 'lance conforme reel; [ $? = 2 ]'
verifie "usage : reel 0xae sans accord-0xae refusé (code 2)" 'lance conforme reel demarrer-modem 0xae; [ $? = 2 ]'

# ---------- sim : T4 ----------
racine; lance conforme prepare
lance sim sim; rc=$?
verifie "T4 : CONFORME" 'fini modem-sim CONFORME && [ $rc = 0 ]'
verifie "T4 : par l'unité de l'image, module en simulation (sim=1 seul)" '[ "$(cat "$T/insmod.log")" = "$R/usr/lib/modules/$KREL/extra/zrn-modem-b1lte.ko sim=1" ] && grep -q "zmodemd-b1lte@sim démarrée" "$S/modem-sim.txt"'
verifie "T4 : échec à la poignée de main, après une attente" 'grep -q "T4 : échec à la poignée de main" "$S/modem-sim.txt" && grep -q "T4 : la poignée de main attend [1-9]" "$S/modem-sim.txt"'
verifie "T4 : écritures simulées, aucune réelle" 'grep -q "écritures simulées au journal du noyau" "$S/modem-sim.txt" && grep -q "aucune écriture réelle" "$S/modem-sim.txt"'
verifie "T4 : unité arrêtée à la fin, redémarrage demandé" '! actif sim && grep -q "REDÉMARRER" "$S/modem-sim.txt"'
lance sim sim
verifie "T4 relancé sans redémarrage : ARRET (jamais de rmmod)" 'fini modem-sim ARRET && grep -q "redémarre d.abord" "$S/modem-sim.txt"'
lance conforme reel demarrer-modem
verifie "reel après sim sans redémarrage : ARRET" 'fini modem-reel ARRET && [ "$(grep -c . "$T/insmod.log")" = 1 ]'

# ---------- reel : T5 à T8 ----------
redemarre
lance conforme reel demarrer-modem; rc=$?
verifie "reel : CONFORME" 'fini modem-reel CONFORME && [ $rc = 0 ]'
verifie "reel : par l'unité de l'image, module réel, sys_rev 0xaa du lanceur" '[ "$(cat "$T/insmod.log")" = "$R/usr/lib/modules/$KREL/extra/zrn-modem-b1lte.ko sim=0 sys_rev=0xaa" ] && grep -q "module en réel (sim=N, sys_rev=170)" "$S/modem-reel.txt"'
verifie "T5 : en ligne, poignée de main 0xa00d / 0xaf00, fichiers servis" 'grep -q "T5 : réponses 0xa00d et 0xaf00" "$S/modem-reel.txt" && grep -q "T5 : demandes de fichiers servies" "$S/modem-reel.txt"'
verifie "T6 : carte prête, MCC+MNC 20815, lectures appariées" 'grep -q "T6 : MCC+MNC de la carte 20815 ; lectures 05:05 appariées" "$S/modem-reel.txt"'
verifie "T7 : inscrit home 4G" 'grep -q "T7 : inscrit (home, 4G)" "$S/modem-reel.txt" && [ "$(statut registered)" = home ]'
verifie "T8 : barres publiées et dBm relevés" 'grep -q "T8 : [1-5] barre(s) publiée(s) ; RSRP -85 dBm" "$S/modem-reel.txt"'
verifie "reel : l'unité reste en marche pour T9 et T10" 'actif reel'
verifie "reel : verdict d'une ligne complet" 'verdict modem-reel | grep -q "T5 en ligne (0x900d->0xa00d 0x9f00->0xaf00) ; T6 carte ready, réseau 20815 ; T7 home 4G.* ; T8 [1-5] barre"'

# ---------- T9 ----------
lance conforme reprise; rc=$?
verifie "T9 reprise : CONFORME, CP redémarré, de nouveau inscrit, unité en marche" 'fini modem-reprise CONFORME && grep -q "T9 : de nouveau inscrit" "$S/modem-reprise.txt" && actif reel'
( for i in $(seq 1 60); do grep -q "RETIRE le tiroir" "$S/modem-tiroir.txt" 2>/dev/null && { touch "$R/run/faux-tiroir"; break; }; sleep 0.5; done ) &
lance conforme tiroir; rc=$?
wait
verifie "T9 tiroir : CONFORME, redémarrage par le tiroir, de nouveau inscrit" 'fini modem-tiroir CONFORME && grep -q "tiroir de la carte : nouveau demarrage" "$S/modem-tiroir.txt" && grep -q "T9 : de nouveau inscrit" "$S/modem-tiroir.txt"'

# ---------- T10 ----------
lance conforme mesures 0
verifie "T10 : CONFORME, réveils et processeur relevés" 'fini modem-mesures CONFORME && grep -q "^reveils_modem " "$S/modem-mesures.txt" && grep -q "processeur_ms" "$S/modem-mesures.txt"'

# ---------- arret ----------
lance conforme arret
verifie "arret : CONFORME, unité arrêtée, état « arrete »" 'fini modem-arret CONFORME && ! actif reel && [ "$(statut modem)" = arrete ]'

# ---------- écarts ----------
redemarre
lance refus reel demarrer-modem; rc=$?
verifie "inscription refusée : ECART (T7), cause relevée, unité gardée" 'fini modem-reel ECART && grep -q "T7 : pas inscrit" "$S/modem-reel.txt" && grep -q "cause 15" "$S/modem-reel.txt" && actif reel && [ $rc = 1 ]'
lance refus arret
redemarre
lance panne reel demarrer-modem
verifie "modem jamais en ligne : ARRET (T5), unité arrêtée" 'fini modem-reel ARRET && grep -q "T5 : modem pas en ligne" "$S/modem-reel.txt" && ! actif reel'
redemarre
lance absente reel demarrer-modem
verifie "carte absente : ARRET (T6), aucun code envoyé, unité arrêtée" 'fini modem-reel ARRET && grep -q "T6 : carte « absent »" "$S/modem-reel.txt" && ! actif reel'
redemarre
lance conforme reel demarrer-modem 0xae accord-0xae
verifie "T11 : module chargé avec 0xae par la partie, puis l'unité @reel le garde" 'fini modem-reel-0xae CONFORME && [ "$(cat "$T/insmod.log")" = "$R/usr/lib/modules/$KREL/extra/zrn-modem-b1lte.ko sim=0 sys_rev=0xae" ] && grep -q "module deja charge (sim=N)" "$T/unit-reel.log"'
lance conforme arret
redemarre
FAUX_VERMAGIC=7.3.7-autre lance conforme reel demarrer-modem
verifie "module de l'image d'un autre noyau : ARRET avant toute unité" 'fini modem-reel ARRET && grep -q "construit pour « 7.3.7-autre »" "$S/modem-reel.txt" && [ ! -s "$T/insmod.log" ] && ! ls "$T"/unit-* >/dev/null 2>&1'
cp "$T/p/masque.sed" "$T/masque.sauve"; echo "# altere" >> "$T/p/masque.sed"
lance conforme prepare
verifie "paquet altéré : ARRET (sommes fausses)" 'fini modem-prepare ARRET && grep -q "sommes du paquet fausses" "$S/modem-prepare.txt"'
cp "$T/masque.sauve" "$T/p/masque.sed"

# ---------- règle 3, fin de fichier, verdicts ----------
tout=$(cat "$S"/*.txt "$S"/*.txt.* 2>/dev/null)
verifie "aucune identité dans les sorties (IMEI, IMSI, ICCID, cellule, LAC)" '! grep -qE "$IMEI|$IMSI|$ICCID|${IMSI:5}|1a2b3c4|27439044|5e5e|24158" <<<"$tout"'
verifie "aucune suite de 9 chiffres dans les sorties" '! grep -qE "[0-9]{9,}" <<<"$tout"'
verifie "le dossier de la séance dans /run est en 0700" '[ "$(stat -c %a "$R/run/zseance-modem")" = 700 ]'
verifie "chaque fichier finit par un verdict puis FIN" 'for f in "$S"/modem-*.txt*; do [ "$(tail -n 1 "$f")" = FIN ] && tail -n 2 "$f" | head -n 1 | grep -q "^== verdict : " || exit 1; done'
verifie "verdicts.txt : une ligne par lancement" '[ "$(grep -c "^== verdict : modem-" "$S/verdicts.txt")" -ge 20 ]'
verifie "rien d'écrit dans /etc du faux téléphone" '[ -z "$(ls -A "$R/etc")" ]'
echo "== $OK OK, $KO KO"
[ "$KO" = 0 ]

#!/bin/sh
# Test à vide de kernel/beyond1lte/zvendor-firmware-b1lte.sh (2026-11-22), dans
# WSL. Aucun vrai micrologiciel, aucun vrai disque : un faux VENDOR (fichiers
# de quelques octets), de faux losetup / blockdev / mount / umount / zsuper
# qui notent leurs appels.
#
#   a  faux VENDOR monté (ZVF_VENDOR) : les 22 fichiers copiés sous leurs
#      noms cibles (19 du Wi-Fi et du son ; 0.5 : les 3 .hcd Bluetooth du
#      BCM4375B1 dans brcm/, tels quels, aucun brcm/BCM.hcd), nvram sans CR,
#      droits 0644, code 0
#   b  deuxième passage : rien ne manque, rien n'est réécrit, code 0
#   c  une empreinte différente : ce fichier NON copié, les autres oui, code 1
#   d  un fichier absent de VENDOR : code 1
#   e  sans argument : code 2
#   f  chemin complet (faux /sys, faux outils ; 2026-12-12, partition vendor
#      à part) : PARTNAME=vendor, taille, lecture seule vérifiée AVANT
#      mount -t ext4 -o ro,noload, umount ; ni losetup ni zsuper ; 22
#      fichiers, aucun .brut ni .new restant (copie vérifiée)
#   k  firmware_class.path : écrit et relu, inchangé au second passage, posé
#      même si un fichier est refusé ; absent : code 1 ; cible relative : 2
#   g  vendor pas en lecture seule : aucun montage, rien copié, path non posé
#   h  deux PARTNAME=vendor, ou aucune : rien lu ni monté, code 1
#   i  taille de la partition inattendue : rien monté, code 1
#   l  le script ne nomme ni /usr/lib/firmware, ni losetup, ni zsuper, ni rw
#   j  (0.5) les empreintes embarquées des 22 sources sont celles du relevé
#      releves/13-vendor-firmware.sha256 (hors dépôt ; ZVF_RELEVE pour un
#      autre chemin ; sauté s'il est absent) ; aucun .hcd B0
# Modifié le 2026-12-06 (ztOS 0.5, branche bluetooth-05) : les .hcd (a, c, f, j).
# Modifié le 2026-12-12 (forme B) : vendor à part, cible en mémoire (f à l).
# Toujours un faux /sys (ZVF_SYS) : le vrai paramètre path de WSL n'est
# jamais touché.
set -u
cd "$(dirname "$0")/.."
Z=$PWD/kernel/beyond1lte/zvendor-firmware-b1lte.sh
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
FAIL=0
ok() { echo "  ok  $*"; }
ko() { echo "  KO  $*"; FAIL=1; }

SRCS="bcmdhd_sta.bin_b1 nvram.txt_CS01_semco_b1 bcmdhd_clm.blob calliope_dram.bin calliope_dram_2.bin
calliope_sram.bin calliope_sram_2.bin calliope2.dt APDV_AUDIO_SLSI.bin SoundBoosterParam.bin rxse.bin
txse1.bin txse2.bin cs35l40-bot-dsp1-spk-prot.wmfw cs35l40-bot-dsp1-spk-prot.bin
cs35l40-rcv-dsp1-spk-prot.wmfw cs35l40-rcv-dsp1-spk-prot.bin cs35l40-bot-dsp1-spk-prot-calib.bin
cs35l40-rcv-dsp1-spk-prot-calib.bin
bcm4375B1_semco_sem.hcd bcm4375B1_semco.hcd bcm4375B1_murata.hcd"
mkv() {	# faux VENDOR dans $1, empreintes dans $1.sums
	mkdir -p "$1/firmware"
	for f in $SRCS; do printf 'faux %s\r\nligne 2\r\n' "$f" > "$1/firmware/$f"; done
	(cd "$1/firmware" && sha256sum $SRCS) > "$1.sums"
}
count() { find "$1" -type f ! -name '*.new' 2>/dev/null | wc -l; }

echo "a : faux VENDOR monté"
mkv "$T/v"; D=$T/a
mkdir -p "$T/sysa/module/firmware_class/parameters"; : > "$T/sysa/module/firmware_class/parameters/path"
ZVF_SYS=$T/sysa; export ZVF_SYS
OUT=$(ZVF_VENDOR=$T/v ZVF_SUMS=$T/v.sums sh "$Z" "$D" 2>&1); CODE=$?
[ $CODE = 0 ] && ok "a code 0" || ko "a code $CODE [$OUT]"
[ "$(count "$D")" = 22 ] && ok "a 22 fichiers" || ko "a $(count "$D") fichiers"
for f in brcm/brcmfmac4375-pcie.bin brcm/brcmfmac4375-pcie.txt brcm/brcmfmac4375-pcie.clm_blob calliope2.dt; do
	[ -s "$D/$f" ] || ko "a $f absent"
done
for f in bcm4375B1_semco_sem.hcd bcm4375B1_semco.hcd bcm4375B1_murata.hcd; do
	cmp -s "$T/v/firmware/$f" "$D/brcm/$f" || ko "a brcm/$f absent ou modifié"
done
[ ! -e "$D/brcm/BCM.hcd" ] && [ ! -e "$D/brcm/BCM4362A2.hcd" ] && ok "a .hcd copiés tels quels dans brcm/, aucun choisi (ni BCM.hcd ni BCM4362A2.hcd)" || ko "a BCM.hcd ou BCM4362A2.hcd créé"
grep -q "$(printf '\r')" "$D/brcm/brcmfmac4375-pcie.txt" && ko "a CR dans la nvram" || ok "a nvram sans CR"
cmp -s "$T/v/firmware/bcmdhd_sta.bin_b1" "$D/brcm/brcmfmac4375-pcie.bin" && ok "a .bin copié tel quel" || ko "a .bin modifié"
[ "$(stat -c %a "$D/calliope2.dt")" = 644 ] && ok "a droits 0644" || ko "a droits"

echo "b : deuxième passage"
before=$(stat -c %Y "$D/calliope2.dt"); sleep 1
OUT=$(ZVF_VENDOR=$T/v ZVF_SUMS=$T/v.sums sh "$Z" "$D" 2>&1); CODE=$?
[ $CODE = 0 ] && echo "$OUT" | grep -q "rien ne manque" && ok "b rien à faire" || ko "b code $CODE [$OUT]"
[ "$(stat -c %Y "$D/calliope2.dt")" = "$before" ] && ok "b rien réécrit" || ko "b fichier réécrit"

echo "c : une empreinte différente"
cp -r "$T/v" "$T/vc"; cp "$T/v.sums" "$T/vc.sums"; echo modifie >> "$T/vc/firmware/rxse.bin"
OUT=$(ZVF_VENDOR=$T/vc ZVF_SUMS=$T/vc.sums sh "$Z" "$T/c" 2>&1); CODE=$?
[ $CODE = 1 ] && ok "c code 1" || ko "c code $CODE"
[ ! -e "$T/c/rxse.bin" ] && ok "c rxse.bin non copié" || ko "c rxse.bin copié"
[ "$(count "$T/c")" = 21 ] && ok "c les 21 autres copiés" || ko "c $(count "$T/c") fichiers"
echo "$OUT" | grep -q "empreinte inattendue : rxse.bin" && ok "c message" || ko "c message [$OUT]"

echo "d : fichier absent de VENDOR"
cp -r "$T/v" "$T/vd"; rm "$T/vd/firmware/txse2.bin"
OUT=$(ZVF_VENDOR=$T/vd ZVF_SUMS=$T/v.sums sh "$Z" "$T/d" 2>&1); CODE=$?
[ $CODE = 1 ] && echo "$OUT" | grep -q "absent de vendor : txse2.bin" && ok "d code 1, message" || ko "d code $CODE [$OUT]"

echo "e : sans argument"
sh "$Z" >/dev/null 2>&1; [ $? = 2 ] && ok "e code 2" || ko "e"

# --- chemin complet avec faux outils (2026-12-12 : partition vendor à part) ---
B=$T/bin; mkdir -p "$B"; CALLS=$T/calls
for x in losetup zsuper; do
	printf '#!/bin/sh\necho "%s $*" >> %s\nexit 1\n' "$x" "$CALLS" > "$B/$x"
done
cat > "$B/blockdev" <<FIN
#!/bin/sh
echo "blockdev \$*" >> $CALLS
case "\$1" in --getsize64) echo \${FAKE_SIZE:-1153433600} ;; --getro) echo \${FAKE_RO:-1} ;; esac
FIN
cat > "$B/mount" <<FIN
#!/bin/sh
echo "mount \$*" >> $CALLS
eval "dst=\\\${\$#}"; cp -r $T/v/firmware "\$dst/"
FIN
cat > "$B/umount" <<FIN
#!/bin/sh
echo "umount \$*" >> $CALLS
rm -rf "\$1/firmware"
FIN
chmod 755 "$B"/*
mkpart() {	# mkpart SYS DEV PARTNAME
	mkdir -p "$T/$1/class/block/$2"; printf 'DEVNAME=%s\nPARTNAME=%s\n' "$2" "$3" > "$T/$1/class/block/$2/uevent"
}
mkfw() { mkdir -p "$T/$1/module/firmware_class/parameters"; : > "$T/$1/module/firmware_class/parameters/path"; }
mkpart sys1 sda25 system; mkpart sys1 sda26 vendor; mkpart sys1 sda31 userdata; mkfw sys1
mkpart sys2 sda26 vendor; mkpart sys2 sdb1 vendor; mkfw sys2
mkpart sys3 sda25 system; mkfw sys3
runf() { : > "$CALLS"; mkdir -p "$T/run"; : > "$T/$1/module/firmware_class/parameters/path"
	OUT=$(PATH=$B:$PATH ZVF_SYS=$T/$1 ZVF_DEV=/dev ZVF_RUN=$T/run ZVF_SUMS=$T/v.sums sh "$Z" "$2" 2>&1); CODE=$?; }
fwp() { cat "$T/$1/module/firmware_class/parameters/path"; }

echo "f : chemin complet (faux outils)"
runf sys1 "$T/f"
[ $CODE = 0 ] && ok "f code 0" || ko "f code $CODE [$OUT]"
grep -qx "blockdev --getsize64 /dev/sda26" "$CALLS" && ok "f vendor = sda26, par PARTNAME, taille lue" || ko "f taille [$(cat "$CALLS")]"
grep -qx "blockdev --getro /dev/sda26" "$CALLS" && ok "f lecture seule vérifiée" || ko "f getro"
[ "$(grep -E '^(blockdev --getro|mount)' "$CALLS" | head -1 | cut -c1-16)" = "blockdev --getro" ] &&
	ok "f lecture seule vérifiée AVANT le montage" || ko "f ordre getro/mount [$(cat "$CALLS")]"
grep -q "^mount -t ext4 -o ro,noload /dev/sda26 $T/run/zvendor-firmware\." "$CALLS" && ok "f mount ext4 ro,noload" || ko "f mount [$(cat "$CALLS")]"
grep -qE "^(losetup|zsuper)" "$CALLS" && ko "f losetup ou zsuper appelé" || ok "f ni losetup ni zsuper"
grep -q "^umount " "$CALLS" && ok "f démonté" || ko "f pas de umount"
[ "$(count "$T/f")" = 22 ] && ok "f 22 fichiers" || ko "f $(count "$T/f") fichiers"
[ -z "$(find "$T/f" -name '*.brut' -o -name '*.new')" ] && ok "f aucun .brut ni .new restant" || ko "f fichiers de travail restants"
[ -z "$(ls "$T/run")" ] && ok "f point de montage retiré" || ko "f reste dans run"

echo "k : chargeur du noyau dirigé vers la cible"
[ "$(fwp sys1)" = "$T/f" ] && ok "k firmware_class.path = cible" || ko "k path [$(fwp sys1)]"
OUT=$(PATH=$B:$PATH ZVF_SYS=$T/sys1 ZVF_RUN=$T/run ZVF_SUMS=$T/v.sums sh "$Z" "$T/f" 2>&1); CODE=$?
[ $CODE = 0 ] && echo "$OUT" | grep -q "rien ne manque" && [ "$(fwp sys1)" = "$T/f" ] &&
	ok "k second passage : rien recopié, path inchangé" || ko "k second passage $CODE [$OUT]"
OUT=$(ZVF_VENDOR=$T/v ZVF_SUMS=$T/v.sums ZVF_SYS=$T/sys-vide sh "$Z" "$T/k" 2>&1); CODE=$?
[ $CODE = 1 ] && echo "$OUT" | grep -q "pas de .*firmware_class" && ok "k sans paramètre path : code 1" || ko "k sans path $CODE [$OUT]"
sh "$Z" relatif >/dev/null 2>&1; [ $? = 2 ] && ok "k cible relative refusée (code 2)" || ko "k cible relative"
OUT=$(ZVF_VENDOR=$T/vc ZVF_SUMS=$T/vc.sums ZVF_SYS=$T/sys1 sh "$Z" "$T/k2" 2>&1); CODE=$?
[ $CODE = 1 ] && [ "$(fwp sys1)" = "$T/k2" ] && [ ! -e "$T/k2/rxse.bin" ] && [ -z "$(find "$T/k2" -name '*.brut')" ] &&
	ok "k empreinte fausse : copie effacée, path posé pour les fichiers vérifiés" || ko "k partiel $CODE [$OUT]"

echo "g : vendor pas en lecture seule"
FAKE_RO=0; export FAKE_RO; runf sys1 "$T/g"; unset FAKE_RO
[ $CODE = 1 ] && ok "g code 1" || ko "g code $CODE"
grep -q "^mount" "$CALLS" && ko "g montage tenté" || ok "g aucun montage"
[ "$(count "$T/g")" = 0 ] && ok "g rien copié" || ko "g fichiers copiés"
[ -z "$(fwp sys1)" ] && ok "g path non posé" || ko "g path posé"

echo "h : deux PARTNAME=vendor, ou aucune"
runf sys2 "$T/h"
[ $CODE = 1 ] && ! grep -q "^mount" "$CALLS" && ! grep -q "^blockdev" "$CALLS" && ok "h deux : code 1, rien lu ni monté" || ko "h code $CODE [$(cat "$CALLS")]"
runf sys3 "$T/h3"
[ $CODE = 1 ] && echo "$OUT" | grep -q "0 partitions PARTNAME=vendor" && ! grep -q "^mount" "$CALLS" &&
	ok "h aucune (system seule, plus de zsuper) : code 1, rien monté" || ko "h3 code $CODE [$OUT]"

echo "i : taille inattendue"
FAKE_SIZE=5976883200; export FAKE_SIZE; runf sys1 "$T/i"; unset FAKE_SIZE
[ $CODE = 1 ] && ! grep -q "^mount" "$CALLS" && ! grep -q "getro" "$CALLS" && ok "i code 1, rien monté" || ko "i code $CODE [$(cat "$CALLS")]"

echo "l : n'écrit que dans la cible et le paramètre path"
grep -v '^[[:space:]]*#' "$Z" | grep -qE 'usr/lib/firmware|losetup|zsuper|setrw|remount|-o rw' &&
	ko "l le script nomme /usr/lib/firmware, losetup, zsuper ou une écriture" || ok "l ni /usr/lib/firmware, ni losetup, ni zsuper, ni rw"

echo "j : empreintes embarquées et relevé"
REL=${ZVF_RELEVE:-releves/13-vendor-firmware.sha256}
emb=$(sed -n '/^SUMS="$/,/^"$/p' "$Z" | grep -E '^[0-9a-f]{64} ')
[ "$(echo "$emb" | grep -c .)" = 22 ] && ok "j 22 empreintes embarquées" || ko "j $(echo "$emb" | grep -c .) empreintes"
echo "$emb" | grep -q 'B0' && ko "j un .hcd B0 embarqué" || ok "j aucun .hcd B0"
if [ -f "$REL" ]; then
	echo "$emb" | { while read -r s name; do
		grep -qx "$s  $name" "$REL" || { echo "  KO  j $name : empreinte absente du relevé"; exit 1; }
	done; } && ok "j les 22 empreintes sont dans le relevé ($REL)" || ko "j empreintes"
else
	echo "  --  j relevé absent ($REL) : contrôle sauté"
fi

echo
if [ $FAIL = 0 ]; then echo "TOUT OK"; else echo "ECHECS"; exit 1; fi

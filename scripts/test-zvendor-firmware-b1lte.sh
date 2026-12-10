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
#   f  chemin complet (faux /sys, faux outils) : losetup -r -o <décalage de
#      zsuper>, contrôle getro, mount -t erofs -o ro, puis umount et
#      losetup -d ; copie faite, code 0
#   g  le loop n'est pas en lecture seule : arrêt avant tout montage,
#      losetup -d, rien copié, code 1
#   h  deux PARTNAME=system : rien (aucun losetup), code 1
#   i  taille de la partition inattendue : rien (aucun losetup), code 1
#   j  (0.5) les empreintes embarquées des 22 sources sont celles du relevé
#      releves/13-vendor-firmware.sha256 (hors dépôt ; ZVF_RELEVE pour un
#      autre chemin ; sauté s'il est absent) ; aucun .hcd B0
# Modifié le 2026-12-06 (ztOS 0.5, branche bluetooth-05) : les .hcd (a, c, f, j).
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
OUT=$(ZVF_VENDOR=$T/v ZVF_SUMS=$T/v.sums sh "$Z" "$D" 2>&1); CODE=$?
[ $CODE = 0 ] && ok "a code 0" || ko "a code $CODE [$OUT]"
[ "$(count "$D")" = 22 ] && ok "a 22 fichiers" || ko "a $(count "$D") fichiers"
for f in brcm/brcmfmac4375-pcie.bin brcm/brcmfmac4375-pcie.txt brcm/brcmfmac4375-pcie.clm_blob calliope2.dt; do
	[ -s "$D/$f" ] || ko "a $f absent"
done
for f in bcm4375B1_semco_sem.hcd bcm4375B1_semco.hcd bcm4375B1_murata.hcd; do
	cmp -s "$T/v/firmware/$f" "$D/brcm/$f" || ko "a brcm/$f absent ou modifié"
done
[ ! -e "$D/brcm/BCM.hcd" ] && ok "a .hcd copiés tels quels dans brcm/, aucun choisi (pas de BCM.hcd)" || ko "a BCM.hcd créé"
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

# --- chemin complet avec faux outils ---
B=$T/bin; mkdir -p "$B"; CALLS=$T/calls
cat > "$B/losetup" <<EOF
#!/bin/sh
echo "losetup \$*" >> $CALLS
[ "\$1" = -f ] && echo /dev/loop7
exit 0
EOF
cat > "$B/blockdev" <<EOF
#!/bin/sh
echo "blockdev \$*" >> $CALLS
case "\$1" in --getsize64) echo \${FAKE_SIZE:-5976883200} ;; --getro) echo \${FAKE_RO:-1} ;; esac
EOF
cat > "$B/mount" <<EOF
#!/bin/sh
echo "mount \$*" >> $CALLS
eval "dst=\\\${\$#}"; cp -r $T/v/firmware "\$dst/"
EOF
cat > "$B/umount" <<EOF
#!/bin/sh
echo "umount \$*" >> $CALLS
rm -rf "\$1/firmware"
EOF
cat > "$B/zsuper" <<EOF
#!/bin/sh
echo "zsuper" >> $CALLS
printf 'system 1048576 1123938304\nvendor 1124990976 197005312\nproduct 1322057728 2891358208\n'
EOF
chmod 755 "$B"/*
mksys() { for d in "$@"; do mkdir -p "$T/$S/class/block/$d"; printf 'DEVNAME=%s\nPARTNAME=system\n' "$d" > "$T/$S/class/block/$d/uevent"; done; }
S=sys1; mksys sda25; mkdir -p "$T/sys1/class/block/sda31"; printf 'DEVNAME=sda31\nPARTNAME=userdata\n' > "$T/sys1/class/block/sda31/uevent"
S=sys2; mksys sda25 sdb1
runf() { : > "$CALLS"; mkdir -p "$T/run"
	OUT=$(PATH=$B:$PATH ZVF_SYS=$T/$1 ZVF_ZSUPER=$B/zsuper ZVF_RUN=$T/run ZVF_SUMS=$T/v.sums sh "$Z" "$2" 2>&1); CODE=$?; }

echo "f : chemin complet (faux outils)"
runf sys1 "$T/f"
[ $CODE = 0 ] && ok "f code 0" || ko "f code $CODE [$OUT]"
grep -qx "losetup -r -o 1124990976 /dev/loop7 /dev/sda25" "$CALLS" && ok "f losetup -r -o <décalage de zsuper> sur /dev/sda25" || ko "f losetup [$(cat "$CALLS")]"
grep -qx "blockdev --getro /dev/loop7" "$CALLS" && ok "f getro vérifié" || ko "f getro"
grep -q "^mount -t erofs -o ro /dev/loop7 " "$CALLS" && ok "f mount erofs ro" || ko "f mount"
grep -q "^umount " "$CALLS" && grep -qx "losetup -d /dev/loop7" "$CALLS" && ok "f umount et losetup -d" || ko "f nettoyage [$(cat "$CALLS")]"
[ "$(count "$T/f")" = 22 ] && ok "f 22 fichiers" || ko "f $(count "$T/f") fichiers"
[ -z "$(ls "$T/run")" ] && ok "f point de montage retiré" || ko "f reste dans run"

echo "g : loop pas en lecture seule"
FAKE_RO=0; export FAKE_RO; runf sys1 "$T/g"; unset FAKE_RO
[ $CODE = 1 ] && ok "g code 1" || ko "g code $CODE"
grep -q "^mount" "$CALLS" && ko "g montage tenté" || ok "g aucun montage"
grep -qx "losetup -d /dev/loop7" "$CALLS" && ok "g losetup -d" || ko "g pas de losetup -d"
[ "$(count "$T/g")" = 0 ] && ok "g rien copié" || ko "g fichiers copiés"

echo "h : deux PARTNAME=system"
runf sys2 "$T/h"
[ $CODE = 1 ] && ! grep -q "^losetup" "$CALLS" && ok "h code 1, aucun losetup" || ko "h code $CODE [$(cat "$CALLS")]"

echo "i : taille inattendue"
FAKE_SIZE=123; export FAKE_SIZE; runf sys1 "$T/i"; unset FAKE_SIZE
[ $CODE = 1 ] && ! grep -q "^losetup" "$CALLS" && ok "i code 1, aucun losetup" || ko "i code $CODE [$(cat "$CALLS")]"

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

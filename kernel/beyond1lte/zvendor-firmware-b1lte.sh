#!/bin/sh
# Provenance : omonullos-beyondx (https://github.com/urinbayevoff/omonullos-beyondx, GPL-3.0), commit b05e159, rootfs/overlay-beyondx/usr/local/sbin/zvendor-firmware
#
# zvendor-firmware-b1lte : copie le micrologiciel Wi-Fi (BCM4375), Bluetooth et
# son (Calliope, ABOX, amplis CS35L40) de la partition VENDOR de Samsung vers
# un dossier en mémoire, sous les noms que demandent nos pilotes, puis y
# dirige le chargeur de micrologiciels du noyau. Même liste de fichiers et
# mêmes noms cibles que zvendor-firmware de beyondx, même retrait des CR dans
# la nvram (brcmfmac n'en veut pas).
#
# Réécrit pour ztOS beyond1lte le 2026-12-12 (système en lecture seule, forme
# B ; docs/materiel/releve-avant-rom-origine.md, constat A ;
# docs/etudes/etude-partitions-distinctes.md, 7.6). Jusque-là, VENDOR était
# une partition logique EROFS dans `system` (Evolution X), trouvée par
# zsuper, et la cible était /usr/lib/firmware. Désormais :
#   - VENDOR est la partition à part de la ROM d'origine (PARTNAME=vendor,
#     1 153 433 600 octets, ext4 ; docs/materiel/rom-origine-analyse.md,
#     sections 2 et 6), cherchée par son nom et sa taille (règle 12), sans
#     zsuper ;
#   - elle doit DÉJÀ être en lecture seule (verrou zufs, posé avant ce
#     service) : sinon, rien n'est monté. Montage ext4 « ro,noload » (aucun
#     rejeu de journal, aucune écriture) ;
#   - chaque fichier est d'abord copié tel quel dans la cible, puis c'est la
#     COPIE qui est vérifiée par SHA-256 (empreintes relevées sous Evolution X
#     11.11, identiques dans les paquets d'origine HWC1 et HXJ1) : les octets
#     vérifiés sont ceux que le noyau lira. Empreinte différente : copie
#     effacée, code 1 ;
#   - la cible est un dossier en mémoire (/run/ztos/firmware, sous /run,
#     tmpfs), refait à chaque démarrage : rien ne s'écrit dans /usr. Le
#     noyau y est dirigé par le paramètre « path » de firmware_class (écrit
#     dans /sys/module/firmware_class/parameters/path, relu) : il y cherche
#     en premier, puis dans /usr/lib/firmware comme d'habitude ;
#   - nvram : Semco (nvram.txt_CS01_semco_b1). Le pilote d'Android le
#     confirme sur ce téléphone : /sys/wifi/cid = semco_sem_e43_cs53, et son
#     Nv_info est l'en-tête de ce fichier (« #BCM4375B1 SWB-E43 R03 SEMCO »).
# Bluetooth (2026-12-06, ztOS 0.5, docs/etudes/etude-bluetooth.md) : les trois
# .hcd du BCM4375B1 (Semco, Semco « sem », Murata), sous leur nom d'origine
# dans brcm/. Aucun n'est choisi ici : btbcm cherche brcm/BCM4362A2.hcd
# (0.5.2 ; brcm/BCM.hcd en 0.5, avec btattach), lien posé
# par zbt-b1lte, dans cette même cible, vers le fichier retenu.
#
#   zvendor-firmware-b1lte CIBLE   copie ce qui manque dans CIBLE
#                               (/run/ztos/firmware) et y dirige le noyau ;
#                               ne recopie rien si tout y est déjà
#
# N'écrit QUE dans CIBLE (fichier .brut, vérifié, puis .new et mv) et dans le
# paramètre path de firmware_class. Rien n'est écrit dans VENDOR.
#
# Variables de TEST seulement (scripts/test-zvendor-firmware-b1lte.sh) :
#   ZVF_VENDOR   un dossier tenant lieu de VENDOR déjà monté (pas de montage)
#   ZVF_SUMS     un fichier « sha256 nom » à la place des empreintes ci-dessous
#   ZVF_SYS      à la place de /sys ; ZVF_DEV à la place de /dev ;
#   ZVF_RUN      à la place de /run
# Messages en ASCII.

set -u
DEST=${1:-}
[ $# = 1 ] && [ -n "$DEST" ] || { echo "usage : zvendor-firmware-b1lte CIBLE" >&2; exit 2; }
case "$DEST" in /*) ;; *) echo "zvendor-firmware : CIBLE doit etre un chemin absolu" >&2; exit 2 ;; esac
SYS=${ZVF_SYS:-/sys}
DEV=${ZVF_DEV:-/dev}
RUN=${ZVF_RUN:-/run}
EXPECT_SIZE=1153433600	# partition `vendor` (sda26), PIT de la ROM d'origine : 281 600 blocs de 4 Kio

# nom dans VENDOR/firmware -> nom sous CIBLE (zvendor-firmware de beyondx)
LIST="
bcmdhd_sta.bin_b1 brcm/brcmfmac4375-pcie.bin
nvram.txt_CS01_semco_b1 brcm/brcmfmac4375-pcie.txt
bcmdhd_clm.blob brcm/brcmfmac4375-pcie.clm_blob
calliope_dram.bin calliope_dram.bin
calliope_dram_2.bin calliope_dram_2.bin
calliope_sram.bin calliope_sram.bin
calliope_sram_2.bin calliope_sram_2.bin
calliope2.dt calliope2.dt
APDV_AUDIO_SLSI.bin APDV_AUDIO_SLSI.bin
SoundBoosterParam.bin SoundBoosterParam.bin
rxse.bin rxse.bin
txse1.bin txse1.bin
txse2.bin txse2.bin
cs35l40-bot-dsp1-spk-prot.wmfw cs35l40-bot-dsp1-spk-prot.wmfw
cs35l40-bot-dsp1-spk-prot.bin cs35l40-bot-dsp1-spk-prot.bin
cs35l40-rcv-dsp1-spk-prot.wmfw cs35l40-rcv-dsp1-spk-prot.wmfw
cs35l40-rcv-dsp1-spk-prot.bin cs35l40-rcv-dsp1-spk-prot.bin
cs35l40-bot-dsp1-spk-prot-calib.bin cs35l40-bot-dsp1-spk-prot-calib.bin
cs35l40-rcv-dsp1-spk-prot-calib.bin cs35l40-rcv-dsp1-spk-prot-calib.bin
bcm4375B1_semco_sem.hcd brcm/bcm4375B1_semco_sem.hcd
bcm4375B1_semco.hcd brcm/bcm4375B1_semco.hcd
bcm4375B1_murata.hcd brcm/bcm4375B1_murata.hcd
"
# SHA-256 des sources, /vendor/firmware d'Evolution X 11.11, relevées sur le
# téléphone le 2026-11-22 (su, sha256sum, lecture seule) ; les mêmes dans le
# vendor.img des paquets d'origine HWC1 et HXJ1 (rom-origine-analyse.md, 6)
SUMS="
1676f46ce56b96f58dc70de08beaab4ab3362ee6dd751465a8d6a0023c3c54ad bcmdhd_sta.bin_b1
3bf1ba594c6cce38b01c2fd6c91b1c3add7b1d33fce270efbe32cc24106745ff nvram.txt_CS01_semco_b1
5e5520cc655991923b7c88c85c2c027d22b0462dc6a3bfd8fd191cbefae33300 bcmdhd_clm.blob
b3afb1a41154630f25284e2358af0b28936e6e8cc508d4552cfd56bf99bc57e8 calliope_dram.bin
c0ca54cdef0ab850d7a229ac6f5b2e3e09797ca344227a72d91b3a7d036c0904 calliope_dram_2.bin
62897bf2ff849e20955b3d47be3c13039a722fb87bcae934b4d09a3bcf64e6e4 calliope_sram.bin
10e19314d1b765ce8b0da1673985196040e2bcf1f98f44ddcb2b5d3e1224224b calliope_sram_2.bin
03b49cd0f7bf88fec8cf4002aa8df4f88a9a1229d2495be27856cbc32bf94fca calliope2.dt
53d104b0796a6b2febcb016d408cf9e92752ae7aa722074db86b6ca017367b42 APDV_AUDIO_SLSI.bin
e6b199819f6d0b3afec6666c5537f364d01b0223c745134425b58b6e0f3ce8e6 SoundBoosterParam.bin
7f430939e464e5cfe7947331992cec30923c416343b81eb03e52c01df333e42a rxse.bin
9da74071f31e28e70544eaf2cb4b7f9e9d81f70ff776d82b2a521ca609337c07 txse1.bin
ba7243afb3d0ed12427b8cd44484ce5a3c665c08e434ae7ee9a9563829401828 txse2.bin
0b04dd0a628554ebaed5daa28275e5368bcf74dc2c7de5690a0653eb4be0614a cs35l40-bot-dsp1-spk-prot.wmfw
3060abb531e1c79c080429e3edebd6fce7bf38a9688416bdb4a191e96c265d9d cs35l40-bot-dsp1-spk-prot.bin
0b04dd0a628554ebaed5daa28275e5368bcf74dc2c7de5690a0653eb4be0614a cs35l40-rcv-dsp1-spk-prot.wmfw
b763bf179d64c654000a8795c348d3966feca8f3f44c441e6e00f14f61a5cbe1 cs35l40-rcv-dsp1-spk-prot.bin
43099a6624e39277c17fd8c251dc8881e973c510e2adb892e5087dfe29c82d0f cs35l40-bot-dsp1-spk-prot-calib.bin
5a1c19859116335ae3439797809a0af23b1ff6be41e28e2103b8b6c07bc4cc71 cs35l40-rcv-dsp1-spk-prot-calib.bin
7f63a828ab41575396fe0fdd13f48751b5a028189cb6028180400a644faef10d bcm4375B1_semco_sem.hcd
8c8fb286860058b17621678dbdf5b45224036f5ad5eb1133a6b94e0216194bc8 bcm4375B1_semco.hcd
c475fd51bcfdd73e5f8a33fc2e10051774de45ea6906e94654bb9b7fee38b4e0 bcm4375B1_murata.hcd
"
[ -n "${ZVF_SUMS:-}" ] && SUMS=$(cat "$ZVF_SUMS")

log() {
	echo "zvendor-firmware: $*"
	[ -w /dev/kmsg ] && echo "zboot| vendor-firmware: $*" > /dev/kmsg
	return 0
}
missing() {
	echo "$LIST" | while read -r _ dst; do
		[ -n "$dst" ] && [ ! -s "$DEST/$dst" ] && echo "$dst"
	done
}
# le chargeur du noyau cherche d'abord dans CIBLE (rien à faire s'il y est déjà)
fwpath() {
	p=$SYS/module/firmware_class/parameters/path
	[ -e "$p" ] || { log "pas de $p : le noyau ne cherchera pas dans $DEST"; return 1; }
	[ "$(cat "$p")" = "$DEST" ] && return 0
	printf '%s' "$DEST" > "$p" 2>/dev/null
	[ "$(cat "$p")" = "$DEST" ] || { log "firmware_class.path refuse $DEST"; return 1; }
	log "firmware_class.path = $DEST"
}
if [ -z "$(missing)" ]; then
	log "rien ne manque dans $DEST"
	fwpath || exit 1
	exit 0
fi

M= ours=0
cleanup() {
	[ $ours = 1 ] && [ -n "$M" ] && { umount "$M" 2>/dev/null; rmdir "$M" 2>/dev/null; }
	return 0
}
trap cleanup EXIT INT TERM

if [ -n "${ZVF_VENDOR:-}" ]; then
	V=$ZVF_VENDOR
else
	n=0 dev=
	for u in "$SYS"/class/block/*/uevent; do
		[ -r "$u" ] && grep -qx PARTNAME=vendor "$u" || continue
		n=$((n + 1)); dev=$(sed -n 's/^DEVNAME=//p' "$u")
	done
	[ $n = 1 ] || { log "$n partitions PARTNAME=vendor : rien n'est fait"; exit 1; }
	case "$dev" in sd[a-z]*[0-9]) ;; *) log "vendor = '$dev', nom inattendu : rien n'est fait"; exit 1 ;; esac
	P=$DEV/$dev
	[ "$(blockdev --getsize64 "$P")" = $EXPECT_SIZE ] || { log "$P : taille inattendue : rien n'est fait"; exit 1; }
	# le verrou zufs l'a mise en lecture seule : on ne monte jamais une
	# vendor écrivable
	[ "$(blockdev --getro "$P")" = 1 ] || { log "$P n'est pas en lecture seule (verrou zufs ?) : rien n'est monte"; exit 1; }
	M=$RUN/zvendor-firmware.$$
	mkdir -p "$M" || { log "mkdir $M impossible"; exit 1; }
	ours=1
	mount -t ext4 -o ro,noload "$P" "$M" || { log "montage ext4 de vendor impossible"; exit 1; }
	V=$M
	log "vendor : $P (ext4, lecture seule)"
fi
[ -d "$V/firmware" ] || { log "pas de firmware/ dans vendor"; exit 1; }
mkdir -p "$DEST" || { log "mkdir $DEST impossible"; exit 1; }

bad=0
echo "$LIST" | { while read -r src dst; do
	[ -n "$src" ] || continue
	[ -s "$DEST/$dst" ] && continue
	if [ ! -s "$V/firmware/$src" ]; then
		log "absent de vendor : $src"; bad=1; continue
	fi
	want=$(echo "$SUMS" | while read -r s name; do [ "$name" = "$src" ] && echo "$s"; done)
	t=$DEST/$dst
	mkdir -p "$(dirname "$t")"
	# la copie d'abord, puis c'est elle qu'on vérifie
	if ! cp "$V/firmware/$src" "$t.brut"; then
		rm -f "$t.brut"; log "copie de $src impossible"; bad=1; continue
	fi
	got=$(sha256sum "$t.brut" | cut -d' ' -f1)
	if [ -z "$want" ] || [ "$got" != "$want" ]; then
		rm -f "$t.brut"; log "empreinte inattendue : $src ($got) : NON copie"; bad=1; continue
	fi
	case $dst in
	*.txt) tr -d '\r' < "$t.brut" > "$t.new" && rm -f "$t.brut" ;;
	*) mv "$t.brut" "$t.new" ;;
	esac && chmod 644 "$t.new" && mv "$t.new" "$t" && log "$src -> $dst" ||
		{ rm -f "$t.brut" "$t.new"; log "mise en place de $src impossible"; bad=1; }
done; exit $bad; } || bad=1
cleanup; ours=0
# seuls des fichiers vérifiés sont dans CIBLE : le noyau peut y chercher,
# même s'il en manque (le Wi-Fi sans le son, par exemple)
fwpath || bad=1
left=$(missing | tr '\n' ' ')
[ -z "$left" ] || { log "manque encore : $left"; exit 1; }
[ $bad = 0 ] || exit 1
log "tout est en place dans $DEST"
exit 0

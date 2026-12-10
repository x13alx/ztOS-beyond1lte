#!/bin/sh
# Provenance : omonullos-beyondx (https://github.com/urinbayevoff/omonullos-beyondx, GPL-3.0), commit b05e159, rootfs/overlay-beyondx/usr/local/sbin/zvendor-firmware
#
# zvendor-firmware-b1lte : copie le micrologiciel Wi-Fi (BCM4375) et son
# (Calliope, ABOX, amplis CS35L40) de la partition VENDOR d'Evolution X vers
# un répertoire cible, sous les noms que demandent nos pilotes. Adapté pour
# ztOS beyond1lte (2026-11-22, étape 4 du plan d'installation) depuis
# zvendor-firmware de beyondx : même liste de fichiers et mêmes noms cibles,
# même retrait des CR dans la nvram (brcmfmac n'en veut pas). CHANGÉ :
#   - VENDOR n'est pas une partition ext4 à part : c'est une partition
#     logique EROFS dans la partition physique `system` (voie 1). Son
#     décalage vient de zsuper-b1lte (jamais figé), le loop est en lecture
#     seule (losetup -r, vérifié par blockdev --getro), le montage aussi ;
#   - partition cherchée par PARTNAME=system, taille vérifiée (règle 12) ;
#   - chaque fichier source est vérifié par SHA-256 (empreintes relevées sur
#     le téléphone le 2026-11-22, Evolution X 11.11) : une empreinte
#     différente = fichier NON copié, code 1 (Evolution X mis à jour :
#     relever les nouvelles empreintes avant de les accepter) ;
#   - nvram : Semco (nvram.txt_CS01_semco_b1). Le pilote d'Android le
#     confirme sur ce téléphone : /sys/wifi/cid = semco_sem_e43_cs53, et son
#     Nv_info est l'en-tête de ce fichier (« #BCM4375B1 SWB-E43 R03 SEMCO »).
# Modified for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-06, ztOS 0.5
# (branche bluetooth-05, docs/etudes/etude-bluetooth.md) : les trois .hcd Bluetooth
# du BCM4375B1 (Semco, Semco « sem », Murata), sous leur nom d'origine dans
# brcm/, empreintes relevées le 2026-11-22 (releves/13-vendor-firmware.sha256,
# hors dépôt). Aucun n'est choisi ici : btbcm cherche brcm/BCM.hcd (BCM4375
# absent de sa table), lien posé par zbt-b1lte vers le fichier retenu (marche
# B0). Les .hcd B0 (autre révision de la puce) ne sont pas copiés.
#
#   zvendor-firmware-b1lte CIBLE   copie ce qui manque dans CIBLE (par exemple
#                               /usr/lib/firmware) ; ne fait rien si tout
#                               y est déjà
#
# N'écrit QUE dans CIBLE (fichier .new puis mv). Rien n'est écrit dans
# VENDOR ni dans `system` : loop -r, mount -o ro.
#
# Variables de TEST seulement (scripts/test-zvendor-firmware-b1lte.sh) :
#   ZVF_VENDOR   un dossier tenant lieu de VENDOR déjà monté (pas de loop,
#                pas de montage, pas de zsuper)
#   ZVF_SUMS     un fichier « sha256 nom » à la place des empreintes ci-dessous
#   ZVF_SYS      à la place de /sys ; ZVF_ZSUPER à la place de zsuper ;
#   ZVF_RUN      à la place de /run
# Messages en ASCII.

set -u
DEST=${1:-}
[ $# = 1 ] && [ -n "$DEST" ] || { echo "usage : zvendor-firmware-b1lte CIBLE" >&2; exit 2; }
SYS=${ZVF_SYS:-/sys}
RUN=${ZVF_RUN:-/run}
ZSUPER=${ZVF_ZSUPER:-$(command -v zsuper || command -v zsuper-b1lte || echo /bin/zsuper)}
EXPECT_SIZE=5976883200	# partition `system` (sda25), relevé du 2026-11-21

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
# téléphone le 2026-11-22 (su, sha256sum, lecture seule)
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
[ -z "$(missing)" ] && { log "rien ne manque dans $DEST"; exit 0; }

# --- VENDOR, en lecture seule ---
L= M= ours=0
cleanup() {
	[ $ours = 1 ] || return 0
	[ -n "$M" ] && { umount "$M" 2>/dev/null; rmdir "$M" 2>/dev/null; }
	[ -n "$L" ] && losetup -d "$L" 2>/dev/null
	return 0
}
trap cleanup EXIT INT TERM

if [ -n "${ZVF_VENDOR:-}" ]; then
	V=$ZVF_VENDOR
else
	n=0 dev=
	for u in "$SYS"/class/block/*/uevent; do
		[ -r "$u" ] && grep -qx PARTNAME=system "$u" || continue
		n=$((n + 1)); dev=$(sed -n 's/^DEVNAME=//p' "$u")
	done
	[ $n = 1 ] || { log "$n partitions PARTNAME=system : rien n'est fait"; exit 1; }
	P=/dev/$dev
	[ "$(blockdev --getsize64 "$P")" = $EXPECT_SIZE ] || { log "$P : taille inattendue : rien n'est fait"; exit 1; }
	line=$("$ZSUPER" | grep '^vendor ') || { log "zsuper : pas de vendor : rien n'est fait"; exit 1; }
	set -- $line; off=$2
	case "$off" in ''|*[!0-9]*) log "decalage de vendor illisible"; exit 1 ;; esac
	ours=1
	L=$(losetup -f) || { log "pas de loop libre"; exit 1; }
	losetup -r -o "$off" "$L" "$P" || { log "losetup -r a echoue"; L=; exit 1; }
	[ "$(blockdev --getro "$L")" = 1 ] || { log "$L n'est pas en lecture seule : arret"; exit 1; }
	M=$RUN/zvendor-firmware.$$
	mkdir -p "$M"
	mount -t erofs -o ro "$L" "$M" || { log "montage erofs de vendor impossible"; exit 1; }
	V=$M
	log "vendor : $P + $off ($L, erofs, lecture seule)"
fi
[ -d "$V/firmware" ] || { log "pas de firmware/ dans vendor"; exit 1; }

# --- copie, chaque source vérifiée par SHA-256 ---
bad=0
echo "$LIST" | { while read -r src dst; do
	[ -n "$src" ] || continue
	[ -s "$DEST/$dst" ] && continue
	if [ ! -s "$V/firmware/$src" ]; then
		log "absent de vendor : $src"; bad=1; continue
	fi
	want=$(echo "$SUMS" | while read -r s name; do [ "$name" = "$src" ] && echo "$s"; done)
	got=$(sha256sum "$V/firmware/$src" | cut -d' ' -f1)
	if [ -z "$want" ] || [ "$got" != "$want" ]; then
		log "empreinte inattendue : $src ($got) : NON copie"; bad=1; continue
	fi
	mkdir -p "$(dirname "$DEST/$dst")"
	case $dst in
	*.txt) tr -d '\r' < "$V/firmware/$src" > "$DEST/$dst.new" ;;
	*) cp "$V/firmware/$src" "$DEST/$dst.new" ;;
	esac && chmod 644 "$DEST/$dst.new" && mv "$DEST/$dst.new" "$DEST/$dst" && log "$src -> $dst" ||
		{ rm -f "$DEST/$dst.new"; log "copie de $src impossible"; bad=1; }
done; exit $bad; } || bad=1
sync
cleanup; ours=0
left=$(missing | tr '\n' ' ')
[ -z "$left" ] || { log "manque encore : $left"; exit 1; }
[ $bad = 0 ] || exit 1
log "tout est en place dans $DEST"
exit 0

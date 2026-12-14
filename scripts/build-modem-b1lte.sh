#!/bin/bash
# build-modem-b1lte : construit zrn-modem-b1lte.ko et zrn_drb.ko (modem LTE
# du Galaxy S10, S5000AP intégré) contre le noyau 7.3.7 déjà construit, en
# incrémental. Écrit pour ztOS beyond1lte, 2026-12-06 (marche M1 de
# docs/etudes/etude-modem.md). Dans WSL, sans root.
#
#   scripts/build-modem-b1lte.sh
#
# Sources : modem/beyondx de beyondx au commit b05e159 (git archive, jamais
# l'arbre de travail de BX), puis les correctifs de
# kernel/beyond1lte/modem/patches (patch -p1), puis nos fichiers (Kbuild,
# zrn_sim.c, zrn_sim.h) et l'overlay du S10
# (kernel/beyond1lte/modem/zrn-modem-overlay-b1lte.dts, compilé par le dtc
# du noyau en zrn_overlay_blob.c). Les sources du S5100 sont retirées.
#
# Incrémental (règle 13) : les sources assemblées sont copiées par
# « rsync -c » dans $W/src : un fichier inchangé garde sa date, et Kbuild ne
# recompile que ce qui a changé. Le noyau n'est jamais reconstruit : seulement
# « make M=… modules » contre $KSRC/$KOUT (son .config, son Module.symvers).
#
# Sortie : $W/out/zrn-modem-b1lte.ko et zrn_drb.ko (sans symboles de
# débogage), leurs SHA-256, le vermagic et les paramètres (modinfo). Le
# module se charge en simulation par défaut (sim=1) : aucune écriture
# matérielle (zrn_sim.c). Rien n'est copié vers le téléphone.
#
# Variables : BX (~/src/omonullos-beyondx), KSRC (~/src/b1-build/linux-7.3.7),
# KOUT (out-b1), W (~/src/b1-build/modem-b1lte, hors du dépôt).
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
M=$ROOT/kernel/beyond1lte/modem
BX=${BX:-$HOME/src/omonullos-beyondx}
BXREV=b05e159
KSRC=${KSRC:-$HOME/src/b1-build/linux-7.3.7}
KOUT=${KOUT:-out-b1}
W=${W:-$HOME/src/b1-build/modem-b1lte}
export LC_ALL=C ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
die() { echo "build-modem-b1lte: $*" >&2; exit 1; }

[ "$(id -u)" != 0 ] || die "à lancer SANS root"
case $(realpath -m "$W") in "$ROOT"|"$ROOT"/*) die "W=$W est dans le dépôt" ;; esac
[ -f "$KSRC/$KOUT/.config" ] && [ -f "$KSRC/$KOUT/Module.symvers" ] ||
	die "$KSRC/$KOUT : noyau non construit (.config, Module.symvers)"
grep -qx 'CONFIG_OF_OVERLAY=y' "$KSRC/$KOUT/.config" || die "CONFIG_OF_OVERLAY absent du noyau"
grep -qx 'CONFIG_MODULES=y' "$KSRC/$KOUT/.config" || die "CONFIG_MODULES absent du noyau"
DTC=$KSRC/$KOUT/scripts/dtc/dtc
[ -x "$DTC" ] || die "$DTC absent"
git -C "$BX" cat-file -e "$BXREV^{commit}" 2>/dev/null || die "$BX : commit $BXREV absent"

T=$(mktemp -d "${TMPDIR:-/tmp}/zt-modem.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
git -C "$BX" archive "$BXREV" modem/beyondx | tar -x -C "$T"
S=$T/modem/beyondx
for p in "$M"/patches/*.patch; do
	patch -p1 -d "$S" --batch --forward --no-backup-if-mismatch -s < "$p" ||
		die "correctif $(basename "$p") refusé"
done
# rien du S5100 ni de la génération de BX
for f in link_device_pcie.c s5100_pcie.c s5100_pcie.h modem_ctrl_s5100.c zrn_s5100_gpio.c \
	zrn_spi_boot.c mkoverlay.py mkoverlay.sh zrn-modem-overlay.dts zrn-modem-overlay.dtbo \
	zrn_overlay_blob.c Kbuild; do
	rm -f "${S:?}/$f"
done
cp "$M/Kbuild" "$M/zrn_sim.c" "$M/zrn_sim.h" "$M/zrn_pktproc.c" "$M/zrn_pktproc.h" "$S/"
"$DTC" -q -I dts -O dtb -o "$T/overlay.dtbo" "$M/zrn-modem-overlay-b1lte.dts"
{
	echo '/* produit par scripts/build-modem-b1lte.sh depuis zrn-modem-overlay-b1lte.dts : ne pas modifier */'
	echo '#include <linux/types.h>'
	echo 'const u8 zrn_overlay[] __aligned(8) = {'
	od -An -v -tx1 "$T/overlay.dtbo" | sed 's/ *$//; s/^ */\t0x/; s/ \+/, 0x/g; s/$/,/'
	echo '};'
	echo "const u32 zrn_overlay_size = $(stat -c %s "$T/overlay.dtbo");"
} > "$S/zrn_overlay_blob.c"

mkdir -p "$W/src" "$W/out"
rsync -rc --delete --exclude='*.o' --exclude='*.ko' --exclude='.*.cmd' --exclude='*.mod' \
	--exclude='*.mod.c' --exclude='modules.order' --exclude='Module.symvers' \
	--exclude='.*.d' --exclude='.tmp*' --exclude='.module-common.o' \
	--itemize-changes "$S/" "$W/src/" | sed -n 's/^>f[^ ]* /  changé : /p'

LOG=$W/build.log
debut=$SECONDS
make -C "$KSRC" O="$KOUT" M="$W/src" -j"$(nproc)" modules > "$LOG" 2>&1 ||
	{ grep -nE 'error:|Error [0-9]|undefined|multiple definition' "$LOG" | head -40; die "échec (journal : $LOG)"; }
echo "make : $((SECONDS - debut)) s, $(grep -c '^  CC \[M\]' "$LOG" || true) fichier(s) compilé(s)"
if grep -nE 'WARNING: modpost|undefined!' "$LOG"; then die "avertissement de modpost (journal : $LOG)"; fi

for k in zrn-modem-b1lte zrn_drb; do
	aarch64-linux-gnu-strip --strip-debug -o "$W/out/$k.ko" "$W/src/$k.ko"
done
REL=$(cat "$KSRC/$KOUT/include/config/kernel.release")
for k in zrn-modem-b1lte zrn_drb; do
	vm=$(modinfo -F vermagic "$W/out/$k.ko")
	case $vm in "$REL "*) ;; *) die "$k.ko : vermagic « $vm », noyau $REL" ;; esac
	echo "$k.ko : $(stat -c %s "$W/out/$k.ko") octets, $(sha256sum "$W/out/$k.ko" | cut -c1-64)"
done
echo "vermagic : $(modinfo -F vermagic "$W/out/zrn-modem-b1lte.ko")"
modinfo -F parm "$W/out/zrn-modem-b1lte.ko" | grep -q '^sim:' || die "paramètre sim absent"
modinfo -F parm "$W/out/zrn-modem-b1lte.ko" | grep -q '^sys_rev:' || die "paramètre sys_rev absent (correctif 0002)"
echo "paramètres : $(modinfo -F parm "$W/out/zrn-modem-b1lte.ko" | tr '\n' ';')"
echo "BUILD_MODEM_B1LTE_OK"

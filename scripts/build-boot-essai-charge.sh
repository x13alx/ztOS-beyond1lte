#!/bin/bash
# Construit le BOOT d'essai 2.1 de l'écran de charge (docs/seances/essai-ecran-charge.md,
# choix 2.1 de docs/etudes/choix-etudes-05.md) :
#
#   scripts/build-boot-essai-charge.sh
#
# Écrit le 2026-12-06 (branche ecran-charge). Le BOOT d'essai est le BOOT de
# secours de la 0.4.5 (b1lte-root-045-dry.img, noyau #69, zboot.chg=dry) dont
# SEUL uniLoader change : kernel/beyond1lte/uniloader-essai-charge.patch, qui
# garde x0 de S-Boot et recopie dans NOTRE /chosen ce qu'il trouve (lecture
# seule de l'arbre de S-Boot ; aucun registre, aucune écriture hors de notre
# arbre). Aucun noyau recompilé (règle 13) : noyau et arbre sont repris du
# BOOT #69 par scripts/extrait-boot-b1lte.py.
#
# Témoin, avant tout : le même uniLoader SANS le patch, avec ce noyau et cet
# arbre, doit redonner b1lte-root-045-dry.img à l'octet près (empreinte de
# docs/procedures/anciennes/procedure-045.md). Sinon : arrêt, rien n'est produit.
#
# Produit, dans $WORK (jamais ~/src/b1-build, celui de lot-05) :
#   b1lte-essai-charge-045.img, .img.sha256, et l'archive Odin
#   ztos-essai-charge-045.tar (ustar, un seul boot.img, 0/0, 0644).
# Durée attendue : 1 à 2 min (uniLoader seul, compilé de 1 à 9 fois).
set -euo pipefail
export LC_ALL=C

ROOT=$(cd "$(dirname "$0")/.." && pwd)
UNILOADER=${UNILOADER:-$HOME/src/uniLoader}
UNILOADER_COMMIT=e7c9d7ba1bd0d13e4ecf3f962786e10d7d9d0271	# comme build-boot-b1lte.sh
REF=${REF:-$HOME/src/b1-ref/boot.img}
BASE=${BASE:-$HOME/src/ztos-045-main/releves/phase2d/b1lte-root-045-dry}
BASE_SHA=fe917dbfb870e30637adc192d992b1fc7cf04714cde21892e8f89c5c938bd713	# procedure-045.md
BASE_KERNEL="7.3.7-ztos0.4.5-beyond1lte #69"
WORK=${WORK:-$HOME/src/ecran-charge}
INFORM3=0x12345674		# comme build-boot-b1lte.sh : retour de secours vers RECOVERY
PATCH=$ROOT/kernel/beyond1lte/uniloader-essai-charge.patch
CROSS_COMPILE=aarch64-linux-gnu-
BOOT_PART_SIZE=57671680		# partition BOOT du S10 (relevé phase 0b)
NAME=b1lte-essai-charge-045
TAR=ztos-essai-charge-045.tar

arret() { echo "ARRET : $*" >&2; exit 1; }

case "$WORK" in
*/b1-build|*/b1-build/*|*lot-05*) arret "WORK=$WORK : dossier de lot-05, refusé" ;;
esac

echo "=== contrôles ==="
[ "$(git -C "$UNILOADER" rev-parse HEAD)" = "$UNILOADER_COMMIT" ] ||
	arret "uniLoader n'est pas au commit $UNILOADER_COMMIT"
[ -z "$(git -C "$UNILOADER" status --porcelain)" ] || arret "uniLoader modifié ($UNILOADER)"
[ -s "$REF" ] || arret "en-tête de référence absent : $REF"
[ "$(sha256sum < "$BASE.img" | cut -d' ' -f1)" = "$BASE_SHA" ] ||
	arret "$BASE.img n'a pas l'empreinte de procedure-045.md"
[ "$(cat "$BASE.kernel")" = "$BASE_KERNEL" ] || arret "$BASE.kernel : attendu « $BASE_KERNEL »"
grep -q 'zboot\.chg=dry' "$BASE.cmdline" || arret "$BASE.cmdline sans zboot.chg=dry"
[ -s "$PATCH" ] || arret "patch absent : $PATCH"

rm -rf "${WORK:?}"
mkdir -p "$WORK"
python3 -I "$ROOT/scripts/extrait-boot-b1lte.py" "$BASE.img" "$BASE.dtb" "$WORK/extrait"

# construit <dossier> <avec-patch : 0|1> <longueur du noyau>
construit() {
	local st=$1 avec=$2 n=$3
	rm -rf "${st:?}"
	cp -r "$UNILOADER" "$st"
	rm -rf "${st:?}/.git"
	python3 -I "$ROOT/scripts/uniloader-failsafe-b1lte.py" "$st/board/samsung/board-beyond1lte.c" "$INFORM3" > /dev/null
	if [ "$avec" = 1 ]; then
		patch -d "$st" -p1 --forward --no-backup-if-mismatch -s < "$PATCH" ||
			arret "le patch ne s'applique pas"
	fi
	mkdir -p "$st/blob"
	head -c "$n" "$WORK/extrait/Image.max" > "$st/blob/Image"
	cp "$BASE.dtb" "$st/blob/dtb"
	printf '' | gzip -n > "$st/blob/ramdisk"	# 20 octets, comme build-boot-b1lte.sh
	(
		cd "$st"
		make ARCH=aarch64 CROSS_COMPILE=$CROSS_COMPILE beyond1lte_defconfig
		make ARCH=aarch64 CROSS_COMPILE=$CROSS_COMPILE -j"$(nproc)"
	) < /dev/null > "$st.log" 2>&1 || { tail -n 30 "$st.log"; arret "uniLoader ne se construit pas ($st.log)"; }
}

echo "=== témoin : uniLoader sans le patch doit redonner #69 ==="
L=
while read -r n; do
	construit "$WORK/temoin" 0 "$n"
	if cmp -s "$WORK/temoin/uniLoader" "$WORK/extrait/uniLoader.ref"; then L=$n; break; fi
	echo "longueur $n : uniLoader différent"
done < "$WORK/extrait/longueurs"
[ "$L" ] || arret "aucune longueur du noyau ne redonne l'uniLoader de #69 : témoin différent"
python3 -I "$ROOT/scripts/mkboot-v1.py" --ref "$REF" --kernel "$WORK/temoin/uniLoader" \
	--cmdline "console=tty0" -o "$WORK/temoin.img"
[ "$(sha256sum < "$WORK/temoin.img" | cut -d' ' -f1)" = "$BASE_SHA" ] ||
	arret "témoin : BOOT différent de b1lte-root-045-dry.img"
echo "témoin identique à #69 (noyau de $L octets)"

echo "=== essai : même chose, avec le patch ==="
construit "$WORK/essai" 1 "$L"
grep -q 'zt-essai' "$WORK/essai/uniLoader" || arret "essai : chaînes zt-essai absentes de uniLoader"
IMG=$WORK/$NAME.img
python3 -I "$ROOT/scripts/mkboot-v1.py" --ref "$REF" --kernel "$WORK/essai/uniLoader" \
	--cmdline "console=tty0" -o "$IMG"
size=$(stat -c %s "$IMG")
[ "$size" -le "$BOOT_PART_SIZE" ] || arret "image trop grande : $size > $BOOT_PART_SIZE"
# le noyau et l'arbre portés par l'essai sont ceux de #69, octet pour octet
python3 -I "$ROOT/scripts/extrait-boot-b1lte.py" "$IMG" "$BASE.dtb" "$WORK/extrait-essai"
cmp -n "$L" "$WORK/extrait/Image.max" "$WORK/extrait-essai/Image.max" ||
	arret "essai : noyau différent de celui de #69"

echo "=== archive Odin ==="
mkdir -p "$WORK/odin"
cp "$IMG" "$WORK/odin/boot.img"
tar --format=ustar --owner=0 --group=0 --numeric-owner --mode=0644 \
	-C "$WORK/odin" -cf "$WORK/$TAR" boot.img
[ "$(tar -tf "$WORK/$TAR")" = boot.img ] || arret "archive : autre chose que boot.img"
[ "$(tar -xOf "$WORK/$TAR" boot.img | sha256sum | cut -d' ' -f1)" = "$(sha256sum < "$IMG" | cut -d' ' -f1)" ] ||
	arret "archive : boot.img différent de $NAME.img"
(cd "$WORK" && sha256sum "$NAME.img" "$TAR" | tee "$NAME.sha256")
echo "taille : $size octets sur $BOOT_PART_SIZE (partition BOOT), $(( size * 100 / BOOT_PART_SIZE )) %"
echo "ESSAI_CHARGE_OK $WORK/$TAR"

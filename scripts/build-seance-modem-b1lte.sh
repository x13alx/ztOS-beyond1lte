#!/bin/bash
# build-seance-modem-b1lte : prépare le dossier de la partie modem de la séance
# matérielle de la 0.5 (docs/etudes/etude-modem.md 15.8, P2, P3 et P5). Écrit pour
# ztOS beyond1lte le 2026-12-06. Dans WSL, sans root ; rien n'est copié vers
# le téléphone (la copie passe ensuite par la voie W de la séance).
#
#   scripts/build-seance-modem-b1lte.sh
#
#   P2  zprops (BX b05e159, modem/ril/zprops.c) : aarch64, STATIQUE, -O2
#       -Wall, par le gcc croisé du PC (BX le compilait de même, statique,
#       dans sa racine Arch) ; reconstruit seulement si la source a changé ;
#       contrôles : ELF aarch64, aucun interpréteur, aucune bibliothèque
#   P3  zcell.py, zsend.py, zsms.py de BX b05e159 + correctifs du modem 0002
#       à 0004 (0001 ne touche que rild-lite.c), patch --fuzz=0 ; python3
#       les compile sans erreur (compile(), rien d'exécuté)
#   P5  $DEST : modem.sh, zmodem-b1lte, boot-b1lte.prop (du dépôt), les deux
#       modules (build-modem-b1lte.sh, avec sys_rev), rild-lite
#       (build-rild-lite-b1lte.sh), zprops, les trois .py ; puis SUMS
#       (sha256sum, celui que modem.sh contrôle) ; aucun fichier de trop
#
# Les modules et rild-lite ne sont PAS reconstruits ici : ils sont pris
# dans $W/out, et refusés s'ils n'ont pas le paramètre sys_rev, ou si
# rild-lite n'est pas celui du 2026-12-07 (correctifs 0001 à 0005, voie V1).
#
# Variables : BX (~/src/omonullos-beyondx), W (~/src/b1-build/modem-b1lte),
# DEST (~/essai-http/modem), CC (aarch64-linux-gnu-gcc).
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BX=${BX:-$HOME/src/omonullos-beyondx}
W=${W:-$HOME/src/b1-build/modem-b1lte}
DEST=${DEST:-$HOME/essai-http/modem}
CC=${CC:-aarch64-linux-gnu-gcc}
PATCHES=$SRC/devices/samsung-beyond1lte/patches/modem
RILD_SHA=397a3bb755b385bb	# correctifs 0001 à 0007 (V1 sans binder, V2 avec, liste des réseaux), 2026-12-07
NDK=${NDK:-$HOME/omonullos-src/ndk/android-ndk-r27c}
NCC=$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android31-clang
die() { echo "build-seance-modem-b1lte: $*" >&2; exit 1; }
ok() { echo "  ok  $*"; }

[ "$(id -u)" != 0 ] || die "à lancer SANS root"
command -v "$CC" > /dev/null || die "$CC absent"
for d in "$W" "$DEST"; do
	case $(realpath -m "$d") in "$SRC"|"$SRC"/*) die "$d est dans le dépôt" ;; esac
done
git -C "$BX" cat-file -e "b05e159^{commit}" 2>/dev/null || die "$BX : b05e159 absent"
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-seance.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
git -C "$BX" archive b05e159 modem/ril | tar -x -C "$T"
R=$T/modem/ril

# --- P2 : zprops, statique ---
mkdir -p "$W/zprops"
s=$(sha256sum "$R/zprops.c" | cut -d' ' -f1)
if [ -x "$W/zprops/zprops" ] && [ "$(cat "$W/zprops/source" 2>/dev/null)" = "$s $CC" ]; then
	ok "zprops : source inchangee, pas reconstruit"
else
	"$CC" -O2 -Wall -static -o "$T/zprops" "$R/zprops.c" 2> "$T/cc.log" || { cat "$T/cc.log"; die "compilation de zprops"; }
	nw=$(grep -c 'warning:' "$T/cc.log" || true)
	[ "$nw" = 0 ] || sed -n '/warning:/p' "$T/cc.log"
	cp "$T/zprops" "$W/zprops/zprops.new" && mv "$W/zprops/zprops.new" "$W/zprops/zprops"
	echo "$s $CC" > "$W/zprops/source"
	ok "zprops compile (gcc $("$CC" -dumpfullversion), -O2 -static), $nw avertissement(s)"
fi
Z=$W/zprops/zprops
readelf -h "$Z" | grep -q 'Machine:.*AArch64' || die "zprops : pas un ELF aarch64"
readelf -l "$Z" | grep -q 'INTERP' && die "zprops : interpréteur présent (pas statique)"
readelf -d "$Z" 2>/dev/null | grep -q NEEDED && die "zprops : bibliothèques demandées (pas statique)"
ok "zprops : ELF aarch64 statique, sans interpreteur ni bibliotheque, $(stat -c %s "$Z") octets"

# --- P3 : zcell, zsend, zsms corrigés ---
n=0
for p in "$PATCHES"/000[2-4]-*.patch; do
	patch -d "$R" -p1 --forward --fuzz=0 --no-backup-if-mismatch --reject-file=- -s < "$p" ||
		die "correctif $(basename "$p") refusé"
	n=$((n + 1))
done
[ $n = 3 ] || die "$n correctifs (il en faut 3 : 0002 à 0004)"
for f in zcell.py zsend.py zsms.py; do
	python3 -I -c 'import sys; compile(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1], "exec")' "$R/$f" ||
		die "$f : erreur de syntaxe"
done
grep -q '0620' "$R/zcell.py" && grep -q 'imei' "$R/zcell.py" || die "zcell.py sans 0002 ou 0004"
ok "zcell.py (0002, 0004), zsms.py (0003), zsend.py : correctifs appliques, syntaxe python3 juste"

# --- P4 : libzselinux.so (voie V2), le faux libselinux de servicemanager ---
# bionic, par le NDK comme rild-lite ; reconstruit seulement si la source change
ZS=$SRC/kernel/beyond1lte/modem/zselinux.c
mkdir -p "$W/zselinux"
s=$(sha256sum "$ZS" | cut -d' ' -f1)
if [ -s "$W/zselinux/libzselinux.so" ] && [ "$(cat "$W/zselinux/source" 2>/dev/null)" = "$s" ]; then
	ok "libzselinux.so : source inchangee, pas reconstruit"
else
	[ -x "$NCC" ] || die "$NCC absent (NDK r27c)"
	"$NCC" -O2 -Wall -Wextra -Werror -shared -fPIC -fvisibility=hidden -Wl,-soname,libzselinux.so \
		-o "$T/libzselinux.so" "$ZS" 2> "$T/zs.log" || { cat "$T/zs.log"; die "compilation de libzselinux.so"; }
	cp "$T/libzselinux.so" "$W/zselinux/libzselinux.so.new" && mv "$W/zselinux/libzselinux.so.new" "$W/zselinux/libzselinux.so"
	echo "$s" > "$W/zselinux/source"
	ok "libzselinux.so compile (NDK r27c, -Werror)"
fi
ZSO=$W/zselinux/libzselinux.so
readelf -h "$ZSO" | grep -q 'Machine:.*AArch64' || die "libzselinux.so : pas un ELF aarch64"
for l in $(readelf -d "$ZSO" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p'); do
	case $l in libc.so | libdl.so | libm.so) ;; *) die "libzselinux.so : bibliothèque inattendue $l" ;; esac
done
# les onze fonctions que servicemanager et vndservicemanager importent de
# libselinux (readelf du 2026-12-07), plus ioctl
for f in selinux_set_callback selinux_log_callback selinux_vendor_log_callback selinux_status_open \
	selinux_status_updated getcon getpidcon freecon selinux_check_access selabel_lookup selabel_close \
	selinux_android_service_context_handle selinux_android_vendor_service_context_handle ioctl; do
	readelf --dyn-syms -W "$ZSO" | awk -v f="$f" '$7 != "UND" && $8 == f { t = 1 } END { exit !t }' ||
		die "libzselinux.so : $f pas exporté"
done
[ "$(readelf --dyn-syms -W "$ZSO" | awk '$7 != "UND" && $5 == "GLOBAL" && $4 == "FUNC"' | grep -c .)" = 14 ] ||
	die "libzselinux.so : autre chose que les 14 fonctions est exporté"
ok "libzselinux.so : aarch64, bionic seul, 14 fonctions exportees (13 de libselinux, ioctl)"

# --- P5 : le dossier ---
for f in zrn-modem-b1lte.ko zrn_drb.ko rild-lite; do [ -s "$W/out/$f" ] || die "$W/out/$f absent"; done
modinfo -F parm "$W/out/zrn-modem-b1lte.ko" | grep -q '^sys_rev:' || die "module sans sys_rev (build-modem-b1lte.sh)"
[ "$(sha256sum "$W/out/rild-lite" | cut -c1-16)" = "$RILD_SHA" ] || die "rild-lite n'est pas celui du 2026-12-07, avec 0007 ($RILD_SHA…)"
mkdir -p "$DEST"
rm -f "$DEST"/*.new
python3 -I -c 'import sys; compile(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1], "exec")' "$SRC/kernel/beyond1lte/modem/zreseau.py" ||
	die "zreseau.py : erreur de syntaxe"
# l'ancien binaire (0001 à 0006), celui des essais de 12:00 et 12:07, pour comparer
[ "$(sha256sum "$W/out/rild-lite-0006" 2>/dev/null | cut -c1-16)" = 263fc44275abf8f1 ] ||
	die "rild-lite-0006 absent ou autre que 263fc44275abf8f1 (JUSQUA=6 bash scripts/build-rild-lite-b1lte.sh)"
FICHIERS="modem.sh carte.sh zmodem-b1lte boot-b1lte.prop zrn-modem-b1lte.ko zrn_drb.ko rild-lite rild-lite-0006 libzselinux.so zprops zcell.py zsend.py zsms.py zreseau.py"
for f in $FICHIERS; do
	case $f in
	modem.sh|carte.sh|boot-b1lte.prop|zreseau.py) s=$SRC/kernel/beyond1lte/modem/$f ;;
	zmodem-b1lte) s=$SRC/kernel/beyond1lte/zmodem-b1lte.sh ;;
	zprops) s=$Z ;;
	libzselinux.so) s=$ZSO ;;
	*.py) s=$R/$f ;;
	*) s=$W/out/$f ;;
	esac
	install -m 0644 "$s" "$DEST/$f.new" && mv "$DEST/$f.new" "$DEST/$f"
done
chmod 0755 "$DEST/zprops" "$DEST/rild-lite" "$DEST/rild-lite-0006"
for f in "$DEST"/*; do
	b=$(basename "$f")
	case " $FICHIERS SUMS " in *" $b "*) ;; *) die "fichier de trop dans $DEST : $b" ;; esac
done
(cd "$DEST" && sha256sum $FICHIERS > SUMS.new && mv SUMS.new SUMS && sha256sum -c --quiet SUMS) || die "SUMS"
ok "dossier $DEST : $(echo $FICHIERS | wc -w) fichiers et SUMS"
echo "SUMS : $(sha256sum "$DEST/SUMS" | cut -d' ' -f1)"
cat "$DEST/SUMS"
echo "BUILD_SEANCE_MODEM_B1LTE_OK"

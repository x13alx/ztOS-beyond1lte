#!/bin/bash
# test-parametres-06 : les correctifs de Paramètres de la 0.6 (shell 5 :
# 0500 bordures, 0501 sons système, 0502 ZRN Dev Test intégré, 0503 page
# Bluetooth), essayés SANS root et sans téléphone. Écrit pour ztOS beyond1lte,
# 2026-12-14.
#
#   scripts/test-parametres-06.sh [--no-render] [--arbre DOSSIER] [PAGE:HAUTEUR...]
#
# 1. ztmetro/ de omonullos-beyondx b05e159 (git archive) reçoit tous nos
#    correctifs (patch -p1 --forward --fuzz=0, comme build-b1lte-image.sh) ;
#    avec --arbre, c'est DOSSIER (un arbre déjà corrigé, en cours de travail)
#    qui est copié à la place.
# 2. Contrôles du texte obtenu, un par promesse des correctifs (voir plus bas).
# 3. Sans --no-render : settings/ztsettings SEUL est compilé dans la racine
#    arm64 de la dernière image (lecture seule, unshare, comme
#    test-ztmetro-patches.sh), en make -j"$(nproc)" ; puis les pages nommées
#    sont dessinées (--render) en anglais et en français dans
#    releves/ztmetro-rendus/s05/ (ignoré par Git), pour être regardées. Sans
#    page nommée : celles que les quatre correctifs touchent.
#    Durée mesurée le 2026-12-14 : voir docs/versions/06-journal-s05.md.
# 4. Les pages Bluetooth (0503) se dessinent en natif x86-64, par le banc du
#    shell 3 (~/banc-natif, scripts/banc-natif.sh) : Paramètres y parle à un
#    faux bluetoothd (test-parametres-06.d/faux-bluez.c) sur un bus privé
#    (dbus-run-session). Sous qemu, sd-bus ne joint pas dbus-daemon : essayé,
#    bloqué. Sans le banc natif, ces rendus sont sautés et le banc le dit.
#
# Rien n'est écrit hors du dossier temporaire et de releves/.
# Variables : BX (défaut ~/src/omonullos-beyondx), ROOTFS (défaut
# ~/src/b1-image/root), OUT (défaut releves/ztmetro-rendus/s05 du dépôt).
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BX=${BX:-$HOME/src/omonullos-beyondx}
BX_COMMIT=b05e159
ROOTFS=${ROOTFS:-$HOME/src/b1-image/root}
OUT=${OUT:-$SRC/releves/ztmetro-rendus/s05}
PATCHES=$SRC/devices/samsung-beyond1lte/patches/ztmetro
RENDER=1 ARBRE=
PAGES=()
while [ $# -gt 0 ]; do
	case $1 in
	--no-render) RENDER=0 ;;
	--arbre) ARBRE=${2:?--arbre DOSSIER}; shift ;;
	*:*) PAGES+=("$1") ;;
	*) echo "usage : $0 [--no-render] [--arbre DOSSIER] [PAGE:HAUTEUR...]" >&2; exit 2 ;;
	esac
	shift
done
[ ${#PAGES[@]} -gt 0 ] || PAGES=(theme:1500 accents:700 passcode-entry:700 audio:1500 sounds:1100 keyboard:700
	devopts:900 dev-system:1500 dev-hardware:1500 dev-sensors:1100 dev-journal:900 bluetooth:900 bluetooth-device:900)

ok=0 ko=0
check() {	# check LIBELLÉ COMMANDE...
	local l=$1
	shift
	if "$@" > /dev/null 2>&1; then
		echo "OK  $l"
		ok=$((ok + 1))
	else
		echo "KO  $l"
		ko=$((ko + 1))
	fi
}
die() { echo "test-parametres-06: $*" >&2; exit 1; }
# git du dépôt, aussi depuis WSL pour un worktree créé sous Windows (son
# fichier .git donne un chemin « A:/… » que git de WSL ne lit pas)
gitw() {
	if git -C "$SRC" rev-parse --git-dir > /dev/null 2>&1; then
		git -C "$SRC" "$@"
		return
	fi
	local d
	d=$(sed -n 's/^gitdir: //p' "$SRC/.git" 2>/dev/null | tr -d '\r')
	case $d in
	[A-Za-z]:/*) d="/mnt/$(printf %s "${d%%:*}" | tr 'A-Z' 'a-z')${d#?:}" ;;
	esac
	git -c safe.directory='*' --git-dir="${d%/worktrees/*}" "$@"
}
[ "$(id -u)" != 0 ] || die "à lancer SANS root"

T=$(mktemp -d "${TMPDIR:-/tmp}/zt-param06.XXXXXX")
trap 'rm -rf "${T:?}"' EXIT
Z=$T/src
mkdir -p "$Z"
if [ -n "$ARBRE" ]; then
	[ -f "$ARBRE/settings/ztsettings.c" ] || die "$ARBRE n'est pas un arbre de ztMETRO"
	cp -a "$ARBRE/." "$Z/"
	rm -rf "${Z:?}/.git"
	find "$Z" -name '*.orig' -delete
	(cd "$Z" && make -s clean > /dev/null 2>&1) || true
else
	[ "$(git -C "$BX" rev-parse --short HEAD 2>/dev/null)" = $BX_COMMIT ] || die "$BX n'est pas omonullos-beyondx $BX_COMMIT"
	git -C "$BX" archive $BX_COMMIT ztmetro | tar -x -C "$Z" --strip-components=1
	for p in "$PATCHES"/[0-9][0-9][0-9][0-9]-*.patch; do
		(cd "$Z" && patch -p1 --forward --fuzz=0 -s < "$p") || die "$(basename "$p") ne s'applique pas"
	done
fi
# zbt (le client Bluetooth du shell 16, applis/commun/bt.c du dépôt) : à
# l'image, build-b1lte-image.sh le copie dans ztmetro/zbt/ (demande au shell 1) ;
# ici, pris dans le dépôt, ou à défaut sur la branche du shell 16
if grep -q 'zbt/bt.c' "$Z/Makefile" && [ ! -f "$Z/zbt/bt.c" ]; then
	mkdir -p "$Z/zbt"
	for f in bt.c bt.h; do
		if [ -f "$SRC/applis/commun/$f" ]; then
			cp "$SRC/applis/commun/$f" "$Z/zbt/$f"
		else
			gitw show "origin/06-s16-bt-capteurs:applis/commun/$f" > "$Z/zbt/$f" ||
				die "zbt : ni applis/commun/$f ni la branche 06-s16-bt-capteurs"
		fi
	done
fi
ZS=$Z/settings/ztsettings.c
ZE=$Z/core/ztedge.h
fn() { sed -n "/^static [a-z_ ]*[ *]$1(.*) {\$/,/^}\$/p" "$ZS"; }	# le corps d'une fonction de Paramètres

# 0500 à 0503 : un .inc par correctif, lus aussi par scripts/ztmetro-controles.d/
# shellcheck source=/dev/null
. "$SRC/scripts/test-parametres-06-bords.inc"

# Les contrôles des correctifs suivants ne tournent que s'ils sont là.
if grep -q 'PAGE_SOUNDS' "$ZS"; then
	# shellcheck source=/dev/null
	. "$SRC/scripts/test-parametres-06-sons.inc"
fi
if [ -f "$Z/settings/devpages.h" ]; then
	# shellcheck source=/dev/null
	. "$SRC/scripts/test-parametres-06-dev.inc"
fi
if [ -f "$Z/settings/btpage.h" ]; then
	# shellcheck source=/dev/null
	. "$SRC/scripts/test-parametres-06-bt.inc"
fi
# vague 2 : un .inc par correctif, lu quand le correctif est dans la série
for v2 in 0504:clavier 0505:titre 0506:pieces 0507:reglages 0508:noms 0509:volets; do
	if ls "$PATCHES/${v2%%:*}"-*.patch > /dev/null 2>&1; then
		# shellcheck source=/dev/null
		. "$SRC/scripts/test-parametres-06-${v2#*:}.inc"
	fi
done

if [ "$RENDER" = 0 ]; then
	echo "== $ok OK, $ko KO (sans compilation ni rendu)"
	[ "$ko" = 0 ]
	exit
fi

echo "== compilation de settings/ztsettings dans la racine arm64, puis rendus"
[ -d "$ROOTFS/usr" ] || die "pas de racine arm64 dans $ROOTFS"
mkdir -p "$T/png" "$T/home/.config/ztmetro" "$T/run" "$T/fake" "$T/hw/proc/device-tree" "$T/hw/sys/devices/system/cpu" \
	"$T/hw/proc/asound" "$T/hw/sys/class/input/event3/device/capabilities"
printf 'Samsung Galaxy S10 (SM-G973F)\0' > "$T/fake/model"
printf 'NAME="ztOS"\nPRETTY_NAME="ztOS 0.6 (essai)"\n' > "$T/fake/os-release"
printf 'samsung,beyond1lte\0samsung,exynos9820\0' > "$T/hw/proc/device-tree/compatible"
printf 'MemTotal:        7425532 kB\nMemFree:         5500000 kB\nMemAvailable:    5816348 kB\nSwapTotal:             0 kB\nSwapFree:              0 kB\n' > "$T/hw/proc/meminfo"
echo '0.52 0.58 0.59 2/183 1234' > "$T/hw/proc/loadavg"
echo 0-7 > "$T/hw/sys/devices/system/cpu/online"
# une carte son et un moteur : les pages disent ce qu'elles diront sur le S10
printf ' 0 [beyond         ]: beyond - beyond\n' > "$T/hw/proc/asound/cards"
echo 107030000 > "$T/hw/sys/class/input/event3/device/capabilities/ff"
# le hub de capteurs, comme ztoscsf-sensord le publie (valeurs d'essai)
mkdir -p "$T/hw/run/ztoscsf-sensors" "$T/hw/sys/class/drm/card0-Unknown-1"
echo "312 5400 80 90 70 240" > "$T/hw/run/ztoscsf-sensors/light"
echo "0.12 -0.04 9.79" > "$T/hw/run/ztoscsf-sensors/accel"
echo connected > "$T/hw/sys/class/drm/card0-Unknown-1/status"
echo "console=ram essai" > "$T/hw/proc/cmdline"
# 0506 : des pièces de la 0.6 dans tous les états (témoins, modules, preuves)
mkdir -p "$T/hw/var/lib/ztos" "$T/hw/etc/ztos" "$T/hw/run/zsonde" "$T/hw/sys/module/zsondes_b1lte/parameters" \
	"$T/hw/sys/module/max77705_chargeur_b1lte/parameters" "$T/hw/sys/module/max77705_prise_b1lte/parameters" \
	"$T/hw/sys/module/max77705_topsys_b1lte"
: > "$T/hw/var/lib/ztos/chgnoyau.sim"
: > "$T/hw/var/lib/ztos/hub.off"
: > "$T/hw/etc/ztos/donnees-ipv6.on"
echo dry > "$T/hw/sys/module/zsondes_b1lte/parameters/mode"
echo dry > "$T/hw/sys/module/max77705_chargeur_b1lte/parameters/mode"
echo N > "$T/hw/sys/module/max77705_prise_b1lte/parameters/rapide"
echo 3870 > "$T/hw/run/zsonde/batterie"
# 0507 : ce que zson-b1lte a fait du son des appels à ce démarrage
echo allume > "$T/hw/run/zson-b1lte.appel"
[ ! -d "$SRC/scripts/test-parametres-06.d" ] || cp -r "$SRC/scripts/test-parametres-06.d/." "$T/"
printf '%s\n' "${PAGES[@]}" > "$T/pages"
cat > "$T/inner.sh" <<'INNER'
set -eu
cd /tmp/zt/src
D='-DZT_DT_MODEL=\"/tmp/zt/fake/model\" -DZT_OS_RELEASE=\"/tmp/zt/fake/os-release\" -DZT_OS_RELEASE_LIB=\"/tmp/zt/fake/lib-os-release\" -DZT_HW_ROOT=\"/tmp/zt/hw\"'
make -s -j"$(nproc)" --output-sync=target CFLAGS="-O2 $D" settings/ztsettings > /tmp/zt/build.log 2>&1 ||
	{ tail -n 40 /tmp/zt/build.log; exit 1; }
export HOME=/tmp/zt/home XDG_RUNTIME_DIR=/tmp/zt/run LANG=C.UTF-8
[ ! -f /tmp/zt/env.sh ] || . /tmp/zt/env.sh
for lang in en fr; do
	printf 'language = %s\n' "$lang" > "$HOME/.config/ztmetro/config"
	[ ! -f /tmp/zt/config.plus ] || cat /tmp/zt/config.plus >> "$HOME/.config/ztmetro/config"
	while IFS=: read -r page height; do
		out=/tmp/zt/png/$page-$lang
		case $page in bluetooth*) continue ;; esac	# en natif, plus bas
		ZTLANG_MISSING=1 ZT_RENDER_HEIGHT=$height ./settings/ztsettings --render "$page" "$out.png" \
			> "$out.log" 2>&1 || echo "code $?" >> "$out.log"
	done < /tmp/zt/pages
done
INNER
unshare -r -m --propagation private bash -s "$ROOTFS" "$T" <<'NS'
set -eu
R=$1 T=$2
mount --bind "$R" "$R"
mount -o remount,bind,ro "$R"
mount -t tmpfs tmpfs "$R/tmp"
mkdir "$R/tmp/zt"
mount --bind "$T" "$R/tmp/zt"
mount --rbind /dev "$R/dev"
mount --rbind /proc "$R/proc"
chroot "$R" /usr/bin/env -i PATH=/usr/bin:/usr/local/bin /bin/sh /tmp/zt/inner.sh
NS
# 0503 : les pages Bluetooth, en natif, sur le faux bluetoothd
if grep -q '^bluetooth' "$T/pages" && grep -q 'zbt/bt.c' "$Z/Makefile"; then
	BN=${BANC_NATIF:-$SRC/scripts/banc-natif.sh}
	if [ ! -f "$BN" ]; then
		BN=$T/banc-natif.sh
		gitw show origin/06-s03-coeur:scripts/banc-natif.sh > "$BN" 2> /dev/null || BN=
	fi
	if [ -n "$BN" ] && [ -d "$HOME/banc-natif" ] && command -v dbus-run-session > /dev/null; then
		echo "== pages Bluetooth : compilation native (banc du shell 3), faux bluetoothd"
		(
			eval "$(bash "$BN" env)"
			N=$T/natif
			cp -a "$Z" "$N"
			cd "$N"
			make -s clean > /dev/null 2>&1 || true
			# (\" : make passe la ligne à sh, qui ôte une couche de guillemets)
			DN=$(printf -- '-DZT_DT_MODEL=\\"%s\\" -DZT_OS_RELEASE=\\"%s\\" -DZT_OS_RELEASE_LIB=\\"%s\\" -DZT_HW_ROOT=\\"%s\\"' \
				"$T/fake/model" "$T/fake/os-release" "$T/fake/lib-os-release" "$T/hw")
			make -s -j"$(nproc)" CFLAGS="-O2 $DN" settings/ztsettings > "$T/build-natif.log" 2>&1 ||
				{ tail -n 20 "$T/build-natif.log"; exit 1; }
			gcc -O1 -Wall -o "$T/faux-bluez" "$T/faux-bluez.c" $(pkg-config --cflags --libs libsystemd) >> "$T/build-natif.log" 2>&1
			export HOME=$T/home XDG_RUNTIME_DIR=$T/run
			for lang in en fr; do
				printf 'language = %s\n' "$lang" > "$HOME/.config/ztmetro/config"
				grep '^bluetooth' "$T/pages" | while IFS=: read -r page height; do
					out=$T/png/$page-$lang
					ZTLANG_MISSING=1 ZT_RENDER_HEIGHT=$height timeout 60 dbus-run-session -- sh -c \
						'"$1" 2> "$3.bluez" & sleep 0.3; DBUS_SYSTEM_BUS_ADDRESS=$DBUS_SESSION_BUS_ADDRESS \
						timeout 30 ./settings/ztsettings --render "$2" "$3.png"; c=$?; kill $! 2>/dev/null; exit $c' \
						sh "$T/faux-bluez" "$page" "$out" > "$out.log" 2>&1 || echo "code $?" >> "$out.log"
				done
			done
			# 0508 : la liste avec des noms hostiles (faux-bluez FAUX_CAS=noms), sans nom masqué
			printf 'language = fr\nbt_unnamed = on\n' > "$HOME/.config/ztmetro/config"
			FAUX_CAS=noms ZT_RENDER_HEIGHT=1500 timeout 60 dbus-run-session -- sh -c \
				'"$1" 2> /dev/null & sleep 0.3; DBUS_SYSTEM_BUS_ADDRESS=$DBUS_SESSION_BUS_ADDRESS \
				timeout 30 ./settings/ztsettings --render bluetooth "$2.png"; c=$?; kill $! 2>/dev/null; exit $c' \
				sh "$T/faux-bluez" "$T/png/bluetooth-hostile" > "$T/png/bluetooth-hostile.log" 2>&1 ||
				echo "code $?" >> "$T/png/bluetooth-hostile.log"
		) || echo "    (compilation native en échec : build-natif.log)"
		if [ -f "$T/png/bluetooth-hostile.log" ]; then
			check "0503, 0508 : noms hostiles (format, UTF-8 coupé, contrôles, sens) dessinés sans plantage ni avertissement" bash -c \
				'test -s "$1.png" && ! grep -q "Invalid UTF-8\|code [0-9]" "$1.log"' _ "$T/png/bluetooth-hostile"
		fi
	else
		echo "    (pages Bluetooth : pas de banc natif ou pas de dbus-run-session, rendus sautés)"
		grep '^bluetooth' "$T/pages" | while IFS=: read -r page _; do
			echo "no page called $page here (sans banc natif)" > "$T/png/$page-en.log"
		done
	fi
fi
# les avertissements de Paramètres, sans numéro de ligne, comparés à ceux de
# l'arbre 0132 (scripts/test-parametres-06.ref) : aucun nouveau
grep -E "warning:" "$T/build.log" | grep -E "^settings/|core/ztedge|^zbt/" | sed -E "s/:[0-9]+:[0-9]+: /: /" | sort -u > "$T/avertissements"
check "compilation : aucun avertissement nouveau dans Paramètres (référence : arbre 0132)" bash -c \
	'[ -z "$(comm -23 "$1" <(sort -u "$2"))" ]' _ "$T/avertissements" "$SRC/scripts/test-parametres-06.ref"
comm -23 "$T/avertissements" <(sort -u "$SRC/scripts/test-parametres-06.ref") | sed "s/^/    /" || true
while IFS=: read -r page height; do
	for lang in en fr; do
		if grep -q "no page called" "$T/png/$page-$lang.log" 2>/dev/null; then
			echo "    ($page : page absente de cet arbre, rendu sauté)"
			continue
		fi
		check "rendu $page-$lang.png ($height points)" test -s "$T/png/$page-$lang.png"
	done
	# ce que le français n'a pas : chaque texte dessiné sans traduction est dit par ztlang
	if [ -s "$T/png/$page-fr.png" ]; then
		# un texte écrit tel quel dans les sources de Paramètres et dessiné sans
		# traduction est un KO ; un texte fabriqué (nom de fichier, nombre) ou une
		# marque (scripts/test-parametres-06.marques) ne l'est pas
		sed -n 's/^ztlang: missing "\(.*\)"$/\1/p' "$T/png/$page-fr.log" | sort -u > "$T/manque"
		: > "$T/manque.ko"
		while IFS= read -r m; do
			[ ${#m} -gt 1 ] || continue
			grep -qxF -- "$m" "$SRC/scripts/test-parametres-06.marques" && continue
			grep -qF -- "\"$m\"" "$Z"/settings/*.c "$Z"/settings/*.h && echo "$m" >> "$T/manque.ko"
		done < "$T/manque"
		check "français complet sur la page $page" test ! -s "$T/manque.ko"
		sed "s/^/    sans traduction : /" "$T/manque.ko"
	fi
done < "$T/pages"
mkdir -p "$OUT"
cp "$T"/png/*.png "$OUT/" 2>/dev/null || true
cp "$T"/png/*.log "$T"/build*.log "$OUT/" 2>/dev/null || true
echo "rendus : $OUT"
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]

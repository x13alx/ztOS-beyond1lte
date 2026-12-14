#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# test-appel-sonnerie : la sonnerie et le vibreur d'un appel entrant par
# ztphone (correctif ztMETRO 0120), sans téléphone, sans racine arm64.
# Écrit pour ztOS beyond1lte, 2026-12-13 (branche 053-appel, lot « appel
# entrant », A2 ; docs/etudes/etude-appel-entrant.md, section 4).
#
#   scripts/test-appel-sonnerie.sh [--rendu]     (dans WSL)
#
# --rendu (en plus, ≈ 3 min) : ztphone compilé dans la racine arm64 de la
# dernière image (~/src/b1-image/root, lecture seule, unshare, comme
# test-ztmetro-patches.sh), puis « --render call-incoming » et « call » en
# anglais, français et allemand, ZTLANG_MISSING=1 : aucun texte de l'appel
# entrant sans traduction. PNG dans releves/appel-rendus/ (ignoré par Git).
#
# 1. ztmetro/ de omonullos-beyondx b05e159 (git archive), deux fois : avec
#    les correctifs 0001 à 0120, et avec 0001 à 0119 (contre-épreuve) ;
#    options de build-b1lte-image.sh (patch -p1 --forward --fuzz=0).
# 2. Le bloc de ztphone.c de « static pid_t loop_pid; » à la fin de
#    call_sound est extrait et compilé par le gcc du PC avec
#    scripts/test-appel-sonnerie.c ; pw-play est un faux, qui note ses
#    arguments.
# 3. Dans un espace de noms (unshare -r -m), des tmpfs sur /usr/local/share
#    et /var/local tiennent les dossiers des sons de l'image et des données ;
#    rien n'est écrit hors de ces tmpfs et du dossier temporaire.
# Cas : sans choix (le défaut, dans ring/), un choix dans phone/, un choix
# téléchargé (données), un choix disparu (le défaut), appel décroché (rien),
# vibreur coupé, son de fin d'appel ; et sans 0120, le défaut ne sonne pas.
set -euo pipefail

if [ "${1:-}" = --dedans ]; then
	T=$2
	mount -t tmpfs tmpfs /usr/local/share
	mount -t tmpfs tmpfs /var/local
	S=/usr/local/share/sounds/ztos D=/var/local/share/sounds/ztos
	mkdir -p "$S/phone" "$S/ring" "$D/phone"
	for f in "$S/ring/omonullos-ring.wav" "$S/phone/Ring05.wav" "$S/phone/Busy.wav" \
			"$D/phone/Telecharge.wav"; do
		printf 'RIFF' > "$f"
	done
	cas() {	# cas NOM ARBRE CONFIG-SONNERIE CONFIG-VIBREUR -- ARGS...
		local nom=$1 arbre=$2 sonnerie=$3 vibreur=$4
		shift 5
		local h=$T/home-$nom
		mkdir -p "$h/.config/ztmetro"
		[ -z "$sonnerie" ] || echo "$sonnerie" > "$h/.config/ztmetro/ringtone"
		[ -z "$vibreur" ] || echo "$vibreur" > "$h/.config/ztmetro/ring-vibration"
		: > "$T/pw-$nom.log"
		HOME=$h PWLOG=$T/pw-$nom.log PATH=$T/bin:$PATH "$T/sonnerie-$arbre" "$@" > "$T/out-$nom.txt"
	}
	cas defaut avec "" "" -- appel incoming
	cas phone avec Ring05.wav "" -- appel incoming
	cas donnees avec Telecharge.wav "" -- appel incoming
	cas disparu avec Parti.wav "" -- appel incoming
	cas decroche avec "" "" -- appel active
	cas sans-vibreur avec "" "1 1 off" -- appel incoming
	cas fin avec "" "" -- fin Busy.wav
	cas defaut-sans0120 sans "" "" -- appel incoming
	exit 0
fi

RENDU=0
case "${1:-}" in
'') ;;
--rendu) RENDU=1 ;;
*) echo "option inconnue : $1 (--rendu)" >&2; exit 2 ;;
esac
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BX=${BX:-$HOME/src/omonullos-beyondx}
ROOTFS=${ROOTFS:-$HOME/src/b1-image/root}
BX_COMMIT=b05e159
P=$SRC/devices/samsung-beyond1lte/patches/ztmetro
ok=0 ko=0
pass() { ok=$((ok + 1)); echo "OK $*"; }
fail() { ko=$((ko + 1)); echo "KO $*"; }
check() { local q=$1; shift; if "$@"; then pass "$q"; else fail "$q"; fi; }
die() { echo "test-appel-sonnerie : $*" >&2; exit 2; }

[ "$(git -C "$BX" rev-parse --short HEAD 2>/dev/null)" = $BX_COMMIT ] || die "$BX n'est pas omonullos-beyondx $BX_COMMIT"
[ -d /var/local ] && [ -d /usr/local/share ] || die "/var/local ou /usr/local/share absent"
command -v unshare > /dev/null || die "unshare absent"
CC=${CC:-gcc}
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-sonnerie.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT

for a in avec sans; do
	mkdir -p "$T/$a"
	git -C "$BX" archive $BX_COMMIT ztmetro | tar -x -C "$T/$a"
	for p in "$P"/0*.patch; do
		[ $a = sans ] && [ "$(basename "$p")" \> 0120 ] && continue
		patch -d "$T/$a/ztmetro" -p1 --forward --fuzz=0 -s < "$p" || die "$(basename "$p") ne s'applique pas ($a)"
	done
	Z=$T/$a/ztmetro
	awk '/^static pid_t loop_pid;/{p=1} p{print} p&&/^static void call_sound\(void\) \{/{c=1} c&&/^}$/{exit}' \
		"$Z/phone/ztphone.c" > "$T/$a/ztphone-sonnerie.inc"
	"$CC" -O2 -Wall -Wno-unused-function -I"$T/$a" -I"$Z/core" -o "$T/sonnerie-$a" \
		"$SRC/scripts/test-appel-sonnerie.c" -lm 2> "$T/w-$a" || { cat "$T/w-$a"; die "compilation ($a)"; }
	grep -E 'warning:' "$T/w-$a" | sed -E 's/^[^ ]*:[0-9]+:[0-9]+://' | sort > "$T/wn-$a" || true
done
Z=$T/avec/ztmetro
check "0120 s'applique après 0001 à 0119, à --fuzz=0" test -s "$Z/phone/ztphone.c"
check "bloc extrait : sound_stop, ring_volume, zcell_rings, sound_play, ringtone, ring_vibration, call_sound" bash -c \
	'for f in sound_stop ring_volume zcell_rings sound_play ringtone ring_vibration call_sound; do
		grep -q "^static [a-z]* $f(" "$1" || exit 1; done' _ "$T/avec/ztphone-sonnerie.inc"
check "aucun avertissement nouveau par rapport à 0001 à 0119 ($(wc -l < "$T/wn-sans") avant)" \
	bash -c '! comm -13 "$1" "$2" | grep -q .' _ "$T/wn-sans" "$T/wn-avec"
check "0120 : sound_play cherche par zt_ringtone_file (phone/, ring/, données)" bash -c \
	'f=$(sed -n "/^static void sound_play(/,/^}/p" "$1") &&
	 grep -qF "	zt_ringtone_file(file, path, sizeof(path));" <<<"$f" &&
	 grep -qF "	if (!path[0]) return;" <<<"$f" && ! grep -q "PHONE_SOUNDS" <<<"$f"' _ "$Z/phone/ztphone.c"
check "0120 : une sonnerie disparue sonne comme celle par défaut (ringtone)" bash -c \
	'sed -n "/^static void ringtone(/,/^}/p" "$1" | grep -qF "if (!found[0]) snprintf(out, size, \"%s\", ZT_RING_DEFAULT);"' _ "$Z/phone/ztphone.c"
check "0120 : « ignore » traduit (fr ignorer, de ignorieren)" bash -c \
	'grep -qxF "{ \"ignore\", \"ignorer\" }," "$1/core/ztlang-fr.h" && grep -qxF "{ \"ignore\", \"ignorieren\" }," "$1/core/ztlang-de.h"' _ "$Z"
check "0120 : --render call-incoming dessine un appel entrant, sans durée" bash -c \
	'f=$(sed -n "/^int main(/,/^}/p" "$1") &&
	 grep -qF "bool coming_in = !strcmp(argv[2], \"call-incoming\");" <<<"$f" &&
	 grep -qF "snprintf(state, sizeof(state), coming_in ? \"incoming\" : \"active\");" <<<"$f" &&
	 grep -qF "answered_at = coming_in ? 0 : time(NULL) - 83;" <<<"$f"' _ "$Z/phone/ztphone.c"
check "ztphone sonne lui-même sur le S10 (zcell_rings : beyondx seulement, inchangé)" \
	grep -qF 'known = strstr(compat, "beyondx") != NULL;' "$Z/phone/ztphone.c"

mkdir -p "$T/bin"
cat > "$T/bin/pw-play" <<'EOF'
#!/bin/bash
echo "$*" >> "$PWLOG"
exec sleep 2
EOF
chmod 755 "$T/bin/pw-play"
unshare -r -m bash "${BASH_SOURCE[0]}" --dedans "$T"

lu() { head -n1 "$T/pw-$1.log"; }
vibe() { sed -n 's/^vibe=\[\(.*\)\]$/\1/p' "$T/out-$1.txt"; }
R=/usr/local/share/sounds/ztos
check "sans choix : la sonnerie par défaut, dans ring/, au volume de la sonnerie (70 %)" \
	test "$(lu defaut)" = "--volume 0.70 $R/ring/omonullos-ring.wav"
check "sans choix : le vibreur part avec la même sonnerie" bash -c '[[ "$1" == *" omonullos-ring.wav" ]]' _ "$(vibe defaut)"
check "choix dans phone/ : Ring05.wav" test "$(lu phone)" = "--volume 0.70 $R/phone/Ring05.wav"
check "choix téléchargé (données, 0079) : /var/local/share" \
	test "$(lu donnees)" = "--volume 0.70 /var/local/share/sounds/ztos/phone/Telecharge.wav"
check "choix disparu : la sonnerie par défaut, et le vibreur avec elle" bash -c \
	'[ "$1" = "--volume 0.70 $3/ring/omonullos-ring.wav" ] && [[ "$2" == *" omonullos-ring.wav" ]]' _ \
	"$(lu disparu)" "$(vibe disparu)" "$R"
check "appel décroché : ni sonnerie ni vibreur" bash -c '[ ! -s "$1" ] && [ -z "$2" ]' _ "$T/pw-decroche.log" "$(vibe decroche)"
check "vibreur coupé dans les Paramètres : la sonnerie seule" bash -c \
	'[ "$1" = "--volume 0.70 $3/ring/omonullos-ring.wav" ] && [ -z "$2" ]' _ "$(lu sans-vibreur)" "$(vibe sans-vibreur)" "$R"
check "son de fin d'appel : phone/Busy.wav, une fois" bash -c \
	'[ "$(cat "$1")" = "--volume 0.70 $2/phone/Busy.wav" ]' _ "$T/pw-fin.log" "$R"
check "contre-épreuve, sans 0120 : la sonnerie par défaut ne sonne pas (le défaut corrigé)" \
	test ! -s "$T/pw-defaut-sans0120.log"

if [ "$RENDU" = 1 ]; then
	[ -x "$ROOTFS/usr/bin/cc" ] || [ -x "$ROOTFS/usr/bin/gcc" ] || die "pas de compilateur dans $ROOTFS"
	mkdir -p "$T/png"
	cat > "$T/inner.sh" <<'INNER'
set -eu
cd /tmp/zt/avec/ztmetro
make -s -j"$(nproc)" CFLAGS="-O2" phone/ztphone > /tmp/zt/build-rendu.log 2>&1 || { tail -n 30 /tmp/zt/build-rendu.log; exit 1; }
for l in en fr de; do
	mkdir -p /tmp/zt/home-r-$l/.config/ztmetro /tmp/zt/run-$l
	printf 'language = %s\n' $l > /tmp/zt/home-r-$l/.config/ztmetro/config
	for p in call-incoming call; do
		HOME=/tmp/zt/home-r-$l XDG_RUNTIME_DIR=/tmp/zt/run-$l LANG=C.UTF-8 ZTLANG_MISSING=1 \
			./phone/ztphone --render $p /tmp/zt/png/$p-$l.png > /dev/null 2> /tmp/zt/missing-$p-$l || true
	done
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
	check "rendu : ztphone compilé dans la racine arm64" test -x "$T/avec/ztmetro/phone/ztphone"
	for l in en fr de; do
		for p in call-incoming call; do
			check "rendu $p-$l.png" test -s "$T/png/$p-$l.png"
		done
	done
	for l in fr de; do
		# (les données d'exemple du rendu, nom et numéro, ne se traduisent pas)
		sed -n 's/^ztlang: missing "\(.*\)"$/\1/p' "$T/missing-call-incoming-$l" |
			grep -vxF -e 'Amara Perera' -e '0771234567' | sort -u > "$T/manque-$l" || true
		check "rendu call-incoming ($l) : aucun texte sans traduction" test ! -s "$T/manque-$l"
		sed "s/^/    [manque $l] /" "$T/manque-$l"
	done
	OUT=$SRC/releves/appel-rendus
	mkdir -p "$OUT"
	cp "$T"/png/*.png "$OUT/"
	echo "rendus : $OUT"
fi
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]

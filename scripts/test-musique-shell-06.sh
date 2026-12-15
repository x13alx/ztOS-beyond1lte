#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# test-musique-shell-06 : les correctifs de ztMETRO du shell 24 (Musique), essayés
# sans root et sans téléphone. Écrit pour ztOS (Galaxy S10) par x13alx, avec
# Claude (Anthropic), 2026-12-14 (branche 06-s24-musique).
#
#   scripts/test-musique-shell-06.sh            contrôles du texte (quelques secondes)
#   scripts/test-musique-shell-06.sh --compile  en plus : ztmetro compilé dans la racine
#                                               arm64 (qemu, 2 à 3 min), rendus --render
#
# L'arbre corrigé est celui du banc natif (scripts/banc-natif.sh arbre : b05e159
# et tous les correctifs du dépôt, --fuzz=0), copié : il n'est pas modifié.
# Les rendus vont dans releves/musique-06-rendus/ (ignoré par Git).
# Variables : ROOTFS (défaut ~/src/b1-image/root).
set -euo pipefail
ICI=$(cd "$(dirname "$0")/.." && pwd)
ROOTFS=${ROOTFS:-$HOME/src/b1-image/root}
OUT="$ICI/releves/musique-06-rendus"
COMPILE=0
[ "${1:-}" = --compile ] && COMPILE=1
ok=0 ko=0
pass() { echo "OK  $*"; ok=$((ok + 1)); }
fail() { echo "KO  $*"; ko=$((ko + 1)); }
check() { local d=$1; shift; if "$@" > /dev/null 2>&1; then pass "$d"; else fail "$d"; fi; }

A=$("$ICI/scripts/banc-natif.sh" arbre 2> /dev/null | tail -n 1)
[ -f "$A/ztmetro.c" ] || { echo "pas d'arbre corrigé"; exit 2; }
T=$(mktemp -d)
cp -r "$A" "$T/src"

Z=$T/src
check "2400 : ztnotifyd envoie « mediainfo »" grep -q 'mediainfo %s|%lld|%lld|%ld' "$Z/notifyd/ztnotifyd.c"
check "2401 : « mediainfo » reçue par le shell" grep -q 'strncmp(line, "mediainfo ", 10) == 0' "$Z/ztmetro.c"
check "2401 : la carte à la maquette (media_card_paint)" grep -q '^static void media_card_paint(struct zt_server \*server, cairo_t \*cr) {' "$Z/ztmetro.c"
check "2401 : la minuterie de la barre n'existe que centre ouvert et en lecture" grep -q '^static void media_tick_sync(struct zt_server \*server) {' "$Z/ztmetro.c"
check "2401 : seule la rangée des boutons répond" grep -q 'y >= shade_media_y(server) + SHADE_MEDIA_TOP && y < shade_media_y(server) + SHADE_MEDIA_H - 6' "$Z/ztmetro.c"

if [ "$COMPILE" = 1 ]; then
	[ -x "$ROOTFS/usr/bin/gcc" ] || { echo "pas de gcc dans $ROOTFS"; exit 2; }
	mkdir -p "$T/home/.config/ztmetro" "$T/shell" "$T/run"
	printf 'scale = 4\nlanguage = fr\n' > "$T/home/.config/ztmetro/config"
	# une pochette : un dégradé fait par python3 (PNG), copiée dans l'arbre de rendu
	python3 - "$T/pochette.png" <<'PY'
import struct, sys, zlib
w = h = 96
lignes = b"".join(b"\0" + bytes(c for x in range(w) for c in (200 - x, 60 + x, 120 + y // 2)) for y in range(h))
def bloc(t, d): return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
open(sys.argv[1], "wb").write(b"\x89PNG\r\n\x1a\n" + bloc(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
	+ bloc(b"IDAT", zlib.compress(lignes)) + bloc(b"IEND", b""))
PY
	cat > "$T/inner.sh" <<'INNER'
set -eu
cd /tmp/zt/src
make -j"$(nproc)" --output-sync=target ztmetro > /tmp/zt/build.log 2>&1 || { tail -n 40 /tmp/zt/build.log; exit 1; }
export HOME=/tmp/zt/home XDG_RUNTIME_DIR=/tmp/zt/run
mkdir -p /tmp/zt/avec /tmp/zt/sans
ZTMETRO_MEDIA='Playing|Gymnopédie n° 1, lent et douloureux, pour piano seul|Erik Satie|fauxlecteur' \
ZTMETRO_MEDIAINFO='/tmp/zt/pochette.png|221000|84000|0' \
ZTMETRO_RENDER_SIZE=360x760 timeout 300 ./ztmetro --render /tmp/zt/avec > /tmp/zt/avec.log 2>&1 || true
ZTMETRO_MEDIA='Paused|Titre du morceau|Artiste A|fauxlecteur' ZTMETRO_MEDIAINFO='|0|0|0' \
ZTMETRO_RENDER_SIZE=360x760 timeout 300 ./ztmetro --render /tmp/zt/sans > /tmp/zt/sans.log 2>&1 || true
INNER
	debut=$SECONDS
	if unshare -r -m --propagation private bash -s "$ROOTFS" "$T" <<'NS'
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
	then pass "ztmetro compilé dans la racine arm64 ($((SECONDS - debut)) s avec les rendus)"
	else fail "ztmetro ne compile pas"; fi
	# aucun avertissement dans les lignes du correctif 2401 (numéros pris dans le correctif)
	nouveaux=$(grep -cE '^ztmetro\.c:[0-9]+:[0-9]+: warning:.*(media_card|media_tick|media_art|media_position|mediainfo)' "$T/build.log" || true)
	check "2401 : aucun avertissement dans ses fonctions" [ "$nouveaux" = 0 ]
	check "rendu shade-media.png (avec pochette)" test -s "$T/avec/shade-media.png"
	check "rendu shade-media.png (sans pochette)" test -s "$T/sans/shade-media.png"
	check "2401 : carte de 156, pochette lue, barre vers 84 s sur 221 s (le rendu prend du temps, ça joue), boutons à 54 points du haut de leur rangée" \
		grep -qE 'render: card 2401: art read, app -, bar [0-9]+ of [0-9]+ at 8[456][0-9]{3} of 221000 ms, card 156 high, buttons 96 180 264 at 124$' "$T/avec.log"
	check "2401 : sans pochette ni durée : la couleur, barre vide" \
		grep -qE 'render: card 2401: art none, app -, bar 0 of [0-9]+ at 0 of 0 ms, card 156 high' "$T/sans.log"
	check "0046 et 2401 : les boutons de la carte répondent 11 12 13 sur leur rangée ; les notifications à 162 sous elle" \
		grep -qE 'render: media ".*" "Erik Satie" player fauxlecteur playing 1; shade -1 11 12 13, notes from 162; lock 0 1 2$' "$T/avec.log"
	check "0046 : sans lecteur, rien de montré" grep -qF 'render: media none: shown 0, shade -1, notes from 0' "$T/avec.log"
	mkdir -p "$OUT"
	cp "$T/avec/shade-media.png" "$OUT/shade-media-pochette.png" 2> /dev/null || true
	cp "$T/sans/shade-media.png" "$OUT/shade-media-sans.png" 2> /dev/null || true
	cp "$T/avec/lock-playing.png" "$OUT/lock-playing.png" 2> /dev/null || true
	cp "$T/build.log" "$T/avec.log" "$T/sans.log" "$OUT/" 2> /dev/null || true
	echo "rendus : $OUT"
fi
rm -rf --one-file-system "${T:?}"
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]

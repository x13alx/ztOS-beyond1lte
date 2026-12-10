#!/bin/bash
# test-ztrecorder-b1lte : l'Enregistreur (ztrecorder, correctif ztMETRO 0047)
# essayé à vide, SANS root et sans téléphone. Écrit pour ztOS beyond1lte,
# 2026-12-06 (version 0.5, branche enregistreur-05).
#
#   scripts/test-ztrecorder-b1lte.sh [--rapide]
#
# 1. ztmetro/ de omonullos-beyondx b05e159 (git archive) dans un dossier
#    temporaire ; nos correctifs appliqués comme build-b1lte-image.sh
#    (patch -p1 --forward --fuzz=0) ; contrôles du texte : fichiers de 0047,
#    Makefile, table française, tuile de la couche, boucles d'installation
#    de build-b1lte-image.sh. --rapide s'arrête là (règle 13).
# 2. ztrecorder compilé dans la racine arm64 de l'image (~/src/b1-image/root,
#    qemu-aarch64 par binfmt, unshare -r -m, racine en LECTURE SEULE, travail
#    dans un tmpfs sur son /tmp), avec -DZT_HW_ROOT=/tmp/zt/hw (faux
#    mic_mode). Aucun avertissement de recorder/ accepté.
# 3. Essais en --render, avec de faux programmes en tête du PATH :
#    - pw-dump : un graphe de PipeWire avec ou sans nœud Audio/Source ;
#    - pw-record : note ses options et son pid, puis envoie une sinusoïde de
#      440 Hz à -6 dBFS (s16, mono, 48 kHz, au rythme réel) sur sa sortie ;
#      FAUX_MS : il s'arrête de lui-même au bout de ce temps (micro parti) ;
#    - pw-play : note ce qu'on lui donne.
#    Cas : mic_mode 1 (simulation, le cas d'aujourd'hui), mic_mode 0,
#    mic_mode 2 (sonde seule, même avec une source), pas de mic_mode et pas
#    de source, sans pw-dump : « aucun micro », et
#    RIEN d'écrit (ni ~/Recordings, ni pw-record lancé), même en demandant
#    d'enregistrer ; puis mic_mode 3 avec source : enregistrement, pause,
#    arrêt (fichier FLAC vérifié par flac -t, durée et niveau), Opus, micro
#    parti en cours de route, liste, détail, suppression, renommage, en
#    anglais et en français. Les images vont dans releves/ztrecorder-rendus/
#    (ignoré par Git), pour être regardées.
#
# Variables : BX (défaut ~/src/omonullos-beyondx), ROOTFS (défaut
# ~/src/b1-image/root), OUT, TMPDIR.
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BX=${BX:-$HOME/src/omonullos-beyondx}
BX_COMMIT=b05e159
ROOTFS=${ROOTFS:-$HOME/src/b1-image/root}
OUT=${OUT:-$SRC/releves/ztrecorder-rendus}
PATCHES=$SRC/devices/samsung-beyond1lte/patches/ztmetro
TILES=$SRC/devices/samsung-beyond1lte/overlay/etc/skel/.config/ztmetro/tiles
BUILD=$SRC/scripts/build-b1lte-image.sh
RAPIDE=0
case "${1:-}" in
	--rapide) RAPIDE=1 ;;
	"") ;;
	*) echo "usage : scripts/test-ztrecorder-b1lte.sh [--rapide]" >&2; exit 2 ;;
esac
ok=0 ko=0
pass() { echo "OK  $*"; ok=$((ok + 1)); }
fail() { echo "KO  $*"; ko=$((ko + 1)); }
die() { echo "test-ztrecorder: $*" >&2; exit 1; }
check() {	# check DESCRIPTION COMMANDE… : OK si la commande réussit
	local d=$1; shift
	if "$@" > /dev/null 2>&1; then pass "$d"; else fail "$d"; fi
}
[ "$(id -u)" != 0 ] || die "à lancer SANS root"
git -C "$BX" cat-file -e "$BX_COMMIT^{commit}" 2> /dev/null || die "pas de $BX_COMMIT dans $BX"
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-recorder.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT

# --- 1. correctifs appliqués, contrôles du texte ---
git -C "$BX" archive "$BX_COMMIT" ztmetro | tar -x -C "$T"
Z=$T/ztmetro
for p in "$PATCHES"/[0-9][0-9][0-9][0-9]-*.patch; do
	patch -d "$Z" -p1 --forward --fuzz=0 --no-backup-if-mismatch --reject-file=- -s < "$p" ||
		die "$(basename "$p") ne s'applique pas"
done
pass "correctifs appliqués ($(ls "$PATCHES"/[0-9][0-9][0-9][0-9]-*.patch | wc -l), --fuzz=0)"
C=$Z/recorder/ztrecorder.c
check "0047 : recorder/ztrecorder.c, .desktop et .svg" test -s "$C" -a -s "$Z/recorder/ztrecorder.desktop" -a -s "$Z/recorder/ztrecorder.svg"
check "0047 : en-tête SPDX GPL-2.0-or-later" grep -qx '// SPDX-License-Identifier: GPL-2.0-or-later' "$C"
check "0047 : Makefile, ztrecorder dans all" grep -qF ' files/ztfiles recorder/ztrecorder splash/ztos-splash ' "$Z/Makefile"
check "0047 : Makefile, règle avec sndfile" grep -qF 'recorder/ztrecorder.c $(CORE) $(APP_LIBS) $(shell pkg-config --libs sndfile)' "$Z/Makefile"
check "0047 : Makefile, installation (binaire, .desktop, .svg)" test "$(grep -c 'install -Dm[67][45][45] recorder/ztrecorder' "$Z/Makefile")" = 3
check "0047 : entrée de bureau (Name=Recorder, Exec, Icon)" sh -c \
	'grep -qx "Name=Recorder" "$1" && grep -qx "Exec=ztrecorder" "$1" && grep -qx "Icon=ztrecorder" "$1"' _ "$Z/recorder/ztrecorder.desktop"
F=$Z/core/ztlang-fr.h
for k in '{ "Recorder", "Enregistreur" },' '{ "No microphone available", "Aucun micro disponible" },' \
		'{ "record", "enregistrer" },' '{ "RECORDINGS", "ENREGISTREMENTS" },'; do
	check "0047 : table française $k" grep -qxF -- "$k" "$F"
done
# chaque clé de la table, une seule fois (les clés de 0047 ne doublent rien)
check "table française sans clé en double" sh -c '! grep -o "^{ \"[^\"]*\"," "$1" | sort | uniq -d | grep -q .' _ "$F"
# capture : pw-record en brut sur la sortie ; FLAC par défaut ; aucun micro :
# rec_start ne fait rien
check "0047 : pw-record --raw … -" grep -qF '"pw-record", "--raw", "--rate", rate, "--channels", channels,' "$C"
check "0047 : FLAC par défaut" grep -qF 'static enum fmt format = FMT_FLAC;' "$C"
check "0047 : sans micro, rien de lancé ni d'écrit" grep -qF 'if (!mic_ok) return;	/* nothing is started, nothing written */' "$C"
check "0047 : mic_mode lu sous ZT_HW_ROOT" grep -qF 'ZT_HW_ROOT "/sys/module/snd_zrn_abox_b1lte/parameters/mic_mode"' "$C"
# la couche et l'image
check "tuile de l'Enregistreur dans la couche" grep -qxF 'medium | accent | Recorder | @ztrecorder | ztrecorder' "$TILES"
check "tuiles : Terminal (foot) gardé, ni gnome-terminal, welcome, updates" sh -c \
	'c=$(grep -v "^#" "$1"); printf "%s\n" "$c" | grep -qx "medium | accent | Terminal | terminal | foot" && ! printf "%s\n" "$c" | grep -qiE "gnome-terminal|welcome|updates"' _ "$TILES"
check "build-b1lte-image.sh : binaire installé" grep -qE '^		phone/ztphone messages/ztmessages contacts/ztcontacts recorder/ztrecorder; do$' "$BUILD"
check "build-b1lte-image.sh : .desktop et .svg installés" grep -qE '^		store/data/ztstore comm/ztphone comm/ztmessages comm/ztcontacts recorder/ztrecorder; do$' "$BUILD"

if [ "$RAPIDE" = 1 ]; then
	echo "== $ok OK, $ko KO (--rapide)"
	[ "$ko" = 0 ]; exit
fi

# --- 2 et 3. compilation et essais dans la racine arm64, sans root ---
[ -x "$ROOTFS/usr/bin/gcc" ] && [ -x "$ROOTFS/usr/bin/make" ] || die "pas de gcc ni de make dans $ROOTFS"
[ -r /proc/sys/fs/binfmt_misc/qemu-aarch64 ] || die "pas de binfmt qemu-aarch64"
[ -e "$ROOTFS/usr/lib/pkgconfig/sndfile.pc" ] || die "pas de libsndfile (sndfile.pc) dans $ROOTFS"
mkdir -p "$T/bin" "$T/png" "$T/hw/sys/module/snd_zrn_abox_b1lte/parameters" "$T/home/.config/ztmetro"
git -C "$BX" show "$BX_COMMIT:os/overlay/etc/skel/.config/ztmetro/config" > "$T/config.en"
cp "$T/config.en" "$T/config.fr"
printf 'language = fr\n' >> "$T/config.fr"
# deux graphes de PipeWire, réduits à ce que ztrecorder lit
cat > "$T/dump-micro.json" <<'EOF'
[
  { "id": 50, "type": "PipeWire:Interface:Node", "info": { "props": {
      "media.class": "Audio/Sink", "node.name": "zson-b1lte.speaker" } } },
  { "id": 51, "type": "PipeWire:Interface:Node", "info": { "props": {
      "media.class": "Audio/Source", "node.name": "zson-b1lte.mic" } } }
]
EOF
grep -v 'Audio/Source' "$T/dump-micro.json" > "$T/dump-sans.json"
cat > "$T/bin/pw-dump" <<'EOF'
#!/bin/sh
[ ! -e /tmp/zt/pas-de-pipewire ] || exit 1
if [ -e /tmp/zt/micro ]; then cat /tmp/zt/dump-micro.json; else cat /tmp/zt/dump-sans.json; fi
EOF
cat > "$T/bin/pw-record" <<'EOF'
#!/bin/sh
echo "$*" > /tmp/zt/pw-record.options
echo $$ > /tmp/zt/pw-record.pid
exec /tmp/zt/bin/faux-micro
EOF
cat > "$T/bin/pw-play" <<'EOF'
#!/bin/sh
echo "$*" >> /tmp/zt/pw-play.log
EOF
# la sinusoïde : 440 Hz, amplitude 0,5 (-6 dBFS), 10 ms à la fois
cat > "$T/faux-micro.c" <<'EOF'
#include <math.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>
int main(void) {
	const char *f = getenv("FAUX_MS");
	long fin = f ? atol(f) : 0, t = 0;
	short buf[480];
	unsigned long n = 0;
	for (;;) {
		for (int i = 0; i < 480; i++, n++) buf[i] = (short)(16384 * sin(2 * M_PI * 440 * n / 48000.0));
		if (write(1, buf, sizeof(buf)) != sizeof(buf)) return 0;
		struct timespec d = { 0, 10000000 };
		nanosleep(&d, NULL);
		if (fin && (t += 10) >= fin) return 0;
	}
}
EOF
chmod +x "$T/bin/pw-dump" "$T/bin/pw-record" "$T/bin/pw-play"

cat > "$T/inner.sh" <<'INNER'
set -u
cd /tmp/zt/ztmetro
gcc -O2 -o /tmp/zt/bin/faux-micro /tmp/zt/faux-micro.c -lm
D='-DZT_HW_ROOT=\"/tmp/zt/hw\"'
make -s recorder/ztrecorder CFLAGS="-O2 $D" > /tmp/zt/build.log 2>&1 || { cat /tmp/zt/build.log; exit 1; }
cp recorder/ztrecorder /tmp/zt/bin/
INNER
# les essais eux-mêmes : une fonction r PAGE IMAGE [LANGUE], et l'état noté
# après chaque rendu (dossier, pw-record, fichiers) dans /tmp/zt/etat/IMAGE
cat >> "$T/inner.sh" <<'INNER'
export PATH=/tmp/zt/bin:/usr/bin HOME=/tmp/zt/home ZT_RENDER_HEIGHT=1100
M=/tmp/zt/hw/sys/module/snd_zrn_abox_b1lte/parameters/mic_mode
mkdir -p /tmp/zt/etat
r() {	# r PAGE IMAGE [fr|en]
	cp /tmp/zt/config.${3:-fr} $HOME/.config/ztmetro/config
	rm -f /tmp/zt/pw-record.options
	ztrecorder --render "$1" /tmp/zt/png/$2.png 2> /tmp/zt/etat/$2.err
	echo "code $?" > /tmp/zt/etat/$2
	[ -d $HOME/Recordings ] && echo "dossier" >> /tmp/zt/etat/$2
	[ -e /tmp/zt/pw-record.options ] && echo "pw-record $(cat /tmp/zt/pw-record.options)" >> /tmp/zt/etat/$2
	if [ -e /tmp/zt/pw-record.pid ]; then
		kill -0 "$(cat /tmp/zt/pw-record.pid)" 2> /dev/null && echo "pw-record-vivant" >> /tmp/zt/etat/$2
		rm -f /tmp/zt/pw-record.pid
	fi
	[ ! -d $HOME/Recordings ] || ls -A $HOME/Recordings | sed 's/^/fichier /' >> /tmp/zt/etat/$2
}
# sans micro : le pilote en simulation (aujourd'hui), coupé, pas de pilote et
# pas de source, PipeWire muet
echo 1 > $M
r main sans-micro-simulation-fr
r stopped sans-micro-simulation-arret
r main sans-micro-simulation-en en
echo 0 > $M
r main sans-micro-coupe-fr
echo 2 > $M
touch /tmp/zt/micro
r main sans-micro-sonde-fr
rm -f $M /tmp/zt/micro
r main sans-micro-pas-de-source-fr
touch /tmp/zt/micro /tmp/zt/pas-de-pipewire
r main sans-micro-pipewire-muet-fr
r recording sans-micro-pipewire-muet-enr
rm -f /tmp/zt/pas-de-pipewire
# avec micro : le pilote en mode 3 et une source
echo 3 > $M
r main micro-vide-fr
ZTREC_RENDER_MS=2000 r recording micro-enregistre-fr
r main micro-apres-enregistre-fr
ZTREC_RENDER_MS=2000 r paused micro-pause-fr
ZTREC_RENDER_MS=3000 r stopped micro-arrete-fr
for f in $HOME/Recordings/*.flac; do
	flac -t -s "$f" 2> /dev/null && echo "flac-ok $(basename "$f")" >> /tmp/zt/etat/flac
done
# Opus, puis le micro qui part au bout de 700 ms
printf '# test\nformat = opus\n' > $HOME/.config/ztos/recorder.conf
ZTREC_RENDER_MS=1500 r stopped micro-opus-fr
printf 'format = flac\n' > $HOME/.config/ztos/recorder.conf
FAUX_MS=700 ZTREC_RENDER_MS=1500 r recording micro-parti-fr
r main micro-liste-fr
r main micro-liste-en en
r detail micro-detail-fr
r delete micro-supprimer-fr
r rename micro-renommer-fr
ZTLANG_MISSING=1 ztrecorder --render main /tmp/zt/png/manque.png 2> /tmp/zt/etat/manque-main > /dev/null
ZTLANG_MISSING=1 ztrecorder --render detail /tmp/zt/png/manque2.png 2> /tmp/zt/etat/manque-detail > /dev/null
echo 0 > $M; rm -f /tmp/zt/micro
ZTLANG_MISSING=1 ztrecorder --render main /tmp/zt/png/manque3.png 2> /tmp/zt/etat/manque-sans > /dev/null
rm -f /tmp/zt/png/manque*.png
exit 0
INNER
mkdir -p "$T/home/.config/ztos"
debut=$SECONDS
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
chroot "$R" /usr/bin/env -i PATH=/usr/bin:/usr/local/bin LANG=C.UTF-8 /bin/sh /tmp/zt/inner.sh
NS
echo "(compilation et essais : $((SECONDS - debut)) s)"
E=$T/etat
check "compilé : recorder/ztrecorder" test -x "$Z/recorder/ztrecorder"
if grep -E '^recorder/.*(warning|error):' "$T/build.log"; then fail "avertissements dans recorder/"; else pass "aucun avertissement dans recorder/"; fi
etat() { grep -qx -- "$2" "$E/$1"; }	# etat IMAGE LIGNE
pas() { ! grep -q -- "$2" "$E/$1"; }	# pas IMAGE MOTIF
for c in sans-micro-simulation-fr sans-micro-simulation-arret sans-micro-simulation-en sans-micro-coupe-fr \
		sans-micro-sonde-fr sans-micro-pas-de-source-fr sans-micro-pipewire-muet-fr sans-micro-pipewire-muet-enr; do
	check "$c : rendu, sans planter" etat $c "code 0"
	check "$c : ni ~/Recordings ni pw-record" sh -c '! grep -qE "^(dossier|pw-record|fichier)" "$1"' _ "$E/$c"
	check "$c : mic=0" grep -q "mic=0" "$E/$c.err"
done
check "micro-vide-fr : mic=1, rien d'écrit" sh -c 'grep -q "mic=1" "$1.err" && ! grep -qE "^(dossier|pw-record)" "$1"' _ "$E/micro-vide-fr"
check "pw-record : --raw --rate 48000 --channels 1 --format s16 --media-role Production -" \
	etat micro-enregistre-fr "pw-record --raw --rate 48000 --channels 1 --format s16 --media-role Production -"
check "enregistrement : des trames, crête vers -6 dBFS" grep -qE 'frames=[0-9]{5,} peak=-6\.[0-9]' "$E/micro-enregistre-fr.err"
for c in micro-enregistre-fr micro-pause-fr micro-arrete-fr micro-opus-fr micro-parti-fr; do
	check "$c : pw-record arrêté après" pas $c "pw-record-vivant"
	check "$c : aucun .part laissé" pas $c "^fichier \."
done
check "arrêt : un .flac dans ~/Recordings" grep -qE '^fichier [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}-[0-9]{2}-[0-9]{2}( \([0-9]+\))?\.flac$' "$E/micro-arrete-fr"
check "les FLAC passent flac -t (3 : enregistre, pause, arrêté)" test "$(grep -c '^flac-ok ' "$E/flac" 2> /dev/null)" = 3
check "Opus : un .opus dans ~/Recordings" grep -qE '^fichier .*\.opus$' "$E/micro-opus-fr"
check "micro parti : ce qui a été pris est gardé" grep -qE 'frames=[1-9][0-9]{4}' "$E/micro-parti-fr.err"
check "liste : les enregistrements comptés" grep -qE 'recordings=[5-9]' "$E/micro-liste-fr.err"
for c in micro-liste-fr micro-liste-en micro-detail-fr micro-supprimer-fr micro-renommer-fr \
		micro-enregistre-fr micro-pause-fr; do
	check "rendu $c.png" test -s "$T/png/$c.png"
done
# en français, rien d'anglais à l'écran (hors noms de fichiers, dates et
# tailles : ce qui commence par un chiffre, et la date « dim. 06 déc. à 03:24 »)
manque=$(sed -n 's/^ztlang: missing "\(.*\)"$/\1/p' "$E"/manque-* | grep -vE '^([0-9]|[^ ]+ [0-9]{2} [^ ]+ à [0-9]{2}:[0-9]{2}$|FLAC$|Opus$|WAV$)' | sort -u || true)
if [ -z "$manque" ]; then pass "français : aucune chaîne sans traduction"; else fail "français, sans traduction :"; printf '    %s\n' "$manque"; fi
mkdir -p "$OUT"
cp "$T"/png/*.png "$OUT/"
cp "$E"/* "$OUT/" 2> /dev/null || true
echo "rendus et états : $OUT"
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]

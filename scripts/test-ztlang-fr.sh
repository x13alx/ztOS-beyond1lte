#!/bin/bash
# test-ztlang-fr : la table française de ztMETRO (core/ztlang-fr.h, correctif
# 0005) contrôlée SANS root et sans téléphone. Écrit pour ztOS beyond1lte,
# 2026-11-23 (lot F, étape 2) ; complété pour la partie 2 (tous les programmes).
#
#   scripts/test-ztlang-fr.sh [--no-render]
#
# 1. ztmetro/ de omonullos-beyondx b05e159 (git archive) reçoit nos correctifs
#    (patch -p1 --forward --fuzz=0, comme build-b1lte-image.sh).
# 2. Contrôles de la table, en échec (KO) :
#    - clé en double, traduction vide, UTF-8 invalide ;
#    - conversions (%d, %s, %.40s, %%...) différentes ou dans un autre ordre ;
#    - casse : clé en minuscules au début -> traduction aussi ; clé tout en
#      MAJUSCULES -> traduction aussi ; apostrophe courbe (’) au lieu de ' ;
#    - une clé de la table allemande utilisée par le shell ou Settings sans
#      traduction française (la première partie doit être complète) ;
#    - (0045) table allemande : mêmes clés que la française, et pour elle et
#      la table du Royaume-Uni : doubles, vides, UTF-8, conversions.
#    (La table ouzbèke, référence jusqu'à 0044, est retirée par 0045 ;
#    l'allemande, faite sur la française, la remplace ici.)
#    En avertissement (AV) : traduction nettement plus longue que l'anglais
#    (plus de 1,6 fois et d'au moins 12 caractères : à regarder sur les
#    rendus) ; clé que plus aucun source n'utilise.
# 3. Clés manquantes restantes par programme (statique) : les clés de la
#    table allemande que ses sources utilisent et que la table française n'a pas.
#    Depuis la partie 2 : un reste, dans n'importe quel programme, est un KO.
# 4. Compilation dans la racine arm64 (lecture seule, unshare, comme
#    test-ztmetro-patches.sh) des programmes touchés par 0005, avant et après
#    0005 : aucun avertissement nouveau. Puis rendus en français
#    (language = fr) avec ZTLANG_MISSING=1 : ce qui manque à l'écran, par
#    programme (shell, Settings, splash : 0 attendu, sinon KO ; applications :
#    la page principale de chacune, le reste listé en AV, car leurs rendus
#    inventent des données d'exemple ; Fichiers n'a pas de --render) ; puis
#    ZTLANG_PSEUDO=1 : chaque texte passé par ztlang est entre ⟦ et ⟧, un texte
#    sans eux ne passe pas par ztlang (rendus pseudo-*.png, à regarder).
#    Rendus dans releves/ztmetro-rendus/ (ignoré par Git) : fr-*.png.
#    (2026-11-26, règle 13 : compilations en make -j"$(nproc)"
#    --output-sync=target ; les avertissements, triés, restent comparables.)
#
# Variables : BX (défaut ~/src/omonullos-beyondx), ROOTFS (défaut
# ~/src/b1-image/root), OUT (défaut releves/ztmetro-rendus du dépôt).
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BX=${BX:-$HOME/src/omonullos-beyondx}
BX_COMMIT=b05e159
ROOTFS=${ROOTFS:-$HOME/src/b1-image/root}
OUT=${OUT:-$SRC/releves/ztmetro-rendus}
PATCHES=$SRC/devices/samsung-beyond1lte/patches/ztmetro
RENDER=1
[ "${1:-}" = --no-render ] && RENDER=0

ok=0 ko=0 av=0
pass() { echo "OK  $*"; ok=$((ok + 1)); }
fail() { echo "KO  $*"; ko=$((ko + 1)); }
warn() { echo "AV  $*"; av=$((av + 1)); }
die() { echo "test-ztlang-fr: $*" >&2; exit 1; }

[ "$(id -u)" != 0 ] || die "à lancer SANS root"
[ "$(git -C "$BX" rev-parse --short HEAD 2>/dev/null)" = $BX_COMMIT ] || die "$BX n'est pas omonullos-beyondx $BX_COMMIT"
command -v perl > /dev/null || die "perl manque"
P=("$PATCHES"/[0-9][0-9][0-9][0-9]-*.patch)
[ -e "${P[0]}" ] || die "aucun correctif dans $PATCHES"

T=$(mktemp -d "${TMPDIR:-/tmp}/zt-fr.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
Z=$T/src
mkdir -p "$Z"
git -C "$BX" archive $BX_COMMIT ztmetro | tar -x -C "$Z" --strip-components=1
rm -rf --one-file-system "${Z:?}/ref"
# l'arbre avant 0005 (référence des avertissements)
cp -a "$Z" "$T/avant"
for p in "${P[@]}"; do
	patch -d "$Z" -p1 --forward --fuzz=0 --no-backup-if-mismatch --reject-file=- -s < "$p" ||
		die "${p##*/} ne s'applique pas"
	# avant 0005 : 0001 à 0004 seulement (0006 et suivants supposent 0005)
	case ${p##*/} in 000[1-4]-*) patch -d "$T/avant" -p1 --forward --fuzz=0 -s < "$p" ;; esac
done
pass "${#P[@]} correctifs appliqués exactement"
FR=$Z/core/ztlang-fr.h DE=$Z/core/ztlang-de.h GB=$Z/core/ztlang-gb.h
[ -s "$FR" ] || die "pas de core/ztlang-fr.h : 0005 manque ?"

# --- 2. contrôles de la table (perl : lit les paires, sur plusieurs lignes) ---
# shellcheck disable=SC2016 # le programme perl, entre apostrophes
PL='
use strict; use warnings; use Encode qw(decode FB_CROAK);
my $Q = qr/"(?:[^"\x5c]|\x5c.)*"/;
sub pairs { local $/; open my $h, "<", $_[0] or die; my $t = <$h>;
	my @p; push @p, [$1, $2] while $t =~ /^\{\s*($Q)\s*,\s*($Q)\s*\},/mg; @p }
sub unq { my $s = substr($_[0], 1, -1); $s =~ s/\x5c(["\x5c])/$1/g; $s }
# (0045) %.0s vaut %s : même argument, sans rien écrire (le « s » du pluriel
# anglais avalé en allemand : « vor %ld Std.%.0s »)
sub convs { my @c = ($_[0] =~ /%[-+ #0]*(?:\*|\d+)?(?:\.(?:\*|\d+))?(?:hh|h|ll|l|z|j|t|L)?[diouxXeEfgGcspn%]/g); join " ", map { $_ eq "%.0s" ? "%s" : $_ } @c }
sub chars { my $s = $_[0]; my $d = eval { decode("UTF-8", $s, FB_CROAK) }; defined $d ? length($d) : -1 }
my ($fr, $mode) = @ARGV;
my %seen;
for (pairs($fr)) {
	my ($k, $v) = @$_; my ($e, $f) = (unq($k), unq($v));
	print "DOUBLE\t$k\n" if $seen{$k}++;
	print "VIDE\t$k\n" if $f eq "";
	my $nf = chars($f); print "UTF8\t$k\n" if $nf < 0;
	print "FORMAT\t$k\t[" . convs($e) . "] / [" . convs($f) . "]\n" if convs($e) ne convs($f);
	print "APOSTROPHE\t$k\n" if $f =~ /\x{e2}\x{80}\x{99}/;
	my $ne = chars($e);
	# premier mot anglais tout en minuscules (pas « ztOS », « seguisym.ttf ») : minuscule en français
	# (un sigle, « SMS », ou un chiffre, « 5.1 virtuel », peut ouvrir la traduction)
	if ($e =~ /^[a-z]+(?:[ ,:]|$)/ && $f !~ /^(?:[a-z]|\xc3[\xa0-\xbf]|\xc5\x93|[A-Z]{2,}(?:[ ,:.]|$)|[0-9])/) { print "CASSE\t$k\t(minuscule attendue)\n" }
	if ($e =~ /[A-Z]{2}/ && $e !~ /[a-z]/ && $f =~ /[a-z]/) { print "CASSE\t$k\t(MAJUSCULES attendues)\n" }
	print "LONG\t$k\t$ne -> $nf\n" if $nf > 1.6 * $ne && $nf - $ne >= 12;
}
'
perl -e "$PL" "$FR" > "$T/table.txt"
for c in DOUBLE VIDE UTF8 FORMAT APOSTROPHE CASSE; do
	n=$(grep -c "^$c	" "$T/table.txt" || true)
	if [ "$n" = 0 ]; then pass "table : aucun cas $c"; else fail "table : $n cas $c"; grep "^$c	" "$T/table.txt" | sed 's/^/      /'; fi
done
n=$(grep -c '^LONG	' "$T/table.txt" || true)
pass "table : $(grep -c '^{ "' "$FR") lignes lues"
[ "$n" = 0 ] || { warn "$n traduction(s) nettement plus longue(s) que l'anglais (voir les rendus)"; grep '^LONG	' "$T/table.txt" | sed 's/^/      /'; }
# 0045 : les tables allemande et du Royaume-Uni (la casse et la longueur sont
# propres au français : pas contrôlées ici)
for t in "$DE" "$GB"; do
	[ -s "$t" ] || die "pas de ${t##*/} : 0045 manque ?"
	perl -e "$PL" "$t" > "$T/table-x.txt"
	for c in DOUBLE VIDE UTF8 FORMAT APOSTROPHE; do
		n=$(grep -c "^$c	" "$T/table-x.txt" || true)
		if [ "$n" = 0 ]; then pass "${t##*/} : aucun cas $c"; else fail "${t##*/} : $n cas $c"; grep "^$c	" "$T/table-x.txt" | sed 's/^/      /'; fi
	done
done

# les clés que chaque groupe de sources utilise (littéraux adjacents réunis)
# shellcheck disable=SC2016
KEYS='
use strict; use warnings;
my $Q = qr/"(?:[^"\x5c]|\x5c.)*"/;
my $table = shift; local $/;
open my $t, "<", $table or die; my $tx = <$t>; my @keys;
push @keys, $1 while $tx =~ /^\{\s*($Q)\s*,\s*$Q\s*\},/mg;
my %lit;
# une seule passe : chaînes, caractères et commentaires reconnus ensemble (un
# « /* » dans une chaîne, comme un chemin avec joker, est du texte, pas un commentaire)
for my $f (@ARGV) { open my $h, "<", $f or die "$f"; my $c = <$h>;
	while ($c =~ m{((?:$Q\s*)+)|/\*.*?\*/|//[^\n]*|^[ \t]*#[ \t]*include[^\n]*|\x27(?:[^\x27\x5c]|\x5c.)*\x27}gms) {
		next unless defined $1; my @p = ($1 =~ /($Q)/g);
		$lit{"\"" . join("", map { substr($_, 1, -1) } @p) . "\""} = 1; $lit{$_} = 1 for @p; } }
my %s; for (@keys) { next if $s{$_}++; print "$_\n" if $lit{$_} }
'
cles() { perl -e "$KEYS" "$@" | sort -u; }	# cles TABLE FICHIER...
cles "$FR" "$FR" > "$T/fr.keys"	# toutes les clés françaises
# lot F, partie 3 : toute la table de référence (allemande depuis 0045), y compris
# les clés qui viennent de fichiers de données (store/data/sections, csf/components, dossiers des fonds
# d'écran) et que le relevé du code ne voit pas
cles "$DE" "$DE" > "$T/de.keys"
comm -23 "$T/de.keys" "$T/fr.keys" > "$T/de-sans-fr"
if [ -s "$T/de-sans-fr" ]; then
	fail "table allemande : $(wc -l < "$T/de-sans-fr") clé(s) sans français"; sed 's/^/      /' "$T/de-sans-fr"
else
	pass "table allemande : toutes ses clés ont leur français ($(wc -l < "$T/fr.keys") clés françaises)"
fi
# 0045 : et l'inverse, la table allemande aussi complète que la française
comm -13 "$T/de.keys" "$T/fr.keys" > "$T/fr-sans-de"
if [ -s "$T/fr-sans-de" ]; then
	fail "table française : $(wc -l < "$T/fr-sans-de") clé(s) sans allemand"; sed 's/^/      /' "$T/fr-sans-de"
else
	pass "table française : toutes ses clés ont leur allemand ($(wc -l < "$T/de.keys") clés allemandes)"
fi
# la table du Royaume-Uni : seulement des clés connues (une coquille n'y serait
# jamais lue) : celles de la française, ou AM et PM de ztlang.c (pas traduits
# en français ni en allemand : le 12 heures y garde AM et PM)
cles "$GB" "$GB" | comm -23 - <(sort -u "$T/fr.keys" <(cles "$GB" "$Z/core/ztlang.c")) > "$T/gb-inconnues"
if [ -s "$T/gb-inconnues" ]; then
	fail "table du Royaume-Uni : $(wc -l < "$T/gb-inconnues") clé(s) que la française n'a pas"; sed 's/^/      /' "$T/gb-inconnues"
else
	pass "table du Royaume-Uni : ses $(cles "$GB" "$GB" | wc -l) clés sont des clés connues"
fi
cd "$Z"
SHELL_F="ztmetro.c auth/prompt.c core/zrnmetrocore.c splash/ztos-splash.c auth/ztos-polkit-agent.c"
SETTINGS_F="settings/ztsettings.c settings/boostpage.h"
# core : ce que le shell et Settings dessinent de lui (vibrations, sélecteurs...)
mapfile -t CORE_F < <(ls core/*.c core/*.h | grep -v "^core/ztlang")
# shellcheck disable=SC2086
cles "$DE" $SHELL_F $SETTINGS_F "${CORE_F[@]}" | comm -23 - "$T/fr.keys" > "$T/manque-ss"
if [ -s "$T/manque-ss" ]; then
	fail "shell + Settings : $(wc -l < "$T/manque-ss") clé(s) allemande(s) sans français"; sed 's/^/      /' "$T/manque-ss"
else
	pass "shell + Settings : toutes les clés de la table allemande ont leur français"
fi
# clés françaises qu'aucun source n'utilise
mapfile -t ALL_C < <(find . -name '*.c' -o -name '*.h' | grep -v -e '^./core/ztlang-' -e '/tests/' | sort)
cles "$FR" "${ALL_C[@]}" > "$T/fr.used"
comm -23 "$T/fr.keys" "$T/fr.used" > "$T/fr.unused"
[ ! -s "$T/fr.unused" ] || { warn "$(wc -l < "$T/fr.unused") clé(s) française(s) que plus aucun source n'utilise"; sed 's/^/      /' "$T/fr.unused"; }

# --- 3. clés manquantes restantes par programme (statique) ---
echo "== clés de la table allemande sans français, par programme (statique)"
printf '      %-28s %8s %9s\n' programme "clés de" "sans fr"
# lot F, partie 2 : tous les programmes sont traduits ; un reste est un échec
manque_prog() {	# manque_prog NOM FICHIER...
	local n=$1 m; shift
	cles "$DE" "$@" > "$T/k-$n"
	m=$(comm -23 "$T/k-$n" "$T/fr.keys" | wc -l)
	printf '      %-28s %8s %9s\n' "$n" "$(wc -l < "$T/k-$n")" "$m"
	[ "$m" = 0 ] || manque_ko+=("$n : $m")
}
manque_ko=()
# shellcheck disable=SC2086
manque_prog "shell (ztmetro, invite…)" $SHELL_F
# shellcheck disable=SC2086
manque_prog "Settings" $SETTINGS_F
manque_prog "core (partagé)" "${CORE_F[@]}"
manque_prog "ZrnDevTest" devtest/zrndevtest.c
manque_prog "Devices" devices/ztdevices.c
manque_prog "Power" power/ztpower.c
manque_prog "Sound" sound/ztsound.c
manque_prog "ztOSIAL" osial/ztosial.c
manque_prog "Phone" phone/ztphone.c
manque_prog "Messages" messages/ztmessages.c
manque_prog "Contacts" contacts/ztcontacts.c
manque_prog "Camera" camera/ztcamera.c
mapfile -t STORE_C < <(ls store/*.c)
manque_prog "Store" "${STORE_C[@]}"
manque_prog "Files" files/ztfiles.c
if [ "${#manque_ko[@]}" = 0 ]; then pass "tous les programmes : 0 clé allemande sans français"
else fail "clés allemandes sans français : ${manque_ko[*]}"; fi
cd - > /dev/null

if [ "$RENDER" = 0 ]; then
	echo "== $ok OK, $ko KO, $av AV (sans rendu)"
	[ "$ko" = 0 ]; exit
fi

# --- 4. compilation, avertissements, rendus en français ---
[ -x "$ROOTFS/usr/bin/gcc" ] && [ -x "$ROOTFS/usr/bin/make" ] || die "pas de gcc ni de make dans $ROOTFS"
[ -r /proc/sys/fs/binfmt_misc/qemu-aarch64 ] || die "pas de binfmt qemu-aarch64"
mkdir -p "$T/home/.config/ztmetro" "$T/png" "$T/hw/proc/device-tree" "$T/hw/run/zbatt"
git -C "$BX" show $BX_COMMIT:os/overlay/etc/skel/.config/ztmetro/config > "$T/home/.config/ztmetro/config"
printf 'language = fr\ncutout_pill = off\n' >> "$T/home/.config/ztmetro/config"
printf 'samsung,beyond1lte\0samsung,exynos9820\0' > "$T/hw/proc/device-tree/compatible"
printf 'Samsung Galaxy S10 (SM-G973F)\0' > "$T/hw/proc/device-tree/model"
echo '0.52 0.58 0.59 2/183 1234' > "$T/hw/proc/loadavg"
printf 'MemTotal:        7425532 kB\nMemFree:         5500000 kB\nMemAvailable:    5816348 kB\nSwapTotal:             0 kB\n' > "$T/hw/proc/meminfo"
echo 64 > "$T/hw/run/zbatt/capacity"; echo 4210000 > "$T/hw/run/zbatt/voltage_now"; echo Charging > "$T/hw/run/zbatt/status"
# ztOS 0.4 : le modèle à balises, rempli comme par build-b1lte-image.sh
( . "$SRC/scripts/version.sh" && ztos_balises "7.1.0$ZTOS_KSUFFIX #1" ) < "$SRC/devices/samsung-beyond1lte/overlay/etc/os-release" > "$T/os-release"
cat > "$T/inner.sh" <<'INNER'
set -eu
PROGS="settings/ztsettings ztmetro splash/ztos-splash auth/ztos-polkit-agent devtest/zrndevtest devices/ztdevices power/ztpower sound/ztsound camera/ztcamera store/ztstore phone/ztphone messages/ztmessages contacts/ztcontacts files/ztfiles osial/ztosial"
D='-DZT_DT_MODEL=\"/tmp/zt/hw/proc/device-tree/model\" -DZT_OS_RELEASE=\"/tmp/zt/os-release\" -DZT_OS_RELEASE_LIB=\"/tmp/zt/os-release\" -DZT_HW_ROOT=\"/tmp/zt/hw\"'
# -j : tous les cœurs ; -O (--output-sync=target) : la sortie de chaque cible
# d'un seul bloc, jamais mêlée à une autre (journaux d'avertissements lisibles)
J="-j$(nproc) --output-sync=target"
(cd /tmp/zt/avant && make -s -k $J CFLAGS="-O2" $PROGS > /tmp/zt/build-avant.log 2>&1) || true
cd /tmp/zt/src
make -s -k $J CFLAGS="-O2 $D" $PROGS > /tmp/zt/build.log 2>&1 || { tail -n 40 /tmp/zt/build.log; exit 1; }
export HOME=/tmp/zt/home XDG_RUNTIME_DIR=/tmp/zt/run LANG=C.UTF-8
mkdir -p "$XDG_RUNTIME_DIR"
M=/tmp/zt/png
s() {	# s PAGE [HAUTEUR] : une page de Settings, en français
	ZT_RENDER_HEIGHT=${2:-1500} ZTLANG_MISSING=1 ./settings/ztsettings --render "$1" "$M/fr-settings-$1.png" \
		> /dev/null 2>> /tmp/zt/missing-settings || echo "rendu settings $1 raté" >> /tmp/zt/rates
}
for p in main apps theme accents wallpapers display language wifi bluetooth mobile audio battery cpu vm gpu \
		keyboard about perf boost dev haptics quick apn wifijoin wifinet password navigation date installed-apps; do
	s "$p"
done
# le shell (Start, le centre de notifications, l'écran de verrouillage, l'invite...)
echo 'scale = 4' >> "$HOME/.config/ztmetro/config"
mkdir -p /tmp/zt/shell
ZTLANG_MISSING=1 ./ztmetro --render /tmp/zt/shell > /tmp/zt/shell.log 2> /tmp/zt/missing-shell || true
for f in /tmp/zt/shell/*.png; do cp "$f" "$M/fr-shell-$(basename "$f")"; done
# l'écran de démarrage : sans dossier personnel, la langue vient de LANG
HOME=/nonexistent LANG=fr_FR.UTF-8 ZTLANG_MISSING=1 ./splash/ztos-splash --png "$M/fr-ztos-splash.png" > /dev/null 2>> /tmp/zt/missing-splash || true
# les applications (lot F, partie 2) : la page principale de chacune, et
# quelques autres ; Fichiers n'a pas de --render
a() {	# a NOM PROGRAMME ARGUMENTS... (le dernier : le PNG, sous $M)
	n=$1; shift
	ZTLANG_MISSING=1 ZT_RENDER_HEIGHT=1500 "$@" > /dev/null 2>> "/tmp/zt/missing-$n" || echo "rendu $n raté" >> /tmp/zt/rates
}
a phone ./phone/ztphone --render history "$M/fr-phone-history.png"
a phone ./phone/ztphone --render keypad "$M/fr-phone-keypad.png"
a messages ./messages/ztmessages --render threads "$M/fr-messages-threads.png"
a contacts ./contacts/ztcontacts --render all "$M/fr-contacts-all.png"
a camera ./camera/ztcamera --render "$M/fr-camera.png"
a store ./store/ztstore --render top "$M/fr-store-top.png"
a store ./store/ztstore --render installed "$M/fr-store-installed.png"
a sound ./sound/ztsound --render equalizer "$M/fr-sound-equalizer.png"
a sound ./sound/ztsound --render effects "$M/fr-sound-effects.png"
a power ./power/ztpower --render 0 "$M/fr-power.png"
a devices ./devices/ztdevices --render devices "$M/fr-devices.png"
a devices ./devices/ztdevices --render services "$M/fr-devices-services.png"
a devtest ./devtest/zrndevtest --render hub "$M/fr-devtest-hub.png"
a devtest ./devtest/zrndevtest --render system "$M/fr-devtest-system.png"
a devtest ./devtest/zrndevtest --render sensors "$M/fr-devtest-sensors.png"
a devtest ./devtest/zrndevtest --render hardware "$M/fr-devtest-hardware.png"
a osial ./osial/ztosial --render interfaces "$M/fr-osial.png"
# pseudo-langue : chaque texte passé par ztlang entre ⟦ et ⟧
ZTLANG_PSEUDO=1 ZT_RENDER_HEIGHT=1500 ./settings/ztsettings --render main "$M/pseudo-settings-main.png" > /dev/null 2>&1 || true
ZTLANG_PSEUDO=1 ZT_RENDER_HEIGHT=1500 ./settings/ztsettings --render about "$M/pseudo-settings-about.png" > /dev/null 2>&1 || true
rm -rf /tmp/zt/shell && mkdir -p /tmp/zt/shell
ZTLANG_PSEUDO=1 ./ztmetro --render /tmp/zt/shell > /dev/null 2>&1 || true
for f in /tmp/zt/shell/shade.png /tmp/zt/shell/start-*.png /tmp/zt/shell/lock.png /tmp/zt/shell/authentication.png; do
	if [ -e "$f" ]; then cp "$f" "$M/pseudo-shell-$(basename "$f")"; fi
done
HOME=/nonexistent LANG=fr_FR.UTF-8 ZTLANG_PSEUDO=1 ./splash/ztos-splash --png "$M/pseudo-ztos-splash.png" > /dev/null 2>&1 || true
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
for b in settings/ztsettings ztmetro splash/ztos-splash auth/ztos-polkit-agent devtest/zrndevtest devices/ztdevices \
		power/ztpower sound/ztsound camera/ztcamera store/ztstore phone/ztphone messages/ztmessages \
		contacts/ztcontacts files/ztfiles osial/ztosial; do
	if [ -x "$Z/$b" ]; then pass "compilé : $b"; else fail "pas compilé : $b"; fi
done
warns() { grep -E '(warning|error):' "$1" | sed -E 's/:[0-9]+:[0-9]+:/:/' | sort -u; }
warns "$T/build-avant.log" > "$T/w-avant" || true
warns "$T/build.log" > "$T/w-apres" || true
if comm -13 "$T/w-avant" "$T/w-apres" | grep -q .; then
	fail "avertissements nouveaux :"; comm -13 "$T/w-avant" "$T/w-apres" | sed 's/^/      /'
else
	pass "aucun avertissement nouveau ($(wc -l < "$T/w-avant") avant 0005, $(wc -l < "$T/w-apres") après)"
fi
[ ! -s "$T/rates" ] || { fail "rendus ratés :"; sed 's/^/      /' "$T/rates"; }
# Ce qui manque à l'écran. Les fonctions de dessin passent tout texte par
# ztlang, même un texte déjà composé en français : ZTLANG_MISSING le signale
# alors aussi. Ne sont PAS des clés manquantes :
# - un texte qu'un format français de la table produit (« Ligne 1, place 1 »
#   vient de « Ligne %d, place %d ») ; jours et mois viennent de zt_strftime ;
# - un texte dont chaque morceau (séparé par « , », « · » ou « ; ») est
#   une traduction, un tel texte composé, ou une donnée ;
# - un texte sans mot (nombres, unités seules) ;
# - les données : système, matériel, noms de produits (glossaire, règle 9),
#   touches du clavier, mots tapés par le rendu, noms internes des paliers de
#   zrnperfd, dossiers de fonds d'écran téléchargés (en ouzbek sur le disque) ;
# - par programme, des textes exacts, un à un (%EXEMPLE ci-dessous ; ajouté le
#   2026-12-06 à la suite complète de lot-05, accord de x13alx) : les données
#   d'exemple des rendus du shell de 0034 à 0038 (applis de la liste, leurs
#   identifiants, une capture, son dossier, une notification) et « PM » des
#   Paramètres (0045, gardé tel quel en français) ; les noms de modèles seuls
#   des séries de fonds d'écran du cache de médias (décision de x13alx du
#   2026-12-12, avec 0115 qui traduit les deux noms où il y a de l'anglais).
#   Rien d'autre : un texte proche n'est pas pris (un nom coupé par « … »
#   non plus : 0115 coupe la traduction, après ztlang).
# shellcheck disable=SC2016 # le programme perl, entre apostrophes
COMPOSE='
use strict; use warnings;
my $Q = qr/"(?:[^"\x5c]|\x5c.)*"/;
my $CONV = qr/%[-+ #0]*(?:\*|\d+)?(?:\.(?:\*|\d+))?(?:hh|h|ll|l|z|j|t|L)?[diouxXeEfgGcspn%]|%-?[A-Za-z]/;
my ($fr, $prog) = @ARGV; my $t; { local $/; open my $h, "<", $fr or die; $t = <$h>; }
my %EXEMPLE = (
	shell => [ "A long message that does not fit on one line, so its card has an arrow to open it",
		"x13alx", "Messages", "Screenshot_20261206_101500.png", "ZTPHONE",
		"firefox: the web browser, with its desktop entry and its icon on Start and in the app list",
		"foot", "org.gnome.Maps", "ztfiles", "~/Pictures/Screenshots" ],
	settings => [ "PM", "Lumia 1020", "Lumia 1520", "Lumia 640", "Lumia 925", "Lumia 928",
		"Lumia 930", "Lumia Icon", "Lumia Cyan" ],
);
my %ex = map { $_ => 1 } @{ $EXEMPLE{$prog // ""} || [] };
my (%val, @re);
while ($t =~ /^\{\s*$Q\s*,\s*($Q)\s*\},/mg) {
	my $v = substr($1, 1, -1); $v =~ s/\x5c(["\x5c])/$1/g; $val{$v} = 1;
	(my $w = $v) =~ s/^[,;]\s*//; $val{$w} = 1;	# « , data off » se colle à la suite
	next unless $v =~ /%/;
	my @p = split /($CONV)/, $v;
	my $lit = join "", map { /^%%$/ ? "%" : /^$CONV$/ ? "" : $_ } @p; $lit =~ s/\s//g;
	next if length($lit) < 2;	# « %s, %s » : trop vague
	my $r = join "", map { /^%%$/ ? "%" : /^%[-+ #0]*\d*(?:hh|h|ll|l|z|j|t|L)?[diouxX]$/ ? "-?[0-9]+" :
		/^%-?d$/ ? "[0-9]+" : /^%.*[eEfgG]$/ ? "-?[0-9.]+" : /^%-?[A-Za-z]$/ && !/[sc]$/ ? "[^ ]+" :
		/^$CONV$/ ? ".*?" : quotemeta } @p;
	push @re, qr/^$r$/s;
}
# (ztOS seul, le nom du système dans Paramètres : ajouté par tests-051, 2026-12-06)
my $NOM = qr/^(?:ztOS|lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche|abc|alt|ctrl|esc|tab|shift|enter|th|idle0|nominal|interactive|big|little|rapid|dialogbb|Français|English|Özbekça|Metro|DotMatrix|Google|Apple|APN|ZRN|Hyperscan|ZrnDevTest|RapidBoost|IntelligentBoost|DemoLoop|zrnperfd|ztOSAndroidRuntimeV1)$/;
# (ztOS, avec ou sans numéro : la ligne principale du logo au démarrage, 0067 ; « based on arch linux arm », voulu tel quel dans toutes les langues, 0119, 2026-12-13)
my $DON = qr/^(?:Samsung |Galaxy S10|ztOS ALPHA|ztOS [0-9]|ztOS$|based on arch linux arm$|ztMETRO \(|Linux [0-9]|Exynos|ARM Mali|Mali-|Maxim |TOSHIBA|THGAF|card0|LPDDR4X|UFS|SM-G973F|Arch Linux|omonullOS|urinbayevoff|Zerone|github\.com|https?:|PipeWire|Wayland|Dynamic AMOLED|[0-9])/;
# le crédit de x13alx reste en anglais, voulu (glossaire, règle 12)
my $CREDIT = qr/^x13alx, with Claude \(Anthropic\)$/;
sub bon { my $s = shift; return 1 if $val{$s} || $s =~ $NOM || $s =~ $DON || $s =~ $CREDIT || $s !~ /[A-Za-z]{2}/;
	for (@re) { return 1 if $s =~ $_ }
	# une liste coupée par « … » (la page principale de Settings)
	return $s =~ s/…$// ? bon($s) : 0 }
while (my $l = <STDIN>) { chomp $l;
	next if $ex{$l} || bon($l);
	my @m = split /\s*(?:,|·|;)\s*/, $l;
	next if @m > 1 && !grep { !bon($_) } @m;
	print "$l\n";
}
'
echo "== à l'écran, en français, sans traduction (ZTLANG_MISSING=1), par programme"
for n in shell settings splash phone messages contacts camera store sound power devices devtest osial; do
	f=$T/missing-$n
	touch "$f"
	sed -n 's/^ztlang: missing "\(.*\)"$/\1/p' "$f" | perl -e "$COMPOSE" "$FR" "$n" | sort -u > "$f.u" || true
	c=$(wc -l < "$f.u")
	case $n in
	shell | settings | splash)
		if [ "$c" = 0 ]; then pass "$n : 0 texte sans traduction à l'écran"
		else fail "$n : $c texte(s) sans traduction à l'écran"; sed 's/^/      /' "$f.u"; fi ;;
	# les applications : leurs rendus inventent des données d'exemple (noms,
	# messages) ; ce qui reste est listé, à trier à la main
	*) if [ "$c" = 0 ]; then pass "$n : 0 texte sans traduction à l'écran"
		else warn "$n : $c texte(s) sans traduction à l'écran (données d'exemple ou oubli)"; sed 's/^/      /' "$f.u"; fi ;;
	esac
done
mkdir -p "$OUT"
cp "$T"/png/*.png "$OUT/"
echo "rendus : $OUT (fr-*.png, pseudo-*.png)"
echo "== $ok OK, $ko KO, $av AV"
[ "$ko" = 0 ]

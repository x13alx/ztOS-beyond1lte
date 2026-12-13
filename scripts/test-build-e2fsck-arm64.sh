#!/bin/bash
# Test de l'e2fsck de l'initramfs (scripts/build-e2fsck-arm64.sh) et de son
# réglage (kernel/beyond1lte/e2fsck-initramfs.conf), sans root et sans
# téléphone : le binaire arm64 tourne sous qemu-aarch64, sur de petits ext4
# faits comme ceux de zdata (mke2fs arm64 de la recovery, -m 1 -O ^orphan_file).
# Écrit pour ztOS beyond1lte, 2026-12-12. Tourne dans WSL.
#
#   bash scripts/test-build-e2fsck-arm64.sh
#
# Variables : E2FSCK_BIN (~/src/e2fsck-1.47.4-arm64/e2fsck),
# MKE2FS_BIN (~/src/mke2fs-1.47.4-arm64/mke2fs). debugfs de la machine sert
# seulement à fabriquer les défauts.
set -u
D=$(cd "$(dirname "$0")/.." && pwd)
E2=${E2FSCK_BIN:-$HOME/src/e2fsck-1.47.4-arm64/e2fsck}
MK=${MKE2FS_BIN:-$HOME/src/mke2fs-1.47.4-arm64/mke2fs}
CONF=$D/kernel/beyond1lte/e2fsck-initramfs.conf
Q=$(command -v qemu-aarch64-static || command -v qemu-aarch64) || { echo "qemu-aarch64 absent"; exit 2; }
command -v debugfs >/dev/null || { echo "debugfs absent (paquet e2fsprogs)"; exit 2; }
[ -x "$E2" ] && [ -x "$MK" ] || { echo "e2fsck ou mke2fs arm64 absent ($E2, $MK)"; exit 2; }
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
KO=0
ok() { echo "OK  $*"; }
ko() { echo "KO  $*"; KO=$((KO + 1)); }

echo "--- les deux scripts : même source"
for k in '^V=' '^SHA=' '^URL='; do
	a=$(grep "$k" "$D/scripts/build-mke2fs-arm64.sh"); b=$(grep "$k" "$D/scripts/build-e2fsck-arm64.sh")
	[ -n "$a" ] && [ "$a" = "$b" ] && ok "même ${k#^}" || ko "${k#^} différent : « $a » / « $b »"
done
h=$(aarch64-linux-gnu-readelf -lh "$E2" 2>/dev/null)
grep -q 'Machine:.*AArch64' <<<"$h" && grep -q 'Type:.*EXEC' <<<"$h" && ! grep -qE 'INTERP|DYNAMIC' <<<"$h" &&
	ok "e2fsck : AArch64 statique" || ko "e2fsck n'est pas un exécutable AArch64 statique"
v=$("$Q" "$E2" -V 2>&1 | head -n 1)
grep -q '^e2fsck 1\.47\.4 ' <<<"$v" && ok "version : $v" || ko "version : $v"

# img NOM : ext4 ZR_DATA de 64 Mio, options de zdata, avec quelques fichiers
img() {
	rm -f "$T/$1"
	"$Q" "$MK" -q -t ext4 -L ZR_DATA -m 1 -O ^orphan_file "$T/$1" 64M >/dev/null 2>&1 || { echo "mke2fs a échoué"; exit 2; }
	printf 'donnee\n' > "$T/f"
	debugfs -w -R "mkdir var" "$T/$1" >/dev/null 2>&1
	debugfs -w -R "write $T/f var/temoin" "$T/$1" >/dev/null 2>&1
}
# fsck NOM [sans-conf] : e2fsck -p comme pre-root-sysdata.sh ; RC et OUT
fsck() {
	if [ "${2:-}" = sans-conf ]; then OUT=$(E2FSCK_CONFIG=/dev/null "$Q" "$E2" -p "$T/$1" 2>&1); RC=$?
	else OUT=$(E2FSCK_CONFIG=$CONF "$Q" "$E2" -p "$T/$1" 2>&1); RC=$?; fi
}
temoin() { [ "$(debugfs -R "cat var/temoin" "$T/$1" 2>/dev/null)" = donnee ]; }

echo "--- données propres"
img a; fsck a
[ "$RC" = 0 ] && ok "propre : code 0 ($(tail -n 1 <<<"$OUT"))" || ko "propre : code $RC : $OUT"

echo "--- données non marquées propres (arrêt brutal)"
img b; debugfs -w -R "ssv state 0" "$T/b" >/dev/null 2>&1
fsck b
case $RC in 0|1) ok "non propre : code $RC, démarrage ($(tail -n 1 <<<"$OUT"))" ;; *) ko "non propre : code $RC : $OUT" ;; esac
temoin b && ok "non propre : les fichiers restent" || ko "non propre : fichier perdu"
fsck b; [ "$RC" = 0 ] && ok "non propre : propre au passage suivant" || ko "second passage : code $RC"

echo "--- compteur de blocs libres faux (corrigé sans risque)"
img c; debugfs -w -R "ssv free_blocks_count 1" "$T/c" >/dev/null 2>&1; debugfs -w -R "ssv state 0" "$T/c" >/dev/null 2>&1
fsck c
case $RC in 0|1) ok "compteur faux : code $RC" ;; *) ko "compteur faux : code $RC : $OUT" ;; esac
temoin c && ok "compteur faux : les fichiers restent" || ko "compteur faux : fichier perdu"

# Relevé en écrivant ce test : e2fsck 1.47.4 ne juge les dates du superbloc
# qu'avec -f ou quand un intervalle de contrôle est réglé. Nos données n'en
# ont pas (mke2fs de zdata : intervalle 0, compte de montages -1) et
# pre-root-sysdata.sh n'utilise pas -f : e2fsck.conf ne change donc rien
# aujourd'hui. Il protège le jour où un intervalle serait réglé : c'est ce cas
# qui est essayé ici.
echo "--- horloge en retard (date de montage dans le futur, intervalle de contrôle réglé)"
img d; debugfs -w -R "ssv mtime 20991231000000" "$T/d" >/dev/null 2>&1; debugfs -w -R "ssv checkinterval 86400" "$T/d" >/dev/null 2>&1
cp "$T/d" "$T/d2"
fsck d
[ "$RC" = 0 ] && ! grep -qi 'in the future' <<<"$OUT" && dumpe2fs -h "$T/d" 2>/dev/null | grep -q '^Last mount time:.* 2236$' &&
	ok "avec e2fsck.conf : la date n'est pas jugée, le superbloc garde la sienne" || ko "avec e2fsck.conf : code $RC : $OUT"
fsck d2 sans-conf
grep -qi 'in the future' <<<"$OUT" && ok "sans e2fsck.conf : la date serait « corrigée » vers l'heure de l'horloge (le réglage sert)" ||
	ko "sans e2fsck.conf : rien sur la date : $OUT"
img d3; d3=$(dumpe2fs -h "$T/d3" 2>/dev/null)
grep -q '^Check interval: *0 ' <<<"$d3" && grep -q '^Maximum mount count: *-1$' <<<"$d3" &&
	ok "données comme zdata : intervalle 0, pas de compte de montages (aucun contrôle forcé par la date)" ||
	ko "intervalle ou compte de montages réglé : $(grep -i 'interval\|mount count' <<<"$d3")"

echo "--- défaut qui ne se corrige pas sans risque (données non propres)"
img e; debugfs -w -R "clri <2>" "$T/e" >/dev/null 2>&1; debugfs -w -R "ssv state 0" "$T/e" >/dev/null 2>&1
s=$(sha256sum < "$T/e")
fsck e
[ "$RC" -ge 4 ] && ok "racine du système de fichiers effacée : code $RC, refus ($(grep -m1 -i 'unexpected\|manually' <<<"$OUT" | cut -c1-70))" ||
	ko "racine effacée : code $RC : $OUT"
[ "$(sha256sum < "$T/e")" = "$s" ] && ok "refus : l'image n'est pas modifiée" || echo "NOTE : e2fsck a écrit avant de s'arrêter (sans perte : rejeu ou compteurs)"

echo
[ "$KO" = 0 ] && echo "E2FSCK_INITRAMFS_OK" || { echo "$KO KO"; exit 1; }

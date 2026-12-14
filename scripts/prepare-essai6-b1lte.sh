#!/bin/bash
# prepare-essai6-b1lte : fabrique releves/essai6/releve-053-essai6.sh (hors
# Git), la marche B de l'essai 6 des données 4G : une copie de
# scripts/telephone/releve-053-essai-ipv4.sh avec ESSAI6=1, la somme du
# module et le module corrigé (pktproc, correctif 0004), compressé en base64,
# envoyé avec le script par la console série. Écrit pour ztOS beyond1lte,
# 2026-12-13. Dans WSL, sans root, après scripts/build-modem-b1lte.sh.
#
#   bash scripts/prepare-essai6-b1lte.sh
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
W=${W:-$HOME/src/b1-build/modem-b1lte}
KO=$W/out/zrn-modem-b1lte.ko
SRC=$ROOT/scripts/telephone/releve-053-essai-ipv4.sh
OUT=$ROOT/releves/essai6/releve-053-essai6.sh
die() { echo "prepare-essai6-b1lte: $*" >&2; exit 1; }
[ -f "$KO" ] || die "$KO absent (scripts/build-modem-b1lte.sh)"
REL=$(cat "${KSRC:-$HOME/src/b1-build/linux-7.3.7}/${KOUT:-out-b1}/include/config/kernel.release")
[ "$REL" = 7.3.7-ztos0.5.3-beyond1lte ] || die "noyau de construction $REL, pas celui du téléphone"
vm=$(modinfo -F vermagic "$KO" | cut -d' ' -f1)
[ "$vm" = "$REL" ] || die "vermagic $vm"
aarch64-linux-gnu-nm "$KO" | grep -q ' T zrn_pktproc_rx$' || die "module sans pktproc"
grep -qx 'ESSAI6=0' "$SRC" && grep -qx $'\t#__MODULE6__' "$SRC" || die "$SRC sans ESSAI6=0 ou sans #__MODULE6__"
SHA=$(sha256sum "$KO" | cut -c1-64)
mkdir -p "$(dirname "$OUT")"
T=$(mktemp)
trap 'rm -f "${T:?}"' EXIT
{
	printf '\tsudo -n tee "$E/mod.b64" >/dev/null <<'"'"'ZMOD6'"'"'\n'
	gzip -9nc "$KO" | base64 -w 76
	printf 'ZMOD6\n'
} > "$T"
awk -v f="$T" -v sha="$SHA" '
	$0 == "ESSAI6=0" { print "ESSAI6=1"; next }
	$0 == "KO_SHA=" { print "KO_SHA=" sha; next }
	$0 == "\t#__MODULE6__" { while ((getline l < f) > 0) print l; next }
	{ print }' "$SRC" > "$OUT"
bash -n "$OUT" || die "$OUT illisible par bash"
grep -qx 'ESSAI6=1' "$OUT" && grep -qx "KO_SHA=$SHA" "$OUT" || die "substitution incomplète"
# le module se retrouve tel quel depuis la copie
sed -n "/<<'ZMOD6'\$/,/^ZMOD6\$/p" "$OUT" | sed '1d;$d' | base64 -d | gzip -dc | sha256sum | grep -q "^$SHA " ||
	die "module mal recopié dans $OUT"
echo "module : $vm, sha256 $SHA, $(stat -c %s "$KO") octets"
echo "marche B : $OUT ($(wc -l < "$OUT") lignes, $(stat -c %s "$OUT") octets)"
echo "PREPARE_ESSAI6_OK"

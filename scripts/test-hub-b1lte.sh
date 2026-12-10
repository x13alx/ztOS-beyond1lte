#!/bin/bash
# test-hub-b1lte : essai rapide (< 30 s) du pilote du hub BCM4775 de ztOS
# (kernel/beyond1lte/hub : pilote de B0 tel quel + 0001-ztos-beyond1lte.patch).
# Écrit pour ztOS beyond1lte, 2026-12-06 (marche H2b, docs/etudes/capteurs-hub.md).
# Sans root, sans réseau, rien sur le téléphone.
#
#   scripts/test-hub-b1lte.sh
#
# A : le fichier de B0 est intact (empreinte de 9fe9e62) ; le correctif
#     s'applique sur une copie avec --fuzz=0, et pas deux fois.
# B : exigences dans le source corrigé : dry=1 et gnss=0 par défaut ; en dry,
#     aucune écriture (ni gpiod_set, ni sortie, ni régulateur, ni SPI) et
#     arrêt par -ENODEV ; pas de réveil par host_req (E-G5) ; RPC inconnus
#     comptés sans leur contenu (E-G2).
# C : table d'initialisation contre le DT relevé (06-live.dts), si présent.
# D : compilation de l'objet (W=1, sans avertissement), si OUT_HUB est prêt.
# Variables : DTS (défaut ../ztos-device-samsung-beyond1lte/releves/06-live.dts),
#   LINUX (arbre 7.3.7, défaut ~/src/capteurs-h2/linux-7.3.7), OUT_HUB (sortie
#   préparée avec IIO, défaut ~/src/capteurs-05/out-hub).
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
H=$SRC/kernel/beyond1lte/hub
DTS=${DTS:-$SRC/../ztos-device-samsung-beyond1lte/releves/06-live.dts}
LINUX=${LINUX:-$HOME/src/capteurs-h2/linux-7.3.7}
OUT_HUB=${OUT_HUB:-$HOME/src/capteurs-05/out-hub}
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0; saute=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
SAUTE() { echo "--  $*"; saute=$((saute+1)); }
vrai() { local n=$1; shift; if "$@"; then OK "$n"; else KO "$n"; fi; }

# A
B0_SHA=da2d024fbaea5a4483951b4c3e3468ab27c7c91bd9a4f937ac0ae4c2f02b9994
sha=$(sha256sum "$H/bcm4775-shub.c" | cut -d' ' -f1)
[ "$sha" = "$B0_SHA" ] && OK "A1 pilote de B0 intact" || KO "A1 empreinte $sha"
cp "$H/bcm4775-shub.c" "$T/"
vrai "A2 correctif appliqué (--fuzz=0)" patch -p1 -d "$T" --forward --fuzz=0 -s -r - < "$H/0001-ztos-beyond1lte.patch"
cp "$T/bcm4775-shub.c" "$T/z.c"
patch -p1 -d "$T" --forward --fuzz=0 -s -r - < "$H/0001-ztos-beyond1lte.patch" > /dev/null 2>&1
vrai "A3 second passage refusé, fichier inchangé" cmp -s "$T/bcm4775-shub.c" "$T/z.c"
Z=$T/z.c

# B
vrai "B1 dry=1 par défaut" grep -qx 'static bool dry = true;' "$Z"
vrai "B2 gnss=0 par défaut" grep -qx 'static bool gnss;' "$Z"
vrai "B3 canal GNSS seulement si gnss=1" grep -q 'ret = gnss ? shub_gnss_init(h) : 0;' "$Z"
sonde=$(sed -n '/^static int shub_probe(/,/^}/p' "$Z")
avant=$(printf '%s\n' "$sonde" | sed -n '1,/return shub_dry_probe(h);/p')
vrai "B4 sonde : dry avant toute broche, régulateur ou SPI" \
	test -n "$avant" -a "$(printf '%s\n' "$avant" | grep -cE 'gpiod|regulator|spi_setup|request_irq|kthread')" = 0
seche=$(sed -n '/^static int shub_dry_probe(/,/^}/p' "$Z")
vrai "B5 dry : broches en GPIOD_ASIS seulement" \
	test "$(printf '%s\n' "$seche" | grep -o 'GPIOD_[A-Z_]*' | sort -u)" = GPIOD_ASIS
vrai "B6 dry : ni gpiod_set, ni régulateur, ni SPI, ni IRQ, ni misc" \
	test "$(printf '%s\n' "$seche" | grep -cE 'gpiod_set|gpiod_direction|regulator|spi_(setup|sync|write|read)|irq|misc_register|kthread')" = 0
vrai "B7 dry : se termine par -ENODEV (rien ne reste lié)" \
	test "$(printf '%s\n' "$seche" | grep -E '^\s*return' | tail -1 | tr -d '[:space:]')" = 'return-ENODEV;'
vrai "B8 pas de réveil par host_req (E-G5)" test "$(grep -cE 'enable_irq_wake|device_init_wakeup|IRQF_NO_SUSPEND' "$Z")" = 0
vrai "B9 RPC inconnus : compteur, numéro et longueur seulement (E-G2)" \
	grep -q 'h->rpc_other++;' "$Z"
vrai "B10 RPC inconnus : contenu jamais écrit au journal" \
	test "$(sed -n '/h->rpc_other++;/,/}/p' "$Z" | grep -cE '%\*ph|print_hex|hex_dump')" = 0
vrai "B11 table du S10e retirée (0xf2, 0x49 absents)" \
	test "$(sed -n '/^static const struct shub_init_cmd shub_init_cmds/,/^};/p' "$Z" | grep -cE '\{ 0x(f2|49),')" = 0

# C : table contre le DT relevé
if [ -f "$DTS" ]; then
	python3 -I - "$DTS" "$Z" <<'PY' && OK "C table d'initialisation = DT relevé (b6, f1, ec, fd, b3)" || KO "C table d'initialisation"
import re, sys
dts, src = open(sys.argv[1]).read(), open(sys.argv[2]).read()
i = dts.index('compatible = "ssp,BCM4773";')
node = dts[i:dts.index('};', i)]
def cell(p): return int(re.search(p + r' = <(0x[0-9a-f]+)>;', node).group(1), 16)
def octets(p): return [int(x, 16) for x in re.search(p + r' = \[([0-9a-f ]+)\];', node).group(1).split()]
up, sub = octets('ssp-thermi-up'), octets('ssp-thermi-sub')
attendu = {
    0xb6: [cell('ssp-ap-type'), 26],          # révision 26 : capteurs-hub.md 2
    0xf1: [cell('ssp-acc-position'), cell('ssp-acc-position'), cell('ssp-mag-position')],
    0xec: [cell('ssp-glass-type')],
    0xfd: octets('ssp-mag-array'),
    0xb3: [up[37], up[36], sub[37], sub[36]],  # entrée 18, be16 -> le16
}
tab = src[src.index('static const struct shub_init_cmd shub_init_cmds'):]
tab = tab[:tab.index('\n};')]
bad = 0
for cmd, val in attendu.items():
    m = re.search(r'\{ 0x%02x, (\d+), \(const u8 \[\]\)\{(.*?)\} \}' % cmd, tab, re.S)
    got = [int(x, 16) for x in re.findall(r'0x[0-9a-f]{2}', re.sub(r'/\*.*?\*/', '', m.group(2)))] if m else None
    if got != val or int(m.group(1)) != len(val):
        print('  0x%02x : %r, attendu %r' % (cmd, got, val)); bad = 1
sys.exit(bad)
PY
else SAUTE "C DT relevé absent ($DTS)"; fi

# D : compilation de l'objet
if [ -f "$OUT_HUB/include/generated/autoconf.h" ] && grep -q '^CONFIG_IIO_TRIGGERED_BUFFER=y' "$OUT_HUB/.config" 2>/dev/null; then
	mkdir -p "$T/m"; cp "$Z" "$T/m/bcm4775-shub.c"; cp "$H/Kbuild" "$T/m/"
	if make -s -C "$LINUX" O="$OUT_HUB" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- M="$T/m" W=1 \
		bcm4775-shub.o > "$T/cc.txt" 2>&1 && [ -f "$T/m/bcm4775-shub.o" ] && ! grep -q 'warning:' "$T/cc.txt"; then
		OK "D objet compilé, W=1, sans avertissement"
	else KO "D compilation"; head -20 "$T/cc.txt"; fi
else SAUTE "D sortie préparée absente ($OUT_HUB)"; fi

echo "== $ok OK, $ko KO (test-hub-b1lte, $saute sautés)"
[ "$ko" = 0 ]

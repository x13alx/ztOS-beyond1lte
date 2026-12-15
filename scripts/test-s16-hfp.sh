#!/bin/bash
# test-s16-hfp : essai (< 5 s, dans WSL) de la part Bluetooth du HFP
# (shell 16 ; lot 6 du 2026-12-14, accordé au shell 14 en vague 2 :
# docs/versions/06-s16-hfp.md). Sans téléphone, sans root. La part de zbt
# (zbt_connecter_appels) est au banc de zbt, scripts/test-applis-bt.sh.
#
# A : bt-sco-lire (lecture seule de la voie SCO, commande 0xfc1d) compilé
#     en natif, -Wall -Wextra -Werror ; son décodage contre des réponses
#     inventées ; il n'envoie que 0xfc1d ; adaptateur éteint dit en clair.
# B : une seule voie, celle de Samsung lue par le shell 14 (0xfc6d, par son
#     zson-bt-hci) : plus aucun envoi de 0xfc1c préparé de notre côté (le
#     fragment BT_SCO est retiré), le dtsi du Bluetooth sans la propriété.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
vrai() { local n=$1; shift; if "$@" >/dev/null 2>&1; then OK "$n"; else KO "$n"; fi; }
faux() { local n=$1; shift; if "$@" >/dev/null 2>&1; then KO "$n"; else OK "$n"; fi; }
egal() { if [ "$2" = "$3" ]; then OK "$1"; else KO "$1 : attendu [$2], obtenu [$3]"; fi; }
L=$SRC/applis/commun/tests/bt-sco-lire.c

# A
vrai "A1 bt-sco-lire compilé (-Wall -Wextra -Werror)" gcc -std=gnu11 -O1 -g -Wall -Wextra -Werror ${SAN_FLAGS:-} -o "$T/l" "$L"
if [ -x "$T/l" ]; then
	"$T/l" --essai > "$T/essai.txt" 2>&1
	egal "A2 décodage : 10 cas" "== 10 OK, 0 KO" "$(tail -n 1 "$T/essai.txt")"
	faux "A3 nom refusé (pas hciN)" "$T/l" toto
fi
egal "A4 une seule commande dans le code : 0xfc1d (lecture)" "OP_LIRE_SCO" \
	"$(grep -oE 'HCI_COMMAND_PKT, [A-Z_]+' "$L" | sed 's/HCI_COMMAND_PKT, //' | sort -u | paste -sd' ')"
vrai "A5 0xfc1c (écriture) absent du code" bash -c '! grep -qi "fc1c" <(grep -v "^ \*" "$1")' _ "$L"
vrai "A6 adaptateur éteint (ENETDOWN, relevé du 2026-12-14) dit en clair" \
	bash -c 'grep -q "errno == ENETDOWN" "$1" && grep -q "adaptateur eteint" "$1"' _ "$L"

# B
vrai "B1 plus de fragment BT_SCO (0xfc1c) : exynos9820-beyond1lte-bt-sco.dtsi retiré" \
	test ! -e "$SRC/kernel/beyond1lte/exynos9820-beyond1lte-bt-sco.dtsi"
vrai "B2 le dtsi du Bluetooth sans brcm,bt-pcm-int-params" bash -c '! grep -q "brcm,bt-pcm-int-params" "$1"' _ "$SRC/kernel/beyond1lte/exynos9820-beyond1lte-bt.dtsi"
vrai "B3 la fiche ne décrit qu'une voie, 0xfc6d par zson-bt-hci" bash -c \
	'grep -q "0xfc6d" "$1" && grep -q "zson-bt-hci" "$1" && ! grep -q "BT_SCO_PARAMS" "$1"' _ "$SRC/docs/versions/06-s16-hfp.md"
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]

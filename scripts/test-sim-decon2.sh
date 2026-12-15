#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-14, ztOS 0.6
#
# test-sim-decon2 : le banc de DECON2, la sortie DisplayPort de bx-decon (0.6,
# lot M5 ; étude de la 0.6, partie 4.3 : « DECON2 pas simulé »). Le vrai bloc
# DisplayPort de kernel/beyond1lte/decon/bx-decon.c, et les vraies définitions
# de l'écran qu'il emprunte, tirés du fichier et compilés par le gcc du PC
# avec scripts/sim-decon2/ (registres factices). Dans WSL, sans root, rien sur
# le téléphone, quelques secondes.
#
#   bash scripts/test-sim-decon2.sh [-v]
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
D=$ROOT/kernel/beyond1lte/decon
S=$ROOT/scripts/sim-decon2
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
ok=0 ko=0
vrai() { local nom=$1; shift; if "$@" >/dev/null 2>&1; then ok=$((ok+1)); echo "OK  $nom"; else ko=$((ko+1)); echo "KO  $nom"; fi; }

# le bloc : de « DisplayPort: DECON2 » à la ligne avant « #else » qui le ferme
sed -n '/^\/\* -* DisplayPort: DECON2/,/^#else$/p' "$D/bx-decon.c" | sed '$d' > "$T/bloc-dp.c"
vrai "bloc DP tiré de bx-decon.c (de bx_rmw à bx_dp_init)" bash -c 'grep -q "^static void bx_rmw(" "$1" && grep -q "^static void bx_dp_init(" "$1" && ! grep -q "^#else" "$1"' _ "$T/bloc-dp.c"
# les définitions de l'écran que le bloc emprunte, telles que dans le fichier
{
	grep -E '^#define (PANEL_W|PANEL_H|DECON_MAX_WIN|WIN_START_POSITION|WIN_END_POSITION|IDMA_IN_CON|IDMA_IMG_SIZE|IDMA_IN_BASE_ADDR_Y|SHADOW_POLL_US|SHADOW_TIMEOUT_US)[ (	]' "$D/bx-decon.c"
	grep -E '^#define  (DECON_HW_TRIG_EN|DECON_WIN_EN|DECON_WIN_CHMAP)[ (	]' "$D/bx-decon.c"
	grep -E '^#define (IDMA_SRC_SIZE|BX_SRC_F_W_MAX)[ 	]|^#define  IDMA_SRC_(HEIGHT|WIDTH)\(' "$D/bx-pitch.h"
	sed -n '/^static const u32 bx_idma_offset\[DECON_MAX_WIN\] = {$/,/^};$/p' "$D/bx-decon.c"
	sed -n '/^static const u32 bx_formats\[\] = {$/,/^};$/p' "$D/bx-decon.c"
} > "$T/defs.h"
vrai "définitions tirées (17, et deux tables)" bash -c '[ "$(grep -c "^#define" "$1")" = 17 ] && grep -q "0x1000, 0x6000" "$1" && grep -q "DRM_FORMAT_XRGB8888" "$1"' _ "$T/defs.h"
cp "$S"/kstub-decon2.h "$S"/banc-decon2.c "$T/"
vrai "compilation (gcc, -Wall -Wextra -Werror ; sans -Wsign-compare, comme W=1 du noyau)" \
	gcc -std=gnu11 -Wall -Wextra -Wno-unused-parameter -Wno-unused-function -Wno-sign-compare -Werror -I"$T" -o "$T/banc" "$T/banc-decon2.c"
if [ -x "$T/banc" ]; then
	"$T/banc" "${1:-}" > "$T/sortie" 2>&1; r=$?
	cat "$T/sortie"
	vrai "banc : sans KO" test "$r" = 0
	echo "    ($(grep -c "^  ok" "$T/sortie") vérifications du banc)"
fi
echo "test-sim-decon2 : $ok OK, $ko KO"
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]

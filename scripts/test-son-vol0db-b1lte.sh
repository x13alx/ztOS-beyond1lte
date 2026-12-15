#!/bin/bash
# test-son-vol0db-b1lte.sh : le plafond à 0 dB de Samsung (H2), né coupé
# (pilote : vol_0db ; zson-b1lte : refusé dans le fichier d'options). Écrit
# pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-14,
# branche 06-s14-son (0.6, suite 2, lot 4).
#   bash scripts/test-son-vol0db-b1lte.sh      (dans WSL, une seconde)
set -u
ICI=$(cd "$(dirname "$0")" && pwd)
D=$ICI/../kernel/beyond1lte/son/snd-zrn-abox-b1lte.c
ZS=$ICI/../devices/samsung-beyond1lte/overlay-son/usr/local/sbin/zson-b1lte
CONF=$ICI/../devices/samsung-beyond1lte/overlay-son/etc/modprobe.d/zson-b1lte.conf
T=$(mktemp -d /tmp/son-vol0db.XXXXXX)
trap 'rm -rf "${T:?}"' EXIT
OK=0 KO=0
pass() { OK=$((OK + 1)); echo "OK $*"; }
fail() { KO=$((KO + 1)); echo "KO $*"; }

# 1. la section, compilée seule, et la borne lue comme params_check la lit
s=$(grep -n "==== 0.6, plafond à 0 dB (H2) : début" "$D" | cut -d: -f1)
e=$(grep -n "==== 0.6, plafond à 0 dB (H2) : fin ====" "$D" | cut -d: -f1)
[ -n "$s" ] && [ -n "$e" ] && sed -n "${s},${e}p" "$D" > "$T/h2.c" && pass "section H2 trouvée" || { fail "section H2"; echo "== $OK OK, $KO KO"; exit 1; }
grep -E '^#define +(AMP_VOL_MAX|AMP_VOL_MAX_DSP|AMP_VOL_MIN)[[:space:]]' "$D" > "$T/const.h"
cat > "$T/essai.c" <<'FIN'
#include <stdio.h>
#include <stdlib.h>
#include <stdbool.h>
#define module_param(a, b, c)
#define MODULE_PARM_DESC(a, b)
#include "const.h"
#include "h2.c"
/* la borne de params_check, telle que le pilote l'écrit */
static int accepte(int vol_max) { return vol_max >= AMP_VOL_MIN && vol_max <= vol_max_haut(); }
int main(int argc, char **argv)
{
	vol_0db = argc > 1 && atoi(argv[1]);
	printf("%d %d %d %d\n", vol_max_haut(), accepte(-48), accepte(-40), accepte(0));
	return 0;
}
FIN
gcc -std=gnu11 -Wall -Wextra -I"$T" -o "$T/essai" "$T/essai.c" 2> "$T/gcc" && [ ! -s "$T/gcc" ] &&
	pass "compilation de la section (gcc -Wall -Wextra), sans avertissement" || { fail "compilation"; cat "$T/gcc"; }
[ "$("$T/essai" 0)" = "-48 1 0 0" ] && pass "vol_0db=0 (défaut) : plafond -48 (-6 dB) ; -40 et 0 refusés, comme avant" || fail "défaut : $("$T/essai" 0)"
[ "$("$T/essai" 1)" = "0 1 1 1" ] && pass "vol_0db=1 : plafond 0 (0 dB, celui de Samsung) ; -48, -40 et 0 acceptés" || fail "vol_0db=1 : $("$T/essai" 1)"
grep -qx 'static bool vol_0db;' "$D" && grep -qx 'module_param(vol_0db, bool, 0444);' "$D" &&
	pass "vol_0db : 0 par défaut, fixé au chargement (0444)" || fail "vol_0db : déclaration"
sed -n '/^static int params_check(/,/^}/p' "$D" | grep -q 'vol_max > vol_max_haut()' &&
	! sed -n '/^static int params_check(/,/^}/p' "$D" | grep -q 'vol_max > AMP_VOL_MAX)' &&
	pass "params_check lit la borne de vol_max_haut()" || fail "params_check"
# 15 décembre (M3) : boost à 0 pour l'écouteur en appel (test-son-m3-b1lte)
grep -qF 'int v = a->dsp_routed ? min3(amp_volume + boost, vol_max, READ_ONCE(vol_cap)) : AMP_VOL_MUTE;' "$D" &&
	pass "garde-fou inchangé : un ampli sans sa protection en marche reste muet (0 dB seulement à travers elle)" || fail "amp_volume_write a changé"
grep -qF 'info->value.integer.max = vol_max - AMP_VOL_MIN;' "$D" && grep -qF 'vol_tlv[3] = vol_max * 125 / 10;' "$D" &&
	pass "contrôle ALSA et son échelle suivent vol_max (rien d'autre à changer)" || fail "contrôle ALSA"

# 2. né coupé : rien ne le passe
! grep -rqE 'vol_0db' "$CONF" "$ICI/../devices/samsung-beyond1lte/layer.sh" "$ICI/../scripts/build-b1lte-image.sh" "$ICI/../scripts/build-boot-b1lte.sh" 2>/dev/null &&
	pass "né coupé : ni la conf, ni layer.sh, ni les constructions ne posent vol_0db" || fail "vol_0db posé quelque part"
grep -q 'vol_max=-48' "$CONF" && pass "la conf de l'image reste à -48 (-6 dB, accordé par x13alx)" || fail "conf : vol_max"
grep -qF 'for k in seance_son call_libre vss_cp call_mode call_voies fw_no_uf_report vol_0db; do' "$ZS" &&
	pass "zson-b1lte refuse vol_0db dans le fichier d'options (décision de x13alx seulement)" || fail "zson-b1lte : vol_0db pas refusé"
echo "== $OK OK, $KO KO"
[ "$KO" = 0 ]

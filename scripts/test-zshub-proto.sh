#!/bin/bash
# test-zshub-proto : essai rapide (< 5 s) de la couche de protocole de notre
# pilote du hub (kernel/beyond1lte/hub/zshub-proto.c). Écrit pour ztOS
# beyond1lte, 2026-12-12 (0.6, ligne 9, docs/etudes/capteurs-06.md).
# Compilé et lancé en natif dans WSL (gcc du PC, pas la racine arm64
# émulée) : sans root, sans réseau, sans téléphone.
#
#   scripts/test-zshub-proto.sh
#
# A : compilation sans avertissement (-Wall -Wextra -Werror), puis les essais
#     de zshub-proto-test.c (TL, RPC, SSP, trames, fichier du correctif).
# B : si le correctif du hub est là (ZT_HUB_PATCH, défaut
#     ~/src/capteurs-05/firmware/brcm/bcm4775-shub.patch, hors dépôt), son
#     en-tête et ses 486 enregistrements, lus comme le pilote les lira.
# C : la couche ne dépend de rien du noyau hors <linux/types.h> et
#     <linux/string.h> (elle se compile pareil des deux côtés).
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
H="$SRC/kernel/beyond1lte/hub"
P=${ZT_HUB_PATCH:-$HOME/src/capteurs-05/firmware/brcm/bcm4775-shub.patch}
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }

# A
if gcc -std=gnu11 -O2 -Wall -Wextra -Werror -o "$T/t" "$H/zshub-proto.c" "$H/test/zshub-proto-test.c" -lm 2> "$T/cc.log"; then
	OK "A0 compilation (-Wall -Wextra -Werror)"
else
	KO "A0 compilation"; sed 's/^/    /' "$T/cc.log"; echo "$ok OK, $ko KO"; exit 1
fi
if [ -f "$P" ]; then "$T/t" "$P" > "$T/out"; else "$T/t" > "$T/out"; fi
while read -r r name; do
	case $r in OK) OK "A $name";; KO) KO "A $name";; esac
done < "$T/out"
# B
if [ -f "$P" ]; then
	grep -q '^OK patch-file-486-records$' "$T/out" && OK "B correctif lu (486 enregistrements)" || KO "B correctif"
else
	echo "--  B correctif absent ($P) : non essayé"
fi
# D : faux hub (test/zshub-fakehub.c) derrière zshub-boot.c, horloge virtuelle
if gcc -std=gnu11 -O2 -Wall -Wextra -Werror -o "$T/f" "$H/zshub-proto.c" "$H/zshub-boot.c" "$H/test/zshub-fakehub.c" 2> "$T/cc2.log"; then
	OK "D0 compilation du faux hub"
	for arg in "" "$P"; do
		[ -n "$arg" ] && [ ! -f "$arg" ] && continue
		quoi=${arg:+vrai correctif}; quoi=${quoi:-correctif synthétique}
		"$T/f" $arg > "$T/fout"
		while read -r r name; do
			case $r in OK) OK "D ($quoi) $name";; KO) KO "D ($quoi) $name";; esac
		done < "$T/fout"
	done
else
	KO "D0 compilation du faux hub"; sed 's/^/    /' "$T/cc2.log"
fi
# C
inc=$(grep -h '^#include' "$H/zshub-proto.c" "$H/zshub-proto.h" | sort -u | paste -sd' ')
[ "$inc" = '#include "zshub-proto.h" #include <linux/string.h> #include <linux/types.h> #include <stdbool.h> #include <stddef.h> #include <stdint.h> #include <string.h>' ] &&
	OK "C inclusions limitées" || KO "C inclusions : $inc"

echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]

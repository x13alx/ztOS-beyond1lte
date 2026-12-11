#!/bin/bash
# test-zrecovery-b1lte : zrecovery, le programme d'écran de la recovery de ztOS,
# en variante « image », sur le PC (gcc du PC, pas de téléphone, pas de qemu).
# Écrit pour ztOS beyond1lte, 2026-12-11 (docs/recovery/plan-de-construction.md,
# marches 1 et 2).
#
#   scripts/test-zrecovery-b1lte.sh                 les contrôles (quelques secondes)
#   scripts/test-zrecovery-b1lte.sh --images DIR    en plus, les 36 écrans en PNG dans DIR
#                                                   (780 x 1688, ceux de la documentation)
#
# Contrôles :
#   - textes.json complet dans les six langues, tout texte du programme présent,
#     aucun texte inutilisé (mktextes.py) ; trois fautes semées sont refusées ;
#   - compilation sans avertissement ;
#   - scénario de navigation : tactile, touches, mot de confirmation, clavier de
#     chaque langue (zrecovery-image scenario) ;
#   - les 36 écrans se dessinent à la taille du téléphone (1440 x 3040).
# Sortie : lignes « OK » / « KO », puis ZRECOVERY_OK ou ZRECOVERY_KO (code 1).
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
R=$SRC/kernel/beyond1lte/recovery
IMAGES=
case ${1:-} in
"") ;;
--images) IMAGES=${2:?--images DIR}; [ $# = 2 ] || { echo "usage : $0 [--images DIR]" >&2; exit 2; } ;;
*) echo "usage : $0 [--images DIR]" >&2; exit 2 ;;
esac
T=$(mktemp -d "${TMPDIR:-/tmp}/zrecovery.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
ko=0
ok() { echo "OK $*"; }
bad() { echo "KO $*"; ko=1; }

# 1. textes
if python3 -I "$R/mktextes.py" "$R/textes.json" "$T/s.c" "$R/zr-ui.c" "$R/zr-image.c" > "$T/textes.log" 2>&1; then
	ok "textes : $(tail -n 1 "$T/textes.log")"
else
	bad "textes : $(head -n 3 "$T/textes.log")"
fi
semer() { # NOM SCRIPT-PYTHON : une faute dans une copie de textes.json doit être refusée
	python3 -I -c "
import json,sys
d=json.load(open(sys.argv[1],encoding='utf-8'))
$2
json.dump(d,open(sys.argv[2],'w',encoding='utf-8'),ensure_ascii=False)" "$R/textes.json" "$T/faute.json"
	if python3 -I "$R/mktextes.py" "$T/faute.json" "$T/f.c" "$R/zr-ui.c" "$R/zr-image.c" > "$T/faute.log" 2>&1; then
		bad "faute semée acceptée : $1"
	else
		ok "faute semée refusée : $1"
	fi
}
semer "une langue manque pour un texte" "del d['retour']['it']"
semer "un texte du programme manque" "del d['annuler']"
semer "un texte n'est demandé nulle part" "d['texte en trop']={l:'x' for l in ('en','de','it','es','pt')}"

# 2. compilation, sans avertissement
if make -s -C "$R" B="$T/build" CFLAGS="-std=gnu11 -O2 -Wall -Wextra -Werror" > "$T/make.log" 2>&1; then
	ok "compilation sans avertissement"
else
	bad "compilation : $(grep -m 3 -E 'error|warning' "$T/make.log" || tail -n 3 "$T/make.log")"
	echo ZRECOVERY_KO; exit 1
fi

# 3. scénario
if "$T/build/zrecovery-image" scenario > "$T/scenario.log" 2>&1; then
	ok "scénario : $(grep -c '^  ok' "$T/scenario.log") étapes"
else
	bad "scénario : $(grep -m 5 FAIL "$T/scenario.log" || tail -n 2 "$T/scenario.log")"
fi

# 4. les écrans à la taille du téléphone
if "$T/build/zrecovery-image" screens "$T/tel" 1440 3040 > "$T/tel.log" 2>&1 &&
   [ "$(find "$T/tel" -name '*.ppm' -size +12000k | wc -l)" = 36 ]; then
	ok "36 écrans dessinés en 1440 x 3040"
else
	bad "écrans en 1440 x 3040 : $(tail -n 2 "$T/tel.log")"
fi

# 5. les images de la documentation
if [ -n "$IMAGES" ] && [ "$ko" = 0 ]; then
	mkdir -p "$IMAGES"
	"$T/build/zrecovery-image" screens "$IMAGES" 780 1688 > /dev/null
	python3 -I "$R/ppm2png.py" "$IMAGES"
	ok "images : $IMAGES"
fi

if [ "$ko" = 0 ]; then echo ZRECOVERY_OK; else echo ZRECOVERY_KO; exit 1; fi

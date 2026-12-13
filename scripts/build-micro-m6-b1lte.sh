#!/bin/bash
# build-micro-m6-b1lte.sh : le module du son avec la capture (M6), pour la
# séance 5, construit pour le noyau du BOOT #85 (ztOS 0.5.1) sans rien
# reconstruire du noyau. Écrit pour ztOS beyond1lte par x13alx, avec Claude
# (Anthropic), 2026-12-10, branche micro-052. WSL ; environ 1 min.
#
#   bash scripts/build-micro-m6-b1lte.sh [MODULES_85] [ARBRE] [SORTIE]
#     MODULES_85 : ~/src/ztos-051/releves/phase2d/b1lte-root-051.modules
#     ARBRE      : ~/src/b1-build/linux-7.3.7 (sortie out-b1)
#     SORTIE     : ~/essai-http/m6 (lu par prepare.sh, variable M6)
#
# 1. L'arbre est-il celui du #85 ? out-b1 a été reconstruit après lui (#89, le
#    BOOT de USERDATA, mêmes sources) : le pilote de l'IMAGE (le clone
#    ~/src/ztos-051) y est recompilé, et ses sections .text, .data et .rodata
#    doivent être identiques à celles du module du #85. Sinon : arrêt.
# 2. Le pilote de CE dépôt (kernel/beyond1lte/son, son Kbuild : abox.c,
#    zrn-cs35l41.c, zrn-cs-dsp.c), comme build-boot-b1lte.sh, dans un dossier
#    temporaire (M=) : rien n'est écrit dans l'arbre (vérifié).
#    KBUILD_MODPOST_WARN=1 : le Module.symvers de out-b1 n'a plus les exports
#    de snd (reconstruit sans le son) ; sans MODVERSIONS ni signature
#    (CONFIG_MODVERSIONS, CONFIG_MODULE_SIG coupés), cela ne change rien au
#    code ; « depends » est vide : la séance charge le module par insmod, son
#    cœur (snd, snd-pcm, i2c-algo-bit) restant chargé.
# 3. Contrôles : vermagic = kernel.release du #85, mic_mode 1 par défaut
#    (MIC_SIM), le périphérique « Microphones » présent dans le texte.
# Sortie : SORTIE/snd-zrn-abox-b1lte.ko, kernel.release, SHA256SUMS.
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
M85=${1:-$HOME/src/ztos-051/releves/phase2d/b1lte-root-051.modules}
K=${2:-$HOME/src/b1-build/linux-7.3.7}
OUT=${3:-$HOME/essai-http/m6}
IMG=${IMG:-$HOME/src/ztos-051}
O=$K/out-b1
die() { echo "build-micro-m6 : $*" >&2; exit 1; }
(cd "$M85" && sha256sum -c --quiet SHA256SUMS) || die "$M85 : SHA256SUMS faux"
[ "$(cat "$M85/kernel.build")" = 85 ] || die "$M85 n'est pas le #85"
KREL=$(cat "$M85/kernel.release")
[ "$(cat "$O/include/config/kernel.release")" = "$KREL" ] || die "$O n'est pas pour $KREL"
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
touch "$T/.stamp"
mk() { make -s -C "$K" O="$O" M="$1" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- KBUILD_MODPOST_WARN=1 -j"$(nproc)" modules 2>&1 |
	grep -v -E 'modpost: .*undefined|suppressed [0-9]+ unresolved' || true; [ -f "$1/snd-zrn-abox-b1lte.ko" ]; }
sec() { aarch64-linux-gnu-objcopy -O binary --only-section="$2" "$1" "$T/sec" && sha256sum < "$T/sec" | cut -c1-64; }

# 1. l'arbre
cp -r "$IMG/kernel/beyond1lte/son" "$T/image"
mk "$T/image" || die "le pilote de l'image ne compile pas contre $O"
for s in .text .data .rodata; do
	[ "$(sec "$T/image/snd-zrn-abox-b1lte.ko" $s)" = "$(sec "$M85/snd-zrn-abox-b1lte.ko" $s)" ] ||
		die "$s du pilote de l'image recompilé != celle du #85 : $O n'est pas l'arbre du #85"
done
echo "arbre : le pilote de l'image recompilé = le module du #85 (.text, .data, .rodata)"

# 2. le nouveau module
cp -r "$SRC/kernel/beyond1lte/son" "$T/m6"
mk "$T/m6" || die "le pilote M6 ne compile pas"
[ -z "$(find "$K" "$O" -newer "$T/.stamp" -type f 2>/dev/null | head -n 1)" ] || die "l'arbre a été modifié"
ko=$T/m6/snd-zrn-abox-b1lte.ko

# 3. contrôles
[ "$(modinfo -F vermagic "$ko" | cut -d' ' -f1)" = "$KREL" ] || die "vermagic"
modinfo -F parm "$ko" | grep '^mic_mode:.*1 simulation (default' >/dev/null || die "mic_mode"
grep -qF 'snd_pcm_new(card, "Microphones", 1, 0, 1, &cap_pcm);' "$SRC/kernel/beyond1lte/son/snd-zrn-abox-b1lte.c" || die "pas de capture dans le texte"
strings -a "$ko" | grep 'Microphones' >/dev/null || die "pas de « Microphones » dans le module"

mkdir -p "$OUT"
install -m 0644 "$ko" "$OUT/snd-zrn-abox-b1lte.ko"
echo "$KREL" > "$OUT/kernel.release"
(cd "$OUT" && sha256sum snd-zrn-abox-b1lte.ko kernel.release > SHA256SUMS)
echo "M6-OK $OUT : $(cut -c1-16 < <(sha256sum "$OUT/snd-zrn-abox-b1lte.ko")) pour $KREL (dépôt $(git -C "$SRC" rev-parse --short HEAD 2>/dev/null || echo « git illisible depuis WSL »))"

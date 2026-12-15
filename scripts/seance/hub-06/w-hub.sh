#!/bin/bash
# w-hub.sh : prépare au PC (WSL) le dossier servi par la voie W pour la
# séance du hub (scripts/seance/hub-06/hub.sh ; ztOS 0.6, ligne 9). Écrit pour
# ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12.
#
#   bash scripts/seance/hub-06/w-hub.sh [BOOT_IMG]
#
# Dans ~/essai-http (variable W_HTTP), seuls ces deux dossiers sont refaits :
#   hub/            hub.sh et SHA256SUMS
#   hub-correctif/  bcm4775-shub.patch, extrait du boot.img d'origine HWC1
#                   (défaut firmware/extrait/HWC1/img/boot.img, hors Git) par
#                   scripts/extraire-correctif-hub-boot.sh, empreinte épinglée
# Le correctif ne passe jamais par Git ni par l'image (décision de x13alx du
# 2026-12-12). Affiche l'empreinte de hub/SHA256SUMS (SUMS_PC), à comparer
# sur le téléphone. Ne lance pas le serveur (python3 -m http.server 8765
# dans W_HTTP, comme les autres parties).
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
D=${W_HTTP:-$HOME/essai-http}
SUMS_HUB=$(sed -n 's/^SUMS_HUB=\${HUB_SUMS:-\([0-9a-f]\{64\}\)}.*/\1/p' "$SRC/scripts/seance/hub-06/hub.sh")
[ -n "$SUMS_HUB" ] || { echo "w-hub : empreinte épinglée introuvable dans hub.sh" >&2; exit 1; }
[ "$#" -le 1 ] || { echo "usage : w-hub.sh [BOOT_IMG]" >&2; exit 2; }
rm -rf "${D:?}/hub" "${D:?}/hub-correctif"
mkdir -p "$D/hub" "$D/hub-correctif"
bash "$SRC/scripts/extraire-correctif-hub-boot.sh" "$@" "$D/hub-x"
mv "$D/hub-x/brcm/bcm4775-shub.patch" "$D/hub-correctif/bcm4775-shub.patch"
rm -rf "${D:?}/hub-x"
[ "$(sha256sum < "$D/hub-correctif/bcm4775-shub.patch" | cut -d' ' -f1)" = "$SUMS_HUB" ] ||
	{ echo "w-hub : empreinte du correctif autre que celle de hub.sh" >&2; exit 1; }
install -m644 "$SRC/scripts/seance/hub-06/hub.sh" "$D/hub/hub.sh"
(cd "$D/hub" && sha256sum hub.sh > SHA256SUMS)
echo "SUMS_PC=$(sha256sum < "$D/hub/SHA256SUMS" | cut -d' ' -f1)"

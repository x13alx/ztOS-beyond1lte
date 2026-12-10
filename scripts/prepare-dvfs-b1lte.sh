#!/bin/bash
# prepare-dvfs-b1lte : les fichiers de la SÉANCE DVFS (marches D3 et D4 de
# docs/procedures/procedure-dvfs.md, scripts/telephone/dvfs.sh), tirés du dépôt, pour
# être copiés par la voie W dans ~/dvfs-essai sur le téléphone. Rien n'est
# posé sur la racine : dvfs.sh lance cette copie de zgov-b1lte depuis
# ~/dvfs-essai. JAMAIS dans l'image. Écrit pour ztOS beyond1lte par x13alx,
# avec Claude (Anthropic), 2026-12-06 (branche dvfs-051).
#
#   scripts/prepare-dvfs-b1lte.sh DOSSIER
#
# Écrit dans DOSSIER (ces fichiers seulement) :
#   zgov-b1lte  overlay/usr/local/sbin/zgov-b1lte de ce commit (temps par
#               niveau, ZV_G3D) ;
#   dvfs.sh     scripts/telephone/dvfs.sh ;
#   SHA256SUMS  empreintes des deux, plus « zacpm-b1lte » : celle de
#               kernel/beyond1lte/zacpm-b1lte.sh, que /usr/bin/zacpm-b1lte
#               du téléphone doit avoir (dvfs.sh la compare ; le fichier
#               n'est pas copié : celui de l'image sert).
set -eu
REPO=$(cd "$(dirname "$0")/.." && pwd)
D=${1:?dossier de sortie}
G=$REPO/devices/samsung-beyond1lte/overlay/usr/local/sbin/zgov-b1lte
S=$REPO/scripts/telephone/dvfs.sh
Z=$REPO/kernel/beyond1lte/zacpm-b1lte.sh
for f in "$G" "$S" "$Z"; do [ -f "$f" ] || { echo "prepare-dvfs : $f introuvable" >&2; exit 1; }; done
bash -n "$G" && sh -n "$S" || { echo "prepare-dvfs : erreur de syntaxe" >&2; exit 1; }
mkdir -p "$D"
rm -f "$D/zgov-b1lte" "$D/dvfs.sh" "$D/SHA256SUMS"
install -m644 "$G" "$D/zgov-b1lte"
install -m644 "$S" "$D/dvfs.sh"
{
	(cd "$D" && sha256sum zgov-b1lte dvfs.sh)
	echo "$(sha256sum "$Z" | cut -d' ' -f1)  zacpm-b1lte"
} > "$D/SHA256SUMS"
cat "$D/SHA256SUMS"

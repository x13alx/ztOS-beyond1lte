#!/bin/bash
# etape3-fin.sh : séance de relevés 052-2, étape 3, câble rebranché (console
# série). Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic),
# 2026-12-12. Tapé ou collé en une ligne, après « sudo -v » :
#   sudo -n bash /home/metro/releve-052-2/etape3-fin.sh
# LECTURE SEULE (règle 1). Affiche les sorties des étapes 1 et 2, puis
# l'archive de /home/metro/releve-052-2/sortie en base64 avec son sha256, pour le
# journal de PuTTY. Durée : quelques secondes, plus l'affichage.
. "$(dirname "$0")/commun.sh"
{
	section "3.0 contexte"
	date '+%F %T %Z'
	echo "zbatt : online=$(cable) capacity=$(cat /run/zbatt/capacity 2>/dev/null) status=$(cat /run/zbatt/status 2>/dev/null)"
	echo "ecran=$(ecran) ($(sources_ecran))"
	section "fichiers de la séance"
	ls -la --time-style=full-iso "$S" "$S"/mesures-repos 2>&1
} 2>&1 | masque > "$S/3.0-contexte.txt"
rends

echo
echo "================ SORTIE DES ÉTAPES 2 ET 3 ================"
for f in "$S"/2*.txt "$S"/3*.txt; do [ -e "$f" ] || continue; echo; echo "################ ${f##*/}"; cat "$f"; done
A=$D/releve-052-2-sortie.tgz
tar -C "$D" --owner=0 --group=0 --numeric-owner -czf "$A" sortie
echo
echo "================ ARCHIVE (sortie complète, base64) ================"
echo "sha256 $(sha256sum "$A" | cut -d' ' -f1) octets $(stat -c %s "$A")"
echo "=== DEBUT ARCHIVE"
base64 -w 76 "$A"
echo "=== FIN ARCHIVE"
chown "${SUDO_UID:-0}:${SUDO_GID:-0}" "$A" 2>/dev/null
echo "================ FIN DE LA SÉANCE ($(date '+%T')) ================"

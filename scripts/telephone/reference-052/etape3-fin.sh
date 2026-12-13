#!/bin/bash
# etape3-fin.sh : relevé de référence, étape 3, câble rebranché (console
# série). Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic),
# 2026-12-12. Collé en une ligne, après « sudo -v » :
#   sudo -n bash /home/metro/reference-052/etape3-fin.sh
# LECTURE SEULE (règle 1). Affiche les sorties de l'étape 2, puis l'archive de
# /home/metro/reference-052/sortie en base64 avec son sha256, pour le journal
# de PuTTY. Durée : quelques secondes, plus l'affichage.
. "$(dirname "$0")/commun.sh"
contexte 2>&1 | masque > "$S/3.0-contexte.txt"
ls -la --time-style=full-iso "$S" >> "$S/3.0-contexte.txt" 2>&1
rends

echo
echo "================ SORTIE DE L'ÉTAPE 2 ================"
for f in "$S"/2*.txt "$S"/A-*.txt "$S"/B-*.txt "$S"/3*.txt; do
	[ -e "$f" ] || continue
	case $f in *-irq-*) continue ;; esac
	echo; echo "################ ${f##*/}"; cat "$f"
done
A=$D/reference-052-sortie.tgz
tar -C "$D" --owner=0 --group=0 --numeric-owner -czf "$A" sortie
echo
echo "================ ARCHIVE (sortie complète, base64) ================"
echo "sha256 $(sha256sum "$A" | cut -d' ' -f1) octets $(stat -c %s "$A")"
echo "=== DEBUT ARCHIVE"
base64 -w 76 "$A"
echo "=== FIN ARCHIVE"
chown "${SUDO_UID:-0}:${SUDO_GID:-0}" "$A" 2>/dev/null
echo "================ FIN DU RELEVÉ ($(date '+%T')) ================"

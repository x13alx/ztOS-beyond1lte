#!/bin/bash
# construire.sh : prépare le paquet et le collage de la séance de relevés 052-2.
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12.
#
#   bash scripts/telephone/seance-052-2/construire.sh SORTIE
#
# Depuis la racine du dépôt (Git Bash ou WSL). Écrit dans SORTIE (hors Git,
# par exemple releves/052-releves-2) :
#   paquet/            le contenu du paquet, tel qu'il sera sur le téléphone
#   paquet.tgz         l'archive (reproductible : ordre, dates, propriétaires fixes)
#   collage-1.txt      le bloc à coller dans la console série (dépôt + étape 1)
#   collage-2.txt      redépôt du paquet SANS relancer l'étape 1 (sortie gardée),
#                      puis l'état de l'écran selon ses quatre sources
#   collage-3.txt      la ligne de l'étape 3
#   collage-4.txt      la ligne de secours : réafficher l'archive
# Le relevé du Bluetooth est pris tel quel à un commit fixé de 052-bluetooth,
# par « git show », sans fusion, et son empreinte est vérifiée.
#
# Le collage 1 est un seul bloc « { … } » (le base64 du paquet dépasse la
# limite d'une ligne du terminal, 4 095 caractères) : le shell le lit en
# entier avant de lancer quoi que ce soit, donc rien ne reste en attente
# quand sudo s'exécute. Sans tabulation ni « ! » ; sudo en « -n » : jamais de
# demande de mot de passe (le « sudo -v » est tapé avant).
set -eu
SORTIE=${1:?usage : construire.sh SORTIE}
ICI=$(cd "$(dirname "$0")" && pwd)
BT_COMMIT=26f248c    # branche 052-bluetooth
BT_FICHIER=scripts/releve-bt-complement-b1lte.sh
BT_ATTENDU=97451b77093f800eca1089e352c71ea17dbc0da57f4cd6d741da934263076431
BT_SHA=$(git show "$BT_COMMIT:$BT_FICHIER" | sha256sum | cut -d' ' -f1)
[ "$BT_SHA" = "$BT_ATTENDU" ] || { echo "empreinte inattendue pour $BT_FICHIER : $BT_SHA" >&2; exit 1; }

P=$SORTIE/paquet
rm -rf "${P:?}"
mkdir -p "$P/tiers" "$P/garde"
cp "$ICI/commun.sh" "$ICI/etape1-cable.sh" "$ICI/repos.sh" "$ICI/etape3-fin.sh" "$ICI/s3-processus.py" "$P/"
cp "$ICI/garde/devmem" "$ICI/garde/refus" "$P/garde/"
for n in i2ctransfer i2cset i2cget modprobe insmod rmmod mount umount losetup blockdev dd btattach btmgmt; do
	cp "$ICI/garde/refus" "$P/garde/$n"
done
git show "$BT_COMMIT:$BT_FICHIER" > "$P/tiers/releve-bt-complement-b1lte.sh"
# fins de ligne Unix (au cas où Git en aurait mis d'autres sous Windows)
find "$P" -type f -exec sed -i 's/\r$//' {} +
for f in "$P"/*.sh "$P"/garde/* "$P"/tiers/*; do bash -n "$f" 2>/dev/null || sh -n "$f" || { echo "syntaxe : $f" >&2; exit 1; }; done

A=$SORTIE/paquet.tgz
tar -C "$P" --sort=name --mtime='2026-12-12 00:00:00' --owner=0 --group=0 --numeric-owner --mode='u=rwx,go=rx' -cf - . | gzip -9n > "$A"
SUM=$(sha256sum "$A" | cut -d' ' -f1)
C=$SORTIE/collage-1.txt
{
	echo '{'
	echo 'cd /home/metro && mkdir -p releve-052-2 && base64 -d > releve-052-2/paquet.tgz <<'"'"'FIN_PAQUET'"'"
	base64 -w 76 "$A"
	echo 'FIN_PAQUET'
	echo "echo '$SUM  releve-052-2/paquet.tgz' | sha256sum -c - && tar -xzf releve-052-2/paquet.tgz -C releve-052-2 && echo 'PAQUET DEPOSE ET VERIFIE' && if sudo -n true 2>/dev/null; then sudo -n bash releve-052-2/etape1-cable.sh; else echo 'sudo -n refuse (pas de sudo -v recent) : tape  sudo bash /home/metro/releve-052-2/etape1-cable.sh'; fi"
	echo '}'
} > "$C"
C2=$SORTIE/collage-2.txt
{
	echo '{'
	echo 'cd /home/metro && test -d releve-052-2/sortie && base64 -d > releve-052-2/paquet-2.tgz <<'"'"'FIN_PAQUET'"'"
	base64 -w 76 "$A"
	echo 'FIN_PAQUET'
	echo "echo '$SUM  releve-052-2/paquet-2.tgz' | sha256sum -c - && tar -xzf releve-052-2/paquet-2.tgz -C releve-052-2 && echo 'PAQUET 2 DEPOSE ET VERIFIE (etape 1 gardee)' && echo \"enabled=\$(cat /sys/class/drm/card*-DSI-*/enabled) dpms=\$(cat /sys/class/drm/card*-DSI-*/dpms) \$(grep ^screen= /run/zenergie-b1lte) bl_power=\$(cat /sys/class/backlight/*/bl_power)\""
	echo '}'
} > "$C2"
echo 'sudo -v && sudo -n bash /home/metro/releve-052-2/etape3-fin.sh' > "$SORTIE/collage-3.txt"
echo "ls -la /home/metro/releve-052-2/sortie; echo '=== DEBUT ARCHIVE'; base64 -w 76 /home/metro/releve-052-2/releve-052-2-sortie.tgz; echo '=== FIN ARCHIVE'; sha256sum /home/metro/releve-052-2/releve-052-2-sortie.tgz" > "$SORTIE/collage-4.txt"
for c in "$C" "$C2" "$SORTIE/collage-3.txt" "$SORTIE/collage-4.txt"; do
	grep -q $'\t' "$c" && { echo "tabulation dans $c" >&2; exit 1; }
	grep -q '!' "$c" && { echo "« ! » dans $c" >&2; exit 1; }
done
echo "paquet : $A ($(stat -c %s "$A") octets) sha256 $SUM"
echo "collage 1 : $C ($(wc -l < "$C") lignes, $(stat -c %s "$C") octets)"
echo "tiers : $BT_FICHIER $BT_COMMIT $BT_SHA"

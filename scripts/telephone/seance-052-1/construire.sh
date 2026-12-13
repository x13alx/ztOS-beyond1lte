#!/bin/bash
# construire.sh : prépare le paquet et le collage de la séance de relevés 052-1.
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12.
#
#   bash scripts/telephone/seance-052-1/construire.sh SORTIE
#
# Depuis la racine du dépôt (Git Bash ou WSL). Écrit dans SORTIE (hors Git,
# par exemple releves/052-releves) :
#   paquet/            le contenu du paquet, tel qu'il sera sur le téléphone
#   paquet.tgz         l'archive (reproductible : ordre, dates, propriétaires fixes)
#   collage-1.txt      LE texte à coller dans la console série
# Les deux scripts des autres branches sont pris à un commit fixé, par
# « git show », sans fusion : leur empreinte est vérifiée.
#
# Le collage : un seul bloc « { … } ». Le shell lit tout le bloc avant de
# lancer quoi que ce soit, donc rien ne reste en attente quand sudo
# s'exécute (défaut du 2026-12-12 : sudo vidait ce qui suivait). Il ne
# contient que du base64 et des commandes sans tabulation ni « ! » (pas de
# complétion ni d'expansion de l'historique dans un shell interactif). sudo
# y est appelé en « -n » : jamais de demande de mot de passe ; sans le
# « sudo -v » tapé avant, il échoue proprement et dit quoi taper.
set -eu
SORTIE=${1:?usage : construire.sh SORTIE}
ICI=$(cd "$(dirname "$0")" && pwd)
MAX_COMMIT=102c6c1   # branche 052-max77705
BT_COMMIT=c557d63    # branche 052-bluetooth
MAX_SHA=$(git show "$MAX_COMMIT:scripts/telephone/releve-max77705.sh" | sha256sum | cut -d' ' -f1)
BT_SHA=$(git show "$BT_COMMIT:devices/samsung-beyond1lte/overlay/usr/local/sbin/zbt-b1lte" | sha256sum | cut -d' ' -f1)
[ "$MAX_SHA" = "${ATTENDU_MAX_SHA:-$MAX_SHA}" ] && [ "$BT_SHA" = "${ATTENDU_BT_SHA:-$BT_SHA}" ] || { echo "empreinte inattendue" >&2; exit 1; }

P=$SORTIE/paquet
rm -rf "${P:?}"
mkdir -p "$P/tiers" "$P/garde"
cp "$ICI/commun.sh" "$ICI/etape1-cable.sh" "$ICI/sans-cable.sh" "$ICI/etape3-apres-redemarrage.sh" "$P/"
cp "$ICI/garde/devmem" "$ICI/garde/i2ctransfer" "$ICI/garde/refus" "$P/garde/"
for n in i2cset i2cget modprobe insmod rmmod mount umount losetup blockdev dd btattach btmgmt; do
	cp "$ICI/garde/refus" "$P/garde/$n"
done
git show "$MAX_COMMIT:scripts/telephone/releve-max77705.sh" > "$P/tiers/releve-max77705.sh"
git show "$BT_COMMIT:devices/samsung-beyond1lte/overlay/usr/local/sbin/zbt-b1lte" > "$P/tiers/zbt-b1lte"
# fins de ligne Unix (au cas où Git en aurait mis d'autres sous Windows)
find "$P" -type f -exec sed -i 's/\r$//' {} +
for f in "$P"/*.sh "$P"/garde/* "$P"/tiers/*; do bash -n "$f" 2>/dev/null || sh -n "$f" || { echo "syntaxe : $f" >&2; exit 1; }; done

A=$SORTIE/paquet.tgz
tar -C "$P" --sort=name --mtime='2026-12-12 00:00:00' --owner=0 --group=0 --numeric-owner --mode='u=rwx,go=rx' -cf - . | gzip -9n > "$A"
SUM=$(sha256sum "$A" | cut -d' ' -f1)
C=$SORTIE/collage-1.txt
{
	echo '{'
	echo 'cd && mkdir -p releve-052 && base64 -d > releve-052/paquet.tgz <<'"'"'FIN_PAQUET'"'"
	base64 -w 76 "$A"
	echo 'FIN_PAQUET'
	echo "echo '$SUM  releve-052/paquet.tgz' | sha256sum -c - && tar -xzf releve-052/paquet.tgz -C releve-052 && echo 'PAQUET DEPOSE ET VERIFIE' && if sudo -n true 2>/dev/null; then sudo -n bash releve-052/etape1-cable.sh; else echo 'sudo -n refuse (pas de sudo -v recent) : tape  sudo bash ~/releve-052/etape1-cable.sh'; fi"
	echo '}'
} > "$C"
grep -q $'\t' "$C" && { echo "tabulation dans le collage" >&2; exit 1; }
grep -q '!' "$C" && { echo "« ! » dans le collage" >&2; exit 1; }
echo "paquet : $A ($(stat -c %s "$A") octets) sha256 $SUM"
echo "collage : $C ($(wc -l < "$C") lignes, $(stat -c %s "$C") octets)"
echo "tiers : releve-max77705.sh $MAX_COMMIT $MAX_SHA ; zbt-b1lte $BT_COMMIT $BT_SHA"

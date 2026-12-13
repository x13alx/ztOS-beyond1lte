#!/bin/bash
# construire-parties.sh : assemble les parties « micro » et « modem » de la
# séance groupée de la 0.5.2, pour le paquet de cette séance. Écrit pour ztOS
# beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12, branche
# 052-micro-modem-seances. Marche à suivre :
# docs/seances/parties-052-micro-modem.md.
#
#   bash scripts/telephone/parties-052/construire-parties.sh DOSSIER
#
# Depuis la racine du dépôt (Git Bash ou WSL). DOSSIER (vidé puis rempli)
# devient, tel quel, un sous-dossier du paquet de la séance groupée (par
# exemple paquet/parties-052) ; sur le téléphone, les parties se lancent
# depuis lui (sudo bash DOSSIER/micro/micro.sh gain, …).
# Ni zmodemd ni le module du modem ne sont dans le paquet : la partie modem
# se sert de ceux de l'image de la 0.5.2 (cb3faef : /usr/local/lib/zmodemd,
# zmodemd-b1lte, zmodemd-b1lte@.service, le module de MODEM=1).
#
# Écrit : DOSSIER/{commun-parties.sh, masque.sed, garde/, micro/, modem/,
# VERSION-PARTIES, SHA256SUMS}. Fins de ligne Unix ; syntaxe contrôlée.
set -eu
DOSSIER=${1:?usage : construire-parties.sh DOSSIER}
ICI=$(cd "$(dirname "$0")" && pwd)
RACINE=$(cd "$ICI/../../.." && pwd)

rm -rf "${DOSSIER:?}"
mkdir -p "$DOSSIER/garde" "$DOSSIER/micro" "$DOSSIER/modem"
cp "$ICI/commun-parties.sh" "$ICI/masque.sed" "$DOSSIER/"
cp "$ICI/garde/mount" "$ICI/garde/umount" "$ICI/garde/refus" "$DOSSIER/garde/"
for n in i2ctransfer i2cset i2cget dd losetup modprobe rmmod insmod blockdev btattach btmgmt fastboot zflash zdata; do
	cp "$ICI/garde/refus" "$DOSSIER/garde/$n"
done
cp "$ICI/micro/micro.sh" "$ICI/micro/niveaux.py" "$DOSSIER/micro/"
cp "$ICI/modem/modem.sh" "$DOSSIER/modem/"
chmod 0755 "$DOSSIER"/garde/* "$DOSSIER"/micro/*.sh "$DOSSIER"/modem/*.sh
find "$DOSSIER" -type f -exec sed -i 's/\r$//' {} +
for f in "$DOSSIER"/*.sh "$DOSSIER"/micro/*.sh "$DOSSIER"/modem/*.sh "$DOSSIER"/garde/*; do
	bash -n "$f" || { echo "syntaxe : $f" >&2; exit 1; }
done
if command -v python3 > /dev/null; then
	python3 -I -c 'import ast, sys; ast.parse(open(sys.argv[1]).read())' "$DOSSIER/micro/niveaux.py" ||
		{ echo "syntaxe : niveaux.py" >&2; exit 1; }
fi
src=$(cd "$RACINE" && git log -1 --format=%h -- scripts/telephone/parties-052 2>/dev/null) || src=
echo "parties-052 (micro, modem), source ${src:-inconnu} ; zmodemd et module : ceux de l'image" > "$DOSSIER/VERSION-PARTIES"
(cd "$DOSSIER" && find . -type f ! -name SHA256SUMS -printf '%P\n' | LC_ALL=C sort | xargs sha256sum > SHA256SUMS)
echo "parties : $DOSSIER ($(find "$DOSSIER" -type f | wc -l) fichiers) ; $(cat "$DOSSIER/VERSION-PARTIES")"

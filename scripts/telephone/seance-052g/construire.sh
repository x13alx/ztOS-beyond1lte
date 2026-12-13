#!/bin/bash
# construire.sh : prépare le paquet et les envois de la séance groupée de la
# 0.5.2 (docs/procedures/seance-052-groupee.md). Écrit pour ztOS beyond1lte par
# x13alx, avec Claude (Anthropic), 2026-12-12.
#
#   bash scripts/telephone/seance-052g/construire.sh SORTIE
#
# Depuis la racine du dépôt (WSL). Écrit dans SORTIE (hors Git, par exemple
# releves/seance-052g) :
#   paquet/          le contenu du paquet, tel qu'il sera sur le téléphone
#   paquet.tgz       l'archive (reproductible : ordre, dates, propriétaires fixes)
#   depot.txt        le bloc qui dépose le paquet dans /home/metro/seance-052g
#                    (écriture W0, dans les données) ; la sortie déjà là est gardée
#   archive.txt      la ligne qui affiche la sortie de la séance en base64
#                    (archive faite dans /tmp, en mémoire, puis effacée)
#   SHA256SUMS       empreintes des trois fichiers ci-dessus
# Pris tels quels dans le dépôt : scripts/telephone/releve-max77705.sh et
# devices/samsung-beyond1lte/overlay/usr/local/sbin/zbt-b1lte (dans tiers/) ;
# parties-052/ : construit par scripts/telephone/parties-052/construire-parties.sh
# (shell 11), lancé par les parties micro-* et modem-* (p052 de commun.sh).
set -eu
SORTIE=${1:?usage : construire.sh SORTIE}
ICI=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$ICI/../../.." && pwd)
P=$SORTIE/paquet
mkdir -p "$SORTIE"
rm -rf "${P:?}"
mkdir -p "$P/parties" "$P/garde" "$P/tiers"
cp "$ICI/commun.sh" "$ICI/run.sh" "$ICI/vibreur.py" "$P/"
cp "$ICI"/parties/*.sh "$P/parties/"
cp "$ICI/garde/devmem" "$ICI/garde/i2ctransfer" "$P/garde/"
for n in i2cset i2cget modprobe insmod rmmod mount umount losetup blockdev dd btattach; do
	cp "$ICI/garde/refus" "$P/garde/$n"
done
cp "$REPO/scripts/telephone/releve-max77705.sh" "$P/tiers/"
cp "$REPO/devices/samsung-beyond1lte/overlay/usr/local/sbin/zbt-b1lte" "$P/tiers/"
# parties micro et modem du shell 11, telles quelles, par leur propre construction
bash "$REPO/scripts/telephone/parties-052/construire-parties.sh" "$P/parties-052" > /dev/null
find "$P" -type f -exec sed -i 's/\r$//' {} +
for f in "$P"/*.sh "$P"/parties/*.sh "$P"/garde/* "$P"/tiers/*; do
	bash -n "$f" 2>/dev/null || sh -n "$f" || { echo "syntaxe : $f" >&2; exit 1; }
done
python3 -I -B -c 'import ast, sys; ast.parse(open(sys.argv[1]).read())' "$P/vibreur.py" || { echo "syntaxe : vibreur.py" >&2; exit 1; }
# aucune partie n'écrit hors des fonctions nommées : pas de > vers /etc, /usr,
# /sys, /proc ; pas de devmem à trois arguments ; pas de i2cset
if grep -nE '>[[:space:]]*"?(/etc|/usr|/sys|/proc|\$SYSF|\$PROCF|\$USRF|\$ETCF)' "$P"/parties/*.sh; then echo "écriture interdite dans une partie" >&2; exit 1; fi
if grep -nE 'devmem [^ ]+ 32 +(0x|[0-9]+ |[0-9]+$)|i2cset|rm -rf' "$P"/parties/*.sh "$P"/commun.sh | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#'; then echo "commande interdite dans une partie" >&2; exit 1; fi

A=$SORTIE/paquet.tgz
tar -C "$P" --sort=name --mtime='2026-12-12 00:00:00' --owner=0 --group=0 --numeric-owner --mode='u=rwX,go=rX' -cf - . | gzip -9n > "$A"
SUM=$(sha256sum "$A" | cut -d' ' -f1)
C=$SORTIE/depot.txt
{
	echo '{'
	echo 'cd /home/metro && mkdir -p seance-052g && base64 -d > seance-052g/paquet.tgz <<'"'"'FIN_PAQUET'"'"
	base64 -w 76 "$A"
	echo 'FIN_PAQUET'
	echo "echo '$SUM  seance-052g/paquet.tgz' | sha256sum -c - && rm -rf seance-052g/parties seance-052g/garde seance-052g/tiers seance-052g/parties-052 && tar -xzf seance-052g/paquet.tgz -C seance-052g && echo 'PAQUET $SUM DEPOSE ET VERIFIE'"
	echo '}'
} > "$C"
echo 'A=$(mktemp /tmp/s52g.XXXXXX) && tar -C /home/metro/seance-052g --owner=0 --group=0 --numeric-owner -czf "$A" sortie && echo "sha256 $(sha256sum < "$A" | cut -d" " -f1) octets $(stat -c %s "$A")" && echo "=== DEBUT ARCHIVE" && base64 -w 76 "$A" && echo "=== FIN ARCHIVE"; rm -f "$A"' > "$SORTIE/archive.txt"
for c in "$C" "$SORTIE/archive.txt"; do
	grep -q $'\t' "$c" && { echo "tabulation dans $c" >&2; exit 1; }
	grep -q '!' "$c" && { echo "« ! » dans $c" >&2; exit 1; }
done
( cd "$SORTIE" && sha256sum paquet.tgz depot.txt archive.txt > SHA256SUMS )
echo "PAQUET_OK paquet.tgz $(stat -c %s "$A") octets sha256 $SUM ; depot.txt $(wc -l < "$C") lignes"

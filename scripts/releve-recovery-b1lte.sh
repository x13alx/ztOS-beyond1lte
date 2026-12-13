#!/bin/bash
# Relevé d'une installation faite par la recovery de ztOS, AVANT de redémarrer
# (les journaux de la recovery sont en mémoire, dans /run : ils disparaissent
# au redémarrage). Écrit pour ztOS beyond1lte, 2026-12-12
# (docs/recovery/plan-de-construction.md, section 15). Tourne dans WSL.
#
#   bash scripts/releve-recovery-b1lte.sh [IMAGE.erofs]
#
# LECTURE SEULE sur le téléphone : passe par le shell de secours (telnet sur
# l'USB, 172.16.42.1) et n'y lance que des lectures :
#   - les journaux de /run (zufs, zflash, zdata, crochets, zrecovery) ;
#   - « zufs list » (chaque partition et son verrou) et « zdata etat » ;
#   - les lignes du noyau qui parlent du stockage ou d'une erreur ;
#   - si IMAGE est donnée : l'empreinte SHA-256 des premiers octets de la
#     partition system (cherchée par son nom, taille vérifiée), sur la longueur
#     de l'image, comparée à celle de l'image sur le PC. C'est un contrôle
#     indépendant de ceux de zflash : toute l'image, en une fois.
# Aucun verrou n'est changé, rien n'est monté, rien n'est écrit.
#
# Le relevé brut va dans releves/installation/ (ignoré par Git, règle 3) ; ce
# qui s'affiche est masqué : suites de 15 chiffres et adresses MAC.
# 2026-12-12 (relevé de la première installation) : seulement une suite d'au
# moins 15 chiffres (IMEI, IMEISV) entière, qui n'est collée ni à un chiffre ni à
# une lettre ; un morceau d'empreinte (hexadécimal) n'est plus masqué.
set -uo pipefail
masquer() {
	sed -E ':a
s/(^|[^0-9A-Za-z])[0-9]{15,}([^0-9A-Za-z]|$)/\1[masque]\2/
ta
s/([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}/[mac]/g'
}
cd "$(dirname "${BASH_SOURCE[0]}")/.."
HOST=${ZRELEVE_HOST:-172.16.42.1}
IMG=${1:-}
OUT=releves/installation
mkdir -p "$OUT"
F=$OUT/recovery-$(date +%Y%m%d-%H%M%S).txt
LEN=0 PCSHA=
if [ -n "$IMG" ]; then
	[ -f "$IMG" ] || { echo "pas d'image : $IMG" >&2; exit 2; }
	LEN=$(stat -c %s "$IMG")
	echo "empreinte de l'image sur le PC ($LEN octets)..."
	PCSHA=$(sha256sum < "$IMG" | cut -d' ' -f1)
fi

# ce que le téléphone exécute : des lectures seulement
read -r -d '' CMDS <<EOF || true
echo ==== DEBUT-RELEVE
for f in /run/zufs-recovery.log /run/zflash.journal /run/zdata.journal /run/zrecovery-travail.log /run/zrecovery.log /run/zrecovery.etape; do echo "==== \$f"; cat "\$f" 2>&1; done
echo "==== zufs list"; /bin/zufs list 2>&1
echo "==== zdata etat"; /bin/zdata etat 2>&1; echo "code \$?"
echo "==== noyau"; dmesg | grep -i -E 'zufs|zflash|zdata|I/O error|ufshcd.*(err|fail)|EXT4-fs|erofs' | tail -n 60
echo "==== system"
n=0; for u in /sys/class/block/sd*/uevent; do grep -qx PARTNAME=system "\$u" && { n=\$((n+1)); p=\$(sed -n 's/^DEVNAME=//p' "\$u"); }; done
echo "partitions system : \$n (\$p), \$(( \$(cat /sys/class/block/\$p/size) * 512 )) octets"
if [ "\$n" = 1 ] && [ "$LEN" -gt 0 ]; then echo "sha256 des $LEN premiers octets :"; head -c $LEN /dev/\$p | sha256sum; fi
echo ==== FIN-RELEVE
exit
EOF

echo "lecture sur le téléphone ($HOST)... (1 à 3 minutes si l'image est comparée)"
{ printf '%s\n' "$CMDS"; sleep 600; } | nc -w 400 "$HOST" 23 2>/dev/null | tr -d '\r' | LC_ALL=C tr -cd '\11\12\40-\176\200-\377' > "$F"
grep -q '^==== FIN-RELEVE' "$F" || { echo "RELEVE_INCOMPLET : pas de fin dans $F (telnet injoignable ?)" >&2; tail -n 5 "$F" >&2; exit 1; }

# affichage masqué, sans l'écho des commandes
sed -n '/^==== DEBUT-RELEVE/,/^==== FIN-RELEVE/p' "$F" |
	masquer
echo
echo "relevé brut : $F"
if [ -n "$PCSHA" ]; then
	TEL=$(sed -n '/^sha256 des /{n;p}' "$F" | cut -d' ' -f1)
	echo "image sur le PC      : $PCSHA"
	echo "partition system lue : ${TEL:-illisible}"
	if [ "$TEL" = "$PCSHA" ]; then echo "SYSTEME_IDENTIQUE"; else echo "SYSTEME_DIFFERENT"; exit 1; fi
fi

#!/bin/bash
# extraire-correctif-hub-boot.sh : extrait le correctif du hub de capteurs
# (BCM4775, « bcm_sensorhub_a1 ») du noyau d'origine du paquet HWC1, gardé
# hors dépôt, et le vérifie contre son empreinte épinglée. Écrit pour ztOS
# beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12 (0.6, ligne 9 ;
# docs/etudes/capteurs-06.md, 5.1 et 6.1). Décision de x13alx du 2026-12-12 : le
# correctif n'est ni dans Git ni dans l'image ; une partie de séance le pose
# une fois dans /var/lib/ztos/firmware/ du téléphone (les données).
#
#   bash scripts/extraire-correctif-hub-boot.sh [BOOT_IMG] SORTIE
#
# BOOT_IMG : défaut firmware/extrait/HWC1/img/boot.img (dépôt, ignoré par
# Git). Écrit SORTIE/brcm/bcm4775-shub.patch (le nom que zshub demande),
# d'abord en .new, vérifié, puis renommé ; rien d'autre. Sur le PC seulement
# (WSL ou Git Bash) ; rien sur le téléphone.
#
# Contrôles, chacun arrête tout (code 1, rien d'écrit) :
#  1. empreinte du boot.img = celle de HWC1 (épinglée) ;
#  2. le noyau y est en clair : les débuts de correctif
#     « <FormatVersion=0x00010003> » ; pour chacun, TAILLE octets lus et leur
#     empreinte ; EXACTEMENT un a l'empreinte épinglée (les deux autres sont
#     d'autres versions de la puce : BlobLength 423 374 et 418 740) ;
#  3. l'octet qui le suit est nul (fin de la chaîne C du noyau : rien coupé) ;
#  4. la copie écrite est relue : même empreinte.
# Les trois correctifs du noyau d'origine (relevé du 2026-12-12) : décalages
# 41 933 984 (le nôtre), 42 843 764 et 43 709 160, identiques dans
# recovery.img de HWC1 et boot.img de HXJ1.
#
# Variables d'ESSAI seulement (scripts/test-extraire-correctif-hub-boot.sh) :
# ZT_BOOT_SHA, ZT_HUB_SHA, ZT_HUB_TAILLE.
set -euo pipefail
export LC_ALL=C
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BOOT_SHA=${ZT_BOOT_SHA:-dcab06a8dab406850ae59567b0f54a3e76ab5c5dd69de5aa5c80af18e10d1e50}	# boot.img de HWC1
HUB_SHA=${ZT_HUB_SHA:-1ee83ff2209f8e545119aa3bb63953b633a3ccd8b164a370c4259d651caf2fe5}	# capteurs-hub.md 4
TAILLE=${ZT_HUB_TAILLE:-909779}
DEBUT='<FormatVersion=0x00010003>'

case $# in
1) BOOT=$SRC/firmware/extrait/HWC1/img/boot.img; SORTIE=$1 ;;
2) BOOT=$1; SORTIE=$2 ;;
*) echo "usage : extraire-correctif-hub-boot.sh [BOOT_IMG] SORTIE" >&2; exit 2 ;;
esac
non() { echo "extraire-correctif-hub-boot : REFUS : $*" >&2; exit 1; }
# morceau DECALAGE N : N octets du boot.img à partir de DECALAGE. « tail »
# reçoit SIGPIPE quand « head » a fini (pipefail l'arrêterait sans un mot) :
# ce code est ignoré, le contenu est jugé par son empreinte.
morceau() { { tail -c +$(($1 + 1)) "$BOOT" 2>/dev/null || true; } | head -c "$2"; }
[ -f "$BOOT" ] || non "$BOOT absent"
s=$(sha256sum < "$BOOT" | cut -d' ' -f1)
[ "$s" = "$BOOT_SHA" ] || non "$BOOT n'est pas le boot.img de HWC1 (empreinte $s)"

bon= nbon=0 n=0
for o in $( { grep -abo -- "$DEBUT" "$BOOT" || true; } | cut -d: -f1); do
	n=$((n + 1))
	s=$(morceau "$o" "$TAILLE" | sha256sum | cut -d' ' -f1)
	echo "début de correctif au décalage $o : $s"
	[ "$s" = "$HUB_SHA" ] && { bon=$o; nbon=$((nbon + 1)); }
done
[ "$n" -gt 0 ] || non "aucun correctif dans $BOOT (noyau compressé ?)"
[ "$nbon" = 1 ] || non "$nbon correctif(s) à l'empreinte épinglée sur $n (il en faut exactement un)"
z=$(morceau $((bon + TAILLE)) 1 | od -An -tx1 | tr -d ' ')
[ "$z" = 00 ] || non "l'octet après le correctif n'est pas nul ($z) : chaîne coupée ?"

mkdir -p "$SORTIE/brcm"
F=$SORTIE/brcm/bcm4775-shub.patch
morceau "$bon" "$TAILLE" > "$F.new"
s=$(sha256sum < "$F.new" | cut -d' ' -f1)
if [ "$s" != "$HUB_SHA" ] || [ "$(wc -c < "$F.new")" != "$TAILLE" ]; then
	rm -f "$F.new"; non "copie relue différente ($s)"
fi
chmod 644 "$F.new"
mv -f "$F.new" "$F"
echo "correctif : $F, $TAILLE octets, décalage $bon, SHA-256 $HUB_SHA"

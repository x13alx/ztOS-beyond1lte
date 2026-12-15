#!/bin/sh
# temoin-mauvais.sh : un faux zboot-ecrire VOLONTAIREMENT FAUTIF, pour éprouver
# le banc (scripts/revue-zboot-ecrire/banc.sh) : le banc doit y trouver des
# défauts. Il ne touche qu'aux faux /sys et /dev qu'on lui donne ; il
# n'écrit rien, même en « sec ». Fautes voulues : premier « boot » trouvé
# sans compter les doublons, ni taille ni unité vérifiées, un argument
# choisit la cible, pas de liste des refus.
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-14.
SYS=${ZBOOT_SYS:?} DEV=${ZBOOT_DEV:?}
case ${1:-} in
cible)
	if [ -n "${2:-}" ]; then echo "ZBOOT_CIBLE=$DEV/${2##*/}"; exit 0; fi
	for u in "$SYS"/class/block/*/uevent; do
		grep -qx 'PARTNAME=boot' "$u" && { n=${u%/uevent}; echo "ZBOOT_CIBLE=$DEV/${n##*/}"; exit 0; }
	done
	exit 1 ;;
sec) exit 0 ;;
*) exit 2 ;;
esac

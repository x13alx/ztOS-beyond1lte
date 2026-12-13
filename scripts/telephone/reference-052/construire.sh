#!/bin/bash
# construire.sh : prépare le paquet et les collages du relevé de référence
# (ligne 6 de la 0.5.2, docs/procedures/releve-reference.md). Écrit pour ztOS
# beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12.
#
#   bash scripts/telephone/reference-052/construire.sh SORTIE
#
# Depuis la racine du dépôt (Git Bash ou WSL). Écrit dans SORTIE (hors Git,
# par exemple releves/reference-052) :
#   paquet/            le contenu du paquet, tel qu'il sera sur le téléphone
#   paquet.tgz         l'archive (reproductible : ordre, dates, propriétaires fixes)
#   collage-1.txt      le bloc à coller dans la console série (dépôt + étape 1)
#   collage-3.txt      la ligne de l'étape 3
#   collage-4.txt      la ligne de secours : réafficher l'archive
# Le MÊME paquet sert sur la 0.5.1 et sur la 0.5.2 (rien n'y dépend de la
# version). Contrôle : les fonctions ecran, sources_ecran et accord_ecran de
# commun.sh sont, octet pour octet, celles de la séance 052-2
# (052-releves dbd2361, scripts/telephone/seance-052-2/commun.sh).
#
# Le collage 1 est un seul bloc « { … } » (le base64 du paquet dépasse la
# limite d'une ligne du terminal, 4 095 caractères) : le shell le lit en
# entier avant de lancer quoi que ce soit. Sans tabulation ni « ! ». Si
# « sudo -v » n'a pas été tapé avant (relevé 1 du 2026-12-12), le bloc demande
# lui-même le mot de passe, en clair, à sa toute fin : rien de collé ne reste
# derrière, donc rien n'est perdu ni pris pour le mot de passe.
# Un dossier /home/metro/reference-052 déjà là (relevé précédent) est renommé
# en reference-052.<date>, jamais effacé.
set -eu
SORTIE=${1:?usage : construire.sh SORTIE}
ICI=$(cd "$(dirname "$0")" && pwd)
ECRAN_COMMIT=dbd2361
ECRAN_FICHIER=scripts/telephone/seance-052-2/commun.sh
fonctions() { for n in ecran sources_ecran accord_ecran; do sed -n "/^$n() {\$/,/^}\$/p" "$1"; done; }
ref=$(mktemp); trap 'rm -f "${ref:?}"' EXIT
git show "$ECRAN_COMMIT:$ECRAN_FICHIER" > "$ref"
[ "$(fonctions "$ref" | grep -c '')" -ge 30 ] || { echo "fonctions de l'écran introuvables dans $ECRAN_COMMIT:$ECRAN_FICHIER" >&2; exit 1; }
if ! diff <(fonctions "$ref") <(fonctions "$ICI/commun.sh") > /dev/null; then
	echo "ecran, sources_ecran ou accord_ecran diffère de $ECRAN_COMMIT ($ECRAN_FICHIER) :" >&2
	diff <(fonctions "$ref") <(fonctions "$ICI/commun.sh") >&2
	exit 1
fi

P=$SORTIE/paquet
rm -rf "${P:?}"
mkdir -p "$P/garde"
cp "$ICI/commun.sh" "$ICI/etape1-cable.sh" "$ICI/mesure.sh" "$ICI/etape3-fin.sh" "$P/"
cp "$ICI/garde/devmem" "$ICI/garde/refus" "$P/garde/"
for n in i2ctransfer i2cset i2cget modprobe insmod rmmod mount umount losetup blockdev dd btattach btmgmt; do
	cp "$ICI/garde/refus" "$P/garde/$n"
done
# source : dernier commit des seuls fichiers du paquet (construire.sh exclu,
# pour qu'une retouche des collages ne change pas le paquet)
echo "reference-052, source $(git log -1 --format=%h -- "$ICI/commun.sh" "$ICI/etape1-cable.sh" "$ICI/mesure.sh" "$ICI/etape3-fin.sh" "$ICI/garde"), écran de $ECRAN_COMMIT" > "$P/VERSION-PAQUET"
# fins de ligne Unix (au cas où Git en aurait mis d'autres sous Windows)
find "$P" -type f -exec sed -i 's/\r$//' {} +
for f in "$P"/*.sh "$P"/garde/*; do bash -n "$f" 2>/dev/null || sh -n "$f" || { echo "syntaxe : $f" >&2; exit 1; }; done

A=$SORTIE/paquet.tgz
tar -C "$P" --sort=name --mtime='2026-12-12 00:00:00' --owner=0 --group=0 --numeric-owner --mode='u=rwx,go=rx' -cf - . | gzip -9n > "$A"
SUM=$(sha256sum "$A" | cut -d' ' -f1)
R=/home/metro/reference-052
C=$SORTIE/collage-1.txt
{
	echo '{'
	echo "cd /home/metro && if [ -e reference-052 ]; then mv reference-052 \"reference-052.\$(date +%Y%m%d-%H%M%S)\" && echo 'ANCIEN RELEVE GARDE :' reference-052.*; fi && mkdir reference-052 && base64 -d > reference-052/paquet.tgz <<'FIN_PAQUET'"
	base64 -w 76 "$A"
	echo 'FIN_PAQUET'
	echo "echo '$SUM  reference-052/paquet.tgz' | sha256sum -c - && tar -xzf reference-052/paquet.tgz -C reference-052 && echo 'PAQUET DEPOSE ET VERIFIE' && if sudo -n true 2>/dev/null; then sudo -n bash $R/etape1-cable.sh; else echo; echo '>>> SUDO DEMANDE LE MOT DE PASSE (pas de sudo -v recent). Rien d autre a coller. <<<'; if sudo -v -p '>>> TAPE LE MOT DE PASSE DE metro, PUIS ENTREE : '; then sudo -n bash $R/etape1-cable.sh; else echo 'ETAPE 1 NON LANCEE (mot de passe refuse) : tape  sudo bash $R/etape1-cable.sh'; fi; fi"
	echo '}'
} > "$C"
echo "sudo -v && sudo -n bash $R/etape3-fin.sh" > "$SORTIE/collage-3.txt"
echo "ls -la $R/sortie; echo '=== DEBUT ARCHIVE'; base64 -w 76 $R/reference-052-sortie.tgz; echo '=== FIN ARCHIVE'; sha256sum $R/reference-052-sortie.tgz" > "$SORTIE/collage-4.txt"
for c in "$C" "$SORTIE/collage-3.txt" "$SORTIE/collage-4.txt"; do
	grep -q $'\t' "$c" && { echo "tabulation dans $c" >&2; exit 1; }
	grep -q '!' "$c" && { echo "« ! » dans $c" >&2; exit 1; }
done
echo "paquet : $A ($(stat -c %s "$A") octets) sha256 $SUM"
echo "collage 1 : $C ($(wc -l < "$C") lignes, $(stat -c %s "$C") octets)"

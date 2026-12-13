#!/bin/bash
# prepare.sh : paquet et collage du relevé de la connexion série (étude
# docs/etudes/etude-connexion-serie.md). Écrit pour ztOS beyond1lte par x13alx,
# avec Claude (Anthropic), 2026-12-12, branche 052-console-connexion.
#
#   bash scripts/seance-console-connexion/prepare.sh [DOSSIER]
#
# DOSSIER : par défaut releves/052-console-connexion du dépôt principal (hors
# Git). Il reçoit paquet/ (les fichiers tels qu'ils partent), paquet.tgz
# (archive reproductible), collage.txt (LA commande à coller dans PuTTY après
# « sudo -v ») et LISEZMOI.txt. Sur le téléphone, tout va dans
# /home/metro/releve-052-cc (BASE, modifiable pour l'essai à vide).
set -euo pipefail
ICI=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PRINCIPAL=$(cd "$ICI" && cd "$(git rev-parse --git-common-dir)/.." && pwd)
OUT=${1:-$PRINCIPAL/releves/052-console-connexion}
BASE=${BASE:-/home/metro}
NOM=releve-052-cc
die() { echo "prepare : $*" >&2; exit 1; }

case $OUT in "$PRINCIPAL"/releves/*|/tmp/*|"${TMPDIR:-/tmp}"/*) ;; *) die "DOSSIER hors de releves/ : $OUT" ;; esac
bash -n "$ICI/releve-connexion.sh" || die "releve-connexion.sh : syntaxe"
for f in "$ICI"/garde/*; do sh -n "$f" || die "$f : syntaxe"; done

mkdir -p "$OUT"
P=$OUT/paquet
[ ! -e "$P" ] || rm -rf "${P:?}"
mkdir -p "$P/garde"
install -m 0755 "$ICI/releve-connexion.sh" "$P/releve-connexion.sh"
for f in "$ICI"/garde/*; do install -m 0755 "$f" "$P/garde/${f##*/}"; done
tar --sort=name --owner=0 --group=0 --numeric-owner --mtime=@0 -C "$P" -cf - . | gzip -n -9 > "$OUT/paquet.tgz"
SHA=$(sha256sum "$OUT/paquet.tgz" | cut -d' ' -f1)

{
	echo "{"
	echo "cd $BASE && mkdir -p $NOM && base64 -d > $NOM/paquet.tgz <<'FIN_PAQUET'"
	base64 -w 76 "$OUT/paquet.tgz"
	echo "FIN_PAQUET"
	echo "echo '$SHA  $NOM/paquet.tgz' | sha256sum -c - && tar -xzf $NOM/paquet.tgz -C $NOM && echo 'PAQUET DEPOSE ET VERIFIE' && if sudo -n true 2>/dev/null; then sudo -n bash $NOM/releve-connexion.sh; else echo 'sudo -n refuse (pas de sudo -v recent) : tape  sudo -v  puis  sudo -n bash $BASE/$NOM/releve-connexion.sh'; fi"
	echo "}"
} > "$OUT/collage.txt"

cat > "$OUT/LISEZMOI.txt" <<EOF
Relevé de la connexion série (052-console-connexion), lecture seule.
Préparé le $(date '+%F %T') ; paquet.tgz sha256 $SHA ($(stat -c %s "$OUT/paquet.tgz") octets).

Sur la console série (PuTTY, journal ouvert), connecté en metro :
  1. taper :  sudo -v   (mot de passe de metro)
  2. coller le contenu de collage.txt ($(wc -c < "$OUT/collage.txt") octets), en une fois.
Durée sur le téléphone : moins d'une minute, plus l'affichage (le relevé puis
l'archive en base64). Rien n'est écrit hors de $BASE/$NOM.
À la fin : la ligne « sha256 … octets … » et les lignes entre
« === DEBUT ARCHIVE » et « === FIN ARCHIVE » sont dans le journal de PuTTY.
EOF
echo "PREPARE_OK $OUT"
echo "paquet.tgz $SHA"
echo "collage.txt $(wc -c < "$OUT/collage.txt") octets"

#!/bin/bash
# test-visuels-vitrine.sh : essai rapide de scripts/visuels-vitrine.sh, sans
# compilation ni dessin (modes --liste et --a-vide) : la liste des écrans,
# l'arbre et les correctifs, et surtout les GARDES (fond d'écran, dossier de
# sortie, mots interdits). Écrit pour ztOS beyond1lte, 2026-12-14 (0.6,
# shell 2). Dans WSL : bash scripts/test-visuels-vitrine.sh. Sans root.
# Le dessin lui-même (2 min environ, racine arm64) n'est pas refait ici.
set -u
SRC=$(cd "$(dirname "$0")/.." && pwd)
V=$SRC/scripts/visuels-vitrine.sh
T=$(mktemp -d /tmp/visuels-test.XXXXXX); trap 'rm -rf "${T:?}"' EXIT
OK=0 KO=0
verifie() { if eval "$2"; then OK=$((OK + 1)); echo "OK $1"; else KO=$((KO + 1)); echo "KO $1"; fi; }
# lance VARIABLES… -- OPTIONS… : sortie dans $o, code dans $rc ; OUT hors dépôt par défaut
lance() {
	local e=(OUT="$T/out")
	while [ "$1" != -- ]; do e+=("$1"); shift; done; shift
	o=$(env "${e[@]}" bash "$V" "$@" 2>&1); rc=$?
}
printf 'fond' > "$T/montagne.jpg"; printf 'fond' > "$T/Nokia-Lumia-01.jpg"; mkdir -p "$T/Microsoft"; printf 'fond' > "$T/Microsoft/01.jpg"

verifie "syntaxe" 'bash -n "$V"'
lance -- --liste
verifie "--liste : vingt écrans (quatre du shell : verrouillage et notifications du correctif 0201, accueil, thème des Paramètres ; seize des applis), numérotés, rien d'autre" '[ "$rc" = 0 ] && [ "$(grep -c . <<<"$o")" = 20 ] && [ "$(grep -cE "^[0-9][0-9][a-z]?-[a-z-]+\.png +(shell|appli) " <<<"$o")" = 20 ] && [ "$(grep -cE " shell " <<<"$o")" = 4 ] && grep -q " settings-theme " <<<"$o" && grep -q " vitrine-lock " <<<"$o" && grep -q " vitrine-shade " <<<"$o"'
verifie "--liste : Téléphone, Messages, Contacts, Horloge, Musique, Galerie, Fichiers, Navigateur y sont" 'for p in ztphone ztmessages ztcontacts zthorloge ztmusique ztgalerie ztfiles ztnavigateur; do grep -q " $p " <<<"$o" || exit 1; done'
verifie "--liste : ni shade-notes ni un rendu brut du shell qui porte le prénom" '! grep -q "shade-notes" <<<"$o"'
lance -- --autre
verifie "option inconnue : refusée" '[ "$rc" != 0 ] && grep -q "option inconnue" <<<"$o"'
lance -- --a-vide
verifie "--a-vide : dossier personnel fabriqué, gardes passées, 20 écrans prévus" '[ "$rc" = 0 ] && grep -q "données fabriquées propres" <<<"$o" && grep -q "20 écrans prévus" <<<"$o" && [ "$(tail -n 1 <<<"$o")" = VISUELS_A_VIDE_OK ]'
verifie "--a-vide : aucune image écrite" '[ -z "$(find "$T/out" -name "*.png" 2>/dev/null)" ]'
lance LANGUE=xx -- --a-vide
verifie "langue inconnue : refusée" '[ "$rc" != 0 ] && grep -q "LANGUE" <<<"$o"'
# G3 : le fond d'écran
lance FOND="$T/Nokia-Lumia-01.jpg" FOND_LICENCE="x" -- --a-vide
verifie "G3 : fond au nom de Nokia ou Lumia refusé, même avec une licence" '[ "$rc" != 0 ] && grep -q "G3 : .*jamais un fond de Microsoft ou de Nokia" <<<"$o"'
lance FOND="$T/Microsoft/01.jpg" FOND_LICENCE="x" -- --a-vide
verifie "G3 : fond dans un dossier Microsoft refusé" '[ "$rc" != 0 ] && grep -q "G3 : .*jamais un fond" <<<"$o"'
lance FOND="$T/montagne.jpg" -- --a-vide
verifie "G3 : fond sans licence refusé" '[ "$rc" != 0 ] && grep -q "G3 : FOND demande FOND_LICENCE" <<<"$o"'
lance FOND="$T/absent.jpg" FOND_LICENCE="x" -- --a-vide
verifie "G3 : fond absent refusé" '[ "$rc" != 0 ] && grep -q "G3 : FOND .* absent ou vide" <<<"$o"'
lance FOND_LICENCE="x" -- --a-vide
verifie "G3 : licence sans fond refusée" '[ "$rc" != 0 ] && grep -q "G3 : FOND_LICENCE sans FOND" <<<"$o"'
lance FOND="$T/montagne.jpg" FOND_LICENCE="Montagne, A. Auteur, commons.wikimedia.org, CC0" -- --a-vide
verifie "G3 : fond libre avec sa licence accepté" '[ "$rc" = 0 ] && grep -q "fond : .*/montagne.jpg" <<<"$o"'
# G4 : le dossier de sortie
lance OUT="$SRC/vitrine/docs/visuels-essai" -- --a-vide
verifie "G4 : sortie dans vitrine/ refusée, et le dossier n'est pas créé" '[ "$rc" != 0 ] && grep -q "^visuels-vitrine : G4" <<<"$o" && [ ! -e "$SRC/vitrine/docs/visuels-essai" ]'
lance OUT="$SRC/docs/visuels-essai" -- --a-vide
verifie "G4 : sortie dans docs/ refusée, et le dossier n'est pas créé" '[ "$rc" != 0 ] && grep -q "^visuels-vitrine : G4" <<<"$o" && [ ! -e "$SRC/docs/visuels-essai" ]'
# G2 : les mots interdits (liste hors dépôt) ; « Farine » est dans un document fabriqué
printf '# essai\nFarine\n' > "$T/interdits.txt"
lance INTERDITS="$T/interdits.txt" -- --a-vide
verifie "G2 : un mot de la liste trouvé dans les données fabriquées arrête tout" '[ "$rc" != 0 ] && grep -q "G2 : un mot interdit est dans les données des rendus" <<<"$o"'
printf 'Bretagne\n' > "$T/interdits.txt"
lance INTERDITS="$T/interdits.txt" -- --a-vide
verifie "G2 : un mot de la liste dans un NOM de dossier fabriqué arrête tout" '[ "$rc" != 0 ] && grep -q "G2 : un mot interdit est dans un nom de fichier des rendus" <<<"$o"'
printf 'MotQuiNExistePas\n' > "$T/interdits.txt"
lance INTERDITS="$T/interdits.txt" -- --a-vide
verifie "G2 : liste lue (2 mots cherchés), rien trouvé : passe" '[ "$rc" = 0 ] && grep -q "gardes : 2 mot(s) interdit(s) cherché(s)" <<<"$o"'
# le texte : rien n'est jamais copié vers vitrine/, aucune image importée
verifie "le script ne copie rien vers vitrine/ (la pose est faite à la main, après relecture)" '! grep -nE "^[^#]*(cp|mv|install)[^#]*vitrine/" "$V"'
verifie "le script ne lit aucune capture (ni Screenshots, ni adb, ni releves/ en entrée d image)" '! grep -nE "^[^#]*(Screenshots|adb |screencap|grim)" "$V"'

echo "== $OK OK, $KO KO"
[ "$KO" = 0 ]

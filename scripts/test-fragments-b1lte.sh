#!/bin/bash
# test-fragments-b1lte : les fragments des fichiers carrefours de la 0.6
# (scripts/fragments-b1lte.sh : paquets.d/, couche.d/), les fragments réels du
# dépôt, les branchements dans build-b1lte-image.sh, layer.sh, tests-rapides.sh
# et test-ztmetro-patches.sh, et scripts/recale-correctif-ztmetro.sh sur une
# copie de la série. Sans root, sans compilation. Écrit pour ztOS beyond1lte,
# 2026-12-14 (lot O0).
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BX=${BX:-$HOME/src/omonullos-beyondx}
DEV=$SRC/devices/samsung-beyond1lte
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-fragments.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
ok=0 ko=0
attendu() {	# attendu oui|non DESCRIPTION COMMANDE…
	local a=$1 d=$2 r; shift 2
	if "$@" > /dev/null 2>&1; then r=oui; else r=non; fi
	if [ "$r" = "$a" ]; then echo "OK  $d"; ok=$((ok + 1)); else echo "KO  $d (résultat : $r, attendu $a)"; ko=$((ko + 1)); fi
}
die() { echo "arrêt : $*" >&2; exit 1; }
step() { :; }
# shellcheck source=fragments-b1lte.sh
. "$SRC/scripts/fragments-b1lte.sh"

echo "== paquets"
D=$T/dev; mkdir -p "$D/paquets.d"
printf '%s\n' '# base' 'alpha' 'beta' '' 'gamma' > "$D/packages.txt"
attendu oui "packages.txt seul : la liste, sans commentaire ni ligne vide" \
	bash -c '. "$1"; [ "$(fragments_paquets "$2")" = "alpha
beta
gamma" ]' _ "$SRC/scripts/fragments-b1lte.sh" "$D"
printf '%s\n' '# lot a' 'delta' 'beta' '-gamma' > "$D/paquets.d/a-lot.txt"
printf 'epsilon\r\n-alpha' > "$D/paquets.d/b-lot.txt"
attendu oui "ajouts, doublon ignoré, retraits, CRLF et dernière ligne sans fin" \
	bash -c '. "$1"; [ "$(fragments_paquets "$2" | tr "\n" " ")" = "beta delta epsilon " ]' _ "$SRC/scripts/fragments-b1lte.sh" "$D"
printf '%s\n' '-zeta' > "$D/paquets.d/c-lot.txt"
attendu non "retrait d'un paquet qui n'est pas dans la liste" fragments_paquets "$D"
printf '%s\n' 'bon' 'pas bon' > "$D/paquets.d/c-lot.txt"
attendu non "ligne avec une espace" fragments_paquets "$D"
printf '%s\n' 'bon; rm -rf x' > "$D/paquets.d/c-lot.txt"
attendu non "ligne avec une commande" fragments_paquets "$D"
printf '%s\n' '--noconfirm' > "$D/paquets.d/c-lot.txt"
attendu non "option de pacman à la place d'un paquet" fragments_paquets "$D"
rm "$D/paquets.d/c-lot.txt"; printf 'x\n' > "$D/paquets.d/Mon_Lot.txt"
attendu non "nom de fragment hors règle" fragments_paquets "$D"
rm "$D/paquets.d/Mon_Lot.txt"; ln -s a-lot.txt "$D/paquets.d/lien.txt"
attendu non "fragment en lien" fragments_paquets "$D"
rm "$D/paquets.d/lien.txt"
printf '%s\n' 'alpha' '-beta' > "$D/packages.txt"
attendu non "retrait écrit dans packages.txt" fragments_paquets "$D"
attendu non "packages.txt absent" fragments_paquets "$T/rien"
attendu oui "le dépôt : packages.txt et ses fragments acceptés" fragments_paquets "$DEV"
attendu oui "le dépôt : chaque paquet de packages.txt est dans la liste, ou retiré par un fragment" \
	bash -c '. "$1"; l=$(fragments_paquets "$2"); for p in $(grep -v "^#" "$2/packages.txt"); do
		grep -qx -- "$p" <<<"$l" || ls "$2"/paquets.d/*.txt >/dev/null 2>&1 || exit 1; done' _ "$SRC/scripts/fragments-b1lte.sh" "$DEV"

echo "== couche : forme d'un fragment"
C=$T/couche/couche.d; mkdir -p "$C"
bon() {	# bon FICHIER : un fragment correct du lot « mon-lot »
	cat > "$1" <<'F'
# fragment d'essai
mon_lot_aide() {
	echo aide > "$R/aide"
}
pose_mon_lot() {
	mon_lot_aide
	echo "$DEVSRC" > "$R/pose"
}
controle_mon_lot() {	# RACINE
	[ -s "$1/pose" ] && [ -s "$1/aide" ]
}
F
}
bon "$C/20-mon-lot.sh"
attendu oui "fragment correct" fragments_couche_verifier "$C/20-mon-lot.sh"
attendu oui "son nom de lot : mon_lot" test "$(fragments_couche_nom "$C/20-mon-lot.sh")" = mon_lot
cp "$C/20-mon-lot.sh" "$T/mon-lot.sh"
attendu non "nom sans numéro" fragments_couche_verifier "$T/mon-lot.sh"
piege() {	# piege DESCRIPTION SED : le fragment correct, modifié, doit être refusé
	bon "$T/20-mon-lot.sh"; sed -i "$2" "$T/20-mon-lot.sh"
	cmp -s "$C/20-mon-lot.sh" "$T/20-mon-lot.sh" && die "piège sans effet : $1"
	attendu non "$1" fragments_couche_verifier "$T/20-mon-lot.sh"
}
# shellcheck disable=SC2016
piege "code hors d'une fonction (à la fin)" '$a touch /tmp/x'
piege "code hors d'une fonction (au début)" '1i R=/'
piege "fonction au nom d'un autre lot" 's/^mon_lot_aide() {/autre_aide() {/'
piege "controle_ d'un autre nom" 's/^controle_mon_lot() {/controle_wlan() {/'
piege "pose manquante" 's/^pose_mon_lot() {/mon_lot_pose() {/'
piege "erreur de syntaxe" 's/^\techo aide.*/\tif true; then/'
piege "fin de ligne CRLF" '2s/$/\r/'
piege "mot-clé function" 's/^mon_lot_aide() {/function mon_lot_aide {/'

echo "== couche : pose et contrôle"
# poser DOSSIER_DEVSRC : dans un AUTRE bash, comme layer.sh (set -e, appel seul
# sur sa ligne). Pas un sous-shell d'ici : « attendu » lance sa commande dans
# un « if », et bash y coupe « set -e » jusque dans les sous-shells.
cat > "$T/poser.sh" <<'POSER'
set -euo pipefail
die() { echo "arrêt : $*" >&2; exit 1; }
step() { :; }
. "$1"
DEVSRC=$2 R=$3/racine
rm -rf --one-file-system "${R:?}"; mkdir -p "$R"
fragments_couche_poser "$DEVSRC" "$R"
fragments_couche_controler "$R"
echo "${FRAGMENTS_COUCHE[*]}" > "$3/poses"
POSER
poser() { bash "$T/poser.sh" "$SRC/scripts/fragments-b1lte.sh" "$1" "$T"; }
attendu oui "un fragment : posé, contrôlé" poser "$T/couche"
attendu oui "sa pose a écrit dans la racine, avec DEVSRC" grep -qx "$T/couche" "$T/racine/pose"
cat > "$C/10-premier.sh" <<'F'
pose_premier() {
	echo 1 > "$R/ordre"
}
controle_premier() {
	[ -e "$1/ordre" ]
}
F
sed -i 's|^\tmon_lot_aide$|\tmon_lot_aide; echo 2 >> "$R/ordre"|' "$C/20-mon-lot.sh"
attendu oui "deux fragments : dans l'ordre des numéros" poser "$T/couche"
attendu oui "ordre 10 puis 20" bash -c '[ "$(tr "\n" " " < "$1/racine/ordre")" = "1 2 " ] && [ "$(cat "$1/poses")" = "premier mon_lot" ]' _ "$T"
mkdir -p "$T/vide/couche.d"
attendu oui "aucun fragment : rien à faire, accepté" poser "$T/vide"
cp -r "$T/couche" "$T/c2"; sed -i 's|^\t\[ -e "$1/ordre" \]$|\tfalse|' "$T/c2/couche.d/10-premier.sh"
attendu non "contrôle qui refuse : arrêt" poser "$T/c2"
cp -r "$T/couche" "$T/c3"; sed -i 's|^\techo 1 > "$R/ordre"$|\tfalse\n\techo 1 > "$R/ordre"|' "$T/c3/couche.d/10-premier.sh"
attendu non "commande ratée au milieu d'une pose : arrêt (set -e gardé)" poser "$T/c3"
cp -r "$T/couche" "$T/c4"; cp "$T/c4/couche.d/20-mon-lot.sh" "$T/c4/couche.d/30-mon-lot.sh"
attendu non "deux fragments pour le même lot" poser "$T/c4"
cp -r "$T/couche" "$T/c5"; printf 'echo x\n' > "$T/c5/couche.d/40-mauvais.sh"
attendu non "un fragment mal formé refuse tout, avant toute pose" poser "$T/c5"
attendu non "… et rien n'a été posé" test -e "$T/racine/ordre"

echo "== le dépôt"
attendu oui "couche.d du dépôt : tous les fragments acceptés" fragments_couche_liste "$DEV"
for f in "$DEV"/couche.d/*.sh; do
	[ -e "$f" ] || continue
	n=$(fragments_couche_nom "$f")
	attendu non "fragment ${f##*/} : controle_$n n'est pas déjà dans layer.sh" grep -q "^controle_$n() {" "$DEV/layer.sh"
done
B=$SRC/scripts/build-b1lte-image.sh
attendu oui "build-b1lte-image : fragments-b1lte.sh lu, liste faite avant la construction" bash -c \
	'grep -qxF ". \"\$SRC/scripts/fragments-b1lte.sh\"" "$1" && grep -qF "PAQUETS=\$(fragments_paquets \"\$DEVSRC\") || die" "$1" &&
	 grep -qF "fragments_couche_liste \"\$DEVSRC\" > /dev/null || die" "$1"' _ "$B"
attendu oui "build-b1lte-image : pacman installe la liste des fragments" grep -qxF 'ch $P -S --needed $PAQUETS' "$B"
attendu non "build-b1lte-image : plus de lecture directe de packages.txt pour pacman" grep -qF 'grep -v '"'"'^#'"'"' "$DEVSRC/packages.txt"' "$B"
attendu oui "build-b1lte-image : contrôles des fragments relus sur l'image finie, deux fois (formes A et B)" \
	test "$(grep -c '^[[:space:]]*fragments_couche_controler "\$R"$' "$B")" = 2
attendu oui "build-b1lte-image : Angelfish et Qt refusés après pacman (shell 2, 7.3)" grep -qF 'Angelfish et Qt sont retirés depuis la 0.6' "$B"
attendu oui "layer.sh : fragments posés à la fin, appel seul sur sa ligne" bash -c \
	'[ "$(grep -v "^#" "$1" | grep -v "^$" | tail -n 1)" = "fragments_couche_poser \"\$DEVSRC\" \"\$R\"" ]' _ "$DEV/layer.sh"
attendu oui "tests-rapides : fragments tests-rapides.d lus, option --lot" bash -c \
	'grep -qF "scripts/tests-rapides.d/\${LOT:-*}.liste" "$1" && grep -qF "[ \"\$1\" = --lot ]" "$1"' _ "$SRC/scripts/tests-rapides.sh"
for f in "$SRC"/scripts/tests-rapides.d/*.liste; do
	[ -e "$f" ] || continue
	while IFS='|' read -r n s o; do
		case $n in "" | "#"*) continue ;; esac
		attendu oui "${f##*/} : $s existe" test -f "$SRC/scripts/$s"
	done < "$f"
done
attendu oui "test-ztmetro-patches : contrôles par correctif lus dans ztmetro-controles.d" \
	grep -qF '"$SRC"/scripts/ztmetro-controles.d/[0-9][0-9][0-9][0-9]-*.sh' "$SRC/scripts/test-ztmetro-patches.sh"
for c in "$SRC"/scripts/ztmetro-controles.d/[0-9]*.sh; do
	[ -e "$c" ] || continue
	attendu oui "${c##*/} : syntaxe, et correctif du même nom" bash -c 'bash -n "$1" && [ -e "$2/$(basename "$1" .sh).patch" ]' _ "$c" "$DEV/patches/ztmetro"
done

echo "== tests-rapides --lot"
attendu non "tests-rapides --lot : fragment inconnu refusé" bash "$SRC/scripts/tests-rapides.sh" --lot inconnu-xyz
attendu non "tests-rapides : option inconnue refusée" bash "$SRC/scripts/tests-rapides.sh" --tout

echo "== recalage d'un correctif"
RC=$SRC/scripts/recale-correctif-ztmetro.sh
if [ "$(git -C "$BX" rev-parse --short HEAD 2>/dev/null)" != b05e159 ]; then
	echo "AV  $BX n'est pas omonullos-beyondx b05e159 : recalage non essayé"
	echo "== $ok OK, $ko KO, 1 AV"
	[ "$ko" = 0 ]; exit
fi
PP=$T/patches; mkdir "$PP"
# les dix derniers suffisent à l'essai ? Non : la série part de b05e159, il la faut entière
cp "$DEV"/patches/ztmetro/[0-9][0-9][0-9][0-9]-*.patch "$PP/"
DER=$(ls "$PP" | tail -n 1); NUM=${DER%%-*}
attendu oui "dernier correctif ($DER) : exact, rien d'écrit" bash -c \
	'PATCHES=$1 bash "$2" "$3" | grep -qx "== EXACT"' _ "$PP" "$RC" "$NUM"
attendu oui "… et la copie n'a pas bougé" cmp -s "$PP/$DER" "$DEV/patches/ztmetro/$DER"
# une ligne de contexte du premier morceau ne correspond plus : --fuzz=0 refuse
L=$(grep -n '^@@ ' "$PP/$DER" | head -n 1 | cut -d: -f1)
sed -i "$((L + 1))s/\$/ \/* recale *\//" "$PP/$DER"
attendu non "contexte changé : la série ne passe plus avec --fuzz=0" bash -c \
	'd=$(mktemp -d "$1/x.XXXX"); git -C "$2" archive b05e159 ztmetro | tar -x -C "$d" --strip-components=1
	 for p in "$3"/*.patch; do patch -d "$d" -p1 --forward --fuzz=0 --reject-file=- -s < "$p" || exit 1; done' _ "$T" "$BX" "$PP"
cp "$PP/$DER" "$T/avant.patch"
attendu oui "recalage sans --ecrire : RECALÉ, rien d'écrit" bash -c \
	'PATCHES=$1 bash "$2" "$3" | grep -qx "== RECALÉ" && cmp -s "$1/$4" "$5"' _ "$PP" "$RC" "$NUM" "$DER" "$T/avant.patch"
attendu oui "recalage avec --ecrire : RECALÉ" bash -c 'PATCHES=$1 bash "$2" "$3" --ecrire | grep -qx "== RECALÉ"' _ "$PP" "$RC" "$NUM"
attendu oui "… le correctif écrit est redevenu exact" bash -c 'PATCHES=$1 bash "$2" "$3" | grep -qx "== EXACT"' _ "$PP" "$RC" "$NUM"
attendu oui "… son en-tête (provenance, licence) est gardé" bash -c \
	'diff <(sed -n "/^--- a\//q;p" "$1") <(sed -n "/^--- a\//q;p" "$2")' _ "$PP/$DER" "$DEV/patches/ztmetro/$DER"
attendu oui "… et ses lignes ajoutées et retirées sont celles du dépôt" bash -c \
	'diff <(grep "^[+-]" "$1") <(grep "^[+-]" "$2")' _ "$PP/$DER" "$DEV/patches/ztmetro/$DER"
# un morceau qui ne peut plus se poser : rejet, code 2, rien d'écrit
sed -i "$((L + 1)),\$s/^-\(.\)/-zzz\1/" "$PP/$DER"; cp "$PP/$DER" "$T/avant.patch"
attendu oui "contexte détruit : code 2, rien d'écrit même avec --ecrire" bash -c \
	'rc=0; PATCHES=$1 bash "$2" "$3" --ecrire >/dev/null 2>&1 || rc=$?; [ "$rc" = 2 ] && cmp -s "$1/$4" "$5"' _ "$PP" "$RC" "$NUM" "$DER" "$T/avant.patch"
attendu non "numéro sans correctif" bash -c 'PATCHES=$1 bash "$2" 9999' _ "$PP" "$RC"
attendu non "sans numéro" bash "$RC"

echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]

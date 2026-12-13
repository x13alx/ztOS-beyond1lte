#!/bin/bash
# test-interrompu-b1lte.sh : aucun script de séance ne dit CONFORME s'il n'est
# pas allé au bout. Écrit pour ztOS beyond1lte par x13alx, avec Claude
# (Anthropic), 2026-12-11, branche micro-052 (séance 6 : son-releve noté
# conforme après un Ctrl+C ; le même modèle dans dix scripts).
#
#   bash scripts/test-interrompu-b1lte.sh      (WSL, quelques secondes)
#
# Pour chaque script corrigé, une copie coupée juste après ses « trap », puis :
#   court : rien de plus (sortie avant la dernière ligne utile) → INTERROMPU
#   ctrlc : Ctrl+C, le signal au groupe du premier plan comme le Terminal
#           (script lancé par setsid) → INTERROMPU, « signal INT »
#   fini  : FINI=1 (témoin : la coupe ne fausse rien) → CONFORME (afc, pose,
#           defaire, dvfs : « ecarts : 0 » sans INTERROMPU)
# Chaque sortie finit par FIN, et le verdict de zseance la juge : interrompu,
# interrompu, conforme. Le script complet pose FINI=1 en dernière ligne utile.
# Rien de réel : un faux sudo, des dossiers temporaires.
set -u
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-interrompu.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
NOK=0 NKO=0
ok() { NOK=$((NOK + 1)); echo "OK  $*"; }
ko() { NKO=$((NKO + 1)); echo "KO  $*"; }
mkdir -p "$T/bin"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/sudo"; chmod +x "$T/bin/sudo"
export PATH=$T/bin:$PATH
eval "$(sed -n '/^partie() {/p;/^verdict() {/,/^}/p' "$SRC/scripts/seance-auto/zseance")"

# script|arguments|sortie (dans HOME)|famille (A : « == resultat » et FINI=1 ; R :
# « == resultat » et R=CONFORME, swconf.sh ; D : « ecarts » et FINI=1)
CAS='scripts/seance-materiel-05/bt.sh|horloge|bt-horloge.txt|A
scripts/seance-materiel-05/micro.sh|lire|micro-lire.txt|A
scripts/seance-materiel-05/micro-releve.sh||micro-releve.txt|A
scripts/seance-materiel-05/micro-m6.sh|essai|micro-m6.txt|A
scripts/seance-materiel-05/son-releve.sh||son-releve.txt|A
scripts/seance-repos/repos.sh|0x04|repos.txt|A
scripts/seance-materiel-05/swconf.sh|sim|swconf-sim.txt|R
scripts/telephone/afc.sh||afc.txt|D
scripts/telephone/pose-afc.sh||pose-afc.txt|D
scripts/telephone/defaire-afc.sh||defaire-afc.txt|D
scripts/telephone/dvfs.sh||dvfs.txt|D'

while IFS='|' read -r s a o f; do
	n=${s##*/}
	# le script complet : FINI=1 en dernière ligne utile (avant un « exit 0 » final)
	d=$(grep -v '^[[:space:]]*$' "$SRC/$s" | tail -n 2 | tr '\n' '|')
	case $f:$d in A:*"|FINI=1|" | D:*"|FINI=1|" | ?:"FINI=1|exit 0|" | R:*"|R=CONFORME|") ok "$n : marqueur de fin (FINI=1 ou R=CONFORME) en dernière ligne utile" ;; *) ko "$n : fin du script « $d »" ;; esac
	l=$(grep -n '^trap .*HUP' "$SRC/$s" | tail -n 1 | cut -d: -f1)
	[ -n "$l" ] || { ko "$n : pas de trap HUP"; continue; }
	for m in court ctrlc fini; do
		h=$T/$n.$m; mkdir -p "$h"
		head -n "$l" "$SRC/$s" > "$h/copie.sh"
		case $m in
		ctrlc) echo 'sleep 0.3; kill -INT 0; sleep 3' >> "$h/copie.sh" ;;
		fini) [ "$f" = R ] && echo 'R=CONFORME' >> "$h/copie.sh" || echo 'FINI=1' >> "$h/copie.sh" ;;
		esac
		# shellcheck disable=SC2086
		(cd "$h" && HOME=$h SON_TTY=/dev/null SON_INVITE=/dev/null DV_TTY=/dev/null TMPDIR=$h \
			timeout 30 setsid -w bash "$h/copie.sh" $a > "$h/terminal" 2>&1)
		sleep 0.3	# le tee (sa propre session) finit d'écrire
		r=$h/$o
		[ -s "$r" ] && [ "$(tail -n 1 "$r")" = FIN ] || { ko "$n $m : pas de FIN ($(tail -n 2 "$r" 2>/dev/null | tr '\n' '|'))"; continue; }
		v=$(verdict "$r")
		case $m:$f in
		court:*) grep -qx '== resultat : INTERROMPU' "$r" && grep -q '^interrompu : sortie avant la fin' "$r" && ! grep -q 'resultat : CONFORME' "$r" && [ "$v" = interrompu ] &&
			ok "$n court : INTERROMPU, FIN, verdict interrompu" || ko "$n court : $(tail -n 3 "$r" | tr '\n' '|') verdict $v" ;;
		ctrlc:*) grep -qx '== resultat : INTERROMPU' "$r" && grep -q 'interrompu.*signal' "$r" && ! grep -q 'resultat : CONFORME' "$r" && [ "$v" = interrompu ] &&
			ok "$n ctrlc : INTERROMPU, FIN, verdict interrompu" || ko "$n ctrlc : $(tail -n 3 "$r" | tr '\n' '|') verdict $v" ;;
		fini:A | fini:R) grep -qx '== resultat : CONFORME' "$r" && ! grep -q INTERROMPU "$r" && [ "$v" = conforme ] &&
			ok "$n fini (témoin) : CONFORME" || ko "$n fini : $(tail -n 3 "$r" | tr '\n' '|') verdict $v" ;;
		fini:D) grep -qx 'ecarts : 0' "$r" && ! grep -q INTERROMPU "$r" && [ "$v" = conforme ] &&
			ok "$n fini (témoin) : ecarts : 0, conforme" || ko "$n fini : $(tail -n 3 "$r" | tr '\n' '|') verdict $v" ;;
		esac
	done
done <<<"$CAS"

echo "== $NOK OK, $NKO KO (test-interrompu)"
[ "$NKO" = 0 ]

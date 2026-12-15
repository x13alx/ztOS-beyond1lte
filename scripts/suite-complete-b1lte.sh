#!/bin/bash
# suite-complete-b1lte : la suite complète des essais (règle 13 : une fois
# par lot, juste avant une construction d'image), dans WSL, sans root.
# Écrit pour ztOS beyond1lte, 2026-12-14 (0.6, shell 1 ; méthode de la suite
# en parallèle du 2026-12-13, journal : 20 tâches, puis les KO relancés seuls).
#
#   bash scripts/suite-complete-b1lte.sh
#
# 1. tous les scripts/test-*.sh et scripts/test-*.py, sauf ceux de SERIE,
#    en parallèle sur nproc tâches (mode complet : sans --no-render) ;
# 2. ceux de SERIE (sensibles au temps : etude-06-bancs-outils.md, D), seuls,
#    l'un après l'autre ;
# 3. chaque essai en échec relancé seul, en série : un KO qui passe seul est
#    une collision du parallèle, dite comme telle.
# Journaux : $OUT/<essai>.log (défaut releves/suite-complete). Bilan : une
# ligne par essai, puis SUITE_OK ou SUITE_KO (essais en échec même seuls).
set -u
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
OUT=${OUT:-$SRC/releves/suite-complete}
J=${J:-$(nproc)}
SERIE=" test-chg-man-b1lte.sh test-repos-b1lte.sh test-zmodemd-b1lte.sh "
# Pas lancés seuls : appelés par un autre essai (premier groupe), ou demandant
# un argument (paquet, dossier de séance, arbre du noyau) ou sudo (second)
AIDES=" test-compteur-sms.py test-micro-capture.py test-modem-b1lte.py test-notifyd-0405.sh 
 test-reveils-traces.sh test-socle-s0.sh test-verrou-loop.sh test-zsuper-b1lte.sh test-reference-052.sh 
 test-seance-052-1.sh test-seance-052-2.sh test-sim-dp-d3.sh test-sim-phy-usb.sh "
die() { echo "suite-complete: $*" >&2; exit 1; }
[ "$(id -u)" != 0 ] || die "à lancer SANS root"
mkdir -p "$OUT"
cd "$SRC/scripts" || exit 1
mapfile -t TOUS < <(ls test-*.sh test-*.py 2>/dev/null | sort)
PAR=() SER=()
GARDES=()
for t in "${TOUS[@]}"; do case $AIDES in *" $t "*|*" $t
"*|*"
$t "*) ;; *) GARDES+=("$t") ;; esac; done
TOUS=("${GARDES[@]}")
echo "== pas lancés (aides, ou avec argument ou sudo) :$AIDES"
for t in "${TOUS[@]}"; do
	case $SERIE in *" $t "*) SER+=("$t") ;; *) PAR+=("$t") ;; esac
done
lance() {	# lance ESSAI : code et durée dans $OUT/ESSAI.rc
	local t=$1 d=$SECONDS rc=0
	case $t in
	*.py) timeout 1800 python3 -I "$SRC/scripts/$t" > "$OUT/$t.log" 2>&1 || rc=$? ;;
	*) timeout 1800 bash "$SRC/scripts/$t" > "$OUT/$t.log" 2>&1 || rc=$? ;;
	esac
	echo "$rc $((SECONDS - d))" > "$OUT/$t.rc"
}
export -f lance; export SRC OUT
debut=$SECONDS
echo "== ${#PAR[@]} essais en parallèle ($J tâches), ${#SER[@]} en série ; commit $(git -C "$SRC" log --oneline -1 | cut -c1-60)"
printf '%s\n' "${PAR[@]}" | xargs -P "$J" -I{} bash -c 'lance "$1"' _ {}
for t in "${SER[@]}"; do lance "$t"; done
echo "== passe : $((SECONDS - debut)) s"
ko=()
for t in "${TOUS[@]}"; do
	read -r rc du < "$OUT/$t.rc" 2>/dev/null || { rc=? du=?; }
	der=$(tail -n 1 "$OUT/$t.log" 2>/dev/null | cut -c1-90)
	printf '%-44s code %-3s %4s s  %s\n' "$t" "$rc" "$du" "$der"
	[ "$rc" = 0 ] || ko+=("$t")
done
restent=()
if [ "${#ko[@]}" -gt 0 ]; then
	echo "== ${#ko[@]} en échec, relancés seuls, en série"
	for t in "${ko[@]}"; do
		cp "$OUT/$t.log" "$OUT/$t.parallele.log"
		lance "$t"
		read -r rc du < "$OUT/$t.rc"
		if [ "$rc" = 0 ]; then echo "   $t : OK seul ($du s) : collision du parallèle"
		else echo "   $t : KO seul aussi (code $rc, $du s) : $(grep -E '^ *KO' "$OUT/$t.log" | head -n 2 | tr '\n' ' ' | cut -c1-150)"; restent+=("$t"); fi
	done
fi
echo "== durée totale : $((SECONDS - debut)) s ; journaux : $OUT"
if [ "${#restent[@]}" = 0 ]; then echo "SUITE_OK"; else echo "SUITE_KO (${#restent[@]}) : ${restent[*]}"; exit 1; fi

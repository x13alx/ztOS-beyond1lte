#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# ztOS 0.6, shell 21, lot 6 : une seule liste de numéros d'urgence.
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
#
# Référence : NUMEROS de kernel/beyond1lte/modem/zmodemd/zims_urgence.py
# (shell 15 : zmodemd décide qu'un appel est d'urgence). Copie suivie :
# applis/commun/telephonie/zct-modem.c, entre « URGENCES : début » et
# « URGENCES : fin » (Téléphone, PIN). Cet essai casse si les deux divergent,
# numéro par numéro, et si leurs règles de lecture d'un numéro tapé (espaces
# tolérés, rien d'autre) ne donnent plus la même chose.
#
# Aucun appel, aucun modem : lecture des deux fichiers seulement.
# Usage : bash scripts/test-urgences-s21.sh   (dans WSL : python3 y est)
set -u
ICI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PY="$ICI/kernel/beyond1lte/modem/zmodemd/zims_urgence.py"
C="$ICI/applis/commun/telephonie/zct-modem.c"
ok=0
ko=0
verifie() {	# DESCRIPTION, puis vrai/faux
	if [ "$2" = vrai ]; then ok=$((ok + 1)); echo "OK $1"; else ko=$((ko + 1)); echo "KO $1"; fi
}

[ -f "$PY" ] && verifie "zims_urgence.py présent" vrai || verifie "zims_urgence.py présent ($PY)" faux
[ -f "$C" ] && verifie "zct-modem.c présent" vrai || verifie "zct-modem.c présent" faux
if ! command -v python3 >/dev/null; then
	echo "KO python3 absent (lancer dans WSL)"
	echo "== $ok OK, $((ko + 1)) KO"
	exit 1
fi

# la liste de zmodemd, lue sans exécuter le fichier (ast)
liste_py=$(python3 -I - "$PY" <<'EOF'
import ast, sys
arbre = ast.parse(open(sys.argv[1], encoding='utf-8').read())
for n in arbre.body:
    if isinstance(n, ast.Assign) and any(getattr(t, 'id', '') == 'NUMEROS' for t in n.targets):
        print('\n'.join(sorted(ast.literal_eval(n.value).keys())))
EOF
)
# la copie de zct, entre ses deux marques
liste_c=$(sed -n '/URGENCES : début/,/URGENCES : fin/p' "$C" | grep -o '"[0-9]*"' | tr -d '"' | sort)

[ -n "$liste_py" ] && verifie "NUMEROS lu dans zims_urgence.py ($(echo "$liste_py" | wc -l) numéros)" vrai || verifie "NUMEROS lu dans zims_urgence.py" faux
[ -n "$liste_c" ] && verifie "liste lue dans zct-modem.c ($(echo "$liste_c" | wc -l) numéros)" vrai || verifie "liste lue dans zct-modem.c" faux
seul_py=$(comm -23 <(echo "$liste_py") <(echo "$liste_c") | tr '\n' ' ')
seul_c=$(comm -13 <(echo "$liste_py") <(echo "$liste_c") | tr '\n' ' ')
[ -z "$seul_py" ] && verifie "aucun numéro de zmodemd absent de zct" vrai || verifie "numéros de zmodemd absents de zct : $seul_py" faux
[ -z "$seul_c" ] && verifie "aucun numéro de zct inconnu de zmodemd" vrai || verifie "numéros de zct inconnus de zmodemd : $seul_c" faux
for n in 112 15 17 18; do
	echo "$liste_py" | grep -qx "$n" && verifie "$n dans la référence" vrai || verifie "$n dans la référence" faux
done

# la même lecture d'un numéro tapé : est_urgence (zmodemd) et la règle de zct
# (zct_urgence : chiffres et espaces seulement), sur les mêmes entrées
cas=(" 112" "1 1 2" "112 " "+112" "1120" "0112" "15" "17" "911" "999" "" "11a2")
attendu_zct=(vrai vrai vrai faux faux faux vrai vrai vrai faux faux faux)
res_py=$(python3 -I - "$PY" "${cas[@]}" <<'EOF'
import sys, importlib.util
spec = importlib.util.spec_from_file_location('zims_urgence', sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
for c in sys.argv[2:]:
    print('vrai' if m.est_urgence(c) else 'faux')
EOF
)
i=0
while read -r r; do
	if [ "$r" = "${attendu_zct[$i]}" ]; then
		verifie "« ${cas[$i]} » : même réponse ($r)" vrai
	else
		verifie "« ${cas[$i]} » : zmodemd dit $r, zct dit ${attendu_zct[$i]}" faux
	fi
	i=$((i + 1))
done <<< "$res_py"
[ "$i" -eq "${#cas[@]}" ] && verifie "les ${#cas[@]} cas comparés" vrai || verifie "cas comparés : $i sur ${#cas[@]}" faux

echo "== $ok OK, $ko KO"
[ "$ko" -eq 0 ]

#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Galerie de ztOS : ses essais au banc natif (WSL), en une commande, depuis la
# racine du dépôt :  sh applis/galerie/tests/banc.sh [donnees|ecran|revue|tout]
#   donnees : tests/essai.sh (couche de données, ASan et UBSan, sans le cœur)
#   ecran   : make check-galerie par scripts/banc-natif.sh (le cœur, commun/)
#   revue   : les cas de la revue du shell 6 (applis/commun/tests/revue-s25.sh)
# Le dossier commun/test (shell 16) est laissé de côté tant qu'il ne compile
# pas : rien n'y est changé.
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
set -u
depot=$(cd "$(dirname "$0")/../../.." && pwd)
cd "$depot" || exit 2
quoi=${1:-tout}
ko=0

donnees() {
	sh applis/galerie/tests/essai.sh 2>&1 | grep -E "warning|error|FAUTE|contrôles|runtime error" || ko=1
}

ecran() {
	communs=$(cd applis && ls commun/*.c commun/*/*.c | grep -v '^commun/tests/\|^commun/test/' | tr '\n' ' ')
	scripts/banc-natif.sh applis galerie check-galerie "SRC_COMMUN=$communs" > /tmp/s25-banc-ecran.txt 2>&1
	grep -iE "error|warning: [^‘_]|^KO|REUSSI|ECHEC" /tmp/s25-banc-ecran.txt
	grep -q "REUSSI test-ecran" /tmp/s25-banc-ecran.txt || ko=1
}

revue() {
	bash applis/commun/tests/revue-s25.sh applis/galerie 2>&1 | grep -E "^(BON|DÉFAUT)|runtime error|défaut"
}

case "$quoi" in
donnees) donnees ;;
ecran) ecran ;;
revue) revue ;;
tout) donnees; ecran; revue ;;
*) echo "usage : banc.sh [donnees|ecran|revue|tout]"; exit 2 ;;
esac
exit $ko

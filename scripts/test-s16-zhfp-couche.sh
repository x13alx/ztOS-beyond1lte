#!/bin/bash
# test-s16-zhfp-couche : le fragment couche.d/62-s16-zhfp.sh (zhfp né coupé),
# sur de fausses racines et des pièges ; < 2 s, sans root. Shell 16, suite 1.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
F=$SRC/devices/samsung-beyond1lte/couche.d/62-s16-zhfp.sh
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0
attendu() {	# attendu oui|non NOM COMMANDE…
	local a=$1 n=$2 r; shift 2
	if "$@" > /dev/null 2>&1; then r=oui; else r=non; fi
	if [ "$r" = "$a" ]; then ok=$((ok+1)); echo "OK  $n"; else ko=$((ko+1)); echo "KO  $n : attendu $a"; fi
}
# shellcheck disable=SC1091
. "$SRC/scripts/fragments-b1lte.sh"
attendu oui "fragment accepté (que des fonctions, noms)" fragments_couche_verifier "$F"
# shellcheck disable=SC1090
. "$F"
racine() {	# racine DOSSIER [COMMANDE] : l'unité de applis/ posée, puis COMMANDE
	rm -rf "${1:?}"; mkdir -p "$1/usr/lib/systemd/system"
	cp "$SRC/applis/zhfp/zhfp.service" "$1/usr/lib/systemd/system/"
	[ -z "${2:-}" ] || (cd "$1" && eval "$2")
	controle_s16_zhfp "$1"
}
attendu oui "unité posée, liée nulle part : acceptée" racine "$T/r"
attendu oui "sans l'unité (applis pas encore là) : acceptée" racine "$T/r" 'rm usr/lib/systemd/system/zhfp.service'
attendu non "liée dans multi-user.target : refusée" racine "$T/r" 'mkdir -p etc/systemd/system/multi-user.target.wants && ln -s /usr/lib/systemd/system/zhfp.service etc/systemd/system/multi-user.target.wants/'
attendu non "liée par usr/lib : refusée" racine "$T/r" 'mkdir -p usr/lib/systemd/system/bluetooth.target.wants && ln -s ../zhfp.service usr/lib/systemd/system/bluetooth.target.wants/'
attendu non "sans la condition hfp.on : refusée" racine "$T/r" "sed -i '/^ConditionPathExists/d' usr/lib/systemd/system/zhfp.service"
attendu non "hfp.on dans l'image : refusée" racine "$T/r" 'mkdir -p var/lib/ztos && : > var/lib/ztos/hfp.on'
attendu non "hfp.on dans /etc/ztos : refusée" racine "$T/r" 'mkdir -p etc/ztos && : > etc/ztos/hfp.on'
attendu oui "l'unité n'a pas de [Install] (rien à activer par erreur)" bash -c '! grep -q "^\[Install\]" "$1"' _ "$SRC/applis/zhfp/zhfp.service"
attendu oui "le programme se coupe aussi seul (témoin vérifié dans zhfp.c)" grep -q 'access(opt.temoin, F_OK)' "$SRC/applis/zhfp/zhfp.c"
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]

#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-12, ztOS 0.6
#
# test-seance-mfc-m0 : essai à vide de la partie « mfc » (M0, ligne 13 de la
# 0.6) de la séance groupée de la 0.5.2. Rien sur le téléphone : devmem est
# un faux qui note chaque appel, /proc est un dossier d'essai.
#
#   bash scripts/test-seance-mfc-m0.sh [DOSSIER_SEANCE_052G]
#
# Sans argument : la partie tourne sous un commun.sh réduit (mêmes fonctions
# ok, ecart, arret, verdict, section, lit). Avec le dossier seance-052g du
# shell de la séance groupée : elle tourne par SON run.sh et SON commun.sh
# (copiés dans un dossier temporaire, « mfc » ajouté à la liste des parties),
# avec les variables d'essai SG_*.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
PARTIE=$ROOT/scripts/telephone/seance-052g/parties/mfc.sh	# insérée dans la séance groupée (052-seance-groupee) ; origine : 06-gpu-video, seance-052g-parties/mfc.sh
SG=${1:-}
ok=0 ko=0
vrai() { local nom=$1; shift; if "$@" >/dev/null 2>&1; then ok=$((ok+1)); echo "OK  $nom"; else ko=$((ko+1)); echo "KO  $nom"; fi; }
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT

# faux devmem : « ADRESSE 32 » seulement, valeurs de $T/mem, journal $T/appels
mkdir -p "$T/bin"
cat > "$T/bin/devmem" <<'F'
#!/bin/sh
echo "$*" >> "$FAUX/appels"
[ $# -eq 2 ] && [ "$2" = 32 ] || exit 1
v=$(awk -v a="$1" '$1 == a { print $2 }' "$FAUX/mem")
[ -n "$v" ] || exit 1
echo "$v"
F
chmod +x "$T/bin/devmem"

# cas NOM CONF STAT G3D CMDLINE [MODULES] : lance la partie, sortie dans $T/NOM.out
cas() {
	local nom=$1 c=$2 s=$3 g=$4 l=$5 mods=${6:-}
	local F=$T/$nom; rm -rf "$F"; mkdir -p "$F/proc/device-tree" "$F/sortie"
	: > "$F/appels"; : > "$F/mem"
	[ "$c" = - ] || echo "0x15862600 $c" >> "$F/mem"
	[ "$s" = - ] || echo "0x15862604 $s" >> "$F/mem"
	[ "$g" = - ] || echo "0x15862104 $g" >> "$F/mem"
	echo "$l" > "$F/proc/cmdline"; printf '%s' "$mods" > "$F/proc/modules"
	if [ -z "$SG" ]; then
		( export FAUX=$F PATH=$T/bin:$PATH
		  P=mfc PROCF=$F/proc S=$F/sortie N_OK=0 N_EC=0 N_AR=0
		  ok() { N_OK=$((N_OK+1)); echo "CONTROLE $P.$1 OK : $2"; }
		  ecart() { N_EC=$((N_EC+1)); echo "CONTROLE $P.$1 ECART : $2"; }
		  arret() { N_AR=$((N_AR+1)); echo "CONTROLE $P.$1 ARRET : $2"; }
		  section() { echo "######## $*"; }
		  lit() { cat "$1" 2>/dev/null | head -n 1; }
		  . "$PARTIE"
		  r=OK; [ $N_EC = 0 ] || r=ECART; [ $N_AR = 0 ] || r=ARRET
		  echo "VERDICT $P $r : $N_OK OK, $N_EC ECART, $N_AR ARRET" ) > "$F.out" 2>&1
	else
		local D=$T/sg; rm -rf "$D"; cp -r "$SG" "$D"; cp "$PARTIE" "$D/parties/mfc.sh"
		sed -i 's/^avant|systeme|/avant|mfc|systeme|/' "$D/run.sh"
		# la garde devmem de la séance appelle le faux
		( export FAUX=$F SG_CHEMIN=$T/bin:/usr/bin:/bin SG_PROC=$F/proc SG_SYS=$F/sys SG_RUN=$F/run \
			SG_ETC=$F/etc SG_VAR=$F/var SG_HOME=$F/home SG_ID=0 SG_UNAME_R=essai SG_UNAME_V='#103 essai'
		  bash "$D/run.sh" mfc ) > "$F.out" 2>&1
	fi
}
v() { grep -q "$2" "$T/$1.out"; }
pas() { ! grep -q "$2" "$T/$1.out"; }
seules_lectures() {	# aucun appel à 3 arguments, que des adresses PMU de la partie
	! grep -v '^0x158621\(04\) 32$\|^0x158626\(00\|04\) 32$' "$T/$1/appels" | grep -q .
}

vrai "partie : lecture seule (aucune « ecrit », aucun 0x188)" bash -c '! grep -qE "^[^#]*\becrit\b|0x188[0-9a-fA-F]{5}" "$1"' _ "$PARTIE"

cas eteint 0x00000000 0x00000000 0x00000001 "console=ttySAC0 pd_ignore_unused"
vrai "domaine éteint : m2 OK ÉTEINT" v eteint "mfc.m2 OK : domaine MFC ÉTEINT"
vrai "domaine éteint : verdict d'une ligne, OK" v eteint "^VERDICT mfc OK : 4 OK, 0 ECART, 0 ARRET"
vrai "domaine éteint : trois lectures du PMU seulement" seules_lectures eteint
SORTIE=$T/eteint/sortie; [ -n "$SG" ] && SORTIE=$T/sg/sortie
vrai "domaine éteint : relevé MFC_PD 0 gardé" grep -q "^MFC_PD 0 0x00000000 0x00000000$" "$SORTIE/mfc-m0.txt"

cas allume 0x00000001 0x00000001 0x00000001 "pd_ignore_unused clk_ignore_unused"
vrai "domaine allumé : m2 OK ALLUMÉ, clk_ignore_unused relevé" bash -c 'grep -q "mfc.m2 OK : domaine MFC ALLUMÉ" "$1" && grep -q "clk_ignore_unused : oui" "$1"' _ "$T/allume.out"

cas transit 0x00000001 0x00000000 0x00000001 "pd_ignore_unused"
vrai "demande et état différents : ECART" v transit "^VERDICT mfc ECART : 3 OK, 1 ECART, 0 ARRET"

cas pmu - - - "pd_ignore_unused"
vrai "PMU illisible : ARRET, pas de lecture du MFC ensuite" bash -c 'grep -q "^VERDICT mfc ARRET" "$1.out" && [ "$(wc -l < "$1/appels")" = 1 ]' _ "$T/pmu"

cas pilote 0x0 0x0 0x00000001 "quiet" "s5p_mfc 245760 0 - Live 0x0"
vrai "s5p_mfc chargé et pd_ignore_unused absent : deux ECART" v pilote "^VERDICT mfc ECART : 2 OK, 2 ECART, 0 ARRET"

cas g3d 0x0 0x0 0x00000000 "pd_ignore_unused"
vrai "G3D à 0 : ECART, la suite est faite" v g3d "^VERDICT mfc ECART : 3 OK, 1 ECART, 0 ARRET"

echo "test-seance-mfc-m0 : $ok OK, $ko KO${SG:+ (par run.sh de $SG)}"
[ $ko = 0 ]

#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-12, ztOS 0.6
#
# test-seance-cam : essai à vide (< 10 s) de la partie « cam » (ligne 12 de la
# 0.6) de la séance groupée de la 0.5.2. Rien sur le téléphone : devmem est
# un faux qui note chaque appel, /proc est un dossier d'essai.
#
#   bash scripts/test-seance-cam.sh [DOSSIER_SEANCE_052G]
#
# Sans argument : la partie tourne sous un commun.sh réduit. Avec le dossier
# seance-052g du shell de la séance groupée : par SON run.sh, SON commun.sh et
# SA garde devmem, à laquelle sont ajoutées les lignes de cam-garde.txt
# (copie dans un dossier temporaire), « cam » ajouté à la liste des parties.
# Le point central dans les deux modes : domaine ISPPRE éteint, aucun appel
# à une adresse 0x17… n'atteint devmem.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
PARTIE=$ROOT/scripts/telephone/seance-052g/parties/cam.sh	# insérée dans la séance groupée (052-seance-groupee) ; origine : 06-camera, seance-052g-parties/cam.sh
GARDE=$ROOT/scripts/telephone/seance-052g-parties/cam-garde.txt
SG=${1:-}
ok=0 ko=0
vrai() { local nom=$1; shift; if "$@" >/dev/null 2>&1; then ok=$((ok+1)); echo "OK  $nom"; else ko=$((ko+1)); echo "KO  $nom"; fi; }
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT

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

# mémoire de base : CIS_CLK3 et CIS_CLK1 à 26 MHz, I2C_CAM1 sur OSCCLK /1,
# portes ouvertes, PLL lisibles
base() {
	cat <<'M'
0x1a24101c 0x00000000
0x1a241818 0x00000000
0x1a242034 0x00300000
0x1a243014 0x00000006
0x1a241014 0x00000000
0x1a241810 0x00000000
0x1a24202c 0x00300000
0x1a24300c 0x00000006
0x10800140 0x00000000
0x10801804 0x00000000
0x1080200c 0x00300000
0x1080203c 0x00300000
0x10802040 0x00300000
0x10803018 0x00000006
0x1a240160 0x80c80302
0x1a2401a0 0x80fa0302
0x1a2410dc 0x00000000
0x1a2418cc 0x00000001
0x1a2418d4 0x00000001
0x1a2418e4 0x00000001
0x1a2410c4 0x00000000
0x1a2418b0 0x00000000
0x17000100 0x00000010
0x17001804 0x00000001
0x17003050 0x00000006
0x1700305c 0x00000006
0x17003088 0x00000006
0x17002060 0x00300000
0x17210000 0x00000005
0x17210004 0x00000000
0x17210008 0x00000000
0x1721000c 0x00000000
0x17210034 0x07000000
M
}
# cas NOM CONF STAT [LIGNES « adresse valeur » qui remplacent la base]
cas() {
	local nom=$1 c=$2 s=$3 l
	shift 3
	local F=$T/$nom; rm -rf "$F"; mkdir -p "$F/proc/device-tree" "$F/sortie"
	: > "$F/appels"
	{ [ "$c" = - ] || echo "0x15862500 $c"; [ "$s" = - ] || echo "0x15862504 $s"; base; } > "$F/mem.0"
	cp "$F/mem.0" "$F/mem"
	for l; do awk -v a="${l% *}" '$1 != a' "$F/mem" > "$F/m"; [ "${l#* }" = - ] || echo "$l" >> "$F/m"; mv "$F/m" "$F/mem"; done
	echo "console=ttySAC0" > "$F/proc/cmdline"; : > "$F/proc/modules"
	if [ -z "$SG" ]; then
		( export FAUX=$F PATH=$T/bin:$PATH
		  P=cam PROCF=$F/proc S=$F/sortie N_OK=0 N_EC=0 N_AR=0
		  ok() { N_OK=$((N_OK+1)); echo "CONTROLE $P.$1 OK : $2"; }
		  ecart() { N_EC=$((N_EC+1)); echo "CONTROLE $P.$1 ECART : $2"; }
		  arret() { N_AR=$((N_AR+1)); echo "CONTROLE $P.$1 ARRET : $2"; }
		  pasfaite() { N_EC=$((N_EC+1)); echo "CONTROLE $P.$1 ECART : PAS FAITE : $2"; }
		  section() { echo "######## $*"; }
		  lit() { cat "$1" 2>/dev/null | head -n 1; }
		  . "$PARTIE"
		  r=OK; [ $N_EC = 0 ] || r=ECART; [ $N_AR = 0 ] || r=ARRET
		  echo "VERDICT $P $r : $N_OK OK, $N_EC ECART, $N_AR ARRET" ) > "$F.out" 2>&1
		SORTIE=$F/sortie
	else
		local D=$T/sg; rm -rf "$D"; cp -r "$SG" "$D"; cp "$PARTIE" "$D/parties/cam.sh"
		sed -i 's/^avant|socle-s0|systeme|/avant|socle-s0|systeme|cam|/' "$D/run.sh"
		awk -v g="$GARDE" -v deja="$(grep -c "partie cam" "$SG/garde/devmem")" '/^\*\) refus "\$@" ;;$/ && deja == 0 { while ((getline x < g) > 0) if (x !~ /^#/) print x } { print }' \
			"$SG/garde/devmem" > "$D/garde/devmem"
		chmod +x "$D/garde/devmem"
		( export FAUX=$F SG_CHEMIN=$T/bin:/usr/bin:/bin SG_PROC=$F/proc SG_SYS=$F/sys SG_RUN=$F/run \
			SG_ETC=$F/etc SG_VAR=$F/var SG_HOME=$F/home SG_ID=0 SG_UNAME_R=essai SG_UNAME_V='#103 essai'
		  bash "$D/run.sh" cam ) > "$F.out" 2>&1
		SORTIE=$D/sortie
	fi
}
v() { grep -q "$2" "$T/$1.out"; }
aucun_17() { ! grep -q '^0x17' "$T/$1/appels"; }
seules_lectures() { ! grep -vqE '^0x[0-9a-f]{8} 32$' "$T/$1/appels"; }

vrai "partie : lecture seule (aucune « ecrit », jamais 0x1087, 0x1720, FLUSH 0x1721001x)" \
	bash -c '! grep -qE "^[^#]*(\becrit\b|0x1087[0-9a-f]{4}|0x1720[0-9a-f]{4}|0x172100(1[0-8]))" "$1"' _ "$PARTIE"
vrai "garde : adresses exactes de 0x17…, et pd_isppre relu par la garde" \
	bash -c 'grep -q "17000100|17001804|17002060|17003050|1700305c|17003088|17210000|17210004|17210008|1721000c|17210034) ;;" "$1" && grep -q "0x15862504" "$1"' _ "$GARDE"

cas eteint 0x00000000 0x00000000
vrai "domaine éteint : c1 OK ÉTEINT, c5 et c6 « domaine éteint, non lu »" bash -c \
	'grep -q "cam.c1 OK : pd_isppre ÉTEINT" "$1" && grep -q "cam.c5 OK : CMU_ISPPRE : domaine éteint, non lu" "$1" && grep -q "cam.c6 OK : SysMMU 0x17210000 : domaine éteint, non lue" "$1"' _ "$T/eteint.out"
vrai "domaine éteint : AUCUN appel à 0x17…" aucun_17 eteint
vrai "domaine éteint : verdict d'une ligne, OK, 7 contrôles" v eteint "^VERDICT cam OK : 7 OK, 0 ECART, 0 ARRET"
vrai "relevé : CAM_I2C1_HZ=26000000, CIS_CLK3_HZ=26000000, PD_ISPPRE 0" bash -c \
	'grep -qx "CAM_I2C1_HZ=26000000" "$1" && grep -qx "CIS_CLK3_HZ=26000000" "$1" && grep -qx "PD_ISPPRE 0" "$1"' _ "$SORTIE/cam-releve.txt"
vrai "seulement des lectures « ADRESSE 32 »" seules_lectures eteint

cas transit 0x00000001 0x00000000
vrai "domaine en transition : ECART, aucun appel à 0x17…" bash -c 'grep -q "cam.c1 ECART : pd_isppre en transition" "$1.out" && ! grep -q "^0x17" "$1/appels"' _ "$T/transit"

cas pmu - -
vrai "PMU illisible : ECART, aucun appel à 0x17…" bash -c 'grep -q "cam.c1 ECART : état de pd_isppre illisible" "$1.out" && ! grep -q "^0x17" "$1/appels"' _ "$T/pmu"

cas allume 0x00000001 0x00000001
vrai "domaine allumé : CMU_ISPPRE et SysMMU lus, SysMMU ACTIVE" bash -c \
	'grep -q "cam.c5 OK : CMU_ISPPRE" "$1" && grep -q "cam.c6 OK : SysMMU ACTIVE : ctrl=0x00000005" "$1"' _ "$T/allume.out"
vrai "domaine allumé : jamais FLUSH (0x17210010-18) ni base sécurisée (0x1720…)" bash -c '! grep -qE "^0x1721001[0-8]|^0x1720" "$1"' _ "$T/allume/appels"

cas porte 0x00000001 0x00000001 "0x17002060 0x00100000"
vrai "porte de la SysMMU fermée : SysMMU non lue" bash -c 'grep -q "cam.c6 OK : SysMMU : porte fermée" "$1.out" && ! grep -q "^0x172100" "$1/appels"' _ "$T/porte"

cas cis 0x0 0x0 "0x1a24101c 0x00000001"
vrai "CIS_CLK3 hors OSCCLK : ECART c2, le reste fait" v cis "^VERDICT cam ECART : 6 OK, 1 ECART, 0 ARRET"

cas ip 0x0 0x0 "0x10800140 0x00000010" "0x10801804 0x00000003"
# SHARED0 = 26 MHz x 0xc8 / (3 << 2) = 433,33 MHz ; /2 /2 /1 puis /4
vrai "I2C_CAM1 sur CLKCMU_PERIC1_IP : fréquence calculée par les PLL" grep -qx "CAM_I2C1_HZ=$(( 26000000 * 200 / (3 << 2) / 2 / 2 / 4 ))" "$SORTIE/cam-releve.txt"

cas fermee 0x0 0x0 "0x1080203c 0x00100000"
vrai "porte IPCLK de I2C_CAM1 fermée : ECART c4" v fermee "cam.c4 ECART : I2C_CAM1 : CAM_I2C1_HZ=26000000, portes : ipclk fermée"

cas cmu 0x0 0x0 "0x1a24101c -"
vrai "CMU_CMU illisible : ARRET" v cmu "^VERDICT cam ARRET"

echo "test-seance-cam : $ok OK, $ko KO${SG:+ (par run.sh de $SG)}"
[ $ko = 0 ]

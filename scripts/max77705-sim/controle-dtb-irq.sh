#!/bin/bash
# controle-dtb-irq.sh : le contrat des interruptions du cœur de la MAX77705,
# relu dans un DTB (0.6, lot L4 ; docs/versions/06-max77705-irq.md, section
# 3.2). Écrit pour ztOS beyond1lte, 2026-12-12 (branche 06-max77705-irq,
# commit a10121f, où la fonction vivait dans scripts/build-boot-b1lte.sh) ;
# mise dans ce fichier le 2026-12-14 par le shell 13 : build-boot est un
# fichier carrefour, au shell 1 seul. Ce fichier ne contient que la fonction ;
# il se lit par « . » (scripts/test-topsys-b1lte.sh, et build-boot quand le
# shell 1 câble TOPSYS=1 : fiche dans docs/versions/06-s13-pret.md).
#
# controle_dtb_irq_max77705 DTB TS : le contrat des interruptions du cœur
# (0.6, partie B, docs/versions/06-max77705-irq.md section 3.2), relu dans le
# DTB décompilé par dtc. Un consommateur d'une source du cœur est un nœud qui
# la demande par « interrupts-extended » (phandle du cœur et index), par
# « interrupt-parent = <cœur> » et « interrupts », ou, enfant du cœur sans
# interrupt-parent, par « interrupts » seul (le cœur est son contrôleur).
# Permis, et seulement eux, au plus un par index :
#   0 CHG  : ztos,max77705-chargeur-b1lte ;  1 TOP : pmic@66/topsys
#   (ztos,max77705-topsys-b1lte), exigé avec TS=1, interdit sinon ;
#   2 FG   : personne ;  3 USBC : ztos,max77705-prise-b1lte ;  4 et plus : rien.
# Sans cœur dans le DTB (MAX77705=0) : aucun consommateur possible, rien à voir.
controle_dtb_irq_max77705() {
	local b=$1 ts=$2 c=/soc@0/i2c@15d60000/pmic@66 ph l
	[ "$ts" = 0 ] || [ "$ts" = 1 ] || { echo "irq max77705 : TS=$ts (0 ou 1)" >&2; return 1; }
	ph=$(fdtget -t u "$b" $c phandle 2>/dev/null)
	if ! fdtget -p "$b" $c >/dev/null 2>&1; then
		[ "$ts" = 0 ] || { echo "irq max77705 : TOPSYS=1 sans cœur" >&2; return 1; }
		return 0
	fi
	"${DTC:-dtc}" -q -I dtb -O dts "$b" > /dev/null 2>&1 || { echo "irq max77705 : ${DTC:-dtc} ne relit pas $b" >&2; return 1; }
	l=$("${DTC:-dtc}" -q -I dtb -O dts "$b" 2>/dev/null | awk -v PH="${ph:-none}" -v CP="$c" '
		# (mawk : pas de strtonum)
		function num(x,   v, j) {
			if (x !~ /^0x/) return x + 0
			x = tolower(substr(x, 3)); v = 0
			for (j = 1; j <= length(x); j++) v = v * 16 + index("0123456789abcdef", substr(x, j, 1)) - 1
			return v
		}
		function cells(s,   a, n, j) { gsub(/[<>;,]/, " ", s); n = split(s, a, " "); for (j = 1; j <= n; j++) V[j] = a[j]; return n }
		function nom(s) { sub(/[ \t]*\{[ \t]*$/, "", s); sub(/^.*[ \t]/, "", s); return s }
		# 1er passage : phandle -> #interrupt-cells de chaque nœud
		FNR == NR {
			if ($0 ~ /\{[ \t]*$/) { d++; pc[d] = ""; ic[d] = "" }
			else if ($0 ~ /^[ \t]*};/) { if (pc[d] != "") NC[num(pc[d])] = ic[d] == "" ? -1 : num(ic[d]); d-- }
			else if ($1 == "phandle") { s = $0; sub(/.*</, "", s); sub(/>.*/, "", s); pc[d] = s }
			else if ($1 == "#interrupt-cells") { s = $0; sub(/.*</, "", s); sub(/>.*/, "", s); ic[d] = s }
			next
		}
		# 2e passage : les consommateurs (chemins complets, « / » en tête)
		/\{[ \t]*$/ { n = nom($0); dd++; P[dd] = (n == "/" ? "" : P[dd - 1] "/" n); C[dd] = ""; IP[dd] = ""; IT[dd] = ""; IE[dd] = ""; next }
		/^[ \t]*};/ {
			p = P[dd]; par = P[dd - 1]
			if (IE[dd] != "") {
				k = cells(IE[dd]); i = 1
				while (i <= k) { h = num(V[i]); nc = NC[h]; if (nc < 0) nc = 1
					if (h == PH) print p "|" C[dd] "|" num(V[i + 1])
					i += 1 + nc }
			} else if (IT[dd] != "") {
				h = IP[dd] != "" ? num(IP[dd]) : (par == CP ? PH : -1)
				if (h == PH) { k = cells(IT[dd]); for (i = 1; i <= k; i++) print p "|" C[dd] "|" num(V[i]) }
			}
			dd--; next
		}
		$1 == "compatible" { s = $0; sub(/^[^"]*"/, "", s); sub(/".*/, "", s); C[dd] = s }
		$1 == "interrupt-parent" { s = $0; sub(/.*</, "", s); sub(/>.*/, "", s); IP[dd] = s }
		$1 == "interrupts" { s = $0; sub(/^[^<]*/, "", s); IT[dd] = s }
		$1 == "interrupts-extended" { s = $0; sub(/^[^<]*/, "", s); IE[dd] = s }
	' - <("${DTC:-dtc}" -q -I dtb -O dts "$b" 2>/dev/null)) ||
		{ echo "irq max77705 : lecture des consommateurs en échec" >&2; return 1; }
	# chaque ligne : chemin|compatible|index
	local ok=1 x p cp i
	while IFS='|' read -r p cp i; do
		[ -n "$p" ] || continue
		case $i:$cp in
		0:ztos,max77705-chargeur-b1lte|3:ztos,max77705-prise-b1lte) ;;
		1:ztos,max77705-topsys-b1lte)
			[ "$p" = "$c/topsys" ] && [ "$ts" = 1 ] ||
				{ echo "irq max77705 : TOP (1) demandé par $p (TOPSYS=$ts)" >&2; ok=0; } ;;
		*) echo "irq max77705 : $p ($cp) demande la source $i du cœur : hors contrat" >&2; ok=0 ;;
		esac
	done <<<"$l"
	for x in 0 1 2 3; do
		[ "$(awk -F'|' -v x=$x '$3 == x' <<<"$l" | wc -l)" -le 1 ] || { echo "irq max77705 : source $x demandée deux fois" >&2; ok=0; }
	done
	if [ "$ts" = 1 ]; then
		[ "$(awk -F'|' '$3 == 1' <<<"$l" | wc -l)" = 1 ] || { echo "irq max77705 : TOPSYS=1 sans consommateur de TOP" >&2; ok=0; }
	fi
	[ "$ok" = 1 ]
}

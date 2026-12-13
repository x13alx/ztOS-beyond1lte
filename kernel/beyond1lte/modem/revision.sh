#!/bin/sh
# revision.sh : la révision de la carte (sys_rev du modem), lue comme le pilote
# de Samsung, en LECTURE SEULE. Écrit pour ztOS beyond1lte le 2026-12-10
# (branche modem-052 ; docs/etudes/etude-modem.md, section 18).
#
#   sudo sh revision.sh            ~/modem-revision.txt
#
# Ce que fait le pilote de Samsung (modem_ctrl_s5000ap.c, get_system_rev) :
# bit n = valeur de la n-ième broche de « gpios » du nœud mif_pdata. Chez nous
# (releves/06-live.dts, mif_pdata, l.17363) : gpg3-4, gpg3-3, gpg3-2, gpg3-1,
# gpg1-5, gpg1-4, gpg1-3, gpg1-2 (bits 0 à 7). Ce n'est PAS l'ordre de
# modem/ril/hwrev.py de beyondx (gpg3-3..0), écrit pour le S10 5G.
# Samsung met ces 8 broches en entrée SANS tirage (état initial des deux
# contrôleurs, 06-live.dts l.2425-2446 et 3658-3679 : pin-function 0, pin-pud 0).
#
# Lu ici, rien d'autre : les portes d'horloge du GPIO de PERIC0 et PERIC1
# (comme capteurs.sh), puis CON, DAT (trois fois) et PUD de gpg1 (0x104300a0)
# et de gpg3 (0x108300c0), par devmem à deux arguments. Aucune broche n'est
# demandée au noyau (une demande de ligne au pilote GPIO, en entrée, réécrit CON) ; CON à 0 (entrée)
# suffit pour que DAT donne le niveau de la broche.
# Si un tirage est actif là où Samsung n'en met pas, le bit est dit « sûr »
# quand il vaut l'opposé du tirage, « probable » sinon ; l'écriture qui
# mettrait la broche comme chez Samsung est seulement SIMULÉE (règle 11).
#
# Variables d'ESSAI (scripts/test-revision-b1lte.sh) : REV_DEVMEM (un faux
# devmem), REV_HOME (dossier du fichier de sortie), REV_ESSAI=1 (pas de
# contrôle de root).
set -u
DEVMEM=${REV_DEVMEM:-devmem}
ESSAI=${REV_ESSAI:-0}
if [ -n "${REV_HOME:-}" ]; then H=$REV_HOME
elif [ -n "${SUDO_USER:-}" ]; then H=$(getent passwd "$SUDO_USER" | cut -d: -f6)
else H=$HOME; fi
OUT=$H/modem-revision.txt
SUPPOSE=0xaa	# la valeur donnée au module jusqu'ici (journal, 2026-12-06)

masque() {
	sed -E -e '/[Ii][Mm][Ee][Ii]|[Ii][Mm][Ss][Ii]|[Ii][Cc][Cc][Ii][Dd]|[Mm][Ss][Ii][Ss][Dd][Nn]|[Ss][Ee][Rr][Ii][Aa][Ll]/d' \
		-e 's/[0-9]{9,}/[masque]/g' -e 's/([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}/[masque]/g'
}
dit() { printf '%s\n' "$*" | masque >> "$OUT.tmp"; }
NOK=0
ok() { NOK=$((NOK + 1)); dit "ok  $*"; }
fin() {	# fin CONFORME|ARRET
	dit "== $NOK ok"
	echo "== resultat : $1" >> "$OUT.tmp"
	echo FIN >> "$OUT.tmp"
	mv -f "$OUT.tmp" "$OUT"; sync
	[ -n "${SUDO_USER:-}" ] && chown "$SUDO_USER" "$OUT" 2>/dev/null
	echo "revision.sh : $OUT ($1)"
	[ "$1" = CONFORME ]; exit $?
}
arret() { dit "ARRET $*"; fin ARRET; }
lit() {	# lit ADRESSE : registre 32 bits, en lecture seulement (deux arguments)
	v=$("$DEVMEM" "$1" 32 2>/dev/null | tr 'A-F' 'a-f')
	case $v in 0x*) ;; *) arret "devmem $1 illisible" ;; esac
}

[ "$ESSAI" = 1 ] || [ "$(id -u)" = 0 ] || { echo "revision.sh : a lancer avec sudo" >&2; exit 1; }
: > "$OUT.tmp"
dit "revision.sh $(date '+%Y-%m-%d %H:%M:%S') (lecture seule)"
dit "noyau : $(uname -r) $(uname -v | cut -d' ' -f1)"

dit "-- portes d'horloge du GPIO (fermee si MANUAL, bit 20, = 1 et CG_VAL, bit 21, = 0)"
for p in peric0:0x10402018 peric1:0x10802030; do
	lit "${p#*:}"
	dit "cmu_${p%%:*}.gpio_pclk ${p#*:} = $v"
	[ $(( (v >> 20) & 3 )) -ne 1 ] || arret "porte GPIO de ${p%%:*} fermee : rien d'autre n'est lu"
done
ok "portes du GPIO de PERIC0 et PERIC1 ouvertes"

# banc NOM BASE : CON, PUD, et DAT lu trois fois (d1 d2 d3)
banc() {
	lit "$2"; con=$v
	lit $(printf '0x%x' $(( $2 + 8 ))); pud=$v
	lit $(printf '0x%x' $(( $2 + 4 ))); d1=$v
	lit $(printf '0x%x' $(( $2 + 4 ))); d2=$v
	lit $(printf '0x%x' $(( $2 + 4 ))); d3=$v
	dit "$1 : CON = $con ; PUD = $pud ; DAT = $d1 $d2 $d3"
}
banc gpg1 0x104300a0; con1=$con pud1=$pud a1=$d1 b1=$d2 c1=$d3
banc gpg3 0x108300c0; con3=$con pud3=$pud a3=$d1 b3=$d2 c3=$d3

dit "-- les 8 broches, dans l'ordre du pilote de Samsung (bit 0 en premier)"
REV=0 SURS=0 RESERVE=0 SIM=''
n=0
for b in 3:4 3:3 3:2 3:1 1:5 1:4 1:3 1:2; do
	g=${b%%:*} i=${b#*:}
	if [ "$g" = 3 ]; then c=$con3 p=$pud3 x=$a3 y=$b3 z=$c3; else c=$con1 p=$pud1 x=$a1 y=$b1 z=$c1; fi
	cn=$(( (c >> (4 * i)) & 15 )); pn=$(( (p >> (4 * i)) & 15 ))
	vx=$(( (x >> i) & 1 )); vy=$(( (y >> i) & 1 )); vz=$(( (z >> i) & 1 ))
	if [ $vx != $vy ] || [ $vx != $vz ]; then
		e="INSTABLE ($vx $vy $vz)"; RESERVE=1
	elif [ $cn != 0 ]; then
		e="pas en entree (CON $cn) : la valeur ne dit rien de la broche"; RESERVE=1
	elif [ $pn = 0 ]; then
		e="sans tirage, comme chez Samsung : sur"; SURS=$(( SURS | (1 << n) ))
	elif [ $pn = 1 ] && [ $vx = 1 ]; then
		e="tirage vers le bas actif, lue 1 malgre lui : sur"; SURS=$(( SURS | (1 << n) ))
	elif [ $pn = 3 ] && [ $vx = 0 ]; then
		e="tirage vers le haut actif, lue 0 malgre lui : sur"; SURS=$(( SURS | (1 << n) ))
	else
		e="tirage $pn actif (Samsung : aucun) : probable seulement"
		SIM="$SIM $g:$i"
	fi
	REV=$(( REV | (vx << n) ))
	dit "bit $n  gpg$g-$i = $vx  ($e)"
	n=$((n + 1))
done
r=$(printf '0x%02x' $REV) s=$(printf '0x%02x' $SURS)
dit "REVISION sys_rev=$r surs=$s"
[ $RESERVE = 0 ] || dit "remarque : une broche instable ou pas en entree : valeur a prendre avec reserve"
if [ "$r" = "$SUPPOSE" ]; then dit "$r : la valeur supposee jusqu'ici ($SUPPOSE)"
else dit "$r : PAS la valeur supposee jusqu'ici ($SUPPOSE)"; fi

if [ -n "$SIM" ]; then
	# règle 11 : seulement simulé. Ce qu'il faudrait écrire pour lire comme
	# Samsung : le champ PUD de ces broches à 0 (06-live.dts, état initial).
	dit "-- SIMULATION (rien n'est ecrit) : lire comme Samsung demanderait"
	for g in 1 3; do
		m=0
		for b in $SIM; do [ "${b%%:*}" = $g ] && m=$(( m | (15 << (4 * ${b#*:})) )); done
		[ $m = 0 ] && continue
		if [ $g = 3 ]; then a=0x108300c8 p=$pud3; else a=0x104300a8 p=$pud1; fi
		dit "  PUD de gpg$g ($a) : $p -> $(printf '0x%08x' $(( p & ~m )))"
	done
	dit "  non fait : ecriture materielle (regle 11, accord de x13alx) ; avec PERIC=1 ce registre"
	dit "  est au pilote pinctrl, sous son verrou : une ecriture par devmem passerait a cote"
fi
ok "8 broches lues, aucune ecriture"
fin CONFORME

#!/bin/bash
# test-zson-alarme-b1lte.sh : zson-alarme (une alarme s'entend toujours),
# avec un faux wpctl. Écrit pour ztOS beyond1lte par x13alx, avec Claude
# (Anthropic), 2026-12-14, branche 06-s14-son.
#   bash scripts/test-zson-alarme-b1lte.sh      (dans WSL, une seconde)
set -u
ICI=$(cd "$(dirname "$0")" && pwd)
Z=$ICI/../devices/samsung-beyond1lte/overlay-son/usr/local/bin/zson-alarme
T=$(mktemp -d /tmp/zson-alarme.XXXXXX)
trap 'rm -rf "${T:?}"' EXIT
OK=0 KO=0
pass() { OK=$((OK + 1)); echo "OK $*"; }
fail() { KO=$((KO + 1)); echo "KO $*"; }
# le faux wpctl : l'état dans $T/vol (« volume coupe »), le numéro dans $T/id
cat > "$T/wpctl" <<'FIN'
#!/bin/bash
echo "$*" >> "$ZT/appels"
read -r v c < "$ZT/vol"
case $1 in
status) printf 'Audio\n ├─ Sinks:\n │      44. zrn-ecouteur                        [vol: 1.00]\n │  *   %s. zrn-speakers                        [vol: %s%s]\n │      61. bluez_output.AA_BB.1                [vol: 0.80]\n' \
	"$(cat "$ZT/id")" "$v" "$( [ "$c" = 1 ] && echo ' MUTED')" ;;
get-volume) [ "$2" = "$(cat "$ZT/id")" ] || exit 1; echo "Volume: $v$( [ "$c" = 1 ] && echo ' [MUTED]')" ;;
set-volume) echo "$3 $c" > "$ZT/vol" ;;
set-mute) echo "$v $3" > "$ZT/vol" ;;
esac
FIN
chmod +x "$T/wpctl"
za() { ZT=$T ZSA_WPCTL=$T/wpctl ZSA_ETAT=$T/etat bash "$Z" "$@"; }
neuf() { echo "$1 $2" > "$T/vol"; echo 45 > "$T/id"; rm -f "$T/etat" "$T/appels"; }

bash -n "$Z" && pass "syntaxe" || fail "syntaxe"
neuf 0.30 1; s=$(za debut); r=$?
[ "$r" = 0 ] && [ "$s" = zrn-speakers ] && [ "$(cat "$T/vol")" = "0.50 0" ] &&
	pass "sortie coupée à 0,30 : coupure retirée, volume monté à 0,50, cible zrn-speakers donnée" || fail "debut : $r « $s » $(cat "$T/vol")"
za fin; [ "$(cat "$T/vol")" = "0.30 1" ] && [ ! -e "$T/etat" ] && pass "fin : volume 0,30 et coupure remis" || fail "fin : $(cat "$T/vol")"
neuf 0.80 0; za debut > /dev/null; [ "$(cat "$T/vol")" = "0.80 0" ] && ! grep -q 'set-' "$T/appels" &&
	pass "sortie audible à 0,80 : rien changé" || fail "audible : $(cat "$T/appels")"
za fin; [ "$(cat "$T/vol")" = "0.80 0" ] && pass "fin : toujours 0,80" || fail "fin audible"
neuf 0.00 0; za debut > /dev/null; za debut > /dev/null; za fin
[ "$(cat "$T/vol")" = "0.00 0" ] && pass "deux débuts de suite (deux alarmes) : l'état d'avant la première est remis" || fail "deux débuts : $(cat "$T/vol")"
neuf 0.20 1; za debut > /dev/null; echo 46 > "$T/id"; za fin
[ "$(cat "$T/vol")" = "0.50 0" ] && [ ! -e "$T/etat" ] && pass "PipeWire relancé entre-temps (autre numéro) : rien remis sur un autre noeud" || fail "autre numéro"
neuf 0.30 0; echo 999 > "$T/id"; sed -i 's/zrn-speakers/autre/' "$T/wpctl"; s=$(za debut 2>/dev/null); r=$?
[ "$r" = 1 ] && [ -z "$s" ] && pass "zrn-speakers absent : code 1, aucune cible (zalarmd joue comme avant)" || fail "absent : $r"
za x 2>/dev/null; [ $? = 2 ] && pass "usage : code 2" || fail "usage"
echo "== $OK OK, $KO KO"
[ "$KO" = 0 ]

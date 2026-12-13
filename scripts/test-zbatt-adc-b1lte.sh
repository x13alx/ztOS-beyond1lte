#!/bin/bash
# test-zbatt-adc-b1lte.sh : lecture de l'ADC de zbatt (kernel/beyond1lte/zbatt.sh,
# /bin/zbatt) et son verrou /run/adc.lock, partagé avec zchg. Écrit pour ztOS
# beyond1lte, 2026-12-12 (décision de x13alx : zbatt corrigé comme zchg avant la
# 0.5.2). Sans téléphone, sans root : copie de zbatt aux chemins redirigés,
# faux devmem, i2cget, i2ctransfer et rm, dans un dossier temporaire (mktemp -d,
# effacé à la fin). Chaque cas tourne sous dash et sous bash (/bin/sh d'Arch).
#
# Lancement (WSL, depuis la racine du dépôt) :
#   bash scripts/test-zbatt-adc-b1lte.sh [ZBATT]
# ZBATT : un autre zbatt.sh à essayer (par exemple l'ancien, pour voir les
# contrôles échouer). Durée : environ 30 s.
#
#   Z1 lecture normale : sortie inchangée (30 °C, adc 1828 1787 1816), par
#      canal CON2 puis CON1 puis INT_ST écrits, verrou rendu
#   Z2 CON1 lu vide (devmem tué) : ni écriture de CON1, ni erreur fatale du
#      shell, adc -1, verrou rendu
#   Z3 à Z5 TERM, INT, HUP pendant la lecture de CON2 (verrou tenu) :
#      verrou rendu, zbatt mort par le même signal (143, 130, 129)
#   Z6 verrou tenu par zchg (PID vivant) : ADC non touché, adc -1, verrou laissé
#   Z7 rm du verrou tué avant d'agir : refait, verrou rendu
#   Z8 rm tué après avoir agi, verrou repris aussitôt par zchg : laissé à zchg
#   Z9 à Z11 (2026-12-12) verrou d'un détenteur mort (KILL) : repris par
#      marqueur exclusif, lecture normale, verrou rendu ; pas repris si un
#      preneur vivant tient le marqueur ; marqueur suivant si le preneur est
#      mort lui aussi
set -u
cd "$(dirname "$0")/.."
Z=${1:-kernel/beyond1lte/zbatt.sh}
[ -f "$Z" ] || { echo "absent : $Z" >&2; exit 2; }
T=$(mktemp -d)
# VIF : un PID vivant (zchg qui tient le verrou) ; MORT, MORT2 : processus finis
VIF=$(sh -c 'sleep 100000 > /dev/null 2>&1 & echo $!')	# hors des tâches du shell : un « wait » du banc ne l'attend pas
( : ) & MORT=$!; wait "$MORT"
( : ) & MORT2=$!; wait "$MORT2"
trap 'kill "$VIF" 2>/dev/null; rm -rf "${T:?}"' EXIT
NOK=0 NKO=0
ok() { echo "  ok  $*"; NOK=$((NOK + 1)); }
ko() { echo "  KO  $*"; NKO=$((NKO + 1)); }
chk() { if eval "$1"; then ok "$2"; else ko "$2"; fi; }

mkdir -p "$T/bin" "$T/sys/bus/platform/devices/15d60000.i2c/i2c-7" "$T/run"
# devmem : écritures notées dans $T/dm ; $T/term_con2 : le signal qu'il
# contient envoyé à zbatt (le shell appelant) pendant la lecture de CON2 ;
# $T/con1_vide : lecture de CON1 vide
cat > "$T/bin/devmem" <<EOS
#!/bin/sh
a=\$((\$1))
if [ \$# -ge 3 ]; then
	echo "\$a \$3" >> $T/dm
	[ "\$a" = \$((0x15c40004)) ] && echo \$((\$3 & 0xf)) > $T/ch
	exit 0
fi
if [ "\$a" = \$((0x15c40004)) ] && [ -f $T/term_con2 ]; then
	s=\$(cat $T/term_con2); /bin/rm -f $T/term_con2; kill -"\$s" \$PPID
fi
[ "\$a" = \$((0x15c40000)) ] && [ -f $T/con1_vide ] && exit 0
case \$a in
\$((0x15c40008))) echo \$((0x80000000 | \$(cat $T/raw\$(cat $T/ch)))) ;;
*) echo 0x00000000 ;;
esac
EOS
printf '#!/bin/sh\necho 0x00\n' > "$T/bin/i2cget"
printf '#!/bin/sh\necho 0x10 0x20\n' > "$T/bin/i2ctransfer"
# rm du verrou : $T/rm_avant : sortie « tué » (143) sans rien retirer ;
# $T/rm_apres : retiré, repris aussitôt par zchg (PID vivant VIF), sortie 143
cat > "$T/bin/rm" <<EOS
#!/bin/sh
case "\$*" in
*adc.lock*)
	[ -f $T/rm_avant ] && { /bin/rm -f $T/rm_avant; exit 143; }
	[ -f $T/rm_apres ] && { /bin/rm -f $T/rm_apres "\$@"; echo $VIF > $T/run/adc.lock; exit 143; } ;;
esac
exec /bin/rm "\$@"
EOS
chmod +x "$T"/bin/*
sed -e "s#/sys/bus#$T/sys/bus#; s#/run/#$T/run/#g" "$Z" > "$T/z.sh"

prep() { /bin/rm -rf "${T:?}"/run/* "${T:?}"/dm "${T:?}"/term_con2 "${T:?}"/con1_vide "${T:?}"/rm_avant "${T:?}"/rm_apres
	echo 1828 > "$T/raw4"; echo 1787 > "$T/raw3"; echo 1816 > "$T/raw1"; echo 0 > "$T/ch"; : > "$T/dm"; }
# lance <shell> : RC, sortie dans $T/out, erreurs dans $T/err. Sans timeout :
# celui d'uutils (WSL) renvoie le signal de mort de l'enfant à tout son
# groupe, test compris ; zbatt finit seul (2 s au plus d'attente du verrou).
lance() { { ( PATH="$T/bin:$PATH" env --default-signal=INT,TERM,HUP "$1" "$T/z.sh" > "$T/out" 2> "$T/err" ); RC=$?; } 2>/dev/null; }
libre() { [ ! -e "$T/run/adc.lock" ]; }
ntc() { grep '^ntc:' "$T/out"; }
fatale() { grep -qE 'arithmetic|syntax error|expecting|operand' "$T/err"; }
# écritures attendues d'une lecture : CON2 (canal), CON1 (départ), INT_ST
ecr() { printf '%s %s\n%s %s\n%s %s\n' $((0x15c40004)) "$1" $((0x15c40000)) 1 $((0x15c40014)) 1; }

for SH in dash bash; do
	echo "### $SH"
	prep; lance "$SH"
	chk '[ "$RC" = 0 ] && [ "$(ntc)" = "ntc: battery 30.0 C, charger 30.0 C, usb port 30.0 C (adc 1828 1787 1816)" ] && libre' "Z1 $SH lecture normale : 30 °C, adc 1828 1787 1816, verrou rendu (vu : $(ntc))"
	chk '[ "$(cat "$T/dm")" = "$(ecr 4; ecr 3; ecr 1)" ]' "Z1 $SH écritures : par canal CON2, CON1, INT_ST, rien d'autre"
	prep; touch "$T/con1_vide"; lance "$SH"
	chk '! fatale && ! grep -q "^$((0x15c40000)) " "$T/dm" && ntc | grep -q "(adc -1 -1 -1)" && libre' "Z2 $SH CON1 vide : ni écriture de CON1 ni erreur fatale, adc -1, verrou rendu"
	for s in TERM:143 INT:130 HUP:129; do
		prep; echo "${s%%:*}" > "$T/term_con2"; lance "$SH"
		chk '[ ! -e "$T/term_con2" ] && [ "$RC" = "${s##*:}" ] && libre' "Z3-5 $SH ${s%%:*} pendant la lecture : verrou rendu, mort par ${s%%:*} (code $RC)"
	done
	prep; echo "$VIF" > "$T/run/adc.lock"; lance "$SH"
	chk '[ "$(cat "$T/run/adc.lock")" = "$VIF" ] && [ ! -s "$T/dm" ] && ntc | grep -q "(adc -1 -1 -1)"' "Z6 $SH verrou de zchg : ADC non touché, adc -1, verrou laissé à zchg"
	prep; touch "$T/rm_avant"; lance "$SH"
	chk '[ ! -e "$T/rm_avant" ] && libre && [ "$RC" = 0 ]' "Z7 $SH rm du verrou tué avant d'agir : refait, verrou rendu"
	prep; touch "$T/rm_apres"; lance "$SH"
	chk '[ ! -e "$T/rm_apres" ] && [ "$(cat "$T/run/adc.lock" 2>/dev/null)" = "$VIF" ]' "Z8 $SH rm tué après avoir agi, verrou repris par zchg : laissé à zchg"
	prep; echo "$MORT" > "$T/run/adc.lock"; lance "$SH"
	chk '[ "$(ntc)" = "ntc: battery 30.0 C, charger 30.0 C, usb port 30.0 C (adc 1828 1787 1816)" ] && libre && [ -s "$T/run/adc.lock.mort.$MORT" ]' "Z9 $SH détenteur mort : verrou repris, lecture normale, verrou rendu (vu : $(ntc))"
	prep; echo "$MORT" > "$T/run/adc.lock"; echo "$VIF" > "$T/run/adc.lock.mort.$MORT"; lance "$SH"
	chk '[ "$(cat "$T/run/adc.lock")" = "$MORT" ] && [ ! -s "$T/dm" ] && ntc | grep -q "(adc -1 -1 -1)"' "Z10 $SH reprise tenue par un vivant : ADC non touché, verrou laissé"
	prep; echo "$MORT" > "$T/run/adc.lock"; echo "$MORT2" > "$T/run/adc.lock.mort.$MORT"; lance "$SH"
	chk 'ntc | grep -q "(adc 1828 1787 1816)" && libre && [ -s "$T/run/adc.lock.mort.$MORT.$MORT2" ]' "Z11 $SH preneur mort lui aussi : marqueur suivant, repris, rendu"
done
echo "### syntaxe"
chk 'dash -n "$Z" && bash -n "$Z"' "dash -n et bash -n $Z"
echo
if [ "$NKO" = 0 ]; then echo "TOUT OK ($NOK contrôles)"; else echo "$NKO KO, $NOK OK"; exit 1; fi

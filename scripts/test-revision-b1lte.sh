#!/bin/bash
# Essai à vide de kernel/beyond1lte/modem/revision.sh et carte.sh (modem-052,
# docs/etudes/etude-modem.md section 18), dans WSL, sans root, en quelques
# secondes : faux devmem, fausse RIL. Rien de réel.
#
#   scripts/test-revision-b1lte.sh [SHELL]     (dash par défaut)
#
#   a  valeurs relevées sous #73 (séance 1) : sys_rev 0xaa, bits sûrs 0xfa,
#      PUD de gpg3 simulé, rien d'écrit, CONFORME
#   b  broches comme chez Samsung (sans tirage), 1001 et 1001 : 0x99, tous sûrs,
#      aucune simulation, « PAS la valeur supposée »
#   c  porte du GPIO de PERIC1 fermée : ARRET, aucun registre GPIO lu
#   d  devmem illisible : ARRET
#   e  DAT instable entre les trois lectures : INSTABLE, réserve
#   f  broche pas en entrée (CON) : réserve
#   g  devmem toujours à deux arguments ; ni écriture, ni gpioset, ni dd
#   h  carte.sh sans rild-lite : PAS FAITE (zseance : refus), FIN
#   i  carte.sh, fausse RIL (raw0 11 vide, raws 11 - lue) : « carte : raws »,
#      MCC et MNC seulement, l'identité ne sort pas
set -u
SH=${1:-dash}
cd "$(dirname "$0")/.."
SRC=$PWD
RV=$SRC/kernel/beyond1lte/modem/revision.sh
CA=$SRC/kernel/beyond1lte/modem/carte.sh
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-rev.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
NOK=0 NKO=0
ok() { NOK=$((NOK + 1)); echo "  ok  $*"; }
ko() { NKO=$((NKO + 1)); echo "  KO  $*"; }
chk() { if eval "$2"; then ok "$1"; else ko "$1"; sed 's/^/      /' "$T/modem-revision.txt" "$T/modem-carte.txt" 2>/dev/null | tail -n 40; fi; }

# faux devmem : valeurs dans $T/regs (ADRESSE VALEUR ; plusieurs lignes pour
# une adresse = lectures successives) ; chaque appel noté dans $T/appels
cat > "$T/devmem" <<'EOF'
#!/bin/sh
echo "$*" >> "$ZT/appels"
[ $# = 2 ] && [ "$2" = 32 ] || { echo "faux devmem : $*" >&2; exit 9; }
n=$(grep -c "^$1 32$" "$ZT/appels")
v=$(awk -v a="$1" -v n="$n" '$1 == a { k++; last = $2; if (k == n) { print $2; f = 1; exit } } END { if (!f && last != "") print last }' "$ZT/regs")
[ -n "$v" ] || exit 1
echo "$v"
EOF
chmod +x "$T/devmem"
export ZT=$T REV_DEVMEM=$T/devmem REV_HOME=$T REV_ESSAI=1
regs() { : > "$T/appels"; printf '%s\n' "$@" > "$T/regs"; }
lance() { "$SH" "$RV" > "$T/sortie" 2>&1; echo $? > "$T/code"; }
porte_ok='0x10402018 0x00200000
0x10802030 0x00200000'

echo "== revision.sh ($SH)"
# a : séance 1 (#73), releves/seance-recue/compte-rendu-seance1.txt
regs "$porte_ok" '0x104300a0 0x10000001' '0x104300a8 0x01000001' '0x104300a4 0x000000D6' \
	'0x108300c0 0x00000000' '0x108300c8 0x01111111' '0x108300c4 0x0000000A'
lance
F=$T/modem-revision.txt
chk 'a  #73 : sys_rev 0xaa, bits sûrs 0xfa' "grep -qx 'REVISION sys_rev=0xaa surs=0xfa' '$F'"
chk 'a  ordre de Samsung : bit 0 = gpg3-4, bit 3 = gpg3-1, bit 4 = gpg1-5, bit 7 = gpg1-2' \
	"grep -q '^bit 0  gpg3-4 = 0' '$F' && grep -q '^bit 3  gpg3-1 = 1' '$F' && grep -q '^bit 4  gpg1-5 = 0' '$F' && grep -q '^bit 7  gpg1-2 = 1' '$F'"
chk 'a  tirage vers le bas : 1 sûr, 0 probable' \
	"grep -q '^bit 1  gpg3-3 = 1  (tirage vers le bas actif, lue 1 malgre lui : sur)' '$F' && grep -q '^bit 2  gpg3-2 = 0  (tirage 1 actif (Samsung : aucun) : probable seulement)' '$F'"
chk 'a  PUD de gpg3 simulé (gpg3-2 et gpg3-4 sans tirage), rien d écrit' \
	"grep -q 'PUD de gpg3 (0x108300c8) : 0x01111111 -> 0x01101011' '$F' && grep -q 'SIMULATION (rien n.est ecrit)' '$F' && ! grep -q 'PUD de gpg1' '$F'"
chk 'a  valeur supposée retrouvée, CONFORME, FIN' \
	"grep -q '0xaa : la valeur supposee' '$F' && [ \"\$(tail -n 2 '$F' | head -n 1)\" = '== resultat : CONFORME' ] && [ \"\$(tail -n 1 '$F')\" = FIN ] && [ \$(cat '$T/code') = 0 ]"
chk 'a  DAT lu trois fois par banc, CON et PUD une fois' \
	"[ \$(grep -c '^0x108300c4 32\$' '$T/appels') = 3 ] && [ \$(grep -c '^0x104300a4 32\$' '$T/appels') = 3 ] && [ \$(grep -c '^0x108300c8 32\$' '$T/appels') = 1 ]"
# b : comme chez Samsung (TWRP, beyondx) : sans tirage, 1001 et 1001
regs "$porte_ok" '0x104300a0 0x00000000' '0x104300a8 0x00000000' '0x104300a4 0x00000024' \
	'0x108300c0 0x00000000' '0x108300c8 0x00000000' '0x108300c4 0x00000012'
lance
chk 'b  sans tirage : 0x99, tous sûrs, aucune simulation, pas la valeur supposée' \
	"grep -qx 'REVISION sys_rev=0x99 surs=0xff' '$F' && ! grep -q SIMULATION '$F' && grep -q 'PAS la valeur supposee' '$F' && [ \$(cat '$T/code') = 0 ]"
# c : porte fermée
regs '0x10402018 0x00200000' '0x10802030 0x00100000'
lance
chk 'c  porte de PERIC1 fermée : ARRET, aucun registre GPIO lu' \
	"grep -q 'ARRET porte GPIO de peric1 fermee' '$F' && ! grep -q '^0x10[48]30' '$T/appels' && grep -qx '== resultat : ARRET' '$F' && [ \$(cat '$T/code') = 1 ]"
# d : devmem illisible
regs "$porte_ok" '0x104300a0 0x00000000'
lance
chk 'd  registre illisible : ARRET' "grep -q 'ARRET devmem 0x104300a8 illisible' '$F' && grep -qx FIN '$F'"
# e : DAT instable
regs "$porte_ok" '0x104300a0 0x00000000' '0x104300a8 0x00000000' '0x104300a4 0x00000024' \
	'0x108300c0 0x00000000' '0x108300c8 0x00000000' '0x108300c4 0x00000012' '0x108300c4 0x00000012' '0x108300c4 0x00000002'
lance
chk 'e  gpg3-4 instable : INSTABLE, réserve, pas compté sûr' \
	"grep -q '^bit 0  gpg3-4 = 1  (INSTABLE (1 1 0))' '$F' && grep -q 'avec reserve' '$F' && grep -qx 'REVISION sys_rev=0x99 surs=0xfe' '$F'"
# f : broche pas en entrée
regs "$porte_ok" '0x104300a0 0x00000100' '0x104300a8 0x00000000' '0x104300a4 0x00000024' \
	'0x108300c0 0x00000000' '0x108300c8 0x00000000' '0x108300c4 0x00000012'
lance
chk 'f  gpg1-2 en sortie (CON 1) : réserve' "grep -q '^bit 7  gpg1-2 = 1  (pas en entree (CON 1)' '$F' && grep -q 'avec reserve' '$F'"
# g : rien d'écrit
chk 'g  devmem seulement « ADRESSE 32 » ; ni écriture, ni gpioset, ni dd' \
	"! grep -v ' 32\$' '$T/appels' | grep -q . && ! grep -nE 'DEVMEM\"? +[^ ]+ +32 +(0x|[$])|gpioset|gpiod|(^|[^a-z])dd |of=|/dev/mem|echo .*> */sys' '$RV'"

echo "== carte.sh ($SH)"
export CARTE_HOME=$T CARTE_ESSAI=1 ZRESEAU_CARTE=6
ZRESEAU_SOCK=$T/absente "$SH" "$CA" > "$T/sortie" 2>&1
F=$T/modem-carte.txt
chk 'h  sans rild-lite : PAS FAITE, FIN' \
	"grep -q '^VERDICT carte : PAS FAITE' '$F' && [ \"\$(tail -n 1 '$F')\" = FIN ] && grep -qx '== resultat : CONFORME' '$F'"
# i : fausse RIL ; raw0 11 accepté vide (n=0), raws 11 - lu
IMSI=208150123456789
cat > "$T/ril.py" <<EOF
import socket, sys
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM); s.bind(sys.argv[1]); s.listen(1)
open(sys.argv[1] + '.pret', 'w').close()
c, _ = s.accept(); r = b''; k = 0
while True:
    d = c.recv(4096)
    if not d: break
    r += d
    while b'\n' in r:
        l, r = r.split(b'\n', 1); k += 1
        open(sys.argv[1] + '.recu', 'a').write(l.decode() + '\n')
        rep = 'e=0 n=16 "$IMSI"' if l == b'raws 11 -' else 'e=0 n=0' if l == b'raw0 11' else 'e=2 n=0'
        c.sendall(('< 11 #%d %s\n' % (k, rep)).encode())
EOF
python3 -I "$T/ril.py" "$T/zril" & P=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -e "$T/zril.pret" ] && break; sleep 0.2; done
ZRESEAU_SOCK=$T/zril ZRESEAU_ETAT=$T/etat "$SH" "$CA" > "$T/sortie" 2>&1
kill $P 2>/dev/null; wait $P 2>/dev/null
chk 'i  raw0 11 accepté vide, raws 11 - lu : « carte : raws », MCC 208 MNC 15' \
	"grep -q '^CARTE-FORME raw0 11 (sans donnee) : acceptee, vide (n=0)' '$F' && grep -q '^CARTE-FORME raws 11 - (AID NULL) : MCC 208 MNC 15' '$F' && grep -qx 'carte : raws' '$F' && grep -qx '== resultat : CONFORME' '$F'"
chk 'i  les deux formes envoyées, rien d autre' "[ \"\$(sort -u '$T/zril.recu' | tr '\n' ';')\" = 'raw0 11;raws 11 -;' ]"
chk 'i  l identité de la carte ne sort pas (fichier, sortie, état)' \
	"! grep -q '${IMSI:5}' '$F' '$T/sortie' '$T/etat' && grep -qx 'carte=20815' '$T/etat'"

echo "== $NOK OK, $NKO KO (test-revision)"
[ $NKO = 0 ]

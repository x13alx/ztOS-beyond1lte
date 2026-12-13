#!/bin/bash
# Test de zsha256 (kernel/beyond1lte/zsha256/, 2026-12-12, recovery 1.2) dans
# WSL, sous qemu-aarch64 (-cpu max : instructions SHA-2 présentes), contre
# sha256sum de l'hôte (coreutils), qui sert de référence :
#   a  vecteurs de FIPS 180-2 (vide, abc, 448 et 896 bits, un million de « a »)
#   b  toutes les longueurs de 0 à 200 octets, et autour de 4 Kio et de 1 Mio
#      (alignées ou non), données aléatoires ; versions sha2 et C (-g),
#      entrée standard et fichier
#   c  entrée en morceaux (lectures courtes par un tube)
#   d  relecture directe (-r, O_DIRECT) : plages d'un fichier de 8 Mio et
#      d'un fichier creux de 5 Gio (positions au-delà de 4 Gio),
#      comparées à dd | sha256sum ; au-delà de la fin : code 1, rien affiché
#   e  usage : code 2, rien affiché ; fichier absent : code 1
#   f  -i : « sha2 » sous qemu -cpu max
# L'outil vient du cache de scripts/build-zsha256-arm64.sh (construit s'il
# manque). Rapide : moins d'une minute.
set -u
cd "$(dirname "$0")/.."
Z=$(bash scripts/build-zsha256-arm64.sh | awk '{print $NF}')
[ -x "$Z" ] || { echo "zsha256 absent : $Z" >&2; exit 2; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
N=0 FAIL=0
ok() { N=$((N + 1)); }
ko() { echo "  KO  $*"; FAIL=1; }
q() { qemu-aarch64 -cpu max "$Z" "$@"; }
ref() { sha256sum "$1" | cut -d' ' -f1; }
both() {	# both FICHIER LIBELLE : sha2 et C, entrée standard et fichier
	local r a b c d
	r=$(ref "$1"); a=$(q < "$1"); b=$(q -g < "$1"); c=$(q "$1"); d=$(q -g "$1")
	[ "$a" = "$r" ] && [ "$b" = "$r" ] && [ "$c" = "$r" ] && [ "$d" = "$r" ] && ok || ko "$2 : ref $r, sha2 $a / $c, c $b / $d"
}

echo "a vecteurs de FIPS 180-2"
: > "$T/v0"; printf abc > "$T/v1"
printf abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq > "$T/v2"
printf abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu > "$T/v3"
head -c 1000000 /dev/zero | tr '\0' a > "$T/v4"
for v in 0 1 2 3 4; do both "$T/v$v" "vecteur $v"; done
[ "$(q < "$T/v1")" = ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad ] &&
	[ "$(q < "$T/v4")" = cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0 ] && ok ||
	ko "abc ou un million de a : valeurs publiées non retrouvées"

echo "b longueurs 0 a 200, autour de 4 Kio et de 1 Mio"
head -c 9000000 /dev/urandom > "$T/alea"
for ((l = 0; l <= 200; l++)); do head -c $l "$T/alea" > "$T/x"; both "$T/x" "longueur $l"; done
for l in 4095 4096 4097 65535 65536 65537 1048575 1048576 1048577 1048589 2097152 5242887; do
	head -c $l "$T/alea" > "$T/x"; both "$T/x" "longueur $l"
done
head -c 3145728 /dev/zero > "$T/x"; both "$T/x" "3 Mio de zeros"

echo "c entree en morceaux"
r=$(head -c 2000003 "$T/alea" | sha256sum | cut -d' ' -f1)
a=$( { head -c 37 "$T/alea"; sleep 0.2; tail -c +38 "$T/alea" | head -c 1000000; sleep 0.2; tail -c +1000038 "$T/alea" | head -c 999966; } | q )
[ "$a" = "$r" ] && ok || ko "tube en trois morceaux : $a, attendu $r"

echo "d relecture directe (-r, O_DIRECT)"
head -c 8388608 "$T/alea" > "$T/part"
for p in "0 1" "0 8" "3 2" "7 1"; do
	set -- $p
	r=$(dd if="$T/part" bs=1M skip=$1 count=$2 status=none | sha256sum | cut -d' ' -f1)
	a=$(q -r "$T/part" $1 $2); b=$(q -g -r "$T/part" $1 $2)
	[ "$a" = "$r" ] && [ "$b" = "$r" ] && ok || ko "-r $p : $a / $b, attendu $r"
done
for p in "8 1" "7 2" "100 1"; do
	o=$(q -r "$T/part" $p 2>/dev/null); c=$?
	[ $c = 1 ] && [ -z "$o" ] && ok || ko "-r $p au-dela de la fin : code $c, sortie [$o]"
done
o=$(q -r "$T/absent" 0 1 2>/dev/null); c=$?; [ $c = 1 ] && [ -z "$o" ] && ok || ko "-r absent : code $c"
# au-delà de 4 Gio (positions sur 64 bits) : fichier creux de 5 Gio, 1 Mio aléatoire au Mio 4600
truncate -s 5G "$T/creux"; head -c 1048576 "$T/alea" | dd of="$T/creux" bs=1M seek=4600 conv=notrunc status=none
for p in "4600 1" "4599 2" "5119 1"; do
	set -- $p
	r=$(dd if="$T/creux" bs=1M skip=$1 count=$2 status=none | sha256sum | cut -d' ' -f1)
	a=$(q -r "$T/creux" $1 $2)
	[ "$a" = "$r" ] && ok || ko "-r creux $p : $a, attendu $r"
done
rm -f "$T/creux"
# O_DIRECT demandé à l'ouverture : strace de qemu (-strace) le montre
qemu-aarch64 -cpu max -strace "$Z" -r "$T/part" 0 1 2>&1 >/dev/null | grep -q 'openat(.*O_DIRECT' && ok ||
	ko "-r n'ouvre pas avec O_DIRECT"

echo "e usage"
for a in "-r" "-r $T/part" "-r $T/part 0" "-r $T/part 0 0" "-r $T/part x 1" "-r $T/part 0 1 2" "-x" "$T/v1 $T/v2" "-i -g" "-r $T/part -1 1"; do
	o=$(q $a 2>/dev/null </dev/null); c=$?
	[ $c = 2 ] && [ -z "$o" ] && ok || ko "zsha256 $a : code $c, sortie [$o]"
done
o=$(q "$T/absent" 2>/dev/null); c=$?; [ $c = 1 ] && [ -z "$o" ] && ok || ko "fichier absent : code $c"

echo "f version"
[ "$(q -i)" = sha2 ] && ok || ko "-i sous -cpu max : $(q -i)"

echo
if [ $FAIL = 0 ]; then echo "ZSHA256_TEST_OK $N controles"; else echo "ECHECS ($N OK)"; exit 1; fi

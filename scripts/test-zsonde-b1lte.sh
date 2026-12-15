#!/bin/bash
# test-zsonde-b1lte : zsonde-b1lte (sonde de la batterie pour la garde de
# chaleur, ztOS 0.6, question S1) à vide, contre un faux devmem qui note chaque
# accès : la suite des accès à l'ADC comparée à celle de zbatt.sh (en service),
# les fonctions du verrou et de la conversion comparées mot pour mot à celles
# de zbatt.sh, la table comparée à celle de zchg-b1lte.sh et à son calcul, les
# refus (verrou pris, conversion sans fin, hors table), le fragment
# couche.d/10-sonde.sh et ses pièges ; puis l'essai de la garde
# (scripts/test-zchaleur-b1lte.py). Sans root, sans matériel ; /run n'est pas
# touché : le verrou est déplacé dans un dossier d'essai. Écrit pour ztOS
# beyond1lte, 2026-12-14.
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
DEV=$SRC/devices/samsung-beyond1lte
ZS=$DEV/overlay/usr/local/sbin/zsonde-b1lte
ZB=$SRC/kernel/beyond1lte/zbatt.sh
ZC=$SRC/kernel/beyond1lte/zchg-b1lte.sh
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-zsonde.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
ok=0 ko=0
attendu() {	# attendu oui|non DESCRIPTION COMMANDE…
	local a=$1 d=$2 r; shift 2
	if "$@" > /dev/null 2>&1; then r=oui; else r=non; fi
	if [ "$r" = "$a" ]; then echo "OK  $d"; ok=$((ok + 1)); else echo "KO  $d (résultat : $r, attendu $a)"; ko=$((ko + 1)); fi
}

echo "== le texte"
attendu oui "syntaxe (bash -n, et dash s'il est là)" bash -c 'bash -n "$1" && { ! command -v dash >/dev/null || dash -n "$1"; }' _ "$ZS"
sed -n '/^# >>> adc/,/^# <<< adc$/p' "$ZS" | sed '1d;$d' > "$T/adc.zsonde"
sed -n '/^ADC=0x15c40000$/,/^trap .tue_soi INT. INT;/p' "$ZB" | sed '$d' > "$T/adc.zbatt"
attendu oui "verrou et conversion : mot pour mot ceux de zbatt.sh ($(wc -l < "$T/adc.zbatt") lignes)" \
	bash -c '[ -s "$1" ] && cmp -s "$1" "$2"' _ "$T/adc.zbatt" "$T/adc.zsonde"
for t in T_DATA T_BAT; do
	attendu oui "table $t : celle de zchg-b1lte.sh" bash -c '[ "$(grep "^$3=" "$1")" = "$(grep "^$3=" "$2")" ] && [ -n "$(grep "^$3=" "$1")" ]' _ "$ZS" "$ZC" "$t"
done

# --- le banc : zsonde avec /run déplacé dans $T/run, et un faux devmem ---
mkdir -p "$T/run" "$T/bin" "$T/zs"
sed "s|/run/adc\.lock|$T/run/adc.lock|g" "$ZS" > "$T/zsonde"
sed "s|/run/adc\.lock|$T/run/adc.lock|g" "$ZB" > "$T/zbatt"
attendu oui "banc : seul le chemin du verrou est déplacé" bash -c \
	'[ "$(diff "$1" "$2" | grep -c "^[<>]")" = "$(( $(grep -c "/run/adc\.lock" "$1") * 2 ))" ]' _ "$ZS" "$T/zsonde"
# faux devmem : note « r ADRESSE » ou « w ADRESSE VALEUR » ; DAT rend le brut
# du fichier $FD_BRUT, fini (bit 31) à partir de la lecture n° $FD_PRET
cat > "$T/bin/devmem" <<'D'
#!/bin/bash
a=$(printf '0x%08x' "$1")
if [ $# = 3 ]; then
	echo "w $a $(printf '0x%x' "$3")" >> "$FD_LOG"; exit 0
fi
echo "r $a" >> "$FD_LOG"
case $a in
0x15c40004) echo 0x00000003 ;;	# CON2 : canal 3 laissé par un autre
0x15c40000) echo 0x00000002 ;;	# CON1
0x15c40008)
	n=$(grep -c "^r 0x15c40008" "$FD_LOG")
	if [ "$n" -ge "${FD_PRET:-1}" ]; then printf '0x%08x\n' $(( 0x80000000 | $(cat "$FD_BRUT") )); else echo 0x00000000; fi ;;
*) echo 0x00000000 ;;
esac
D
chmod 755 "$T/bin/devmem"
export FD_LOG=$T/acces FD_BRUT=$T/brut
tour() {	# tour BRUT [variables…] : un tour de zsonde ; sa sortie dans $T/sortie
	echo "$1" > "$FD_BRUT"; shift
	: > "$FD_LOG"
	env PATH="$T/bin:$PATH" ZS_DIR="$T/zs" ZS_TOURS=1 ZS_PERIODE=0 "$@" sh "$T/zsonde" > "$T/sortie" 2>&1
}

echo "== les accès à l'ADC"
tour 1608
cat > "$T/attendu" <<'A'
r 0x15c40004
w 0x15c40004 0x4
r 0x15c40000
w 0x15c40000 0x3
r 0x15c40008
w 0x15c40014 0x1
A
attendu oui "un tour : CON2 lu puis canal 4, CON1 lu puis départ, DAT, INT_ST = 1, rien d'autre" cmp -s "$T/attendu" "$FD_LOG"
cp "$FD_LOG" "$T/acces.zsonde"
# zbatt.sh, en service : son bloc de l'ADC (extrait plus haut, sans rien y
# changer que le chemin du verrou), lancé pour le canal 4 contre le même faux devmem
: > "$FD_LOG"; echo 1608 > "$FD_BRUT"
{ sed "s|/run/adc\.lock|$T/run/adc.lock|g" "$T/adc.zbatt"; echo 'lire_adc 4; echo "$RA"'; } > "$T/zbatt-adc.sh"
attendu oui "le bloc de zbatt.sh, lancé seul : brut 1608" bash -c '[ "$(PATH="$1/bin:$PATH" sh "$1/zbatt-adc.sh")" = 1608 ]' _ "$T"
cp "$FD_LOG" "$T/acces.zbatt"
attendu oui "mêmes accès, même ordre, mêmes valeurs que zbatt.sh pour le canal 4" bash -c '[ -s "$1" ] && cmp -s "$1" "$2"' _ "$T/acces.zbatt" "$T/acces.zsonde"
attendu oui "aucun accès hors de l'ADC" bash -c '! grep -qv " 0x15c400\(00\|04\|08\|14\)" "$1"' _ "$T/acces.zsonde"
attendu oui "verrou rendu après le tour" test ! -e "$T/run/adc.lock"

echo "== la valeur publiée"
attendu oui "ADC 1608 : 35,0 C publié (350), dit une fois" bash -c '[ "$(cat "$1/zs/batterie")" = 350 ] && [ "$(grep -c "sonde de la batterie : 350" "$1/sortie")" = 1 ]' _ "$T"
# la table entière, contre lire_ntc de zchg-b1lte.sh (son calcul, extrait tel quel)
{ grep -E '^T_(DATA|BAT)=' "$ZC"; sed -n '/^lire_ntc() {$/,/^}$/p' "$ZC"; } > "$T/zchg-ntc.sh"
ecarts=0 essais=0
for brut in 328 329 350 378 437 480 504 505 550 585 600 680 788 914 1000 1059 1224 1407 1608 1700 1828 2058 2291 2425 2500 2747 2963 3153 3321 3467 3590 3600 3689; do
	tour "$brut"
	# shellcheck disable=SC1090,SC2154
	v=$(bash -c '. "$1"; lire_ntc "$2" "$T_BAT"; echo "$RN"' _ "$T/zchg-ntc.sh" "$brut")
	essais=$((essais + 1))
	[ "$(cat "$T/zs/batterie" 2>/dev/null)" = "$v" ] && [ "$v" != 9999 ] || ecarts=$((ecarts + 1))
done
attendu oui "$essais valeurs de la table (328 à 3689) : la même température que lire_ntc de zchg" test "$ecarts" = 0
tour 914
attendu oui "ADC 914 : 55,0 C (le seuil d'arrêt de la garde)" test "$(cat "$T/zs/batterie")" = 550
tour 1224
attendu oui "ADC 1224 : 45,0 C (le seuil d'alerte)" test "$(cat "$T/zs/batterie")" = 450

echo "== rien d'inventé"
tour 1608
tour 327
attendu oui "ADC 327 (sous la table : plus de 90 C ou court-circuit) : 901 publié, dit (revue du shell 12, 3a)" bash -c '[ "$(cat "$1/zs/batterie")" = 901 ] && grep -q "SOUS la table (ADC 327" "$1/sortie"' _ "$T"
tour 0
attendu oui "ADC 0 (court-circuit franc) : 901 publié" test "$(cat "$T/zs/batterie")" = 901
tour 1608
tour 3690
attendu oui "ADC 3690 (au-dessus : moins de -20 C ou sonde absente) : fichier effacé" test ! -e "$T/zs/batterie"
tour 1608
tour 1608 FD_PRET=200
attendu oui "conversion qui ne finit pas (100 lectures de DAT) : fichier effacé, dit, INT_ST acquitté, verrou rendu" bash -c \
	'[ ! -e "$1/zs/batterie" ] && grep -q "pas de conversion" "$1/sortie" && [ "$(grep -c "^r 0x15c40008" "$2")" = 100 ] &&
	 [ "$(tail -n 1 "$2")" = "w 0x15c40014 0x1" ] && [ ! -e "$1/run/adc.lock" ]' _ "$T" "$FD_LOG"
tour 1608
echo $$ > "$T/run/adc.lock"	# un détenteur vivant (ce test)
tour 1608
attendu oui "verrou tenu par un vivant : aucun accès à l'ADC, fichier effacé, verrou laissé à son détenteur" bash -c \
	'[ ! -s "$2" ] && [ ! -e "$1/zs/batterie" ] && [ "$(cat "$1/run/adc.lock")" = "$3" ]' _ "$T" "$FD_LOG" "$$"
bash -c 'echo $$ > "$1/run/adc.lock"' _ "$T"	# un détenteur mort
tour 1608
attendu oui "verrou laissé par un mort : repris, valeur publiée, verrou rendu" bash -c \
	'[ "$(cat "$1/zs/batterie")" = 350 ] && [ ! -e "$1/run/adc.lock" ]' _ "$T"
rm -f "$T"/run/adc.lock.mort.*
# CON2 illisible (devmem tué) : aucune écriture
sed -i 's|^0x15c40004) echo 0x00000003 ;;.*|0x15c40004) : ;;|' "$T/bin/devmem"
tour 1608
attendu oui "CON2 illisible : aucune écriture dans l'ADC, fichier effacé, verrou rendu" bash -c \
	'! grep -q "^w " "$2" && [ ! -e "$1/zs/batterie" ] && [ ! -e "$1/run/adc.lock" ]' _ "$T" "$FD_LOG"
sed -i 's|^0x15c40004) : ;;|0x15c40004) echo 0x00000003 ;;|' "$T/bin/devmem"
# arrêt par TERM pendant le sommeil : sortie rapide, verrou absent
echo 1608 > "$FD_BRUT"
env PATH="$T/bin:$PATH" ZS_DIR="$T/zs" ZS_PERIODE=30 sh "$T/zsonde" > "$T/sortie" 2>&1 &
pid=$!
for _ in $(seq 50); do [ -e "$T/zs/batterie" ] && break; sleep 0.1; done
sleep 0.3; kill -TERM "$pid"; d=$SECONDS; wait "$pid" 2>/dev/null || true
attendu oui "TERM pendant l'attente : arrêt en moins de 3 s, verrou absent" bash -c '[ "$1" -lt 3 ] && [ ! -e "$2/run/adc.lock" ]' _ "$((SECONDS - d))" "$T"
pkill -f "sleep 30" -P "$pid" 2>/dev/null || true
attendu non "sans dossier de publication : arrêt avec une erreur" env PATH="$T/bin:$PATH" ZS_DIR="$T/absent" ZS_TOURS=1 sh "$T/zsonde"

echo "== le fragment de la couche"
die() { echo "arrêt : $*" >&2; exit 1; }
step() { :; }
# shellcheck source=fragments-b1lte.sh
. "$SRC/scripts/fragments-b1lte.sh"
F=$DEV/couche.d/10-sonde.sh
attendu oui "10-sonde.sh : forme acceptée" fragments_couche_verifier "$F"
# shellcheck disable=SC1090
. "$F"
racine() {	# racine DOSSIER : les vrais fichiers de la surcouche, posés comme layer.sh
	local r=$1; rm -rf --one-file-system "${r:?}"
	mkdir -p "$r/usr/local/sbin" "$r/etc/systemd/system"
	cp "$ZS" "$DEV/overlay/usr/local/sbin/zchaleur-b1lte" "$r/usr/local/sbin/"
	cp "$DEV/overlay/etc/systemd/system/zsonde-b1lte.service" "$r/etc/systemd/system/"
	chmod 644 "$r/usr/local/sbin/zsonde-b1lte"
	(
		R=$r S=$r/etc/systemd/system
		dans_R() { :; }
		want() { t=$1; shift; mkdir -p "$S/$t.wants"; for u; do ln -sfT "/etc/systemd/system/$u.service" "$S/$t.wants/$u.service"; done; }
		pose_sonde
	)
}
racine "$T/r"
attendu oui "pose puis contrôle sur les vrais fichiers" controle_sonde "$T/r"
attendu oui "la pose rend le programme exécutable et l'active" bash -c '[ -x "$1/usr/local/sbin/zsonde-b1lte" ] && [ -L "$1/etc/systemd/system/multi-user.target.wants/zsonde-b1lte.service" ]' _ "$T/r"
piege() {	# piege DESCRIPTION FICHIER SED : la racine, un fichier modifié, doit être refusée
	racine "$T/p"
	sed -i "$3" "$T/p/$2"
	cmp -s "$T/r/$2" "$T/p/$2" && die "piège sans effet : $1"
	attendu non "$1" controle_sonde "$T/p"
}
P=usr/local/sbin/zsonde-b1lte
# shellcheck disable=SC2016
{
piege "une écriture ajoutée dans un autre registre" $P '$a devmem 0x15c40010 32 1'
piege "une autre adresse de base" $P 's/^ADC=0x15c40000$/ADC=0x15c50000/'
piege "une seconde adresse" $P '$a ADC=0x10000000'
piege "un autre canal" $P 's/^\tlire_adc 4$/\tlire_adc 3/'
piege "un second canal lu" $P 's/^\tlire_adc 4$/\tlire_adc 4; lire_adc 3/'
piege "départ de la conversion avec une autre valeur" $P 's/devmem \$ADC 32 \$(( c1 | 1 ))/devmem $ADC 32 $(( c1 | 3 ))/'
piege "un accès I2C" $P '$a i2cset -y 5 0x69 0xb7 0'
piege "une écriture dans /sys" $P '$a echo 1 > /sys/class/x'
}
piege "unité sans la limite de capacités" etc/systemd/system/zsonde-b1lte.service 's/^CapabilityBoundingSet=CAP_SYS_RAWIO$/CapabilityBoundingSet=~/'
piege "unité qui lance autre chose" etc/systemd/system/zsonde-b1lte.service 's|^ExecStart=.*|ExecStart=/usr/local/bin/zchg|'
piege "garde qui ne lit plus la sonde" usr/local/sbin/zchaleur-b1lte "s|^SONDE = E('ZC_SONDE', '/run/zsonde/batterie')|SONDE = E('ZC_SONDE', '/run/autre')|"
piege "garde avec un accès au matériel" usr/local/sbin/zchaleur-b1lte '$a os.system("devmem 0x15c40000")'
racine "$T/p"; rm "$T/p/etc/systemd/system/multi-user.target.wants/zsonde-b1lte.service"
attendu non "non activé" controle_sonde "$T/p"
racine "$T/p"; chmod 644 "$T/p/$P"
attendu non "non exécutable" controle_sonde "$T/p"
attendu oui "controle_chaleur de layer.sh accepte toujours la garde" bash -c \
	'sed -n "/^controle_chaleur() {\$/,/^}\$/p" "$1" > "$2/cc.sh" && . "$2/cc.sh" && mkdir -p "$2/r/etc/systemd/system/multi-user.target.wants" &&
	 cp "$3/overlay/etc/systemd/system/zchaleur-b1lte.service" "$2/r/etc/systemd/system/" && chmod 755 "$2/r/usr/local/sbin/zchaleur-b1lte" &&
	 ln -sfT /etc/systemd/system/zchaleur-b1lte.service "$2/r/etc/systemd/system/multi-user.target.wants/zchaleur-b1lte.service" && controle_chaleur "$2/r"' _ "$DEV/layer.sh" "$T" "$DEV"

echo "== la garde (test-zchaleur-b1lte.py)"
if python3 -I "$SRC/scripts/test-zchaleur-b1lte.py" > "$T/garde.log" 2>&1; then r=oui; else r=non; fi
grep -E '^(KO|==) ' "$T/garde.log" | sed 's/^/    /' || true
n=$(sed -n 's/^== \([0-9]*\) OK, 0 KO$/\1/p' "$T/garde.log")
attendu oui "test-zchaleur-b1lte.py : ${n:-?} OK, 0 KO" test "$r" = oui -a -n "$n"

echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]

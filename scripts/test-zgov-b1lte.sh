#!/bin/bash
# test-zgov-b1lte.sh : test à vide de zgov-b1lte (surcouche,
# /usr/local/sbin/zgov-b1lte), de son unité et de controle_gov (layer.sh), sur
# le PC, sans téléphone. Écrit pour ztOS beyond1lte, 2026-12-03 (voie A de
# docs/etudes/etude-dvfs.md, marche D0).
#
# Lancement (WSL, depuis la racine du dépôt) :
#   bash scripts/test-zgov-b1lte.sh
# Il faut : bash, dash, sed, awk, coreutils. Quelques secondes.
#
# Principe : des relevés de /proc/stat rejoués (un fichier par passe, ZV_STAT
# = dossier), un faux /run et un faux /etc/ztos dans un dossier temporaire.
# Simulation : zgov-b1lte appelle le VRAI zacpm-b1lte (copie redirigée, sous
# dash), avec un faux devmem qui note tout appel : il ne doit y en avoir
# aucun, même avec /etc/ztos/dvfs.on (ZACPM_DVFS_DRY=1). Mode on : un faux
# zacpm-b1lte note les requêtes et rend le code voulu (0, 2, 1, 3).
#
# Cas : modes et interrupteur ; repos (planchers) ; montée immédiate ;
# descente après 4 passes calmes, pas avant ; charge moyenne (1,25 x f x
# charge) ; chaleur (mid, big, g3d au plancher, little libre) ; G3D publié
# par zgpu-b1lte ; mode on sans zboot.dvfs=on (reste en simulation) ; refus
# noté une fois ; pas de réponse et PLL non conforme : arrêt ; gov.off en
# route ; DVFS coupée (zboot.dvfs=off) ; aucun accès matériel direct dans le
# code. Puis l'unité et controle_gov, extrait TEL QUEL de layer.sh, sur une
# racine posée par le VRAI bloc de layer.sh, puis sur des pièges.
set -u
cd "$(dirname "$0")/.."
SRC=$PWD
D=$SRC/devices/samsung-beyond1lte
G=$D/overlay/usr/local/sbin/zgov-b1lte
U=$D/overlay/etc/systemd/system/zgov-b1lte.service
L=$D/layer.sh
Z=$SRC/kernel/beyond1lte/zacpm-b1lte.sh
[ -f "$G" ] && [ -f "$Z" ] && [ -f "$U" ] || { echo "zgov-b1lte, son unité ou zacpm-b1lte.sh introuvable" >&2; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
mkdir -p "$T/bin"
printf '#!/bin/sh\necho "DEVMEM $*" >> %s/devmem.log\necho 0x00000000\n' "$T" > "$T/bin/devmem"
printf '#!/bin/sh\n:\n' > "$T/bin/usleep"
sed -e "s#/proc/cmdline#$T/cmdline#; s#> /dev/kmsg#>> $T/kmsg#; s#/run/#$T/run/#g; s#/etc/ztos#$T/conf#g" "$Z" > "$T/z.sh"
printf '#!/bin/sh\nexec dash %s/z.sh "$@"\n' "$T" > "$T/bin/zacpm-vrai"
# faux zacpm (mode on) : « dvfs mode » rend $T/dvfs-mode ; « dvfs table »
# rend des niveaux fixes ; « dvfs set G F » note la requête et rend le code de
# $T/rc-G (0 par défaut) ; $T/off-au-set : crée gov.off à la première requête
cat > "$T/bin/zacpm-faux" <<EOS
#!/bin/sh
case "\$2" in
mode) cat $T/dvfs-mode ;;
table) if [ -f $T/table ]; then cat $T/table
	else printf '%s\n' "PERMIS little 442 598 1053" "PERMIS mid 507 832 1222" "PERMIS big 520 832 1378" "PERMIS g3d 156 260 572"; fi ;;
set) echo "SET \$3 \$4 dry=\${ZACPM_DVFS_DRY:-}" >> $T/set.log
	[ -e $T/off-au-set ] && : > $T/conf/gov.off
	[ "\$3 \$4" = "\$(cat $T/eco-apres 2>/dev/null)" ] && printf 'mode=economie\nscreen=on\nmouvement=0\n' > $T/run/zenergie-b1lte
	rc=0; [ -f $T/rc-\$3 ] && rc=\$(cat $T/rc-\$3)
	echo "zacpm faux : \$3 \$4 code \$rc"; exit \$rc ;;
esac
EOS
chmod +x "$T"/bin/*

OK=0 KO=0
pass() { echo "OK  $1"; OK=$((OK + 1)); }
fail() { echo "KO  $1"; KO=$((KO + 1)); }

neuf() {
	rm -rf "${T:?}/run" "${T:?}/conf" "${T:?}/stat"
	mkdir -p "$T/run" "$T/conf" "$T/stat"
	echo "console=tty0" > "$T/cmdline"
	: > "$T/devmem.log"; : > "$T/set.log"; : > "$T/kmsg"; rm -f "$T"/rc-* "$T/off-au-set" "$T/table" "$T/eco-apres"
	echo dry > "$T/dvfs-mode"
	echo "100.00 50.00" > "$T/uptime"
	N=0
	for c in 0 1 2 3 4 5 6 7; do eval "J_$c=0"; done
}
# releve B0 B1 … B7 : une passe de 100 jiffies par cœur, Bn % occupé
releve() {
	local c=0 b l="cpu  0 0 0 0 0 0 0 0 0 0"
	{
		echo "$l"
		for b in "$@"; do
			eval "J_$c=\$((J_$c + 1))"
			eval "k=\$J_$c"
			# user = somme des occupations, idle = le reste (cumulés)
			eval "U_$c=\$((\${U_$c:-0} + b))"
			eval "u=\$U_$c"
			echo "cpu$c $u 0 0 $((k * 100 - u)) 0 0 0 0 0 0"
			c=$((c + 1))
		done
		echo "intr 0"
	} > "$T/stat/$N"
	N=$((N + 1))
}
repos() { releve 2 2 2 2 2 2 2 2; }
# zg MODE_ZACPM : lance « zgov-b1lte run » ; sortie dans $T/out, code dans RC
zg() {
	local za=$T/bin/zacpm-vrai
	[ "${1:-}" = faux ] && za=$T/bin/zacpm-faux
	for c in 0 1 2 3 4 5 6 7; do unset "U_$c"; done
	PATH="$T/bin:$PATH" ZV_CMDLINE=$T/cmdline ZV_CONF=$T/conf ZV_RUN=$T/run ZV_STAT=$T/stat \
		ZV_ZACPM=$za ZV_KMSG=$T/kmsg ZV_UPTIME=$T/uptime ZV_PAUSE=0 timeout 60 bash "$G" run > "$T/out" 2>&1
	RC=$?
}
# energie MODE [MOUVEMENT] : la publication de zenergie-b1lte
energie() { printf 'mode=%s\nscreen=on\nmouvement=%s\n' "$1" "${2:-0}" > "$T/run/zenergie-b1lte"; }
# large : une table plus large que les plafonds d'aujourd'hui (plafonds relevés, D5-D6)
large() {
	printf '%s\n' "PERMIS little 442 598 1053 1456 1950" "PERMIS mid 507 832 1222 1768 2210" \
		"PERMIS big 520 832 1378 1768 2080" "PERMIS g3d 156 260 572 702" > "$T/table"
}
has() { grep -qF -- "$1" "$T/out"; }
nb() { grep -cF -- "$1" "$T/out"; }
sans_devmem() { [ ! -s "$T/devmem.log" ]; }

echo "--- modes"
neuf
m() { PATH="$T/bin:$PATH" ZV_CMDLINE=$T/cmdline ZV_CONF=$T/conf bash "$G" mode; }
[ "$(m)" = simulation ] && pass "défaut : simulation" || fail "défaut : $(m)"
: > "$T/conf/gov.on"; [ "$(m)" = on ] && pass "gov.on : on" || fail "gov.on : $(m)"
echo "console=tty0 zboot.gov=off" > "$T/cmdline"; [ "$(m)" = off ] && pass "zboot.gov=off l'emporte sur gov.on" || fail "off : $(m)"
echo "console=tty0" > "$T/cmdline"; : > "$T/conf/gov.off"; [ "$(m)" = off ] && pass "gov.off l'emporte sur gov.on" || fail "gov.off : $(m)"
repos; repos; zg
[ "$RC" = 0 ] && has "desactive" && [ ! -s "$T/set.log" ] && sans_devmem && [ ! -e "$T/run/zgov-b1lte" ] &&
	pass "off : rien lancé, rien publié" || fail "off : $(cat "$T/out")"
neuf; PATH="$T/bin:$PATH" bash "$G" > "$T/out" 2>&1; [ $? = 2 ] && has "usage" && pass "sans argument : usage, code 2" || fail "usage"

echo "--- simulation, avec le vrai zacpm-b1lte"
neuf; : > "$T/conf/dvfs.on"	# même ainsi : ZACPM_DVFS_DRY=1, aucun accès
repos; repos; repos; zg
[ "$RC" = 0 ] && has "fin des releves" && pass "fin des relevés : code 0" || fail "code $RC : $(cat "$T/out")"
has "little : niveaux permis 442 598 715 832 949 1053 MHz" && has "g3d : niveaux permis 156 200 260 325 377 433 572 MHz" &&
	pass "niveaux permis lus par zacpm-b1lte dvfs table" || fail "niveaux : $(cat "$T/out")"
has "little ? -> 442 MHz (charge 2 %) ; SIMULATION, rien envoye a l'APM" && has "mid ? -> 507 MHz" && has "big ? -> 520 MHz" &&
	pass "repos : les trois grappes au plancher" || fail "repos : $(cat "$T/out")"
[ "$(nb "MHz (charge")" = 3 ] && pass "une seule requête par grappe (rien de plus au repos)" || fail "requêtes : $(nb "MHz (charge")"
! has "g3d ?" && pass "sans zgpu-b1lte.g3d : aucune requête pour le G3D" || fail "g3d demandé"
sans_devmem && pass "dvfs.on présent : aucun appel à devmem (ZACPM_DVFS_DRY=1)" || fail "devmem : $(cat "$T/devmem.log")"
[ "$(cat "$T/run/zgov-b1lte")" = "$(printf 'mode=simulation\nenergie=standard\nlittle=442\nmid=507\nbig=520\ng3d=')" ] &&
	pass "publié dans run/zgov-b1lte" || fail "publication : $(cat "$T/run/zgov-b1lte")"
[ -z "$(ls "$T/run" | grep -v '^zgov-b1lte\(\.temps\)\?$')" ] && pass "verrou de zacpm libéré, rien d'autre dans run" || fail "run : $(ls "$T/run")"
grep -q "zgov-b1lte\[simulation\]" "$T/kmsg" && pass "messages aussi dans kmsg" || fail "kmsg"

echo "--- montée immédiate, descente après 4 passes calmes"
neuf; repos; repos; releve 2 2 2 2 2 2 95 2; repos; repos; repos; zg
has "big 520 -> 1378 MHz (charge 95 %)" && pass "big à 95 % : plafond tout de suite" || fail "montée : $(cat "$T/out")"
! has "big 1378 ->" && pass "3 passes calmes : pas de descente" || fail "descente trop tôt"
neuf; repos; repos; releve 2 2 2 2 2 2 95 2; repos; repos; repos; repos; zg
has "big 1378 -> 520 MHz (charge 2 %, 4 passes calmes)" && pass "4e passe calme : descente" || fail "descente : $(cat "$T/out")"
neuf; repos; repos; releve 2 2 2 2 2 2 95 2; repos; repos; releve 2 2 2 2 2 2 95 2; repos; repos; repos; zg
[ "$(nb "big 1378 ->")" = 0 ] && pass "une passe chargée remet le compte à zéro" || fail "compte : $(cat "$T/out")"
neuf; repos; releve 2 2 2 2 50 2 2 2; zg
has "mid ? -> 832 MHz (charge 50 %)" && pass "mid à 50 % : 1,25 x 1222 x 0,5 = 764 -> 832" || fail "charge moyenne : $(cat "$T/out")"
neuf; repos; releve 2 2 2 2 50 2 2 2; releve 2 2 2 2 60 2 2 2; zg
! has "mid 832 ->" && pass "puis 60 % à 832 MHz : 624 voulu, 832 gardé (une seule passe calme)" || fail "60 % : $(cat "$T/out")"

echo "--- chaleur (zthermal HARD)"
neuf; : > "$T/run/zthermal.hot"; echo 572 > "$T/run/zgpu-b1lte.g3d"
repos; releve 95 2 2 2 95 2 95 2; zg
has "zthermal HARD" && has "mid ? -> 507 MHz (chaleur)" && has "big ? -> 520 MHz (chaleur)" && has "g3d ? -> 156 MHz (chaleur)" &&
	pass "HOT : mid, big et g3d au plancher malgré la charge" || fail "chaleur : $(cat "$T/out")"
has "little ? -> 1053 MHz (charge 95 %)" && pass "HOT : little libre (1053)" || fail "little : $(cat "$T/out")"
# la chaleur arrive juste après la montée de big (le vrai zacpm, puis
# zthermal.hot posé) : big redescend à la passe suivante, sans les 4 passes
printf '#!/bin/sh\ndash %s/z.sh "$@"; r=$?\n[ "$3 $4" = "big 1378" ] && : > %s/run/zthermal.hot\nexit $r\n' "$T" "$T" > "$T/bin/zacpm-chaud"
chmod +x "$T/bin/zacpm-chaud"
neuf; repos; repos; releve 2 2 2 2 2 2 95 2; releve 2 2 2 2 2 2 95 2
PATH="$T/bin:$PATH" ZV_CMDLINE=$T/cmdline ZV_CONF=$T/conf ZV_RUN=$T/run ZV_STAT=$T/stat \
	ZV_ZACPM=$T/bin/zacpm-chaud ZV_KMSG=$T/kmsg ZV_PAUSE=0 bash "$G" run > "$T/out" 2>&1
has "big 520 -> 1378 MHz (charge 95 %)" && has "big 1378 -> 520 MHz (chaleur)" && ! has "passes calmes)" &&
	pass "HOT en route : big du plafond au plancher à la passe suivante" || fail "HOT en route : $(cat "$T/out")"

echo "--- G3D publié par zgpu-b1lte"
for v in "572 572" "600 572" "300 260" "100 156"; do
	set -- $v
	neuf; echo "$1" > "$T/run/zgpu-b1lte.g3d"; repos; repos; zg
	has "g3d ? -> $2 MHz (zgpu-b1lte)" && pass "zgpu-b1lte veut $1 : $2 demandé" || fail "g3d $1 : $(cat "$T/out")"
done
neuf; echo "abc" > "$T/run/zgpu-b1lte.g3d"; repos; repos; zg
has "zgpu-b1lte.g3d illisible" && ! has "g3d ?" && pass "valeur illisible : ignorée" || fail "illisible : $(cat "$T/out")"

echo "--- mode on (faux zacpm-b1lte)"
neuf; : > "$T/conf/gov.on"; repos; repos; zg faux
has "mais zacpm-b1lte est en mode DVFS « dry »" && has "SIMULATION, rien envoye" && grep -q "dry=1" "$T/set.log" &&
	pass "gov.on sans zboot.dvfs=on : reste en simulation (double clé)" || fail "double clé : $(cat "$T/out")"
neuf; : > "$T/conf/gov.on"; echo on > "$T/dvfs-mode"; repos; repos; zg faux
has "little ? -> 442 MHz (charge 2 %)" && ! has "SIMULATION" && [ "$(grep -c 'dry=$' "$T/set.log")" = 3 ] &&
	pass "on : trois requêtes, sans ZACPM_DVFS_DRY" || fail "on : $(cat "$T/out") $(cat "$T/set.log")"
grep -q "zgov-b1lte\[on\]" "$T/kmsg" && grep -qx "mode=on" "$T/run/zgov-b1lte" && pass "on : annoncé et publié" || fail "on publié"
neuf; : > "$T/conf/gov.on"; echo on > "$T/dvfs-mode"; echo 2 > "$T/rc-big"; repos; repos; repos; repos; zg faux
[ "$(grep -c "SET big" "$T/set.log")" = 1 ] && has "big 520 MHz (charge 2 %) : REFUSE par zacpm-b1lte" && [ "$RC" = 0 ] &&
	pass "refus (2) : noté une fois, pas répété, le gouverneur continue" || fail "refus : $(cat "$T/set.log")"
for code in 1 3; do
	neuf; : > "$T/conf/gov.on"; echo on > "$T/dvfs-mode"; echo $code > "$T/rc-mid"; repos; repos; repos; zg faux
	[ "$RC" = 1 ] && has "ARRET : mid 507 MHz : zacpm-b1lte rend $code" && [ -s "$T/run/zgov-b1lte.arret" ] &&
		! grep -q "SET big" "$T/set.log" && pass "code $code : arrêt, zgov-b1lte.arret, plus aucune requête" || fail "code $code : $(cat "$T/out")"
done
neuf; : > "$T/conf/gov.on"; echo on > "$T/dvfs-mode"; : > "$T/off-au-set"; repos; repos; repos; repos; zg faux
[ "$RC" = 0 ] && has "gov.off ou zboot.gov=off : arret" && [ "$(grep -c SET "$T/set.log")" = 3 ] &&
	pass "gov.off posé en route : arrêt à la passe suivante" || fail "gov.off en route : $(cat "$T/out")"

echo "--- mode d'énergie (E3, publication de zenergie-b1lte)"
neuf; repos; repos; zg
has "pas de $T/run/zenergie-b1lte : mode d'energie standard" && pass "sans publication : standard, noté" || fail "sans publication : $(cat "$T/out")"
neuf; echo "mode=turbo" > "$T/run/zenergie-b1lte"; repos; repos; zg
has "mode d'energie ? -> standard" && grep -qx energie=standard "$T/run/zgov-b1lte" && pass "mode illisible : standard" || fail "illisible : $(cat "$T/out")"
# plafonds : table large, tout à 95 %, zgpu-b1lte veut 702
for v in "economie 1053 1222 1378 156" "standard 1950 2210 2080 572" "performance 1950 2210 2080 702"; do
	set -- $v
	neuf; large; energie "$1"; echo 702 > "$T/run/zgpu-b1lte.g3d"; repos; releve 95 2 2 2 95 2 95 2; zg faux
	has "little ? -> $2 MHz (charge 95 %)" && has "mid ? -> $3 MHz" && has "big ? -> $4 MHz" && has "g3d ? -> $5 MHz" &&
		grep -qx "energie=$1" "$T/run/zgov-b1lte" && pass "$1, 95 % : $2 / $3 / $4 MHz, G3D $5 MHz" || fail "$1 : $(cat "$T/out")"
done
neuf; large; energie economie; echo 260 > "$T/run/zgpu-b1lte.g3d"; repos; repos; zg faux
has "g3d ? -> 156 MHz (zgpu-b1lte, mode economie)" && pass "économie : G3D à 156 même si zgpu-b1lte veut 260" || fail "g3d éco : $(cat "$T/out")"
neuf; large; energie standard; echo 260 > "$T/run/zgpu-b1lte.g3d"; repos; repos; zg faux
has "g3d ? -> 260 MHz (zgpu-b1lte)" && pass "standard : zgpu-b1lte sous le plafond, suivi" || fail "g3d std : $(cat "$T/out")"
# planchers
neuf; large; energie performance; repos; repos; zg faux
has "little ? -> 1053 MHz (charge 2 %)" && has "mid ? -> 507 MHz" && pass "performance au repos : little à 1053 (plancher relevé), mid au plancher" || fail "plancher perf : $(cat "$T/out")"
neuf; large; energie economie; repos; repos; zg faux
has "little ? -> 442 MHz (charge 2 %)" && pass "économie au repos : little au plancher" || fail "plancher éco : $(cat "$T/out")"
# marge : mid à 65 % (table d'aujourd'hui, mid 507 832 1222)
neuf; energie standard; repos; releve 2 2 2 2 65 2 2 2; zg faux
has "mid ? -> 1222 MHz (charge 65 %)" && pass "standard, mid à 65 % : 1,25 x 1222 x 0,65 = 993 -> 1222" || fail "marge std : $(cat "$T/out")"
neuf; energie economie; repos; releve 2 2 2 2 65 2 2 2; zg faux
has "mid ? -> 832 MHz (charge 65 %)" && pass "économie, mid à 65 % : 1,00 x 1222 x 0,65 = 794 -> 832" || fail "marge éco : $(cat "$T/out")"
neuf; energie standard; repos; releve 2 2 2 2 2 2 2 92; zg faux
has "big ? -> 1378 MHz (charge 92 %)" && pass "standard, big à 92 % : plafond (seuil 90 %)" || fail "saut std : $(cat "$T/out")"
neuf; large; energie economie; repos; releve 2 2 2 2 2 2 2 92; zg faux
has "big ? -> 1378 MHz (charge 92 %)" && ! has "big ? -> 2080" && pass "économie, big à 92 % : sous le seuil de 95 %, 1,00 x 1378 x 0,92 -> 1378 (plafond du mode)" || fail "saut éco : $(cat "$T/out")"
# descente : 2 passes en économie, 8 en performance
calme() { local i; for ((i = 0; i < $1; i++)); do repos; done; }
neuf; energie economie; repos; repos; releve 2 2 2 2 2 2 95 2; calme 2; zg faux
has "big 1378 -> 520 MHz (charge 2 %, 2 passes calmes)" && pass "économie : descente après 2 passes calmes" || fail "desc éco : $(cat "$T/out")"
neuf; energie performance; repos; repos; releve 2 2 2 2 2 2 95 2; calme 7; zg faux
! has "big 1378 ->" && pass "performance : 7 passes calmes, pas de descente" || fail "desc perf 7 : $(cat "$T/out")"
neuf; energie performance; repos; repos; releve 2 2 2 2 2 2 95 2; calme 8; zg faux
has "big 1378 -> 520 MHz (charge 2 %, 8 passes calmes)" && pass "performance : descente à la 8e" || fail "desc perf 8 : $(cat "$T/out")"
# changement de mode en route : big à 2080 en standard, puis économie -> 1378 tout de suite
neuf; large; energie standard; echo "big 2080" > "$T/eco-apres"; repos; repos; releve 2 2 2 2 2 2 95 2; releve 2 2 2 2 2 2 95 2; zg faux
has "big 520 -> 2080 MHz (charge 95 %)" && has "mode d'energie standard -> economie" && has "big 2080 -> 1378 MHz (charge 95 %, mode economie)" &&
	pass "standard -> économie en route : big ramené à 1378 à la passe suivante" || fail "en route : $(cat "$T/out")"
# animation (motion du shell) : uptime 100,00 s
neuf; large; energie standard 101000; repos; repos; zg faux
has "little ? -> 1053 MHz (charge 2 %)" && has "mid ? -> 507 MHz" && pass "standard, animation : little au niveau de S-Boot, le reste libre" || fail "anim std : $(cat "$T/out")"
neuf; large; energie standard 99000; repos; repos; zg faux
has "little ? -> 442 MHz (charge 2 %)" && pass "standard, animation finie : little libre" || fail "anim finie : $(cat "$T/out")"
neuf; large; energie performance 101000; repos; repos; zg faux
has "little ? -> 1950 MHz" && has "mid ? -> 2210 MHz" && has "big ? -> 2080 MHz" && pass "performance, animation : toutes les grappes au plafond" || fail "anim perf : $(cat "$T/out")"
neuf; large; energie economie 101000; repos; repos; zg faux
has "little ? -> 442 MHz (charge 2 %)" && pass "économie, animation : ignorée" || fail "anim éco : $(cat "$T/out")"
# la chaleur l'emporte sur le mode
neuf; large; energie performance 101000; : > "$T/run/zthermal.hot"; echo 702 > "$T/run/zgpu-b1lte.g3d"; repos; repos; zg faux
has "mid ? -> 507 MHz (chaleur)" && has "big ? -> 520 MHz (chaleur)" && has "g3d ? -> 156 MHz (chaleur)" && has "little ? -> 1950 MHz" &&
	pass "chaleur en performance (animation) : mid, big, g3d au plancher ; little libre" || fail "chaleur perf : $(cat "$T/out")"
# avec le vrai zacpm-b1lte (simulation) : toutes les requêtes restent dans la liste blanche
for m in economie standard performance; do
	neuf; energie "$m" 101000; echo 702 > "$T/run/zgpu-b1lte.g3d"; repos; releve 95 95 95 95 95 95 95 95; repos; zg
	! has "REFUSE" && sans_devmem && [ "$RC" = 0 ] && pass "$m, vrai zacpm-b1lte : aucun refus, aucun devmem" || fail "$m vrai : $(cat "$T/out")"
done
grep -qF 'ZV_UPTIME=${ZV_UPTIME:-/proc/uptime}' "$G" && ! grep -v '^[[:space:]]*#' "$G" | grep -qE '> *"?\$ZV_RUN/zenergie' &&
	pass "zgov-b1lte lit la publication, ne l'écrit jamais" || fail "publication écrite"

echo "--- temps par niveau (dvfs-051) et ZV_G3D=0"
# horloge N : une valeur de /proc/uptime par passe, 100, 101, 102… s (ZV_UPTIME = dossier)
horloge() { local i; mkdir -p "$T/up"; rm -f "$T"/up/*; for ((i = 0; i < $1; i++)); do echo "$((100 + i)).00 0.00" > "$T/up/$i"; done; }
zgu() {	# comme zg, avec l'horloge par passe ; ZG3D : valeur de ZV_G3D (vide : 1)
	local za=$T/bin/zacpm-vrai
	[ "${1:-}" = faux ] && za=$T/bin/zacpm-faux
	PATH="$T/bin:$PATH" ZV_CMDLINE=$T/cmdline ZV_CONF=$T/conf ZV_RUN=$T/run ZV_STAT=$T/stat ZV_G3D=${ZG3D:-1} \
		ZV_ZACPM=$za ZV_KMSG=$T/kmsg ZV_UPTIME=$T/up ZV_PAUSE=0 timeout 60 bash "$G" run > "$T/out" 2>&1
	RC=$?
}
neuf; horloge 5; repos; repos; repos; repos; repos; zgu
[ "$(cat "$T/run/zgov-b1lte.temps")" = "$(printf 'big 520 3000\nlittle 442 3000\nmid 507 3000')" ] &&
	pass "repos, 5 passes d'une seconde : 3 s au plancher par grappe (la passe 1 demande, rien avant)" || fail "temps repos : $(cat "$T/run/zgov-b1lte.temps" 2>&1)"
neuf; horloge 5; repos; repos; releve 2 2 2 2 2 2 95 2; repos; repos; zgu
grep -qx "big 520 1000" "$T/run/zgov-b1lte.temps" && grep -qx "big 1378 2000" "$T/run/zgov-b1lte.temps" &&
	pass "montée de big à la passe 2 : 1 s à 520, puis 2 s à 1378" || fail "temps montée : $(cat "$T/run/zgov-b1lte.temps" 2>&1)"
neuf; horloge 3; echo 572 > "$T/run/zgpu-b1lte.g3d"; repos; repos; repos; zgu
grep -qx "g3d 572 1000" "$T/run/zgov-b1lte.temps" && pass "G3D demandé : compté aussi" || fail "temps g3d : $(cat "$T/run/zgov-b1lte.temps" 2>&1)"
neuf; mkdir -p "$T/up"; rm -f "$T"/up/*; echo "105.00 0" > "$T/up/0"; echo "105.00 0" > "$T/up/1"; echo "104.00 0" > "$T/up/2"; repos; repos; repos; zgu
grep -qx "little 442 0" "$T/run/zgov-b1lte.temps" && pass "horloge qui recule : 0, jamais négatif" || fail "recul : $(cat "$T/run/zgov-b1lte.temps" 2>&1)"
neuf; horloge 1; echo "vieux 1 1" > "$T/run/zgov-b1lte.temps"; repos; zgu
[ ! -e "$T/run/zgov-b1lte.temps" ] && pass "départ : l'ancien relevé des temps est effacé" || fail "ancien relevé : $(cat "$T/run/zgov-b1lte.temps")"
neuf; horloge 3; echo 572 > "$T/run/zgpu-b1lte.g3d"; : > "$T/conf/gov.on"; echo on > "$T/dvfs-mode"; repos; repos; repos; ZG3D=0 zgu faux
has "ZV_G3D=0 : aucune requete pour le G3D" && ! grep -q "SET g3d" "$T/set.log" && [ "$(grep -c SET "$T/set.log")" = 3 ] &&
	grep -qx "g3d=" "$T/run/zgov-b1lte" && ! grep -q "^g3d " "$T/run/zgov-b1lte.temps" &&
	pass "ZV_G3D=0, zgpu-b1lte publie 572 : trois requêtes (grappes), aucune pour le G3D" || fail "ZV_G3D=0 : $(cat "$T/out") $(cat "$T/set.log")"
neuf; horloge 3; echo 572 > "$T/run/zgpu-b1lte.g3d"; : > "$T/run/zthermal.hot"; repos; repos; ZG3D=0 zgu
! has "g3d ?" && has "mid ? -> 507 MHz (chaleur)" && pass "ZV_G3D=0 et chaleur : G3D toujours laissé" || fail "ZV_G3D=0 chaud : $(cat "$T/out")"

echo "--- code"
bash -n "$G" && pass "zgov-b1lte : syntaxe" || fail "syntaxe"
code=$(grep -v '^[[:space:]]*#' "$G")
! grep -qiE 'devmem|/dev/mem|i2c|modprobe|rmmod|> */sys' <<<"$code" && pass "aucun accès matériel direct (tout passe par zacpm-b1lte)" || fail "accès direct"
grep -qF 'ZACPM_DVFS_DRY=1 "$ZV_ZACPM"' <<<"$code" && pass "simulation : ZACPM_DVFS_DRY=1" || fail "ZACPM_DVFS_DRY"
neuf; : > "$T/conf/gov.on"; echo off > "$T/dvfs-mode"; repos; repos; zg faux
[ "$RC" = 0 ] && has "DVFS coupee" && [ ! -s "$T/set.log" ] && [ ! -e "$T/run/zgov-b1lte.arret" ] &&
	pass "gov.on mais DVFS coupée (zboot.dvfs=off) : rien, sans arrêt d'erreur" || fail "dvfs off : $(cat "$T/out")"

echo "--- unité et layer.sh (controle_gov)"
grep -qx 'ConditionPathExists=/etc/ztos/gov.on' "$U" && grep -qx 'ConditionPathExists=/etc/ztos/dvfs.on' "$U" &&
	pass "unité coupée tant que gov.on ET dvfs.on manquent" || fail "conditions de l'unité"
sed -n '/^# >>> controles-couche$/,/^# <<< controles-couche$/p' "$L" > "$T/f.sh"
grep -q '^controle_gov()' "$T/f.sh" || { echo "extraction ratée"; exit 1; }
# shellcheck disable=SC1090
. "$T/f.sh"
sed -n '/^# la DVFS (voie A de docs\/etudes\/etude-dvfs.md, décision de x13alx du 2026-12-03) :$/,/^ln -sfT .*zgov-b1lte.service"$/p' "$L" > "$T/bloc.sh"
[ "$(grep -c '' "$T/bloc.sh")" -ge 8 ] && grep -q '^chmod 755 ' "$T/bloc.sh" || { echo "bloc de layer.sh non trouvé"; exit 1; }
dans_R() { :; }
pas_lien() { local f; for f in "$@"; do [ ! -L "$f" ] || { echo "lien : $f"; exit 1; }; done; }
racine() {	# racine DOSSIER : fausse racine posée comme layer.sh (surcouche en 644, puis le bloc)
	local R=$1
	mkdir -p "$R/usr/local/sbin" "$R/etc/systemd/system" "$R/etc/ztos"
	install -m644 "$G" "$R/usr/local/sbin/zgov-b1lte"
	install -m644 "$U" "$R/etc/systemd/system/zgov-b1lte.service"
	# shellcheck disable=SC1090
	. "$T/bloc.sh"
}
attendu() {	# attendu oui|non DESCRIPTION COMMANDE…
	local a=$1 d=$2 r; shift 2
	if "$@"; then r=oui; else r=non; fi
	[ "$r" = "$a" ] && pass "$d (accepté : $r)" || fail "$d (accepté : $r, attendu $a)"
}
racine "$T/r0"
attendu oui "racine posée comme layer.sh" controle_gov "$T/r0"
attendu oui "racine posée deux fois (lien déjà là)" bash -c '. "$1"; dans_R() { :; }; pas_lien() { :; }; R=$2; . "$3"; controle_gov "$2"' _ "$T/f.sh" "$T/r0" "$T/bloc.sh"
# ztOS 0.5.1 : gov.on et dvfs.on posés d'office par le bloc
[ "$(cd "$T/r0/etc/ztos" && ls -A | paste -sd' ')" = "dvfs.on gov.on" ] && [ ! -s "$T/r0/etc/ztos/gov.on" ] && [ ! -s "$T/r0/etc/ztos/dvfs.on" ] &&
	[ "$(stat -c %a "$T/r0/etc/ztos/gov.on" "$T/r0/etc/ztos/dvfs.on" | paste -sd' ')" = "644 644" ] &&
	pass "le bloc pose gov.on et dvfs.on, vides, en 644, et rien d'autre" || fail "fichiers posés : $(ls -lA "$T/r0/etc/ztos")"
piege() { rm -rf "${T:?}/$1"; racine "$T/$1"; echo "$T/$1"; }
s=usr/local/sbin/zgov-b1lte u=etc/systemd/system/zgov-b1lte.service
p=$(piege m644); chmod 644 "$p/$s";                         attendu non "piège : zgov-b1lte non exécutable" controle_gov "$p"
p=$(piege lien); mv "$p/$s" "$p/etc/vrai"; ln -s /etc/vrai "$p/$s"; attendu non "piège : zgov-b1lte est un lien" controle_gov "$p"
p=$(piege devmem); echo 'devmem 0x15900000' >> "$p/$s";     attendu non "piège : accès direct à devmem" controle_gov "$p"
p=$(piege zacpm); sed -i 's#^ZV_ZACPM=.*#ZV_ZACPM=${ZV_ZACPM:-/tmp/zacpm}#' "$p/$s"; attendu non "piège : autre zacpm" controle_gov "$p"
p=$(piege sansdry); sed -i 's#ZACPM_DVFS_DRY=1 ##' "$p/$s";  attendu non "piège : simulation sans ZACPM_DVFS_DRY=1" controle_gov "$p"
p=$(piege sanscond); sed -i '/dvfs.on$/d' "$p/$u";         attendu non "piège : unité sans la condition dvfs.on" controle_gov "$p"
p=$(piege restart); sed -i 's/^Restart=no/Restart=on-failure/' "$p/$u"; attendu non "piège : redémarrage automatique" controle_gov "$p"
p=$(piege restart2); echo 'Restart=always' >> "$p/$u";      attendu non "piège : second Restart" controle_gov "$p"
p=$(piege unitlien); mv "$p/$u" "$p/etc/u"; ln -s /etc/u "$p/$u"; attendu non "piège : unité en lien" controle_gov "$p"
p=$(piege nonactive); rm "$p/etc/systemd/system/multi-user.target.wants/zgov-b1lte.service"; attendu non "piège : service non activé" controle_gov "$p"
p=$(piege govon); rm "$p/etc/ztos/gov.on";                  attendu non "piège : gov.on absent de l'image (0.5.1)" controle_gov "$p"
p=$(piege dvfson); rm "$p/etc/ztos/dvfs.on";                attendu non "piège : dvfs.on absent de l'image (0.5.1)" controle_gov "$p"
p=$(piege govplein); echo x > "$p/etc/ztos/gov.on";         attendu non "piège : gov.on non vide" controle_gov "$p"
p=$(piege dvfs600); chmod 600 "$p/etc/ztos/dvfs.on";        attendu non "piège : dvfs.on pas en 644" controle_gov "$p"
p=$(piege govlien); rm "$p/etc/ztos/gov.on"; ln -s /dev/null "$p/etc/ztos/gov.on"; attendu non "piège : gov.on est un lien" controle_gov "$p"
p=$(piege govoff); : > "$p/etc/ztos/gov.off";               attendu non "piège : gov.off dans l'image" controle_gov "$p"
p=$(piege plafonds); echo "big 2080" > "$p/etc/ztos/dvfs.plafonds"; attendu non "piège : dvfs.plafonds dans l'image" controle_gov "$p"
p=$(piege casse); ln -s /nulle/part "$p/etc/ztos/dvfs.read"; attendu non "piège : dvfs.read (lien cassé) dans l'image" controle_gov "$p"

echo "== $OK OK, $KO KO"
[ "$KO" = 0 ]

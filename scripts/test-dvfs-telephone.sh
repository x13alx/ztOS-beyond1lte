#!/bin/bash
# test-dvfs-telephone.sh : test à vide de scripts/telephone/dvfs.sh et de
# scripts/prepare-dvfs-b1lte.sh, sur le PC, sans téléphone. Écrit pour ztOS
# beyond1lte, 2026-12-06 (branche dvfs-051).
#
# Lancement (WSL, depuis la racine du dépôt) :
#   bash scripts/test-dvfs-telephone.sh
# Il faut : bash, dash, sed, awk, coreutils, procps (pkill). Environ 2 min
# (une « minute » de dvfs.sh dure 1 s ici).
#
# Principe : dvfs.sh tourne sous dash avec un faux sudo (qui lance la
# commande), un faux ztemp, systemctl, pgrep et uname, un faux /run, un faux
# /etc/ztos et un faux /run/zbatt. Le VRAI zgov-b1lte (la copie faite par
# prepare-dvfs-b1lte.sh) tourne en D4, sur le /proc/stat du PC. zacpm-b1lte
# est un faux : il tient la fréquence de chaque grappe, note chaque requête
# dans set.log et rend le code voulu (rc-GRAPPE-MHZ). Aucun devmem.
#
# Cas : préparation (empreintes) ; déroulé complet (ordre exact des
# requêtes, aucune avant le « oui », gouverneur en mode on sur /run,
# ZV_G3D=0, temps par fréquence, retours, fichiers retirés, FIN) ; « non »
# au D3 (rien d'écrit) ; « non » au D4 ; écart au départ (gov.on, dvfs.plafonds,
# câble branché, zacpm différent, niveau init) ; requête en échec (3) en D3 :
# plus aucune requête ; refus (2) : retour aux niveaux de S-Boot ; chaleur
# pendant l'essai B et pendant le gouverneur ; gouverneur arrêté seul.
set -u
cd "$(dirname "$0")/.."
SRC=$PWD
S=$SRC/scripts/telephone/dvfs.sh
P=$SRC/scripts/prepare-dvfs-b1lte.sh
[ -f "$S" ] && [ -f "$P" ] || { echo "dvfs.sh ou prepare-dvfs-b1lte.sh introuvable" >&2; exit 1; }
T=$(mktemp -d)
trap 'pkill -f "$T/A/zgov-b1lte run" 2>/dev/null; rm -rf "${T:?}"' EXIT
mkdir -p "$T/bin"

OK=0 KO=0
pass() { echo "OK  $1"; OK=$((OK + 1)); }
fail() { echo "KO  $1"; KO=$((KO + 1)); }

cat > "$T/bin/sudo" <<'EOF'
#!/bin/sh
while [ $# -gt 0 ]; do case $1 in -n) shift ;; -v) exit 0 ;; *) break ;; esac; done
[ "$*" = "tee /dev/kmsg" ] && { cat >/dev/null; exit 0; }
exec "$@"
EOF
cat > "$T/bin/ztemp" <<EOF
#!/bin/sh
cat $T/ztemp
[ "\${1:-}" = -a ] && echo "t0 40.0  t1 40.0" && echo "s1 39.0"
exit 0
EOF
cat > "$T/bin/systemctl" <<EOF
#!/bin/sh
f=$T/sc-\$2; [ -f "\$f" ] && cat "\$f" && exit 0
case \$2 in zboot-guards.service) echo active ;; *) echo inactive ;; esac
EOF
cat > "$T/bin/pgrep" <<'EOF'
#!/bin/sh
case "$2" in zthermal) exit 0 ;; esac
exec /usr/bin/pgrep "$@"
EOF
printf '#!/bin/sh\ncat %s/journal\n' "$T" > "$T/bin/journalctl"
cat > "$T/bin/uname" <<EOF
#!/bin/sh
case \$1 in -r) cat $T/noyau ;; -v) echo "#73 SMP PREEMPT" ;; *) /bin/uname "\$@" ;; esac
EOF
# faux zacpm-b1lte : $T/f-G = fréquence de G ; set.log ; rc-G-F ; chaud-apres
cat > "$T/bin/zacpm" <<EOF
#!/bin/sh
C=$T/conf
mode() { if [ -e \$C/dvfs.on ]; then echo on; elif [ -e \$C/dvfs.read ]; then echo read; else echo dry; fi; }
f() { cat $T/f-\$1 2>/dev/null || case \$1 in little) echo 1053 ;; mid) echo 1222 ;; big) echo 1378 ;; g3d) echo 156 ;; esac; }
[ "\$1" = dvfs ] || exit 2
case "\$2" in
mode) mode ;;
table) echo "zacpm[dvfs-\$(mode)]: DVFS LECTURE"
	cat $T/table
	[ -f $T/table-plus ] && cat $T/table-plus
	exit 0 ;;
etat) for g in little mid big g3d; do echo "zacpm[dvfs-\$(mode)]: \$g : PLL ..."; echo "FREQ \$g \$(f \$g)"; done ;;
set) [ "\$(mode)" = on ] || { echo "pas on"; exit 9; }
	echo "SET \$3 \$4" >> $T/set.log
	[ "\$3 \$4" = "\$(cat $T/chaud-apres 2>/dev/null)" ] && echo "LITTLE 45.0 C  MID 44.0 C  BIG 86.2 C  G3D 40.0 C  ISP 41.0 C" > $T/ztemp
	rc=0; [ -f $T/rc-\$3-\$4 ] && rc=\$(cat $T/rc-\$3-\$4)
	[ -f $T/rc-apres ] && [ \$(wc -l < $T/set.log) -ge \$(cat $T/rc-apres) ] && rc=3
	[ \$rc = 0 ] && { a=\$(f \$3); echo \$4 > $T/f-\$3; echo "zacpm[dvfs-on]: \$3 : \$a -> \$4 MHz (PLL relu \$4 MHz)"; echo "DEMANDE \$3 \$4 ok"; }
	[ \$rc = 0 ] || echo "zacpm[dvfs-on]: \$3 \$4 : code \$rc"
	exit \$rc ;;
esac
EOF
chmod +x "$T"/bin/*

TABLE='INIT little 1053
PERMIS little 442 598 715 832 949 1053
INIT mid 1222
PERMIS mid 507 832 1040 1222
INIT big 1378
PERMIS big 520 832 1144 1378
INIT g3d 156
PERMIS g3d 156 260 572'

echo "--- prepare-dvfs-b1lte.sh"
bash "$P" "$T/A" > "$T/prep.out" 2>&1 && [ -f "$T/A/zgov-b1lte" ] && [ -f "$T/A/dvfs.sh" ] &&
	[ "$(wc -l < "$T/A/SHA256SUMS")" = 3 ] && pass "dossier écrit : zgov-b1lte, dvfs.sh, SHA256SUMS (3 lignes)" || fail "prepare : $(cat "$T/prep.out")"
(cd "$T/A" && grep -v ' zacpm-b1lte$' SHA256SUMS | sha256sum -c --quiet) && pass "empreintes justes" || fail "empreintes"
cmp -s "$T/A/zgov-b1lte" devices/samsung-beyond1lte/overlay/usr/local/sbin/zgov-b1lte && cmp -s "$T/A/dvfs.sh" "$S" &&
	pass "copies identiques au dépôt" || fail "copies"
[ "$(awk '$2 == "zacpm-b1lte" { print $1 }' "$T/A/SHA256SUMS")" = "$(sha256sum kernel/beyond1lte/zacpm-b1lte.sh | cut -d' ' -f1)" ] &&
	pass "zacpm-b1lte : l'empreinte du dépôt (kernel/beyond1lte/zacpm-b1lte.sh)" || fail "empreinte zacpm"
# pour les essais : l'empreinte du faux zacpm
sed -i "s/^[0-9a-f]*  zacpm-b1lte\$/$(sha256sum "$T/bin/zacpm" | cut -d' ' -f1)  zacpm-b1lte/" "$T/A/SHA256SUMS"

# alive SECONDES... : le journal du noyau, une ligne « wdt: alive » à chacune
alive() {
	echo "[    3.100000] s10 unknown: zboot| wdt: reloading every 5 s; touch /run/zboot.nopet to let it fire" > "$T/journal"
	local x; for x; do printf '[%5d.123456] s10 unknown: zboot| wdt: alive, %d reloads\n' "$x" $((x / 5)) >> "$T/journal"; done
}
neuf() {
	pkill -f "$T/A/zgov-b1lte run" 2>/dev/null
	rm -rf "${T:?}/run" "${T:?}/conf" "${T:?}/bat"
	mkdir -p "$T/run" "$T/conf" "$T/bat"
	rm -f "$T"/f-* "$T"/rc-* "$T/set.log" "$T/chaud-apres" "$T/table-plus" "$T"/sc-* "$T/A/zgov.log"
	: > "$T/set.log"
	echo "$TABLE" > "$T/table"
	echo "LITTLE 45.0 C  MID 44.0 C  BIG 46.0 C  G3D 40.0 C  ISP 41.0 C" > "$T/ztemp"
	echo "7.3.7-ztos0.5-beyond1lte" > "$T/noyau"
	echo "console=ttyGS0 zboot.acpm=on zboot.chg=reel" > "$T/cmdline"
	echo -430000 > "$T/bat/current_now"; echo Discharging > "$T/bat/status"; echo 62 > "$T/bat/capacity"
	printf 'mode=standard\n' > "$T/run/zenergie-b1lte"
	rm -f "$T/out.txt"
	echo "5000.40 9000.00" > "$T/uptime"; alive 4950
}
# lance RÉPONSES : dvfs.sh sous dash ; sortie écran dans $T/ecran, code RC
lance() {
	printf '%s\n' "$@" > "$T/tty"
	PATH="$T/bin:$PATH" DV_A=$T/A DV_OUT=$T/out.txt DV_ZACPM=$T/bin/zacpm DV_CONF=$T/conf DV_RUN=$T/run \
		DV_BAT=$T/bat DV_CMDLINE=$T/cmdline DV_UPTIME=$T/uptime DV_TTY=$T/tty DV_MIN=1 DV_PAS=1 \
		timeout 300 dash "$T/A/dvfs.sh" > "$T/ecran" 2>&1
	RC=$?
}
has() { grep -qF -- "$1" "$T/out.txt"; }
sets() { tr '\n' ';' < "$T/set.log"; }
fini() { [ "$(tail -n 1 "$T/out.txt")" = FIN ]; }
propre() { [ ! -e "$T/conf/dvfs.on" ] && [ ! -e "$T/conf/dvfs.read" ] && [ ! -e "$T/run/dvfs-essai" ] && ! pgrep -f "$T/A/zgov-b1lte run" >/dev/null; }

echo "--- déroulé complet (oui, oui)"
neuf; lance oui oui
[ "$RC" = 0 ] && fini && has "ecarts : 0" && pass "code 0, 0 écart, terminé par FIN" || fail "complet : code $RC ; $(grep -E 'ECART|ARRET' "$T/out.txt")"
D3='SET little 949;SET little 1053;SET little 442;SET mid 507;SET big 520;SET little 1053;SET mid 1222;SET big 1378;'
[ "$(sets | cut -c1-${#D3})" = "$D3" ] && pass "D3 : 949, 1053, puis planchers 442 / 507 / 520, retour 1053 / 1222 / 1378" || fail "ordre D3 : $(sets)"
[ "$(sets | rev | cut -d';' -f2-4 | rev)" = "SET little 1053;SET mid 1222;SET big 1378" ] && pass "fin : retour aux niveaux de S-Boot après le gouverneur" || fail "retour final : $(sets)"
reste=$(sets | cut -c$((${#D3} + 1))-)
n=$(echo "$reste" | tr ';' '\n' | grep -c SET)
[ "$n" -ge 6 ] && ! echo "$reste" | grep -q "g3d" && pass "D4 : requêtes du gouverneur ($((n - 3))), aucune pour le G3D" || fail "D4 : $reste"
! grep -q "SET [a-z]* \(1[5-9][0-9][0-9]\|2[0-9][0-9][0-9]\)" "$T/set.log" && pass "jamais au-dessus des niveaux de S-Boot" || fail "au-dessus : $(sets)"
has "permis : little 442 598 715 832 949 1053 ; mid 507 832 1040 1222 ; big 520 832 1144 1378" && has "planchers : little 442, mid 507, big 520 ; little sous 1053 : 949 MHz" &&
	pass "niveaux permis, planchers et niveau sous S-Boot relevés" || fail "permis : $(grep -E 'permis|planchers' "$T/out.txt")"
has "zgov-b1lte en mode on" && has "ZV_G3D=0 : aucune requete pour le G3D" && pass "gouverneur en mode on, ZV_G3D=0" || fail "gouverneur : $(grep -A3 'journal' "$T/out.txt" | head)"
# (les niveaux suivent la charge du PC) : une ligne par grappe, 100 % en tout
tpf() { awk -v g="$1" '/^temps par frequence/ { f = 1; next } f && $1 == g { s += $(NF - 1) } f && !/^  / { f = 0 } END { exit !(s > 99.8 && s < 100.2) }' "$T/out.txt"; }
has "temps par frequence (zgov-b1lte, MHz : s, %) :" && tpf little && tpf mid && tpf big && pass "temps par fréquence relevé (100 % par grappe)" || fail "temps : $(grep -A5 'temps par' "$T/out.txt")"
for m in avant essaiB gouverneur; do
	grep -q "^$m : courant moyen -430 mA (min -430, max -430, [0-9]* releves) ; temperature max 46,0 C ; processeur" "$T/out.txt" &&
		pass "mesure $m : courant moyen, température, processeur" || fail "mesure $m : $(grep "^$m :" "$T/out.txt")"
done
grep -q "gouverneur (zgov-b1lte, D4)  : courant moyen" "$T/out.txt" && pass "récapitulatif des trois mesures" || fail "récap"
propre && pass "dvfs.on, dvfs.read, /run/dvfs-essai retirés ; gouverneur arrêté" || fail "propre : $(ls "$T/conf" "$T/run")"
[ ! -e "$T/conf/gov.on" ] && ! grep -v -e "jamais" -e "^ok " "$T/out.txt" | grep -q "conf/gov.on" && pass "jamais de gov.on dans /etc/ztos" || fail "gov.on"
awk '/question : D3/ { q = NR } /^  .*DEMANDE/ && !d { d = NR } END { exit !(q && d > q) }' "$T/out.txt" && pass "aucune requête avant le « oui »" || fail "requête avant oui"
# (la charge du PC décide du niveau : seulement la première requête de little)
grep -q "zgov-b1lte\[on\]: little ? -> [0-9]* MHz (charge" "$T/out.txt" && pass "journal du gouverneur dans le relevé" || fail "journal zgov : $(grep 'zgov-b1lte\[' "$T/out.txt" | head -3)"

echo "--- refus de x13alx"
neuf; lance non
[ "$RC" = 1 ] && fini && [ ! -s "$T/set.log" ] && has "pas de « oui » : rien n'a ete ecrit" && propre &&
	pass "« non » au D3 : aucune requête, fichiers retirés, FIN" || fail "non D3 : $(sets) $(tail -n 4 "$T/out.txt")"
neuf; lance oui non
[ "$RC" = 0 ] && fini && [ "$(sets)" = "$D3" ] && has "D4 non lancee" && propre &&
	pass "« non » au D4 : D3 seule, déjà aux niveaux de S-Boot" || fail "non D4 : $(sets)"

echo "--- écarts au départ (rien d'écrit)"
ecart() {	# ecart LIBELLÉ : après neuf et la mise en place
	lance oui oui
	[ "$RC" = 1 ] && fini && [ ! -s "$T/set.log" ] && has "rien n'a ete ecrit" && propre && pass "$1 : arrêt, rien d'écrit" || fail "$1 : $(sets) $(grep -E 'ECART|ARRET' "$T/out.txt")"
}
neuf; : > "$T/conf/gov.on"; ecart "gov.on déjà posé"
neuf; echo "big 2080" > "$T/conf/dvfs.plafonds"; ecart "dvfs.plafonds présent"
neuf; echo Charging > "$T/bat/status"; ecart "câble branché"
neuf; echo "console=ttyGS0 zboot.dvfs=on" > "$T/cmdline"; ecart "zboot.dvfs=on sur la ligne de commande"
neuf; echo active > "$T/sc-zgov-b1lte.service"; ecart "zgov-b1lte.service actif"
neuf; alive 4700 4870; ecart "dernier wdt: alive vieux de 130 s"
neuf; alive; ecart "aucun wdt: alive"
neuf; alive 4950; echo "[ 4960.000000] s10 unknown: zboot| wdt: /run/zboot.nopet, reloads stop; reset in 30 s" >> "$T/journal"; ecart "relance du chien de garde arrêtée"
neuf; echo "7.3.7-ztos0.4.5-beyond1lte" > "$T/noyau"; ecart "noyau 0.4.5"
neuf; sed -i 's/^INIT mid 1222/INIT mid 1144/' "$T/table"; ecart "niveau init de mid différent"
neuf; echo "zacpm: big : ATTENTION niveau init" > "$T/table-plus"; ecart "ligne ATTENTION"
neuf; echo 1144 > "$T/f-big"; ecart "PLL de big différent"
neuf; sed -i 's/^PERMIS big .*/PERMIS big 520 832 1144 1378 1768/' "$T/table"; ecart "plafond de big au-dessus du niveau de S-Boot"
neuf; cp "$T/A/SHA256SUMS" "$T/sums"; sed -i 's/^[0-9a-f]*  zacpm-b1lte$/0000  zacpm-b1lte/' "$T/A/SHA256SUMS"; ecart "zacpm-b1lte différent du dépôt"; cp "$T/sums" "$T/A/SHA256SUMS"

echo "--- échecs pendant les requêtes"
neuf; echo 3 > "$T/rc-mid-507"; lance oui oui
[ "$RC" = 1 ] && fini && [ "$(sets)" = "SET little 949;SET little 1053;SET little 442;SET mid 507;" ] && has "REDEMARRE le telephone" && propre &&
	pass "code 3 sur mid 507 : plus aucune requête, redémarrage demandé" || fail "code 3 : $(sets)"
neuf; echo 2 > "$T/rc-big-520"; lance oui oui
[ "$RC" = 1 ] && fini && [ "$(sets)" = "SET little 949;SET little 1053;SET little 442;SET mid 507;SET big 520;SET little 1053;SET mid 1222;SET big 1378;" ] &&
	has "essai B saute" && ! has "REDEMARRE" && propre && pass "refus (2) de big 520 : retour aux niveaux de S-Boot, pas d'essai B" || fail "refus : $(sets)"
neuf; echo "mid 507" > "$T/chaud-apres"; lance oui oui
[ "$RC" = 1 ] && fini && [ "$(sets)" = "SET little 949;SET little 1053;SET little 442;SET mid 507;" ] && has "BIG 86,2 C >= 85 C" && has "REDEMARRE" && propre &&
	pass "chaleur (BIG 86,2 °C) en D3 : arrêt, plus aucune requête" || fail "chaleur D3 : $(sets) $(grep ARRET "$T/out.txt")"
neuf; ( sleep 9; echo "LITTLE 45.0 C  MID 44.0 C  BIG 46.0 C  G3D 81.0 C  ISP 41.0 C" > "$T/ztemp" ) & lance oui oui; wait
[ "$RC" = 1 ] && fini && has "G3D 81,0 C >= 80 C" && has "REDEMARRE" && propre && pass "G3D à 81 °C pendant une mesure : arrêt" || fail "G3D : $(grep -E 'ARRET|ECART' "$T/out.txt")"
neuf; ( while [ ! -e "$T/run/dvfs-essai/gov.on" ]; do sleep 0.2; done; sleep 7; : > "$T/run/zthermal.hot" ) & lance oui oui; wait
[ "$RC" = 1 ] && fini && has "zthermal.hot present" && has "zgov-b1lte arrete" && propre && pass "zthermal.hot pendant le gouverneur : gouverneur arrêté, arrêt" || fail "HOT D4 : $(grep -E 'ARRET|ECART' "$T/out.txt")"
# le gouverneur s'arrête seul : sa première requête (la 9e en tout) rend 3
neuf; echo 9 > "$T/rc-apres"; lance oui oui
[ "$RC" = 1 ] && fini && [ "$(grep -c SET "$T/set.log")" = 9 ] && has "le gouverneur s'est arrete seul" && has "REDEMARRE" && propre &&
	pass "gouverneur arrêté seul (code 3 de zacpm-b1lte) : arrêt, plus aucune requête" || fail "zgov seul : $(sets) $(grep -E 'ARRET|ECART' "$T/out.txt")"

echo "--- code"
dash -n "$S" && pass "dvfs.sh : syntaxe (dash)" || fail "syntaxe"
code=$(grep -v '^[[:space:]]*#' "$S")
! grep -qE 'devmem|/dev/mem|i2c|modprobe|rmmod' <<<"$code" && pass "aucun accès matériel direct (tout passe par zacpm-b1lte)" || fail "accès direct"
! grep -qE 'SET_INIT|MARGIN|FREQ_GET|g3d [0-9]' <<<"$(grep 'demande ' <<<"$code")" && pass "aucune requête pour le G3D dans dvfs.sh" || fail "g3d"
! grep -v 'jamais' <<<"$code" | grep -qE '/etc/ztos/gov' && pass "gov.on jamais nommé en dur dans /etc/ztos" || fail "gov.on /etc"
grep -qF 'ZV_G3D=0 bash "$A/zgov-b1lte" run' <<<"$code" && pass "gouverneur lancé avec ZV_G3D=0" || fail "ZV_G3D"

echo "--- image 0.5.1 : gov.on et dvfs.on posés d'office (integration-051, 2026-12-07)"
img() { neuf; : > "$T/conf/gov.on"; : > "$T/conf/dvfs.on"; echo active > "$T/sc-zgov-b1lte.service"; }
remis() { [ -f "$T/conf/gov.on" ] && [ -f "$T/conf/dvfs.on" ] && [ ! -e "$T/conf/seance-dvfs" ] && [ ! -e "$T/conf/dvfs.read" ]; }
img; lance oui oui oui
[ "$RC" = 0 ] && fini && has "image 0.5.1 : gov.on et dvfs.on poses d'office" && has "gov.on et dvfs.on de l'image remis" && remis &&
	pass "0.5.1, oui partout : séance complète, les deux fichiers de l'image remis à la fin" || fail "0.5.1 complet : code $RC ; $(grep -E 'ECART|ARRET' "$T/out.txt")"
[ "$(sets | cut -c1-${#D3})" = "$D3" ] && has "mode DVFS (fichiers de l'image de cote) : dry" && pass "0.5.1 : mode dry une fois les fichiers de côté, puis D3 comme avant" || fail "0.5.1 D3 : $(sets)"
grep -q "REDEMARRE le telephone : le gouverneur de la 0.5.1" "$T/ecran" && pass "0.5.1 : redémarrage demandé à la fin" || fail "0.5.1 : pas de consigne de redémarrage"
img; lance non
[ "$RC" = 1 ] && fini && [ ! -s "$T/set.log" ] && has "pas de « oui » : rien n'a ete ecrit" && remis && ! has "de l'image remis" &&
	pass "0.5.1, « non » à la mise de côté : rien n'a bougé" || fail "0.5.1 non : $(tail -n 4 "$T/out.txt")"
img; lance oui non
[ "$RC" = 1 ] && fini && [ ! -s "$T/set.log" ] && remis && has "gov.on et dvfs.on de l'image remis" &&
	pass "0.5.1, « non » au D3 : aucune requête, fichiers de l'image remis" || fail "0.5.1 non D3 : $(sets) $(tail -n 4 "$T/out.txt")"
neuf; mkdir "$T/conf/seance-dvfs"; : > "$T/conf/seance-dvfs/gov.on"; : > "$T/conf/seance-dvfs/dvfs.on"; lance oui oui oui
[ "$RC" = 1 ] && fini && [ ! -s "$T/set.log" ] && remis && has "etaient restes de cote" &&
	pass "0.5.1, reste d'une séance coupée : fichiers remis, arrêt, rien d'écrit" || fail "0.5.1 reste : $(tail -n 4 "$T/out.txt")"
neuf; : > "$T/conf/dvfs.on"; ecart_seul() { lance oui oui; [ "$RC" = 1 ] && fini && [ ! -s "$T/set.log" ] && has "rien n'a ete ecrit" && pass "$1 : arrêt, rien d'écrit" || fail "$1"; }
ecart_seul "dvfs.on seul (sans gov.on)"
neuf; echo x > "$T/conf/gov.on"; : > "$T/conf/dvfs.on"; ecart_seul "gov.on non vide"
! grep -v '^[[:space:]]*#' "$T/A/dvfs.sh" | grep -qE 'touch[^|;&]*[$]CONF/gov\.on' && pass "la séance ne crée jamais gov.on dans /etc/ztos (son interrupteur reste dans /run)" || fail "gov.on créé dans /etc"

echo "== $OK OK, $KO KO"
[ "$KO" = 0 ]

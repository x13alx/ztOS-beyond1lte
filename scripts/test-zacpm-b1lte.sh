#!/bin/bash
# test-zacpm-b1lte.sh : test à vide de kernel/beyond1lte/zacpm-b1lte.sh, sur le PC,
# sans téléphone. Ajouté pour ztOS beyond1lte (étape 6, décision a,
# 2026-11-21).
#
# Lancement (WSL, depuis la racine du dépôt) :
#   bash scripts/test-zacpm-b1lte.sh
# Depuis Windows (PowerShell, à la racine du dépôt) :
#   wsl -e bash scripts/test-zacpm-b1lte.sh
# Il faut : bash, dash, sed, grep, coreutils (mktemp, timeout).
#
# Principe : une copie de zacpm-b1lte.sh tourne sous dash, dans un dossier
# temporaire (mktemp -d, effacé à la fin). /proc/cmdline, /dev/kmsg et /run
# sont redirigés vers ce dossier. De fausses commandes devmem et usleep
# notent chaque appel. En simulation (cas a à f), l'APM et le PMIC sont
# simulés par zacpm-b1lte lui-même (variables ZACPM_SIM_*) : il ne doit y avoir
# AUCUN appel à devmem. Cas g : zboot.acpm=on avec un faux /dev/mem vide
# (table ACPM absente) : arrêt avant toute écriture (aucun devmem à 3
# arguments).
#
# Cas :
#   a  rails éteints (0x2c, 0x30), touch on : 0x58 0x2c -> 0xac, 1 ms,
#      0x60 0x30 -> 0xf0, 70 ms, dans cet ordre
#   b  déjà allumés en mode Samsung (0xac, 0xf0) : aucune commande
#   c  VSEL inattendu sur 0x58 (0x2d) : refus, rien écrit, 0x60 pas touché
#   d  l'APM rend une erreur (5) : 0x58 remis à 0x2c, 0x60 pas touché
#   e  pas de réponse de l'APM : arrêt, rien écrit
#   f  touch off depuis 0xac / 0xf0 : 0x60 -> 0x30, 4 ms, 0x58 -> 0x2c
#   g  zboot.acpm=on, pas de table ACPM : arrêt, aucune écriture devmem
#   h  zboot.acpm=on, table ACPM qui pointe sous 0x3000 (les trois premières
#      pages de la SRAM fautent, zacpm.py l.67-69) : arrêt dans find_channel,
#      aucune écriture, aucune lecture sous SRAM + 0x3000 (0x0203c000).
#      h1 : tx_base = 0x1000 dans l'entrée du canal 2 ; h2 : la table des
#      canaux elle-même à 0x1000 ; h3 : un champ du canal à 0x30000, refusé
#      par le garde-fou de srd lui-même.
#
# DVFS (ajout du 2026-12-03, voie A de docs/etudes/etude-dvfs.md, marche D0) :
#   i  dry, table : niveaux permis = fvmap entre plancher et plafond (5.4)
#   j  dry, set : mots {domaine, kHz, FREQ_REQ 0, 0} (adv.c:33-36), canal 0
#   k  refus : grappe hors liste (mif, 2), niveau absent de la fvmap, au-dessus
#      du plafond, sous le plancher, commandes inconnues (init, margin, get)
#   l  plafonds relevés par dvfs.plafonds ; au-delà du maximal : refusé
#   m  modes : zboot.acpm=on n'active pas la DVFS ; off l'emporte ;
#      ZACPM_DVFS_DRY=1 ne fait que baisser le mode
#   n  PLL : calcul (M, P, S ; mux de LITTLE ; PLL arrêté), PLL qui ne suit
#      pas (code 3), niveau init inattendu signalé
#   o  verrou : un second appelant (dvfs, puis touch) attend et passe ; un
#      verrou tenu plus de 5 s : arrêt sans commande
#   p  zboot.dvfs=read avec un faux /dev/mem : fvmap lue, aucune écriture ;
#      fvmap incohérente : refus
#   q  zboot.dvfs=on avec un faux /dev/mem qui répond comme l'APM : mots
#      écrits dans la file du canal 0, sonnette, relecture du PLL. (L'APM
#      muette n'est pas rejouée ici : 3 x 600 attentes de faux devmem
#      dépasseraient le délai de 10 s ; le cas e couvre ce chemin.)
#
# CODEC (ajout du 2026-12-06, marches M1 et M4 de docs/etudes/etude-micro.md) :
#   r  dry : etat (LDO17M 0xec allumé, LDO18M 0x28 éteint) ; on : 0x57
#      0x28 -> 0xe8, w1 0x00c0c002, 5 ms ; off ; déjà allumé : aucune
#      commande ; LDO17M éteint ou VSEL de LDO18M inattendu : refus sans
#      écriture ; 0x56 jamais écrit ; usage
#   s  modes : zboot.acpm=on n'allume pas le codec ; codec.off l'emporte sur
#      zboot.codec=on ; ligne de commande avant les fichiers ; read et on avec
#      un faux /dev/mem vide : arrêt avant toute écriture
set -e
cd "$(dirname "$0")/.."
Z=$PWD/kernel/beyond1lte/zacpm-b1lte.sh
[ -f "$Z" ] || { echo "zacpm-b1lte.sh introuvable" >&2; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
mkdir -p "${T:?}"/bin "${T:?}"/run
# faux devmem : note l'appel ; lecture -> valeur de $T/mem (« adresse
# valeur », adresses en 0x%08x), sinon 0 (mémoire vide)
cat > "$T/bin/devmem" <<EOS
#!/bin/sh
echo "DEVMEM \$*" >> $T/devmem.log
[ \$# -ge 3 ] && exit 0
v=\$(awk -v a="\$1" '\$1 == a { print \$2 }' $T/mem 2>/dev/null)
echo "\${v:-0x00000000}"
EOS
: > "$T/mem"
printf '#!/bin/sh\necho "USLEEP $*" >> %s/usleep.log\n' "$T" > "$T/bin/usleep"
chmod +x "$T"/bin/*
mkdir -p "$T/conf" "$T/donnees"
sed -e "s#/proc/cmdline#$T/cmdline#; s#> /dev/kmsg#>> $T/kmsg#; s#/run/#$T/run/#g; s#/etc/ztos#$T/conf#g; s#/var/lib/ztos#$T/donnees#g; s#/sys/module/zrtc_b1lte#$T/zrtc#g" "$Z" > "$T/z.sh"

FAIL=0
ok() { echo "  OK   $1"; }
ko() { echo "  ECHEC $1"; FAIL=1; }
# run <titre> <cmdline> <args> [VAR=valeur ...]
run() {
	t=$1 c=$2 a=$3; shift 3
	echo "### $t"
	echo "$c" > "$T/cmdline"; : > "$T/devmem.log"; : > "$T/usleep.log"; : > "$T/kmsg"
	set +e
	env PATH="$T/bin:$PATH" "$@" timeout 10 dash "$T/z.sh" $a > "$T/out" 2>&1
	RC=$?
	set -e
	sed 's/^/  | /' "$T/out"
}
has() { grep -qF -- "$1" "$T/out"; }
line() { grep -nF -- "$1" "$T/out" | head -n1 | cut -d: -f1; }
before() { a=$(line "$1"); b=$(line "$2"); [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]; }
no_hw() { [ ! -s "$T/devmem.log" ] && ok "aucun appel a devmem" || ko "devmem appele : $(cat "$T/devmem.log")"; }
DRY="console=tty0"

run "a : rails eteints, touch on" "$DRY" "touch on"
[ $RC -eq 0 ] && ok "code 0" || ko "code $RC"
has "LDO19M : 0x2c -> 0xac (simulation, relu 0xac)" && ok "0x58 : 0x2c -> 0xac (bits 7:6 = 10)" || ko "0x58"
has "LDO27M : 0x30 -> 0xf0 (simulation, relu 0xf0)" && ok "0x60 : 0x30 -> 0xf0 (bits 7:6 = 11)" || ko "0x60"
has "w1=0x00c08002 (reg 0x58" && ok "commande 0x58 : w1 0x00c08002 (mise a jour, valeur 0x80, masque 0xc0)" || ko "commande 0x58"
has "w1=0x00c0c002 (reg 0x60" && ok "commande 0x60 : w1 0x00c0c002 (valeur 0xc0, masque 0xc0)" || ko "commande 0x60"
before "LDO19M : 0x2c" "pause 1 ms" && before "pause 1 ms" "LDO27M : 0x30" && before "LDO27M : 0x30" "pause 70 ms" \
	&& ok "ordre : tsp_io, 1 ms, tsp_avdd, 70 ms" || ko "ordre"
[ "$(cat "$T/usleep.log")" = "$(printf 'USLEEP 1000\nUSLEEP 70000')" ] && ok "usleep 1000 puis 70000" || ko "usleep : $(cat "$T/usleep.log")"
grep -q "SIMULATION" "$T/kmsg" && ok "messages aussi dans /dev/kmsg" || ko "kmsg"
has "simulation : rien n'a ete allume" && ! has "rails allumes" && ok "message final : rien n'a ete allume" || ko "message final"
no_hw

run "b : deja allumes (0xac, 0xf0), touch on" "$DRY" "touch on" ZACPM_SIM_58=0xac ZACPM_SIM_60=0xf0
[ $RC -eq 0 ] && ok "code 0" || ko "code $RC"
[ "$(grep -c "aucune commande" "$T/out")" = 2 ] && ok "aucune commande pour 0x58 ni 0x60" || ko "commandes"
has "ecrirait" && ko "une ecriture est annoncee" || ok "aucune ecriture annoncee"
no_hw

run "c : VSEL inattendu sur 0x58 (0x2d)" "$DRY" "touch on" ZACPM_SIM_58=0x2d
[ $RC -eq 1 ] && ok "code 1" || ko "code $RC"
has "vsel 45, Samsung 44 : RIEN N'EST ECRIT" && ok "refus (vsel 45 au lieu de 44)" || ko "refus"
has "ecrirait" && ko "une ecriture est annoncee" || ok "aucune ecriture annoncee"
has "LDO27M" && ko "0x60 touche" || ok "0x60 pas touche"
no_hw

run "d : l'APM rend une erreur (5)" "$DRY" "touch on" ZACPM_SIM_RET=5
[ $RC -eq 1 ] && ok "code 1" || ko "code $RC"
has "l'APM rend 5, relu 0xac, attendu 0xac : retour a 0x2c" && ok "erreur detectee" || ko "erreur"
has "LDO19M : retour arriere, APM 5, relu 0x2c (avant : 0x2c)" && ok "0x58 remis a 0x2c" || ko "retour arriere"
has "LDO27M" && ko "0x60 touche" || ok "0x60 pas touche"
no_hw

run "e : pas de reponse de l'APM" "$DRY" "touch on" ZACPM_SIM_NOANSWER=1
[ $RC -eq 1 ] && ok "code 1" || ko "code $RC"
has "LDO19M : pas de reponse de l'APM (lecture 0x58)" && ok "arret a la premiere lecture" || ko "arret"
has "ecrirait" && ko "une ecriture est annoncee" || ok "aucune ecriture annoncee"
no_hw

run "f : touch off depuis 0xac / 0xf0" "$DRY" "touch off" ZACPM_SIM_58=0xac ZACPM_SIM_60=0xf0
[ $RC -eq 0 ] && ok "code 0" || ko "code $RC"
has "LDO27M : 0xf0 -> 0x30 (simulation, relu 0x30)" && ok "0x60 : 0xf0 -> 0x30" || ko "0x60"
has "LDO19M : 0xac -> 0x2c (simulation, relu 0x2c)" && ok "0x58 : 0xac -> 0x2c" || ko "0x58"
before "LDO27M : 0xf0" "pause 4 ms" && before "pause 4 ms" "LDO19M : 0xac" \
	&& ok "ordre : tsp_avdd, 4 ms, tsp_io" || ko "ordre"
no_hw

run "g : zboot.acpm=on, pas de table ACPM (faux /dev/mem vide)" "console=tty0 zboot.acpm=on" "touch on"
[ $RC -eq 1 ] && ok "code 1" || ko "code $RC"
has "pas de table de canaux ACPM" && ok "arret avant toute commande" || ko "arret"
grep -qE '^DEVMEM [^ ]+ 32 [^ ]+' "$T/devmem.log" && ko "ecriture devmem : $(grep -E '^DEVMEM [^ ]+ 32 [^ ]+' "$T/devmem.log")" \
	|| ok "aucune ecriture devmem ($(wc -l < "$T/devmem.log") lectures : $(cut -d' ' -f2 "$T/devmem.log" | tr '\n' ' '))"

# h : SRAM 0x02039000 ; initdata 0x7000 : mot 2 = table, mot 6 = canaux AP
no_low() {	# aucune écriture, aucune lecture sous SRAM + 0x3000
	grep -qE '^DEVMEM [^ ]+ 32 [^ ]+' "$T/devmem.log" && ko "ecriture devmem : $(grep -E '^DEVMEM [^ ]+ 32 [^ ]+' "$T/devmem.log")" \
		|| ok "aucune ecriture devmem"
	low=$(awk '{ if (strtonum($2) < 0x0203c000) print $2 }' "$T/devmem.log")
	[ -z "$low" ] && ok "aucune lecture sous 0x0203c000 ($(wc -l < "$T/devmem.log") lectures)" || ko "lecture sous 0x3000 : $low"
}
cat > "$T/mem" <<EOS
0x02040008 0x00008000
0x02040018 0x00000001
0x02041000 0x00000002
0x02041010 0x00009000
0x02041014 0x00009004
0x02041018 0x00001000
0x02041028 0x00009008
0x0204102c 0x0000900c
0x02041030 0x0000a000
0x02041034 0x00000008
0x02041038 0x00000010
EOS
run "h1 : zboot.acpm=on, tx_base du canal 2 a 0x1000" "console=tty0 zboot.acpm=on" "touch on"
[ $RC -eq 1 ] && ok "code 1" || ko "code $RC"
has "canal 2 : TXB = 0x00001000 hors de [0x00003000, 0x0002fffc] : arret" && ok "arret dans find_channel (TXB refuse)" || ko "arret"
has "LDO19M" && ko "un registre a ete demande" || ok "aucune commande ACPM"
no_low

printf '0x02040008 0x00001000\n0x02040018 0x00000001\n' > "$T/mem"
run "h2 : zboot.acpm=on, table des canaux a 0x1000" "console=tty0 zboot.acpm=on" "touch on"
[ $RC -eq 1 ] && ok "code 1" || ko "code $RC"
has "pas de table de canaux ACPM" && ok "arret avant de lire la table" || ko "arret"
no_low

# h3 : table à 0x2fff0 (acceptée), entrée du canal 2 lue ; son champ tx_rear
# serait à 0x30000 : c'est srd lui-même qui refuse, sans devmem.
printf '0x02040008 0x0002fff0\n0x02040018 0x00000001\n0x02068ff0 0x00000002\n' > "$T/mem"
run "h3 : zboot.acpm=on, champ du canal a 0x30000 (garde-fou de srd)" "console=tty0 zboot.acpm=on" "touch on"
[ $RC -eq 1 ] && ok "code 1" || ko "code $RC"
has "decalage SRAM 0x00030000 hors de [0x00003000, 0x0002fffc] : acces refuse" && ok "srd refuse 0x30000" || ko "garde-fou srd"
grep -q "0x02069000" "$T/devmem.log" && ko "devmem appele sur SRAM + 0x30000" || ok "aucun devmem sur SRAM + 0x30000"
no_low
: > "$T/mem"

# ---------------------------------------------------------------- DVFS
echo
echo "=== DVFS ==="
ecrit3() { grep -E '^DEVMEM [^ ]+ 32 [^ ]+' "$T/devmem.log" || true; }

run "i : dry, table" "$DRY" "dvfs table"
[ $RC -eq 0 ] && ok "code 0" || ko "code $RC"
has "PERMIS little 442 598 715 832 949 1053" && ok "little : 442..1053 (plafond = niveau de S-Boot)" || ko "permis little"
has "PERMIS mid 507 624 728 832 936 1040 1144 1222" && ok "mid : 507..1222" || ko "permis mid"
has "PERMIS big 520 728 832 936 1040 1144 1248 1378" && ok "big : 520..1378" || ko "permis big"
has "PERMIS g3d 156 200 260 325 377 433 572" && ok "g3d : 156..572 (jamais 650 ni 702 par defaut)" || ko "permis g3d"
has "INIT little 1053" && has "INIT mid 1222" && has "INIT big 1378" && has "INIT g3d 156" && ok "niveaux init de S-Boot" || ko "init"
has "fvmap SIMULEE" && ok "fvmap annoncee simulee" || ko "simulee"
no_hw

run "j : dry, set little 442" "$DRY" "dvfs set little 442"
[ $RC -eq 0 ] && ok "code 0" || ko "code $RC"
has "enverrait : commande w0=0x00010002 w1=0x0006be90 w2=0x00000000 w3=0x00000000 (canal 0, cpucl0, 442 MHz, FREQ_REQ)" \
	&& ok "mots {2, 442000, 0, 0}, sequence 1 en bits 21:16" || ko "mots"
has "little : 1053 -> 442 MHz (simulation" && has "DEMANDE little 442 ok" && ok "1053 -> 442, PLL simule relu" || ko "resultat"
no_hw
run "j2 : dry, set big 520 et g3d 260" "$DRY" "dvfs set big 520"
has "w0=0x00010004 w1=0x0007ef40 w2=0x00000000" && ok "big : domaine 4, 520000 kHz" || ko "big"
run "j3 : dry, set g3d 260" "$DRY" "dvfs set g3d 260"
has "w0=0x0001000a w1=0x0003f7a0 w2=0x00000000" && has "g3d : avant PLL 0x1a240140 = 0x80600412 : M=96 P=4 S=2, 156 MHz" \
	&& ok "g3d : domaine 10, 260000 kHz ; PLL de depart lu sur notre S10 (156 MHz)" || ko "g3d"

refus() {	# refus <titre> <args> <texte attendu> [VAR=...]
	t=$1 a=$2 x=$3; shift 3
	run "k : $t" "$DRY" "$a" "$@"
	[ $RC -eq 2 ] && has "$x" && ! has "enverrait" && ok "$t : refuse (code 2), rien d'annonce" || ko "$t : code $RC"
	no_hw
}
refus "grappe mif" "dvfs set mif 2093" "grappe « mif » hors liste blanche"
refus "domaine par numero (2)" "dvfs set 2 1053" "grappe « 2 » hors liste blanche"
refus "443 MHz, pas un niveau" "dvfs set little 443" "little 443 MHz : pas un niveau de la fvmap : REFUSE"
refus "big 2080 sans plafond releve" "dvfs set big 2080" "big 2080 MHz : hors de [520, 1378] MHz : REFUSE"
refus "g3d 702" "dvfs set g3d 702" "g3d 702 MHz : hors de [156, 572] MHz : REFUSE"
refus "sous le plancher" "dvfs set little 390" "little 390 MHz : hors de [442, 1053] MHz : REFUSE" ZACPM_SIM_FV_little="1053000:600000 598000:550000 390000:500000"
for cmd in "dvfs init little" "dvfs margin little 10" "dvfs get g3d" "dvfs set little" "dvfs set little 1053 x" "dvfs set little 1e3"; do
	run "k : « $cmd »" "$DRY" "$cmd"
	[ $RC -eq 2 ] && ! has "enverrait" && ok "« $cmd » : refuse (code 2)" || ko "« $cmd » : code $RC"
	no_hw
done

echo "big 2080" > "$T/conf/dvfs.plafonds"; echo "little 1950" >> "$T/conf/dvfs.plafonds"
run "l : plafonds releves (big 2080, little 1950)" "$DRY" "dvfs set big 2080"
[ $RC -eq 0 ] && has "w1=0x001fbd00" && ok "big 2080 accepte" || ko "big 2080 : code $RC"
run "l2 : table avec plafonds releves" "$DRY" "dvfs table"
has "PERMIS little 442 598 715 832 949 1053 1144 1248 1352 1456 1586 1742 1846 1950" && has "PERMIS mid 507 624 728 832 936 1040 1144 1222" \
	&& ok "little jusqu'a 1950, mid inchange" || ko "table releve"
echo "big 2340" > "$T/conf/dvfs.plafonds"
run "l3 : plafond big 2340 (au-dela de 2080, HIU)" "$DRY" "dvfs set big 2080"
[ $RC -eq 2 ] && has "big : plafond 2340 de" && has "refuse, plafond 1378 MHz" && ok "2340 refuse, plafond 1378 garde" || ko "2340 : code $RC"
echo "g3d 702" > "$T/conf/dvfs.plafonds"
run "l4 : plafond g3d 702 (apres G10b)" "$DRY" "dvfs set g3d 702"
[ $RC -eq 0 ] && ok "g3d 702 accepte avec le plafond releve" || ko "g3d 702 : code $RC"
rm -f "$T/conf/dvfs.plafonds"

run "m : zboot.acpm=on n'active pas la DVFS" "console=tty0 zboot.acpm=on" "dvfs mode"
[ "$(cat "$T/out")" = dry ] && ok "mode dry" || ko "mode : $(cat "$T/out")"
run "m2 : zboot.acpm=on, set" "console=tty0 zboot.acpm=on" "dvfs set little 442"
has "SIMULATION" && no_hw
: > "$T/conf/dvfs.on"
run "m3 : dvfs.on et zboot.dvfs=off" "console=tty0 zboot.dvfs=off" "dvfs set little 442"
[ $RC -eq 4 ] && has "DVFS coupee" && ok "off l'emporte (code 4)" || ko "off : code $RC"
no_hw
run "m4 : dvfs.on, ZACPM_DVFS_DRY=1" "$DRY" "dvfs mode" ZACPM_DVFS_DRY=1
[ "$(cat "$T/out")" = dry ] && ok "ZACPM_DVFS_DRY=1 : dry" || ko "mode : $(cat "$T/out")"
run "m5 : dvfs.on" "$DRY" "dvfs mode"
[ "$(cat "$T/out")" = on ] && ok "dvfs.on : on" || ko "mode : $(cat "$T/out")"
: > "$T/conf/dvfs.off"
run "m6 : dvfs.on et dvfs.off" "console=tty0 zboot.dvfs=on" "dvfs mode" ZACPM_DVFS_DRY=1
[ "$(cat "$T/out")" = off ] && ok "dvfs.off l'emporte sur zboot.dvfs=on" || ko "mode : $(cat "$T/out")"
rm -f "$T/conf/dvfs.on" "$T/conf/dvfs.off"
run "m7 : zboot.dvfs=read" "console=tty0 zboot.dvfs=read" "dvfs mode"
[ "$(cat "$T/out")" = read ] && ok "zboot.dvfs=read : read" || ko "mode : $(cat "$T/out")"

run "n : PLL (etat)" "$DRY" "dvfs etat" ZACPM_SIM_PLL_little=0x80510200 ZACPM_SIM_PLL_mid=0x802f0000 ZACPM_SIM_PLL_big=0x00350100
has "FREQ little 1053" && ok "little M=81 P=2 S=0 : 1053 MHz" || ko "little"
has "FREQ mid 0" && ok "P=0 : illisible, 0" || ko "P=0"
has "FREQ big 0" && ok "bit 31 a 0 (PLL arrete) : 0" || ko "arrete"
has "FREQ g3d 156" && ok "g3d 0x80600412 : 156 MHz" || ko "g3d"
run "n2 : PLL qui ne suit pas" "$DRY" "dvfs set mid 507" ZACPM_SIM_PLL_FIGE=1
[ $RC -eq 3 ] && has "le PLL NE CONFIRME PAS 507 MHz" && ok "code 3" || ko "code $RC"
run "n3 : niveau init inattendu" "$DRY" "dvfs table" ZACPM_SIM_INIT_little=949000
has "little : ATTENTION niveau init 949 MHz, attendu 1053 MHz" && ok "signale (arret des marches D1)" || ko "init"

# o : verrou. Le faux usleep libère le verrou au 3e appel (l'autre appelant a fini)
cat > "$T/bin/usleep" <<EOS
#!/bin/sh
echo "USLEEP \$*" >> $T/usleep.log
[ -n "\${LIBERE:-}" ] && [ \$(wc -l < $T/usleep.log) -ge \$LIBERE ] && rmdir $T/run/zacpm-b1lte.lock 2>/dev/null
exit 0
EOS
mkdir "$T/run/zacpm-b1lte.lock"
run "o : APM tenue par un autre appelant, libree apres 3 x 100 ms" "$DRY" "dvfs set little 442" LIBERE=3
[ $RC -eq 0 ] && has "DEMANDE little 442 ok" && [ "$(grep -c 'USLEEP 100000' "$T/usleep.log")" = 3 ] && ok "dvfs attend (3 x 100 ms) puis passe" || ko "code $RC"
mkdir "$T/run/zacpm-b1lte.lock"
run "o2 : touch on pendant que zgov-b1lte tient l'APM" "$DRY" "touch on" LIBERE=2
[ $RC -eq 0 ] && has "LDO27M : 0x30 -> 0xf0" && ok "ztouch simule attend et passe" || ko "code $RC"
mkdir "$T/run/zacpm-b1lte.lock"
run "o3 : verrou tenu plus de 5 s" "$DRY" "dvfs set little 442"
[ $RC -eq 1 ] && has "depuis 5 s : arret" && ! has "enverrait" && [ "$(grep -c 'USLEEP 100000' "$T/usleep.log")" = 50 ] \
	&& ok "arret apres 50 x 100 ms, aucune commande" || ko "code $RC"
[ -d "$T/run/zacpm-b1lte.lock" ] && ok "le verrou de l'autre n'est pas retire" || ko "verrou d'autrui retire"
rmdir "$T/run/zacpm-b1lte.lock"
printf '#!/bin/sh\necho "USLEEP $*" >> %s/usleep.log\n' "$T" > "$T/bin/usleep"

# p, q : faux /dev/mem. SRAM 0x02039000 ; fvmap à SRAM + 0x29000 = 0x02062000
fv_mem() {	# fv_mem <domaine> <init> <kHz:uV ...>
	d=$1 i=$2; shift 2
	h=$((0x02062000 + 24 * d)) o=$((0x1000 + 0x100 * d)) k=0
	printf '0x%08x 0x%08x\n0x%08x 0x%08x\n0x%08x 0x%08x\n' $h $(($# << 8)) $((h + 8)) "$i" $((h + 20)) $o >> "$T/mem"
	for c; do
		printf '0x%08x 0x%08x\n0x%08x 0x%08x\n' $((0x02062000 + o + 8 * k)) "${c%%:*}" $((0x02062000 + o + 8 * k + 4)) "${c#*:}" >> "$T/mem"
		k=$((k + 1))
	done
}
fv_tout() {
	: > "$T/mem"
	fv_mem 2 2 1950000:900000 1144000:700000 1053000:650000 598000:600000 442000:580000
	fv_mem 3 1 2210000:900000 1222000:700000 507000:600000
	fv_mem 4 1 2080000:900000 1378000:700000 520000:600000
	fv_mem 10 1 702000:800000 156000:600000
	# PLL : little sur son PLL (mux 0), mid, big, g3d
	printf '0x1d021008 0x00000000\n0x1d020160 0x80510200\n0x1d030120 0x802f0100\n0x1d120120 0x80350100\n0x1a240140 0x80600412\n' >> "$T/mem"
}
# faux /dev/mem pour p et q : la dernière valeur écrite d'une adresse gagne ;
# il répond comme l'APM : à l'écriture de INTGR0 (0x15900008), les mots 0 et 1
# de l'entrée tx 0 (0x02043000) sont recopiés dans l'entrée rx 0 (0x02044000)
# et rx_front (0x0204200c) passe à 1
cat > "$T/bin/devmem" <<EOS
#!/bin/sh
echo "DEVMEM \$*" >> $T/devmem.log
lit() { v=\$(awk -v a="\$1" '\$1 == a { v = \$2 } END { print v }' $T/mem); echo "\${v:-0x00000000}"; }
if [ \$# -ge 3 ]; then
	echo "\$1 \$3" >> $T/mem
	if [ "\$1" = 0x15900008 ]; then
		echo "0x02044000 \$(lit 0x02043000)" >> $T/mem
		echo "0x02044004 \$(lit 0x02043004)" >> $T/mem
		echo "0x0204200c 0x00000001" >> $T/mem
	fi
	exit 0
fi
lit "\$1"
EOS
fv_tout
run "p : zboot.dvfs=read, fvmap et PLL lus" "console=tty0 zboot.dvfs=read" "dvfs table"
[ $RC -eq 0 ] && has "PERMIS little 442 598 1053" && has "PERMIS big 520 1378" && has "PERMIS g3d 156" && ok "niveaux lus dans la SRAM, filtres" || ko "code $RC"
has "fvmap lue dans la SRAM de l'APM (0x02062030)" && ok "en-tete de cpucl0 a 0x02062030" || ko "adresse"
[ -z "$(ecrit3)" ] && ok "aucune ecriture devmem" || ko "ecriture : $(ecrit3)"
run "p2 : zboot.dvfs=read, set big 520" "console=tty0 zboot.dvfs=read" "dvfs set big 520"
[ $RC -eq 0 ] && has "mode read : rien n'est envoye" && has "DEMANDE big 520 non-envoyee" && [ -z "$(ecrit3)" ] && ok "affichee, rien envoye, aucune ecriture" || ko "code $RC $(ecrit3)"
grep -q "DEVMEM 0x15900" "$T/devmem.log" && ko "mailbox touchee" || ok "mailbox jamais lue ni ecrite"
printf '0x1d021008 0x00000001\n0x1d020100 0x80240100\n' >> "$T/mem"
run "p3 : mux de LITTLE a 1 (APLL)" "console=tty0 zboot.dvfs=read" "dvfs etat"
has "little : APLL 0x1d020100 = 0x80240100" && has "FREQ little 936" && ok "APLL lu quand MUX_PLL_CPUCL0 bit 0 = 1" || ko "apll"
fv_tout; printf '0x%08x 0x%08x\n' $((0x02062000 + 0x1400 + 8)) 2100000 >> "$T/mem"
run "p4 : fvmap de big non decroissante" "console=tty0 zboot.dvfs=read" "dvfs set big 520"
[ $RC -eq 2 ] && has "big : niveau 1 de la fvmap incoherent" && ok "refus (code 2)" || ko "code $RC"

# q : canal 0 : table des canaux à 0x8000 ; tx_rear 0x9000, tx_front 0x9004,
# rx_rear 0x9008, rx_front 0x900c, tx_base 0xa000, rx_base 0xb000, q_len 8,
# taille 16
canal0() {
	fv_tout
	printf '%s\n' "0x02040008 0x00008000" "0x02040018 0x00000001" "0x02041000 0x00000000" \
		"0x02041010 0x00009000" "0x02041014 0x00009004" "0x02041018 0x0000a000" "0x02041028 0x00009008" \
		"0x0204102c 0x0000900c" "0x02041030 0x0000b000" "0x02041034 0x00000008" "0x02041038 0x00000010" >> "$T/mem"
}
canal0; echo "0x1d120120 0x80140100" >> "$T/mem"	# le PLL de big à 520 MHz (comme s'il avait suivi)
rm -f "$T/muet"
run "q : zboot.dvfs=on, set big 520" "console=tty0 zboot.dvfs=on" "dvfs set big 520"
[ $RC -eq 0 ] && has "DEMANDE big 520 ok" && ok "code 0, PLL relu 520 MHz" || ko "code $RC"
W=$(ecrit3 | cut -d' ' -f2,4 | tr '\n' ' ')
[ "$W" = "0x15900020 0x00000001 0x02043000 0x00010004 0x02043004 0x0007ef40 0x02043008 0x00000000 0x0204300c 0x00000000 0x02042004 0x00000001 0x15900008 0x00010000 0x02042008 0x00000001 0x15900020 0x00000001 " ] \
	&& ok "ecritures : INTCR1 1 (file rx videe), {0x00010004, 520000, 0, 0} dans tx[0], tx_front 1, INTGR0 0x10000, puis rx_rear 1, INTCR1 1" || ko "ecritures : $W"
has "ecrit : commande w0=0x00010004 w1=0x0007ef40" && ok "commande affichee avant envoi" || ko "affichage"
grep -qE '^DEVMEM 0x1d12[0-9a-f]+ 32 ' "$T/devmem.log" && ko "CMU ecrit" || ok "PLL et CMU seulement lus"
canal0
run "q2 : zboot.dvfs=on, PLL qui ne suit pas" "console=tty0 zboot.dvfs=on" "dvfs set big 520"
[ $RC -eq 3 ] && has "le PLL NE CONFIRME PAS 520 MHz" && ok "code 3" || ko "code $RC"
canal0
run "q3 : zboot.dvfs=on, refus avant tout acces APM" "console=tty0 zboot.dvfs=on" "dvfs set big 2080"
[ $RC -eq 2 ] && [ -z "$(ecrit3)" ] && ok "big 2080 refuse, aucune ecriture" || ko "code $RC $(ecrit3)"
: > "$T/mem"

# --- CODEC (2026-12-06) ---
run "r1 : codec etat, dry" "$DRY" "codec etat"
[ $RC -eq 0 ] && ok "code 0" || ko "code $RC"
has "LDO17M (0x56, vdd_pmic_codec_1p8 1800 mV) : lu 0xec (vsel 44, bits 7:6 = 3)" && ok "LDO17M lu 0xec" || ko "LDO17M"
has "LDO18M (0x57, vdd_codec_1p2 1200 mV) : lu 0x28 (vsel 40, bits 7:6 = 0)" && has "LDO18M ETEINT" && ok "LDO18M lu 0x28, eteint" || ko "LDO18M"
has "ecrirait" && ko "une ecriture est annoncee" || ok "aucune ecriture annoncee"
no_hw

run "r2 : codec on, dry" "$DRY" "codec on"
[ $RC -eq 0 ] && ok "code 0" || ko "code $RC"
has "LDO18M : 0x28 -> 0xe8 (simulation, relu 0xe8)" && ok "0x57 : 0x28 -> 0xe8 (bits 7:6 = 11, l.12467)" || ko "0x57"
has "w1=0x00c0c002 (reg 0x57, valeur 0xc0, masque 0xc0)" && ok "commande 0x57 : valeur 0xc0, masque 0xc0 (la tension n'est pas ecrite)" || ko "commande"
[ "$(grep -c ecrirait "$T/out")" = 1 ] && ok "une seule ecriture annoncee" || ko "ecritures : $(grep ecrirait "$T/out")"
grep -q "ecrirait.*reg 0x56" "$T/out" && ko "0x56 ecrit" || ok "0x56 (LDO17M) jamais ecrit"
before "LDO17M (0x56" "LDO18M : 0x28 -> 0xe8" && before "LDO18M : 0x28 -> 0xe8" "pause 5 ms" && ok "ordre : LDO17M lu, LDO18M, 5 ms" || ko "ordre"
[ "$(cat "$T/usleep.log")" = "USLEEP 5000" ] && ok "usleep 5000 (enable-ramp-delay)" || ko "usleep : $(cat "$T/usleep.log")"
has "simulation : rien n'a ete allume" && ok "message final de simulation" || ko "message final"
no_hw

run "r3 : codec on, deja allume (0xe8)" "$DRY" "codec on" ZACPM_SIM_57=0xe8
[ $RC -eq 0 ] && has "LDO18M : deja 0xe8, aucune commande" && ! has ecrirait && ok "aucune commande" || ko "code $RC"
no_hw

run "r4 : codec on, LDO17M eteint (0x2c)" "$DRY" "codec on" ZACPM_SIM_56=0x2c
[ $RC -eq 2 ] && has "le codec n'a pas ses alimentations de coeur" && ! has ecrirait && ok "code 2, rien d'ecrit" || ko "code $RC"
has "LDO18M (0x57" && ko "0x57 lu malgre LDO17M eteint" || ok "0x57 pas touche"
no_hw

run "r5 : codec on, VSEL inattendu sur 0x57 (0x29)" "$DRY" "codec on" ZACPM_SIM_57=0x29
[ $RC -eq 1 ] && has "vsel 41, Samsung 40 : RIEN N'EST ECRIT" && ! has ecrirait && ok "code 1, refus" || ko "code $RC"
no_hw

run "r6 : codec off depuis 0xe8, dry" "$DRY" "codec off" ZACPM_SIM_57=0xe8
[ $RC -eq 0 ] && has "LDO18M : 0xe8 -> 0x28 (simulation, relu 0x28)" && has "w1=0x00c00002 (reg 0x57, valeur 0x00, masque 0xc0)" && ok "0x57 : 0xe8 -> 0x28" || ko "code $RC"
no_hw

run "r7 : codec avec une commande inconnue" "$DRY" "codec set 0x57"
[ $RC -eq 2 ] && has "usage : zacpm-b1lte codec" && ok "usage, code 2" || ko "code $RC"
no_hw

run "s1 : zboot.acpm=on ne vaut pas pour le codec" "console=tty0 zboot.acpm=on" "codec mode"
[ "$(cat "$T/out")" = dry ] && ok "mode dry" || ko "mode $(cat "$T/out")"
touch "$T/conf/codec.read"
run "s2 : codec.read" "$DRY" "codec mode"
[ "$(cat "$T/out")" = read ] && ok "codec.read : read" || ko "mode $(cat "$T/out")"
run "s3 : zboot.codec=dry avant codec.read" "console=tty0 zboot.codec=dry" "codec mode"
[ "$(cat "$T/out")" = dry ] && ok "ligne de commande d'abord" || ko "mode $(cat "$T/out")"
touch "$T/conf/codec.off"
run "s4 : codec.off l'emporte sur zboot.codec=on" "console=tty0 zboot.codec=on" "codec on"
[ $RC -eq 4 ] && has "codec coupe" && ok "code 4, rien lu ni ecrit" || ko "code $RC"
no_hw
rm -f "$T/conf/codec.off" "$T/conf/codec.read"
run "s5 : zboot.codec=read, faux /dev/mem vide" "console=tty0 zboot.codec=read" "codec etat"
[ $RC -eq 1 ] && has "pas de table de canaux ACPM" && [ -z "$(ecrit3)" ] && ok "arret avant toute commande, aucune ecriture" || ko "code $RC $(ecrit3)"
run "s6 : zboot.codec=on, faux /dev/mem vide" "console=tty0 zboot.codec=on" "codec on"
[ $RC -eq 1 ] && [ -z "$(ecrit3)" ] && ok "arret, aucune ecriture devmem" || ko "code $RC $(ecrit3)"
touch "$T/conf/codec.on"
run "s7 : codec.on" "$DRY" "codec mode"
[ "$(cat "$T/out")" = on ] && ok "codec.on : on" || ko "mode $(cat "$T/out")"
rm -f "$T/conf/codec.on"
# 0.5.2 (forme B, décision de x13alx du 2026-12-12) : les témoins dans les données
touch "$T/donnees/codec.off" "$T/conf/codec.on"
run "s8 : codec.off des données l'emporte sur codec.on de l'image et zboot.codec=on" "console=tty0 zboot.codec=on" "codec on"
[ $RC -eq 4 ] && has "codec coupe" && ok "code 4, rien lu ni ecrit" || ko "code $RC"
no_hw
rm -f "$T/donnees/codec.off"; touch "$T/donnees/codec.read"
run "s9 : codec.read des données avant codec.on de l'image" "$DRY" "codec mode"
[ "$(cat "$T/out")" = read ] && ok "codec.read des données : read" || ko "mode $(cat "$T/out")"
touch "$T/donnees/codec.on"
run "s10 : codec.on des données avant codec.read des données" "$DRY" "codec mode"
[ "$(cat "$T/out")" = on ] && ok "codec.on des données : on" || ko "mode $(cat "$T/out")"
rm -f "$T/donnees/codec.on" "$T/donnees/codec.read" "$T/conf/codec.on"

# t : le noyau tient l'ACPM (socle, 06-socle.md section 12) : refus, code 5,
# avant tout accès, en simulation comme en mode réel, pour chaque usage
mkdir -p "$T/run/zsocle-b1lte"; : > "$T/run/zsocle-b1lte/acpm"
for u in "touch on" "touch off" "etat" "rtc" "rtc set" "codec etat" "codec on" "dvfs etat" "dvfs set big 1378"; do
	for c in "$DRY" "console=tty0 zboot.acpm=on zboot.codec=on zboot.dvfs=on zboot.clock=on"; do
		run "t : socle, $u ($c)" "$c" "$u"
		[ $RC -eq 5 ] && has "ACPM tenue par le noyau" && [ ! -s "$T/devmem.log" ] && [ ! -d "$T/run/zacpm-b1lte.lock" ] &&
			ok "code 5, aucun devmem, verrou non pris" || ko "socle, $u : code $RC, devmem $(wc -l < "$T/devmem.log")"
	done
done
run "t : socle, rtc mode (lecture de la configuration seulement)" "$DRY" "rtc mode"
[ $RC -eq 0 ] && ok "rtc mode repond encore (aucun acces)" || ko "rtc mode : code $RC"
rm -rf -- "${T:?}/run/zsocle-b1lte"
run "t : sans la marque, touch on" "$DRY" "touch on"
[ $RC -eq 0 ] && ok "sans la marque : comme avant" || ko "sans la marque : code $RC"

# u : zrtc-b1lte occupé (revue croisée du shell 13, défauts 1 et 2) : zacpm
# prend le verrou, voit « occupe », le rend et recule ; 5 s : arrêt sans commande
mkdir -p "$T/zrtc/parameters"; echo Y > "$T/zrtc/parameters/occupe"
run "u1 : zrtc-b1lte occupe tout le temps" "$DRY" "touch on"
[ $RC -eq 1 ] && has "zrtc-b1lte occupe" && [ ! -s "$T/devmem.log" ] && [ ! -d "$T/run/zacpm-b1lte.lock" ] &&
	ok "zrtc occupe : verrou rendu, arret apres 5 s, aucune commande" || ko "zrtc occupe : code $RC"
echo N > "$T/zrtc/parameters/occupe"
run "u2 : zrtc-b1lte present, libre" "$DRY" "touch on"
[ $RC -eq 0 ] && ok "zrtc libre : comme avant" || ko "zrtc libre : code $RC"
rm -rf -- "${T:?}/zrtc"
grep -c 'SEQ % 47 + 1' "$Z" | grep -qx 5 && ! grep -q 'SEQ % 63' "$Z" &&
	ok "numeros de sequence 1 a 47 partout (zrtc-b1lte prend 48 a 63)" || ko "numeros de sequence"

[ -z "$(ls "$T/run")" ] && ok "verrou libere" || ko "verrou reste : $(ls "$T/run")"
echo
if [ $FAIL = 0 ]; then echo "TOUT OK"; else echo "ECHECS"; exit 1; fi

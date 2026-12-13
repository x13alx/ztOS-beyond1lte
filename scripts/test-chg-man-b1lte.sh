#!/bin/bash
# test-chg-man-b1lte.sh : test à vide de la charge de ztOS 0.4.1 (mode man),
# sur le PC, sans téléphone. Écrit pour ztOS beyond1lte, 2026-11-26.
#
# Lancement (WSL, depuis la racine du dépôt) :
#   bash scripts/test-chg-man-b1lte.sh
# Depuis Windows (PowerShell, à la racine du dépôt) :
#   wsl -e bash scripts/test-chg-man-b1lte.sh
# Il faut : bash, dash, sed, grep, awk, coreutils (timeout). Durée : ~4 min (240 s
# relevées le 2026-12-12).
#
# Tout tourne dans un dossier temporaire (mktemp -d, effacé à la fin) ; les
# chemins /proc/cmdline, /dev/kmsg, /run, /sys/bus et /usr/local/bin/zchg des
# copies sont redirigés vers lui. Aucune écriture hors de ce dossier.
#
# Faux MAX77705 À ÉTAT : i2cset écrit dans des fichiers que i2cget relit
# (WDTCLR, bits 1:0 de CNFG_06, s'efface seul). Valeurs de départ = S-Boot :
# CNFG_09 0x23 (900 mA), CNFG_02 0x52 (900 mA, bits 7:6 = 01 : la valeur brute
# relevée sur le téléphone ; 0x12 avant le 2026-12-06), CNFG_00 0x05,
# CNFG_04 0x13 (4 350 mV), CNFG_06 0x0c (CHGPROT 3), CNFG_12 0x08.
# Chaque lecture de BC_STATUS (une par tour de zchg) est notée « P », chaque
# écriture « W <reg> <valeur> » (CNFG_06 : « K », relance du chien de garde).
#
#   A zchg man, port USB-C du PC (SDP + Rp 3 A) : exactement CNFG_09 0x3b
#     puis CNFG_02 0x1e, chacune relue, rien d'autre tant que rien ne change
#   B débranchement : retour à 0x23 / 0x12 relus ; rebranchement : 0x3b / 0x1e
#   C chien de garde du chargeur : au 1er tour puis tous les 5 tours, avec
#     ou sans câble, CNFG_06 0x0c -> 0x0d (CHGPROT gardé)
#   D AFC coupée (chargeur secteur DCP) : ni i2ctransfer ni écriture 0x25,
#     plafond 1500 / 1500
#   E relu différent : arrêt, CNFG_09 remis, code 2
#   F batterie 52 °C : ni CNFG_00 ni CNFG_04, valeurs de S-Boot, arrêt
#   G CHGPROT verrouillé : aucune écriture, arrêt
#   H signal TERM : valeurs de S-Boot remises, arrêt ; H2 à H10 (2026-12-12) :
#     TERM pendant la lecture de l'ADC (verrou /run/adc.lock rendu), lecture
#     de CON1 vide (ni écriture ni arrêt fatal), verrou de zbatt laissé, rm
#     du verrou tué avant d'agir (refait), puis après (verrou repris par
#     zbatt, laissé), dry tué pendant la lecture (verrou rendu, code 143),
#     détenteur mort par KILL (verrou repris par marqueur exclusif)
#   I deux zchg : le 2e refuse, aucune écriture
#   J dry inchangé : aucune écriture, pas de relance du chien de garde
#   K wdt-pet.sh en dry, on, off et sans zboot.chg ; en man : sans zchg
#     (relances continues), puis /run/zchg.pid qui apparaît (plus aucune
#     relance ensuite, même pid effacé), puis marque déjà posée
#   L guards/zchg en dry, man et on
#   M build-boot-b1lte.sh : choix_chg pour les 14 profils, contrôles
#   N S-Boot CNFG_02 0x52 (valeur brute relevée : bits 7:6 = OTG_ILIM 900 mA,
#     max77705_charger.h:182-188, posés par max77705_charger.c:927-930) :
#     écriture 0x5e relue, retour 0x52 au débranchement et à l'arrêt (TERM,
#     câble branché ou non), bits 7:6 jamais touchés ; dry : 0x52 -> 0x5e
# Complété le 2026-12-04 (ztOS 0.4.5, charge réelle d'office, mode reel) :
#   M root : reel par défaut, dry (secours), man ; K et L : reel ;
#   O zchg reel : deux paliers seulement (0x23 / 0x12, 0x3b / 0x1e), SDP sans
#     Rp et froid 1er palier -> S-Boot, froid 2e palier et 52 °C -> arrêt,
#     départ sur les valeurs de l'essai ou inconnu, TERM, palier modifié
#     refusé, marque /run/zboot.chg-zchg ;
#   P controle_charge de layer.sh sur une fausse racine et des pièges.
# Complété le 2026-12-06 (ztOS 0.5, étude de la charge rapide, simulation) :
#   Q zchg afc sur un faux chargeur AFC (EP-TA200) : demande de 9 V au 2e tour,
#     entrée 500 mA pendant le changement, réponse lue (résultat, VBADC, VBADC
#     0 -> registre), 1650 / 2350 ensuite, un seul essai, retour à 5 V avant
#     les valeurs de S-Boot (TERM, 3 h, chargeur chaud), valeurs de l'AFC
#     refusées hors du mode afc ; L, M : afc refusé par guards/zchg, choix_chg
#     et wdt-pet.sh.
# Complété le 2026-12-06 (décisions de x13alx, charge réelle, simulation) :
#   O plus aucun arrêt sur les valeurs de départ ; référence fixe 0x23 / 0x12 ;
#     câble du départ jamais au-dessus de S-Boot, sauf USB-C 3 A ; O8 : les
#     trois départs relevés (0x23 / 0x52, 0x47 / 0x6a, 0x13 / 0x49) et d'autres ;
#   S séance de la charge rapide (refaite le 2026-12-07 : fichier de séance) (décision de x13alx du 2026-12-06) : choix_afc
#     et controle_afc_cmdline de build-boot-b1lte.sh ; prepare-afc-b1lte.sh
#     (wdt-pet.sh et guards/zchg de la séance, complément de
#     zchg-b1lte.service) ; wdt-pet.sh de la séance (afc comme reel) contre
#     celui de l'image (relance gardée) ; l'image inchangée ; afc.sh ne lance
#     rien avant le « oui ».
#   R arrêt de condition, reprise au rebranchement (3 fois au plus), arrêt
#     définitif ensuite ; /run/zchg.arret et l'avertissement (faux systemctl).
# Modifié le 2026-12-12 (constat S2, branche 052-charge-demarrage) : plus de
#   règle du câble du départ ; O3, O8a, O8d, O8e, Q8, Q10, V7 attendent la
#   conduite d'un câble branché après le démarrage.
set -u
cd "$(dirname "$0")/.."
REPO=$PWD
Z=$REPO/kernel/beyond1lte/zchg-b1lte.sh
W=$REPO/kernel/beyond1lte/wdt-pet.sh
G=$REPO/devices/samsung-beyond1lte/overlay/usr/local/lib/zboot/guards/zchg
BB=$REPO/scripts/build-boot-b1lte.sh
for f in "$Z" "$W" "$G" "$BB"; do [ -f "$f" ] || { echo "absent : $f" >&2; exit 2; }; done
T=$(mktemp -d)
# verrou de l'ADC (2026-12-12) : VIF, un PID vivant (zbatt qui tient le
# verrou) ; MORT et MORT2, des PID de processus finis (détenteurs tués par KILL)
VIF=$(sh -c 'sleep 100000 > /dev/null 2>&1 & echo $!')	# hors des tâches du shell : un « wait » du banc ne l'attend pas
( : ) & MORT=$!; wait "$MORT"
( : ) & MORT2=$!; wait "$MORT2"
trap 'kill "$VIF" 2>/dev/null; rm -rf "${T:?}"' EXIT
FAIL=0 NOK=0
ok() { echo "  ok  $*"; NOK=$((NOK + 1)); }
ko() { echo "  KO  $*"; FAIL=1; }
chk() { if eval "$1"; then ok "$2"; else ko "$2"; fi; }

mkdir -p "$T/bin" "$T/run" "$T/r" "$T/sys/bus/platform/devices/15d60000.i2c/i2c-7" "$T/zbin"

# ---- faux outils ----
cat > "$T/bin/i2cget" <<EOS
#!/bin/sh
if [ "\$5" = w ]; then cat $T/vc; exit 0; fi
case "\$3:\$4" in
0x25:0x08) v=\$(cat $T/bc); echo "P \$v" >> $T/seq; echo \$v; exit 0 ;;
0x25:0x0a) cat $T/cc; exit 0 ;;
0x25:0x06) [ -f $T/vb ] && cat $T/vb || echo 0x90; exit 0 ;;
esac
f=$T/r/\$3_\$4
[ -f "\$f" ] && cat "\$f" || echo 0x00
EOS
cat > "$T/bin/i2cset" <<EOS
#!/bin/sh
v=\$(printf 0x%02x "\$5")
if [ "\$3:\$4" = 0x69:0xbd ]; then echo "K \$v" >> $T/seq; else echo "W \$3 \$4 \$v" >> $T/seq; fi
echo "I2CSET \$*" >> $T/writes
[ -e "$T/stuck_\$4" ] && exit 0
# WDTCLR (bits 1:0 de CNFG_06) s'efface seul
[ "\$3:\$4" = 0x69:0xbd ] && v=\$(printf 0x%02x \$((\$5 & ~3)))
echo "\$v" > "$T/r/\$3_\$4"
EOS
cat > "$T/bin/i2ctransfer" <<EOS
#!/bin/sh
echo "I2CTRANSFER \$*" >> $T/writes
echo "T \$*" >> $T/seq
# faux chargeur AFC (cas Q) : 0x46 -> VBADC $T/vb9 (9 V), 0x08 -> 0x20 (5 V) ;
# lecture 0x51 : réponse $T/afcresp (« opcode résultat VBADC »)
case "\$*" in
*" 0x46") [ -f $T/vb9 ] && cp $T/vb9 $T/vb ;;
*" 0x08") echo 0x20 > $T/vb ;;
*"0x51 r3") [ -f $T/afcresp ] && cat $T/afcresp ;;
esac
exit 0
EOS
# devmem : écritures notées dans $T/dm (pas dans seq, que A à R lisent) ;
# H2, H7 : $T/term_con2, TERM à zchg (pid de /run/zchg.pid, sinon le shell
# appelant : dry n'écrit pas de pid) pendant la lecture de CON2, verrou de
# l'ADC tenu, une fois ; H3 : $T/con1_vide, lecture de CON1 vide (devmem tué)
cat > "$T/bin/devmem" <<EOS
#!/bin/sh
a=\$((\$1))
if [ \$# -ge 3 ]; then
	echo "\$a \$3" >> $T/dm
	[ "\$a" = \$((0x15c40004)) ] && echo \$((\$3 & 0xf)) > $T/ch
	[ "\$a" = \$((0x10050008)) ] && echo R >> $T/seq
	exit 0
fi
if [ "\$a" = \$((0x15c40004)) ] && [ -f $T/term_con2 ]; then
	/bin/rm -f $T/term_con2; p=\$(cat $T/run/zchg.pid 2>/dev/null) || p=\$PPID; kill -TERM "\$p"
fi
[ "\$a" = \$((0x15c40000)) ] && [ -f $T/con1_vide ] && exit 0
case \$a in
\$((0x10050000))) echo 0x0000ff39 ;;
\$((0x10050004))) echo 0x00005cfd ;;
\$((0x10050008))) echo 0x00001000 ;;
\$((0x15c40008))) echo \$((0x80000000 | \$(cat $T/raw\$(cat $T/ch)))) ;;
*) echo 0 ;;
esac
EOS
# rm du verrou de l'ADC (H5, H6), une fois, sinon le vrai rm :
# $T/rm_tue_avant : TERM à zchg et sortie « tué » (143) sans rien retirer ;
# $T/rm_tue_apres : retiré, puis zbatt le reprend aussitôt (PID vivant VIF),
# puis TERM à zchg et sortie « tué » (143)
cat > "$T/bin/rm" <<EOS
#!/bin/sh
case "\$*" in
*adc.lock*)
	if [ -f $T/rm_tue_avant ]; then
		/bin/rm -f $T/rm_tue_avant; kill -TERM "\$(cat $T/run/zchg.pid)"; exit 143
	elif [ -f $T/rm_tue_apres ]; then
		/bin/rm -f $T/rm_tue_apres "\$@"; echo $VIF > $T/run/adc.lock; kill -TERM "\$(cat $T/run/zchg.pid)"; exit 143
	fi ;;
esac
exec /bin/rm "\$@"
EOS
# faux systemctl : la demande d'avertissement (zgardes-avertir-b1lte) notée
cat > "$T/bin/systemctl" <<EOS
#!/bin/sh
echo "\$*" >> $T/sysctl
EOS
chmod +x "$T"/bin/*
echo 0 > "$T/ch"

# copie de zchg-b1lte : chemins redirigés, tours de 0,2 s au lieu de 3 s.
# La lecture de BC_STATUS de l'attente lit $T/bc (sans « P » dans seq), sur
# le modèle de lire8 : variable, puis calcul, -1 si la lecture échoue. Avant
# le 2026-12-12 : « _b=$(($(cat … || echo -1))) » ; un TERM de timeout
# pendant ce cat (sous-shell tué) laissait « $(( )) » vide, erreur fatale de
# dash, zchg mort sans son piège : O9, N et Q5 en KO, 2 à 10 % des passages
# (défaut du banc, absent de zchg ; voir docs/journal.md, 2026-12-12).
sed -e "s#/proc/cmdline#$T/cmdline#; s#> /dev/kmsg#>> $T/kmsg#; s#/run/#$T/run/#g; s#/sys/bus#$T/sys/bus#; s#sleep 3#sleep 0.2#; s#^\t\tsleep 0.5\$#\t\tsleep 0.04#; s#lire8 0x25 0x08; _b=\$R8#if _b=\$(cat $T/bc 2>/dev/null); then _b=\$((_b)); else _b=-1; fi#" "$Z" > "$T/z.sh"
grep -q 'if _b=$(cat ' "$T/z.sh" || { echo "essai : la lecture de l'attente n'a pas été remplacée"; exit 1; }

# set_in <brut batterie> <brut chargeur> <brut usb> <VCELL mV> (tables NTC du S10,
# comme scripts/test-zchg-b1lte.sh : 1828 / 1787 / 1816 = 30 °C, 1001 = 52 °C)
set_in() { echo "$1" > "$T/raw4"; echo "$2" > "$T/raw3"; echo "$3" > "$T/raw1"; echo $(( $4 * 1000000 / 78125 )) > "$T/vc"; }
reset() {	# reset <cmdline> [CNFG_02, 0x52 par défaut, brut relevé sur le téléphone] : registres de S-Boot, journaux vides
	echo "console=tty0 $1" > "$T/cmdline"
	rm -rf "${T:?}"/run/* "${T:?}"/r/* "${T:?}"/stuck_* "${T:?}"/vb "${T:?}"/vb9 "${T:?}"/afcresp "${T:?}"/term_con2 "${T:?}"/con1_vide "${T:?}"/rm_tue_avant "${T:?}"/rm_tue_apres "${T:?}"/dm
	echo 0x23 > "$T/r/0x69_0xc0"; echo "${2:-0x52}" > "$T/r/0x69_0xb9"; echo 0x05 > "$T/r/0x69_0xb7"
	echo 0x13 > "$T/r/0x69_0xbb"; echo 0x0c > "$T/r/0x69_0xbd"; echo 0x08 > "$T/r/0x69_0xc3"
	: > "$T/kmsg"; : > "$T/seq"; : > "$T/writes"; rm -f "$T/sysctl"
	set_in 1828 1787 1816 4000
}
# apres_depart : zchg relancé, valeurs de S-Boot déjà gardées, câble branché
# APRÈS le départ (pas de /run/zchg.depart, donc pas de plafond)
apres_depart() { echo "35 82 5 19" > "$T/run/zboot.chg-sboot"; }
avert() { [ -f "$T/sysctl" ] && grep -c "^start --no-block zgardes-avertir-b1lte.service$" "$T/sysctl" || echo 0; }
arret() { sed -n "${1}p" "$T/run/zchg.arret" 2>/dev/null; }	# arret N : ligne N de /run/zchg.arret
# runz <secondes> <signal> : zchg sous dash ; RC = code de sortie de dash
# (KILL : pas de trap, l'état reste tel quel ; TERM : le trap de zchg joue)
runz() {
	env PATH="$T/bin:$PATH" timeout -s "$2" "$1" dash "$T/z.sh" 2>/dev/null; RC=$?
	sleep 0.5	# un sous-shell d'adc (lecture en cours) finit seul
}
reg() { cat "$T/r/0x69_$1"; }
wlist() { grep '^W ' "$T/seq" | cut -d' ' -f3,4 | tr '\n' ' ' | sed 's/ $//'; }
kmsg() { grep -c -- "$1" "$T/kmsg"; }
show() { sed 's/^zboot| chg\[[a-z]*\]: /      | /' "$T/kmsg"; }

echo "### A : zchg man, port USB-C du PC (SDP 0x81 + Rp 3 A 0x71), batterie 30 °C"
reset "zboot.chg=man"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"
runz 3 KILL
show
chk '[ "$(wlist)" = "0xc0 0x3b 0xb9 0x5e" ]' "A deux écritures, dans l'ordre : CNFG_09 0x3b puis CNFG_02 0x5e (vu : $(wlist))"
chk '[ "$(kmsg "ecrit 0x69:0xc0 (CNFG_09) 0x23 -> 0x3b, relu 0x3b : entree 1500 mA")" = 1 ]' "A CNFG_09 relu 0x3b, journalisé (entrée 1500 mA)"
chk '[ "$(kmsg "ecrit 0x69:0xb9 (CNFG_02) 0x52 -> 0x5e, relu 0x5e : charge 1500 mA")" = 1 ]' "A CNFG_02 relu 0x5e, journalisé (charge 1500 mA)"
chk '[ "$(grep -c "^P" "$T/seq")" -ge 5 ]' "A rien d'autre sur $(grep -c "^P" "$T/seq") tours (au moins 5)"
chk '[ "$(reg 0xc0)" = 0x3b ] && [ "$(reg 0xb9)" = 0x5e ] && [ "$(reg 0xb7)" = 0x05 ] && [ "$(reg 0xbb)" = 0x13 ]' "A état final : CNFG_09 0x3b, CNFG_02 0x5e, CNFG_00 et CNFG_04 inchangés"
chk '! grep -q "^T \|^W 0x25" "$T/seq"' "A ni AFC ni écriture sur 0x25"
chk '[ "$(kmsg "relu different\|CHGPROT verrouille\|illisible\|ARRET")" = 0 ]' "A aucune ligne d'alerte"
chk '[ "$(kmsg "MANUEL : CNFG_09 et CNFG_02 seulement")" = 1 ] && [ "$(kmsg "AFC 9 V non tentee (man)")" = 0 ]' "A annonce du mode man ; AFC non évoquée (SDP)"

echo "### B : branché, débranché, rebranché"
reset "zboot.chg=man"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"
( sleep 1.2; echo 0x00 > "$T/bc"; echo 0x00 > "$T/cc"; sleep 1.2; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc" ) &
runz 3.8 KILL; wait
show
chk '[ "$(wlist)" = "0xc0 0x3b 0xb9 0x5e 0xc0 0x23 0xb9 0x52 0xc0 0x3b 0xb9 0x5e" ]' "B écritures : 0x3b 0x5e, puis 0x23 0x52 (référence), puis 0x3b 0x5e (vu : $(wlist))"
chk '[ "$(kmsg "ecrit 0x69:0xc0 (CNFG_09) 0x3b -> 0x23, relu 0x23 : entree 900 mA, reference 0x23 / 0x12, plus de cable")" = 1 ]' "B débranché : CNFG_09 relu 0x23 (900 mA)"
chk '[ "$(kmsg "ecrit 0x69:0xb9 (CNFG_02) 0x5e -> 0x52, relu 0x52 : charge 900 mA, reference 0x23 / 0x12, plus de cable")" = 1 ]' "B débranché : CNFG_02 relu 0x52 (900 mA)"
# retour dans le tour même où BC_STATUS vaut 0 : la ligne qui suit le 1er
# « P 0x00 » est l'écriture de CNFG_09 à 0x23 (en vrai : 3 s au plus)
chk '[ "$(awk "f{print; exit} /^P 0x00/{f=1}" "$T/seq")" = "W 0x69 0xc0 0x23" ]' "B retour aux valeurs de S-Boot dans le premier tour sans câble"

echo "### C : chien de garde du chargeur (1er tour puis tous les 5 tours)"
# séquence de A + B rejouée : K avant chaque tour 0, 5, 10... et nulle part ailleurs
# (le 1er « P » est la lecture du câble au départ, avant le 1er tour : ôté)
reset "zboot.chg=man"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"
( sleep 0.8; echo 0x00 > "$T/bc"; sleep 2.2; echo 0x81 > "$T/bc" ) &
runz 3.6 KILL; wait
pat=$(sed '1{/^P/d}' "$T/seq" | awk '/^K/{k=1; next} /^P/{ if ((p % 5 == 0) != k) bad=bad" tour"p; p++; k=0 } END{print (bad == "" ? "ok" : bad) " " p}')
nk=$(grep -c '^K' "$T/seq")
chk '[ "${pat%% *}" = ok ]' "C relance avant les tours 0, 5, 10... seulement ($nk relances, ${pat##* } tours)"
chk '[ "$(grep "^K" "$T/seq" | sort -u)" = "K 0x0d" ]' "C valeur écrite 0x0d : WDTCLR 01, CHGPROT 3 gardé"
chk '[ "$(head -n1 "$T/seq" | cut -c1)" = P ] && [ "$(sed -n 2p "$T/seq")" = "K 0x0d" ]' "C au départ : la lecture du câble (BC_STATUS, lecture seule), puis la relance, avant tout réglage"
chk 'awk "p ~ /^K/ && /^P 0x00/ {f=1} {p=\$0} END{exit !f}" "$T/seq"' "C relance aussi sans câble"
chk '[ "$(reg 0xbd)" = 0x0c ]' "C CNFG_06 relu 0x0c (WDTCLR s'efface seul)"

echo "### D : AFC coupée, chargeur secteur (DCP 0x83 + Rp 3 A)"
# (branché après le départ : sur le câble du départ, voir O3)
reset "zboot.chg=man"; apres_depart; echo 0x83 > "$T/bc"; echo 0x71 > "$T/cc"
runz 2 KILL
show
chk '[ "$(wlist)" = "0xc0 0x3b 0xb9 0x5e" ]' "D plafond man 1500 / 1500 : CNFG_09 0x3b, CNFG_02 0x5e (vu : $(wlist))"
chk '! grep -q "^T \|^W 0x25" "$T/seq"' "D ni i2ctransfer ni écriture 0x25"
chk '[ "$(kmsg "AFC 9 V non tentee (man)")" = 1 ]' "D « AFC 9 V non tentee (man) »"

echo "### E : CNFG_02 relu différent (registre qui ne prend pas l'écriture)"
reset "zboot.chg=man"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"; touch "$T/stuck_0xb9"
runz 3 KILL
show
chk '[ "$RC" = 2 ]' "E arrêt, code 2 (vu : $RC)"
chk '[ "$(kmsg "CNFG_02 : relu different, 0x52 au lieu de 0x5e")" = 1 ]' "E « relu different » journalisé"
chk '[ "$(wlist)" = "0xc0 0x3b 0xb9 0x5e 0xc0 0x23" ] && [ "$(reg 0xc0)" = 0x23 ] && [ "$(reg 0xb9)" = 0x52 ]' "E CNFG_09 remis à 0x23, CNFG_02 resté 0x52 (vu : $(wlist))"
chk '[ "$(kmsg "ARRET : CNFG_02 deja a 0x52 (reference 0x23 / 0x12)")" = 1 ] && [ ! -e "$T/run/zchg.pid" ]' "E CNFG_02 constaté à 0x52 ; /run/zchg.pid effacé"
chk '[ "$(avert)" = 1 ] && [ "$(arret 1 | cut -d" " -f2)" = fin ] && [ "$(arret 2)" = "CNFG_02 relu different" ] && [ "$(kmsg "reprise")" = 0 ]' "E arrêt définitif (écriture relue différente) : /run/zchg.arret « fin », avertissement demandé, pas de reprise"

echo "### F : batterie de 30 °C à 52 °C en cours de charge"
reset "zboot.chg=man"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"
( sleep 1; set_in 1001 1787 1816 4000 ) &
runz 3 KILL; wait
show
chk '[ "$RC" != 2 ] && [ ! -e "$T/run/zchg.pid" ] && [ -s "$T/run/zchg.attente" ]' "F arrêt de condition : zchg reste en vie (vu : $RC), zchg.pid remplacé par zchg.attente"
chk '[ "$(wlist)" = "0xc0 0x3b 0xb9 0x5e 0xc0 0x23 0xb9 0x52" ]' "F 0x3b 0x5e puis retour 0x23 0x52, ni CNFG_00 ni CNFG_04 (vu : $(wlist))"
chk '[ "$(kmsg "ARRET (1/3) : sdp (Rp 3A), sante overheat")" = 1 ]' "F raison journalisée : santé overheat (arrêt 1 sur 3)"
chk '[ "$(sed -n "/^W 0x69 0xb9 0x52/,\$p" "$T/seq" | grep -c "^K")" = 0 ] && [ "$(sed -n "/^W 0x69 0xb9 0x52/,\$p" "$T/seq" | grep -c "^P")" -ge 3 ]' "F plus aucune relance du chien de garde après l'arrêt"
chk '[ "$(avert)" = 1 ] && [ "$(arret 1 | cut -d" " -f2)" = condition ] && arret 2 | grep -q "sante overheat"' "F /run/zchg.arret « condition » et sa raison, avertissement demandé une fois"

echo "### G : CHGPROT verrouillé (CNFG_06 0x00)"
reset "zboot.chg=man"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"; echo 0x00 > "$T/r/0x69_0xbd"
runz 2 KILL
show
chk '[ "$RC" = 2 ] && [ ! -s "$T/writes" ]' "G arrêt (code $RC), aucune écriture"

echo "### H : signal TERM pendant la charge"
reset "zboot.chg=man"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"
runz 1.5 TERM
show
chk '[ "$(wlist)" = "0xc0 0x3b 0xb9 0x5e 0xc0 0x23 0xb9 0x52" ]' "H référence remise (vu : $(wlist))"
chk '[ "$(kmsg "ARRET : signal recu")" = 1 ] && [ "$(reg 0xc0)" = 0x23 ] && [ "$(reg 0xb9)" = 0x52 ]' "H relues 0x23 / 0x52"
# H2 à H7 (2026-12-12) : TERM et lecture de l'ADC. systemctl stop envoie TERM
# à toute l'unité ; un devmem tué rend une lecture vide. Le verrou de l'ADC :
# le fichier /run/adc.lock, qui contient le PID de son détenteur.
# H2 : TERM pendant la lecture de CON2, verrou /run/adc.lock tenu par zchg
reset "zboot.chg=man"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"; touch "$T/term_con2"
runz 2 KILL
chk '[ ! -e "$T/term_con2" ] && [ "$(kmsg "ARRET : signal recu")" = 1 ] && [ ! -e "$T/run/adc.lock" ]' "H2 TERM pendant lire_adc : arrêt, verrou de l'ADC rendu"
chk '[ "$(reg 0xc0)" = 0x23 ] && [ "$(reg 0xb9)" = 0x52 ] && [ ! -e "$T/run/zchg.pid" ]' "H2 référence 0x23 / 0x52, pid effacé (vu : $(reg 0xc0) / $(reg 0xb9))"
# H3 : lecture de CON1 vide : ni écriture de CON1 ni arrêt fatal ; santé ntc
reset "zboot.chg=man"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"; touch "$T/con1_vide"
runz 1.5 TERM
chk '[ -s "$T/dm" ] && ! grep -q "^$((0x15c40000)) " "$T/dm" && [ ! -e "$T/run/adc.lock" ]' "H3 CON1 illisible : CON1 jamais écrit, verrou rendu à chaque lecture"
chk '[ "$(kmsg "sante ntc")" -ge 1 ] && [ "$(kmsg "ARRET : signal recu")" = 1 ] && [ "$(reg 0xc0)" = 0x23 ] && [ "$(reg 0xb9)" = 0x52 ]' "H3 santé ntc, puis TERM : arrêt par le piège, référence 0x23 / 0x52"
# H4 : verrou tenu par zbatt (PID vivant VIF) pendant tout l'essai : zchg attend,
# ne le prend pas, et l'arrêt ne le retire pas
reset "zboot.chg=man"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"; echo "$VIF" > "$T/run/adc.lock"
runz 1 TERM
chk '[ "$(kmsg "ARRET : signal recu")" = 1 ] && [ "$(cat "$T/run/adc.lock")" = "$VIF" ] && ! grep -q "^$((0x15c40004)) " "$T/dm"' "H4 verrou de zbatt : ADC non touché, arrêt, verrou laissé à zbatt"
# H5 : TERM pendant le rm qui rend le verrou, rm tué avant d'agir : refait
reset "zboot.chg=man"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"; touch "$T/rm_tue_avant"
runz 2 KILL
chk '[ ! -e "$T/rm_tue_avant" ] && [ "$(kmsg "ARRET : signal recu")" = 1 ] && [ ! -e "$T/run/adc.lock" ] && [ "$(reg 0xc0)" = 0x23 ] && [ "$(reg 0xb9)" = 0x52 ]' "H5 rm du verrou tué avant d'agir : refait, verrou rendu, arrêt, référence 0x23 / 0x52"
# H6 : rm tué APRÈS avoir retiré le verrou, que zbatt reprend aussitôt :
# zchg ne retire pas le verrou de zbatt
reset "zboot.chg=man"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"; touch "$T/rm_tue_apres"
runz 2 KILL
chk '[ ! -e "$T/rm_tue_apres" ] && [ "$(kmsg "ARRET : signal recu")" = 1 ] && [ "$(cat "$T/run/adc.lock" 2>/dev/null)" = "$VIF" ] && [ "$(reg 0xc0)" = 0x23 ] && [ "$(reg 0xb9)" = 0x52 ]' "H6 rm tué après avoir agi, verrou repris par zbatt : laissé à zbatt, arrêt, référence 0x23 / 0x52"
# H7 : dry, TERM pendant la lecture de CON2 : verrou rendu, aucune écriture,
# zchg mort par TERM comme avant (code 143)
reset "zboot.chg=dry"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"; touch "$T/term_con2"
runz 2 KILL
chk '[ ! -e "$T/term_con2" ] && [ ! -e "$T/run/adc.lock" ] && [ ! -s "$T/writes" ] && [ "$RC" = 143 ]' "H7 dry, TERM pendant lire_adc : verrou rendu, aucune écriture, mort par TERM (code $RC)"
# H8 à H10 (2026-12-12, décision de x13alx) : verrou laissé par un détenteur mort
# (KILL, systemd après TimeoutStopSec). H8 : repris, ADC lu, verrou rendu,
# marqueur de reprise posé. H9 : un preneur vivant tient déjà la reprise de ce
# mort : zchg n'y touche pas. H10 : le preneur est mort lui aussi : marqueur
# suivant, repris.
reset "zboot.chg=man"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"; echo "$MORT" > "$T/run/adc.lock"
runz 1 TERM
chk 'grep -q "^$((0x15c40004)) " "$T/dm" && [ ! -e "$T/run/adc.lock" ] && [ -s "$T/run/adc.lock.mort.$MORT" ] && [ "$(kmsg "ARRET : signal recu")" = 1 ]' "H8 détenteur mort : verrou repris, ADC lu, verrou rendu, arrêt"
chk '[ "$(kmsg "sante ntc")" = 0 ]' "H8 températures lues (aucune santé ntc)"
reset "zboot.chg=man"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"; echo "$MORT" > "$T/run/adc.lock"; echo "$VIF" > "$T/run/adc.lock.mort.$MORT"
runz 1 TERM
chk '! grep -q "^$((0x15c40004)) " "$T/dm" && [ "$(cat "$T/run/adc.lock")" = "$MORT" ] && [ "$(kmsg "ARRET : signal recu")" = 1 ]' "H9 reprise tenue par un vivant : ADC non touché, verrou laissé"
reset "zboot.chg=man"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"; echo "$MORT" > "$T/run/adc.lock"; echo "$MORT2" > "$T/run/adc.lock.mort.$MORT"
runz 1 TERM
chk 'grep -q "^$((0x15c40004)) " "$T/dm" && [ ! -e "$T/run/adc.lock" ] && [ -s "$T/run/adc.lock.mort.$MORT.$MORT2" ]' "H10 preneur mort lui aussi : marqueur suivant, verrou repris puis rendu"

echo "### I : deuxième zchg pendant que le premier tourne"
reset "zboot.chg=man"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"
echo $$ > "$T/run/zchg.pid"
runz 2 KILL
chk '[ "$RC" = 1 ] && [ ! -s "$T/writes" ] && [ "$(kmsg "deja lance (pid $$), arret")" = 1 ]' "I refus (code $RC), aucune écriture"

echo "### J : dry inchangé, même faux chargeur"
reset "zboot.chg=dry"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"
runz 2 KILL
chk '[ ! -s "$T/writes" ]' "J aucune écriture (ni réglage, ni relance du chien de garde)"
chk '[ "$(kmsg "ecrirait 0x69:0xc0 (CNFG_09) 0x23 -> 0x3b")" = 1 ] && [ "$(kmsg "ecrirait 0x69:0xb9 (CNFG_02) 0x52 -> 0x5e")" = 1 ]' "J simulation : « ecrirait » 0x3b puis 0x5e"
reset "zboot.chg=dry"; echo 0x83 > "$T/bc"; echo 0x71 > "$T/cc"
runz 2 KILL
chk '[ "$(kmsg "ecrirait 0x69:0xc0 (CNFG_09) 0x23 -> 0x47 : entree 1800 mA")" = 1 ]' "J dry sur DCP : 1800 / 2100 comme avant (pas de plafond man)"

echo "### K : wdt-pet.sh"
sed -e "s#/sys/bus#$T/sys/bus#; s#/run/#$T/run/#g; s#sleep 5#sleep 0.02#" "$W" > "$T/w.sh"
printf '#!/bin/sh\necho LANCE >> %s/launched\n' "$T" > "$T/zbin/zchg"; chmod +x "$T/zbin/zchg"
# wplan (facultatif) : événements joués pendant que wdt-pet tourne ; wdur : durée
cat > "$T/wrun.sh" <<EOS
log() { echo "zboot| \$*" >> $T/wkmsg; }
arg() { sed -n "s/.*\\b\$1=\\([^ ]*\\).*/\\1/p" $T/wcmdline; }
ZBIN=$T/zbin
. $T/w.sh
[ -f $T/wplan ] && sh $T/wplan &
sleep \$(cat $T/wdur)
touch $T/run/zboot.nopet
wait
EOS
wdt() {	# wdt <titre> <zboot.chg ou vide> <relances du chargeur : oui|non> <zchg lancé : oui|non> [durée]
	wk=$3 wl=$4
	echo "${5:-1}" > "$T/wdur"
	rm -f "$T/launched" "${T:?}"/run/zboot.nopet "${T:?}"/run/zchg.pid
	: > "$T/seq"; : > "$T/wkmsg"; echo 0x0c > "$T/r/0x69_0xbd"
	echo "console=tty0 zboot.wdt=pet zboot.thermal=off${2:+ zboot.chg=$2}" > "$T/wcmdline"
	env PATH="$T/bin:$PATH" timeout 6 dash "$T/wrun.sh"
	nr=$(grep -c '^R' "$T/seq"); nk=$(grep -c '^K' "$T/seq")
	[ -e "$T/launched" ] && l=oui || l=non
	[ "$nk" -gt 0 ] && k=oui || k=non
	chk '[ "$nr" -ge 8 ] && [ "$k" = "$wk" ] && [ "$l" = "$wl" ] && ! grep -q "^W" "$T/seq"' \
		"K $1 : chien de garde d'uniLoader relancé $nr fois ; chargeur relancé $nk fois ($wk attendu) ; zchg lancé : $l ($wl attendu)"
}
rm -f "${T:?}"/run/zboot.chg-zchg "$T/wplan"
wdt "dry" dry oui oui
chk '[ "$(grep "^K" "$T/seq" | sort -u)" = "K 0x0d" ] && grep -q "chien de garde du chargeur relance ici toutes les 20 s (zboot.chg=dry)" "$T/wkmsg"' "K dry : valeur 0x0d, message"
wdt "on" on non oui
wdt "off" off oui non
wdt "sans zboot.chg" "" oui oui
wdt "man sans zchg" man oui non
chk 'grep -q "zboot.chg=man, relance ici jusqu.au lancement de zchg (.*/run/zchg.pid)" "$T/wkmsg" && grep -q "zchg a lancer a la main" "$T/wkmsg" && ! grep -q "a pris la relance" "$T/wkmsg"' "K man sans zchg : relances continues, messages, pas de passage"
chk '[ ! -e "$T/run/zboot.chg-zchg" ]' "K man sans zchg : pas de marque /run/zboot.chg-zchg"
# man, puis zchg lancé (pid écrit), puis zchg arrêté (pid effacé)
cat > "$T/wplan" <<EOS
sleep 0.6; echo Z+ >> $T/seq; echo 4242 > $T/run/zchg.pid
sleep 0.6; rm -f $T/run/zchg.pid; echo Z- >> $T/seq
EOS
wdt "man puis zchg.pid" man oui non 1.8
rm -f "$T/wplan"
# après Z+, le 1er R ouvre un tour qui voit le pid : plus aucun K ensuite
apres=$(awk '/^Z\+/{z=1} z && /^R/{r=1} r && /^K/{n++} END{print n+0}' "$T/seq")
avant=$(awk '/^Z\+/{exit} /^K/{n++} END{print n+0}' "$T/seq")
rz=$(awk '/^Z-/{z=1} z && /^R/{n++} END{print n+0}' "$T/seq")
chk '[ "$avant" -gt 0 ] && [ "$apres" = 0 ]' "K man : $avant relances avant zchg.pid, $apres après (pid présent puis effacé)"
chk '[ "$rz" -ge 5 ] && ! awk "/^Z-/{z=1} z && /^K/{f=1} END{exit !f}" "$T/seq"' "K man : pid effacé, uniLoader relancé $rz fois, chargeur jamais"
chk '[ "$(grep -c "wdt: zchg a pris la relance du chien de garde du chargeur" "$T/wkmsg")" = 1 ]' "K man : « wdt: zchg a pris la relance du chien de garde du chargeur », une fois"
chk '[ -e "$T/run/zboot.chg-zchg" ]' "K man : marque /run/zboot.chg-zchg posée"
# zboot-guards relancé après le passage : la marque suffit, sans pid
wdt "man, marque déjà posée (zboot-guards relancé)" man non non
chk 'grep -q "zboot.chg=man, chien de garde du chargeur laisse a zchg" "$T/wkmsg"' "K man avec marque : « laisse a zchg »"
rm -f "${T:?}"/run/zboot.chg-zchg
# reel (0.4.5) : comme man ; zchg lancé par zchg-b1lte.service, pas ici
wdt "reel sans zchg" reel oui non
chk 'grep -q "zboot.chg=reel, relance ici jusqu.au lancement de zchg" "$T/wkmsg" && grep -q "zboot.chg=reel, zchg lance par zchg-b1lte.service" "$T/wkmsg"' "K reel sans zchg : relances continues, messages"
# reel : zchg pose la marque et le pid puis s'arrête AVANT le tour suivant de
# wdt-pet (abandon au départ) : la marque suffit, plus aucune relance
cat > "$T/wplan" <<EOS
sleep 0.6; echo Z+ >> $T/seq; : > $T/run/zboot.chg-zchg; echo 4242 > $T/run/zchg.pid; rm -f $T/run/zchg.pid
EOS
wdt "reel, zchg arrêté aussitôt (marque seule)" reel oui non 1.8
rm -f "$T/wplan"
apres=$(awk '/^Z\+/{z=1} z && /^R/{r=1} r && /^K/{n++} END{print n+0}' "$T/seq")
chk '[ "$apres" = 0 ] && grep -q "wdt: zchg a pris la relance" "$T/wkmsg"' "K reel : marque vue sans pid, $apres relance ensuite"
wdt "reel, marque déjà posée (zboot-guards relancé)" reel non non
rm -f "${T:?}"/run/zboot.chg-zchg

echo "### L : guards/zchg"
sed -e "s#/proc/cmdline#$T/gcmdline#; s#/dev/kmsg#$T/gkmsg#; s#/usr/local/bin/zchg#$T/zbin/zchg#" "$G" > "$T/g.sh"
guard() {	# guard <zboot.chg> <code attendu> <zchg lancé : oui|non>
	gc=$2 gl=$3
	rm -f "$T/launched"; : > "$T/gkmsg"; echo "console=tty0 zboot.chg=$1" > "$T/gcmdline"
	dash "$T/g.sh"; rc=$?
	[ -e "$T/launched" ] && l=oui || l=non
	chk '[ "$rc" = "$gc" ] && [ "$l" = "$gl" ]' "L $1 : code $rc ($gc attendu), zchg lancé : $l ($gl attendu) $(cat "$T/gkmsg")"
}
guard dry 0 oui
guard man 0 non
guard reel 0 non
guard on 1 non
guard afc 1 non

echo "### M : build-boot-b1lte.sh, choix de zboot.chg"
sed -n '/^# >>> version-noyau$/,/^# <<< version-noyau$/p; /^# >>> choix-chg$/,/^# <<< choix-chg$/p' "$BB" > "$T/cc.sh"
chk 'grep -q "^choix_chg()" "$T/cc.sh" && grep -q "^profil_options()" "$T/cc.sh"' "M fonctions extraites"
# shellcheck source=/dev/null
. "$T/cc.sh"
mbad=
for p in rescue1 rescue2a rescue2b rescue2c acpmread acpmon touchboot ufsro superro root verrouram flashram flash recoveryram; do
	profil_options "$p" || { mbad="$mbad $p:profil"; continue; }
	for m in "" dry man reel on xyz; do
		v=$(choix_chg "$p" "$ZCHG" "$m" 2>/dev/null) && got=$v || got=REFUS
		if [ -z "$ZCHG" ]; then [ -z "$m" ] && want=off || want=REFUS
		else
			case "$m" in
			'') [ "$p" = root ] && want=reel || want=dry ;;
			dry) want=dry ;;
			man|reel) [ "$p" = root ] && want=$m || want=REFUS ;;
			*) want=REFUS ;;
			esac
		fi
		[ "$got" = "$want" ] || mbad="$mbad $p/${m:-vide}:$got"
	done
done
chk '[ -z "$mbad" ]' "M 14 profils x 6 choix : root reel par défaut (0.4.5), dry de secours, man et reel pour root seulement, on et inconnu refusés, off sans zchg${mbad:+ (écarts :$mbad)}"
chk '[ "$(choix_chg root 1 "" 2>/dev/null)" = reel ] && [ "$(choix_chg root 1 dry 2>/dev/null)" = dry ]' "M root : reel sans argument, dry avec l'argument dry (BOOT de secours)"
sed -n '/^# >>> version-noyau$/,/^# <<< version-noyau$/p' "$BB" > "$T/os.sh"
chk 'bash -c ". \"\$1\"; options_supp reel && [ \"\$CHGARG\" = reel ] && ! options_supp reel dry 2>/dev/null" _ "$T/os.sh"' "M options_supp : reel accepté, deux modes de charge refusés"
chk 'grep -q "\*\" zboot.chg=dry \"\*|\*\" zboot.chg=man \"\*|\*\" zboot.chg=reel \"\*) ;;$" "$BB" && grep -q "\*\" zboot.chg=afc \"\*) \[ \"\$AF\" = afc \] || { echo \"root : zboot.chg=afc sans AFC=essai\"" "$BB" && grep -q "\*) echo \"root : zboot.chg ni dry, ni man, ni reel, ni afc\"" "$BB"' "M contrôle root : dry, man ou reel ; afc seulement avec AFC=essai"
chk 'grep -q "root : zboot.chg=reel sans /bin/zchg" "$BB" && grep -q "echo \"zboot.chg en double\"" "$BB"' "M contrôles : reel avec /bin/zchg dans l'initramfs, un seul zboot.chg"
chk '[ "$(choix_chg root 1 on 2>&1)" = "zboot.chg=on interdit" ]' "M on : « zboot.chg=on interdit »"
chk '! choix_chg root 1 afc >/dev/null 2>&1 && ! choix_chg rescue1 1 afc >/dev/null 2>&1' "M afc refusé par choix_chg (charge rapide : simulation seulement)"
chk 'grep -q "^controle_afc_cmdline \"\$CMDLINE\" \"\$AF\" || exit 1$" "$BB"' "M ligne de commande avec zboot.chg=afc refusée sans AFC=essai (cas S)"
chk 'grep -q "^CHG=\$(choix_chg \"\$PROFILE\" \"\$ZCHG\" \"\$CHGARG\") || exit 1$" "$BB"' "M choix fait avant toute construction (sortie sur refus)"
chk 'grep -q "zboot.chg=\$CHG\"$" "$BB" && ! grep -q "^CHG=off\|^\[ -z \"\$ZCHG\" \] || CHG=dry" "$BB"' "M ligne de commande prise de choix_chg, plus de CHG=dry en dur"
chk 'grep -q "\*\" zboot.chg=on \"\*) echo \"zboot.chg=on interdit\"" "$BB"' "M contrôle final : zboot.chg=on toujours interdit"

echo "### N : S-Boot CNFG_02 0x52 (OTG_ILIM 900 mA dans les bits 7:6)"
# bits76 : ajoute à b76 toute écriture de CNFG_02 dont les bits 7:6 ne sont pas 01
b76=
bits76() { for v in $(grep "^W 0x69 0xb9 " "$T/seq" | cut -d' ' -f4); do [ $((v & 0xc0)) = $((0x40)) ] || b76="$b76 $v"; done; }
# N1 : branché, débranché, puis TERM sans câble
reset "zboot.chg=man" 0x52; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"
( sleep 1.2; echo 0x00 > "$T/bc"; echo 0x00 > "$T/cc" ) &
runz 2.4 TERM; wait
show
chk '[ "$(kmsg "demarre ; S-Boot : entree 900 mA, charge 900 mA")" = 1 ]' "N S-Boot 0x52 lu comme charge 900 mA (bits 5:0 seulement)"
chk '[ "$(wlist)" = "0xc0 0x3b 0xb9 0x5e 0xc0 0x23 0xb9 0x52" ]' "N écritures : 0x3b 0x5e, puis 0x23 0x52 au débranchement (vu : $(wlist))"
chk '[ "$(kmsg "ecrit 0x69:0xb9 (CNFG_02) 0x52 -> 0x5e, relu 0x5e : charge 1500 mA")" = 1 ]' "N CNFG_02 0x52 -> 0x5e, relu 0x5e (charge 1500 mA)"
chk '[ "$(kmsg "ecrit 0x69:0xb9 (CNFG_02) 0x5e -> 0x52, relu 0x52 : charge 900 mA, reference 0x23 / 0x12, plus de cable")" = 1 ]' "N débranché : CNFG_02 0x5e -> 0x52, relu 0x52"
chk '[ "$(kmsg "ARRET : signal recu")" = 1 ] && [ "$(kmsg "ARRET : CNFG_09 deja a 0x23 (reference 0x23 / 0x12)")" = 1 ] && [ "$(kmsg "ARRET : CNFG_02 deja a 0x52 (reference 0x23 / 0x12)")" = 1 ]' "N arrêt sans câble : « deja a 0x23 » et « deja a 0x52 »"
chk '[ "$(reg 0xc0)" = 0x23 ] && [ "$(reg 0xb9)" = 0x52 ] && [ ! -e "$T/run/zchg.pid" ]' "N état final 0x23 / 0x52 ; /run/zchg.pid effacé"
chk '[ "$(kmsg "relu different\|CHGPROT verrouille\|illisible\|hors des deux")" = 0 ]' "N aucune ligne d'alerte"
bits76
# N2 : TERM câble branché (arrêt de sécurité) : zchg écrit lui-même le retour
reset "zboot.chg=man" 0x52; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"
runz 1.5 TERM
show
chk '[ "$(wlist)" = "0xc0 0x3b 0xb9 0x5e 0xc0 0x23 0xb9 0x52" ]' "N arrêt branché : 0x3b 0x5e puis 0x23 0x52 (vu : $(wlist))"
chk '[ "$(kmsg "ARRET : ecrit 0x69:0xb9 (CNFG_02) 0x5e -> 0x52, relu 0x52")" = 1 ] && [ "$(reg 0xb9)" = 0x52 ]' "N arrêt branché : CNFG_02 0x5e -> 0x52, relu 0x52"
bits76 && chk '[ -z "$b76" ]' "N bits 7:6 de CNFG_02 gardés à 01 dans chaque écriture${b76:+ (écarts :$b76)}"
# N3 : dry, même valeur de départ
reset "zboot.chg=dry" 0x52; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"
runz 2 KILL
chk '[ ! -s "$T/writes" ] && [ "$(kmsg "ecrirait 0x69:0xb9 (CNFG_02) 0x52 -> 0x5e : charge 1500 mA")" = 1 ]' "N dry : « ecrirait 0x52 -> 0x5e », aucune écriture"

echo "### O : zchg reel (charge réelle d'office, 0.4.5) : deux paliers, rien que les valeurs de C4 à C8"
# O1 : port USB-C du PC (SDP + Rp 3 A), 30 °C : comme A
reset "zboot.chg=reel" 0x52; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"
runz 2.5 KILL
show
chk '[ "$(wlist)" = "0xc0 0x3b 0xb9 0x5e" ]' "O1 SDP + Rp 3 A : CNFG_09 0x3b, CNFG_02 0x5e, rien d'autre (vu : $(wlist))"
chk '[ "$(kmsg "REEL : charge reelle d.office")" = 1 ] && [ "$(kmsg "MANUEL")" = 0 ] && grep -q "chg\[reel\]" "$T/kmsg"' "O1 annonce REEL, préfixe chg[reel]"
chk '[ -e "$T/run/zchg.pid" ] && [ -e "$T/run/zboot.chg-zchg" ]' "O1 /run/zchg.pid et la marque /run/zboot.chg-zchg posés"
chk '[ "$(grep "^K" "$T/seq" | sort -u)" = "K 0x0d" ] && ! grep -q "^T \|^W 0x25" "$T/seq"' "O1 relance du chien de garde par zchg ; ni AFC ni 0x25"
# O2 : SDP sans Rp (câble USB-A) : ligne 475 / 550 -> référence, déjà là : aucune écriture
reset "zboot.chg=reel"; echo 0x81 > "$T/bc"; echo 0x00 > "$T/cc"
runz 2 KILL
chk '[ -z "$(wlist)" ] && [ "$(reg 0xc0)" = 0x23 ] && [ "$(reg 0xb9)" = 0x52 ] && grep -q "^K" "$T/seq"' "O2 SDP sans Rp : aucune écriture de réglage (900 / 900 gardé, pas 475 / 550), relance faite (vu : $(wlist))"
# O3 : chargeur secteur DCP + Rp 3 A branché au départ (S-Boot 900 / 900) :
# depuis le 2026-12-12 (constat S2, 052-charge-demarrage), comme un câble
# branché après : 1500 / 1500 dès le départ ; débranché : référence ;
# rebranché : 1500 / 1500
reset "zboot.chg=reel"; echo 0x83 > "$T/bc"; echo 0x71 > "$T/cc"
( sleep 1.2; echo 0x00 > "$T/bc"; echo 0x00 > "$T/cc"; sleep 1.2; echo 0x83 > "$T/bc"; echo 0x71 > "$T/cc" ) &
runz 3.8 KILL; wait
show
chk '[ "$(wlist)" = "0xc0 0x3b 0xb9 0x5e 0xc0 0x23 0xb9 0x52 0xc0 0x3b 0xb9 0x5e" ] && [ "$(awk "/^P 0x00/{f=1} /^W /{print f+0; exit}" "$T/seq")" = 0 ] && [ "$(kmsg "AFC 9 V non tentee (reel)")" -ge 1 ]' "O3 DCP branché au départ : 0x3b / 0x5e dès le 1er tour, 0x23 / 0x52 débranché, 0x3b / 0x5e rebranché ; AFC non tentée (vu : $(wlist))"
chk '[ "$(kmsg "cable du depart")" = 0 ] && [ ! -e "$T/run/zchg.depart" ]' "O3 plus de règle du câble du départ (ni ligne, ni /run/zchg.depart)"
# O4 : froid, 1er palier (12 °C, brut 2600) : référence (pas 750 mA), sans arrêt
reset "zboot.chg=reel"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"
( sleep 1; set_in 2600 1787 1816 4000 ) &
runz 2.5 KILL; wait
show
chk '[ "$(wlist)" = "0xc0 0x3b 0xb9 0x5e 0xc0 0x23 0xb9 0x52" ] && [ "$RC" != 2 ] && [ "$(kmsg "froid : palier 0 -> 1")" = 1 ]' "O4 froid 1 : retour 0x23 / 0x52, zchg continue (vu : $(wlist), code $RC)"
# O5 : froid, 2e palier (4 °C, brut 3000) : arrêt de condition (Samsung : 330 mA)
reset "zboot.chg=reel"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"
( sleep 1; set_in 3000 1787 1816 4000 ) &
runz 3 KILL; wait
show
chk '[ "$RC" != 2 ] && [ "$(wlist)" = "0xc0 0x3b 0xb9 0x5e 0xc0 0x23 0xb9 0x52" ] && [ "$(kmsg "ARRET (1/3) : sdp (Rp 3A), sante good, gonflement none, froid 2")" = 1 ]' "O5 froid 2 : référence remise, arrêt de condition 1/3, zchg en attente (vu : $(wlist), code $RC)"
chk '[ ! -e "$T/run/zchg.pid" ] && [ -s "$T/run/zchg.attente" ] && [ -e "$T/run/zboot.chg-zchg" ]' "O5 zchg.pid remplacé par zchg.attente, marque gardée (wdt-pet ne reprend pas la relance)"
# O6 : batterie 52 °C : arrêt de condition, comme F
reset "zboot.chg=reel"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"
( sleep 1; set_in 1001 1787 1816 4000 ) &
runz 3 KILL; wait
chk '[ "$RC" != 2 ] && [ "$(wlist)" = "0xc0 0x3b 0xb9 0x5e 0xc0 0x23 0xb9 0x52" ] && [ "$(avert)" = 1 ]' "O6 52 °C : référence, ni CNFG_00 ni CNFG_04, arrêt de condition, avertissement (vu : $(wlist), code $RC)"
# O7 : départ sur les valeurs de l'essai (arrêt non propre) : plus d'arrêt,
# valeurs brutes journalisées ; USB-C 3 A : rien à écrire ; débranché : référence
reset "zboot.chg=reel" 0x5e; echo 0x3b > "$T/r/0x69_0xc0"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"
( sleep 1.2; echo 0x00 > "$T/bc"; echo 0x00 > "$T/cc" ) &
runz 2.5 KILL; wait
show
chk '[ "$(kmsg "depart : CNFG_09 0x3b, CNFG_02 0x5e (bruts, laisses par S-Boot) ; BC_STATUS 0x81, CC_STATUS0 0x71, vbadc 9 ; reference 0x23 / 0x12 (900 / 900 mA)")" = 1 ] && [ "$(kmsg "demarre ; S-Boot : entree 1500 mA, charge 1500 mA")" = 1 ]' "O7 départ 0x3b / 0x5e : valeurs brutes, câble et VBUS journalisés, référence 900 / 900"
chk '[ "$(wlist)" = "0xc0 0x23 0xb9 0x52" ] && [ "$(reg 0xc0)" = 0x23 ] && [ "$(reg 0xb9)" = 0x52 ] && [ "$RC" != 2 ]' "O7 rien à écrire branché ; au débranchement 0x23 / 0x52 (vu : $(wlist))"
# O8 : les trois départs relevés sur le téléphone (2026-12-06), et deux de plus ;
# plus aucun arrêt sur les valeurs de départ
echo "# O8a : 0x23 / 0x52, démarrage normal, port USB-C du PC (V8)"
reset "zboot.chg=reel"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"
runz 2 KILL
chk '[ "$RC" != 2 ] && [ "$(wlist)" = "0xc0 0x3b 0xb9 0x5e" ] && [ "$(kmsg "depart : CNFG_09 0x23, CNFG_02 0x52 (bruts, laisses par S-Boot) ; BC_STATUS 0x81, CC_STATUS0 0x71, vbadc 9 ; reference 0x23 / 0x12 (900 / 900 mA) pour l.arret et le debranchement$")" = 1 ]' "O8a 0x23 / 0x52 sur USB-C 3 A : 1500 / 1500 (vu : $(wlist))"
echo "# O8b : 0x47 / 0x6a, mode charge de S-Boot sur EP-TA200 (DCP + Rp 3 A), TERM"
reset "zboot.chg=reel" 0x6a; echo 0x47 > "$T/r/0x69_0xc0"; echo 0x83 > "$T/bc"; echo 0x71 > "$T/cc"
runz 2 TERM
show
chk '[ "$(wlist)" = "0xc0 0x3b 0xb9 0x5e 0xc0 0x23 0xb9 0x52" ] && grep -q "^K" "$T/seq"' "O8b 1800 / 2100 de S-Boot : 1500 / 1500 dessous (0x3b / 0x5e), relance faite ; TERM : référence 0x23 / 0x52 (vu : $(wlist))"
chk '[ "$(kmsg "depart : CNFG_09 0x47, CNFG_02 0x6a (bruts, laisses par S-Boot) ; BC_STATUS 0x83, CC_STATUS0 0x71, vbadc 9")" = 1 ] && [ "$(kmsg "demarre ; S-Boot : entree 1800 mA, charge 2100 mA")" = 1 ]' "O8b valeurs brutes, câble et VBUS journalisés"
chk '[ "$(kmsg "ARRET : signal recu")" = 1 ] && [ "$(avert)" = 0 ] && [ ! -e "$T/run/zchg.arret" ]' "O8b signal : arrêt sans avertissement"
b76=; bits76; chk '[ -z "$b76" ]' "O8b bits 7:6 de CNFG_02 gardés à 01${b76:+ (écarts :$b76)}"
echo "# O8c : 0x13 / 0x49, redémarrage à chaud, port USB-C du PC, batterie 5 %"
reset "zboot.chg=reel" 0x49; echo 0x13 > "$T/r/0x69_0xc0"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"
( sleep 1.2; echo 0x00 > "$T/bc"; echo 0x00 > "$T/cc" ) &
runz 2.5 KILL; wait
show
chk '[ "$RC" != 2 ] && [ "$(wlist)" = "0xc0 0x3b 0xb9 0x5e 0xc0 0x23 0xb9 0x52" ] && grep -q "^K" "$T/seq"' "O8c 500 / 450 de S-Boot sur USB-C 3 A : 1500 / 1500 (l'exception), débranché : référence (vu : $(wlist))"
chk '[ "$(kmsg "demarre ; S-Boot : entree 500 mA, charge 450 mA")" = 1 ] && [ "$(kmsg "depart : CNFG_09 0x13, CNFG_02 0x49 (bruts")" = 1 ]' "O8c valeurs brutes journalisées (500 / 450 mA)"
b76=; bits76; chk '[ -z "$b76" ]' "O8c bits 7:6 de CNFG_02 gardés à 01${b76:+ (écarts :$b76)}"
# O8d, O8e : depuis le 2026-12-12 (constat S2), le câble branché au départ
# reçoit ce que reçoit un câble branché après : la référence (ligne SDP sans
# Rp) ou 1500 / 1500 ; jamais d'autre valeur que 0x23 / 0x52 et 0x3b / 0x5e
echo "# O8d : 0x13 / 0x49 sur SDP sans Rp (câble USB-A) : la référence, comme branché après ; TERM"
reset "zboot.chg=reel" 0x49; echo 0x13 > "$T/r/0x69_0xc0"; echo 0x81 > "$T/bc"; echo 0x00 > "$T/cc"
runz 2 TERM
show
chk '[ "$(wlist)" = "0xc0 0x23 0xb9 0x52" ] && [ "$(reg 0xc0)" = 0x23 ] && [ "$(reg 0xb9)" = 0x52 ] && grep -q "^K" "$T/seq"' "O8d référence 0x23 / 0x52 (pas 475 / 550), relance faite (vu : $(wlist))"
chk '[ "$(kmsg "ARRET : CNFG_09 deja a 0x23")" = 1 ] && [ "$(kmsg "ARRET : CNFG_02 deja a 0x52")" = 1 ] && [ "$(kmsg "garde a")" = 0 ]' "O8d arrêt : référence déjà en place"
echo "# O8e : 0x13 / 0x49 sur chargeur secteur (DCP + Rp 3 A), puis 52 °C"
reset "zboot.chg=reel" 0x49; echo 0x13 > "$T/r/0x69_0xc0"; echo 0x83 > "$T/bc"; echo 0x71 > "$T/cc"
( sleep 1; set_in 1001 1787 1816 4000 ) &
runz 2.5 KILL; wait
show
chk '[ "$(wlist)" = "0xc0 0x3b 0xb9 0x5e 0xc0 0x23 0xb9 0x52" ] && [ "$(kmsg "ARRET (1/3) : ta (Rp 3A), sante overheat")" = 1 ] && [ -s "$T/run/zchg.attente" ]' "O8e DCP au départ à 500 / 450 : 0x3b / 0x5e, puis référence à l'arrêt de condition (vu : $(wlist))"
echo "# O8f : 0x2f / 0x52 (1200 mA, valeur jamais vue) sur USB-C 3 A : plus d'arrêt"
reset "zboot.chg=reel"; echo 0x2f > "$T/r/0x69_0xc0"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"
runz 2 KILL
chk '[ "$RC" != 2 ] && [ "$(wlist)" = "0xc0 0x3b 0xb9 0x5e" ] && [ "$(kmsg "hors des valeurs essayees")" = 0 ]' "O8f départ inconnu : pas d'arrêt, 1500 / 1500 (vu : $(wlist), code $RC)"
# O9 : TERM (systemctl stop, extinction) : référence remise, sans avertissement
reset "zboot.chg=reel" 0x52; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"
runz 1.5 TERM
chk '[ "$(wlist)" = "0xc0 0x3b 0xb9 0x5e 0xc0 0x23 0xb9 0x52" ] && [ "$(kmsg "ARRET : signal recu")" = 1 ] && [ ! -e "$T/run/zchg.pid" ] && [ "$(avert)" = 0 ]' "O9 TERM : 0x23 / 0x52 relus, pid effacé, pas d'avertissement (vu : $(wlist))"
# O10 : 3e barrière : un palier modifié (1600 mA) est refusé par setreg, arrêt
cp "$T/z.sh" "$T/z-vrai.sh"; sed -i 's/USBRP_IN=1500/USBRP_IN=1600/' "$T/z.sh"
reset "zboot.chg=reel" 0x52; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"
runz 2 KILL
mv "$T/z-vrai.sh" "$T/z.sh"
chk '[ "$RC" = 2 ] && [ -z "$(wlist)" ] && [ "$(kmsg "reel : CNFG_09 valeur 0x3f hors des deux paliers essayes, non ecrit")" = 1 ]' "O10 palier modifié (0x3f) : refusé, rien écrit, arrêt (vu : $(wlist), code $RC)"
# O11 : man suit les mêmes paliers (SDP sans Rp : rien écrit)
reset "zboot.chg=man" 0x52; echo 0x81 > "$T/bc"; echo 0x00 > "$T/cc"
runz 2 KILL
chk '[ -z "$(wlist)" ]' "O11 man, SDP sans Rp : aucune écriture (vu : $(wlist))"
# O12 : dry inchangé avec reel ailleurs : aucune écriture, pas de marque
reset "zboot.chg=dry" 0x52; echo 0x81 > "$T/bc"; echo 0x00 > "$T/cc"
runz 2 KILL
chk '[ ! -s "$T/writes" ] && [ ! -e "$T/run/zboot.chg-zchg" ] && [ "$(kmsg "ecrirait 0x69:0xc0 (CNFG_09) 0x23 -> 0x12 : entree 475 mA")" = 1 ]' "O12 dry : simulation inchangée (« ecrirait » 475 mA), aucune écriture, pas de marque"

echo "### P : controle_charge (layer.sh) sur une fausse racine"
L=$REPO/devices/samsung-beyond1lte/layer.sh
OV=$REPO/devices/samsung-beyond1lte/overlay
KD=$REPO/kernel/beyond1lte
sed -n '/^# >>> controles-couche$/,/^# <<< controles-couche$/p' "$L" > "$T/couche.sh"
chk 'grep -q "^controle_charge()" "$T/couche.sh"' "P controle_charge extrait"
# shellcheck source=/dev/null
. "$T/couche.sh"
racine_chg() {	# racine_chg DOSSIER : posée comme layer.sh (install, surcouche, want)
	local R=$1
	rm -rf "${R:?}"; mkdir -p "$R/usr/local/bin" "$R/usr/local/lib/zboot/guards" "$R/etc/systemd/system/multi-user.target.wants"
	install -m755 "$KD/zchg-b1lte.sh" "$R/usr/local/bin/zchg"
	install -Dm644 "$KD/wdt-pet.sh" "$R/usr/local/lib/zboot/wdt-pet.sh"
	install -m644 "$OV/etc/systemd/system/zchg-b1lte.service" "$R/etc/systemd/system/zchg-b1lte.service"
	install -m755 "$OV/usr/local/lib/zboot/guards/zchg" "$R/usr/local/lib/zboot/guards/zchg"
	ln -sfT /etc/systemd/system/zchg-b1lte.service "$R/etc/systemd/system/multi-user.target.wants/zchg-b1lte.service"
}
pc() { racine_chg "$T/pc"; echo "$T/pc"; }
p=$(pc); chk 'controle_charge "$p" "$KD"' "P racine posée comme layer.sh : acceptée"
U=etc/systemd/system/zchg-b1lte.service
p=$(pc); sed -i '/^ConditionKernelCommandLine=/d' "$p/$U"; chk '! controle_charge "$p" "$KD"' "P piège : unité sans condition zboot.chg=reel"
p=$(pc); sed -i 's/^ConditionKernelCommandLine=.*/ConditionKernelCommandLine=zboot.chg=dry/' "$p/$U"; chk '! controle_charge "$p" "$KD"' "P piège : condition sur dry"
p=$(pc); sed -i 's/^\[Unit\]$/[Unit]\nConditionKernelCommandLine=!zboot.chg=dry/' "$p/$U"; chk '! controle_charge "$p" "$KD"' "P piège : 2e condition"
p=$(pc); sed -i 's/^Restart=no$/Restart=on-failure/' "$p/$U"; chk '! controle_charge "$p" "$KD"' "P piège : relance automatique"
p=$(pc); sed -i 's/^ExecStart=.*/&\nExecStartPre=\/usr\/local\/bin\/i2cset -y 7 0x69 0xc0 0x47/' "$p/$U"; chk '! controle_charge "$p" "$KD"' "P piège : ExecStartPre qui écrit"
p=$(pc); sed -i '/^After=/d' "$p/$U"; chk '! controle_charge "$p" "$KD"' "P piège : plus après zboot-guards"
p=$(pc); rm -f "$p/etc/systemd/system/multi-user.target.wants/zchg-b1lte.service"; chk '! controle_charge "$p" "$KD"' "P piège : unité non activée"
p=$(pc); echo '# autre' >> "$p/usr/local/bin/zchg"; chk '! controle_charge "$p" "$KD"' "P piège : zchg différent de celui du BOOT"
p=$(pc); chmod 644 "$p/usr/local/bin/zchg"; chk '! controle_charge "$p" "$KD"' "P piège : zchg non exécutable"
p=$(pc); echo '# autre' >> "$p/usr/local/lib/zboot/wdt-pet.sh"; chk '! controle_charge "$p" "$KD"' "P piège : wdt-pet.sh différent"
p=$(pc); sed -i '/zboot.chg=reel "\*)/,/exit 0 ;;/d' "$p/usr/local/lib/zboot/guards/zchg"; chk '! controle_charge "$p" "$KD"' "P piège : guards/zchg lancerait zchg en reel"
p=$(pc); chk '! controle_charge "$p" "$T/nulle-part"' "P piège : sources du dépôt absentes"
chk 'grep -qx "want multi-user.target zchg-b1lte" "$L" && grep -qxF "controle_charge \"\$R\" \"\$K\" ||" "$L" && grep -A1 -xF "controle_charge \"\$R\" \"\$K\" ||" "$L" | grep -q "^	die \"charge : "' "P layer.sh : unité activée, controle_charge appelé, arrêt sur refus"

echo "### Q : zchg afc, faux chargeur AFC (EP-TA200 : DCP 0x83 + Rp 3 A 0x71), batterie 30 °C"
# copie avec 2 s au lieu de 3 h en 9 V, pour Q4
sed -e 's/^HV_TIME=10800\t/HV_TIME=2\t/' "$T/z.sh" > "$T/z2.sh"
chk 'grep -q "^HV_TIME=2" "$T/z2.sh"' "Q copie à 2 s de 9 V prête"
w69() { grep '^W 0x69 ' "$T/seq" | cut -d' ' -f3,4 | tr '\n' ' ' | sed 's/ $//'; }
tlist() { grep -c "^T .*0x21 0x21 $1\$" "$T/seq"; }
qreset() {	# qreset <réponse 0x51> : chargeur AFC qui répond, branché après le départ (Q10 : au départ)
	reset "zboot.chg=afc"; apres_depart; echo 0x83 > "$T/bc"; echo 0x71 > "$T/cc"
	echo 0x80 > "$T/r/0x25_0x02"; echo 0x20 > "$T/vb"; echo 0x60 > "$T/vb9"; echo "$1" > "$T/afcresp"
}

qreset "0x21 0x00 0x06"
runz 3 KILL
show
chk '[ "$(kmsg "AFC : comme reel, plus une demande de 9 V")" = 1 ]' "Q1 annonce du mode afc"
chk '[ "$(w69)" = "0xc0 0x3b 0xb9 0x5e 0xc0 0x13 0xc0 0x41 0xb9 0x6f" ]' "Q1 écritures : 1500 / 1500, puis entrée 0x13 (500 mA) seule, puis 0x41 / 0x2f (1650 / 2350) (vu : $(w69))"
# ordre : P (1er tour, DCP vu) ... P (2e tour) ... 0xc0 0x13 ... T 0x46 ... T 0x51 ... 0xc0 0x41
ordre=$(grep -n '' "$T/seq" | sed -n 's/^\([0-9]*\):\(P\|W 0x69 0xc0 0x13\|T .*0x46\|T .*0x51 r3\|W 0x69 0xc0 0x41\).*/\1 \2/p' | awk '{print $2 == "P" ? "P" : $0}' | sed 's/^[0-9]* //' | uniq | tr '\n' '|')
chk 'case "$ordre" in "P|W 0x69 0xc0 0x13|T"*"0x46|T"*"0x51 r3|P|W 0x69 0xc0 0x41|P|") true ;; *) false ;; esac' "Q1 ordre : 2e tour du DCP, entrée 500 mA, 0x46, réponse 0x51, puis 9 V au tour suivant (vu : $ordre)"
chk '[ "$(tlist 0x46)" = 1 ] && [ "$(tlist 0x08)" = 0 ]' "Q1 une seule demande de 9 V, pas de retour à 5 V"
chk '! grep -q "^W 0x69 0xb7\|^W 0x69 0xbb" "$T/seq"' "Q1 ni CNFG_00 ni CNFG_04"
chk '[ "$(kmsg "afc 9 V : resultat 0, vbadc 6")" = 1 ]' "Q1 réponse lue : résultat 0, VBADC 6"

qreset "0x21 0x02 0x00"; echo 0x20 > "$T/vb9"
runz 3 KILL
show
chk '[ "$(tlist 0x46)" = 1 ] && [ "$(tlist 0x08)" = 0 ]' "Q2 refus du chargeur (résultat 2) : un seul essai, VBUS resté à 5 V donc pas de 0x08"
chk '[ "$(w69)" = "0xc0 0x3b 0xb9 0x5e 0xc0 0x13 0xc0 0x3b" ]' "Q2 entrée 500 mA puis retour à 1500 mA, jamais 0x41 (vu : $(w69))"
chk '[ "$(kmsg "un seul essai, 5 V jusqu.au debranchement")" = 1 ]' "Q2 message : un seul essai"

qreset "0x21 0x00 0x00"
runz 3 KILL
chk '[ "$(kmsg "afc 9 V : resultat 0, vbadc 6")" = 1 ] && [ "$(reg 0xc0)" = 0x41 ]' "Q3 VBADC 0 dans la réponse : celui du registre (6), 9 V (contournement de Samsung)"

qreset "0x21 0x00 0x06"
env PATH="$T/bin:$PATH" timeout -s KILL 5 dash "$T/z2.sh" 2>/dev/null; sleep 0.5
show
chk '[ "$(tlist 0x08)" = 1 ] && [ "$(kmsg "2 s en 9 V (hv_charging_total_time")" = 1 ]' "Q4 temps de 9 V écoulé : un retour à 5 V (0x08)"
chk '[ "$(tlist 0x46)" = 1 ] && [ "$(reg 0xc0)" = 0x3b ] && [ "$(reg 0xb9)" = 0x5e ]' "Q4 puis 1500 / 1500, sans nouvelle demande de 9 V (vu : $(reg 0xc0) / $(reg 0xb9))"

qreset "0x21 0x00 0x06"
env PATH="$T/bin:$PATH" timeout -s TERM 2 dash "$T/z.sh" 2>/dev/null; RC=$?; sleep 0.5
show
l08=$(grep -n "0x21 0x21 0x08$" "$T/seq" | head -n1 | cut -d: -f1)
l23=$(grep -n "^W 0x69 0xc0 0x23$" "$T/seq" | head -n1 | cut -d: -f1)
chk '[ -n "$l08" ] && [ -n "$l23" ] && [ "$l08" -lt "$l23" ] && [ "$(reg 0xc0)" = 0x23 ] && [ "$(reg 0xb9)" = 0x52 ]' "Q5 TERM en 9 V : 0x08 (5 V) avant les valeurs de S-Boot 0x23 / 0x52"

qreset "0x21 0x00 0x06"; set_in 1828 1100 1816 4000
runz 3 KILL
show
chk '[ "$(tlist 0x08)" = 0 ] && [ "$(kmsg ">= 460 en 9 V")" -ge 1 ] && [ "$(reg 0xc0)" = 0x27 ] && [ $(( $(reg 0xb9) & 0x3f )) = 28 ]' "Q6 chargeur >= 46 °C en 9 V : on reste en 9 V, 1000 / 1400 comme Samsung (0x27, 0x1c), pas de retour à 5 V"

qreset "0x21 0x00 0x06"; set_in 1828 1100 1816 4000
( sleep 4; echo 1787 > "$T/raw3" ) &
runz 9 KILL; wait
show
chk '[ "$(tlist 0x08)" = 0 ] && [ "$(kmsg "<= 440, ligne 9 V")" -ge 1 ] && [ "$(reg 0xc0)" = 0x41 ] && [ $(( $(reg 0xb9) & 0x3f )) = 47 ]' "Q6b chargeur refroidi (<= 44 °C) : la ligne 9 V revient (1650 / 2350), sans nouvelle demande"
grep "^W 0x69 0xc0" "$T/seq" | tr '
' ' '; echo

# attente : le câble vu en un pas (0,5 s), sinon 3 s ; le vrai code, extrait
sed -n '/^# >>> attente$/,/^# <<< attente$/p' "$Z" > "$T/att.sh"
att() { : > "$T/att.n"; T=$T dash -c 'lire8() { n=$(wc -l < "$T/att.n"); echo x >> "$T/att.n"; if [ "$n" -ge "$CHANGE" ]; then R8=$APRES; else R8=$AVANT; fi; }; sleep() { [ "$1" = 0.5 ] || echo "PAS $1" >> "$T/att.n"; }; . "$T/att.sh"; attente "$0"' "$1"; }
CHANGE=99 AVANT=0 APRES=0 att 0;      chk '[ "$(grep -c x "$T/att.n")" = 6 ] && ! grep -q PAS "$T/att.n"' "T attente : rien ne change : six pas de 0,5 s (3 s), six lectures de BC_STATUS"
CHANGE=1 AVANT=0 APRES=131 att 0;     chk '[ "$(grep -c x "$T/att.n")" = 2 ]' "T attente : câble branché pendant l attente (BC_STATUS 0x83) : main rendue au pas suivant"
CHANGE=0 AVANT=131 APRES=0 att 1;     chk '[ "$(grep -c x "$T/att.n")" = 1 ]' "T attente : câble débranché : main rendue au premier pas"
CHANGE=0 AVANT=0 APRES=128 att 0;     chk '[ "$(grep -c x "$T/att.n")" = 6 ]' "T attente : bit 7 sans type de câble (0x80) : pas un câble reconnu, on attend"
CHANGE=0 AVANT=0 APRES=-1 att 1;      chk '[ "$(grep -c x "$T/att.n")" = 6 ]' "T attente : BC_STATUS illisible : jamais pris pour un débranchement"
chk '! sed -n "/^# <<< attente$/,\$p" "$Z" | grep -q "sleep 3" && [ "$(sed -n "/^# <<< attente$/,\$p" "$Z" | grep -c "attente [01]")" = 4 ]' "T zchg : plus de « sleep 3 » dans la boucle, quatre attentes"

# plafonds durs de zchg seul, en 9 V (condition de x13alx) : chargeur >= 50 °C, batterie >= 41 °C
qreset "0x21 0x00 0x06"; set_in 1828 1787 1816 4000
( sleep 4; echo 1000 > "$T/raw3" ) &
runz 9 KILL; wait
show
l08=$(grep -n "0x21 0x21 0x08$" "$T/seq" | head -n1 | cut -d: -f1); l23=$(grep -n "^W 0x69 0xc0 0x23$" "$T/seq" | head -n1 | cut -d: -f1)
chk '[ "$(tlist 0x46)" = 1 ] && [ -n "$l08" ] && [ -n "$l23" ] && [ "$l08" -lt "$l23" ] && [ "$(reg 0xc0)" = 0x23 ] && [ "$(reg 0xb9)" = 0x52 ] && [ "$(kmsg ">= 500 en 9 V : plafond dur")" = 1 ] && [ "$(kmsg "ARRET (1/3) : .*chargeur au plafond (500)")" = 1 ]' "Q6c chargeur >= 50 °C en 9 V (zchg seul) : 5 V (0x08), puis la référence 0x23 / 0x52, arrêt de condition"
qreset "0x21 0x00 0x06"; set_in 1828 1787 1816 4000
( sleep 4; echo 1300 > "$T/raw4" ) &
runz 9 KILL; wait
show
l08=$(grep -n "0x21 0x21 0x08$" "$T/seq" | head -n1 | cut -d: -f1); l23=$(grep -n "^W 0x69 0xc0 0x23$" "$T/seq" | head -n1 | cut -d: -f1)
chk '[ "$(tlist 0x46)" = 1 ] && [ -n "$l08" ] && [ -n "$l23" ] && [ "$l08" -lt "$l23" ] && [ "$(reg 0xc0)" = 0x23 ] && [ "$(reg 0xb9)" = 0x52 ] && [ "$(kmsg "gonflement chaud : .* >= 410, charge arretee")" = 1 ] && [ "$(kmsg "ARRET (1/3) : ")" = 1 ]' "Q6d batterie >= 41 °C en 9 V (zchg seul, swelling_high_temp_block l.15855) : 5 V, puis la référence, arrêt de condition"

qreset "0x21 0x00 0x06"; set_in 1430 1787 1816 4000
runz 2 KILL
chk '[ "$(tlist 0x46)" = 0 ] && [ "$(kmsg "AFC 9 V non tentee : batterie")" = 1 ]' "Q7 batterie >= 38 °C : pas de demande de 9 V"

# Q8 : reel, CNFG_09 0x41 (valeur de l'AFC) au départ sur DCP : plus d'arrêt ;
# depuis le 2026-12-12 (constat S2) : comme un câble branché après, 1500 / 1500
reset "zboot.chg=reel"; echo 0x83 > "$T/bc"; echo 0x71 > "$T/cc"; echo 0x41 > "$T/r/0x69_0xc0"
runz 2 KILL
chk '[ "$RC" != 2 ] && [ "$(w69)" = "0xc0 0x3b 0xb9 0x5e" ]' "Q8 reel avec CNFG_09 0x41 au départ : pas d'arrêt, 0x3b / 0x5e comme branché après (vu : $(w69), code $RC)"
reset "zboot.chg=reel"; echo 0x83 > "$T/bc"; echo 0x71 > "$T/cc"; echo 0x80 > "$T/r/0x25_0x02"
runz 2 KILL
chk '! grep -q "^T " "$T/seq" && ! grep -q "^W 0x69 0xc0 0x13" "$T/seq"' "Q9 reel : aucune demande AFC, jamais 0x13"
# Q10 : afc, même départ que le mode charge de S-Boot (0x47 / 0x6a), câble
# branché au départ : depuis le 2026-12-12 (constat S2), comme Q1 (branché
# après) : 1500 / 1500, puis la demande de 9 V au 2e tour
reset "zboot.chg=afc" 0x6a; echo 0x47 > "$T/r/0x69_0xc0"; echo 0x83 > "$T/bc"; echo 0x71 > "$T/cc"
echo 0x80 > "$T/r/0x25_0x02"; echo 0x20 > "$T/vb"; echo 0x60 > "$T/vb9"; echo "0x21 0x00 0x06" > "$T/afcresp"
runz 2.5 KILL
show
chk '[ "$RC" != 2 ] && [ "$(w69)" = "0xc0 0x3b 0xb9 0x5e 0xc0 0x13 0xc0 0x41 0xb9 0x6f" ] && [ "$(tlist 0x46)" = 1 ] && [ "$(kmsg "cable du depart")" = 0 ]' "Q10 afc, départ 0x47 / 0x6a : mêmes écritures que Q1 (vu : $(w69))"

echo "### Q : wdt-pet.sh en afc"
chk 'grep -q "^afc) log \"charger: zboot.chg=afc refuse" "$W"' "Q wdt-pet.sh : zchg non lancé en afc (relance du chien de garde gardée)"

echo "### R : arrêt de condition, reprise au rebranchement (3 fois au plus par démarrage)"
# R1 : 52 °C (arrêt 1/3), débranché, rebranché encore chaud (attente), puis 30 °C : reprise
reset "zboot.chg=reel"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"
( sleep 1; set_in 1001 1787 1816 4000; sleep 1; echo 0x00 > "$T/bc"; echo 0x00 > "$T/cc"
  sleep 0.8; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"; sleep 0.8; set_in 1828 1787 1816 4000 ) &
runz 5 KILL; wait
show
chk '[ "$(wlist)" = "0xc0 0x3b 0xb9 0x5e 0xc0 0x23 0xb9 0x52 0xc0 0x3b 0xb9 0x5e" ] && [ "$RC" != 2 ]' "R1 1500, référence à l'arrêt, puis 1500 à la reprise (vu : $(wlist))"
chk '[ "$(kmsg "arrete : cable debranche")" = 1 ] && [ "$(kmsg "reprise apres l.arret 1/3 : cable rebranche, sante good")" = 1 ]' "R1 débranchement noté, reprise une fois la batterie revenue à 30 °C"
chk '[ "$(sed -n "/^W 0x69 0xb9 0x52/,/^W 0x69 0xc0 0x3b/p" "$T/seq" | grep -c "^K")" = 1 ] && [ "$(sed -n "/^W 0x69 0xb9 0x52/,/^W 0x69 0xc0 0x3b/p" "$T/seq" | tail -n2 | head -n1)" = "K 0x0d" ]' "R1 aucune relance pendant l'arrêt ; la reprise relance le chien de garde avant d'écrire"
chk '[ -s "$T/run/zchg.pid" ] && [ ! -e "$T/run/zchg.attente" ] && [ "$(avert)" = 1 ]' "R1 après la reprise : zchg.pid revenu, zchg.attente effacé ; un seul avertissement (l'arrêt)"
# R2 : la condition passe câble branché : pas de reprise sans débranchement
reset "zboot.chg=reel"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"
( sleep 1; set_in 1001 1787 1816 4000; sleep 1; set_in 1828 1787 1816 4000 ) &
runz 3.5 KILL; wait
chk '[ "$(wlist)" = "0xc0 0x3b 0xb9 0x5e 0xc0 0x23 0xb9 0x52" ] && [ "$(kmsg "reprise apres")" = 0 ] && [ -s "$T/run/zchg.attente" ]' "R2 batterie revenue à 30 °C sans débranchement : toujours arrêté (vu : $(wlist))"
# R3 : REPRISES=1 (copie) : arrêt, reprise, 2e arrêt définitif (code 2)
cp "$T/z.sh" "$T/z-vrai.sh"; sed -i 's/^REPRISES=3\t/REPRISES=1\t/' "$T/z.sh"
chk 'grep -q "^REPRISES=1" "$T/z.sh"' "R3 copie à une reprise prête"
reset "zboot.chg=reel"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"
( sleep 1; set_in 1001 1787 1816 4000; sleep 0.8; echo 0x00 > "$T/bc"; echo 0x00 > "$T/cc"
  sleep 0.8; set_in 1828 1787 1816 4000; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"; sleep 1; set_in 1001 1787 1816 4000 ) &
runz 6 KILL; wait
mv "$T/z-vrai.sh" "$T/z.sh"
show
chk '[ "$RC" = 2 ] && [ "$(kmsg "reprise apres l.arret 1/1")" = 1 ] && [ "$(kmsg "arret de condition 2, apres 1 reprises")" = 1 ]' "R3 2e arrêt au-delà des reprises : définitif, code $RC"
chk '[ "$(arret 1 | cut -d" " -f2)" = fin ] && [ "$(avert)" = 2 ] && [ ! -e "$T/run/zchg.pid" ] && [ ! -e "$T/run/zchg.attente" ] && [ "$(reg 0xc0)" = 0x23 ] && [ "$(reg 0xb9)" = 0x52 ]' "R3 /run/zchg.arret « fin », deux avertissements, ni pid ni attente, référence 0x23 / 0x52"
# R4 : un 2e zchg pendant que le premier attend (zchg.attente) : refusé
reset "zboot.chg=reel"; echo 0x81 > "$T/bc"; echo 0x71 > "$T/cc"
echo $$ > "$T/run/zchg.attente"
runz 2 KILL
chk '[ "$RC" = 1 ] && [ ! -s "$T/writes" ] && [ "$(kmsg "deja lance (pid $$), arret")" = 1 ]' "R4 zchg en attente : un 2e zchg refusé (code $RC), aucune écriture"

echo "### S : séance de la charge rapide (AFC=essai, fichiers posés à la main, décision de x13alx du 2026-12-06)"
sed -n '/^# >>> afc$/,/^# <<< afc$/p' "$BB" > "$T/afc.sh"
chk '[ "$(grep -c "^choix_afc() {$\|^controle_afc_cmdline() {$" "$T/afc.sh")" = 2 ]' "S bloc « afc » de build-boot-b1lte.sh extrait (2 fonctions)"
ca() { (. "$T/afc.sh"; choix_afc "$@") 2>/dev/null; }
cl() { (. "$T/afc.sh"; controle_afc_cmdline "$@") 2>/dev/null; }
chk '[ "$(ca "" root b1lte-root-05 reel "")" = "" ] && ca "" root b1lte-root-05 reel ""' "S AFC vide : rien (BOOT de tous les jours)"
chk '[ "$(ca essai root b1lte-root-05-afc reel "")" = afc ]' "S AFC=essai, root, nom en -afc, reel, sans VEILLE : afc"
chk '! ca essai rescue1 b1lte-rescue-afc dry "" && ! ca essai root b1lte-root-05 reel "" && ! ca essai root b1lte-root-05-veille reel ""' "S AFC=essai refusé hors root ou sans nom en -afc"
chk '! ca essai root b1lte-root-05-afc dry "" && ! ca essai root b1lte-root-05-afc man ""' "S AFC=essai refusé avec un argument de charge (dry, man)"
chk '! ca essai root b1lte-root-05-afc reel essai' "S AFC=essai refusé avec VEILLE=essai (jamais dans le même BOOT)"
chk '! ca oui root b1lte-root-05-afc reel "" && ! ca 1 root b1lte-root-05-afc reel ""' "S AFC=oui, AFC=1 : refusés"
chk 'cl "console=tty0 zboot.chg=reel" "" && cl "console=tty0 zboot.chg=afc" afc' "S ligne : reel sans AFC, afc avec AFC=essai"
chk '! cl "console=tty0 zboot.chg=afc" "" && ! cl "console=tty0 zboot.chg=reel" afc' "S ligne : afc sans AFC=essai refusé ; AFC=essai sans afc refusé"
chk '! cl "zboot.chg=afc zboot.chg=afc" afc && ! cl "zboot.chg=afc zboot.veille=essai" afc && ! cl "zboot.chg=afc zboot.veille=dry" afc' "S ligne : afc en double, ou avec zboot.veille, refusé"
chk 'grep -q "^AF=\$(choix_afc \"\${AFC:-}\" \"\$PROFILE\" \"\$NAME\" \"\$CHG\" \"\$VE\") || exit 1$" "$BB" && grep -q "^controle_afc_cmdline \"\$CMDLINE\" \"\$AF\" || exit 1$" "$BB"' "S build-boot : choix_afc avant la construction, contrôle de la ligne finale"
# les fichiers de la séance (prepare-afc-b1lte.sh), jamais dans l'image
chk 'bash "$REPO/scripts/prepare-afc-b1lte.sh" "$T/afc" >/dev/null && (cd "$T/afc" && sha256sum -c --quiet SHA256SUMS)' "S prepare-afc : fichiers écrits, empreintes justes"
chk 'cmp -s "$Z" "$T/afc/zchg" && [ "$(ls "$T/afc" | paste -sd" ")" = "SHA256SUMS afc.sh defaire-afc.sh pose-afc.sh seance.sh zchg" ]' "S séance : zchg du dépôt et les scripts, plus de wdt-pet.sh, guards/zchg ni complément"
chk 'grep -q "^afc) log \"charger: zboot.chg=afc refuse" "$W" && grep -qx "ConditionKernelCommandLine=zboot.chg=reel" "$REPO/devices/samsung-beyond1lte/overlay/etc/systemd/system/zchg-b1lte.service" && ! grep -rq "prepare-afc\|90-afc-essai\|zchg-afc" "$REPO/devices/samsung-beyond1lte/layer.sh" "$REPO/scripts/build-b1lte-image.sh"' "S image inchangée : wdt-pet.sh, zchg-b1lte.service refusent toujours afc ; layer.sh et build-b1lte-image.sh n'en savent rien"
# l'image, elle, garde la relance en afc même après zchg (barrière)
sed -e "s#/sys/bus#$T/sys/bus#; s#/run/#$T/run/#g; s#sleep 5#sleep 0.02#" "$W" > "$T/w.sh"
rm -f "${T:?}"/run/zboot.chg-zchg
cat > "$T/wplan" <<EOS
sleep 0.6; echo Z+ >> $T/seq; : > $T/run/zboot.chg-zchg; echo 4242 > $T/run/zchg.pid
EOS
wdt "afc image, zchg.pid posé" afc oui non 1.8
rm -f "$T/wplan" "${T:?}"/run/zboot.chg-zchg
apres=$(awk '/^Z\+/{z=1} z && /^R/{r=1} r && /^K/{n++} END{print n+0}' "$T/seq")
chk '[ "$apres" -gt 0 ]' "S afc image (sans la séance) : relance gardée par wdt-pet.sh ($apres après le pid)"
for f in pose-afc.sh afc.sh defaire-afc.sh; do chk 'dash -n "$T/afc/$f"' "S dash -n $f"; done
chk 'grep -q "^oui() {" "$T/afc/afc.sh" && [ "$(awk "/^oui \"A2/{exit} /sudo (touch|systemctl start)|ZSEANCE prendre/{n++} END{print n+0}" "$T/afc/afc.sh")" = 0 ]' "S afc.sh : aucun lancement de zchg avant le premier « oui »"


echo
echo "### V : mode reel, demande de 9 V en SIMULATION (ztOS 0.5.1, 2026-12-07)"
# vreset : chargeur secteur (DCP) branché après le départ, mode reel
vreset() { reset "zboot.chg=${1:-reel}"; apres_depart; echo 0x83 > "$T/bc"; echo 0x71 > "$T/cc"; echo 0x80 > "$T/r/0x25_0x02"; echo 0x20 > "$T/vb"; }
# rien de plus que les deux écritures du palier 1500 / 1500, aucune requête AFC
vsec() { [ "$(w69)" = "0xc0 0x3b 0xb9 0x5e" ] && [ "$(tlist 0x46)" = 0 ] && [ "$(tlist 0x08)" = 0 ] && [ "$(reg 0xc0)" = 0x3b ] && [ "$(reg 0xb9)" = 0x5e ]; }
chk '[ "$(sed -n "/^# >>> sim9v\$/,/^# <<< sim9v\$/p" "$Z" | grep -v "^[[:space:]]*#" | grep -cE "set_limits|setreg|set_charge|set_cv|afc_5v|afc 0x|i2c|kick|abandon|arret_condition")" = 0 ]' "V0 texte : le bloc sim9v n'écrit rien et ne demande rien (ni set_limits, ni setreg, ni afc, ni i2c)"
chk '[ "$(grep -c "sim9_demande$" "$Z")" = 1 ] && grep -q "^			\[ \"\$MODE\" = reel \] && sim9_demande$" "$Z"' "V0 texte : sim9_demande appelé une fois, en mode reel seulement"

vreset; runz 3 KILL; show
chk '[ "$(kmsg "simulation 9 V : entree 500 mA (CNFG_09 0x13), demande de 9 V (octet 0x46), puis 1650 / 2350 mA (CNFG_09 0x41, CNFG_02 0x2f) ; RIEN n.est ecrit")" = 1 ]' "V1 reel, DCP, 30 °C : la demande de 9 V est annoncée une fois, en simulation"
chk 'vsec' "V1 écritures : 1500 / 1500 seulement, aucune requête AFC (vu : $(w69))"
chk '[ "$(kmsg "AFC 9 V non tentee (reel)")" = 1 ]' "V1 le message d'avant est gardé"

vreset; set_in 1828 1100 1816 4000; runz 3 KILL; show
chk '[ "$(kmsg ">= 460 : on resterait en 9 V, limite a 1000 / 1400 mA (CNFG_09 0x27, CNFG_02 0x1c)")" = 1 ] && vsec' "V2 chargeur >= 46 °C : « resterait en 9 V à 1000 / 1400 », rien d'écrit de plus"

vreset; set_in 1828 1100 1816 4000
( sleep 4; echo 1787 > "$T/raw3" ) &
runz 9 KILL; wait; show
chk '[ "$(kmsg "<= 440 : ligne 9 V, 1650 / 2350 mA")" = 1 ] && vsec' "V3 chargeur refroidi (<= 44 °C) : « ligne 9 V », rien d'écrit de plus"

vreset
( sleep 4; echo 1000 > "$T/raw3" ) &
runz 9 KILL; wait; show
chk '[ "$(kmsg ">= 500 : plafond dur, retour a 5 V (octet 0x08)")" = 1 ] && vsec' "V4 chargeur >= 50 °C : plafond dur annoncé, aucun 0x08 envoyé"
chk '[ ! -s "$T/run/zchg.arret" ] && [ "$(kmsg "chargeur au plafond")" = 0 ]' "V4 la charge réelle en 5 V continue (pas d'arrêt de condition)"

vreset
( sleep 3; echo 1000 > "$T/raw3"; sleep 3; echo 1787 > "$T/raw3" ) &
runz 10 KILL; wait; show
chk '[ "$(kmsg "<= 440 : plafond dur leve ; finie")" = 1 ] && [ "$(kmsg "simulation 9 V : entree 500 mA")" = 1 ] && vsec' "V5 plafond levé à 44 °C : simulation finie, pas de nouvelle demande sans rebranchement"

vreset
( sleep 2; echo 0x00 > "$T/bc"; echo 0x00 > "$T/cc"; sleep 1.5; echo 0x83 > "$T/bc"; echo 0x71 > "$T/cc" ) &
runz 7 KILL; wait; show
chk '[ "$(kmsg "simulation 9 V : entree 500 mA")" = 2 ] && [ "$(tlist 0x46)" = 0 ]' "V6 débranché puis rebranché : une nouvelle demande simulée"

reset "zboot.chg=reel"; echo 0x83 > "$T/bc"; echo 0x71 > "$T/cc"
runz 3 KILL; show
chk '[ "$(kmsg "simulation 9 V : entree 500 mA")" = 1 ] && [ "$(tlist 0x46)" = 0 ] && [ "$(wlist)" = "0xc0 0x3b 0xb9 0x5e" ]' "V7 câble branché au départ (2026-12-12) : comme branché après, 0x3b / 0x5e, demande de 9 V simulée seulement (vu : $(wlist))"

vreset; set_in 1430 1787 1816 4000; runz 3 KILL; show
chk '[ "$(kmsg "simulation 9 V : non demande, batterie")" = 1 ] && [ "$(kmsg "simulation 9 V : entree")" = 0 ]' "V8 batterie >= 38 °C : pas de demande simulée"

vreset; env PATH="$T/bin:$PATH" timeout -s KILL 6 dash "$T/z2.sh" 2>/dev/null; sleep 0.5; show
chk '[ "$(kmsg "simulation 9 V : retour a 5 V (octet 0x08) : 2 s en 9 V")" = 1 ] && vsec' "V9 durée du 9 V écoulée : retour annoncé, aucun 0x08 envoyé"

for m in man afc dry; do
	vreset "$m"; [ "$m" = afc ] && echo "0x21 0x00 0x06" > "$T/afcresp" && echo 0x60 > "$T/vb9"
	runz 3 KILL
	chk '[ "$(kmsg "simulation 9 V")" = 0 ]' "V10 mode $m : aucune ligne « simulation 9 V »"
done
echo
echo "### syntaxe"
for f in "$Z" "$W" "$G"; do chk 'dash -n "$f"' "dash -n ${f#$REPO/}"; done
chk 'bash -n "$BB"' "bash -n scripts/build-boot-b1lte.sh"

echo
if [ $FAIL = 0 ]; then echo "TOUT OK ($NOK contrôles)"; else echo "ECHECS ($NOK ok)"; exit 1; fi

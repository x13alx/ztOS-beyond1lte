#!/bin/bash
# test-zchg-b1lte.sh : test à vide de kernel/beyond1lte/zchg-b1lte.sh, sur le PC,
# sans téléphone. Ajouté pour ztOS beyond1lte (phase 2d, novembre 2026).
#
# Lancement (WSL, depuis la racine du dépôt) :
#   bash scripts/test-zchg-b1lte.sh
# Depuis Windows (PowerShell, à la racine du dépôt) :
#   wsl -e bash scripts/test-zchg-b1lte.sh
# Il faut : bash, dash, sed, grep, coreutils (timeout, mktemp). Durée : ~25 s.
#
# Principe : une copie de zchg-b1lte.sh tourne sous dash avec zboot.chg=dry et
# de fausses commandes i2cget, i2cset, i2ctransfer et devmem, dans un
# dossier temporaire (mktemp -d, effacé à la fin). Les chemins /proc/cmdline,
# /dev/kmsg, /run et /sys/bus de la copie sont redirigés vers ce dossier :
# rien n'est lu ni écrit hors de lui. Valeurs « S-Boot » simulées : entrée
# 0x23 (900 mA), charge 0x52 (valeur brute relevée : CHG_CC 0x12 = 900 mA dans
# les bits 5:0, OTG_ILIM 900 mA dans les bits 7:6, à garder ; voir
# scripts/test-chg-man-b1lte.sh, cas N), CNFG_00 0x05, CNFG_04 0x13 (4 350 mV),
# CHGPROT 3 ; câble secteur (BC_STATUS 0x83). Les valeurs brutes d'ADC sont
# calculées sur les tables NTC du S10 (voir docs/historique/phase2d.md).
#
# CNFG_12 simulé à 0x08 ; CC_STATUS0 réglé par cas (Rp : 0x51 500 mA,
# 0x61 1,5 A, 0x71 3 A). Cas de câble (décision b, option C) vérifiés
# automatiquement : courants attendus et AFC seulement sur DCP.
#
# Pour chaque cas, le script affiche les lignes « ecrirait ... » de zchg-b1lte.
# À la fin, il liste les appels à i2cset / i2ctransfer : il doit n'y en avoir
# AUCUN ; sinon il sort avec le code 1.
set -e
cd "$(dirname "$0")/.."
Z=$PWD/kernel/beyond1lte/zchg-b1lte.sh
[ -f "$Z" ] || { echo "zchg-b1lte.sh introuvable" >&2; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
mkdir -p "${T:?}"/bin "${T:?}"/run "${T:?}"/sys/bus/platform/devices/15d60000.i2c/i2c-7
cat > "$T/bin/i2cget" <<EOS
#!/bin/sh
if [ "\$5" = w ]; then cat $T/vc; exit 0; fi
case "\$3:\$4" in
0x69:0xc0) echo 0x23;; 0x69:0xb9) echo 0x52;; 0x69:0xb7) echo 0x05;;
0x69:0xbb) echo 0x13;; 0x69:0xbd) echo 0x0c;; 0x69:0xc3) echo 0x08;;
0x25:0x08) cat $T/bc;; 0x25:0x0a) cat $T/cc;; 0x25:0x06) echo 0x90;; *) echo 0x00;; esac
EOS
printf '#!/bin/sh\necho "I2CSET $*" >> %s/writes\n' "$T" > "$T/bin/i2cset"
printf '#!/bin/sh\necho "I2CTRANSFER $*" >> %s/writes\n' "$T" > "$T/bin/i2ctransfer"
cat > "$T/bin/devmem" <<EOS
#!/bin/sh
if [ \$# -ge 3 ]; then [ "\$1" = \$((0x15c40004)) ] && echo \$((\$3 & 0xf)) > $T/ch; exit 0; fi
if [ "\$1" = \$((0x15c40008)) ]; then echo \$((0x80000000 | \$(cat $T/raw\$(cat $T/ch)))); else echo 0; fi
EOS
chmod +x "$T"/bin/*
echo "console=tty0 zboot.chg=dry" > "$T/cmdline"
sed -e "s#/proc/cmdline#$T/cmdline#; s#> /dev/kmsg#>> $T/kmsg#; s#/run/#$T/run/#g; s#/sys/bus#$T/sys/bus#; s#^		sleep 0.5\$#		sleep 0.04#" "$Z" > "$T/z.sh"

# set_in <brut batterie> <brut chargeur> <brut usb> <VCELL mV>
set_in() { echo "$1" > "$T/raw4"; echo "$2" > "$T/raw3"; echo "$3" > "$T/raw1"; echo $(( $4 * 1000000 / 78125 )) > "$T/vc"; }
show() { grep -v "demarre\|SIMULATION\|sans cable\|CNFG_12" "$T/kmsg" | sed 's/^zboot| chg\[dry\]: /  /'; }
run() {	# run <titre> <secondes> [VAR=valeur]
	: > "$T/kmsg"; rm -rf "${T:?}"/run/*
	echo "### $1"
	env PATH="$T/bin:$PATH" $3 timeout "$2" dash "$T/z.sh" || true
	show
}

echo 0x83 > "$T/bc"	# chargeur secteur (DCP)
echo 0x00 > "$T/cc"	# CC_STATUS0 : pas de Rp
set_in 3321 1787 1816 4200; run "batterie -5 °C" 2
grep -E "demarre|SIMULATION|CNFG_12" "$T/kmsg" | sed 's/^zboot| chg\[dry\]: /  /'
set_in 3039 1787 1816 4200; run "batterie 3 °C" 2
set_in 2747 1787 1816 4200; run "batterie 10 °C" 2
set_in 1828 1787 1816 4200; run "batterie 30 °C" 2
set_in 1334 1787 1816 4200; run "batterie 42 °C, VCELL 4200 mV (au-dessus de 4000)" 2
set_in 1334 1787 1816 3900; run "batterie 42 °C, VCELL 3900 mV (recharge Samsung)" 2
set_in 1001 1787 1816 4200; run "batterie 52 °C" 2
set_in 100 1787 1816 4200;  run "NTC batterie illisible (hors table)" 2
set_in 1828 1116 1816 4200; run "chargeur 47 °C, secteur 5 V" 2
set_in 1828 1116 1816 4200; run "chargeur 47 °C, 9 V (ZCHG_TEST_AFC=1)" 2 ZCHG_TEST_AFC=1

# Décision b (option C) : type de câble selon BC_STATUS, Rp seulement sur SDP,
# plafonné à 1500 / 1500 ; AFC seulement sur DCP. Batterie 30 °C.
FAIL=0
cable() {	# cable <titre> <BC_STATUS> <CC_STATUS0> <entrée mA> <charge mA> <AFC oui|non>
	echo "$2" > "$T/bc"; echo "$3" > "$T/cc"
	set_in 1828 1787 1816 4200; run "$1 (BC_STATUS $2, CC_STATUS0 $3)" 2
	ok=1
	grep -q "(CNFG_09) .* : entree $4 mA" "$T/kmsg" || ok=
	grep -q "(CNFG_02) 0x52 -> .* : charge $5 mA" "$T/kmsg" || ok=
	# bits 7:6 de CNFG_02 (OTG_ILIM) gardés à 01 dans la valeur visée
	for v in $(sed -n 's/.*(CNFG_02) 0x52 -> \(0x[0-9a-f]*\) .*/\1/p' "$T/kmsg"); do
		[ $((v & 0xc0)) = $((0x40)) ] || ok=
	done
	if grep -q "AFC 9 V" "$T/kmsg"; then a=oui; else a=non; fi
	[ "$a" = "$6" ] || ok=
	if [ "$ok" ]; then echo "  -> OK : $4 / $5 mA, AFC $6"
	else echo "  -> ÉCHEC : attendu $4 / $5 mA, AFC $6 (AFC vue : $a)"; FAIL=1; fi
}
cable "SDP sans Rp (Rp par défaut)" 0x81 0x51 475 550 non
cable "SDP + Rp 3 A (port USB-C du PC, test 2c)" 0x81 0x71 1500 1500 non
cable "SDP + Rp 1,5 A" 0x81 0x61 1500 1500 non
cable "CDP + Rp 3 A" 0x82 0x71 1500 1500 non
cable "DCP + Rp 3 A" 0x83 0x71 1800 2100 oui
cable "DCP + Rp 1,5 A (comme Samsung)" 0x83 0x61 1500 1500 oui
# ztOS 0.5 (2026-12-06, point 4, docs/etudes/etude-charge-rapide.md) : le chargeur de
# x13alx, Samsung EP-TA200, avec un câble USB-A vers USB-C : DCP (BC 1.2) et le
# Rp par défaut de la résistance du câble (CCIStat 1) ; puis le même, 9 V
# supposé obtenu (simulation seulement : ZCHG_TEST_AFC=1, aucune écriture)
cable "DCP + Rp par défaut (EP-TA200, câble USB-A vers USB-C)" 0x83 0x51 1800 2100 oui
echo 0x83 > "$T/bc"; echo 0x51 > "$T/cc"
set_in 1828 1787 1816 3800; run "EP-TA200, 9 V supposé obtenu (ZCHG_TEST_AFC=1), batterie 30 °C" 2 ZCHG_TEST_AFC=1
if grep -q "(CNFG_09) .* : entree 1650 mA, afc" "$T/kmsg" && grep -q "(CNFG_02) 0x52 -> .* : charge 2350 mA, afc" "$T/kmsg"; then
	echo "  -> OK : 1650 / 2350 mA en 9 V (current_group_4, l.15989-15992)"
else
	echo "  -> ÉCHEC : 1650 / 2350 mA attendus en 9 V"; FAIL=1
fi
echo 0x83 > "$T/bc"; echo 0x00 > "$T/cc"

echo "### séquence : 42 °C et 3900 mV, puis 38 °C, puis débranchement"
: > "$T/kmsg"; rm -rf "${T:?}"/run/*
set_in 1334 1787 1816 3900
( sleep 1.2; set_in 1487 1787 1816 3900; sleep 1.2; echo 0x00 > "$T/bc" ) &
env PATH="$T/bin:$PATH" timeout 4 dash "$T/z.sh" || true; wait
show

echo "### écritures I2C (i2cset / i2ctransfer) en simulation :"
if [ -s "$T/writes" ]; then
	cat "$T/writes"; echo "ÉCHEC : écritures I2C en simulation"; exit 1
fi
echo "  AUCUNE"
[ $FAIL -eq 0 ] || { echo "ÉCHEC : au moins un cas de câble"; exit 1; }
echo "### cas de câble : tous OK"

#!/bin/bash
# test-topsys-b1lte.sh : le topsys de la MAX77705 (0.6, parties A et B,
# docs/versions/06-max77705-irq.md). Écrit pour ztOS beyond1lte, 2026-12-12.
#   B : le banc compile le VRAI module avec de faux en-têtes et le fait
#       tourner (scripts/max77705-sim/sim-topsys.c, 10 scénarios) ;
#   L : ztopsys-b1lte (mode, garde, simulation, réel) avec de faux dossiers ;
#   C : controle_dtb_irq_max77705 (scripts/max77705-sim/controle-dtb-irq.sh)
#       sur des DTB faits ici avec dtc ;
#   P : patch-max77705-topsys.py (appliqué une fois, idempotent) ;
#   F : le fragment de couche (couche.d/60-s13-topsys.sh) : pose et contrôle
#       sur une fausse racine, puis des pièges ;
#   D : le dtsi du topsys et l'étiquette du cœur, compilés avec dtc.
# Repris par le shell 13 le 2026-12-14 (lot L4) : build-boot et layer.sh sont
# au shell 1 ; le contrôle du contrat et celui de l'image sont lus dans nos
# fichiers.
# Lancement : dans WSL, bash scripts/test-topsys-b1lte.sh (gcc, dtc, python3).
set -u
ICI=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
OK=0 KO=0
ok() { OK=$((OK + 1)); }
ko() { KO=$((KO + 1)); echo "ECHEC : $*"; }
verif() { local m=$1; shift; if "$@"; then ok; else ko "$m"; fi; }

# --- B : le banc
mkdir -p "$T/inc/linux"
for h in devm-helpers interrupt kobject module mutex of platform_device pm_wakeup power_supply regmap workqueue; do
	: > "$T/inc/linux/$h.h"
done
S=$ICI/scripts/max77705-sim
if gcc -std=gnu11 -w -I"$T/inc" -include "$S/kfake-topsys.h" -c "$ICI/kernel/beyond1lte/topsys/max77705-topsys-b1lte.c" -o "$T/mod.o" &&
	gcc -std=gnu11 -Wall -Wextra -Werror -I"$S" -c "$S/sim-topsys.c" -o "$T/sim.o" &&
	gcc "$T/mod.o" "$T/sim.o" -o "$T/sim"; then
	ok
	if "$T/sim" > "$T/sim.log"; then ok; else ko "banc"; cat "$T/sim.log"; fi
	grep -q '^OK : 10 scenarios$' "$T/sim.log" && ok || ko "banc : pas « OK : 10 scenarios »"
else
	ko "compilation du banc"
fi

# --- L : le lanceur
Z=$ICI/devices/samsung-beyond1lte/overlay/usr/local/sbin/ztopsys-b1lte
lance() {	# lance DOSSIER : ztopsys-b1lte charger dans un faux système
	local d=$1
	ZT_ZTOS=$d/etc ZT_DONNEES=$d/var ZT_ETAT=$d/etat ZT_RUN=$d/run ZT_SYS=$d/sys ZT_DT=$d/dt \
		ZT_KREL=k ZT_MODULES=$d/mod ZT_MODPROBE="$d/modprobe" ZT_SYNC=true ZT_SLEEP=true \
		ZT_KMSG=/dev/null ZT_ATTENTE=2 ZT_GARDE_LIB=$ICI/devices/samsung-beyond1lte/overlay/usr/local/lib/ztos/zgarde-b1lte \
		bash "$Z" charger
}
monte() {	# monte DOSSIER : un faux système complet (module, nœud, modprobe)
	local d=$1
	mkdir -p "$d/etc" "$d/var" "$d/etat" "$d/run" "$d/sys/module" "$d/dt/soc@0/i2c@15d60000/pmic@66/topsys" "$d/mod/k/extra"
	: > "$d/mod/k/extra/max77705-topsys-b1lte.ko"
	cat > "$d/modprobe" <<EOF
#!/bin/bash
echo "\$*" >> "$d/appels"
p=$d/sys/bus/platform/drivers/max77705-topsys-b1lte/coeur:topsys
mkdir -p "\$p" "$d/sys/module/max77705_topsys_b1lte"
echo reel > "\$p/mode"; echo 0xff > "\$p/masque"; echo 0 > "\$p/arme"
EOF
	chmod +x "$d/modprobe"
}
monte "$T/l1"
o=$(lance "$T/l1")
verif "L1 défaut : simulation, rien chargé" eval '[ ! -e "$T/l1/appels" ] && grep -q "SIMULATION" <<<"$o"'
monte "$T/l2"; : > "$T/l2/var/topsys.on"
o=$(lance "$T/l2")
verif "L2 topsys.on : modprobe mode=reel, garde levée" eval '[ "$(cat "$T/l2/appels")" = "max77705-topsys-b1lte mode=reel" ] && [ -e "$T/l2/run/ztopsys-b1lte.charge" ] && [ ! -e "$T/l2/etat/en-cours" ]'
monte "$T/l3"; : > "$T/l3/var/topsys.on"; : > "$T/l3/etc/topsys.off"
o=$(lance "$T/l3")
verif "L3 off (image) l'emporte sur on (données)" eval '[ ! -e "$T/l3/appels" ] && grep -q desactive <<<"$o"'
monte "$T/l4"; : > "$T/l4/var/topsys.on"; rm -rf "${T:?}/l4/dt/soc@0/i2c@15d60000/pmic@66/topsys"
o=$(lance "$T/l4")
verif "L4 sans nœud : rien chargé" eval '[ ! -e "$T/l4/appels" ] && grep -q "TOPSYS=1" <<<"$o"'
monte "$T/l5"; : > "$T/l5/var/topsys.on"; : > "$T/l5/etat/bloque"
o=$(lance "$T/l5")
verif "L5 bloqué : rien chargé" eval '[ ! -e "$T/l5/appels" ] && grep -q BLOQUE <<<"$o"'

# --- C : les contrôles du DTB
# shellcheck disable=SC1091
. "$ICI/scripts/max77705-sim/controle-dtb-irq.sh"
dtb() {	# dtb NOM : $T/NOM.dts -> $T/NOM.dtb
	dtc -q -I dts -O dtb -o "$T/$1.dtb" "$T/$1.dts"
}
gabarit() {	# gabarit NOM TOPSYS AUTRES : un arbre avec le cœur
	cat > "$T/$1.dts" <<EOF
/dts-v1/;
/ { #address-cells = <1>; #size-cells = <1>;
	gic: intc { interrupt-controller; #interrupt-cells = <3>; phandle = <1>; };
	soc@0 { #address-cells = <1>; #size-cells = <1>;
		i2c@15d60000 { #address-cells = <1>; #size-cells = <0>; reg = <0x15d60000 0x100>;
			coeur: pmic@66 { compatible = "maxim,max77705"; reg = <0x66>;
				interrupt-controller; #interrupt-cells = <1>;
				interrupt-parent = <&gic>; interrupts = <0 1 4>;
				$2
			};
		};
		$3
	};
};
EOF
	dtb "$1"
}
TSN='topsys { compatible = "ztos,max77705-topsys-b1lte"; interrupts = <1>; };'
PRISE='prise { compatible = "ztos,max77705-prise-b1lte"; interrupts-extended = <&coeur 3>; };'
CHG='chargeur { compatible = "ztos,max77705-chargeur-b1lte"; interrupt-parent = <&coeur>; interrupts = <0>; };'
gabarit c1 "$TSN" "$PRISE $CHG"
verif "C1 contrat complet accepté" controle_dtb_irq_max77705 "$T/c1.dtb" 1
gabarit c2 "" ""
verif "C2 sans topsys, TS=0 accepté" controle_dtb_irq_max77705 "$T/c2.dtb" 0
verif "C3 TS=1 sans topsys refusé" eval '! controle_dtb_irq_max77705 "$T/c2.dtb" 1 2>/dev/null'
gabarit c4 "$TSN" 'jauge { compatible = "maxim,max77705-battery"; interrupts-extended = <&coeur 2>; };'
verif "C4 la source FG (2) refusée" eval '! controle_dtb_irq_max77705 "$T/c4.dtb" 1 2>/dev/null'
gabarit c5 "$TSN" "$PRISE"' prise2 { compatible = "ztos,max77705-prise-b1lte"; interrupts-extended = <&coeur 3>; };'
verif "C5 la source USBC demandée deux fois refusée" eval '! controle_dtb_irq_max77705 "$T/c5.dtb" 1 2>/dev/null'
gabarit c6 "$TSN" 'autre { compatible = "x,y"; interrupt-parent = <&coeur>; interrupts = <1>; };'
verif "C6 un 2e consommateur de TOP refusé" eval '! controle_dtb_irq_max77705 "$T/c6.dtb" 1 2>/dev/null'
gabarit c7 "$TSN" 'prise { compatible = "ztos,max77705-prise-b1lte"; interrupts-extended = <&gic 0 5 4>, <&coeur 0>; };'
verif "C7 la prise sur la source CHG refusée (2e élément d'interrupts-extended)" eval '! controle_dtb_irq_max77705 "$T/c7.dtb" 1 2>/dev/null'
verif "C8 TS=0 avec le nœud topsys refusé" eval '! controle_dtb_irq_max77705 "$T/c1.dtb" 0 2>/dev/null'
printf '/dts-v1/;\n/ { };\n' > "$T/c9.dts"; dtb c9
verif "C9 sans cœur, TS=0 accepté" controle_dtb_irq_max77705 "$T/c9.dtb" 0

# --- P : le correctif du cœur
mkdir -p "$T/src/drivers/mfd"
printf 'static const struct mfd_cell max77705_devs[] = {\n\tMFD_CELL_OF("max77705-rgb", NULL, NULL, 0, 0, "maxim,max77705-rgb"),\n\tMFD_CELL_OF("max77705-charger", NULL, NULL, 0, 0, "maxim,max77705-charger"),\n\tMFD_CELL_OF("max77705-haptic", NULL, NULL, 0, 0, "maxim,max77705-haptic"),\n};\n' > "$T/src/drivers/mfd/max77705.c"
python3 -I "$ICI/scripts/patch-max77705-topsys.py" "$T/src" && python3 -I "$ICI/scripts/patch-max77705-topsys.py" "$T/src"
verif "P1 cellule ajoutée une seule fois" eval '[ "$(grep -c "ztos,max77705-topsys-b1lte" "$T/src/drivers/mfd/max77705.c")" = 1 ]'

# --- F : le fragment de couche
FR=$ICI/devices/samsung-beyond1lte/couche.d/60-s13-topsys.sh
OV=$ICI/devices/samsung-beyond1lte/overlay
# shellcheck disable=SC1090
. "$FR"
racine() {	# racine DOSSIER : la surcouche du lot, puis la pose avec de faux outils
	local R=$1
	mkdir -p "$R/usr/local/sbin" "$R/etc/modprobe.d" "$R/etc/systemd/system" "$R/etc/ztos" "$R/var/lib/ztos"
	cp "$OV/usr/local/sbin/ztopsys-b1lte" "$R/usr/local/sbin/"
	cp "$OV/etc/modprobe.d/ztopsys-b1lte.conf" "$R/etc/modprobe.d/"
	cp "$OV/etc/systemd/system/ztopsys-b1lte.service" "$R/etc/systemd/system/"
	dans_R() { [ -f "$1" ]; }
	want() { local t=$1 u; shift; for u; do mkdir -p "$R/etc/systemd/system/$t.wants"; ln -sf "/etc/systemd/system/$u.service" "$R/etc/systemd/system/$t.wants/$u.service"; done; }
	pose_s13_topsys
}
racine "$T/f1"
verif "F1 pose puis contrôle : accepté" controle_s13_topsys "$T/f1"
piege() {	# piege NOM COMMANDE… : une racine neuve, abîmée, doit être refusée
	local n=$1; shift
	racine "$T/$n"
	( cd "$T/$n" && "$@" )
	verif "$n refusé" eval '! controle_s13_topsys "$T/'"$n"'"'
}
piege F2-sans-liste-noire sed -i 's/^blacklist /#blacklist /' etc/modprobe.d/ztopsys-b1lte.conf
piege F3-options-reel sh -c 'echo "options max77705_topsys_b1lte mode=reel" > etc/modprobe.d/x.conf'
piege F4-modules-load sh -c 'mkdir -p etc/modules-load.d && echo max77705-topsys-b1lte > etc/modules-load.d/x.conf'
piege F5-service-non-lie rm etc/systemd/system/multi-user.target.wants/ztopsys-b1lte.service
piege F6-script-non-executable chmod 644 usr/local/sbin/ztopsys-b1lte
piege F7-temoin-on-dans-l-image touch var/lib/ztos/topsys.on
piege F8-temoin-on-dans-etc touch etc/ztos/topsys.on
piege F9-devmem-dans-le-script sh -c 'echo "devmem 0x15850024 32" >> usr/local/sbin/ztopsys-b1lte'
piege F10-reel-d-office sed -i 's/else echo dry; fi/else echo on; fi/' usr/local/sbin/ztopsys-b1lte

# --- D : le dtsi du topsys sur le dtsi du cœur
K=$ICI/kernel/beyond1lte
verif "D1 le cœur porte l'étiquette max77705_coeur" grep -q '^	max77705_coeur: pmic@66 {$' "$K/exynos9820-beyond1lte-max77705.dtsi"
{
	printf '/dts-v1/;\n/ { #address-cells = <1>; #size-cells = <1>;\n'
	printf '\tgpa1: gpa1 { interrupt-controller; #interrupt-cells = <2>; };\n'
	printf '\tsoc@0 { #address-cells = <1>; #size-cells = <1>; ranges;\n'
	printf '\t\tpinctrl_alive: pinctrl@15850000 { reg = <0x15850000 0x1000>; };\n'
	printf '\t\thsi2c_cmgp3: i2c@15d60000 { #address-cells = <1>; #size-cells = <0>; reg = <0x15d60000 0x100>; };\n'
	printf '\t};\n\tthermal-zones { };\n};\n'
	sed 's|^// SPDX.*||; s|IRQ_TYPE_LEVEL_LOW|8|' "$K/exynos9820-beyond1lte-max77705.dtsi"
	sed 's|^// SPDX.*||' "$K/exynos9820-beyond1lte-max77705-topsys.dtsi"
} > "$T/d.dts"
if dtc -q -I dts -O dtb -o "$T/d.dtb" "$T/d.dts" 2> "$T/dtc.err"; then
	ok
	verif "D2 nœud topsys : compatible, interrupts = <1>, rien d'autre" eval '
		[ "$(fdtget -t s "$T/d.dtb" /soc@0/i2c@15d60000/pmic@66/topsys compatible)" = ztos,max77705-topsys-b1lte ] &&
		[ "$(fdtget -t u "$T/d.dtb" /soc@0/i2c@15d60000/pmic@66/topsys interrupts)" = 1 ] &&
		[ "$(fdtget -p "$T/d.dtb" /soc@0/i2c@15d60000/pmic@66/topsys | sort | tr "\n" " ")" = "compatible interrupts " ]'
	verif "D3 les vrais dtsi passent le contrat (TS=1)" controle_dtb_irq_max77705 "$T/d.dtb" 1
	verif "D4 les vrais dtsi, TS=0 : refusés (le nœud est là)" eval '! controle_dtb_irq_max77705 "$T/d.dtb" 0 2>/dev/null'
else
	ko "dtc refuse les dtsi du cœur et du topsys : $(cat "$T/dtc.err")"
fi

echo "topsys : $OK OK, $KO ECHEC"
echo "== $OK OK, $KO KO"
[ "$KO" = 0 ]

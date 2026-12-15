#!/bin/bash
# test-chargeur-b1lte : 0.6, ligne 2 (charge par le noyau) : NOTRE pilote du
# chargeur de la MAX77705 (kernel/beyond1lte/chargeur/max77705-chargeur-b1lte.c)
# simulé sur le PC, et l'arbre de la marche 4
# (kernel/beyond1lte/exynos9820-beyond1lte-max77705-chargeur.dtsi).
# Écrit pour ztOS beyond1lte, 2026-12-12 (docs/versions/06-charge.md).
# Dans WSL, sans root, rien sur le téléphone, < 10 s. Tout écart : KO, code 1.
#
#   scripts/test-chargeur-b1lte.sh
#
# Le vrai fichier du pilote est compilé par le gcc du PC avec le faux noyau
# de la 0.5.2 (scripts/max77705-sim/kfake.h, kfake.c) et kfake-chargeur.h,
# et tourne contre la fausse puce partie des relevés du 2026-12-12 (valeurs
# de 0x69 tirées de sim.c, releve_cable et releve_sans_cable).
# Variables : LINUX (défaut ~/src/linux-7.3.7 : en-têtes de la puce).
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SIM=$SRC/scripts/max77705-sim
DRV=$SRC/kernel/beyond1lte/chargeur/max77705-chargeur-b1lte.c
DTSI=$SRC/kernel/beyond1lte/exynos9820-beyond1lte-max77705-chargeur.dtsi
LINUX=${LINUX:-$HOME/src/linux-7.3.7}
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
vrai() { local n=$1; shift; if "$@"; then OK "$n"; else KO "$n"; fi; }
egal() { if [ "$2" = "$3" ]; then OK "$1"; else KO "$1 : attendu [$2], obtenu [$3]"; fi; }

# le code sans ses commentaires (/* … */ et //), pour les contrôles lus
sans_comm() { gcc -x c -fpreprocessed -dD -E -P "$1" 2>/dev/null; }
mkdir -p "$T/nc"; sans_comm "$DRV" > "$T/nc/drv.c"; sans_comm "$DTSI" > "$T/nc/dtsi"

echo "== A : le pilote, lu"
# A1 : une seule porte d'écriture (zc_maj), plus la relance du chien de garde
egal "A1 écritures : regmap_write dans zc_maj, write_bits (forcé) dans zc_relance, aucun update_bits" \
	"1 1 0" "$(grep -c 'regmap_write(' "$T/nc/drv.c") $(grep -c 'regmap_write_bits(' "$T/nc/drv.c") $(grep -c 'regmap_update_bits(' "$T/nc/drv.c")"
vrai "A2 aucun accès hors du client i2c 0x69 (pas de dev_get_regmap, pas d'autre adresse ; code sans commentaires)" \
	bash -c '[ -s "$1" ] && ! grep -qE "dev_get_regmap|i2c_new_ancillary|i2c_new_dummy|0x66|0x36|0x25" "$1"' _ "$T/nc/drv.c"
vrai "A3 mode dry par défaut" grep -q '^static char \*mode = "dry";' "$DRV"
vrai "A4 compatible à nous (le pilote de 7.3.7 ne se lie jamais au nœud)" \
	bash -c 'grep -q "\"ztos,max77705-chargeur-b1lte\"" "$1" && ! grep -q "maxim,max77705-charger\"" "$1"' _ "$DRV"
vrai "A5 CHG_EN (bit 7 de CNFG_09) hors du masque d'écriture" grep -q '^#define ZC_CHGIN_ILIM	0x7f' "$DRV"
vrai "A6 une demande d'interruption, une seule, et jamais de puce d'interruption à nous" bash -c '
	[ "$(grep -c "devm_request_threaded_irq(" "$1")" = 1 ] && ! grep -qE "regmap_add_irq_chip|enable_irq" "$1"' _ "$T/nc/drv.c"
vrai "A7 CHG_INT_MASK jamais écrit (aucun zc_maj sur ZC_INT_MASK)" bash -c '! grep -qE "zc_maj\(c, ZC_INT_MASK|regmap_write[a-z_]*\([^,]*, ZC_INT_MASK" "$1"' _ "$T/nc/drv.c"
vrai "A8 sept règles, chacune avec sa coupure à 1 par défaut" bash -c '[ "$(grep -c "^ZC_REGLE(r_" "$1")" = 7 ] && grep -q "static bool n = true;" "$1"' _ "$DRV"
vrai "A9 l'interruption est demandée après le test du mode dry" bash -c '
	a=$(grep -n "if (!c->reel) {" "$1" | tail -n 1 | cut -d: -f1); b=$(grep -n "devm_request_threaded_irq(" "$1" | cut -d: -f1)
	[ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]' _ "$T/nc/drv.c"

echo "== B : l'arbre"
vrai "B1 dtsi : charger@69, notre compatible, la source 0 du cœur, rien d'autre" bash -c '
	grep -q "charger@69 {" "$1" && grep -q "compatible = \"ztos,max77705-chargeur-b1lte\";" "$1" &&
	grep -q "reg = <0x69>;" "$1" && [ "$(grep -c "@[0-9a-f]* {" "$1")" = 1 ] &&
	grep -q "interrupt-parent = <&max77705_coeur>;" "$1" && grep -q "interrupts = <0>;" "$1" &&
	[ -s "$2" ] && ! grep -qE "interrupts-extended|maxim,max77705-charger\"|monitored-battery" "$2"' _ "$DTSI" "$T/nc/dtsi"
# B2 : les vrais dtsi (cœur, chargeur, topsys) compilés, et le contrat des
# interruptions (scripts/max77705-sim/controle-dtb-irq.sh) : CHG au chargeur
K=$SRC/kernel/beyond1lte
{
	printf '/dts-v1/;\n/ { #address-cells = <1>; #size-cells = <1>;\n'
	printf '\tgpa1: gpa1 { interrupt-controller; #interrupt-cells = <2>; };\n'
	printf '\tsoc@0 { #address-cells = <1>; #size-cells = <1>; ranges;\n'
	printf '\t\tpinctrl_alive: pinctrl@15850000 { reg = <0x15850000 0x1000>; };\n'
	printf '\t\thsi2c_cmgp3: i2c@15d60000 { #address-cells = <1>; #size-cells = <0>; reg = <0x15d60000 0x100>; };\n'
	printf '\t};\n\tthermal-zones { };\n};\n'
	sed 's|^// SPDX.*||; s|IRQ_TYPE_LEVEL_LOW|8|' "$K/exynos9820-beyond1lte-max77705.dtsi"
	sed 's|^// SPDX.*||' "$DTSI"
} > "$T/b2.dts"
cp "$T/b2.dts" "$T/b3.dts"; sed 's|^// SPDX.*||' "$K/exynos9820-beyond1lte-max77705-topsys.dtsi" >> "$T/b3.dts"
# shellcheck disable=SC1091

vrai "B2 cœur et chargeur compilés par dtc ; contrat (TOPSYS=0) : accepté" bash -c '
	dtc -q -I dts -O dtb -o "$2/b2.dtb" "$2/b2.dts" && . "$1" && controle_dtb_irq_max77705 "$2/b2.dtb" 0' _ "$SIM/controle-dtb-irq.sh" "$T"
vrai "B3 cœur, chargeur et topsys ; contrat (TOPSYS=1) : accepté" bash -c '
	dtc -q -I dts -O dtb -o "$2/b3.dtb" "$2/b3.dts" && . "$1" && controle_dtb_irq_max77705 "$2/b3.dtb" 1' _ "$SIM/controle-dtb-irq.sh" "$T"
sed 's|interrupts = <0>;|interrupts = <2>;|' "$T/b2.dts" > "$T/b4.dts"
vrai "B4 piège : le chargeur sur la source 2 (FG) : refusé" bash -c '
	dtc -q -I dts -O dtb -o "$2/b4.dtb" "$2/b4.dts" && . "$1" && ! controle_dtb_irq_max77705 "$2/b4.dtb" 0 2>/dev/null' _ "$SIM/controle-dtb-irq.sh" "$T"

echo "== C : compilation sur le PC"
I=$T/inc
mkdir -p "$I/linux/mfd" "$I/linux/power"
for h in devm-helpers i2c interrupt module mutex power_supply regmap sysfs thermal workqueue; do echo '#include "kfake.h"' > "$I/linux/$h.h"; done
{
	echo '/* tiré de sim.c par test-chargeur-b1lte.sh */'
	echo 'static const struct { unsigned int reg; u16 val; } r69_cable[] = {'
	sed -n '/releve_cable\[\] = {/,/^};/p' "$SIM/sim.c" | grep '{ 0x69,' | sed 's/{ 0x69, /{ /'
	echo '};'
	echo 'static const struct { unsigned int reg; u16 val; } r69_sans[] = {'
	sed -n '/releve_sans_cable\[\] = {/,/^};/p' "$SIM/sim.c" | grep '{ 0x69,' | sed 's/{ 0x69, /{ /'
	echo '};'
} > "$T/releve-69.h"
egal "C1 relevés de 0x69 tirés de sim.c (avec câble, sans câble)" "1 1" \
	"$([ "$(grep -c '^	{ 0x' "$T/releve-69.h")" -ge 40 ] && echo 1) $(grep -q '{ 0xb7, 0x15 }' "$T/releve-69.h" && echo 1)"
CF=(-std=gnu11 -DCONFIG_OF -I"$SIM" -I"$I" -I"$T" -include "$SIM/kfake.h" -include "$SIM/kfake-chargeur.h")
# C2 : kfake.c sans kfake-chargeur.h, avec les seuls avertissements (CW, arguments 13 et suivants)
CW=(-Wall -Wextra -Wno-unused-parameter -Wno-missing-field-initializers -Werror)
vrai "C2 compilation (pilote, banc, faux noyau ; pilote et banc sans avertissement)" bash -c '
	gcc "${@:4}" -c "$1" -o "$3/drv.o" &&
	gcc -std=gnu11 -DCONFIG_OF -I"$2" -include "$2/kfake.h" "${@:13}" -c "$2/kfake.c" -o "$3/kfake.o" &&
	gcc "${@:4}" -c "$2/sim-chargeur.c" -o "$3/banc.o" &&
	gcc -o "$3/sim-chargeur" "$3/drv.o" "$3/kfake.o" "$3/banc.o"' _ "$DRV" "$SIM" "$T" "${CF[@]}" "${CW[@]}"
[ -x "$T/sim-chargeur" ] || { echo "BILAN : $ok OK, $((ko+1)) KO (compilation impossible)"; exit 1; }

echo "== S : scénarios"
for s in dry-cable dry-sans-cable reel-cable reel-veille reel-sans-cable refus regles dry-regles sysovlo irq otg revue11; do
	echo; echo "-- $s"
	"$T/sim-chargeur" "$s" > "$T/$s.log" 2>&1; r=$?
	cat "$T/$s.log"
	egal "S $s : banc sans KO" 0 "$r"
done
echo
echo "== Journal du pilote, scénario reel-cable : chaque écriture journalisée"
vrai "S6 chaque écriture réelle a sa ligne « ECRIT 0x69:… relu … »" bash -c '
	n=$(grep -c "info: ECRIT 0x69:" "$1"); [ "$n" -ge 8 ]' _ "$T/reel-cable.log"
vrai "S7 en dry, des lignes « SIMULE » et aucune « ECRIT »" bash -c '
	grep -q "info: SIMULE 0x69:" "$1" && ! grep -q "^ECRIT " "$1"' _ "$T/dry-cable.log"
vrai "S8 dry, 5 tours à 50,0 °C : le mode 4 simulé journalisé UNE fois" bash -c '
	[ "$(grep -c "info: SIMULE 0x69:0xb7 0x15 -> 0x14" "$1")" = 1 ]' _ "$T/dry-regles.log"
echo
echo "BILAN : $ok OK, $ko KO"
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]

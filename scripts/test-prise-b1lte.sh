#!/bin/bash
# test-prise-b1lte : 0.6, ligne 3 : NOTRE pilote de la prise USB-C de la
# MAX77705 (kernel/beyond1lte/prise/max77705-prise-b1lte.c), simulé sur le PC.
# Écrit pour ztOS beyond1lte, 2026-12-12 ; seconde version (écritures simulées
# de la boîte aux lettres) le même jour (docs/versions/06-charge.md, section
# 11). Dans WSL, sans root, rien sur le téléphone, < 10 s. Tout écart : KO,
# code 1.
#
#   scripts/test-prise-b1lte.sh
#
# A : le pilote, lu (écritures seulement par la boîte aux lettres, après le
#     contrôle de la commande et le test de dry ; quatre commandes ; tables du
#     regmap ; pas d'interruption ; notre compatible) ;
# B : l'arbre ;
# C : compilation (vrai fichier du pilote, faux noyau kfake), relevés de 0x25
#     tirés de sim.c ;
# S : scénarios (sim-prise.c, faux CCIC) : relevés, règle de Samsung, dry sans
#     écriture, PD jusqu'à 9 V 15 W, AFC, refus, CCIC muet ; lot L6 : interruption,
#     resets du CCIC, charge rapide (AFC, PD), repli, sans chargeur.
# Revu le 2026-12-14 (0.6, lot L6, shell 13) : A1, A3, A4, A7, A10, B1 suivent
# le pilote revu ; A11 à A13, B2 à B4 nouveaux.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SIM=$SRC/scripts/max77705-sim
DRV=$SRC/kernel/beyond1lte/prise/max77705-prise-b1lte.c
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
vrai() { local n=$1; shift; if "$@"; then OK "$n"; else KO "$n"; fi; }
egal() { if [ "$2" = "$3" ]; then OK "$1"; else KO "$1 : attendu [$2], obtenu [$3]"; fi; }
sans_comm() { gcc -x c -fpreprocessed -dD -E -P "$1" 2>/dev/null; }
sans_comm "$DRV" > "$T/drv.c"
# corps de zp_cmd (de sa définition à l'accolade fermante en colonne 0)
sed -n '/^static int zp_cmd(/,/^}/p' "$T/drv.c" > "$T/cmd.c"

echo "== A : le pilote, lu (code sans commentaires)"
sed -n '/^static int zp_init_puce(/,/^}/p' "$T/drv.c" > "$T/init.c"
vrai "A1 écritures : dans zp_cmd (regmap_bulk_write à 0x21, regmap_write à 0x41) et zp_init_puce (les masques, après le test de dry) ; ni update_bits, ni multi_reg_write, ni i2c direct" \
	bash -c '[ "$(grep -cE "regmap_(write|bulk_write)\(" "$1")" = 3 ] &&
		[ "$(grep -cE "regmap_(write|bulk_write)\(" "$2")" = 2 ] &&
		grep -q "regmap_bulk_write(p->rm, ZP_UIC_INT_M, zp_masques, ZP_NMASQUES)" "$3" &&
		a=$(grep -n "if (!p->reel) {" "$3" | head -n 1 | cut -d: -f1) && b=$(grep -n "regmap_bulk_write" "$3" | cut -d: -f1) &&
		[ "$a" -lt "$b" ] &&
		grep -q "regmap_bulk_write(p->rm, ZP_OP_WRITE, buf, n + 1)" "$2" &&
		grep -q "regmap_write(p->rm, ZP_OP_WRITE_END, 0)" "$2" &&
		! grep -qE "regmap_(update_bits|write_bits|multi_reg_write|raw_write)|i2c_smbus_write|i2c_transfer|i2c_master_send" "$1"' _ "$T/drv.c" "$T/cmd.c" "$T/init.c"
vrai "A2 dans zp_cmd : contrôle de la commande, puis dry (rien d écrit), avant toute écriture" \
	bash -c 'a=$(grep -n "if (!zp_permis(p, op, d, n))" "$1" | cut -d: -f1); b=$(grep -n "if (!p->reel)" "$1" | cut -d: -f1);
		c=$(grep -n "regmap_bulk_write" "$1" | cut -d: -f1); [ -n "$a" ] && [ -n "$b" ] && [ -n "$c" ] && [ "$a" -lt "$b" ] && [ "$b" -lt "$c" ] &&
		sed -n "${b},$((b+3))p" "$1" | grep -q "return -EAGAIN;"' _ "$T/cmd.c"
vrai "A3 table d écriture : les masques (0x0e à 0x11) et la boîte aux lettres (0x21 à 0x41), rien d autre (jamais 0x80)" \
	bash -c 'grep -q "regmap_reg_range(ZP_OP_WRITE, ZP_OP_WRITE_END)," "$1" && grep -q "regmap_reg_range(ZP_UIC_INT_M, ZP_VDM_INT_M)," "$1" &&
		grep -q "^#define ZP_OP_WRITE	0x21" "$2" && grep -q "^#define ZP_OP_WRITE_END	0x41" "$2" &&
		grep -q "^#define ZP_UIC_INT_M	0x0e" "$2" && grep -q "^#define ZP_VDM_INT_M	0x11" "$2" &&
		sed -n "/zp_ecrivables\[\] = {/,/};/p" "$1" | grep -c "regmap_reg_range" | grep -qx 2 && grep -q "\.wr_table = &zp_ecriture," "$1"' _ "$T/drv.c" "$DRV"
vrai "A4 table de lecture : 0x00-0x11, 0x51-0x71 ; 0x03-0x05 lus seulement par le fil de l interruption" \
	bash -c 'grep -q "regmap_reg_range(ZP_HW_REV, ZP_VDM_INT_M)," "$1" &&
		grep -q "regmap_reg_range(ZP_OP_READ, ZP_OP_READ_END)," "$1" && grep -q "^#define ZP_UIC_INT	0x02" "$2" &&
		grep -q "^#define ZP_OP_READ_END	0x71" "$2" && [ "$(grep -c "regmap_reg_range(" "$1")" = 4 ] &&
		[ "$(grep -c "regmap_bulk_read(p->rm, ZP_UIC_INT," "$1")" = 1 ] &&
		sed -n "/^static irqreturn_t zp_irq(/,/^}/p" "$1" | grep -q "regmap_bulk_read(p->rm, ZP_UIC_INT, i, sizeof(i))"' _ "$T/drv.c" "$DRV"
vrai "A5 neuf commandes (quatre de la charge, trois de l hôte avec hote seulement, deux du mode DP avec dp seulement), données fixées ; tout le reste refusé" \
	bash -c 's=$(sed -n "/^static bool zp_permis(/,/^}/p" "$1"); [ "$(echo "$s" | grep -c "case ZP_OP_")" = 9 ] &&
		echo "$s" | grep -A1 "case ZP_OP_FACTORY_TEST:" | grep -q "return hote && n == 1 && d\[0\] == ZP_VBUS_AUTO_OFF;" &&
		echo "$s" | grep -A1 "case ZP_OP_SET_ALTMODE:" | grep -q "return hote && n == 1 && d\[0\] == ZP_ALTMODE_SRC_VDM;" &&
		echo "$s" | grep -A1 "case ZP_OP_CTRL1_W:" | grep -q "return hote && n == 1 && d\[0\] == ZP_MUIC_COM_USB;" &&
		echo "$s" | grep -A1 "case ZP_OP_GET_VDM_RESP:" | grep -q "return dp && n == 1" &&
		echo "$s" | grep -A4 "case ZP_OP_SET_VDM_REQ:" | grep -q "if (!dp)" &&
		echo "$s" | grep -q "case ZP_OP_FW_AUTOIBUS:" && echo "$s" | grep -q "d\[0\] == ZP_AUTOIBUS_AT_OFF" &&
		echo "$s" | grep -q "case ZP_OP_CURRENT_SRCCAP:" && echo "$s" | grep -q "case ZP_OP_SRCCAP_REQUEST:" &&
		echo "$s" | grep -q "zp_pdo_ok(p->pdo\[d\[0\] - 1\])" && echo "$s" | grep -q "d\[0\] == ZP_AFC_9V || d\[0\] == ZP_AFC_5V" &&
		echo "$s" | grep -q "ZP_CHGTYP(p->bc) == ZP_DCP && !p->pd" && echo "$s" | grep -A1 "default:" | grep -q "return false;" &&
		grep -q "^#define ZP_OP_AFC		0x21" "$2" && grep -q "^#define ZP_OP_CURRENT_SRCCAP	0x30" "$2" &&
		grep -q "^#define ZP_OP_SRCCAP_REQUEST	0x32" "$2" && grep -q "^#define ZP_OP_FW_AUTOIBUS	0x57" "$2" &&
		grep -q "^#define ZP_AUTOIBUS_AT_OFF	0x01" "$2" && grep -q "^#define ZP_AFC_9V		0x46" "$2" && grep -q "^#define ZP_AFC_5V		0x08" "$2"' _ "$T/drv.c" "$DRV"
vrai "A6 offre acceptable : fixe, 5 à 9 V ; 15 W, 3 A ; tension visée 5 ou 9 V seulement" \
	bash -c 'grep -q "return ZP_PDO_FIXE(p) && ZP_PDO_MV(p) >= 5000 && ZP_PDO_MV(p) <= ZP_PD_MV_MAX;" "$1" &&
		grep -q "^#define ZP_PD_MV_MAX	9000" "$2" && grep -q "^#define ZP_PD_MW	15000" "$2" && grep -q "^#define ZP_PD_MA_MAX	3000" "$2" &&
		grep -q "if (mv != 5000 && mv != 9000)" "$1"' _ "$T/drv.c" "$DRV"
vrai "A7 interruption : une demande, en reel seulement, après zp_init_puce (les masques) ; jamais de puce d interruption à nous" \
	bash -c '[ "$(grep -c "devm_request_threaded_irq(" "$1")" = 1 ] && ! grep -qE "regmap_add_irq_chip|enable_irq" "$1" &&
		s=$(sed -n "/^static int zp_sonde(/,/^}/p" "$1"); a=$(echo "$s" | grep -n "r = zp_init_puce(p);" | cut -d: -f1);
		b=$(echo "$s" | grep -n "if (!p->reel) {" | cut -d: -f1); c=$(echo "$s" | grep -n "devm_request_threaded_irq(" | cut -d: -f1);
		[ -n "$a" ] && [ -n "$b" ] && [ -n "$c" ] && [ "$a" -lt "$c" ] && [ "$b" -lt "$c" ]' _ "$T/drv.c"
vrai "A8 mode dry par défaut ; dry et reel seuls" bash -c 'grep -q "^static char \*mode = \"dry\";" "$1" && grep -q "else if (strcmp(mode, \"dry\"))" "$1"' _ "$DRV"
vrai "A9 notre compatible seulement ; aucune autre adresse" \
	bash -c 'grep -q "\"ztos,max77705-prise-b1lte\"" "$1" && ! grep -qE "maxim,max77705|0x66|0x69|0x36" "$1"' _ "$T/drv.c"
vrai "A10 le chargeur : réglé seulement dans zp_donner, après le test de dry, par ses trois propriétés ; seul voltage_max écrivable ici" \
	bash -c '[ "$(grep -c "power_supply_set_property(" "$1")" = 3 ] &&
		s=$(sed -n "/^static int zp_donner(/,/^}/p" "$1"); [ "$(echo "$s" | grep -c "power_supply_set_property(")" = 3 ] &&
		a=$(echo "$s" | grep -n "if (!p->reel) {" | cut -d: -f1); b=$(echo "$s" | grep -n "power_supply_set_property(" | head -n 1 | cut -d: -f1);
		[ "$a" -lt "$b" ] && grep -q "return pr == POWER_SUPPLY_PROP_VOLTAGE_MAX;" "$1"' _ "$T/drv.c"
vrai "A11 charge rapide coupée par défaut (rapide=0)" grep -q "^static bool rapide;" "$DRV"
vrai "A14 mode DisplayPort coupé par défaut (dp=0)" grep -q "^static bool dp;" "$DRV"
vrai "A16 rôle hôte coupé par défaut (hote=0) ; jamais l échange des rôles (0x37)" bash -c 'grep -q "^static bool hote;" "$1" && ! grep -qE "0x37|ROLE_SWAP" "$2"' _ "$DRV" "$T/drv.c"
vrai "A15 le contrat : les quatre bits de zdp-port-b1lte.h, mêmes valeurs ; les deux fonctions exportées" bash -c '
	h=$2/kernel/beyond1lte/dp/zdp-port-b1lte.h
	for x in "CONFIGURED:CONFIGURE:BIT(0)" "HPD:HPD:BIT(1)" "HPD_IRQ:HPD_IRQ:BIT(2)" "FOUR_LANES:QUATRE_VOIES:BIT(3)"; do
		a=${x%%:*}; r=${x#*:}; b=${r%%:*}; v=${r#*:}
		grep -qE "^#define ZDP_PORT_$a[[:space:]]+${v//[()]/.}" "$h" && grep -qE "^#define ZP_DP_$b[[:space:]]+${v//[()]/.}" "$1" || exit 1
	done
	grep -q "^EXPORT_SYMBOL_GPL(zb1lte_dp_port_register_notifier);" "$1" && grep -q "^EXPORT_SYMBOL_GPL(zb1lte_dp_port_unregister_notifier);" "$1" &&
	grep -q "^int zb1lte_dp_port_register_notifier(struct notifier_block \*nb);" "$h" &&
	grep -q "^void zb1lte_dp_port_unregister_notifier(struct notifier_block \*nb);" "$h"' _ "$DRV" "$SRC"
vrai "A12 masques : les valeurs de B0 (0x04 0x20 0x00 0xf0)" grep -q "^static const u8 zp_masques\[ZP_NMASQUES\] = { 0x04, 0x20, 0x00, 0xf0 };" "$DRV"
vrai "A13 montée : 500 mA donnés au chargeur avant la demande AFC" \
	bash -c 's=$(sed -n "/^static int zp_viser(/,/^}/p" "$1"); a=$(echo "$s" | grep -n "zp_donner(p, ZP_PRE_HV_IN" | cut -d: -f1);
		b=$(echo "$s" | grep -n "r = zp_cmd(p, ZP_OP_AFC" | head -n 1 | cut -d: -f1); [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ] &&
		grep -q "^#define ZP_PRE_HV_IN	500" "$2"' _ "$T/drv.c" "$DRV"

echo "== B : l'arbre"
DTSI=$SRC/kernel/beyond1lte/exynos9820-beyond1lte-max77705-prise.dtsi
sans_comm "$DTSI" > "$T/dtsi"
vrai "B1 dtsi : typec@25, notre compatible, reg 0x25, la source 3 du cœur, pas de connecteur" bash -c '
	grep -q "typec@25 {" "$1" && grep -q "compatible = \"ztos,max77705-prise-b1lte\";" "$1" &&
	grep -q "reg = <0x25>;" "$1" && [ "$(grep -c "@[0-9a-f]* {" "$1")" = 1 ] &&
	grep -q "interrupt-parent = <&max77705_coeur>;" "$1" && grep -q "interrupts = <3>;" "$1" &&
	! grep -qE "interrupts-extended|connector|maxim,max77705" "$1"' _ "$T/dtsi"
# B2 à B4 : les vrais dtsi (cœur, chargeur, prise, topsys) compilés ; le contrat
K=$SRC/kernel/beyond1lte
{
	printf '/dts-v1/;\n/ { #address-cells = <1>; #size-cells = <1>;\n'
	printf '\tgpa1: gpa1 { interrupt-controller; #interrupt-cells = <2>; };\n'
	printf '\tsoc@0 { #address-cells = <1>; #size-cells = <1>; ranges;\n'
	printf '\t\tpinctrl_alive: pinctrl@15850000 { reg = <0x15850000 0x1000>; };\n'
	printf '\t\thsi2c_cmgp3: i2c@15d60000 { #address-cells = <1>; #size-cells = <0>; reg = <0x15d60000 0x100>; };\n'
	printf '\t};\n\tthermal-zones { };\n};\n'
	sed 's|^// SPDX.*||; s|IRQ_TYPE_LEVEL_LOW|8|' "$K/exynos9820-beyond1lte-max77705.dtsi"
	sed 's|^// SPDX.*||' "$K/exynos9820-beyond1lte-max77705-chargeur.dtsi"
	sed 's|^// SPDX.*||' "$DTSI"
} > "$T/b2.dts"
cp "$T/b2.dts" "$T/b3.dts"; sed 's|^// SPDX.*||' "$K/exynos9820-beyond1lte-max77705-topsys.dtsi" >> "$T/b3.dts"
vrai "B2 cœur, chargeur et prise compilés par dtc ; contrat (TOPSYS=0) : accepté" bash -c '
	dtc -q -I dts -O dtb -o "$2/b2.dtb" "$2/b2.dts" && . "$1" && controle_dtb_irq_max77705 "$2/b2.dtb" 0' _ "$SIM/controle-dtb-irq.sh" "$T"
vrai "B3 les quatre (et le topsys) ; contrat (TOPSYS=1) : accepté" bash -c '
	dtc -q -I dts -O dtb -o "$2/b3.dtb" "$2/b3.dts" && . "$1" && controle_dtb_irq_max77705 "$2/b3.dtb" 1' _ "$SIM/controle-dtb-irq.sh" "$T"
sed 's|interrupts = <3>;|interrupts = <0>;|' "$T/b2.dts" > "$T/b4.dts"
vrai "B4 piège : la prise sur la source 0 (CHG, déjà au chargeur) : refusé" bash -c '
	dtc -q -I dts -O dtb -o "$2/b4.dtb" "$2/b4.dts" && . "$1" && ! controle_dtb_irq_max77705 "$2/b4.dtb" 0 2>/dev/null' _ "$SIM/controle-dtb-irq.sh" "$T"

echo "== C : compilation sur le PC"
I=$T/inc
mkdir -p "$I/linux"
mkdir -p "$I/linux/usb"; echo '#include "kfake.h"' > "$I/linux/usb/role.h"
for h in bits completion delay devm-helpers i2c interrupt jiffies module mutex notifier power_supply regmap spinlock thermal workqueue; do echo '#include "kfake.h"' > "$I/linux/$h.h"; done
{
	echo '/* tiré de sim.c par test-prise-b1lte.sh */'
	echo 'static const struct { unsigned int reg; u16 val; } r25_cable[] = {'
	sed -n '/releve_cable\[\] = {/,/^};/p' "$SIM/sim.c" | grep '{ 0x25,' | sed 's/{ 0x25, /{ /'
	echo '};'
	echo 'static const struct { unsigned int reg; u16 val; } r25_sans[] = {'
	sed -n '/releve_sans_cable\[\] = {/,/^};/p' "$SIM/sim.c" | grep '{ 0x25,' | sed 's/{ 0x25, /{ /'
	echo '};'
} > "$T/releve-25.h"
egal "C1 relevés de 0x25 tirés de sim.c (CC_STATUS0 0x51 et BC_STATUS 0x82 avec câble, 0x00 sans)" "1 1 1" \
	"$(grep -q '{ 0x0a, 0x51 }' "$T/releve-25.h" && echo 1) $(grep -q '{ 0x08, 0x82 }' "$T/releve-25.h" && echo 1) $(grep -q '{ 0x0a, 0x00 }' "$T/releve-25.h" && echo 1)"
CF=(-std=gnu11 -DCONFIG_OF -I"$SIM" -I"$I" -I"$T" -include "$SIM/kfake.h" -include "$SIM/kfake-chargeur.h" -include "$SIM/kfake-prise.h")
CW=(-Wall -Wextra -Wno-unused-parameter -Wno-missing-field-initializers -Werror)
vrai "C2 compilation (pilote, banc, faux noyau ; pilote et banc sans avertissement)" bash -c '
	gcc "${@:4}" -c "$1" -o "$3/drv.o" &&
	gcc -std=gnu11 -DCONFIG_OF -I"$2" -include "$2/kfake.h" -c "$2/kfake.c" -o "$3/kfake.o" &&
	gcc "${@:4}" -c "$2/sim-prise.c" -o "$3/banc.o" &&
	gcc -o "$3/sim-prise" "$3/drv.o" "$3/kfake.o" "$3/banc.o"' _ "$DRV" "$SIM" "$T" "${CF[@]}" "${CW[@]}"
[ -x "$T/sim-prise" ] || { echo "BILAN : $ok OK, $((ko+1)) KO (compilation impossible)"; exit 1; }

echo "== S : scénarios"
for s in releve-cable releve-sans-cable sources dry-demandes reel-pd reel-afc reel-refus sans-reponse refus irq rapide rapide-dry pd-rapide repli sans-chargeur dp dp-coupe hote revue11; do
	echo; echo "-- $s"
	"$T/sim-prise" "$s" > "$T/$s.log" 2>&1; r=$?
	cat "$T/$s.log"
	egal "S $s : banc sans KO" 0 "$r"
done
vrai "S1 le journal dit la source et le choix de Samsung (relevé avec câble)" \
	grep -q "prise : source branchée, CDP, Rp 1, BC 2/0, PD non, VBADC 3, CC1 : entrée 1500 mA, charge 1500 mA (Samsung)" "$T/releve-cable.log"
egal "S2 dry, relevé : une seule commande journalisée SIMULE (FW_AUTOIBUS 0x57, à la sonde)" "1 1" \
	"$(grep -c "SIMULE 0x25" "$T/releve-cable.log") $(grep -c "SIMULE 0x25 commande 0x57 .*courant d.entrée réglé par le noyau seul" "$T/releve-cable.log")"
egal "S3 dry, sources : contrat PD, offres demandées une fois (SIMULE 0x30), pas à chaque tour" "1" \
	"$(grep -c "SIMULE 0x25 commande 0x30" "$T/sources.log")"
egal "S4 dry, 9 V demandé : AFC journalisé SIMULE (0x21), jamais ECRIT" "1 0" \
	"$(grep -c "SIMULE 0x25 commande 0x21 .*AFC 9 V" "$T/dry-demandes.log") $(cat "$T"/releve-*.log "$T/sources.log" "$T/dry-demandes.log" "$T/refus.log" | grep -c "ECRIT 0x25")"
vrai "S5 reel : chaque commande envoyée est journalisée ECRIT, avec sa raison" \
	bash -c 'grep -q "ECRIT 0x25 commande 0x32 .*demande PD jusqu.à 9 V, 15 W" "$1/reel-pd.log" && grep -q "ECRIT 0x25 commande 0x21 .*AFC 9 V" "$1/reel-afc.log" &&
		grep -q "AFC 9 V : résultat 0, VBADC 6 : 9 V" "$1/reel-afc.log"' _ "$T"
egal "S6 rapide-dry : montée simulée (SIMULE chargeur 500 mA, SIMULE AFC 0x46), aucune ECRIT" "1 1 0" \
	"$(grep -c "SIMULE chargeur : entrée 500 mA" "$T/rapide-dry.log") $(grep -c "SIMULE 0x25 commande 0x21 .*AFC 9 V" "$T/rapide-dry.log") $(grep -c "ECRIT" "$T/rapide-dry.log")"
echo
echo "BILAN : $ok OK, $ko KO"
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]

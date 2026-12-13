#!/bin/bash
# test-bt-sim-b1lte : ligne 3 de la 0.5.2, simulation des écritures du BOOT
# BT=1 (docs/versions/052-bluetooth.md, §3.3 et §3.6). Écrit pour ztOS
# beyond1lte, 2026-12-12. Sans root, rien sur le téléphone, quelques
# secondes. Tout écart : KO, code 1.
#
#   scripts/test-bt-sim-b1lte.sh            (dans WSL)
#
# Le VRAI code de Linux 7.3.7 qui écrit dans le matériel quand le BOOT porte
# BT=1 est compilé par le gcc du PC avec un faux noyau
# (scripts/bt-sim/kfake.h) et tourne contre de faux registres partis du
# relevé du 2026-12-12 (scripts/bt-sim/sim.c) :
#   drivers/soc/samsung/exynos-usi.c, entier, avec
#   scripts/patch-exynos-usi-option.py appliqué à une copie (USI_OPTION 0x2,
#   décision de x13alx du 2026-12-12 ; PATCH_USI=0 : le pilote tel quel, 0x3) ;
#   drivers/tty/serial/samsung_tty.c, drivers/pinctrl/samsung/*.c (avec
#   scripts/patch-pinctrl-exynos9820.py appliqué à une copie) et
#   drivers/bluetooth/hci_bcm.c : les fonctions qui écrivent, extraites mot
#   pour mot (scripts/bt-sim/extraire.py) à chaque passage.
# L'arbre matériel est celui de CETTE branche, compilé avec BT=1 (cpp, dtc),
# relu par fdtget et donné au banc (dt-gen.h).
#
# S : sites d'écriture des pilotes (grep), pour savoir ce que le banc couvre.
# D : DTB compilé avec le dtsi, relu.
# C : compilation.
# R : le banc : chaque écriture (avant, après, bits changés), puis l'état
#     final comparé aux listes A et B du document. Les écarts « hors liste »
#     sont comptés et comparés à ceux qui sont connus et expliqués (§3.6) :
#     un écart nouveau, ou un écart connu qui disparaît, est un KO.
# V : (si RELEVE est là, hors Git) les valeurs de départ du banc comparées
#     au relevé brut, ligne à ligne (V1 : relevé du §3.1 ; V2, si RELEVE2 est
#     là : les EINT de gpa2, séance 052-2, lignes marquées « 052-2 »).
# Variables : LINUX (défaut ~/src/linux-7.3.7), RELEVE (défaut
# ~/releves/forme-b-052/C-console.log ; sur le poste, le releves/ du dépôt
# principal, ignoré par Git), RELEVE2 (défaut
# ~/releves/052-releves-2/putty-20261212-114503.log), et dtc, fdtget, cpp, gcc.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SIM=$SRC/scripts/bt-sim
LINUX=${LINUX:-$HOME/src/linux-7.3.7}
RELEVE=${RELEVE:-$HOME/releves/forme-b-052/C-console.log}
RELEVE2=${RELEVE2:-$HOME/releves/052-releves-2/putty-20261212-114503.log}
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
egal() { if [ "$2" = "$3" ]; then OK "$1"; else KO "$1 : attendu [$2], obtenu [$3]"; fi; }

[ -f "$LINUX/drivers/soc/samsung/exynos-usi.c" ] || { echo "KO  Linux 7.3.7 absent : $LINUX"; exit 1; }
grep -q '^SUBLEVEL = 7$' "$LINUX/Makefile" && grep -q '^PATCHLEVEL = 3$' "$LINUX/Makefile" &&
	grep -q '^VERSION = 7$' "$LINUX/Makefile" || { echo "KO  $LINUX n'est pas 7.3.7"; exit 1; }
for o in gcc cpp dtc fdtget python3; do command -v $o >/dev/null || { echo "KO  $o absent"; exit 1; }; done

USI=drivers/soc/samsung/exynos-usi.c
TTY=drivers/tty/serial/samsung_tty.c
PS=drivers/pinctrl/samsung/pinctrl-samsung.c
PE=drivers/pinctrl/samsung/pinctrl-exynos.c
PA=drivers/pinctrl/samsung/pinctrl-exynos-arm64.c
BCM=drivers/bluetooth/hci_bcm.c

echo "== S : sites d'écriture dans 7.3.7"
ecr() { grep -cE '\b(writel|writel_relaxed|wr_regl|wr_reg|regmap_update_bits|regmap_write|__raw_writel)\(' "$LINUX/$1"; }
for f in $USI $TTY $PS $PE $BCM; do printf '   %-42s %s\n' "$f" "$(ecr $f)"; done
egal "S1 exynos-usi : 5 sites (SW_CONF, USI_CON x2, USI_OPTION x2)" 5 "$(ecr $USI)"
egal "S2 hci_bcm : aucun accès direct (tout passe par gpiolib et l'irq)" 0 "$(ecr $BCM)"

# ---- D : le DTB de cette branche avec BT=1 ----
echo "== D : DTB compilé depuis la branche (BT=1, 200 MHz, 3 Mbit/s)"
d=$T/dt; mkdir -p "$d"
cp "$SRC"/kernel/beyond1lte/exynos9820*.dts* "$d/"
printf '\n#include "exynos9820-beyond1lte-usb.dtsi"\n#include "exynos9820-beyond1lte-muic.dtsi"\n#include "exynos9820-beyond1lte-keys.dtsi"\n#include "exynos9820-beyond1lte-peric.dtsi"\n#define BT_UART_HZ 200000000\n#define BT_MAX_SPEED 3000000\n#include "exynos9820-beyond1lte-bt.dtsi"\n' >> "$d/exynos9820-beyond1lte.dts"
if cpp -nostdinc -I"$d" -I"$LINUX/include" -I"$LINUX/scripts/dtc/include-prefixes" -undef -D__DTS__ \
	-x assembler-with-cpp "$d/exynos9820-beyond1lte.dts" > "$d/pp" 2> "$d/err" && dtc -q -I dts -O dtb -o "$T/bt.dtb" "$d/pp" 2>> "$d/err"
then OK "D1 DTB compilé (cpp, dtc)"; else KO "D1 DTB : $(head -3 "$d/err")"; echo "BILAN : $ok OK, $ko KO"; exit 1; fi

# dt-gen.h : les sous-arbres utiles, octet pour octet (fdtget -t bx)
GEN=$T/gen; mkdir -p "$GEN"
python3 -I - "$T/bt.dtb" "$GEN/dt-gen.h" <<'EOF'
import subprocess, sys
dtb, out = sys.argv[1], sys.argv[2]
def run(*a):
    return subprocess.run(['fdtget'] + list(a), capture_output=True, text=True, check=True).stdout
racines = ['/aliases', '/clock-uart-bt-pclk', '/clock-uart-bt-ipclk', '/soc@0/syscon@10821000',
           '/soc@0/usi@108400c0', '/soc@0/pinctrl@15850000', '/soc@0/pinctrl@10430000', '/soc@0/pinctrl@15c30000']
noeuds, props = [], []
def marche(chemin, parent):
    i = len(noeuds)
    noeuds.append((chemin, parent))
    for p in run('-p', dtb, chemin).split():
        o = run('-t', 'bx', dtb, chemin, p).split()
        props.append((i, p, [int(x, 16) for x in o]))
    for c in run('-l', dtb, chemin).split():
        marche(chemin.rstrip('/') + '/' + c, i)
for r in racines:
    marche(r, -1)
with open(out, 'w') as f:
    f.write('#define GEN_NN %d\n#define GEN_NP %d\n' % (len(noeuds), len(props)))
    for k, (_, _, v) in enumerate(props):
        f.write('static const unsigned char gv%d[] = { %s };\n' % (k, ', '.join(str(x) for x in v) or '0'))
    f.write('static const struct gen_node gen_noeuds[GEN_NN] = {\n')
    for c, p in noeuds:
        f.write('\t{ "%s", %d },\n' % (c, p))
    f.write('};\nstatic const struct gen_prop gen_props[GEN_NP] = {\n')
    for k, (n, p, v) in enumerate(props):
        f.write('\t{ %d, "%s", %d, gv%d },\n' % (n, p, len(v), k))
    f.write('};\n')
EOF
[ -s "$GEN/dt-gen.h" ] && OK "D2 sous-arbres relus par fdtget ($(grep -c '^	{ "/' "$GEN/dt-gen.h") nœuds)" || KO "D2 relecture du DTB"
egal "D3 port : alias serial1" "/soc@0/usi@108400c0/serial@10840000" "$(fdtget -t s "$T/bt.dtb" /aliases serial1)"
egal "D4 puce : max-speed" 3000000 "$(fdtget "$T/bt.dtb" /soc@0/usi@108400c0/serial@10840000/bluetooth max-speed)"

# ---- C : faux en-têtes, extraction, compilation ----
echo "== C : extraction et compilation"
I=$T/inc
mkdir -p "$I/linux/pinctrl" "$I/linux/gpio" "$I/linux/mfd" "$I/dt-bindings/soc"
for h in array_size clk module of of_platform platform_device regmap serial_core pinctrl/pinctrl pinctrl/pinmux \
	pinctrl/pinconf pinctrl/consumer pinctrl/machine gpio/driver mfd/syscon; do
	echo '#include "kfake.h"' > "$I/linux/$h.h"
done
cp "$LINUX/include/dt-bindings/soc/samsung,exynos-usi.h" "$I/dt-bindings/soc/"
cp "$LINUX/include/linux/serial_s3c.h" "$I/linux/"
cp "$LINUX/$USI" "$LINUX/drivers/pinctrl/samsung/pinctrl-samsung.h" "$LINUX/drivers/pinctrl/samsung/pinctrl-exynos.h" "$GEN/"
# USI_OPTION écrit entier (0x2) : notre correctif, sur une copie (comme build-boot)
U=$T/u; mkdir -p "$U/drivers/soc/samsung"; cp "$LINUX/$USI" "$U/$USI"
if [ "${PATCH_USI:-1}" = 1 ]; then
	if python3 -I "$SRC/scripts/patch-exynos-usi-option.py" "$U" >/dev/null &&
		python3 -I "$SRC/scripts/patch-exynos-usi-option.py" "$U" >/dev/null; then
		OK "U1 patch-exynos-usi-option appliqué à une copie (deux fois : la seconde ne change rien)"
	else KO "U1 patch-exynos-usi-option"; fi
	d=$(diff "$LINUX/$USI" "$U/$USI" | grep -c '^[<>]')
	egal "U2 correctif : une seule zone changée (4 lignes ôtées, 8 ajoutées)" 12 "$d"
	egal "U3 correctif : écriture entière de CLKREQ_ON, plus de lecture de USI_OPTION à l'activation" \
		"1 0" "$(grep -c 'writel(USI_OPTION_CLKREQ_ON, usi->regs + USI_OPTION);' "$U/$USI") $(sed -n '/^static int exynos_usi_enable/,/^}/p' "$U/$USI" | grep -c 'readl(usi->regs + USI_OPTION)')"
	cp "$U/$USI" "$GEN/"
fi
# le correctif des bancs 9820, sur une copie (comme build-boot)
K=$T/k; mkdir -p "$K/drivers/pinctrl/samsung"
cp "$LINUX"/drivers/pinctrl/samsung/{pinctrl-exynos-arm64.c,pinctrl-samsung.c,pinctrl-samsung.h} "$K/drivers/pinctrl/samsung/"
if python3 -I "$SRC/scripts/patch-pinctrl-exynos9820.py" "$K" >/dev/null; then OK "C1 patch-pinctrl-exynos9820 appliqué à une copie"
else KO "C1 patch-pinctrl-exynos9820"; fi
X=$SIM/extraire.py
{
	python3 -I "$X" "$LINUX/$TTY" S3C2410_UERSTAT_PARITY S3C24XX_TX_PIO S3C24XX_RX_PIO RXSTAT_DUMMY_READ s3c24xx_port_type s3c24xx_uart_info \
		UART_NR S3C24XX_SERIAL_NAME S3C24XX_SERIAL_MAJOR S3C24XX_SERIAL_MINOR \
		s3c24xx_serial_drv_data s3c24xx_uart_dma s3c24xx_uart_port portaddr portaddrl rd_regl wr_regl \
		s3c24xx_set_bit s3c24xx_clear_bit to_ourport s3c24xx_serial_txempty_nofifo \
		s3c24xx_port_to_info s3c24xx_port_to_cfg s3c24xx_serial_portname enable_rx_pio \
		s3c24xx_serial_set_mctrl s3c64xx_serial_startup s3c24xx_serial_pm MAX_CLK_NAME_LENGTH \
		s3c24xx_serial_getsource s3c24xx_serial_setsource s3c24xx_serial_getclk udivslot_table \
		s3c24xx_serial_set_termios s3c24xx_serial_type s3c24xx_serial_config_port \
		s3c24xx_uart_drv s3c24xx_serial_ports s3c24xx_serial_init_port_default \
		s3c24xx_serial_resetport s3c24xx_serial_enable_baudclk s3c24xx_serial_init_port probe_index \
		s3c24xx_get_driver_data s3c24xx_serial_probe EXYNOS_COMMON_SERIAL_DRV_DATA exynos8895_serial_drv_data &&
	python3 -I "$X" "$K/$PA" exynos850_bank_type_off exynos850_bank_type_alive exynos990_pin_banks0 \
		exynos9820_pin_banks2 exynos9820_pin_banks5 &&
	python3 -I "$X" "$LINUX/$PE" MAX_WAKEUP_REG exynos_irq_chip eint_wake_mask_values to_exynos_irq_chip \
		exynos_irq_mask exynos_irq_ack exynos_irq_unmask exynos_irq_set_type exynos_irq_set_affinity \
		exynos_irq_request_resources exynos_irq_release_resources exynos_eint_irq_map exynos_eint_irqd_ops \
		exynos_eint_update_flt_reg exynos_eint_set_filter BITS_PER_U32 gs101_wkup_irq_set_wake \
		gs101_pinctrl_set_eint_wakeup_mask exynos_wkup_irq_set_wake exynos_pinctrl_set_eint_wakeup_mask \
		s5pv210_pinctrl_set_eint_wakeup_mask s5pv210_wkup_irq_chip exynos4210_wkup_irq_chip \
		exynos7_wkup_irq_chip exynosautov920_wkup_irq_chip gs101_wkup_irq_chip exynos_wkup_irq_ids \
		exynos_irq_eint0_15 exynos_irq_demux_eint exynos_irq_demux_eint16_31 eint_num exynos_eint_wkup_init &&
	python3 -I "$X" "$LINUX/$PS" pin_config reserve_map add_map_mux add_map_configs add_config \
		samsung_dt_free_map samsung_dt_subnode_to_map samsung_dt_node_to_map pin_to_reg_bank \
		samsung_pinmux_setup samsung_pinmux_set_mux samsung_pinconf_rw samsung_pinconf_set \
		samsung_pinconf_group_set samsung_gpio_set_value samsung_gpio_set samsung_gpio_get \
		samsung_gpio_set_direction samsung_gpio_direction_input samsung_gpio_direction_output \
		samsung_gpio_to_irq samsung_add_pin_ranges samsung_pinctrl_create_groups \
		samsung_pinctrl_create_function samsung_pud_value_init samsung_gpio_set_pud \
		samsung_gpio_set_config samsung_gpiolib_chip &&
	python3 -I "$X" "$LINUX/$BCM" BCM_NUM_SUPPLIES BCM_AUTOSUSPEND_DELAY bcm_device_data bcm_device bcm_data \
		bcm_device_lock bcm_device_list host_set_baudrate bcm_set_baudrate bcm_device_exists \
		bcm_gpio_set_power bcm_host_wake bcm_request_irq default_sleep_params bcm_setup_sleep \
		bcm_open bcm_setup bcm_gpio_set_device_wakeup bcm_gpio_set_shutdown bcm_get_txco \
		bcm_get_resources bcm_of_probe bcm_proto bcm_serdev_probe
} > "$GEN/extrait.c" 2> "$T/extr.err" && OK "C2 fonctions extraites de 7.3.7 ($(grep -c '^#line' "$GEN/extrait.c") blocs)" ||
	{ KO "C2 extraction : $(cat "$T/extr.err")"; echo "BILAN : $ok OK, $ko KO"; exit 1; }
CF=(-std=gnu11 -g -DA2_ATTENDU=$([ "${PATCH_USI:-1}" = 1 ] && echo 0x2 || echo 0x3) -fsanitize=address,undefined -fno-omit-frame-pointer -DCONFIG_PM -DCONFIG_OF -I"$SIM" -I"$GEN" -I"$I" -include "$SIM/kfake.h"
	-Wno-unused-function -Wno-unused-variable -Wno-unused-parameter -Wno-missing-field-initializers
	-Wno-sign-compare -Wno-incompatible-pointer-types -Wno-int-conversion -Wno-discarded-qualifiers)
if gcc "${CF[@]}" -o "$T/sim" "$SIM/sim.c" 2> "$T/cc.err"; then OK "C3 banc compilé (gcc)"
else KO "C3 compilation :"; head -40 "$T/cc.err"; echo "BILAN : $ok OK, $ko KO"; exit 1; fi

# ---- R : le banc ----
echo "== R : le banc"
ASAN_OPTIONS=detect_leaks=0 "$T/sim" > "$T/sim.log" 2>&1; r=$?
[ -z "${BANC_GARDE:-}" ] || { mkdir -p "$BANC_GARDE" && cp -r "$T/sim" "$T/sim.log" "$GEN" "$BANC_GARDE/"; }
cat "$T/sim.log"
egal "R1 banc : aucune vérification en défaut (listes A et B)" 0 "$r"
# écarts hors liste connus et expliqués (docs/versions/052-bluetooth.md, §3.6)
ecarts=$(grep '^ECART' "$T/sim.log" | sed 's/ \{2,\}/ /g' | cut -d' ' -f1-6 | sort -u)
echo "   écarts relevés :"; echo "$ecarts" | sed 's/^/   | /'
grep -q '^ECART A hors liste : UMCON ' "$T/sim.log" && OK "R2 écart connu : UMCON écrit à la sonde (set_mctrl du cœur série)" || KO "R2 écart UMCON disparu"
egal "R3 en A, rien d'autre hors liste" "1" "$(grep -c '^ECART A' "$T/sim.log")"
egal "R4 aucun accès hors de la carte des registres" "0" "$(grep -c 'hors carte' "$T/sim.log")"
egal "R5 SW_CONF jamais écrit" "0" "$(grep -c '^ECRIT [AB] .* SW_CONF ' "$T/sim.log")"
egal "R6 gpm12, gpm13 et leurs EINT jamais écrits" "0" "$(grep -cE '^ECRIT [AB] .* gpm1[23] ' "$T/sim.log")"
egal "R7 en A, ni gpm8, ni gpg2, ni gpa2" "0" "$(grep -cE '^ECRIT A .* (gpm8|gpg2|gpa2) ' "$T/sim.log")"
phA=$(sed -n '/^== phase A/,/^== phase B/p' "$T/sim.log")
egal "R8 UFCON en A : 0x117 écrit (files remises à zéro), puis 0x111" "1 2" 	"$(grep -c 'UFCON ecrit 0x00000117' <<< "$phA") $(grep -c '^ECRIT A .* UFCON ' <<< "$phA")"
egal "R9 gpm8 DAT en B : 0 (sonde), 0 (power off), 1 (ouverture)" "0x00000000 0x00000000 0x00000001" \
	"$(grep '^ECRIT B .* gpm8 DAT ' "$T/sim.log" | awk '{print $(NF-3)}' | paste -sd' ')"
egal "R12 gpa2 EINT écrits par la demande de l'irq (bcm_setup), pas à la sonde" "irq: request_irq irq: request_irq" 	"$(grep '^ECRIT B .* gpa2 EINT_' "$T/sim.log" | awk '{print $3" "$4}' | paste -sd' ')"
egal "R11 en B, rien hors liste" "0" "$(grep -c '^ECART B' "$T/sim.log")"
egal "R10 gpa2 EINT_MASK : une seule écriture, en B (demande de l'irq)" "1" "$(grep -c '^ECRIT B .* gpa2 EINT_MASK ' "$T/sim.log")"

# ---- L : le script du relevé complémentaire, à vide (faux devmem) ----
echo "== L : releve-bt-complement-b1lte.sh à vide"
FD=$T/devmem.log
cat > "$T/devmem" <<'EOD'
#!/bin/bash
echo "$*" >> "$FAUX_LOG"
[ $# = 2 ] && [ "$2" = 32 ] || { echo "ECRITURE $*" >> "$FAUX_LOG"; exit 1; }
case $1 in
0x108400c4) echo 0x00000001 ;;			# USI en reset, comme sous #97
0x1080209c|0x10802098) echo 0x00200000 ;;	# portes ouvertes
*) echo 0x00000000 ;;
esac
EOD
chmod +x "$T/devmem"
mkdir -p "$T/proc"; printf ' 70: 4 0 gpa2 4 Edge Power
' > "$T/proc/interrupts"
out=$(FAUX_LOG=$FD ZB_DEVMEM=$T/devmem ZB_PROC=$T/proc bash "$SRC/scripts/releve-bt-complement-b1lte.sh" 2>&1)
egal "L1 aucune écriture (devmem toujours « ADRESSE 32 »)" 0 "$(grep -c ECRITURE "$FD")"
egal "L2 adresses lues : gpa2 (7), portes (2), USI (2+1)" 	"0x10802098 0x1080209c 0x108400c4 0x108400c8 0x15850040 0x15850044 0x15850048 0x1585004c 0x15850708 0x15850908 0x15850a08" 	"$(cut -d' ' -f1 "$FD" | sort -u | paste -sd' ')"
grep -q '^port : USI en reset' <<< "$out" && OK "L3 USI en reset : le port n'est pas lu" || KO "L3 port lu alors que l'USI est en reset"
egal "L4 jamais URXH, UERSTAT, UTRSTAT, UFSTAT, UMSTAT" 0 "$(grep -cE '^0x108400(10|14|18|1c|24) ' "$FD")"

# ---- V : départ du banc contre le relevé brut ----
if [ -r "$RELEVE" ]; then
	n=$(grep -a -n '################ 1b-bt-lire.txt' "$RELEVE" | head -1 | cut -d: -f1)
	tr -d '\r' < "$RELEVE" | sed -n "$n,$((n+70))p" | grep -a -E ' : 0x[0-9a-f]{8} = 0x[0-9a-f]{8}$' |
		sed -E 's/.* : (0x[0-9a-f]{8}) = (0x[0-9a-f]{8})$/\1 \2/' | grep -E '^0x1(08|58|04|5c)' > "$T/rel.txt"
	grep -E '^	\{ 0x[0-9a-f]{8}, "[^"]*", 0x[0-9a-f]+, true' "$SIM/sim.c" | grep -v '/\* 052-2 \*/' |
		sed -E 's/^	\{ (0x[0-9a-f]{8}), "[^"]*", (0x[0-9a-f]+), true.*/\1 \2/' |
		while read -r a v; do printf '%s 0x%08x\n' "$a" "$v"; done > "$T/banc.txt"
	manque=$(while read -r a v; do grep -qx "$a $v" "$T/rel.txt" || echo "$a $v"; done < "$T/banc.txt")
	egal "V1 valeurs de départ du banc = relevé brut ($(wc -l < "$T/banc.txt") registres)" "" "$manque"
else
	echo "   (relevé brut absent : V sauté)"
fi
# V2 : les EINT de gpa2, relevés à la séance 052-2 (releve-bt-complement)
if [ -r "$RELEVE2" ]; then
	tr -d '\r' < "$RELEVE2" | grep -a -E '^gpa2 EINT_[A-Z]+ : 0x[0-9a-f]{8} = 0x[0-9a-f]{8}$' |
		sed -E 's/.* : (0x[0-9a-f]{8}) = (0x[0-9a-f]{8})$/\1 \2/' | sort -u > "$T/rel2.txt"
	grep '/\* 052-2 \*/' "$SIM/sim.c" |
		sed -E 's/^	\{ (0x[0-9a-f]{8}), "[^"]*", (0x[0-9a-f]+), true.*/\1 \2/' |
		while read -r a v; do printf '%s 0x%08x\n' "$a" "$v"; done | sort > "$T/banc2.txt"
	egal "V2 EINT de gpa2 du banc = relevé 052-2 ($(wc -l < "$T/banc2.txt") registres)" "$(cat "$T/rel2.txt")" "$(cat "$T/banc2.txt")"
else
	echo "   (relevé 052-2 absent : V2 sauté)"
fi
echo "BILAN : $ok OK, $ko KO"
[ "$ko" = 0 ]

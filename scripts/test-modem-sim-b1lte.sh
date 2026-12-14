#!/bin/bash
# Contrôle rapide du module zrn-modem-b1lte (marche M1 de docs/etudes/etude-modem.md,
# 2026-12-06), sans compilation ni root, en quelques secondes : les sources
# assemblées comme le fait scripts/build-modem-b1lte.sh (git archive de
# beyondx b05e159, correctifs de kernel/beyond1lte/modem/patches).
#
#   scripts/test-modem-sim-b1lte.sh
#
#   a  les correctifs s'appliquent sans reste
#   b  Kbuild : aucun objet du S5100 (pcie, s5100, spi_boot), zrn_sim.o présent
#   c  sim : 1 par défaut, 0444 (ne se change qu'au chargement)
#   d  aucune écriture matérielle hors de zrn_sim.c dans les sources compilées :
#      writel, __raw_writel, iowrite32, arm_smccc_smc ; seules exceptions
#      admises : AP2CP_CFG en mode réel (branche sim=0, annoncée par
#      « zrn-modem: hw: AP2CP_CFG »), magic/access et têtes/queues des
#      anneaux de la mémoire partagée (DRAM réservée au CP, pas un registre :
#      link_device_memory.h, include/circ_queue.h)
#   e  exynos_smc et mcu_ipc_writel passent par zrn_sim.c ; les attentes du
#      PMU ne sont pas faites en simulation
#   i  pktproc (correctif 0004, 2026-12-13) : 6 écritures dans modem_spare
#      seulement, constantes de Samsung, zéro-copie à +0x1100000, 0x5f00000,
#      en-tête avant PIF_INIT_DONE, lecture dans la boucle NAPI
#   f  overlay : ni gpios, ni pinctrl, ni mif2_pdata, ni s5100 ; régénéré
#      depuis releves/06-live.dts (s'il est là ; LIVE_DTS pour en lire un
#      autre, en lecture seule, par exemple celui du dépôt principal) :
#      identique au dépôt
#   g  sys_rev (correctif 0002, 2026-12-06) : paramètre -1 par défaut, 0444,
#      plus de 0x99 ; sans lui, s5000ap_on s'arrête avant toute écriture
#
# Variables : BX (~/src/omonullos-beyondx), DTC (dtc du noyau, pour f),
# LIVE_DTS (défaut releves/06-live.dts de ce dépôt, pour f).
set -u
cd "$(dirname "$0")/.."
SRC=$PWD
M=$SRC/kernel/beyond1lte/modem
BX=${BX:-$HOME/src/omonullos-beyondx}
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-msim.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
FAIL=0 NOK=0 NKO=0
ok() { NOK=$((NOK + 1)); echo "  ok  $*"; }
ko() { NKO=$((NKO + 1)); echo "  KO  $*"; FAIL=1; }

git -C "$BX" archive b05e159 modem/beyondx | tar -x -C "$T" || { echo "beyondx b05e159 absent ($BX)" >&2; exit 2; }
S=$T/modem/beyondx
a=0
for p in "$M"/patches/*.patch; do
	patch -p1 -d "$S" --batch --forward --no-backup-if-mismatch -s < "$p" > "$T/patch.log" 2>&1 || { a=1; ko "a $(basename "$p") : $(head -3 "$T/patch.log")"; }
done
[ -z "$(find "$S" -name '*.rej' -o -name '*.orig')" ] || { a=1; ko "a restes de patch"; }
[ $a = 0 ] && ok "a correctifs appliques ($(ls "$M"/patches/*.patch | wc -l))"
cp "$M/Kbuild" "$M/zrn_sim.c" "$M/zrn_sim.h" "$M/zrn_pktproc.c" "$M/zrn_pktproc.h" "$S/"

# b
OBJS=$(sed -e ':a' -e '/\\$/N; s/\\\n//; ta' "$S/Kbuild" | sed -n 's/^zrn-modem-b1lte-y := //p')
if grep -qiE 'pcie|s5100|spi_boot' <<<"$OBJS"; then ko "b objet du S5100 dans Kbuild"; else
	grep -qw zrn_sim.o <<<"$OBJS" && ok "b Kbuild : $(wc -w <<<"$OBJS") objets, ni pcie ni s5100 ni spi_boot, zrn_sim.o" || ko "b zrn_sim.o absent"; fi

# c
grep -qx 'bool zrn_sim = true;' "$S/zrn_sim.c" && grep -qx 'module_param_named(sim, zrn_sim, bool, 0444);' "$S/zrn_sim.c" &&
	ok "c sim=1 par defaut, 0444" || ko "c sim"

# d
srcs=$(for o in $OBJS; do echo "$S/${o%.o}.c"; done | grep -v '/zrn_sim.c$' | grep -v '/zrn_overlay_blob.c$')
hdrs=$(ls "$S"/*.h "$S"/include/*.h "$S"/linux/*.h | grep -v '/zrn_sim.h$')
grep -nE '\b(writel|writel_relaxed|__raw_writel|iowrite32|writeb|writew|arm_smccc_smc|__arm_smccc_smc|regmap_write)[[:space:]]*\(' $srcs $hdrs |
	sed "s#^$S/##" > "$T/ecritures"
# exceptions admises, une par une
grep -vE '^modem_ctrl_s5000ap\.c:[0-9]+:[[:space:]]+__raw_writel\(1, mc->ap2cp_cfg_ioaddr\);$' "$T/ecritures" |
	grep -vE '^link_device_memory\.h:[0-9]+:[[:space:]]+iowrite32\(val, mld->(magic|access)\);$' |
	grep -vE '^include/circ_queue\.h:[0-9]+:[[:space:]]+iowrite32\((in, q->head|out, q->tail)\);$' |
	# pktproc (correctif 0004, 2026-12-13) : l'en-tête et rear_ptr, dans
	# modem_spare (DRAM réservée au CP, pas un registre) ; rien d'autre
	grep -vE '^zrn_pktproc\.c:[0-9]+:[[:space:]]+writel\((ZRN_PP_CP_BASE \| ZRN_PP_(DESC|DATA)_OFF|ZRN_PP_NUM|0|rear), pp \+ GD_(DESC_BASE|NUM|DATA_BASE|FORE|REAR)\);$' > "$T/reste"
n_pp=$(grep -c '^zrn_pktproc\.c:' "$T/ecritures")
# i  pktproc : constantes de Samsung (k9820 link_rx_pktproc.h l.20-25) et du
#    relevé (06-live.dts : ipc 0x500000), branchements du correctif 0004
H=$S/zrn_pktproc.h
if [ "$n_pp" = 6 ] && grep -q 'ZRN_PP_CP_BASE[[:space:]]*0x50000000u' "$H" && grep -q 'ZRN_PP_DESC_OFF[[:space:]]*0x100u' "$H" &&
	grep -q 'ZRN_PP_NUM[[:space:]]*8192u' "$H" && grep -q 'ZRN_PP_DATA_OFF[[:space:]]*0x100000u' "$H" &&
	grep -q 'ZRN_PP_MAX_LEN[[:space:]]*2048u' "$H" && grep -q 'ZRN_ZMB_OFF[[:space:]]*0x1100000u' "$H" &&
	grep -q 'ZRN_ZMB_SIZE[[:space:]]*0x500000u' "$H" && grep -q 'ZRN_PP_SHMEM_EXTRA[[:space:]]*0x1100000u' "$H" &&
	[ $((0x500000 + 0x4900000 + 0x1100000)) = $((0x5f00000)) ] &&
	grep -q 'sl->shmem_size = shmem_size + 0x4900000 + ZRN_PP_SHMEM_EXTRA;' "$S/link_device_memory_sbd.c" &&
	grep -q 'pdata.v_zmb = shm_get_databuf_region() + ZRN_ZMB_OFF;' "$S/shm_ipc.c" &&
	grep -q 'return ZRN_ZMB_SIZE;' "$S/shm_ipc.c" &&
	[ "$(sed -n '/^static void cmd_init_start_handler(/,/^}/p' "$S/link_device_shmem.c" | grep -n -E 'zrn_pktproc_setup\(\);|init_sbd_link\(|CMD_PIF_INIT_DONE' | cut -d: -f2 | tr -d '\t' | cut -c1-12 | tr '\n' ' ')" = 'zrn_pktproc_ err = init_s send_ipc_irq ' ] &&
	sed -n '/^static int mld_rx_int_poll(/,/^}/p' "$S/link_device_shmem.c" | grep -q 'ps_rcvd = zrn_pktproc_rx(mld, budget, pass_skb_to_net);'; then
	ok "i pktproc : 6 ecritures (en-tete, rear), constantes, zero-copie a +0x1100000, 0x5f00000, en-tete avant PIF_INIT_DONE, lecture NAPI"
else ko "i pktproc : $n_pp ecritures, constantes ou branchements absents"; fi

n_ap=$(grep -c 'ap2cp_cfg_ioaddr' "$T/ecritures")
n_hw=$(grep -B1 -E '^[[:space:]]+__raw_writel\(1, mc->ap2cp_cfg_ioaddr\);$' "$S/modem_ctrl_s5000ap.c" | grep -c 'zrn-modem: hw: AP2CP_CFG')
n_sim=$(grep -c 'if (mc->ap2cp_cfg_ioaddr && zrn_sim) {' "$S/modem_ctrl_s5000ap.c")
if [ -s "$T/reste" ]; then ko "d ecriture directe : $(head -3 "$T/reste" | tr '\n' ' ')"
elif [ "$n_ap" = 2 ] && [ "$n_hw" = 2 ] && [ "$n_sim" = 2 ]; then
	ok "d aucune ecriture directe hors zrn_sim.c ($(wc -l < "$T/ecritures") admises : AP2CP_CFG en mode reel x2, memoire partagee)"
else ko "d AP2CP_CFG : $n_ap ecritures, $n_hw annoncees, $n_sim gardees par zrn_sim"; fi

# e
grep -A3 'static inline int exynos_smc' "$S/zrn_compat.h" | grep -q 'return zrn_hw_smc(cmd, arg1, arg2, arg3);' &&
	grep -A5 'static inline void mcu_ipc_writel' "$S/mcu_ipc.h" | grep -q 'zrn_hw_writel(val, mcu_dat\[id\].ioaddr + reg, ZRN_PHYS_MAILBOX + reg,' &&
	grep -A3 'case OP_WAIT: {' "$S/zrn_cp_pmu.c" | grep -q 'if (zrn_sim) {' &&
	grep -q 'zrn_hw_writel((readl(reg) & ~s->mask) | s->value, reg,' "$S/zrn_cp_pmu.c" &&
	ok "e smc, mailbox, PMU (ecritures et attentes) par zrn_sim.c" || ko "e chemin de simulation incomplet"

# f
D=$M/zrn-modem-overlay-b1lte.dts
if grep -qE '^[[:space:]]*(gpios|pinctrl-[0-9]+|pinctrl-names|phandle|linux,phandle)[[:space:]]*=|mif2_pdata|s5100' "$D"; then
	ko "f overlay : gpios, pinctrl, phandle, mif2 ou s5100"
else ok "f overlay sans gpios, pinctrl, phandle, mif2_pdata ni s5100"; fi
LIVE=${LIVE_DTS:-$SRC/releves/06-live.dts}
if [ -f "$LIVE" ]; then
	python3 -I "$M/mkoverlay-b1lte.py" "$LIVE" "$T/ov.dts" && cmp -s "$T/ov.dts" "$D" &&
		ok "f overlay regenere depuis releves/06-live.dts : identique" || ko "f overlay regenere different du depot"
	DTC=${DTC:-$HOME/src/b1-build/linux-7.3.7/out-b1/scripts/dtc/dtc}
	if [ -x "$DTC" ]; then "$DTC" -q -I dts -O dtb -o "$T/ov.dtbo" "$D" && ok "f overlay compile ($(stat -c %s "$T/ov.dtbo") octets)" || ko "f dtc"; fi
else
	echo "  --  f $LIVE absent : regeneration non verifiee"
fi

# g (0002, 2026-12-06) : la révision donnée au CP est le paramètre sys_rev,
# -1 par défaut, 0444 ; plus de 0x99 fixé (celui du S10 5G) ; sans sys_rev,
# s5000ap_on s'arrête avant receive_first_ipc, donc avant toute écriture
C=$S/modem_ctrl_s5000ap.c
on=$(sed -n '/^static int s5000ap_on(/,/^}/p' "$C")
garde=$(awk '/zrn_sys_rev < 0 \|\| zrn_sys_rev > 0xff/ { g = NR } /receive_first_ipc = 0;/ { r = NR } END { print (g && r && g < r) ? 1 : 0 }' <<<"$on")
if grep -qx 'static int zrn_sys_rev = -1;' "$C" &&
	grep -qx 'module_param_named(sys_rev, zrn_sys_rev, int, 0444);' "$C" &&
	! grep -q 'hw_rev = 0x99;' "$C" && [ "$garde" = 1 ] &&
	[ "$(sed -n '/^static int s5000ap_on(/,/receive_first_ipc = 0;/p' "$C" | grep -cE 'mbox_(set|update)|writel|exynos_cp_init|smc')" = 0 ]; then
	ok "g sys_rev : -1 par defaut, 0444, plus de 0x99 ; sans lui, s5000ap_on s'arrete avant toute ecriture"
else
	ko "g sys_rev (0002) : parametre, 0x99 ou garde de s5000ap_on"
fi

# h (0003, 2026-12-13) : mem_rx_work en WQ_PERCPU (Linux 7.3 avertit à l'insmod
# sans WQ_PERCPU ni WQ_UNBOUND ; WQ_PERCPU est ce que le noyau choisissait)
w=$(grep -n 'alloc_workqueue(' -A1 "$S/link_device_shmem.c" | grep -c '"mem_rx_work", WQ_HIGHPRI | WQ_CPU_INTENSIVE | WQ_PERCPU, 1);')
[ "$w" = 1 ] && ! grep -v '^[[:space:]]*/\?\*' "$S/link_device_shmem.c" | grep -q 'WQ_UNBOUND' &&
	ok "h mem_rx_work : WQ_PERCPU, pas WQ_UNBOUND" || ko "h mem_rx_work sans WQ_PERCPU"

# bilan pour scripts/tests-rapides.sh (dernière ligne, « == N OK, N KO »)
[ $FAIL = 0 ] && echo "TEST_MODEM_SIM_B1LTE_OK" || echo "TEST_MODEM_SIM_B1LTE_KO"
echo "== $NOK OK, $NKO KO (test-modem-sim-b1lte)"
[ $FAIL = 0 ]

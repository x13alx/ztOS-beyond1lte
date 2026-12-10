// SPDX-License-Identifier: GPL-2.0
/*
 * zrepos-b1lte: the C2 idle state (one core powered down) for the Galaxy S10
 * (beyond1lte, Exynos 9820), and nothing deeper: no CPD, no SICD, no
 * hotplug, no alarm (docs/etudes/etude-repos.md, "C2 seulement").
 *
 * Without it the cores only ever pause in WFI. The firmware powers a core
 * down on PSCI CPU_SUSPEND (0xC4000001, state 0x10000: releves/06-live.dts
 * l.7219, 7422), but the flexible PMU has to be told around it, as Samsung's
 * exynos-powermode / cal-if do: zrepos-seq.h holds those sequences, from
 * Samsung's tables. A powered-down core also stops its arch timer: the MCT's
 * global comparator 0 (GIC SPI 466, mct-map of 06-live.dts l.7609) becomes
 * the broadcast timer, served on cpu0, which therefore stays in WFI.
 *
 * Nothing new is written by default. With dry=1 (the default) the module:
 *   - only READS: the MCT clock gate (CMU_PERIS 0x1002202c, decoded as
 *     Samsung's ra_get_gate), then, only if the gate passes, the MCT
 *     (G_TCON, the counter's rate over 200 ms), and the PMU and BID
 *     registers C2 uses; each CPU's MPIDR and MIDR;
 *   - logs the writes core_off / core_on WOULD make for each core of cpus=,
 *     computed from the values just read ("sim" lines), without writing;
 *   - registers, for the CPUs of cpus=, a cpuidle driver whose two states
 *     are both WFI: "WFI" and "C2-sim", with the C2 latencies. The governor
 *     then picks C2-sim where it would pick C2: its usage and time say how
 *     much C2 there would be, with nothing powered down. rmmod works.
 * dry=0 (rule 11: only with x13alx's agreement) needs suspend_enter= and
 * resume= (cpu_suspend and cpu_resume from /proc/kallsyms), registers the
 * broadcast timer and the real C2 state. It refuses to load if the gate is
 * closed, if the MCT is not counting already (it never starts it), if its
 * rate is not 26 MHz +-1, or if a CPU of cpus= is not the PMU core of the
 * same number. Once the MCT is the broadcast timer the module cannot be
 * removed: going back means a reboot.
 *
 *   insmod zrepos-b1lte.ko cpus=0x04                (dry, core 2)
 *   insmod zrepos-b1lte.ko dry=0 cpus=0x04 \
 *     suspend_enter=0x$(awk '$3=="cpu_suspend"{print $1}' /proc/kallsyms) \
 *     resume=0x$(awk '$3=="cpu_resume"{print $1}' /proc/kallsyms)
 *
 * cpus: CPUs 1 to 7 only (cpu0 carries the broadcast). Latencies from
 * 06-live.dts l.7213-7246 as upstream's dt_idle_states.c reads them:
 * exit_latency = entry + exit (little 70 + 160, mid 150 + 190, big
 * 235 + 220 us), target_residency = min-residency (2000, 2500, 3500 us).
 *
 * Written for ztOS beyond1lte by x13alx, with Claude (Anthropic),
 * 2026-12-06 (branch repos-051), from beyondx's
 * power/idle/beyondx/zrn-idle-bx.c (omonullos-beyondx b05e159, GPL-2.0):
 * the finisher, the MCT broadcast and the per-cluster drivers are its own,
 * reduced to C2; the dry mode, the register whitelist and the load-time
 * checks are new.
 */
#include <linux/arm-smccc.h>
#include <linux/clockchips.h>
#include <linux/cpu.h>
#include <linux/cpu_pm.h>
#include <linux/cpuidle.h>
#include <linux/interrupt.h>
#include <linux/io.h>
#include <linux/iopoll.h>
#include <linux/irq.h>
#include <linux/irqdomain.h>
#include <linux/ktime.h>
#include <linux/math64.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/slab.h>
#include <linux/smp.h>
#include <linux/spinlock.h>
#include <asm/cputype.h>
#include <asm/memory.h>

static bool dry = true;
module_param(dry, bool, 0444);
MODULE_PARM_DESC(dry, "1 (default): read and log only, both states are WFI; 0: real C2");
static unsigned int cpus = 0x04;
module_param(cpus, uint, 0444);
MODULE_PARM_DESC(cpus, "mask of the CPUs given C2, cpu0 excluded (default 0x04: core 2)");
static unsigned long suspend_fn, resume_fn;
module_param_named(suspend_enter, suspend_fn, ulong, 0444);
MODULE_PARM_DESC(suspend_enter, "address of cpu_suspend (from /proc/kallsyms), dry=0 only");
module_param_named(resume, resume_fn, ulong, 0444);
MODULE_PARM_DESC(resume, "address of cpu_resume (from /proc/kallsyms), dry=0 only");

/* counters, read in /sys/module/zrepos_b1lte/parameters */
static unsigned long c2_returned, bid_lost, bid_lost_bits, mct_late_events, mct_ecrit_mal, refus;
static int c2_last_ret;
static unsigned long mct_hz;
module_param(c2_returned, ulong, 0444);
module_param(c2_last_ret, int, 0444);
module_param(bid_lost, ulong, 0444);
module_param(bid_lost_bits, ulong, 0444);
module_param(mct_late_events, ulong, 0444);
module_param(mct_ecrit_mal, ulong, 0444);
module_param(refus, ulong, 0444);
module_param(mct_hz, ulong, 0444);

static void __iomem *pmu, *bid, *mct;

/* ---- register access for zrepos-seq.h ---- */

static void __iomem *zr_base(int b)
{
	return b == 0 ? pmu : b == 1 ? bid : mct;
}

static const char *const zr_nom[3] = { "PMU", "BID", "MCT" };
static const unsigned long zr_phys[3] = { 0x15860000UL, 0x15870000UL, 0x10040000UL };

/* dry=1: what the simulated writes left, so that the next read sees it */
static struct { int b; u32 off, v; } ombre[32];
static unsigned int n_ombre;

#include "zrepos-seq.h"

static u32 zr_rd(enum zr_blk b, u32 off)
{
	unsigned int i;

	if (dry)
		for (i = 0; i < n_ombre; i++)
			if (ombre[i].b == b && ombre[i].off == off)
				return ombre[i].v;
	return readl_relaxed(zr_base(b) + off);
}

static void zr_wr(enum zr_blk b, u32 off, u32 v)
{
	unsigned int i;

	if (!zr_ecriture_permise(b, off)) {
		refus++;
		pr_err_ratelimited("zrepos: write to %s+0x%03x refused (not in the list)\n", zr_nom[b], off);
		return;
	}
	if (!dry) {
		writel_relaxed(v, zr_base(b) + off);
		return;
	}
	pr_info("zrepos: sim %s 0x%08lx : 0x%08x -> 0x%08x\n", zr_nom[b], zr_phys[b] + off,
		zr_rd(b, off), v);
	for (i = 0; i < n_ombre; i++)
		if (ombre[i].b == b && ombre[i].off == off)
			break;
	if (i == ARRAY_SIZE(ombre))
		return;
	ombre[i].b = b;
	ombre[i].off = off;
	ombre[i].v = v;
	if (i == n_ombre)
		n_ombre++;
}

static int zr_attend(enum zr_blk b, u32 off, u32 bit)
{
	u32 s;

	if (dry)
		return 0;
	return readl_poll_timeout_atomic(zr_base(b) + off, s, s & bit, 1, 100);
}

/* ---- C2 ---- */

static int (*cpu_suspend_p)(unsigned long arg, int (*fn)(unsigned long));
static unsigned long cpu_resume_pa;
static DEFINE_RAW_SPINLOCK(zr_verrou);
static u32 c2_bas;	/* cores down in C2 now (zr_verrou) */

#define PSCI_C2_ETAT		0x10000		/* 06-live.dts l.7219 */
#define PSCI_CPU_SUSPEND	0xC4000001	/* 06-live.dts l.7422 */

/*
 * Not psci_cpu_suspend_enter(): it reads bit 30 of the state to tell
 * retention from power-down; 0x10000 has it clear, so it would pass entry
 * point 0 and a core would resume through no frame (BX, seen on the S9).
 * cpu_suspend() saves the frame; this hands the firmware cpu_resume's
 * physical address. It must not touch the stack.
 */
static int zr_finisseur(unsigned long etat)
{
	struct arm_smccc_res res;

	arm_smccc_smc(PSCI_CPU_SUSPEND, etat, cpu_resume_pa, 0, 0, 0, 0, 0, &res);
	return (int)res.a0;
}

static int zr_entre_wfi(struct cpuidle_device *dev, struct cpuidle_driver *drv, int idx)
{
	dsb(sy);
	wfi();
	return idx;
}

static int zr_entre_c2(struct cpuidle_device *dev, struct cpuidle_driver *drv, int idx)
{
	unsigned int c = zr_core(read_cpuid_mpidr(), MIDR_IMPLEMENTOR(read_cpuid_id()));
	u32 perdus;
	int ret;

	/* checked at load for every CPU of cpus=; never powers the wrong core down */
	if (WARN_ON_ONCE(c != dev->cpu || c > 7)) {
		ct_cpuidle_enter();
		dsb(sy);
		wfi();
		ct_cpuidle_exit();
		return idx;
	}
	if (cpu_pm_enter())
		return -EBUSY;
	raw_spin_lock(&zr_verrou);
	perdus = zr_coeur_eteint(c, c2_bas);
	c2_bas |= ZR_BIT(c);
	if (perdus) {
		bid_lost++;
		bid_lost_bits |= perdus;
	}
	raw_spin_unlock(&zr_verrou);
	wmb();
	ret = cpu_suspend_p(PSCI_C2_ETAT, zr_finisseur);
	if (ret) {
		c2_returned++;
		c2_last_ret = ret;
	}
	raw_spin_lock(&zr_verrou);
	c2_bas &= ~ZR_BIT(c);
	perdus = zr_coeur_allume(c, c2_bas);
	if (perdus) {
		bid_lost++;
		bid_lost_bits |= perdus;
	}
	raw_spin_unlock(&zr_verrou);
	cpu_pm_exit();
	return ret ? -EBUSY : idx;
}

static struct cpuidle_driver pilotes[3] = {
	{
		.name = "zrepos_little",
		.states = {
			{ .name = "WFI", .desc = "wait for interrupt", .enter = zr_entre_wfi,
			  .exit_latency = 1, .target_residency = 1 },
			{ .name = "C2", .desc = "core power down", .enter = zr_entre_c2,
			  .exit_latency = 70 + 160, .target_residency = 2000 },
		},
		.state_count = 2,
	},
	{
		.name = "zrepos_mid",
		.states = {
			{ .name = "WFI", .desc = "wait for interrupt", .enter = zr_entre_wfi,
			  .exit_latency = 1, .target_residency = 1 },
			{ .name = "C2", .desc = "core power down", .enter = zr_entre_c2,
			  .exit_latency = 150 + 190, .target_residency = 2500 },
		},
		.state_count = 2,
	},
	{
		.name = "zrepos_big",
		.states = {
			{ .name = "WFI", .desc = "wait for interrupt", .enter = zr_entre_wfi,
			  .exit_latency = 1, .target_residency = 1 },
			{ .name = "C2", .desc = "core power down", .enter = zr_entre_c2,
			  .exit_latency = 235 + 220, .target_residency = 3500 },
		},
		.state_count = 2,
	},
};
static bool inscrit[3];

/* ---- MCT broadcast (dry=0 only) ---- */

static DEFINE_RAW_SPINLOCK(mct_verrou);
static struct clock_event_device zr_bc;
static bool zr_bc_vivant;

static int zr_bc_suivant(unsigned long cycles, struct clock_event_device *evt)
{
	unsigned long flags;
	unsigned int mal = 0;
	int ret;

	raw_spin_lock_irqsave(&mct_verrou, flags);
	ret = zr_mct_arme(cycles, &mal);
	if (ret)
		mct_late_events++;
	mct_ecrit_mal += mal;
	raw_spin_unlock_irqrestore(&mct_verrou, flags);
	return ret;
}

static int zr_bc_arret(struct clock_event_device *evt)
{
	unsigned long flags;

	raw_spin_lock_irqsave(&mct_verrou, flags);
	if (zr_bc_vivant)
		mct_ecrit_mal += !!zr_mct_arret();
	raw_spin_unlock_irqrestore(&mct_verrou, flags);
	return 0;
}

static irqreturn_t zr_bc_irq(int irq, void *d)
{
	struct clock_event_device *evt = d;

	if (!(readl_relaxed(mct + ZR_MCT_G_INT_CSTAT) & 1))
		return IRQ_NONE;
	zr_wr(ZR_MCT, ZR_MCT_G_INT_CSTAT, 1);
	evt->event_handler(evt);
	return IRQ_HANDLED;
}

static int zr_diffusion(void)
{
	struct irq_fwspec spec = { };
	struct device_node *gic;
	int virq, ret;

	gic = of_find_compatible_node(NULL, NULL, "arm,gic-400");
	if (!gic)
		return -ENODEV;
	spec.fwnode = of_fwnode_handle(gic);
	spec.param_count = 3;
	spec.param[0] = 0;		/* GIC_SPI */
	spec.param[1] = 466;		/* MCT G0, mct-map 0x1d2 */
	spec.param[2] = IRQ_TYPE_LEVEL_HIGH;
	of_node_put(gic);
	virq = irq_create_fwspec_mapping(&spec);
	if (virq <= 0)
		return -ENOENT;
	zr_bc = (struct clock_event_device){
		.name = "zrepos-mct-g0",
		.features = CLOCK_EVT_FEAT_ONESHOT,
		.rating = 300,		/* above bc_hrtimer, below the arch timers */
		.irq = virq,
		.set_next_event = zr_bc_suivant,
		.set_state_shutdown = zr_bc_arret,
		.set_state_oneshot = zr_bc_arret,
		.set_state_oneshot_stopped = zr_bc_arret,
		.tick_resume = zr_bc_arret,
		.cpumask = cpumask_of(0),
		.owner = THIS_MODULE,
	};
	ret = request_irq(virq, zr_bc_irq, IRQF_TIMER | IRQF_IRQPOLL, "zrepos-mct-g0", &zr_bc);
	if (ret) {
		irq_dispose_mapping(virq);
		return ret;
	}
	zr_bc_vivant = true;
	/* 200 us at least between now and the event (docs/etudes/etude-repos.md) */
	clockevents_config_and_register(&zr_bc, mct_hz, DIV_ROUND_UP(mct_hz, 5000), UINT_MAX);
	return 0;
}

/* ---- load-time reads ---- */

static unsigned long zr_mesure_hz(void)
{
	ktime_t t0 = ktime_get();
	u64 a = zr_mct_compte(), b, ns;

	while (ktime_to_ns(ktime_sub(ktime_get(), t0)) < 200 * NSEC_PER_MSEC)
		cpu_relax();
	ns = ktime_to_ns(ktime_sub(ktime_get(), t0));
	b = zr_mct_compte();
	return ns ? (unsigned long)div64_u64((b - a) * NSEC_PER_SEC, ns) : 0;
}

/*
 * CLK_CON_GAT_GOUT_BLK_PERIS_UID_MCT_IPCLKPORT_PCLK, CMU_PERIS + 0x202c
 * (Samsung cmucal-sfr.c l.1802; bits l.7729-7731): MANUAL bit 20, CG_VAL
 * bit 21, ENABLE_AUTOMATIC_CLKGATING bit 28. Passes as ra_get_gate says
 * (ra.c l.441-455): MANUAL ? CG_VAL : !AUTO.
 */
static bool zr_porte(u32 *val)
{
	void __iomem *p = ioremap(0x10022000UL, 0x1000);
	u32 v;

	if (!p)
		return false;
	v = readl_relaxed(p + 0x2c);
	iounmap(p);
	*val = v;
	return (v & ZR_BIT(20)) ? !!(v & ZR_BIT(21)) : !(v & ZR_BIT(28));
}

static void zr_id_cpu(void *arg)
{
	u64 *r = arg;

	r[0] = read_cpuid_mpidr();
	r[1] = read_cpuid_id();
}

/* each CPU of cpus= must be the PMU core of the same number */
static int zr_controle_coeurs(void)
{
	unsigned int cpu, c;
	u64 r[2];
	int faux = 0;

	for_each_possible_cpu(cpu) {
		if (!(cpus & ZR_BIT(cpu)))
			continue;
		if (!cpu_online(cpu) || smp_call_function_single(cpu, zr_id_cpu, r, 1)) {
			pr_err("zrepos: cpu%u offline: no C2 for it\n", cpu);
			faux++;
			continue;
		}
		c = zr_core(r[0], MIDR_IMPLEMENTOR(r[1]));
		pr_info("zrepos: cpu%u MPIDR 0x%llx MIDR 0x%llx -> PMU core %u%s\n", cpu, r[0], r[1], c,
			c == cpu ? "" : " : NOT THE SAME");
		if (c != cpu)
			faux++;
	}
	return faux ? -EINVAL : 0;
}

static void zr_lectures(void)
{
	unsigned int c;

	for (c = 0; c < 8; c++)
		pr_info("zrepos: core %u : INFORM 0x%x INT_EN 0x%08x STATUS 0x%08x\n", c,
			readl_relaxed(pmu + ZR_INFORM(c)), readl_relaxed(pmu + zr_int_en[c]),
			readl_relaxed(pmu + zr_status[c]));
	pr_info("zrepos: BID GRP1_PEND 0x%08x GRP2_ENABLE 0x%08x GRP2_PEND 0x%08x\n",
		readl_relaxed(bid + ZR_GRP1_PEND), readl_relaxed(bid + ZR_GRP2_ENABLE),
		readl_relaxed(bid + ZR_GRP2_PEND));
}

/* dry=1: the writes C2 would make for each core of cpus=, from the values read */
static void zr_simule(void)
{
	unsigned int c;
	u32 bas = 0;

	for (c = 1; c < 8; c++) {
		if (!(cpus & ZR_BIT(c)))
			continue;
		pr_info("zrepos: sim core %u : core_off (others down: 0x%02x)\n", c, bas);
		zr_coeur_eteint(c, bas);
		pr_info("zrepos: sim core %u : core_on\n", c);
		zr_coeur_allume(c, bas);
	}
	n_ombre = 0;
}

static void zr_sortie(void)
{
	int i;

	for (i = 0; i < 3; i++) {
		if (inscrit[i])
			cpuidle_unregister(&pilotes[i]);
		kfree(pilotes[i].cpumask);
		pilotes[i].cpumask = NULL;
	}
	if (mct)
		iounmap(mct);
	if (bid)
		iounmap(bid);
	if (pmu)
		iounmap(pmu);
}

static int __init zr_init(void)
{
	bool porte;
	u32 gate = 0, tcon = 0;
	int i, ret = 0;

	if (!cpus || (cpus & ~0xfeU)) {
		pr_err("zrepos: cpus=0x%x refused: CPUs 1 to 7 only (cpu0 carries the broadcast)\n", cpus);
		return -EINVAL;
	}
	if (!dry && (!suspend_fn || !resume_fn)) {
		pr_err("zrepos: dry=0 needs suspend_enter= and resume= (from /proc/kallsyms)\n");
		return -EINVAL;
	}
	pr_info("zrepos: %s, cpus=0x%02x\n", dry ? "dry=1: reads and simulation only" : "dry=0: C2", cpus);

	porte = zr_porte(&gate);
	pr_info("zrepos: MCT gate 0x1002202c = 0x%08x : %s\n", gate, porte ? "open" : "CLOSED");
	pmu = ioremap(ZR_PMU_PHYS, ZR_PMU_TAILLE);
	bid = ioremap(ZR_BID_PHYS, ZR_BID_TAILLE);
	if (porte)
		mct = ioremap(ZR_MCT_PHYS, ZR_MCT_TAILLE);
	if (!pmu || !bid || (porte && !mct)) {
		ret = -ENOMEM;
		goto err;
	}
	if (mct) {
		tcon = readl_relaxed(mct + ZR_MCT_G_TCON);
		mct_hz = (tcon & ZR_TCON_START) ? zr_mesure_hz() : 0;
		pr_info("zrepos: MCT G_TCON 0x%08x (%s), %lu Hz\n", tcon,
			(tcon & ZR_TCON_START) ? "counting" : "NOT COUNTING", mct_hz);
	}
	zr_lectures();
	ret = zr_controle_coeurs();
	if (ret && !dry)
		goto err;

	if (dry) {
		zr_simule();
		ret = 0;
	} else {
		if (!porte || !(tcon & ZR_TCON_START) || mct_hz < 25000000 || mct_hz > 27000000) {
			pr_err("zrepos: MCT gate closed, counter stopped or not 26 MHz: no C2\n");
			ret = -ENODEV;
			goto err;
		}
		cpu_suspend_p = (void *)suspend_fn;
		cpu_resume_pa = resume_fn >= 0xffff000000000000UL ? __pa_symbol(resume_fn) : resume_fn;
		pr_info("zrepos: cpu_suspend %px, cpu_resume %px (PA 0x%lx)\n", cpu_suspend_p,
			(void *)resume_fn, cpu_resume_pa);
		ret = zr_diffusion();
		if (ret) {
			pr_err("zrepos: no broadcast timer (%d): no C2\n", ret);
			goto err;
		}
		pr_info("zrepos: MCT G0 is the broadcast timer\n");
	}

	for (i = 0; i < 3; i++) {
		struct cpuidle_state *s = &pilotes[i].states[1];
		struct cpumask *m = kzalloc(cpumask_size(), GFP_KERNEL);
		unsigned int cpu;

		if (!m) {
			ret = -ENOMEM;
			break;
		}
		pilotes[i].cpumask = m;
		/* CPUs 0-3 little, 4-5 mid (A75), 6-7 big (M4), as the DT lists them */
		for_each_possible_cpu(cpu)
			if ((cpu < 4 ? 0 : cpu < 6 ? 1 : 2) == i && (cpus & ZR_BIT(cpu)))
				cpumask_set_cpu(cpu, m);
		if (cpumask_empty(m))
			continue;
		if (dry) {
			s->enter = zr_entre_wfi;
			strscpy(s->name, "C2-sim", CPUIDLE_NAME_LEN);
			strscpy(s->desc, "WFI where C2 would be (dry=1)", CPUIDLE_DESC_LEN);
		} else {
			/* cpu_suspend() owns the context-tracking transition */
			s->flags = CPUIDLE_FLAG_TIMER_STOP | CPUIDLE_FLAG_RCU_IDLE;
		}
		ret = cpuidle_register(&pilotes[i], NULL);
		if (ret) {
			pr_err("zrepos: %s: %d\n", pilotes[i].name, ret);
			break;
		}
		inscrit[i] = true;
		pr_info("zrepos: %s on CPUs %*pbl\n", pilotes[i].name, cpumask_pr_args(m));
	}
	if (!ret)
		return 0;
	if (zr_bc_vivant) {
		/*
		 * The broadcast device is installed and cannot be taken back:
		 * failing the load would free code it still runs. Stay loaded,
		 * without any C2 state (WFI everywhere, as without the module).
		 */
		for (i = 0; i < 3; i++)
			if (inscrit[i]) {
				cpuidle_unregister(&pilotes[i]);
				inscrit[i] = false;
			}
		pr_err("zrepos: no C2 (%d); the module stays, pinned by the MCT\n", ret);
		return 0;
	}
err:
	/* a registered broadcast device cannot go; pinned by its owner then */
	zr_sortie();
	return ret;
}

static void __exit zr_exit(void)
{
	zr_sortie();
}

module_init(zr_init);
module_exit(zr_exit);
MODULE_DESCRIPTION("Exynos 9820 C2 idle state (core power down) with the flexible PMU's hints; dry=1 by default");
MODULE_LICENSE("GPL");

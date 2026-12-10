// SPDX-License-Identifier: GPL-2.0
/*
 * zrn-modem-b1lte : mode simulation (voir zrn_sim.h). Écrit pour ztOS
 * beyond1lte (Galaxy S10), 2026-12-06, marche M1 de docs/etudes/etude-modem.md.
 *
 * Paramètre : sim (booléen, 0444, défaut 1). Il ne se change qu'au
 * chargement (insmod zrn-modem-b1lte.ko sim=0), jamais après : un module
 * chargé en simulation reste en simulation jusqu'au redémarrage.
 *
 * Journal : une ligne par écriture, numérotée,
 *   zrn-modem: sim #N: <quoi> 0x<adresse> <- 0x<valeur> (not written)
 *   zrn-modem: sim #N: smc 0x<cmd> 0x<a1> 0x<a2> 0x<a3> (not called)
 * et, avec sim=0, pour les écritures rares (PMU, AP2CP_CFG) et les SMC,
 *   zrn-modem: hw: <quoi> 0x<adresse> <- 0x<valeur>
 * Aucune donnée du CP n'est écrite ici (que des adresses et des valeurs
 * de registres) : rien d'identifiant (règle 3).
 */
#include <linux/arm-smccc.h>
#include <linux/atomic.h>
#include <linux/io.h>
#include <linux/module.h>
#include <linux/printk.h>
#include "zrn_sim.h"

bool zrn_sim = true;
module_param_named(sim, zrn_sim, bool, 0444);
MODULE_PARM_DESC(sim, "1 (default): log every PMU, mailbox, AP2CP_CFG write and every SMC instead of doing it");

static atomic_t zrn_sim_n = ATOMIC_INIT(0);

void zrn_hw_writel(u32 val, void __iomem *addr, unsigned long phys,
		   const char *what, bool rare)
{
	if (zrn_sim) {
		unsigned int n = atomic_inc_return(&zrn_sim_n);

		if (rare)
			pr_info("zrn-modem: sim #%u: %s 0x%08lx <- 0x%08x (not written)\n",
				n, what, phys, val);
		else
			pr_info_ratelimited("zrn-modem: sim #%u: %s 0x%08lx <- 0x%08x (not written)\n",
					    n, what, phys, val);
		return;
	}
	if (rare)
		pr_info("zrn-modem: hw: %s 0x%08lx <- 0x%08x\n", what, phys, val);
	writel(val, addr);
}

int zrn_hw_smc(unsigned long cmd, unsigned long a1, unsigned long a2,
	       unsigned long a3)
{
	struct arm_smccc_res res;

	if (zrn_sim) {
		pr_info("zrn-modem: sim #%u: smc 0x%lx 0x%lx 0x%lx 0x%lx (not called)\n",
			atomic_inc_return(&zrn_sim_n), cmd, a1, a2, a3);
		return 0;
	}
	pr_info("zrn-modem: hw: smc 0x%lx 0x%lx 0x%lx 0x%lx\n", cmd, a1, a2, a3);
	arm_smccc_smc(cmd, a1, a2, a3, 0, 0, 0, 0, &res);
	return (int)res.a0;
}

void zrn_sim_wait(const char *what, unsigned long phys, u32 mask, u32 want)
{
	pr_info("zrn-modem: sim #%u: wait %s 0x%08lx & 0x%08x == 0x%08x (not waited)\n",
		atomic_inc_return(&zrn_sim_n), what, phys, mask, want);
}

void zrn_sim_ap2cp_cfg(unsigned long phys, u32 val)
{
	pr_info("zrn-modem: sim #%u: AP2CP_CFG 0x%08lx <- 0x%08x (not written, not read)\n",
		atomic_inc_return(&zrn_sim_n), phys, val);
}

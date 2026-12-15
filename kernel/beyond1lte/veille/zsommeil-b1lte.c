// SPDX-License-Identifier: GPL-2.0
/*
 * zsommeil-b1lte : la veille profonde (« deep », SYS_SLEEP) du Galaxy S10
 * (beyond1lte, Exynos 9820). 0.6, ligne 11 (docs/versions/06-veille.md,
 * section 3.2, marches P1 à P4). Écrit pour ztOS beyond1lte par x13alx, avec
 * Claude (Anthropic), 2026-12-12. Séquence : zsommeil-seq.h.
 *
 * Modes (paramètre « mode », 0 par défaut) :
 *   0  refus : « deep » est offert mais toute demande échoue avant le gel
 *      des tâches (rien n'est lu ni écrit) ;
 *   1  le chemin seul : toutes les étapes du noyau, aucun registre ;
 *   2  à blanc : la PMU armée comme pour un sommeil, puis désarmée comme
 *      après un réveil précoce, sans appel au micrologiciel (écritures W6 à
 *      W11 de la section 5 : accord par écriture) ;
 *   3  le vrai sommeil : PAS dans ce module. cpu_suspend et psci_ops ne sont
 *      pas exportés aux modules dans Linux 7.3.7 ; il viendra intégré au
 *      noyau, marche P4, après les essais des modes 1 et 2.
 * Le module n'est dans aucune image ; il n'a ni alias ni dépendance.
 */
#include <linux/io.h>
#include <linux/kernel.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/suspend.h>

#include "zsommeil-seq.h"

static int mode;
module_param(mode, int, 0644);
MODULE_PARM_DESC(mode, "0 (défaut) refus, 1 chemin seul, 2 à blanc (PMU armée puis désarmée, sans appel)");

static void __iomem *zs_base[ZS_NB_BLOCS];
static struct zs_etat zs_dernier;
static int zs_dernier_mode = -1;

static unsigned int zs_lire(void *p, enum zs_bloc b, unsigned int off)
{
	return readl_relaxed(zs_base[b] + off);
}

static void zs_ecrire(void *p, enum zs_bloc b, unsigned int off, unsigned int v)
{
	writel_relaxed(v, zs_base[b] + off);
}

static const struct zs_ops zs_vrai = { .lire = zs_lire, .ecrire = zs_ecrire };

static int zs_begin(suspend_state_t etat)
{
	int m = READ_ONCE(mode);

	if (etat != PM_SUSPEND_MEM)
		return 0;
	if (m != 1 && m != 2) {
		pr_info("zsommeil-b1lte : veille profonde refusée (mode %d)\n", m);
		return -EPERM;
	}
	return 0;
}

/* CPU0 seul, interruptions coupées, syscore suspendu */
static int zs_enter(suspend_state_t etat)
{
	int m = READ_ONCE(mode);

	zs_dernier_mode = m;
	if (m != 2)
		return 0;	/* mode 1 : le chemin seul */
	zs_dernier = (struct zs_etat){ .eint_reveil = ZS_EINT_PMIC | ZS_EINT_POWER,
				       .porte_reveil = ZS_PORTE_EINT };
	zs_armer(&zs_vrai, &zs_dernier);
	zs_desarmer(&zs_vrai, &zs_dernier, 0);
	pr_info("zsommeil-b1lte : à blanc : armée puis désarmée ; WAKEUP_STAT %08x / %08x\n",
		zs_dernier.stat, zs_dernier.stat2);
	return 0;
}

static const struct platform_suspend_ops zs_suspend = {
	.valid = suspend_valid_only_mem,
	.begin = zs_begin,
	.enter = zs_enter,
};

static void zs_rendre(void)
{
	for (int i = 0; i < ZS_NB_BLOCS; i++)
		if (zs_base[i])
			iounmap(zs_base[i]);
}

static int __init zs_init(void)
{
	static const struct { unsigned int pa, taille; } blocs[ZS_NB_BLOCS] = {
		[ZS_PMU] = { ZS_PMU_BASE, 0x10000 },
		[ZS_INTR] = { ZS_INTR_BASE, 0x2000 },
		[ZS_CPUCL0] = { ZS_CPUCL0_BASE, 0x4000 },
		[ZS_CORE] = { ZS_CORE_BASE, 0x4000 },
		[ZS_TOP] = { ZS_TOP_BASE, 0x1000 },
	};

	if (!of_machine_is_compatible("samsung,exynos9820"))
		return -ENODEV;
	for (int i = 0; i < ZS_NB_BLOCS; i++) {
		zs_base[i] = ioremap(blocs[i].pa, blocs[i].taille);
		if (!zs_base[i]) {
			zs_rendre();
			return -ENOMEM;
		}
	}
	suspend_set_ops(&zs_suspend);
	pr_info("zsommeil-b1lte : « deep » offert, mode %d (0 : refus)\n", mode);
	return 0;
}
module_init(zs_init);
/* Pas de module_exit : les opérations de veille restent enregistrées. */

MODULE_DESCRIPTION("ztOS beyond1lte : veille profonde de l'Exynos 9820 (modes 0 à 2)");
MODULE_AUTHOR("x13alx, avec Claude (Anthropic)");
MODULE_LICENSE("GPL");

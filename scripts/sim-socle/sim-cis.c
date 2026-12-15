// SPDX-License-Identifier: GPL-2.0-only
/*
 * sim-cis.c : simulation des horloges des capteurs CIS_CLKn du socle
 * (kernel/beyond1lte/clk/zt_cis_exynos9820.c, inclus sans modification ;
 * docs/versions/06-socle.md section 27), contre un modèle des registres de
 * CMU_CMU (0x1a240000). Vérifie le contrat de la ligne caméra
 * (docs/versions/06-camera.md 3.1.1) : pas d'écriture à la sonde ; enable
 * puis disable de CIS_CLK1 : 0x1 -> 0x6 -> 0x1 sur 0x1a24300c, aucune autre
 * écriture dans CMU_CMU ; débit lu sur le sélecteur et le diviseur ; aucune
 * opération qui change le débit ou le parent.
 * L'en-tête du noyau est remplacé par le strict nécessaire, ci-dessous.
 * Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef uint32_t u32;
#define __iomem
#define BIT(n) (1UL << (n))
#define container_of(p, t, m) ((t *)((char *)(p) - offsetof(t, m)))
#define MAX_ERRNO 4095
#define ERR_PTR(e) ((void *)(long)(e))
#define EINVAL 22
#define ENOMEM 12
#define ENOENT 2
#define GFP_KERNEL 0
#define CLK_IGNORE_UNUSED BIT(3)
#define struct_size(p, m, n) (sizeof(*(p)) + sizeof((p)->m[0]) * (n))
#define MODULE_DEVICE_TABLE(a, b)
#define MODULE_DESCRIPTION(x)
#define MODULE_LICENSE(x)
#define module_platform_driver(d) static inline const void *sim_ref(void) { return &d; }
#define DEFINE_SPINLOCK(x) int x
typedef int spinlock_t;
#define spin_lock_irqsave(l, f) ((f) = 0, (void)(l))
#define spin_unlock_irqrestore(l, f) ((void)(f), (void)(l))
#define dev_info(d, ...) ((void)(d), printf("INFO   " __VA_ARGS__))

/* le modèle de CMU_CMU */
static u32 cmu[0x4000 / 4];
static int n_ecrit, n_faute;
static u32 base_phys = 0x1a240000;
static u32 sim_readl(const void *a) { return *(const u32 *)a; }
static void sim_writel(u32 v, void *a)
{
	unsigned int off = (unsigned int)((char *)a - (char *)cmu);

	n_ecrit++;
	printf("ECRIT  0x%08x : 0x%08x -> 0x%08x\n", base_phys + off, *(u32 *)a, v);
	*(u32 *)a = v;
}
#define readl(a) sim_readl(a)
#define writel(v, a) sim_writel((v), (a))

struct device { int x; };
struct resource { unsigned long long start, end; };
struct platform_device { struct device dev; struct resource res; };
struct of_device_id { const char *compatible; };
struct platform_driver { int (*probe)(struct platform_device *); struct { const char *name; const void *of_match_table; bool suppress_bind_attrs; } driver; };
#define IORESOURCE_MEM 0
static struct resource *platform_get_resource(struct platform_device *p, int t, int i) { (void)t; (void)i; return &p->res; }
static unsigned long long resource_size(struct resource *r) { return r->end - r->start + 1; }
static void __iomem *devm_ioremap(struct device *d, unsigned long long a, unsigned long long n) { (void)d; (void)n; return a == 0x1a240000 ? (void *)cmu : NULL; }
static void *devm_kzalloc(struct device *d, size_t n, int g) { (void)d; (void)g; return calloc(1, n); }
static int dev_err_probe(struct device *d, int e, const char *f, ...) { (void)d; printf("REFUS  (%d) %s", e, f); return e; }

struct clk_hw;
struct clk_ops {
	int (*prepare)(struct clk_hw *);
	int (*enable)(struct clk_hw *);
	void (*disable)(struct clk_hw *);
	unsigned long (*recalc_rate)(struct clk_hw *, unsigned long);
	long (*round_rate)(struct clk_hw *, unsigned long, unsigned long *);
	int (*determine_rate)(struct clk_hw *, void *);
	int (*set_rate)(struct clk_hw *, unsigned long, unsigned long);
	int (*set_parent)(struct clk_hw *, unsigned char);
};
struct clk_init_data { const char *name; const struct clk_ops *ops; unsigned long flags; };
struct clk_hw { const struct clk_init_data *init; };
struct clk_hw_onecell_data { unsigned int num; struct clk_hw *hws[]; };
static struct clk_hw *hw_vus[8];
static const struct clk_ops *ops_vus;
static unsigned long flags_vus[8];
static int n_hw;
static int devm_clk_hw_register(struct device *d, struct clk_hw *hw)
{
	(void)d;
	ops_vus = hw->init->ops;
	flags_vus[n_hw] = hw->init->flags;
	hw_vus[n_hw++] = hw;
	hw->init = NULL;	/* comme le cœur des horloges */
	return 0;
}
static struct clk_hw_onecell_data *fourni;
static void *of_clk_hw_onecell_get(void *a, void *b) { (void)a; return b; }
static int devm_of_clk_add_hw_provider(struct device *d, void *(*get)(void *, void *), void *data)
{ (void)d; (void)get; fourni = data; return 0; }

#include CIS_C

int main(int argc, char **argv)
{
	struct platform_device pdev = { .res = { 0x1a240000, 0x1a243fff } };
	struct clk_hw *c1, *c3, *c0;
	int r, i;

	(void)argc;
	/* état laissé par S-Boot : sélecteurs 0 (OSCCLK), diviseurs 0, Q-channels 0x1 */
	cmu[0x300c / 4] = strtoul(argv[1], NULL, 0);	/* CIS_CLK1 (relevé K1 : 0x1) */
	cmu[0x3014 / 4] = 0x1;
	cmu[0x3008 / 4] = 0x1;
	cmu[0x2028 / 4] = cmu[0x202c / 4] = cmu[0x2034 / 4] = 0x100;	/* portes : jamais touchées */
	printf("== sonde\n");
	r = zt_cis_probe(&pdev);
	printf("SONDE  %d, fournisseur %d sorties, %d horloges, écritures %d\n", r, fourni ? (int)fourni->num : 0, n_hw, n_ecrit);
	if (r || !fourni)
		return 1;
	c0 = fourni->hws[0];
	c1 = fourni->hws[1];
	c3 = fourni->hws[3];
	printf("OPS    set_rate %d round_rate %d determine_rate %d set_parent %d prepare %d\n", !!ops_vus->set_rate,
	       !!ops_vus->round_rate, !!ops_vus->determine_rate, !!ops_vus->set_parent, !!ops_vus->prepare);
	for (i = 0; i < n_hw; i++)
		printf("FLAGS  %d : 0x%lx\n", i, flags_vus[i]);
	printf("INDEX2 %s\n", (unsigned long)fourni->hws[2] >= (unsigned long)-MAX_ERRNO ? "erreur (pas de CIS_CLK2)" : "fourni");
	printf("DEBIT  CIS_CLK0 %lu CIS_CLK1 %lu CIS_CLK3 %lu\n", ops_vus->recalc_rate(c0, 0), ops_vus->recalc_rate(c1, 0),
	       ops_vus->recalc_rate(c3, 0));
	printf("== enable puis disable de CIS_CLK1\n");
	n_ecrit = 0;
	ops_vus->enable(c1);
	ops_vus->disable(c1);
	printf("BILAN  écritures %d, Q-channel CIS_CLK1 0x%08x, CIS_CLK3 0x%08x\n", n_ecrit, cmu[0x300c / 4], cmu[0x3014 / 4]);
	printf("== CIS_CLK3, un sélecteur et un diviseur autres (400 MHz / 16)\n");
	cmu[0x101c / 4] = 1;
	cmu[0x1818 / 4] = 15;
	n_ecrit = 0;
	printf("DEBIT  CIS_CLK3 %lu, écritures %d\n", ops_vus->recalc_rate(c3, 0), n_ecrit);
	printf("== disable sans enable\n");
	ops_vus->disable(c3);
	printf("BILAN  écritures %d\n", n_ecrit);
	printf("== reg faux\n");
	pdev.res.start = 0x1a250000;
	n_hw = 0;
	r = zt_cis_probe(&pdev);
	printf("SONDE  %d\n", r);
	printf("PORTES 0x%08x 0x%08x 0x%08x, fautes %d\n", cmu[0x2028 / 4], cmu[0x202c / 4], cmu[0x2034 / 4], n_faute);
	return 0;
}

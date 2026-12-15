// SPDX-License-Identifier: GPL-2.0-only
/*
 * sim-w1w3.c : simulation des écritures W1 (masque INTMR1 de la boîte aux
 * lettres) et W3 (porte MAILBOX_AP de CMU_APM) du socle de ztOS 0.6
 * (docs/versions/06-socle.md, section 13), avec le VRAI code de Linux 7.3.7,
 * inclus sans modification : drivers/mailbox/exynos-mailbox.c (MBOX_C) et
 * drivers/clk/clk-gate.c (GATE_C). Les registres sont un modèle chargé
 * depuis un relevé S0 (releve-socle-s0-*.txt, lignes « mailbox » et
 * « cmu_apm ») ou un scénario au même format.
 *
 * Séquence, comme au démarrage avec le témoin socle.on :
 *   1. sonde de CMU_APM : la porte est enregistrée comme le fait
 *      samsung_clk_register_gate (clk.c l.356) ; aucune écriture attendue ;
 *   2. modprobe exynos_mailbox : sonde, horloge pclk allumée
 *      (devm_clk_get_enabled -> clk_gate_enable), puis INTMR1 ;
 *   3. pour mémoire, une sonnette (send_data, canal 2), partie de W2 ;
 *   4. déliaison (modprobe -r exynos_mailbox) : l'horloge est rendue.
 * Sortie : une ligne par accès, « LIT » ou « ECRIT adresse ancienne ->
 * nouvelle ». Écrit pour ztOS beyond1lte par x13alx, avec Claude
 * (Anthropic), 2026-12-12.
 */
#include "kstub.h"
#include <stdarg.h>

/* --- modèle des registres --- */
#define NREG 256
static struct { unsigned long pa; u32 v; int connu; } reg[NREG];
static int nreg;
static const char *etape = "?";

static int cherche(unsigned long pa, int cree)
{
	for (int i = 0; i < nreg; i++)
		if (reg[i].pa == pa)
			return i;
	if (!cree || nreg == NREG)
		return -1;
	reg[nreg].pa = pa;
	return nreg++;
}

static struct { unsigned long pa, n; char *buf; } zone[4];
static int nzone;

static void *sim_ioremap(unsigned long pa, unsigned long n)
{
	zone[nzone].pa = pa;
	zone[nzone].n = n;
	zone[nzone].buf = calloc(1, n);
	return zone[nzone++].buf;
}

static unsigned long phys_de(const volatile void *a)
{
	for (int i = 0; i < nzone; i++)
		if ((const char *)a >= zone[i].buf && (const char *)a < zone[i].buf + zone[i].n)
			return zone[i].pa + ((const char *)a - zone[i].buf);
	fprintf(stderr, "ACCES HORS ZONE %p\n", (const void *)a);
	exit(3);
}

u32 sim_readl(const volatile void *a)
{
	unsigned long pa = phys_de(a);
	int i = cherche(pa, 1);

	printf("LIT    0x%08lx = 0x%08x%s  [%s]\n", pa, reg[i].v, reg[i].connu ? "" : " (non relevé : 0 supposé)", etape);
	return reg[i].v;
}

void sim_writel(u32 v, volatile void *a)
{
	unsigned long pa = phys_de(a);
	int i = cherche(pa, 1);

	printf("ECRIT  0x%08lx : 0x%08x -> 0x%08x%s  [%s]\n", pa, reg[i].v, v,
	       reg[i].v == v ? " (même valeur)" : "", etape);
	reg[i].v = v;
	reg[i].connu = 1;
}

/* relevé S0 : « mailbox 0x10=0x… 0x24=0x… » et « cmu_apm » puis « 0x205c=0x… » */
static void charge(const char *f)
{
	FILE *fp = fopen(f, "r");
	char l[512], *t, *s;
	unsigned long base = 0;

	if (!fp) { perror(f); exit(2); }
	while (fgets(l, sizeof(l), fp)) {
		if (!strncmp(l, "mailbox", 7)) base = 0x15900000;
		else if (!strncmp(l, "cmu_apm", 7)) base = 0x15800000;
		else if (l[0] != ' ') base = 0;
		if (!base)
			continue;
		for (t = strtok_r(l, " \n", &s); t; t = strtok_r(NULL, " \n", &s)) {
			char *e = strchr(t, '=');
			if (!e || !strncmp(e + 1, "x", 1))
				continue;
			*e = 0;
			int i = cherche(base + strtoul(t, NULL, 16), 1);
			reg[i].v = strtoul(e + 1, NULL, 16);
			reg[i].connu = 1;
		}
	}
	fclose(fp);
}

/* --- appareils, devres, horloges --- */
static const struct of_device_id *table;	/* table du pilote inclus */
const void *device_get_match_data(struct device *dev)
{
	/* comme of_match_device : le premier compatible du nœud trouvé dans la table */
	for (const char *const *c = dev->compatible; *c; c++)
		for (const struct of_device_id *m = table; m->compatible; m++)
			if (!strcmp(*c, m->compatible)) {
				printf("lié par « %s »\n", m->compatible);
				return m->data;
			}
	return NULL;
}
void *devm_kzalloc(struct device *d, size_t n, gfp_t g) { (void)d; (void)g; return calloc(1, n); }
void *devm_kcalloc(struct device *d, size_t n, size_t s, gfp_t g) { (void)d; (void)g; return calloc(n, s); }
void __iomem *devm_platform_ioremap_resource(struct platform_device *p, unsigned int i)
{
	(void)i;
	return sim_ioremap(p->dev.phys, p->dev.size);
}
int dev_err_probe(struct device *d, int err, const char *fmt, ...)
{
	va_list ap;
	(void)d;
	va_start(ap, fmt);
	vfprintf(stderr, fmt, ap);
	va_end(ap);
	return err;
}
void *devres_alloc(void (*r)(struct device *, void *), size_t n, gfp_t g) { (void)r; (void)g; return calloc(1, n); }
void devres_add(struct device *d, void *r) { (void)d; (void)r; }
void devres_free(void *r) { free(r); }

static struct clk_hw *porte;
static struct clk *devm_clk;	/* action devres de devm_clk_get_enabled */
static int devm_mbox;

int clk_hw_register(struct device *dev, struct clk_hw *hw)
{
	struct clk *c = calloc(1, sizeof(*c));

	(void)dev;
	c->hw = hw;
	c->name = hw->init->name;
	c->ops = hw->init->ops;
	c->flags = hw->init->flags;
	hw->clk = c;
	hw->init = NULL;
	/* __clk_core_init n'allume que CLK_IS_CRITICAL */
	if (c->flags & CLK_IS_CRITICAL) {
		c->enable_count = 1;
		c->ops->enable(hw);
	}
	porte = hw;
	return 0;
}
int of_clk_hw_register(struct device_node *np, struct clk_hw *hw) { (void)np; return clk_hw_register(NULL, hw); }
void clk_hw_unregister(struct clk_hw *hw) { (void)hw; }
void clk_unregister(struct clk *c) { (void)c; }
struct clk_hw *__clk_get_hw(struct clk *c) { return c ? c->hw : NULL; }

/* clk_core_enable / clk_core_disable : l'opération seulement au passage 0 <-> 1 */
static void coeur_allume(struct clk *c) { if (c->enable_count++ == 0) c->ops->enable(c->hw); }
static void coeur_eteint(struct clk *c) { if (--c->enable_count == 0) c->ops->disable(c->hw); }

struct clk *devm_clk_get_enabled(struct device *dev, const char *id)
{
	const char *const *n = dev->clock_names;

	while (n && *n && strcmp(*n, id))
		n++;
	if (!n || !*n || !porte)
		return ERR_PTR(-ENOENT);
	coeur_allume(porte->clk);
	devm_clk = porte->clk;
	return porte->clk;
}
/* comme mbox_controller_register (mailbox.c) : chaque canal pointe vers son contrôleur */
int devm_mbox_controller_register(struct device *d, struct mbox_controller *m)
{
	(void)d;
	for (int i = 0; i < m->num_chans; i++)
		m->chans[i].mbox = m;
	devm_mbox = 1;
	return 0;
}

/* --- le vrai code --- */
#include GATE_C
#include MBOX_C

int main(int argc, char **argv)
{
	static spinlock_t verrou;
	static const char *const compat[] = { "samsung,exynos9820-mbox", "samsung,exynos850-mbox", NULL };
	static const char *const noms[] = { "pclk", NULL };
	struct platform_device pdev = { .dev = { .compatible = compat, .clock_names = noms, .phys = 0x15900000, .size = 0x1000 } };
	struct exynos_mbox_msg msg = { .chan_id = 2, .chan_type = EXYNOS_MBOX_CHAN_TYPE_DOORBELL };
	void *apm;
	int r;

	if (argc != 2) { fprintf(stderr, "usage : sim-w1w3 RELEVE\n"); return 2; }
	charge(argv[1]);
	table = exynos_mbox_match;

	etape = "1 sonde CMU_APM";
	printf("== %s\n", etape);
	apm = sim_ioremap(0x15800000, 0x8000);
	/* comme samsung_clk_register_gate : reg_base + offset, bit, gate_flags, &ctx->lock */
	if (IS_ERR(clk_hw_register_gate(NULL, "zapm_gout_mailbox_ap_pclk", "zapm_dout_bus", GATE_FLAGS,
					(char *)apm + GATE_OFF, GATE_BIT, GATE_GFLAGS, &verrou)))
		return 1;

	etape = "2 sonde exynos_mailbox";
	printf("== %s\n", etape);
	r = exynos_mbox_driver.probe(&pdev);
	printf("sonde : %d, contrôleur enregistré : %d\n", r, devm_mbox);
	if (r)
		return 1;

	etape = "3 sonnette canal 2 (W2, pour mémoire)";
	printf("== %s\n", etape);
	{
		struct exynos_mbox *em = dev_get_drvdata(&pdev.dev);
		r = em->mbox->ops->send_data(&em->mbox->chans[0], &msg);
		printf("send_data : %d\n", r);
	}

	etape = "4 deliaison exynos_mailbox";
	printf("== %s\n", etape);
	if (devm_clk)
		coeur_eteint(devm_clk);
	printf("== fin\n");
	return 0;
}

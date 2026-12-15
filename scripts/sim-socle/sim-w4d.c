// SPDX-License-Identifier: GPL-2.0-only
/*
 * sim-w4d.c : simulation de W4d, la mise en interruption externe de gpa0-1
 * (interruption du PMIC S2MPS19) quand sec-acpm demande son interruption.
 * VRAI code : les fonctions exynos_irq_mask, _ack, _unmask, _set_type et
 * exynos_irq_request_resources de drivers/pinctrl/samsung/pinctrl-exynos.c
 * (Linux 7.3.7), extraites sans modification par scripts/sim-socle-w4d.sh
 * (fichier PINCTRL_C). Données : banque gpa0 de exynos990_pin_banks0
 * (EXYNOS850_PIN_BANK_EINTW(8, 0x000, "gpa0", 0x00), type
 * exynos850_bank_type_alive), puce exynos7_wkup_irq_chip (ECON 0x700,
 * EMASK 0x900, EPEND 0xa00) : compatible samsung,exynos850-wakeup-eint du
 * nœud pinctrl@15850000. Ordre des appels : celui du cœur des interruptions
 * pour request_threaded_irq(IRQF_ONESHOT, niveau bas) : request_resources,
 * set_type, startup (unmask) ; puis une interruption : mask + ack, fil,
 * unmask.
 * Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <stddef.h>
#include <errno.h>

typedef uint32_t u32;
#define container_of(p, t, m) ((t *)((char *)(p) - offsetof(t, m)))
#define pr_err(...) fprintf(stderr, __VA_ARGS__)
#define dev_err(d, ...) ((void)(d), fprintf(stderr, __VA_ARGS__))
#define raw_spin_lock_irqsave(l, f) ((f) = 0, (void)(l))
#define raw_spin_unlock_irqrestore(l, f) ((void)(f), (void)(l))

#define IRQ_TYPE_EDGE_RISING 1
#define IRQ_TYPE_EDGE_FALLING 2
#define IRQ_TYPE_EDGE_BOTH 3
#define IRQ_TYPE_LEVEL_HIGH 4
#define IRQ_TYPE_LEVEL_LOW 8
#define IRQ_TYPE_LEVEL_MASK 12
/* pinctrl-exynos.h de 7.3.7 */
#define EXYNOS_PIN_CON_FUNC_EINT 0xf
#define EXYNOS_EINT_EDGE_FALLING 2
#define EXYNOS_EINT_EDGE_RISING 3
#define EXYNOS_EINT_EDGE_BOTH 4
#define EXYNOS_EINT_LEVEL_LOW 0
#define EXYNOS_EINT_LEVEL_HIGH 1
#define EXYNOS_EINT_CON_MASK 0xF
#define EXYNOS_EINT_CON_LEN 4
enum { PINCFG_TYPE_FUNC, PINCFG_TYPE_DAT, PINCFG_TYPE_PUD, PINCFG_TYPE_DRV, PINCFG_TYPE_NUM };

struct device;
struct clk;
struct irq_data;
struct irq_chip { const char *name; };
struct samsung_pin_bank_type { unsigned char fld_width[PINCFG_TYPE_NUM]; unsigned char reg_offset[PINCFG_TYPE_NUM]; };
struct samsung_pinctrl_drv_data { struct clk *pclk; };
struct gpio_chip { struct device *parent; };
struct samsung_pin_bank {
	const struct samsung_pin_bank_type *type;
	void *pctl_base, *eint_base;
	u32 pctl_offset, eint_offset, eint_con_offset, eint_mask_offset, eint_pend_offset;
	const char *name;
	int slock;
	struct samsung_pinctrl_drv_data *drvdata;
	struct gpio_chip gpio_chip;
};
struct irq_data { unsigned long hwirq; struct irq_chip *chip; void *chip_data; unsigned int type; };
static struct irq_chip *irq_data_get_irq_chip(struct irq_data *d) { return d->chip; }
static void *irq_data_get_irq_chip_data(struct irq_data *d) { return d->chip_data; }
static unsigned int irqd_get_trigger_type(struct irq_data *d) { return d->type; }
static void irq_set_handler_locked(struct irq_data *d, int h) { (void)d; (void)h; }
#define handle_edge_irq 1
#define handle_level_irq 2
static int clk_enable(struct clk *c) { (void)c; return 0; }
static void clk_disable(struct clk *c) { (void)c; }
static int gpiochip_lock_as_irq(struct gpio_chip *g, unsigned long n) { (void)g; (void)n; return 0; }

/* registres : base physique 0x15850000, 4 Ko ; journal de chaque écriture */
#define BASE 0x15850000UL
static u32 regs[0x1000 / 4];
static unsigned char base_mem;	/* adresse de base fictive */
static int nw;
static u32 readl(const void *a) { return regs[((const unsigned char *)a - &base_mem) / 4]; }
static void writel(u32 v, void *a)
{
	unsigned long o = (unsigned char *)a - &base_mem;
	printf("W      0x%08lx : 0x%08x -> 0x%08x\n", BASE + o, regs[o / 4], v);
	regs[o / 4] = v;
	nw++;
}

#include PINCTRL_C	/* fonctions extraites, sans modification */

static const struct samsung_pin_bank_type alive = { { 4, 1, 4, 4 }, { 0x00, 0x04, 0x08, 0x0c } };
static struct exynos_irq_chip wkup = {
	.chip = { .name = "exynos7_wkup_irq_chip" },
	.eint_con = 0x700, .eint_mask = 0x900, .eint_pend = 0xa00,
};

int main(int argc, char **argv)
{
	struct samsung_pinctrl_drv_data drv = { 0 };
	struct samsung_pin_bank gpa0 = {
		.type = &alive, .pctl_base = &base_mem, .eint_base = &base_mem,
		.pctl_offset = 0x000, .eint_offset = 0x00, .name = "gpa0", .drvdata = &drv,
	};
	struct irq_data d = { .hwirq = 1, .chip = &wkup.chip, .chip_data = &gpa0, .type = IRQ_TYPE_LEVEL_LOW };

	if (argc != 4) { fprintf(stderr, "usage : sim-w4d GPA0CON ECON EMASK\n"); return 2; }
	regs[0x000 / 4] = strtoul(argv[1], NULL, 0);
	regs[0x700 / 4] = strtoul(argv[2], NULL, 0);
	regs[0x900 / 4] = strtoul(argv[3], NULL, 0);
	printf("== request_resources\n");
	if (exynos_irq_request_resources(&d)) return 1;
	printf("== set_type niveau bas\n");
	if (exynos_irq_set_type(&d, IRQ_TYPE_LEVEL_LOW)) return 1;
	printf("== startup (unmask)\n");
	exynos_irq_unmask(&d);
	printf("== une interruption : mask, ack, fil, unmask\n");
	exynos_irq_mask(&d);
	exynos_irq_ack(&d);
	exynos_irq_unmask(&d);
	printf("== fin, %d ecritures ; GPA0CON 0x%08x ECON 0x%08x EMASK 0x%08x\n",
	       nw, regs[0], regs[0x700 / 4], regs[0x900 / 4]);
	return 0;
}

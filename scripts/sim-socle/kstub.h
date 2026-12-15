/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * kstub.h : le strict nécessaire de l'API du noyau pour faire tourner en
 * espace utilisateur, SANS LES MODIFIER, deux fichiers de Linux 7.3.7 :
 * drivers/mailbox/exynos-mailbox.c et drivers/clk/clk-gate.c (simulation des
 * écritures W1 et W3 du socle, docs/versions/06-socle.md section 13).
 * Chaque readl/writel passe par un modèle de registres (sim-w1w3.c) qui
 * note l'adresse physique, l'ancienne et la nouvelle valeur.
 * Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12.
 */
#ifndef ZT_KSTUB_H
#define ZT_KSTUB_H
#include <errno.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef uint8_t u8;
typedef uint16_t u16;
typedef uint32_t u32;
typedef uint64_t u64;
typedef int spinlock_t;
typedef unsigned int gfp_t;

#define __iomem
#define __init
#define GFP_KERNEL 0
#define BIT(n) (1UL << (n))
#define GENMASK(h, l) ((u32)(((~0U) << (l)) & (~0U >> (31 - (h)))))
#define HWEIGHT32(x) __builtin_popcount(x)
#define container_of(p, t, m) ((t *)((char *)(p) - offsetof(t, m)))
#define MAX_ERRNO 4095
#define IS_ERR(p) ((unsigned long)(p) >= (unsigned long)-MAX_ERRNO)
#define ERR_PTR(e) ((void *)(long)(e))
#define PTR_ERR(p) ((long)(p))
#define ERR_CAST(p) ((void *)(p))
#define EXPORT_SYMBOL_GPL(x)
#define MODULE_DEVICE_TABLE(a, b)
#define MODULE_AUTHOR(x)
#define MODULE_DESCRIPTION(x)
#define MODULE_LICENSE(x)
#define module_platform_driver(d)
#define __acquire(x) ((void)0)
#define __release(x) ((void)0)
#define spin_lock_irqsave(l, f) ((f) = 0, (void)(l))
#define spin_unlock_irqrestore(l, f) ((void)(f), (void)(l))
#define pr_err(...) fprintf(stderr, __VA_ARGS__)
#define dev_err(d, ...) ((void)(d), fprintf(stderr, __VA_ARGS__))
#define kzalloc_obj(x) calloc(1, sizeof(x))
#define kfree free

/* registres : modèle dans sim-w1w3.c */
u32 sim_readl(const volatile void *a);
void sim_writel(u32 v, volatile void *a);
#define readl(a) sim_readl(a)
#define writel(v, a) sim_writel((v), (a))
#define ioread32be(a) sim_readl(a)
#define iowrite32be(v, a) sim_writel((v), (a))

/* appareils */
struct device_node;
struct of_device_id { const char *compatible; const void *data; };
struct device {
	const char *const *compatible;	/* liste du nœud, dans l'ordre */
	const char *const *clock_names;
	unsigned long phys, size;	/* ressource 0 */
	void *drvdata;
	struct device *parent;		/* sim-w2w4 */
	struct device_node *of_node;
};
struct platform_device { struct device dev; };
struct platform_driver {
	int (*probe)(struct platform_device *);
	void (*shutdown)(struct platform_device *);	/* sim-w2w4 */
	const void *id_table;				/* sim-w7 */
	struct {
		const char *name;
		const struct of_device_id *of_match_table;
		int probe_type;
		const struct dev_pm_ops *pm;
	} driver;
};
const void *device_get_match_data(struct device *dev);
void *devm_kzalloc(struct device *dev, size_t n, gfp_t g);
void *devm_kcalloc(struct device *dev, size_t n, size_t s, gfp_t g);
void __iomem *devm_platform_ioremap_resource(struct platform_device *p, unsigned int i);
static inline void platform_set_drvdata(struct platform_device *p, void *d) { p->dev.drvdata = d; }
static inline void *dev_get_drvdata(struct device *d) { return d->drvdata; }
int dev_err_probe(struct device *dev, int err, const char *fmt, ...);
void *devres_alloc(void (*rel)(struct device *, void *), size_t n, gfp_t g);
void devres_add(struct device *dev, void *res);
void devres_free(void *res);

/* horloges : un cœur minimal qui suit le comptage de clk_core_enable */
struct clk_hw;
struct clk_ops {
	int (*enable)(struct clk_hw *hw);
	void (*disable)(struct clk_hw *hw);
	int (*is_enabled)(struct clk_hw *hw);
};
struct clk_parent_data;
struct clk_init_data {
	const char *name;
	const struct clk_ops *ops;
	const char *const *parent_names;
	const struct clk_parent_data *parent_data;
	const struct clk_hw **parent_hws;
	u8 num_parents;
	unsigned long flags;
};
struct clk {
	struct clk_hw *hw;
	const char *name;
	const struct clk_ops *ops;
	unsigned long flags;
	int enable_count;
};
struct clk_hw { struct clk *clk; const struct clk_init_data *init; };
struct clk_gate {
	struct clk_hw hw;
	void __iomem *reg;
	u8 bit_idx;
	u8 flags;
	spinlock_t *lock;
};
#define to_clk_gate(_hw) container_of(_hw, struct clk_gate, hw)
#define CLK_SET_RATE_PARENT BIT(2)
#define CLK_IGNORE_UNUSED BIT(3)
#define CLK_IS_CRITICAL BIT(11)
#define CLK_GATE_SET_TO_DISABLE BIT(0)
#define CLK_GATE_HIWORD_MASK BIT(1)
#define CLK_GATE_BIG_ENDIAN BIT(2)
int clk_hw_register(struct device *dev, struct clk_hw *hw);
int of_clk_hw_register(struct device_node *np, struct clk_hw *hw);
void clk_hw_unregister(struct clk_hw *hw);
void clk_unregister(struct clk *clk);
struct clk_hw *__clk_get_hw(struct clk *clk);
struct clk *devm_clk_get_enabled(struct device *dev, const char *id);
#define clk_hw_register_gate(dev, name, parent_name, flags, reg, bit_idx, gflags, lock) \
	__clk_hw_register_gate((dev), NULL, (name), (parent_name), NULL, NULL, (flags), (reg), (bit_idx), (gflags), (lock))
struct clk_hw *__clk_hw_register_gate(struct device *dev, struct device_node *np, const char *name,
		const char *parent_name, const struct clk_hw *parent_hw,
		const struct clk_parent_data *parent_data, unsigned long flags,
		void __iomem *reg, u8 bit_idx, u8 clk_gate_flags, spinlock_t *lock);

/* boîte aux lettres */
struct mbox_controller;
struct of_phandle_args { int args_count; };
struct mbox_chan { struct mbox_controller *mbox; void *cl; };
struct mbox_chan_ops { int (*send_data)(struct mbox_chan *chan, void *data); };
struct mbox_controller {
	struct device *dev;
	const struct mbox_chan_ops *ops;
	struct mbox_chan *chans;
	int num_chans;
	struct mbox_chan *(*of_xlate)(struct mbox_controller *, const struct of_phandle_args *);
};
int devm_mbox_controller_register(struct device *dev, struct mbox_controller *m);
#endif

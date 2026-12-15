/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * kstub-acpm.h : le strict nécessaire de l'API du noyau pour faire tourner
 * en espace utilisateur, SANS LES MODIFIER :
 *   - drivers/firmware/samsung/exynos-acpm.c et exynos-acpm-dvfs.c de Linux
 *     7.3.7, après scripts/patch-acpm-exynos9820.py ;
 *   - notre pilote kernel/beyond1lte/cpufreq/zt_cpufreq_exynos9820.c.
 * Simulation de l'écriture W8 du socle (demandes de fréquence par l'ACPM,
 * docs/versions/06-socle.md section 19). La SRAM de l'APM et les PLL sont un
 * modèle (sim-w8.c) : chaque writel et chaque copie vers la SRAM est notée.
 * Indépendant de kstub.h (autres fichiers, autres besoins).
 * Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef ZT_KSTUB_ACPM_H
#define ZT_KSTUB_ACPM_H
#include <errno.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef uint8_t u8;
typedef uint16_t u16;
typedef uint32_t u32;
typedef uint64_t u64;
typedef int64_t s64;
typedef s64 ktime_t;
typedef unsigned int gfp_t;
#define EPROBE_DEFER 517
#define dev_name(d) "acpm"
typedef unsigned long long resource_size_t;
typedef unsigned long kernel_ulong_t;

#define ETIME 62
#define __iomem
#define __counted_by_ptr(x)
#define GFP_KERNEL 0
#define BIT(n) (1UL << (n))
#define GENMASK(h, l) ((u32)(((~0U) << (l)) & (~0U >> (31 - (h)))))
#define __bf_shf(x) (__builtin_ffsll(x) - 1)
#define FIELD_PREP(m, v) (((u32)(v) << __bf_shf(m)) & (m))
#define FIELD_GET(m, v) (((v) & (m)) >> __bf_shf(m))
#define ARRAY_SIZE(a) (sizeof(a) / sizeof((a)[0]))
#define DIV_ROUND_UP_ULL(n, d) (((n) + (d) - 1) / (d))
#define container_of(p, t, m) ((t *)((char *)(p) - offsetof(t, m)))
#define MAX_ERRNO 4095
#define IS_ERR(p) ((unsigned long)(p) >= (unsigned long)-MAX_ERRNO)
#define IS_ERR_OR_NULL(p) (!(p) || IS_ERR(p))
#define ERR_PTR(e) ((void *)(long)(e))
#define PTR_ERR(p) ((long)(p))
#define USEC_PER_MSEC 1000L
#define NSEC_PER_MSEC 1000000L
#define HZ_PER_KHZ 1000UL
#define WARN_ON_ONCE(c) (c)
#define EXPORT_SYMBOL_GPL(x)
#define MODULE_DEVICE_TABLE(a, b)
#define MODULE_AUTHOR(x)
#define MODULE_DESCRIPTION(x)
#define MODULE_LICENSE(x)
#define MODULE_PARM_DESC(a, b)
#define module_param(n, t, p)
/* paramètre avec rappel (ecrire, révision après la revue du shell 13) */
struct kernel_param { void *arg; };
struct kernel_param_ops {
	int (*set)(const char *val, const struct kernel_param *kp);
	int (*get)(char *buf, const struct kernel_param *kp);
};
static inline int param_set_bool(const char *val, const struct kernel_param *kp)
{ *(bool *)kp->arg = val[0] == '1' || val[0] == 'Y' || val[0] == 'y'; return 0; }
static inline int param_get_bool(char *buf, const struct kernel_param *kp) { (void)buf; (void)kp; return 0; }
#define module_param_cb(n, ops, arg, perm) \
	static inline int sim_param_set_##n(const char *v) { struct kernel_param kp = { (arg) }; return (ops)->set(v, &kp); }
#define __module_get(m) ((void)(m))
#define DEFINE_MUTEX(x) struct mutex x
struct rw_semaphore { int x; };
#define down_write(s) ((void)(s))
#define up_write(s) ((void)(s))
#define module_platform_driver(d) static inline void *sim_ref_##d(void) { return &d; }
#define THIS_MODULE NULL

/* journal */
void sim_log(const char *niveau, const char *fmt, ...);
#define dev_err(d, ...) ((void)(d), sim_log("ERR", __VA_ARGS__))
#define dev_err_ratelimited(d, ...) ((void)(d), sim_log("ERR", __VA_ARGS__))
#define dev_info(d, ...) ((void)(d), sim_log("INFO", __VA_ARGS__))
#define dev_dbg(d, ...) ((void)(d), sim_log("DBG", __VA_ARGS__))
#define dev_vdbg(d, ...) ((void)(d))
int dev_err_probe(const void *dev, int err, const char *fmt, ...);

/* mémoire d'E/S : modèle dans sim-w8.c */
u32 sim_readl(const void *a);
void sim_writel(u32 v, void *a);
void sim_copie_vers(void *to, const u32 *from, size_t n);
#define readl(a) sim_readl(a)
#define writel(v, a) sim_writel((v), (a))
#define __iowrite32_copy(to, from, n) sim_copie_vers((to), (from), (n))
#define __ioread32_copy(to, from, n) memcpy((to), (from), (n) * sizeof(u32))
#define smp_store_release(p, v) (*(p) = (v))
#define smp_load_acquire(p) (*(p))
#define READ_ONCE(x) (*(volatile __typeof__(x) *)&(x))

/* temps : chaque lecture de l'horloge avance de 20 µs (sim-w8.c) */
ktime_t ktime_get(void);
static inline ktime_t ktime_add_us(ktime_t t, long us) { return t + us * 1000; }
static inline bool ktime_before(ktime_t a, ktime_t b) { return a < b; }
static inline s64 ktime_to_ms(ktime_t t) { return t / 1000000; }
#define udelay(n) ((void)(n))
#define usleep_range(a, b) ((void)(a), (void)(b))
/* readl_poll_timeout : la condition est vraie d'emblée dans le modèle, ou jamais */
#define readl_poll_timeout(addr, val, cond, sleep, timeout) \
	({ (val) = readl(addr); (cond) ? 0 : -ETIMEDOUT; })

/* verrous : un seul fil */
struct mutex { int x; };
#define mutex_init(m) ((void)(m))
#define guard(t) (void)
#define scoped_guard(t, l) for (int _une_fois = ((void)(l), 1); _une_fois; _une_fois = 0)

/* bitmap des numéros de séquence (63 bits au plus) */
#define DECLARE_BITMAP(n, bits) unsigned long n[1]
static inline unsigned long find_next_zero_bit(const unsigned long *a, unsigned long size, unsigned long from)
{
	for (; from < size; from++)
		if (!(a[0] >> from & 1))
			return from;
	return size;
}
#define find_first_zero_bit(a, size) find_next_zero_bit((a), (size), 0)
static inline bool test_and_set_bit_lock(unsigned long b, unsigned long *a)
{
	bool v = a[0] >> b & 1;

	a[0] |= 1UL << b;
	return v;
}
static inline void clear_bit_unlock(unsigned long b, unsigned long *a) { a[0] &= ~(1UL << b); }

/* appareils, arbre matériel (modèle dans sim-w8.c) */
struct module;
struct device_driver { struct module *owner; const char *name; const void *of_match_table; bool suppress_bind_attrs; };
struct sim_prop { const char *nom; u32 v[4]; int n; };
struct device_node {
	const char *name;
	struct sim_prop props[8];
	struct device_node *cpus[4];	/* propriété « cpus » */
	int ncpus, cpu;			/* nœud de cœur : son numéro */
	struct device_node *enfants[8];
	u32 phandle;			/* sim-w8g */
	const char *compatible;		/* sim-w8g */
	struct device_node *shmem;
	u64 base, taille;		/* nœud de SRAM */
};
struct device {
	struct device *parent;
	struct device_node *of_node;
	struct device_driver *driver;
	void *drvdata;
};
struct platform_device { struct device dev; };
struct of_device_id { const char *compatible; const void *data; };
struct platform_driver {
	int (*probe)(struct platform_device *);
	void (*remove)(struct platform_device *);
	struct device_driver driver;
};
struct resource { u64 start, end; };
struct device_link { int x; };
#define DL_FLAG_AUTOREMOVE_SUPPLIER 1
#define PLATFORM_DEVID_NONE (-1)
static inline resource_size_t resource_size(const struct resource *r) { return r->end - r->start + 1; }
static inline void platform_set_drvdata(struct platform_device *p, void *d) { p->dev.drvdata = d; }
static inline void *platform_get_drvdata(const struct platform_device *p) { return p->dev.drvdata; }
void *devm_kzalloc(struct device *dev, size_t n, gfp_t g);
void *devm_kcalloc(struct device *dev, size_t n, size_t s, gfp_t g);
void __iomem *devm_ioremap(struct device *dev, u64 phys, u64 taille);
int devm_add_action_or_reset(struct device *dev, void (*f)(void *), void *data);
void *devres_alloc(void (*rel)(struct device *, void *), size_t n, gfp_t g);
void devres_add(struct device *dev, void *res);
void devres_free(void *res);
struct platform_device *platform_device_register_data(struct device *parent, const char *name, int id,
						      const void *data, size_t size);
void platform_device_unregister(struct platform_device *p);
void platform_device_put(struct platform_device *p);
int devm_of_platform_populate(struct device *dev);
struct platform_device *of_find_device_by_node(struct device_node *np);
struct device_link *device_link_add(struct device *c, struct device *s, u32 flags);
void put_device(struct device *dev);
bool try_module_get(struct module *m);
void module_put(struct module *m);
const void *of_device_get_match_data(const struct device *dev);
struct device_node *of_parse_phandle(const struct device_node *np, const char *prop, int i);
int of_address_to_resource(struct device_node *np, int i, struct resource *r);
void of_node_put(struct device_node *np);
int of_property_read_u32(const struct device_node *np, const char *prop, u32 *v);
int of_count_phandle_with_args(const struct device_node *np, const char *prop, const char *cells);
int of_cpu_node_to_id(struct device_node *np);
#define for_each_available_child_of_node_scoped(np, child) \
	for (struct device_node **_e = (np)->enfants, *child; \
	     _e < (np)->enfants + 8 && (child = *_e) != NULL; _e++)

/* sim-w8g : G3D (horloge, changeset de l'arbre) */
struct property { const char *name; u32 val; };
int of_property_read_u64(const struct device_node *np, const char *prop, u64 *v);
bool of_device_is_compatible(const struct device_node *np, const char *c);
bool of_property_present(const struct device_node *np, const char *prop);
struct property *of_find_property(const struct device_node *np, const char *name, int *len);
struct of_changeset { int n; };
void of_changeset_init(struct of_changeset *c);
void of_changeset_destroy(struct of_changeset *c);
int of_changeset_apply(struct of_changeset *c);
int of_changeset_revert(struct of_changeset *c);
int of_changeset_remove_property(struct of_changeset *c, struct device_node *np, struct property *p);
int of_changeset_add_prop_u32(struct of_changeset *c, struct device_node *np, const char *name, u32 v);
#define mutex_lock(m) ((void)(m))
#define mutex_unlock(m) ((void)(m))
void devm_iounmap(struct device *dev, void __iomem *p);
struct clk_hw;
struct clk_rate_request { unsigned long rate; };
struct clk_ops {
	unsigned long (*recalc_rate)(struct clk_hw *hw, unsigned long parent);
	int (*determine_rate)(struct clk_hw *hw, struct clk_rate_request *req);
	int (*set_rate)(struct clk_hw *hw, unsigned long rate, unsigned long parent);
};
struct clk_init_data { const char *name; const struct clk_ops *ops; };
struct clk_hw { const struct clk_init_data *init; };
int devm_clk_hw_register(struct device *dev, struct clk_hw *hw);
struct clk_hw *of_clk_hw_simple_get(void *spec, void *data);
int devm_of_clk_add_hw_provider(struct device *dev, struct clk_hw *(*get)(void *, void *), void *data);

/* boîte aux lettres */
struct mbox_chan { int x; };
struct mbox_client { struct device *dev; };
struct mbox_chan *mbox_request_channel(struct mbox_client *cl, int index);
int mbox_send_message(struct mbox_chan *chan, void *mssg);
void mbox_client_txdone(struct mbox_chan *chan, int r);
void mbox_free_channel(struct mbox_chan *chan);

/* cpufreq et masques de cœurs */
typedef struct { unsigned long bits; } cpumask_t;
static inline void cpumask_set_cpu(int c, cpumask_t *m) { m->bits |= 1UL << c; }
static inline bool cpumask_test_cpu(int c, const cpumask_t *m) { return m->bits >> c & 1; }
static inline void cpumask_copy(cpumask_t *d, const cpumask_t *s) { *d = *s; }
static inline unsigned int cpumask_first(const cpumask_t *m) { return m->bits ? __builtin_ctzl(m->bits) : 64; }
static inline bool cpumask_intersects(const cpumask_t *a, const cpumask_t *b) { return a->bits & b->bits; }
#define CPUFREQ_IS_COOLING_DEV BIT(2)
#define CPUFREQ_BOOST_FREQ (1 << 0)
#define CPUFREQ_TABLE_END (~1u)
struct cpufreq_frequency_table { unsigned int flags, driver_data, frequency; };
struct cpufreq_policy_data;
struct cpufreq_policy {
	cpumask_t cpus[1];
	unsigned int cpu, cur;
	struct { unsigned int transition_latency; } cpuinfo;
	struct cpufreq_frequency_table *freq_table;
	bool dvfs_possible_from_any_cpu;
	void *driver_data;
	struct rw_semaphore rwsem;
};
struct cpufreq_driver {
	char name[16];
	u16 flags;
	int (*init)(struct cpufreq_policy *policy);
	int (*verify)(struct cpufreq_policy_data *policy);
	int (*target_index)(struct cpufreq_policy *policy, unsigned int index);
	unsigned int (*get)(unsigned int cpu);
	int (*set_boost)(struct cpufreq_policy *policy, int state);
	bool boost_enabled;
};
int cpufreq_generic_frequency_table_verify(struct cpufreq_policy_data *policy);
int cpufreq_boost_set_sw(struct cpufreq_policy *policy, int state);
int cpufreq_register_driver(struct cpufreq_driver *d);
struct cpufreq_policy *cpufreq_cpu_get(unsigned int cpu);
void cpufreq_cpu_put(struct cpufreq_policy *p);
void cpufreq_unregister_driver(struct cpufreq_driver *d);
#endif

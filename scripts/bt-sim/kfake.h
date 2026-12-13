/* SPDX-License-Identifier: GPL-2.0 */
/*
 * kfake.h : faux noyau pour faire tourner, sur le PC, le VRAI code de
 * Linux 7.3.7 qui écrit dans le matériel quand le BOOT est construit avec
 * BT=1 (ligne 3 de la 0.5.2, docs/versions/052-bluetooth.md) :
 *   drivers/soc/samsung/exynos-usi.c        (fichier entier)
 *   drivers/tty/serial/samsung_tty.c        (fonctions extraites)
 *   drivers/pinctrl/samsung/pinctrl-samsung.c, pinctrl-exynos.c,
 *   pinctrl-exynos-arm64.c (+ scripts/patch-pinctrl-exynos9820.py)
 *                                           (fonctions et tables extraites)
 *   drivers/bluetooth/hci_bcm.c             (fonctions extraites)
 * Les fonctions sont copiées mot pour mot à chaque passage par
 * scripts/bt-sim/extraire.py depuis l'arbre 7.3.7 du poste ; rien du code
 * de Linux n'est versionné ici. Écrit pour ztOS beyond1lte, 2026-12-12.
 *
 * Ce fichier ne remplace QUE l'infrastructure du noyau : types, accès aux
 * registres (journalisés par sim.c), horloges, arbre matériel. Les cœurs qui
 * décident d'une écriture (pinctrl core, gpiolib, irq, serial core, serdev,
 * hci_serdev, regmap) sont reproduits dans sim.c, chacun cité par sa ligne
 * dans 7.3.7.
 */
#pragma once
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <limits.h>

struct pinctrl_dev; struct s3c24xx_uart_port; struct irq_domain; struct bcm_device;
typedef unsigned long upf_t;
typedef uint8_t u8;
typedef uint16_t u16;
typedef uint32_t u32;
typedef uint64_t u64;
typedef int8_t s8;
typedef int16_t s16;
typedef int32_t s32;
typedef int64_t s64;
typedef u16 __le16;
typedef u32 __le32;
typedef u64 dma_addr_t;
typedef u64 phys_addr_t;
typedef u64 resource_size_t;
typedef int dma_cookie_t;
typedef unsigned long irq_hw_number_t;
typedef unsigned int gfp_t;
typedef int irqreturn_t;
typedef struct { int v; } atomic_t;
typedef struct { int v; } raw_spinlock_t;
typedef struct { int v; } spinlock_t;

#define __iomem
#define __init
#define __exit
#define __initconst
#define __initdata
#define __maybe_unused __attribute__((unused))
#define __always_unused __attribute__((unused))
#define __counted_by(x)
#define __free(x)
#define __must_check
#define __printf(a, b)
#define likely(x) (x)
#define unlikely(x) (x)
#define READ_ONCE(x) (x)
#define WRITE_ONCE(x, v) ((x) = (v))
#define BIT(n) (1UL << (n))
#define GENMASK(h, l) (((~0UL) << (l)) & (~0UL >> (sizeof(long) * 8 - 1 - (h))))
#define ARRAY_SIZE(a) (sizeof(a) / sizeof((a)[0]))
#define container_of(p, t, m) ((t *)((char *)(p) - offsetof(t, m)))
#define max_t(t, a, b) ((t)(a) > (t)(b) ? (t)(a) : (t)(b))
#define min_t(t, a, b) ((t)(a) < (t)(b) ? (t)(a) : (t)(b))
#define max(a, b) ((a) > (b) ? (a) : (b))
#define min(a, b) ((a) < (b) ? (a) : (b))
#define IS_ENABLED(x) 0
#define IS_ERR(p) ((unsigned long)(p) >= (unsigned long)-4095)
#define IS_ERR_OR_NULL(p) (!(p) || IS_ERR(p))
#define PTR_ERR(p) ((long)(p))
#define ERR_PTR(e) ((void *)(long)(e))
#define ENOTSUPP 524
#define EPROBE_DEFER 517
#define GFP_KERNEL 0
#define WARN_ON(x) (x)
#define WARN_ON_ONCE(x) (x)
#define THIS_MODULE NULL
#define MODULE_DEVICE_TABLE(a, b)
#define MODULE_DESCRIPTION(x)
#define MODULE_AUTHOR(x)
#define MODULE_LICENSE(x)
#define MODULE_PARM_DESC(a, b)
#define module_param(a, b, c)
#define module_platform_driver(d)
#define postcore_initcall(f)
#define SET_NOIRQ_SYSTEM_SLEEP_PM_OPS(a, b)
#define udelay(x) ((void)0)
#define usleep_range(a, b) ((void)0)
#define msleep(x) ((void)0)
#define local_irq_save(f) ((void)(f = 0))
#define local_irq_restore(f) ((void)(f))
#define raw_spin_lock_irqsave(l, f) ((void)(f = 0))
#define raw_spin_unlock_irqrestore(l, f) ((void)(f))
#define spin_lock_init(l) ((void)(l))
#define uart_port_lock_irqsave(p, f) ((void)(*(f) = 0))
#define uart_port_unlock_irqrestore(p, f) ((void)(f))
#define mutex_lock(m) ((void)(m))
#define mutex_unlock(m) ((void)(m))
#define DEFINE_MUTEX(n) int n
#define dev_dbg(d, ...) ((void)0)
#define pr_debug(...) ((void)0)
#define bt_dev_dbg(h, ...) ((void)0)
#define BT_DBG(...) ((void)0)
#define dev_info(d, ...) sim_dit("info", __VA_ARGS__)
#define dev_warn(d, ...) sim_dit("warn", __VA_ARGS__)
#define dev_err(d, ...) sim_dit("err", __VA_ARGS__)
#define pr_err(...) sim_dit("err", __VA_ARGS__)
#define pr_info(...) sim_dit("info", __VA_ARGS__)
#define pr_warn(...) sim_dit("warn", __VA_ARGS__)
#define bt_dev_err(h, ...) sim_dit("err", __VA_ARGS__)
void sim_dit(const char *niveau, const char *fmt, ...) __attribute__((format(printf, 2, 3)));

/* ---- registres : journalisés par sim.c ---- */
u32 sim_lire(uintptr_t a);
void sim_ecrire(uintptr_t a, u32 v);
#define readl(a) sim_lire((uintptr_t)(a))
#define readl_relaxed(a) sim_lire((uintptr_t)(a))
#define writel(v, a) sim_ecrire((uintptr_t)(a), (v))
#define writel_relaxed(v, a) sim_ecrire((uintptr_t)(a), (v))
#define readb_relaxed(a) ((u8)sim_lire((uintptr_t)(a)))
#define writeb_relaxed(v, a) sim_ecrire((uintptr_t)(a), (u8)(v))
#define __raw_writel(v, a) sim_ecrire((uintptr_t)(a), (v))

/* ---- listes ---- */
struct list_head { struct list_head *next, *prev; };
#define LIST_HEAD(n) struct list_head n = { &(n), &(n) }
#define list_entry(p, t, m) container_of(p, t, m)
#define list_for_each(p, h) for (p = (h)->next; p != (h); p = p->next)

/* ---- appareils, arbre matériel (sim.c, depuis le DTB compilé) ---- */
struct property { const char *name; int length; const void *value; struct property *next; };
struct fwnode_handle { int x; };
struct device_node {
	const char *name;
	const char *full_name;
	struct property *properties;
	struct device_node *parent, *child, *sibling;
	struct fwnode_handle fwnode;
	const void *data;	/* sim.c : ce qui y est rattaché */
};
struct dev_pm_ops { int x; };
struct device_driver { const char *name; const struct dev_pm_ops *pm; const void *of_match_table; const void *acpi_match_table; };
struct device {
	const char *nom;
	struct device_node *of_node;
	void *driver_data;
	void *platform_data;
	const void *match_data;
	struct device *parent;
};
struct resource { resource_size_t start, end; unsigned long flags; };
#define IORESOURCE_MEM 0x200
struct platform_device {
	const char *name;
	struct device dev;
	struct resource res[2];
	int irq;
};
#define to_platform_device(d) container_of(d, struct platform_device, dev)
struct platform_device_id { char name[20]; unsigned long driver_data; };
struct platform_driver { struct device_driver driver; int (*probe)(struct platform_device *); void (*remove)(struct platform_device *); };
struct of_device_id { char compatible[64]; const void *data; };
#define of_fwnode_handle(np) (&(np)->fwnode)
#define to_of_node(fw) container_of(fw, struct device_node, fwnode)
#define dev_of_node(d) ((d)->of_node)
#define dev_name(d) ((d)->nom)
static inline void *dev_get_drvdata(const struct device *d) { return d->driver_data; }
static inline void dev_set_drvdata(struct device *d, void *p) { d->driver_data = p; }
static inline void *dev_get_platdata(const struct device *d) { return d->platform_data; }
static inline void platform_set_drvdata(struct platform_device *p, void *d) { p->dev.driver_data = d; }
static inline const void *of_device_get_match_data(const struct device *d) { return d->match_data; }
static inline const void *device_get_match_data(const struct device *d) { return d->match_data; }
static inline const struct platform_device_id *platform_get_device_id(struct platform_device *p) { (void)p; return NULL; }
#define has_acpi_companion(d) false
#define ACPI_PTR(x) NULL
#define x86_apple_machine false

struct property *of_find_property(const struct device_node *np, const char *name, int *len);
int of_property_read_u32(const struct device_node *np, const char *name, u32 *v);
int of_property_count_strings(const struct device_node *np, const char *name);
int of_property_read_string_index(const struct device_node *np, const char *name, int i, const char **s);
const char *of_prop_next_string(struct property *prop, const char *cur);
#define of_property_for_each_string(np, propname, prop, s) \
	for (prop = of_find_property(np, propname, NULL), s = of_prop_next_string(prop, NULL); s; \
	     s = of_prop_next_string(prop, s))
static inline bool of_property_read_bool(const struct device_node *np, const char *n) { return of_find_property(np, n, NULL) != NULL; }
int of_get_child_count(const struct device_node *np);
int of_alias_get_id(const struct device_node *np, const char *stem);
#define of_node_put(n) ((void)(n))
static inline bool device_property_read_bool(struct device *d, const char *n) { return of_property_read_bool(d->of_node, n); }
static inline int device_property_read_u32(struct device *d, const char *n, u32 *v) { return of_property_read_u32(d->of_node, n, v); }
int device_property_read_u8_array(struct device *d, const char *n, u8 *v, size_t c);
int of_platform_populate(struct device_node *np, const void *m, const void *l, struct device *parent);
int of_irq_get_byname(struct device_node *np, const char *name);
struct resource *platform_get_resource(struct platform_device *p, unsigned int type, unsigned int n);
int platform_get_irq(struct platform_device *p, unsigned int n);
void __iomem *devm_ioremap_resource(struct device *d, struct resource *r);
void __iomem *devm_platform_ioremap_resource(struct platform_device *p, unsigned int n);

/* ---- mémoire ---- */
static inline void *devm_kzalloc(struct device *d, size_t s, gfp_t g) { (void)d; (void)g; return calloc(1, s); }
static inline void *devm_kcalloc(struct device *d, size_t n, size_t s, gfp_t g) { (void)d; (void)g; return calloc(n, s); }
static inline void *devm_kmemdup(struct device *d, const void *p, size_t s, gfp_t g) { void *q = devm_kzalloc(d, s, g); memcpy(q, p, s); return q; }
static inline void devm_kfree(struct device *d, void *p) { (void)d; free(p); }
static inline void *krealloc(void *p, size_t s, gfp_t g) { (void)g; return realloc(p, s); }
static inline void *kmemdup_array(const void *p, size_t n, size_t s, gfp_t g) { void *q = malloc(n * s); (void)g; memcpy(q, p, n * s); return q; }
static inline void kfree(const void *p) { free((void *)p); }
#define kzalloc_obj(x) calloc(1, sizeof(x))
static inline int devm_add_action_or_reset(struct device *d, void (*f)(void *), void *p) { (void)d; (void)f; (void)p; return 0; }

/* ---- horloges : sans effet sur les registres (sim.c compte) ---- */
struct clk { const char *nom; unsigned long taux; int actif; };
struct clk_bulk_data { const char *id; struct clk *clk; };
struct clk *clk_get(struct device *d, const char *id);
static inline struct clk *devm_clk_get_optional(struct device *d, const char *id) { (void)d; (void)id; return NULL; }
static inline void clk_put(struct clk *c) { (void)c; }
static inline void devm_clk_put(struct device *d, struct clk *c) { (void)d; (void)c; }
static inline int clk_prepare_enable(struct clk *c) { if (c && !IS_ERR(c)) c->actif++; return 0; }
static inline void clk_disable_unprepare(struct clk *c) { if (c && !IS_ERR(c)) c->actif--; }
static inline int clk_enable(struct clk *c) { (void)c; return 0; }
static inline void clk_disable(struct clk *c) { (void)c; }
static inline unsigned long clk_get_rate(struct clk *c) { return c ? c->taux : 0; }
static inline int clk_set_rate(struct clk *c, unsigned long r) { (void)c; (void)r; return 0; }
static inline bool clk_is_match(const struct clk *a, const struct clk *b) { return a == b; }
int devm_clk_bulk_get(struct device *d, int n, struct clk_bulk_data *c);
static inline int clk_bulk_prepare_enable(int n, struct clk_bulk_data *c) { for (int i = 0; i < n; i++) clk_prepare_enable(c[i].clk); return 0; }
static inline void clk_bulk_disable_unprepare(int n, struct clk_bulk_data *c) { for (int i = 0; i < n; i++) clk_disable_unprepare(c[i].clk); }

/* ---- regmap (syscon) : _regmap_update_bits reproduit dans sim.c ---- */
struct regmap { uintptr_t base; };
int regmap_update_bits(struct regmap *m, unsigned int reg, unsigned int mask, unsigned int val);
int regmap_write(struct regmap *m, unsigned int reg, unsigned int val);
int regmap_read(struct regmap *m, unsigned int reg, unsigned int *val);
struct regmap *syscon_regmap_lookup_by_phandle_args(struct device_node *np, const char *prop, int n, unsigned int *args);

/* ---- irq ---- */
#define IRQ_TYPE_NONE		0
#define IRQ_TYPE_EDGE_RISING	1
#define IRQ_TYPE_EDGE_FALLING	2
#define IRQ_TYPE_EDGE_BOTH	3
#define IRQ_TYPE_LEVEL_HIGH	4
#define IRQ_TYPE_LEVEL_LOW	8
#define IRQ_TYPE_LEVEL_MASK	(IRQ_TYPE_LEVEL_LOW | IRQ_TYPE_LEVEL_HIGH)
#define IRQ_TYPE_SENSE_MASK	0xf
#define IRQF_TRIGGER_RISING	0x1
#define IRQF_TRIGGER_FALLING	0x2
#define IRQF_TRIGGER_MASK	0xf
#define IRQF_SHARED		0x80
#define IRQ_HANDLED 1
#define IRQ_NONE 0
struct irq_data;
struct irq_desc;
struct cpumask { int x; };
struct irq_chip {
	const char *name;
	void (*irq_unmask)(struct irq_data *);
	void (*irq_mask)(struct irq_data *);
	void (*irq_ack)(struct irq_data *);
	int (*irq_set_type)(struct irq_data *, unsigned int);
	int (*irq_set_affinity)(struct irq_data *, const struct cpumask *, bool);
	int (*irq_set_wake)(struct irq_data *, unsigned int);
	int (*irq_request_resources)(struct irq_data *);
	void (*irq_release_resources)(struct irq_data *);
	unsigned int (*irq_startup)(struct irq_data *);
	void (*irq_enable)(struct irq_data *);
	unsigned long flags;
};
struct irq_data {
	unsigned int irq;
	irq_hw_number_t hwirq;
	unsigned int type;
	struct irq_chip *chip;
	void *chip_data;
	struct irq_domain *domain;
};
struct irq_domain_ops {
	int (*map)(struct irq_domain *, unsigned int, irq_hw_number_t);
	int (*xlate)(struct irq_domain *, struct device_node *, const u32 *, unsigned int, unsigned long *, unsigned int *);
};
struct irq_domain { const struct irq_domain_ops *ops; void *host_data; unsigned int size; int virq[32]; };
typedef void (*irq_flow_handler_t)(struct irq_desc *);
typedef irqreturn_t (*irq_handler_t)(int, void *);
void handle_edge_irq(struct irq_desc *d);
void handle_level_irq(struct irq_desc *d);
static inline struct irq_chip *irq_data_get_irq_chip(struct irq_data *d) { return d->chip; }
static inline void *irq_data_get_irq_chip_data(struct irq_data *d) { return d->chip_data; }
static inline unsigned int irqd_get_trigger_type(struct irq_data *d) { return d->type; }
static inline void irq_set_handler_locked(struct irq_data *d, irq_flow_handler_t h) { (void)d; (void)h; }
struct irq_data *irq_get_irq_data(unsigned int irq);
unsigned int irq_get_trigger_type(unsigned int irq);
int irq_set_chip_data(unsigned int irq, void *d);
void irq_set_chip_and_handler(unsigned int irq, const struct irq_chip *c, irq_flow_handler_t h);
int irq_domain_xlate_twocell(struct irq_domain *, struct device_node *, const u32 *, unsigned int, unsigned long *, unsigned int *);
struct irq_domain *irq_domain_create_linear(struct fwnode_handle *fw, unsigned int size, const struct irq_domain_ops *ops, void *host);
static inline void irq_domain_remove(struct irq_domain *d) { (void)d; }
unsigned int irq_of_parse_and_map(struct device_node *np, int idx);
void irq_set_chained_handler_and_data(unsigned int irq, irq_flow_handler_t h, void *data);
int devm_request_irq(struct device *d, unsigned int irq, irq_handler_t h, unsigned long f, const char *n, void *data);
int request_irq(unsigned int irq, irq_handler_t h, unsigned long f, const char *n, void *data);
static inline void free_irq(unsigned int irq, void *d) { (void)irq; (void)d; }
int generic_handle_domain_irq(struct irq_domain *d, unsigned int hw);
static inline void chained_irq_enter(struct irq_chip *c, struct irq_desc *d) { (void)c; (void)d; }
static inline void chained_irq_exit(struct irq_chip *c, struct irq_desc *d) { (void)c; (void)d; }
static inline void *irq_desc_get_handler_data(struct irq_desc *d) { (void)d; return NULL; }
static inline struct irq_chip *irq_desc_get_chip(struct irq_desc *d) { (void)d; return NULL; }
static inline bool fwnode_property_present(struct fwnode_handle *f, const char *n) { return of_find_property(to_of_node(f), n, NULL) != NULL; }
const struct of_device_id *of_match_node(const struct of_device_id *m, const struct device_node *np);
#define for_each_child_of_node(p, c) for (c = (p)->child; c; c = c->sibling)
#define for_each_child_of_node_scoped(p, c) for (struct device_node *c = (p)->child; c; c = c->sibling)
static inline int fls(unsigned int x) { return x ? 32 - __builtin_clz(x) : 0; }

/* ---- gpiolib, pinctrl : types seulement (cœurs reproduits dans sim.c) ---- */
struct gpio_chip {
	const char *label;
	struct device *parent;
	struct fwnode_handle *fwnode;
	int base;
	u16 ngpio;
	void *data;
	int (*request)(struct gpio_chip *, unsigned int);
	void (*free)(struct gpio_chip *, unsigned int);
	int (*set)(struct gpio_chip *, unsigned int, int);
	int (*get)(struct gpio_chip *, unsigned int);
	int (*get_direction)(struct gpio_chip *, unsigned int);
	int (*direction_input)(struct gpio_chip *, unsigned int);
	int (*direction_output)(struct gpio_chip *, unsigned int, int);
	int (*to_irq)(struct gpio_chip *, unsigned int);
	int (*add_pin_ranges)(struct gpio_chip *);
	int (*set_config)(struct gpio_chip *, unsigned int, unsigned long);
	void *owner;
};
static inline void *gpiochip_get_data(struct gpio_chip *gc) { return gc->data; }
int gpiochip_generic_request(struct gpio_chip *gc, unsigned int off);
void gpiochip_generic_free(struct gpio_chip *gc, unsigned int off);
int gpiochip_lock_as_irq(struct gpio_chip *gc, unsigned int off);
static inline void gpiochip_unlock_as_irq(struct gpio_chip *gc, unsigned int off) { (void)gc; (void)off; }
struct gpio_desc;
enum gpiod_flags { GPIOD_ASIS = 0, GPIOD_IN = 1, GPIOD_OUT_LOW = 3, GPIOD_OUT_HIGH = 7 };
struct gpio_desc *devm_gpiod_get_optional(struct device *d, const char *con, enum gpiod_flags f);
void gpiod_set_value_cansleep(struct gpio_desc *g, int v);
int gpiod_to_irq(const struct gpio_desc *g);
struct gpiod_lookup_table { int x; };
static inline void gpiod_add_lookup_table(struct gpiod_lookup_table *t) { (void)t; }
static inline void gpiod_remove_lookup_table(struct gpiod_lookup_table *t) { (void)t; }

enum pin_config_param {
	PIN_CONFIG_BIAS_BUS_HOLD, PIN_CONFIG_BIAS_DISABLE, PIN_CONFIG_BIAS_HIGH_IMPEDANCE,
	PIN_CONFIG_BIAS_PULL_DOWN, PIN_CONFIG_BIAS_PULL_PIN_DEFAULT, PIN_CONFIG_BIAS_PULL_UP,
	PIN_CONFIG_DRIVE_OPEN_DRAIN, PIN_CONFIG_DRIVE_OPEN_SOURCE, PIN_CONFIG_DRIVE_PUSH_PULL,
	PIN_CONFIG_PERSIST_STATE = 0x40,
};
#define pinconf_to_config_param(c) ((enum pin_config_param)((c) & 0xffUL))
#define pinconf_to_config_packed(p, a) ((((unsigned long)(a)) << 8) | ((unsigned long)(p) & 0xffUL))
struct pinctrl_pin_desc { unsigned int number; const char *name; };
struct pinctrl_gpio_range { const char *name; unsigned int id, pin_base, base, npins; struct gpio_chip *gc; };
static inline void pinctrl_add_gpio_range(struct pinctrl_dev *p, struct pinctrl_gpio_range *r) { (void)p; (void)r; }
unsigned int irq_create_mapping(struct irq_domain *d, irq_hw_number_t hw);
#define BIT_U32(n) ((u32)1 << (n))
static inline const char *str_enabled_disabled(bool v) { return v ? "enabled" : "disabled"; }
struct pinctrl_ops { int x; };
struct pinctrl_desc { const char *name; const struct pinctrl_pin_desc *pins; unsigned int npins; };
struct pinctrl_dev { struct device *dev; void *drvdata; };
static inline void *pinctrl_dev_get_drvdata(struct pinctrl_dev *p) { return p->drvdata; }
enum pinctrl_map_type { PIN_MAP_TYPE_INVALID, PIN_MAP_TYPE_DUMMY_STATE, PIN_MAP_TYPE_MUX_GROUP,
	PIN_MAP_TYPE_CONFIGS_PIN, PIN_MAP_TYPE_CONFIGS_GROUP };
struct pinctrl_map_mux { const char *group; const char *function; };
struct pinctrl_map_configs { const char *group_or_pin; unsigned long *configs; unsigned int num_configs; };
struct pinctrl_map {
	const char *dev_name; const char *name; enum pinctrl_map_type type; const char *ctrl_dev_name;
	union { struct pinctrl_map_mux mux; struct pinctrl_map_configs configs; } data;
};

/* ---- PMU (veille : jamais appelé ici) ---- */
#define EXYNOS_EINT_WAKEUP_MASK_DISABLED 0xffffffff
#define EXYNOS_EINT_WAKEUP_MASK 0x600
#define EXYNOS5433_EINT_WAKEUP_MASK 0x60c
#define S5PV210_EINT_WAKEUP_MASK 0xc004
#define GS101_EINT_WAKEUP_MASK 0x3a80
int pmu_set_eint_wakeup_mask(void);

/* ---- tty, termios (valeurs : include/uapi/asm-generic/termbits.h) ---- */
#define CBAUD	0010017
#define B0	0000000
#define B9600	0000015
#define BOTHER	0010000
#define CSIZE	0000060
#define CS5	0000000
#define CS6	0000020
#define CS7	0000040
#define CS8	0000060
#define CSTOPB	0000100
#define CREAD	0000200
#define PARENB	0000400
#define PARODD	0001000
#define HUPCL	0002000
#define CLOCAL	0004000
#define CMSPAR	010000000000
#define CRTSCTS	020000000000
#define IGNBRK	0000001
#define BRKINT	0000002
#define IGNPAR	0000004
#define PARMRK	0000010
#define INPCK	0000020
#define ISTRIP	0000040
#define INLCR	0000100
#define IGNCR	0000200
#define ICRNL	0000400
#define IXON	0002000
#define OPOST	0000001
#define ISIG	0000001
#define ICANON	0000002
#define ECHO	0000010
#define ECHONL	0000100
#define IEXTEN	0100000
#define TIOCM_DTR	0x002
#define TIOCM_RTS	0x004
#define TIOCM_CTS	0x020
#define TIOCM_CAR	0x040
#define TIOCM_DSR	0x100
#define TIOCM_LOOP	0x8000
#define TIOCSER_TEMT	0x01
struct ktermios {
	unsigned int c_iflag, c_oflag, c_cflag, c_lflag;
	unsigned char c_line, c_cc[19];
	unsigned int c_ispeed, c_ospeed;
};

/* ---- serial core (structures ; cœur reproduit dans sim.c) ---- */
#define UPIO_MEM	2
#define UPIO_MEM32	3
#define PORT_UNKNOWN	0
#define PORT_S3C6400	84
#define PORT_APPLE_S5L	123
#define UPF_BOOT_AUTOCONF	(1UL << 28)
#define UPF_CONS_FLOW		(1UL << 23)
#define UPF_SPD_MASK		(0x1030UL)
#define UPF_SPD_CUST		(0x0030UL)
#define UPF_SOFT_FLOW		(1UL << 22)
#define UPF_DEAD		(1UL << 30)
#define UPSTAT_CTS_ENABLE	(1U << 0)
#define UPSTAT_DCD_ENABLE	(1U << 1)
#define UPSTAT_AUTOCTS		(1U << 2)
#define UART_CONFIG_TYPE	(1 << 0)
#define UART_CONFIG_IRQ		(1 << 1)
#define UART_XMIT_SIZE		4096
#define SER_RS485_ENABLED	(1 << 0)
struct uart_port;
struct uart_state;
struct serial_struct { int type; };
struct console { int x; };
struct uart_ops {
	unsigned int (*tx_empty)(struct uart_port *);
	void (*set_mctrl)(struct uart_port *, unsigned int);
	unsigned int (*get_mctrl)(struct uart_port *);
	void (*stop_tx)(struct uart_port *);
	void (*start_tx)(struct uart_port *);
	void (*stop_rx)(struct uart_port *);
	void (*break_ctl)(struct uart_port *, int);
	int (*startup)(struct uart_port *);
	void (*shutdown)(struct uart_port *);
	void (*set_termios)(struct uart_port *, struct ktermios *, const struct ktermios *);
	void (*pm)(struct uart_port *, unsigned int, unsigned int);
	const char *(*type)(struct uart_port *);
	void (*config_port)(struct uart_port *, int);
	int (*verify_port)(struct uart_port *, struct serial_struct *);
};
struct serial_rs485 { u32 flags; };
struct uart_port {
	spinlock_t lock;
	unsigned long iobase;
	unsigned char __iomem *membase;
	unsigned int irq;
	unsigned int uartclk;
	unsigned int fifosize;
	unsigned char iotype;
	unsigned int read_status_mask;
	unsigned int ignore_status_mask;
	struct uart_state *state;
	unsigned long flags;
	unsigned int status;
	bool hw_stopped;
	unsigned int mctrl;
	unsigned int type;
	const struct uart_ops *ops;
	unsigned int custom_divisor;
	unsigned int line;
	resource_size_t mapbase;
	struct device *dev;
	struct console *cons;
	bool has_sysrq;
	struct serial_rs485 rs485;
};
struct uart_driver {
	void *owner;
	const char *driver_name, *dev_name;
	int major, minor, nr;
	struct console *cons;
	struct uart_state *state;
};
static inline void uart_set_cons_flow_enabled(struct uart_port *p, bool e) { (void)p; (void)e; }
static inline bool uart_console(struct uart_port *p) { (void)p; return false; }
unsigned int uart_get_baud_rate(struct uart_port *p, struct ktermios *t, const struct ktermios *o, unsigned int min, unsigned int max);
static inline void uart_update_timeout(struct uart_port *p, unsigned int c, unsigned int b) { (void)p; (void)c; (void)b; }
int uart_register_driver(struct uart_driver *d);
int uart_add_one_port(struct uart_driver *d, struct uart_port *p);
static inline int dma_get_cache_alignment(void) { return 64; }
/* DMA : jamais, aucun « dmas » dans le nœud (samsung_tty.c l.1860) */
struct dma_slave_config { int x; };
struct dma_chan { struct { struct device *dev; } *device; };
struct dma_async_tx_descriptor { int x; };

/* ---- Bluetooth : types minimaux pour hci_bcm.c ---- */
struct sk_buff { int x; };
struct sk_buff_head { int x; };
static inline void skb_queue_head_init(struct sk_buff_head *q) { (void)q; }
static inline void kfree_skb(struct sk_buff *s) { (void)s; }
struct regulator_bulk_data { const char *supply; void *consumer; };
int devm_regulator_bulk_get(struct device *d, int n, struct regulator_bulk_data *s);
static inline int regulator_bulk_enable(int n, struct regulator_bulk_data *s) { (void)n; (void)s; return 0; }
static inline int regulator_bulk_disable(int n, struct regulator_bulk_data *s) { (void)n; (void)s; return 0; }
struct dmi_system_id { const char *ident; void *driver_data; };
static inline const struct dmi_system_id *dmi_first_match(const struct dmi_system_id *l) { (void)l; return NULL; }
struct serdev_device { struct device dev; void *ctrl; };
static inline void serdev_device_set_drvdata(struct serdev_device *s, void *d) { s->dev.driver_data = d; }
static inline void *serdev_device_get_drvdata(const struct serdev_device *s) { return s->dev.driver_data; }
unsigned int serdev_device_set_baudrate(struct serdev_device *s, unsigned int speed);
struct hci_dev { const char *name; void (*set_diag)(void); void *set_bdaddr; };
struct hci_uart_proto;
struct hci_uart {
	struct serdev_device *serdev;
	struct hci_dev *hdev;
	struct { struct device *dev; } *tty;
	unsigned long flags;
	const struct hci_uart_proto *proto;
	void *priv;
	unsigned int init_speed;
	unsigned int oper_speed;
};
struct hci_uart_proto {
	unsigned int id; const char *name; unsigned int manufacturer;
	unsigned int init_speed, oper_speed;
	int (*open)(struct hci_uart *);
	int (*close)(struct hci_uart *);
	int (*flush)(struct hci_uart *);
	int (*setup)(struct hci_uart *);
	int (*set_baudrate)(struct hci_uart *, unsigned int);
	int (*recv)(struct hci_uart *, const void *, int);
	int (*enqueue)(struct hci_uart *, struct sk_buff *);
	struct sk_buff *(*dequeue)(struct hci_uart *);
};
bool hci_uart_has_flow_control(struct hci_uart *hu);
static inline void hci_uart_set_flow_control(struct hci_uart *hu, bool e) { (void)hu; (void)e; sim_dit("err", "hci_uart_set_flow_control inattendu"); }
static inline void hci_uart_set_baudrate(struct hci_uart *hu, unsigned int s) { (void)hu; (void)s; }
struct sk_buff *__hci_cmd_sync(struct hci_dev *h, u16 op, u32 len, const void *p, u32 t);
#define HCI_INIT_TIMEOUT 10000
#define cpu_to_le16(x) (x)
#define cpu_to_le32(x) (x)
struct bcm_update_uart_baud_rate { __le16 zero; __le32 baud_rate; } __attribute__((packed));
struct bcm_write_uart_clock_setting { u8 type; } __attribute__((packed));
#define BCM_UART_CLOCK_48MHZ 0x01
struct bcm_set_sleep_mode {
	u8 sleep_mode, idle_host, idle_dev, bt_wake_active, host_wake_active, allow_host_sleep,
	   combine_modes, tristate_control, usb_auto_sleep, usb_resume_timeout, break_to_host,
	   pulsed_host_wake;
} __attribute__((packed));
struct bcm_set_pcm_int_params { u8 routing, rate, frame_sync, sync_mode, clock_mode; } __attribute__((packed));
int btbcm_initialize(struct hci_dev *h, bool *fw_load_done, bool autobaud);
int btbcm_finalize(struct hci_dev *h, bool *fw_load_done, bool autobaud);
static inline int btbcm_set_bdaddr(void) { return 0; }
static inline int btbcm_read_pcm_int_params(struct hci_dev *h, void *p) { (void)h; (void)p; return 0; }
static inline int btbcm_write_pcm_int_params(struct hci_dev *h, void *p) { (void)h; (void)p; return 0; }
#define hci_test_quirk(h, q) false
#define hci_set_quirk(h, q) ((void)0)
#define HCI_QUIRK_INVALID_BDADDR 0
#define HCI_QUIRK_USE_BDADDR_PROPERTY 0
#define HCI_UART_BCM 5
#define BCM_LM_DIAG_PKT 0x07
void device_init_wakeup(struct device *d, bool on);
static inline void pm_runtime_set_autosuspend_delay(struct device *d, int ms) { (void)d; (void)ms; }
static inline void pm_runtime_use_autosuspend(struct device *d) { (void)d; }
static inline void pm_runtime_set_active(struct device *d) { (void)d; }
void pm_runtime_enable(struct device *d);
static inline void pm_runtime_get(struct device *d) { (void)d; }
static inline void pm_runtime_put_autosuspend(struct device *d) { (void)d; }

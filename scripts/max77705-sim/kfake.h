/* SPDX-License-Identifier: GPL-2.0 */
/*
 * kfake.h : faux noyau pour faire tourner, sur le PC, le VRAI code des
 * pilotes MAX77705 de Linux 7.3.7 (drivers/mfd/max77705.c,
 * drivers/power/supply/max77705_charger.c, max17042_battery.c,
 * drivers/input/misc/max77693-haptic.c, drivers/leds/leds-max77705.c)
 * contre une fausse puce (kfake.c). Écrit pour ztOS beyond1lte, marche 1
 * de la ligne 4 de la 0.5.2 (docs/versions/052-max77705.md), 2026-12-12.
 *
 * Ce fichier ne remplace QUE l'infrastructure du noyau. Les pilotes et les
 * en-têtes de la puce (max77705-private.h, max77705_charger.h,
 * max17042_battery.h, max77693-*.h, max77843-private.h) sont ceux de
 * Linux 7.3.7, copiés tels quels par scripts/test-max77705-b1lte.sh.
 * Les comportements du noyau qui décident d'une écriture sont reproduits
 * depuis 7.3.7 et cités dans kfake.c (regmap, regmap-irq, i2c,
 * power_supply).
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

struct device; struct device_node; struct i2c_client; struct platform_device;
struct power_supply; struct input_dev; struct regmap; struct work_struct;

typedef uint8_t u8;
typedef uint16_t u16;
typedef uint32_t u32;
typedef uint64_t u64;
typedef int8_t s8;
typedef int16_t s16;
typedef int32_t s32;
typedef int64_t s64;

#define U16_MAX 0xffff
#define S16_MAX 0x7fff
#define BITS_PER_BYTE 8
#define BIT(n) (1UL << (n))
#define GENMASK(h, l) (((~0UL) << (l)) & (~0UL >> (sizeof(long) * 8 - 1 - (h))))
#define ARRAY_SIZE(a) (sizeof(a) / sizeof((a)[0]))
#define container_of(p, t, m) ((t *)((char *)(p) - offsetof(t, m)))
#define READ_ONCE(x) (x)
#define WRITE_ONCE(x, v) ((x) = (v))
#define clamp_val(v, lo, hi) ((v) < (lo) ? (lo) : (v) > (hi) ? (hi) : (v))
#define size_add(a, b) ((a) + (b))
#define __used
#define __packed __attribute__((packed))
#define __init
#define __exit
#define likely(x) (x)
#define unlikely(x) (x)
#define EPROBE_DEFER 517

static inline s32 sign_extend32(u32 v, int idx)
{
	u8 shift = 31 - idx;
	return (s32)(v << shift) >> shift;
}
static inline s64 sign_extend64(u64 v, int idx)
{
	u8 shift = 63 - idx;
	return (s64)(v << shift) >> shift;
}
#define do_div(n, base) ({ u32 __rem = (n) % (base); (n) /= (base); __rem; })
static inline s64 div_s64(s64 a, s32 b) { return a / b; }

#define IS_ERR(p) ((unsigned long)(p) >= (unsigned long)-4095)
#define IS_ERR_OR_NULL(p) (!(p) || IS_ERR(p))
#define PTR_ERR(p) ((long)(p))
#define ERR_PTR(e) ((void *)(long)(e))

/* module, PM, ACPI (ACPI retiré de notre configuration : build-boot-b1lte.sh) */
#define SIM_CAT2(a, b) a##b
#define SIM_CAT(a, b) SIM_CAT2(a, b)
#define MODULE_DEVICE_TABLE(a, b)
#define MODULE_DESCRIPTION(d)
#define MODULE_LICENSE(l)
#define MODULE_AUTHOR(a)
#define EXPORT_SYMBOL_GPL(s)
#define module_exit(f)
#define module_init(f) \
	static void __attribute__((constructor)) SIM_CAT(sim_init_, __LINE__)(void) { f(); }
#define module_i2c_driver(d) \
	static void __attribute__((constructor)) SIM_CAT(sim_reg_, __LINE__)(void) { i2c_add_driver(&(d)); }
#define module_platform_driver(d) \
	static void __attribute__((constructor)) SIM_CAT(sim_reg_, __LINE__)(void) { platform_driver_register(&(d)); }
struct dev_pm_ops { int (*suspend)(struct device *); int (*resume)(struct device *); };
#define DEFINE_SIMPLE_DEV_PM_OPS(n, s, r) const struct dev_pm_ops n = { s, r }
#define pm_sleep_ptr(x) (x)
#define pm_ptr(x) (x)
#define of_match_ptr(x) (x)
#define ACPI_PTR(x) NULL
struct acpi_device_id { char id[16]; unsigned long driver_data; };

/* arbre matériel (DT) : nœuds et propriétés posés par sim.c */
struct sim_prop { const char *name; int n; u32 v[4]; struct device_node *ref; const char *str; };
struct device_node {
	const char *name;
	const char *compatible;
	struct sim_prop props[12];
	int nprops;
	struct device_node *children[4];
	int nchildren;
	struct device_node *irq_parent;	/* interrupt-parent (pmic) */
};
#define fwnode_handle device_node
static inline struct device_node *to_of_node(struct fwnode_handle *f) { return f; }
static inline void fwnode_handle_put(struct fwnode_handle *f) { (void)f; }

struct device_driver {
	const char *name;
	const struct of_device_id *of_match_table;
	const struct dev_pm_ops *pm;
	const struct acpi_device_id *acpi_match_table;
};
struct device {
	const char *name;
	struct device *parent;
	struct device_node *of_node;
	void *drvdata;
	void *platform_data;
	struct device_driver *driver;
};
static inline struct fwnode_handle *dev_fwnode(struct device *d) { return d->of_node; }
static inline const char *dev_name(const struct device *d) { return d->name; }
static inline void dev_set_drvdata(struct device *d, void *p) { d->drvdata = p; }
static inline void *dev_get_drvdata(const struct device *d) { return d->drvdata; }
static inline void device_set_of_node_from_dev(struct device *d, const struct device *f) { d->of_node = f->of_node; }

struct of_device_id { char compatible[128]; const void *data; };
int of_property_read_u32(const struct device_node *np, const char *name, u32 *v);
int of_property_read_s32(const struct device_node *np, const char *name, s32 *v);
int fwnode_property_read_u32(const struct fwnode_handle *f, const char *name, u32 *v);
int of_get_available_child_count(const struct device_node *np);
#define device_for_each_child_node_scoped(dev, child) \
	for (int _i = 0; _i < ((dev)->of_node ? (dev)->of_node->nchildren : 0); _i++) \
		for (struct fwnode_handle *child = (dev)->of_node->children[_i]; child; child = NULL)
#define fwnode_for_each_child_node_scoped(np, child) \
	for (int _j = 0; _j < (np)->nchildren; _j++) \
		for (struct fwnode_handle *child = (np)->children[_j]; child; child = NULL)

/* interface du banc (kfake.c) pour sim.c */
struct power_supply;
struct i2c_client;
extern int sim_npsys;
extern struct power_supply *sim_psys[8];
struct sim_write { unsigned short addr; unsigned int reg; u16 old, oldmask, val; const char *phase; };
extern struct sim_write sim_writes[512];
extern int sim_nwrites;
extern bool sim_read_unknown[4][256];
extern int sim_reads[4][256];
extern u16 sim_rc[4][256];
extern void (*sim_write_hook)(unsigned short addr, unsigned int reg, unsigned int val);
struct sim_handler { int virq; int (*fn)(int, void *); void *data; const char *name; };
extern struct sim_handler sim_handlers[16];
extern int sim_nhandlers;
struct sim_action { void (*fn)(void *); void *data; };
extern struct sim_action sim_actions[16];
extern int sim_nactions;
extern struct input_dev *sim_last_input;
int sim_idx(unsigned short addr);
void sim_chip_reset(void);
void sim_kernel_reset(void);
void sim_set(unsigned short addr, unsigned int reg, u16 val);
void sim_set_part(unsigned short addr, unsigned int reg, u16 val, u16 mask);
u16 sim_get(unsigned short addr, unsigned int reg);
u16 sim_known_mask(unsigned short addr, unsigned int reg);
const char *sim_fmt_old(unsigned short addr, u16 v, u16 kmask);
int sim_i2c_probe_node(struct i2c_client *c, const char *only);
int sim_simple_mfd_probe(struct i2c_client *c);
void sim_unmask_virq(int irq);
/* ligne gpa1-6 (kfake.c) */
struct sim_line_evt { const char *quoi; bool low; };
extern u8 sim_src_pending, sim_src_ungated;
extern struct sim_line_evt sim_line_evts[16];
extern int sim_nline_evts, sim_line_handler_runs, sim_line_handler_writes;
bool sim_line_low(void);
struct sim_req { unsigned short addr; unsigned int reg; u16 mask, val; };
extern struct sim_req sim_reqs[512];
extern int sim_nreqs;

/* journal */
extern const char *sim_phase;
int sim_log(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
#define dev_err(d, ...) sim_log("  err: " __VA_ARGS__)
#define dev_warn(d, ...) sim_log("  warn: " __VA_ARGS__)
#define dev_warn_ratelimited(d, ...) sim_log("  warn: " __VA_ARGS__)
#define dev_info(d, ...) sim_log("  info: " __VA_ARGS__)
#define dev_dbg(d, ...) do { } while (0)
#define pr_err(...) sim_log("  err: " __VA_ARGS__)
#define dev_err_probe(d, e, ...) (sim_log("  err_probe(%d): ", (int)(e)), sim_log(__VA_ARGS__), (int)(e))
static inline const char *str_enable_disable(bool v) { return v ? "enable" : "disable"; }

/* mémoire */
#define GFP_KERNEL 0
void *devm_kzalloc(struct device *d, size_t n, int f);
void *devm_kcalloc(struct device *d, size_t n, size_t s, int f);
void *devm_kmemdup(struct device *d, const void *p, size_t n, int f);
static inline void *kcalloc(size_t n, size_t s, int f) { (void)f; return calloc(n, s); }
static inline void kfree(const void *p) { free((void *)p); }
int devm_add_action_or_reset(struct device *d, void (*fn)(void *), void *data);
static inline int devm_device_init_wakeup(struct device *d) { (void)d; return 0; }
static inline bool device_may_wakeup(struct device *d) { (void)d; return true; }

/* temps, files de travail */
static inline void msleep(unsigned int ms) { (void)ms; }
static inline void usleep_range(unsigned long a, unsigned long b) { (void)a; (void)b; }
static inline unsigned long msecs_to_jiffies(unsigned int m) { return m; }
struct work_struct { void (*func)(struct work_struct *); };
struct delayed_work { struct work_struct work; };
struct workqueue_struct { int x; };
#define INIT_WORK(w, f) ((w)->func = (f))
#define to_delayed_work(w) container_of(w, struct delayed_work, work)
struct workqueue_struct *devm_alloc_ordered_workqueue(struct device *d, const char *fmt, int fl, ...);
int devm_work_autocancel(struct device *d, struct work_struct *w, void (*f)(struct work_struct *));
int devm_delayed_work_autocancel(struct device *d, struct delayed_work *w, void (*f)(struct work_struct *));
bool queue_work(struct workqueue_struct *q, struct work_struct *w);
bool schedule_work(struct work_struct *w);
bool schedule_delayed_work(struct delayed_work *w, unsigned long delay);
static inline bool cancel_work_sync(struct work_struct *w) { (void)w; return false; }

/* regmap */
struct regmap_range { unsigned int range_min, range_max; };
#define regmap_reg_range(a, b) { .range_min = (a), .range_max = (b) }
struct regmap_access_table {
	const struct regmap_range *yes_ranges; unsigned int n_yes_ranges;
	const struct regmap_range *no_ranges; unsigned int n_no_ranges;
};
enum regcache_type { REGCACHE_NONE };
enum regmap_endian { REGMAP_ENDIAN_DEFAULT, REGMAP_ENDIAN_NATIVE };
struct regmap_config {
	const char *name;
	int reg_bits, val_bits;
	unsigned int reg_base, max_register;
	const struct regmap_access_table *wr_table, *rd_table;
	enum regmap_endian val_format_endian;
	enum regcache_type cache_type;
};
struct regmap {
	unsigned short addr;
	const struct regmap_config *cfg;
};
struct reg_field { unsigned int reg, lsb, msb; };
#define REG_FIELD(r, l, m) { .reg = (r), .lsb = (l), .msb = (m) }
struct regmap_field { struct regmap *map; unsigned int reg, mask, shift; };
struct i2c_client;
struct regmap *devm_regmap_init_i2c(struct i2c_client *c, const struct regmap_config *cfg);
int regmap_read(struct regmap *m, unsigned int reg, unsigned int *val);
int regmap_write(struct regmap *m, unsigned int reg, unsigned int val);
int regmap_update_bits(struct regmap *m, unsigned int reg, unsigned int mask, unsigned int val);
int regmap_write_bits(struct regmap *m, unsigned int reg, unsigned int mask, unsigned int val);
static inline int regmap_clear_bits(struct regmap *m, unsigned int reg, unsigned int bits)
{ return regmap_update_bits(m, reg, bits, 0); }
static inline int regmap_set_bits(struct regmap *m, unsigned int reg, unsigned int bits)
{ return regmap_update_bits(m, reg, bits, bits); }
struct regmap_field *devm_regmap_field_alloc(struct device *d, struct regmap *m, struct reg_field f);
int regmap_field_read(struct regmap_field *f, unsigned int *val);
int regmap_field_write(struct regmap_field *f, unsigned int val);
/* MAX17055 seulement : jamais exécuté pour la MAX77705 (type MAX17047) */
#define regmap_read_poll_timeout(m, r, v, c, s, t) ({ int _r = regmap_read(m, r, &(v)); _r; })
struct regmap *dev_get_regmap(struct device *d, const char *name);

/* interruptions : regmap-irq reproduit d'après drivers/base/regmap/regmap-irq.c */
typedef int irqreturn_t;
#define IRQ_HANDLED 1
#define IRQF_ONESHOT 0x2000
#define IRQF_SHARED 0x80
#define IRQF_PROBE_SHARED 0x100
#define IRQF_TRIGGER_NONE 0
typedef irqreturn_t (*irq_handler_t)(int, void *);
struct regmap_irq { unsigned int reg_offset, mask; };
#define REGMAP_IRQ_REG_LINE(_id, _reg_bits) \
	[_id] = { .reg_offset = (_id) / (_reg_bits), .mask = BIT((_id) % (_reg_bits)) }
struct regmap_irq_chip {
	const char *name;
	unsigned int status_base, mask_base, unmask_base, ack_base, wake_base;
	int num_regs;
	const struct regmap_irq *irqs;
	int num_irqs;
	void *irq_drv_data;
	unsigned int init_ack_masked:1;
};
struct regmap_irq_chip_data {
	struct regmap *map;
	const struct regmap_irq_chip *chip;
	unsigned int mask_buf, mask_buf_def;
	int virq_base;
	struct device_node *np;
};
struct irq_domain { struct regmap_irq_chip_data *d; };
int devm_regmap_add_irq_chip(struct device *dev, struct regmap *map, int irq, int irq_flags,
			     int irq_base, const struct regmap_irq_chip *chip,
			     struct regmap_irq_chip_data **data);
struct irq_domain *regmap_irq_get_domain(struct regmap_irq_chip_data *d);
int regmap_irq_get_virq(struct regmap_irq_chip_data *d, int irq);
int devm_request_threaded_irq(struct device *dev, int irq, irq_handler_t h, irq_handler_t t,
			      unsigned long flags, const char *name, void *data);
static inline void disable_irq(int irq) { (void)irq; }
static inline void enable_irq(int irq) { (void)irq; }
static inline int enable_irq_wake(int irq) { (void)irq; return 0; }
static inline int disable_irq_wake(int irq) { (void)irq; return 0; }

/* i2c (i2c_match_id reproduit d'après drivers/i2c/i2c-core-base.c l.106-118) */
#define I2C_FUNC_SMBUS_WORD_DATA 0x00600000
struct i2c_adapter { int nr; };
struct i2c_device_id { char name[32]; unsigned long driver_data; };
struct i2c_client {
	unsigned short addr;
	char name[32];
	struct device dev;
	struct i2c_adapter *adapter;
	int irq;
};
struct i2c_driver {
	struct device_driver driver;
	int (*probe)(struct i2c_client *);
	void (*shutdown)(struct i2c_client *);
	const struct i2c_device_id *id_table;
};
#define to_i2c_client(d) container_of(d, struct i2c_client, dev)
#define to_i2c_driver(d) container_of(d, struct i2c_driver, driver)
static inline void i2c_set_clientdata(struct i2c_client *c, void *p) { c->dev.drvdata = p; }
static inline void *i2c_get_clientdata(const struct i2c_client *c) { return c->dev.drvdata; }
static inline int i2c_check_functionality(struct i2c_adapter *a, u32 f) { (void)a; (void)f; return 1; }
const struct i2c_device_id *i2c_client_get_device_id(const struct i2c_client *c);
static inline const struct acpi_device_id *acpi_match_device(const struct acpi_device_id *ids,
							     const struct device *d)
{ (void)ids; (void)d; return NULL; }
int i2c_add_driver(struct i2c_driver *d);
static inline void i2c_del_driver(struct i2c_driver *d) { (void)d; }

/* plate-forme, MFD */
#define PLATFORM_DEVID_NONE (-1)
#define PLATFORM_DEVID_AUTO (-2)
struct platform_device_id { char name[32]; unsigned long driver_data; };
struct platform_device {
	const char *name;
	struct device dev;
	const struct platform_device_id *id_entry;
};
struct platform_driver {
	struct device_driver driver;
	int (*probe)(struct platform_device *);
	const struct platform_device_id *id_table;
};
#define to_platform_device(d) container_of(d, struct platform_device, dev)
static inline const struct platform_device_id *platform_get_device_id(struct platform_device *p) { return p->id_entry; }
static inline void platform_set_drvdata(struct platform_device *p, void *d) { p->dev.drvdata = d; }
static inline void *platform_get_drvdata(const struct platform_device *p) { return p->dev.drvdata; }
int platform_get_irq(struct platform_device *p, unsigned int n);
int platform_driver_register(struct platform_driver *d);
static inline void platform_driver_unregister(struct platform_driver *d) { (void)d; }
struct mfd_cell { const char *name; const char *of_compatible; };
#define MFD_CELL_OF(_n, _r, _p, _ps, _id, _c) { .name = (_n), .of_compatible = (_c) }
int devm_mfd_add_devices(struct device *dev, int id, const struct mfd_cell *cells, int n,
			 void *mem, int irq_base, struct irq_domain *dom);

/* alimentation (power_supply) */
enum power_supply_property {
	POWER_SUPPLY_PROP_STATUS, POWER_SUPPLY_PROP_CHARGE_TYPE, POWER_SUPPLY_PROP_HEALTH,
	POWER_SUPPLY_PROP_PRESENT, POWER_SUPPLY_PROP_ONLINE, POWER_SUPPLY_PROP_TECHNOLOGY,
	POWER_SUPPLY_PROP_CYCLE_COUNT, POWER_SUPPLY_PROP_VOLTAGE_MAX, POWER_SUPPLY_PROP_VOLTAGE_MIN,
	POWER_SUPPLY_PROP_VOLTAGE_MAX_DESIGN, POWER_SUPPLY_PROP_VOLTAGE_MIN_DESIGN,
	POWER_SUPPLY_PROP_VOLTAGE_NOW, POWER_SUPPLY_PROP_VOLTAGE_AVG, POWER_SUPPLY_PROP_VOLTAGE_OCV,
	POWER_SUPPLY_PROP_CURRENT_NOW, POWER_SUPPLY_PROP_CURRENT_AVG,
	POWER_SUPPLY_PROP_CHARGE_FULL_DESIGN, POWER_SUPPLY_PROP_CHARGE_FULL,
	POWER_SUPPLY_PROP_CHARGE_NOW, POWER_SUPPLY_PROP_CHARGE_COUNTER,
	POWER_SUPPLY_PROP_CONSTANT_CHARGE_CURRENT, POWER_SUPPLY_PROP_CONSTANT_CHARGE_VOLTAGE,
	POWER_SUPPLY_PROP_INPUT_CURRENT_LIMIT, POWER_SUPPLY_PROP_CHARGE_TERM_CURRENT,
	POWER_SUPPLY_PROP_CAPACITY, POWER_SUPPLY_PROP_TEMP, POWER_SUPPLY_PROP_TEMP_MAX,
	POWER_SUPPLY_PROP_TEMP_MIN, POWER_SUPPLY_PROP_TEMP_ALERT_MIN, POWER_SUPPLY_PROP_TEMP_ALERT_MAX,
	POWER_SUPPLY_PROP_TIME_TO_EMPTY_NOW, POWER_SUPPLY_PROP_TIME_TO_FULL_NOW,
	POWER_SUPPLY_PROP_SCOPE, POWER_SUPPLY_PROP_MODEL_NAME, POWER_SUPPLY_PROP_MANUFACTURER,
	/* 0.6 : notre pilote du chargeur (power_supply.h de 7.3.7 l.147 et l.142) */
	POWER_SUPPLY_PROP_CHARGE_BEHAVIOUR, POWER_SUPPLY_PROP_CONSTANT_CHARGE_VOLTAGE_MAX,
	/* 0.6, ligne 3 : notre pilote de la prise */
	POWER_SUPPLY_PROP_USB_TYPE, POWER_SUPPLY_PROP_CURRENT_MAX, POWER_SUPPLY_PROP_CONSTANT_CHARGE_CURRENT_MAX,
};
enum { POWER_SUPPLY_STATUS_UNKNOWN, POWER_SUPPLY_STATUS_CHARGING, POWER_SUPPLY_STATUS_DISCHARGING,
	POWER_SUPPLY_STATUS_NOT_CHARGING, POWER_SUPPLY_STATUS_FULL };
enum { POWER_SUPPLY_CHARGE_TYPE_UNKNOWN, POWER_SUPPLY_CHARGE_TYPE_NONE,
	POWER_SUPPLY_CHARGE_TYPE_TRICKLE, POWER_SUPPLY_CHARGE_TYPE_FAST };
enum { POWER_SUPPLY_HEALTH_UNKNOWN, POWER_SUPPLY_HEALTH_GOOD, POWER_SUPPLY_HEALTH_OVERHEAT,
	POWER_SUPPLY_HEALTH_DEAD, POWER_SUPPLY_HEALTH_OVERVOLTAGE, POWER_SUPPLY_HEALTH_UNSPEC_FAILURE,
	POWER_SUPPLY_HEALTH_COLD, POWER_SUPPLY_HEALTH_UNDERVOLTAGE, POWER_SUPPLY_HEALTH_NO_BATTERY };
enum { POWER_SUPPLY_TECHNOLOGY_LION = 2 };
enum { POWER_SUPPLY_SCOPE_SYSTEM = 1 };
enum power_supply_type { POWER_SUPPLY_TYPE_UNKNOWN, POWER_SUPPLY_TYPE_BATTERY, POWER_SUPPLY_TYPE_USB };
union power_supply_propval { int intval; const char *strval; };
struct power_supply;
struct power_supply_desc {
	const char *name;
	enum power_supply_type type;
	u8 charge_behaviours;	/* 0.6 : notre pilote du chargeur (power_supply.h de 7.3.7 l.262) */
	const enum power_supply_property *properties;
	size_t num_properties;
	int (*get_property)(struct power_supply *, enum power_supply_property, union power_supply_propval *);
	int (*set_property)(struct power_supply *, enum power_supply_property, const union power_supply_propval *);
	int (*property_is_writeable)(struct power_supply *, enum power_supply_property);
	void (*external_power_changed)(struct power_supply *);
	int (*init)(struct power_supply *);
	unsigned int usb_types;
};
struct power_supply_battery_info {
	int voltage_max_design_uv, voltage_min_design_uv;
	int charge_full_design_uah, charge_term_current_ua;
	int constant_charge_current_max_ua, constant_charge_voltage_max_uv;
};
struct power_supply_config { struct fwnode_handle *fwnode; void *drv_data; char **supplied_to; size_t num_supplicants; };
struct power_supply {
	const struct power_supply_desc *desc;
	void *drv_data;
	struct device dev;
	struct power_supply_battery_info *battery_info;
	char **supplied_to;
	size_t num_supplicants;
};
struct power_supply *devm_power_supply_register(struct device *d, const struct power_supply_desc *desc,
						const struct power_supply_config *cfg);
int power_supply_get_battery_info(struct power_supply *psy, struct power_supply_battery_info **info);
static inline void *power_supply_get_drvdata(struct power_supply *p) { return p->drv_data; }
void power_supply_changed(struct power_supply *p);
static inline int power_supply_am_i_supplied(struct power_supply *p) { (void)p; return -ENODEV; }

/* entrée (vibreur) */
#define EV_FF 0x15
#define FF_RUMBLE 0x50
struct ff_effect { struct { struct { u16 strong_magnitude, weak_magnitude; } rumble; } u; };
struct input_dev {
	const char *name;
	struct { int version; } id;
	struct device dev;
	int (*open)(struct input_dev *);
	void (*close)(struct input_dev *);
	void *drvdata;
	int (*play)(struct input_dev *, void *, struct ff_effect *);
};
struct input_dev *devm_input_allocate_device(struct device *d);
static inline void input_set_drvdata(struct input_dev *i, void *p) { i->drvdata = p; }
static inline void *input_get_drvdata(struct input_dev *i) { return i->drvdata; }
static inline void input_set_capability(struct input_dev *i, int t, int c) { (void)i; (void)t; (void)c; }
int input_ff_create_memless(struct input_dev *i, void *data, int (*play)(struct input_dev *, void *, struct ff_effect *));
int input_register_device(struct input_dev *i);

/* PWM du SoC et régulateur (hors puce : journalisés à part) */
struct pwm_args { u64 period; int polarity; };
struct pwm_state { u64 period, duty_cycle; int polarity; bool enabled; };
struct pwm_device { struct pwm_args args; struct pwm_state state; unsigned int hwpwm; };
/* marche 3 : chaque état appliqué au PWM, pour scripts/vibreur-sim/banc-pwm.c */
extern int sim_npwm;
extern struct pwm_state sim_pwm[32];
extern int sim_pwm_canal;
struct pwm_device *devm_pwm_get(struct device *d, const char *con);
void pwm_init_state(const struct pwm_device *p, struct pwm_state *s);
int pwm_apply_might_sleep(struct pwm_device *p, const struct pwm_state *s);
void pwm_disable(struct pwm_device *p);
static inline void pwm_get_args(const struct pwm_device *p, struct pwm_args *a) { *a = p->args; }
struct regulator { const char *name; };
struct regulator *devm_regulator_get(struct device *d, const char *id);
int regulator_enable(struct regulator *r);
int regulator_disable(struct regulator *r);

/* voyants */
enum led_brightness { LED_OFF = 0, LED_ON = 1 };
#define LED_COLOR_ID_GREEN 2
#define LED_COLOR_ID_RGB 9
struct led_classdev {
	const char *name;
	unsigned int max_brightness;
	int (*brightness_set_blocking)(struct led_classdev *, enum led_brightness);
	int (*blink_set)(struct led_classdev *, unsigned long *, unsigned long *);
};
struct mc_subled { unsigned int color_index, brightness, intensity, channel; };
struct led_classdev_mc { struct led_classdev led_cdev; struct mc_subled *subled_info; unsigned int num_colors; };
struct led_init_data { struct fwnode_handle *fwnode; };
#define lcdev_to_mccdev(c) container_of(c, struct led_classdev_mc, led_cdev)
int devm_led_classdev_register_ext(struct device *d, struct led_classdev *l, struct led_init_data *i);
int devm_led_classdev_multicolor_register_ext(struct device *d, struct led_classdev_mc *l, struct led_init_data *i);
int led_mc_calc_color_components(struct led_classdev_mc *m, enum led_brightness b);

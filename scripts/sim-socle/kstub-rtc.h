/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * kstub-rtc.h : complément de kstub-pmic.h pour faire tourner, sans les
 * modifier, drivers/rtc/rtc-s5m.c de Linux 7.3.7 après
 * scripts/patch-rtc-s5m-s2mps19.py, avec notre sec-acpm.c et
 * exynos-acpm-pmic.c corrigés (simulation de W7, docs/versions/06-socle.md
 * section 20). Un regmap réduit, sans cache, comme celui du noyau pour un bus
 * ACPM sans cache : tables de lecture et d'écriture vérifiées, chaque accès
 * passe par le vrai bus de sec-acpm.c (sim-w7.c).
 * Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef ZT_KSTUB_RTC_H
#define ZT_KSTUB_RTC_H
#include "kstub-pmic.h"

#define KBUILD_MODNAME "rtc-s5m"
#define __maybe_unused __attribute__((unused))
#define dev_info(d, ...) ((void)(d), printf("INFO   " __VA_ARGS__))
#define dev_dbg(d, ...) ((void)(d))
#define pr_warn(...) printf(__VA_ARGS__)
#undef module_platform_driver
#define module_platform_driver(d) static inline const void *sim_ref_##d(void) { return &d; }
#define SIMPLE_DEV_PM_OPS(n, s, r) const struct dev_pm_ops n
#define ffs(x) __builtin_ffs(x)
#define fsleep(us) sim_attend(us)
void sim_attend(unsigned long us);

/* regmap réduit (sim-w7.c) */
int regmap_read(struct regmap *m, unsigned int reg, unsigned int *val);
int regmap_write(struct regmap *m, unsigned int reg, unsigned int val);
int regmap_bulk_read(struct regmap *m, unsigned int reg, void *val, size_t count);
int regmap_raw_write(struct regmap *m, unsigned int reg, const void *val, size_t len);
int regmap_update_bits(struct regmap *m, unsigned int reg, unsigned int mask, unsigned int val);
static inline int regmap_set_bits(struct regmap *m, unsigned int reg, unsigned int bits) { return regmap_update_bits(m, reg, bits, bits); }
static inline int regmap_clear_bits(struct regmap *m, unsigned int reg, unsigned int bits) { return regmap_update_bits(m, reg, bits, 0); }
struct regmap *dev_get_regmap(struct device *dev, const char *name);
#define devm_regmap_init_i2c(i2c, cfg) ((void)(i2c), (void)(cfg), (struct regmap *)ERR_PTR(-ENODEV))
struct i2c_adapter;
struct i2c_client { struct i2c_adapter *adapter; };
struct i2c_client *devm_i2c_new_dummy_device(struct device *dev, struct i2c_adapter *a, u16 addr);

/* plate-forme */
struct platform_device_id { const char *name; unsigned long driver_data; };
const struct platform_device_id *platform_get_device_id(struct platform_device *p);
int platform_get_irq_byname_optional(struct platform_device *p, const char *name);
bool of_device_is_system_power_controller(const struct device_node *np);

/* interruptions, réveil */
typedef int irqreturn_t;
#define IRQ_HANDLED 1
int devm_request_threaded_irq(struct device *dev, unsigned int irq, void *h, irqreturn_t (*t)(int, void *),
			      unsigned long flags, const char *name, void *data);

/* extinction */
enum reboot_mode { REBOOT_UNDEFINED, REBOOT_COLD, REBOOT_WARM, REBOOT_HARD };
struct sys_off_data { int mode; void *cb_data; };
#define NOTIFY_DONE 0
#define NOTIFY_BAD 0x8002
#define SYS_OFF_MODE_RESTART 2
#define SYS_OFF_PRIO_HIGH 192
int devm_register_sys_off_handler(struct device *dev, int mode, int prio,
				  int (*cb)(struct sys_off_data *), void *data);

/* rtc */
struct rtc_time {
	int tm_sec, tm_min, tm_hour, tm_mday, tm_mon, tm_year, tm_wday, tm_yday, tm_isdst;
};
struct rtc_wkalrm { unsigned char enabled, pending; struct rtc_time time; };
struct rtc_class_ops {
	int (*read_time)(struct device *, struct rtc_time *);
	int (*set_time)(struct device *, struct rtc_time *);
	int (*read_alarm)(struct device *, struct rtc_wkalrm *);
	int (*set_alarm)(struct device *, struct rtc_wkalrm *);
	int (*alarm_irq_enable)(struct device *, unsigned int);
};
#define RTC_FEATURE_ALARM 0
struct rtc_device {
	const struct rtc_class_ops *ops;
	long long range_min, range_max;
	unsigned long features[1];
};
#define RTC_TIMESTAMP_BEGIN_2000 946684800LL
#define RTC_TIMESTAMP_END_2099 4102444799LL
#define RTC_IRQF 0x80
#define RTC_AF 0x20
static inline void clear_bit(int nr, unsigned long *a) { a[0] &= ~(1UL << nr); }
struct rtc_device *devm_rtc_allocate_device(struct device *dev);
int devm_rtc_register_device(struct rtc_device *r);
void rtc_update_irq(struct rtc_device *r, unsigned long num, unsigned long events);
#endif

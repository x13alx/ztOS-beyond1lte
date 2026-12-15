/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * kstub.h: just enough of the kernel API to compile a DisplayPort link
 * driver on the host, against fakehw.c (a fake register block and a fake
 * DP sink). Written for ztOS by x13alx, with Claude (Anthropic),
 * 2026-12-12, ztOS 0.6 (line 13, marche D3 simulated; scripts/test-sim-dp-d3.sh).
 *
 * Every hardware-facing call (readl, writel, GPIO, clock, PHY, pinctrl)
 * goes to fakehw.c, which logs it. Locks, work items, debugfs and module
 * plumbing are no-ops. The DP helpers (drm_dp_*) are written here after
 * the DisplayPort 1.4 rules the mainline ones implement
 * (drivers/gpu/drm/display/drm_dp_helper.c), with the real constants of
 * include/drm/display/drm_dp.h.
 */
#ifndef KSTUB_H
#define KSTUB_H

#include <errno.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>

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
typedef u16 __be16;
typedef u32 __be32;
typedef long long loff_t_k;
#define loff_t loff_t_k
#define __iomem
#define __user
#define __init
#define __exit
#define __maybe_unused __attribute__((unused))
#define __printf(a, b)
#define __packed __attribute__((packed))
#define __always_inline inline

#define BIT(n)			(1UL << (n))
#define BIT_ULL(n)		(1ULL << (n))
#define GENMASK(h, l)		(((~0UL) << (l)) & (~0UL >> (63 - (h))))
#define FIELD_PREP(m, v)	(((u64)(v) << __builtin_ctzl(m)) & (m))
#define FIELD_GET(m, v)		(((v) & (m)) >> __builtin_ctzl(m))
#define ARRAY_SIZE(a)		(sizeof(a) / sizeof((a)[0]))
#define min(a, b)		((a) < (b) ? (a) : (b))
#define max(a, b)		((a) > (b) ? (a) : (b))
#define min_t(t, a, b)		((t)(a) < (t)(b) ? (t)(a) : (t)(b))
#define max_t(t, a, b)		((t)(a) > (t)(b) ? (t)(a) : (t)(b))
#define container_of(p, t, m)	((t *)((char *)(p) - offsetof(t, m)))
#define READ_ONCE(x)		(x)
#define WRITE_ONCE(x, v)	((x) = (v))
#define IS_ERR(p)		((unsigned long)(p) >= (unsigned long)-4095)
#define PTR_ERR(p)		((long)(p))
#define ERR_PTR(e)		((void *)(long)(e))
#define __ffs(x)		((unsigned long)__builtin_ctzl(x))
#define hweight8(x)		__builtin_popcount((u8)(x))
#define div64_u64(a, b)		((u64)(a) / (u64)(b))
#define DIV_ROUND_UP(a, b)	(((a) + (b) - 1) / (b))
#define scnprintf		snprintf
#define unlikely(x)		(x)
#define likely(x)		(x)
#define fallthrough		__attribute__((fallthrough))

/* module plumbing */
#define THIS_MODULE		NULL
#define EXPORT_SYMBOL_GPL(s)
#define EXPORT_SYMBOL(s)
#define MODULE_DESCRIPTION(s)
#define MODULE_LICENSE(s)
#define MODULE_DEVICE_TABLE(t, n)
#define MODULE_PARM_DESC(n, s)
#define module_param(n, t, p)
#define module_param_named(n, v, t, p)
#define module_platform_driver(d)
#define symbol_get(x)		((typeof(&x))NULL)
#define symbol_put(x)		do { } while (0)
struct module;

/* hardware access: fakehw.c */
u32 fk_readl(const volatile void *addr);
void fk_writel(u32 v, volatile void *addr);
void fk_log(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
#define readl(a)		fk_readl(a)
#define readl_relaxed(a)	fk_readl(a)
#define writel(v, a)		fk_writel((v), (a))
#define writel_relaxed(v, a)	fk_writel((v), (a))
#define readl_poll_timeout(addr, val, cond, sl, to) ({			\
	int __r = -ETIMEDOUT;						\
	for (int __i = 0; __i < 64; __i++) {				\
		(val) = readl(addr);					\
		if (cond) { __r = 0; break; }				\
	}								\
	__r; })
#define read_poll_timeout(op, val, cond, sl, to, before, ...) ({	\
	int __r = -ETIMEDOUT;						\
	for (int __i = 0; __i < 64; __i++) {				\
		(val) = op(__VA_ARGS__);				\
		if (cond) { __r = 0; break; }				\
	}								\
	__r; })
static inline void udelay(unsigned long us) { (void)us; }
static inline void msleep(unsigned int ms) { (void)ms; }
static inline void usleep_range(unsigned long a, unsigned long b) { (void)a; (void)b; }

/* devices and logs */
struct device_node { int unused; };
struct device { struct device_node *of_node; void *drvdata; };
struct resource;
struct platform_device { struct device dev; };
struct of_device_id { char compatible[128]; const void *data; };
struct platform_driver {
	int (*probe)(struct platform_device *);
	void (*remove)(struct platform_device *);
	struct { const char *name; const struct of_device_id *of_match_table; } driver;
};
#define dev_info(d, ...)	fk_log("info: " __VA_ARGS__)
#define dev_warn(d, ...)	fk_log("warn: " __VA_ARGS__)
#define dev_err(d, ...)		fk_log("err: " __VA_ARGS__)
#define dev_dbg(d, ...)		do { } while (0)
#define dev_err_probe(d, e, ...) ((int)(e))
#define drm_info(d, ...)	fk_log("info: " __VA_ARGS__)
#define drm_warn(d, ...)	fk_log("warn: " __VA_ARGS__)
#define drm_err(d, ...)		fk_log("err: " __VA_ARGS__)
#define drm_dbg_kms(d, ...)	do { } while (0)
static inline void platform_set_drvdata(struct platform_device *p, void *d) { p->dev.drvdata = d; }
static inline void *platform_get_drvdata(struct platform_device *p) { return p->dev.drvdata; }
void __iomem *devm_platform_ioremap_resource(struct platform_device *p, unsigned int i);

/* locks, work, timers: nothing runs concurrently here */
struct mutex { int unused; };
#define mutex_lock(m)		do { (void)(m); } while (0)
#define mutex_unlock(m)		do { (void)(m); } while (0)
#define devm_mutex_init(d, m)	0
#define guard(t)		(void)
struct work_struct { void (*fn)(struct work_struct *); };
struct delayed_work { struct work_struct work; };
struct workqueue_struct;
extern struct workqueue_struct *system_wq, *system_dfl_wq;
#define INIT_WORK(w, f)		((w)->fn = (f))
#define INIT_DELAYED_WORK(w, f)	((w)->work.fn = (f))
#define to_delayed_work(w)	container_of(w, struct delayed_work, work)
#define schedule_work(w)	((void)(w), true)
#define mod_delayed_work(q, w, d) ((void)(w), true)
#define queue_delayed_work(q, w, d) ((void)(w), true)
#define cancel_work_sync(w)	((void)(w), false)
#define cancel_delayed_work_sync(w) ((void)(w), false)
#define msecs_to_jiffies(m)	(m)
struct notifier_block { int (*notifier_call)(struct notifier_block *, unsigned long, void *); };
#define NOTIFY_OK		1

/* clock, GPIO, PHY, pinctrl: fakehw.c logs them */
struct clk { int unused; };
struct gpio_desc { const char *name; int value; };
struct phy { int unused; };
struct pinctrl { int unused; };
struct pinctrl_state { int unused; };
enum gpiod_flags { GPIOD_ASIS = 0, GPIOD_IN = 1, GPIOD_OUT_LOW = 3, GPIOD_OUT_HIGH = 7,
		   GPIOD_FLAGS_BIT_NONEXCLUSIVE = 16 };
int clk_prepare_enable(struct clk *c);
void clk_disable_unprepare(struct clk *c);
struct clk *devm_clk_get(struct device *d, const char *id);
struct gpio_desc *devm_gpiod_get(struct device *d, const char *id, int flags);
int gpiod_get_value_cansleep(struct gpio_desc *g);
void gpiod_set_value_cansleep(struct gpio_desc *g, int v);
int gpiod_direction_output(struct gpio_desc *g, int v);
struct pinctrl *devm_pinctrl_get(struct device *d);
struct pinctrl_state *pinctrl_lookup_state(struct pinctrl *p, const char *n);
int pinctrl_select_state(struct pinctrl *p, struct pinctrl_state *s);
struct phy_configure_opts_dp {
	unsigned int link_rate, lanes;
	unsigned int voltage[4], pre[4];
	u8 ssc : 1, set_rate : 1, set_lanes : 1, set_voltages : 1;
};
union phy_configure_opts { struct phy_configure_opts_dp dp; };
struct phy *devm_phy_get(struct device *d, const char *n);
int phy_init(struct phy *p);
int phy_exit(struct phy *p);
int phy_power_on(struct phy *p);
int phy_power_off(struct phy *p);
int phy_configure(struct phy *p, union phy_configure_opts *o);

/* debugfs, seq_file, user copies: never used by the simulation */
struct dentry { int unused; };
struct inode { void *i_private; };
struct file { struct inode *inode; };
struct seq_file { void *private; };
struct file_operations {
	struct module *owner;
	ssize_t (*read)(struct file *, char __user *, size_t, loff_t *);
	ssize_t (*write)(struct file *, const char __user *, size_t, loff_t *);
	loff_t (*llseek)(struct file *, loff_t, int);
	int (*open)(struct inode *, struct file *);
};
#define DEFINE_SHOW_ATTRIBUTE(n) \
	static const struct file_operations n##_fops __attribute__((unused)) = { .owner = THIS_MODULE }
static inline struct inode *file_inode(struct file *f) { return f->inode; }
static inline struct dentry *debugfs_create_dir(const char *n, struct dentry *p) { static struct dentry d; return &d; }
static inline struct dentry *debugfs_create_file(const char *n, int m, struct dentry *p, void *d,
						 const struct file_operations *f) { return NULL; }
static inline void debugfs_remove_recursive(struct dentry *d) { }
static inline loff_t default_llseek(struct file *f, loff_t o, int w) { return 0; }
static inline int kstrtobool_from_user(const char __user *s, size_t n, bool *r) { *r = true; return 0; }
static inline unsigned long copy_to_user(void __user *t, const void *f, unsigned long n) { return 0; }
static inline unsigned long copy_from_user(void *t, const void __user *f, unsigned long n) { return 0; }
#define seq_printf(s, ...)	((void)(s))
#define seq_puts(s, x)		((void)(s))
#define seq_write(s, b, l)	((void)(s), 0)

/* I2C (EDID): not used in D3 */
struct i2c_adapter { int unused; };
struct i2c_msg { u16 addr, flags, len; u8 *buf; };
#define I2C_M_RD		1
static inline int i2c_transfer(struct i2c_adapter *a, struct i2c_msg *m, int n) { return -EIO; }

/* lists (B0's get_modes) */
struct list_head { struct list_head *next, *prev; };
#define list_for_each_entry(p, h, m) \
	for (p = container_of((h)->next, typeof(*p), m); &p->m != (h); \
	     p = container_of(p->m.next, typeof(*p), m))

/* DRM modes, bridge, connector, EDID */
#define DRM_DISPLAY_MODE_LEN	32
struct drm_display_mode {
	struct list_head head;
	char name[DRM_DISPLAY_MODE_LEN];
	int status;
	unsigned int type;
	int clock;
	u16 hdisplay, hsync_start, hsync_end, htotal, hskew;
	u16 vdisplay, vsync_start, vsync_end, vtotal, vscan;
	u32 flags;
};
#define DRM_MODE(nm, t, c, hd, hss, hse, ht, hsk, vd, vss, vse, vt, vs, f) \
	.name = nm, .status = 0, .type = (t), .clock = (c), \
	.hdisplay = (hd), .hsync_start = (hss), .hsync_end = (hse), \
	.htotal = (ht), .hskew = (hsk), .vdisplay = (vd), \
	.vsync_start = (vss), .vsync_end = (vse), .vtotal = (vt), \
	.vscan = (vs), .flags = (f)
#define DRM_MODE_TYPE_PREFERRED	(1 << 3)
#define DRM_MODE_TYPE_DRIVER	(1 << 6)
#define DRM_MODE_FLAG_PHSYNC	(1 << 0)
#define DRM_MODE_FLAG_NHSYNC	(1 << 1)
#define DRM_MODE_FLAG_PVSYNC	(1 << 2)
#define DRM_MODE_FLAG_NVSYNC	(1 << 3)
#define DRM_MODE_FLAG_INTERLACE	(1 << 4)
enum drm_mode_status { MODE_OK = 0, MODE_CLOCK_HIGH = 7, MODE_BAD = -2, MODE_NO_INTERLACE = 13 };
static inline int drm_mode_vrefresh(const struct drm_display_mode *m)
{
	return m->htotal && m->vtotal ? (m->clock * 1000 + m->htotal * m->vtotal / 2) /
					(m->htotal * m->vtotal) : 0;
}
/* CEA VIC 16 is the only CEA mode of the simulation */
static inline u8 drm_match_cea_mode(const struct drm_display_mode *m)
{
	return m->hdisplay == 1920 && m->vdisplay == 1080 && m->clock == 148500 ? 16 : 0;
}
static inline void drm_mode_copy(struct drm_display_mode *d, const struct drm_display_mode *s) { *d = *s; }

enum drm_connector_status { connector_status_connected = 1, connector_status_disconnected = 2,
			    connector_status_unknown = 3 };
#define DRM_MODE_CONNECTOR_DisplayPort	10
struct drm_display_info { int unused; };
struct drm_connector { struct list_head probed_modes; };
struct drm_encoder { int unused; };
struct drm_edid { int unused; };
#define EDID_LENGTH		128
#define DDC_ADDR		0x50
enum drm_bridge_attach_flags { DRM_BRIDGE_ATTACH_NO_CONNECTOR = 1 };
#define DRM_BRIDGE_OP_DETECT	1
#define DRM_BRIDGE_OP_EDID	2
#define DRM_BRIDGE_OP_HPD	4
#define DRM_BRIDGE_OP_MODES	8
struct drm_bridge;
struct drm_bridge_funcs {
	int (*attach)(struct drm_bridge *, struct drm_encoder *, enum drm_bridge_attach_flags);
	void (*detach)(struct drm_bridge *);
	enum drm_connector_status (*detect)(struct drm_bridge *, struct drm_connector *);
	int (*get_modes)(struct drm_bridge *, struct drm_connector *);
	const struct drm_edid *(*edid_read)(struct drm_bridge *, struct drm_connector *);
	enum drm_mode_status (*mode_valid)(struct drm_bridge *, const struct drm_display_info *,
					   const struct drm_display_mode *);
	void (*hpd_enable)(struct drm_bridge *);
	void (*hpd_disable)(struct drm_bridge *);
};
struct drm_bridge {
	struct device_node *of_node;
	int type, ops;
	const struct drm_bridge_funcs *funcs;
};
void *fk_bridge_alloc(size_t size, size_t offset, const struct drm_bridge_funcs *funcs);
#define devm_drm_bridge_alloc(dev, type, member, funcs) \
	((type *)fk_bridge_alloc(sizeof(type), offsetof(type, member), funcs))
static inline int devm_drm_bridge_add(struct device *d, struct drm_bridge *b) { return 0; }
static inline void drm_bridge_hpd_notify(struct drm_bridge *b, enum drm_connector_status s) { }
static inline const struct drm_edid *drm_edid_read_ddc(struct drm_connector *c, struct i2c_adapter *a) { return NULL; }
static inline int drm_edid_connector_update(struct drm_connector *c, const struct drm_edid *e) { return 0; }
static inline int drm_edid_connector_add_modes(struct drm_connector *c) { return 0; }
static inline void drm_edid_free(const struct drm_edid *e) { }
static inline const void *drm_edid_raw(const struct drm_edid *e) { return NULL; }
static inline int drm_add_modes_noedid(struct drm_connector *c, int w, int h) { return 0; }
static inline void drm_set_preferred_mode(struct drm_connector *c, int w, int h) { }

/* DP: the real constants, our own helpers */
#include "drm_dp_real.h"
struct drm_dp_aux_msg {
	unsigned int address;
	u8 request, reply;
	void *buffer;
	size_t size;
};
struct drm_dp_aux {
	const char *name;
	struct i2c_adapter ddc;
	struct device *dev;
	struct mutex hw_mutex;
	ssize_t (*transfer)(struct drm_dp_aux *aux, struct drm_dp_aux_msg *msg);
};
static inline void drm_dp_aux_init(struct drm_dp_aux *a) { }

/* native AUX, as drm_dp_dpcd_access(): at most 16 bytes a transfer */
static inline ssize_t drm_dp_dpcd_access(struct drm_dp_aux *aux, u8 req, unsigned int off,
					 void *buf, size_t size)
{
	struct drm_dp_aux_msg m = { .address = off, .request = req, .buffer = buf, .size = size };
	ssize_t r = aux->transfer(aux, &m);

	if (r < 0)
		return r;
	return (m.reply & DP_AUX_NATIVE_REPLY_MASK) == DP_AUX_NATIVE_REPLY_ACK ? r : -EIO;
}
static inline ssize_t drm_dp_dpcd_read(struct drm_dp_aux *aux, unsigned int off, void *buf, size_t n)
{
	return drm_dp_dpcd_access(aux, DP_AUX_NATIVE_READ, off, buf, n);
}
static inline ssize_t drm_dp_dpcd_write(struct drm_dp_aux *aux, unsigned int off, void *buf, size_t n)
{
	return drm_dp_dpcd_access(aux, DP_AUX_NATIVE_WRITE, off, buf, n);
}
static inline int drm_dp_dpcd_read_data(struct drm_dp_aux *aux, unsigned int off, void *buf, size_t n)
{
	ssize_t r = drm_dp_dpcd_read(aux, off, buf, n);

	return r < 0 ? (int)r : (size_t)r == n ? 0 : -EPROTO;
}
static inline int drm_dp_dpcd_write_data(struct drm_dp_aux *aux, unsigned int off, void *buf, size_t n)
{
	ssize_t r = drm_dp_dpcd_write(aux, off, buf, n);

	return r < 0 ? (int)r : (size_t)r == n ? 0 : -EPROTO;
}
static inline int drm_dp_dpcd_write_byte(struct drm_dp_aux *aux, unsigned int off, u8 v)
{
	return drm_dp_dpcd_write_data(aux, off, &v, 1);
}
static inline int drm_dp_read_dpcd_caps(struct drm_dp_aux *aux, u8 dpcd[DP_RECEIVER_CAP_SIZE])
{
	return drm_dp_dpcd_read_data(aux, DP_DPCD_REV, dpcd, DP_RECEIVER_CAP_SIZE);
}
static inline int drm_dp_dpcd_read_link_status(struct drm_dp_aux *aux, u8 st[DP_LINK_STATUS_SIZE])
{
	return drm_dp_dpcd_read_data(aux, DP_LANE0_1_STATUS, st, DP_LINK_STATUS_SIZE);
}
static inline u8 fk_lane_status(const u8 *st, int lane)
{
	return (st[DP_LANE0_1_STATUS - DP_LANE0_1_STATUS + (lane >> 1)] >> ((lane & 1) * 4)) & 0xf;
}
static inline bool drm_dp_clock_recovery_ok(const u8 st[DP_LINK_STATUS_SIZE], int lanes)
{
	for (int i = 0; i < lanes; i++)
		if (!(fk_lane_status(st, i) & DP_LANE_CR_DONE))
			return false;
	return true;
}
static inline bool drm_dp_channel_eq_ok(const u8 st[DP_LINK_STATUS_SIZE], int lanes)
{
	if (!(st[DP_LANE_ALIGN_STATUS_UPDATED - DP_LANE0_1_STATUS] & DP_INTERLANE_ALIGN_DONE))
		return false;
	for (int i = 0; i < lanes; i++)
		if ((fk_lane_status(st, i) & DP_CHANNEL_EQ_BITS) != DP_CHANNEL_EQ_BITS)
			return false;
	return true;
}
static inline u8 fk_adjust(const u8 *st, int lane)
{
	return (st[DP_ADJUST_REQUEST_LANE0_1 - DP_LANE0_1_STATUS + (lane >> 1)] >> ((lane & 1) * 4)) & 0xf;
}
static inline u8 drm_dp_get_adjust_request_voltage(const u8 st[DP_LINK_STATUS_SIZE], int lane)
{
	return (fk_adjust(st, lane) & 3) << DP_TRAIN_VOLTAGE_SWING_SHIFT;
}
static inline u8 drm_dp_get_adjust_request_pre_emphasis(const u8 st[DP_LINK_STATUS_SIZE], int lane)
{
	return ((fk_adjust(st, lane) >> 2) & 3) << DP_TRAIN_PRE_EMPHASIS_SHIFT;
}
static inline void drm_dp_link_train_clock_recovery_delay(const struct drm_dp_aux *a, const u8 *d) { }
static inline void drm_dp_link_train_channel_eq_delay(const struct drm_dp_aux *a, const u8 *d) { }
static inline u8 drm_dp_link_rate_to_bw_code(int rate) { return rate / 27000; }
static inline int drm_dp_bw_code_to_link_rate(u8 c) { return c * 27000; }
static inline int drm_dp_max_link_rate(const u8 d[DP_RECEIVER_CAP_SIZE])
{
	return drm_dp_bw_code_to_link_rate(d[DP_MAX_LINK_RATE]);
}
static inline u8 drm_dp_max_lane_count(const u8 d[DP_RECEIVER_CAP_SIZE])
{
	return d[DP_MAX_LANE_COUNT] & DP_MAX_LANE_COUNT_MASK;
}
static inline bool drm_dp_enhanced_frame_cap(const u8 d[DP_RECEIVER_CAP_SIZE])
{
	return d[DP_DPCD_REV] >= 0x11 && (d[DP_MAX_LANE_COUNT] & DP_ENHANCED_FRAME_CAP);
}
static inline bool drm_dp_tps3_supported(const u8 d[DP_RECEIVER_CAP_SIZE])
{
	return d[DP_DPCD_REV] >= 0x12 && (d[DP_MAX_LANE_COUNT] & DP_TPS3_SUPPORTED);
}
/* CEC over AUX (B0 only): nothing */
static inline void drm_dp_cec_register_connector(struct drm_dp_aux *a, struct drm_connector *c) { }
static inline void drm_dp_cec_unregister_connector(struct drm_dp_aux *a) { }
static inline void drm_dp_cec_set_edid(struct drm_dp_aux *a, const void *e) { }
static inline void drm_dp_cec_unset_edid(struct drm_dp_aux *a) { }
static inline void drm_dp_cec_irq(struct drm_dp_aux *a) { }

#endif

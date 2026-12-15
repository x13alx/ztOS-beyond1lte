// SPDX-License-Identifier: GPL-2.0-only
/*
 * fakehw.c: the DisplayPort link controller's register block and a DP sink,
 * faked for the host simulation of marche D3 (scripts/test-sim-dp-d3.sh).
 * Written for ztOS by x13alx, with Claude (Anthropic), 2026-12-12, ztOS 0.6.
 *
 * Every access is written to the log, one line each:
 *   W <offset> <value>   register write      R <offset>   register read
 *   GPIO <name> <dir|set> <v>   CLK on|off   PHY <op> [...]   PINCTRL actif
 * Register behaviour, as the drivers expect it of the hardware:
 *   0x0004 SW_RESET clears itself; 0x002c PLL_LOCK reads locked (bit 4);
 *   0x001c SST1_FUNCTION_EN: LH status (bit 5) follows LH on (bit 4);
 *   0x1004 AUX start: the transaction runs against the sink at once
 *   (request 0x1010, address-only 0x100c, data 0x1030/0x1040), then the bit
 *   clears; monitors 0x1018/0x101c read 0 (no error).
 * The sink: DPCD 1.2, HBR2, 4 lanes, enhanced framing, no TPS3. Training:
 * clock recovery needs swing level >= 1 (the first try at 0 asks for 1),
 * equalisation needs pre-emphasis >= 1 (the first try asks for 1). With
 * FK_SINK_NO_HBR2 set, clock recovery never locks at HBR2 (fallback to HBR).
 */
#include <stdarg.h>
#include "kstub.h"

static u32 regs[0x10000 / 4];
static u8 dpcd[0x1000];
static FILE *logf;
static int counting;
unsigned long fk_count;		/* accesses since fk_reset */
int fk_sink_no_hbr2;
struct workqueue_struct *system_wq, *system_dfl_wq;

void fk_log(const char *fmt, ...)
{
	va_list ap;

	if (!logf)
		return;
	va_start(ap, fmt);
	vfprintf(logf, fmt, ap);
	va_end(ap);
	if (fmt[strlen(fmt) - 1] != '\n')
		fputc('\n', logf);
}

static void hw(const char *fmt, ...)
{
	va_list ap;

	fk_count++;
	if (!logf)
		return;
	va_start(ap, fmt);
	vfprintf(logf, fmt, ap);
	va_end(ap);
	fputc('\n', logf);
}

void fk_reset(FILE *f)
{
	memset(regs, 0, sizeof(regs));
	memset(dpcd, 0, sizeof(dpcd));
	dpcd[0x000] = 0x12;		/* DPCD 1.2 */
	dpcd[0x001] = 0x14;		/* HBR2 */
	dpcd[0x002] = 0x84;		/* enhanced framing, 4 lanes, no TPS3 */
	dpcd[0x003] = 0x01;
	logf = f;
	fk_count = 0;
	counting = 1;
}

void *fk_base(void)
{
	return regs;
}

static unsigned int off_of(const volatile void *a)
{
	return (unsigned int)((const volatile char *)a - (const volatile char *)regs);
}

/* the sink's lane status after the last TRAINING_PATTERN_SET and LANEx_SET */
static void sink_status(void)
{
	int tps = dpcd[0x102] & 3, lanes = dpcd[0x101] & 0x1f, i;
	u8 lane = 0, adj = 0;
	bool all = true;

	if (tps == 1) {
		bool cr = !(fk_sink_no_hbr2 && dpcd[0x100] == 0x14);

		for (i = 0; i < lanes; i++)
			if ((dpcd[0x103 + i] & 3) < 1)
				cr = false;
		lane = cr ? 0x1 : 0x0;
		adj = 0x1;			/* swing 1, pre-emphasis 0 */
		all = false;
	} else if (tps == 2 || tps == 3) {
		bool eq = true;

		for (i = 0; i < lanes; i++)
			if (((dpcd[0x103 + i] >> 3) & 3) < 1)
				eq = false;
		lane = eq ? 0x7 : 0x1;
		adj = 0x1 | (1 << 2);		/* swing 1, pre-emphasis 1 */
		all = eq;
	} else {
		lane = 0x7;
	}
	dpcd[0x202] = lane | lane << 4;
	dpcd[0x203] = lane | lane << 4;
	dpcd[0x204] = all ? 0x01 : 0x00;
	dpcd[0x205] = 0;
	dpcd[0x206] = adj | adj << 4;
	dpcd[0x207] = adj | adj << 4;
}

static void aux_run(void)
{
	u32 req = regs[0x1010 / 4];
	unsigned int comm = req >> 28, addr = (req >> 8) & 0xfffff;
	unsigned int len = regs[0x100c / 4] ? 0 : (req & 0x3f) + 1, i;
	u8 buf[16] = { 0 };

	if (comm & 0x8) {			/* native */
		if (comm == 0x8) {		/* write */
			for (i = 0; i < len; i++)
				buf[i] = regs[0x1030 / 4 + i / 4] >> (8 * (i % 4));
			for (i = 0; i < len && addr + i < sizeof(dpcd); i++)
				dpcd[addr + i] = buf[i];
			sink_status();
		} else {			/* read */
			if (addr >= 0x202 && addr <= 0x207)
				sink_status();
			for (i = 0; i < len && addr + i < sizeof(dpcd); i++)
				buf[i] = dpcd[addr + i];
			for (i = 0; i < 4; i++)
				regs[0x1040 / 4 + i] = buf[4 * i] | buf[4 * i + 1] << 8 |
						       buf[4 * i + 2] << 16 | (u32)buf[4 * i + 3] << 24;
		}
	}
	/* I2C over AUX: acknowledged, reads give zeros */
}

u32 fk_readl(const volatile void *a)
{
	unsigned int o = off_of(a);
	u32 v = regs[o / 4];

	switch (o) {
	case 0x0000: v = 0x09820001; break;		/* a version word */
	case 0x0004: v &= ~1u; break;
	case 0x002c: v |= 1u << 4; break;
	case 0x001c: v = (v & ~(1u << 5)) | ((v >> 4 & 1) << 5); break;
	case 0x1004: v &= ~1u; break;
	case 0x1018: case 0x101c: v = 0; break;
	}
	hw("R %04x", o);
	return v;
}

void fk_writel(u32 v, volatile void *a)
{
	unsigned int o = off_of(a);

	hw("W %04x %08x", o, v);
	regs[o / 4] = v;
	if (o == 0x1004 && (v & 1))
		aux_run();
}

/* devices */
static struct clk the_clk;
static struct phy the_phy;
static struct pinctrl the_pinctrl;
static struct pinctrl_state the_state;
static struct gpio_desc gpios[3] = { { "aux-en" }, { "sbu-sel" }, { "port", 1 } };

void __iomem *devm_platform_ioremap_resource(struct platform_device *p, unsigned int i)
{
	return regs;
}
struct clk *devm_clk_get(struct device *d, const char *id) { return &the_clk; }
int clk_prepare_enable(struct clk *c) { hw("CLK on"); return 0; }
void clk_disable_unprepare(struct clk *c) { hw("CLK off"); }
struct gpio_desc *devm_gpiod_get(struct device *d, const char *id, int flags)
{
	for (int i = 0; i < 3; i++)
		if (!strcmp(gpios[i].name, id)) {
			if (flags & ~GPIOD_FLAGS_BIT_NONEXCLUSIVE)
				hw("GPIO %s get-flags %d", id, flags);
			return &gpios[i];
		}
	return ERR_PTR(-ENOENT);
}
int gpiod_get_value_cansleep(struct gpio_desc *g) { hw("GPIO %s get", g->name); return g->value; }
void gpiod_set_value_cansleep(struct gpio_desc *g, int v) { hw("GPIO %s set %d", g->name, v); }
int gpiod_direction_output(struct gpio_desc *g, int v) { hw("GPIO %s out %d", g->name, v); return 0; }
struct pinctrl *devm_pinctrl_get(struct device *d) { return &the_pinctrl; }
struct pinctrl_state *pinctrl_lookup_state(struct pinctrl *p, const char *n) { return &the_state; }
int pinctrl_select_state(struct pinctrl *p, struct pinctrl_state *s) { hw("PINCTRL actif"); return 0; }
struct phy *devm_phy_get(struct device *d, const char *n) { return &the_phy; }
int phy_init(struct phy *p) { hw("PHY init"); return 0; }
int phy_exit(struct phy *p) { hw("PHY exit"); return 0; }
int phy_power_on(struct phy *p) { hw("PHY on"); return 0; }
int phy_power_off(struct phy *p) { hw("PHY off"); return 0; }
int phy_configure(struct phy *p, union phy_configure_opts *o)
{
	struct phy_configure_opts_dp *d = &o->dp;

	if (d->set_rate || d->set_lanes)
		hw("PHY rate %u lanes %u", d->link_rate, d->lanes);
	if (d->set_voltages)
		hw("PHY drive %u/%u %u/%u", d->voltage[0], d->pre[0], d->voltage[1], d->pre[1]);
	return 0;
}
void *fk_bridge_alloc(size_t size, size_t offset, const struct drm_bridge_funcs *funcs)
{
	char *p = calloc(1, size);

	((struct drm_bridge *)(p + offset))->funcs = funcs;
	return p;
}

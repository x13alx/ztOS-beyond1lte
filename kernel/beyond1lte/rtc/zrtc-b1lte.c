// SPDX-License-Identifier: GPL-2.0
/*
 * zrtc-b1lte: the RTC of the S2MPS19 PMIC of the Galaxy S10 (beyond1lte) as
 * /dev/rtc0, with its alarm 0 and the PMIC interrupt. Path B of
 * docs/etudes/etude-rtc.md (section 6.2) and step A5 of docs/etudes/etude-alarme.md, first
 * form: an out-of-tree module, loaded by hand on a test BOOT (RTC=1 of
 * scripts/build-boot-b1lte.sh), never by udev.
 *
 * The PMIC sits behind the APM firmware (ACPM): each register access is one
 * message on channel 2 (speedy 0), exactly as kernel/beyond1lte/zacpm-b1lte.sh
 * does it from user space (same SRAM queues, same mailbox doorbell, polling,
 * no mailbox interrupt). The kernel ACPM stack of beyond0lte (exynos-acpm,
 * sec-acpm, rtc-s5m with an S2MPS19 table, Linux 7.2) was NOT ported: it
 * would take the APM away from zacpm-b1lte (touchscreen rails, DVFS, codec);
 * that is the later, single "route B" with the DVFS and the GPU.
 *
 * MODES (parameter "mode", fixed at load; one load per boot: alarmtimer takes
 * a reference on the module, rmmod is refused):
 *   dry     (default) NO hardware access at all: no ioremap, no APM, no PMIC,
 *           no pin; the PMIC is simulated in memory (time = system time, alarm
 *           fired by a work item, interrupt simulated). Every write the real
 *           driver would send is applied to the simulation and logged.
 *   read    ACPM reads only (SRAM and mailbox, never the PMIC): CTRL, UPDATE,
 *           CAPSEL, the time registers WITHOUT RUDR (last frozen time), INT2M,
 *           INTSRC_MASK, STATUS2, alarm 0. No alarm (feature cleared).
 *   rudr    + RUDR (bit 0 of UPDATE, masked update) before each time read:
 *           the live time. No alarm.
 *   alarme  + alarm 0 (A0SEC..A0YEAR, AUDR), INT2M bit RTCA0 and INTSRC_MASK
 *           bit PMIC (masked updates), the interrupt on gpa0-1 (its pin
 *           state "zrtc-irq" selected here only), INT1..INT7 read (they clear
 *           on read) in the interrupt thread only.
 *   ecrire_heure=1 (default 0): set_time may write SEC..YEAR then WUDR (mode
 *           rudr or alarme). With 0, set_time is refused: the RTC_SYSTOHC
 *           writes every ~11 min are refused too. Since ztOS 0.6 (line 1.7,
 *           decision of x13alx of 2026-12-14: ecrire_heure=1 and RTC_SYSTOHC
 *           kept) the launcher /usr/local/sbin/zrtc-b1lte passes 1 in the
 *           real mode; the module default stays 0.
 *           GUARD (0.6): the kernel's RTC_SYSTOHC tries again every second,
 *           for ever, after any error but -ENODEV, and each try makes the RTC
 *           core program the alarm again. After ZR_HEURE_ECHECS failed
 *           set_time in a row (APM busy or silent, write not confirmed), the
 *           time is no longer written until the next boot: -ENODEV, said
 *           once. A success puts the count back to 0.
 *
 * WHITELIST (zr_permis, checked before any access, in every mode):
 *   read   RTC 0x00-0x12 ; PMIC INT1..INT7 (0x00-0x06, alarme mode and its
 *          simulation only), INT2M 0x08, STATUS2 0x0f ; top INTSRC 0x01,
 *          INTSRC_MASK 0x02.
 *   update RTC UPDATE 0x02 with value = mask = RUDR, WUDR or AUDR ;
 *          SEC..YEAR 0x05-0x0b and A0SEC..A0YEAR 0x0c-0x12, mask 0xff ;
 *          PMIC INT2M 0x08 mask RTCA0 (bit 2) ; top INTSRC_MASK 0x02 mask
 *          PMIC (bit 0).
 *   NEVER: CTRL, WTSR_SMPL, CAPSEL, MSEC, OSCCTRL, alarm 1, INT1M..INT7M
 *   other than the RTCA0 bit, any regulator. An RTC whose CTRL or CAPSEL say
 *   "lost" (rtc19.c:716-717) is refused at probe: nothing registered.
 *
 * SOURCES ("l.N" = releves/06-live.dts, out of Git; Samsung k9820 a412cfa:
 * "rtc19.c:N" = drivers/rtc/rtc-s2mps19.c, "irq19.c:N" =
 * drivers/mfd/s2mps19_irq.c, "core19.c:N" = drivers/mfd/s2mps19_core.c,
 * "s2mp.h:N" = include/linux/mfd/samsung/rtc-s2mp.h, "rh:N" =
 * include/linux/mfd/samsung/s2mps19-regulator.h):
 *   ACPM: acpm_ipc reg 0x15900000/0x1000 and 0x02039000/0x30000, initdata
 *     0x7000 (l.8712-8723); s2mps19mfd acpm-ipc-channel 2, speedy 0
 *     (l.12101-12104); message layout and doorbells as zacpm-b1lte.sh.
 *   types: top 0, PMIC 1, RTC 2 (core19.c:40-42).
 *   RTC registers (s2mp.h:46-72), UPDATE bits RUDR 0, WUDR 1, AUDR 4,
 *     MODEL24, HOUR_PM 6, alarm enable bit 7 (s2mp.h:75-105).
 *   time coding: s2m_data_to_tm / s2m_tm_to_data (rtc19.c:85-121).
 *   read: RUDR then 1 ms (rtc19.c:123-191); write: 7 registers then WUDR
 *     (rtc19.c:193-222); alarm: A0 without enable bits, AUDR, then with
 *     enable bits, AUDR (rtc19.c:360-419, alarm_check true l.813); Samsung
 *     turns its time-overwrite workaround OFF on the S2MPS19
 *     (use_alarm_workaround false, rtc19.c:814): here the time is re-read
 *     after each alarm write and a drift is only logged.
 *   interrupt: INTSRC (top 0x01, PMIC bit 0) then INT1..INT7 (PMIC
 *     0x00-0x06), RTCA0 = INT2 bit 2, mask INT2M 0x08, INTSRC_MASK top 0x02,
 *     STATUS2 0x0f bit 2 (irq19.c:59-71, 185-233, 299-311; rh:27-50;
 *     s2mp.h:107); line gpa0-1, low level, one-shot thread
 *     (s2mps19,irq-gpio l.12107, m-pmic-irq l.300-307, irq19.c:316-318).
 *   Samsung writes the whole of UPDATE, INTxM and INTSRC_MASK; here only the
 *   one bit concerned is updated (masked update, like zacpm-b1lte).
 *
 * Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic),
 * 2026-12-06. Messages in ASCII (console without UTF-8).
 */

#include <linux/delay.h>
#include <linux/interrupt.h>
#include <linux/io.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/namei.h>
#include <linux/of.h>
#include <linux/pinctrl/consumer.h>
#include <linux/platform_device.h>
#include <linux/pm_wakeup.h>
#include <linux/rtc.h>
#include <linux/string.h>
#include <linux/timekeeping.h>
#include <linux/workqueue.h>

static char *mode = "dry";
module_param(mode, charp, 0444);
MODULE_PARM_DESC(mode, "dry (default, no hardware), read, rudr, alarme");
static bool ecrire_heure;
module_param(ecrire_heure, bool, 0444);
MODULE_PARM_DESC(ecrire_heure, "1: set_time writes SEC..YEAR then WUDR (default 0: refused)");

/* ACPM, as kernel/beyond1lte/zacpm-b1lte.sh (SRAM, MBOX, INITDATA, INTGR0..) */
#define ZR_SRAM_BASE	0x02039000u
#define ZR_SRAM_LO	0x3000u		/* the first three pages fault */
#define ZR_SRAM_SIZE	0x30000u
#define ZR_SRAM_HI	(ZR_SRAM_SIZE - 4)
#define ZR_MBOX_BASE	0x15900000u
#define ZR_MBOX_SIZE	0x1000u
#define ZR_INITDATA	0x7000u
#define ZR_INTGR0	0x08
#define ZR_INTCR1	0x20
#define ZR_INTSR1	0x28
#define ZR_CHANNEL	2
#define ZR_SPEEDY	0
#define ZR_SEQ_MIN	48		/* zacpm-b1lte uses 1..63 */
#define ZR_SEQ_MAX	63
#define ZR_LOCK		"zacpm-b1lte.lock"	/* /run/zacpm-b1lte.lock */
#define ZR_HEURE_ECHECS	3		/* failed set_time in a row before giving up */

#define ZR_F_READ	0
#define ZR_F_UPDATE	2
#define ZR_T_TOP	0
#define ZR_T_PMIC	1
#define ZR_T_RTC	2

/* RTC block, type 2 (s2mp.h:46-72) */
#define ZR_RTC_CTRL	0x00
#define ZR_RTC_WTSR	0x01
#define ZR_RTC_UPDATE	0x02
#define ZR_RTC_CAPSEL	0x03
#define ZR_RTC_SEC	0x05		/* MIN, HOUR, WEEK, DAY, MON, YEAR: 0x06-0x0b */
#define ZR_RTC_A0SEC	0x0c		/* .. A0YEAR 0x12 */
#define ZR_RUDR		0x01
#define ZR_WUDR		0x02
#define ZR_AUDR		0x10
#define ZR_BCD		0x01
#define ZR_MODEL24	0x02
#define ZR_HOUR_PM	0x40
#define ZR_ALARM_EN	0x80
/* PMIC, type 1 (rh:35-50) and top, type 0 (rh:27-32) */
#define ZR_PM_INT1	0x00		/* .. INT7 0x06, cleared on read */
#define ZR_PM_INT2	0x01
#define ZR_PM_INT2M	0x08
#define ZR_PM_STATUS2	0x0f
#define ZR_RTCA0	0x04		/* bit 2 of INT2, INT2M, STATUS2 */
#define ZR_TOP_INTSRC	0x01
#define ZR_TOP_SRCMASK	0x02
#define ZR_SRC_PMIC	0x01

enum zr_mode { ZR_DRY, ZR_LECTURE, ZR_RUDR_M, ZR_ALARME };
static const char *const zr_noms[] = { "dry", "read", "rudr", "alarme" };

struct zr {
	struct device *dev;
	struct rtc_device *rtc;
	struct mutex lock;
	enum zr_mode mode;
	void __iomem *sram;		/* SRAM + ZR_SRAM_LO */
	void __iomem *mbox;
	struct path run;
	bool run_pris;
	bool sram_bad;
	u32 txr, txf, txb, rxr, rxf, rxb, qlen, qsz;
	u8 seq;
	int irq;			/* alarme: the gpa0-1 interrupt; dry: 0 */
	bool irq_on;			/* interrupt enabled (or simulated) */
	bool reveil;			/* enable_irq_wake done at suspend */
	bool armee;			/* alarm 0 armed (enable bits) by us */
	u8 a0[7];			/* last alarm written, without enable bits */
	bool a0_ok;
	bool masques_pris;
	u8 int2m0, srcm0;		/* bits found at the first unmask */
	unsigned int tempete;
	unsigned long tempete_t;
	bool refus_dit, fige_dit;
	unsigned int heure_echecs;	/* failed set_time in a row */
	bool heure_coupee_dit;
	bool heure_muet;		/* set_time in progress: one summary line */
	/* simulation (dry) */
	u8 sim_rtc[0x1b], sim_pm[0x10], sim_top[3];
	time64_t sim_decal;		/* counter = system time + sim_decal */
	u8 sim_a0[7];
	bool sim_a0_ok;			/* alarm latched by AUDR */
	struct delayed_work sim_travail;
};

/* ---- whitelist ---- */

static bool zr_permis(int f, int t, int reg, u8 val, u8 m)
{
	if (f == ZR_F_READ) {
		switch (t) {
		case ZR_T_RTC:
			return reg >= ZR_RTC_CTRL && reg <= ZR_RTC_A0SEC + 6;
		case ZR_T_PMIC:
			return (reg >= ZR_PM_INT1 && reg <= ZR_PM_INT1 + 6) ||
			       reg == ZR_PM_INT2M || reg == ZR_PM_STATUS2;
		case ZR_T_TOP:
			return reg == ZR_TOP_INTSRC || reg == ZR_TOP_SRCMASK;
		}
		return false;
	}
	if (f != ZR_F_UPDATE || (val & ~m))
		return false;
	switch (t) {
	case ZR_T_RTC:
		if (reg == ZR_RTC_UPDATE)
			return val == m && (m == ZR_RUDR || m == ZR_WUDR || m == ZR_AUDR);
		if ((reg >= ZR_RTC_SEC && reg <= ZR_RTC_SEC + 6) ||
		    (reg >= ZR_RTC_A0SEC && reg <= ZR_RTC_A0SEC + 6))
			return m == 0xff;
		return false;
	case ZR_T_PMIC:
		return reg == ZR_PM_INT2M && m == ZR_RTCA0;
	case ZR_T_TOP:
		return reg == ZR_TOP_SRCMASK && m == ZR_SRC_PMIC;
	}
	return false;
}

/*
 * What the mode allows (dry is judged as alarme: it simulates what the real
 * driver would do). Reads: INT1..INT7 clear on read, so alarme only.
 */
static bool zr_mode_permet(struct zr *z, int f, int t, int reg, u8 m)
{
	bool alarme = z->mode == ZR_ALARME || z->mode == ZR_DRY;

	if (f == ZR_F_READ)
		return t != ZR_T_PMIC || reg > ZR_PM_INT1 + 6 || alarme;
	if (t == ZR_T_RTC && reg == ZR_RTC_UPDATE && m == ZR_RUDR)
		return z->mode != ZR_LECTURE;
	if ((t == ZR_T_RTC && reg >= ZR_RTC_SEC && reg <= ZR_RTC_SEC + 6) ||
	    (t == ZR_T_RTC && reg == ZR_RTC_UPDATE && m == ZR_WUDR))
		return ecrire_heure && z->mode != ZR_LECTURE;
	return alarme;
}

/* ---- simulation (dry): no hardware ---- */

static void zr_code(const struct rtc_time *t0, u8 *d)
{
	struct rtc_time c = *t0, n, *tm = &n;

	/* tm_wday recomputed: RTC_ALM_SET passes the caller's, unchecked */
	rtc_time64_to_tm(rtc_tm_to_time64(&c), &n);
	d[0] = tm->tm_sec;
	d[1] = tm->tm_min;
	d[2] = tm->tm_hour >= 12 ? tm->tm_hour | ZR_HOUR_PM : tm->tm_hour;
	d[3] = 1 << tm->tm_wday;
	d[4] = tm->tm_mday;
	d[5] = tm->tm_mon + 1;
	d[6] = tm->tm_year - 100;
}

static int zr_decode(const u8 *d, struct rtc_time *tm)
{
	u8 w = d[3] & 0x7f;

	memset(tm, 0, sizeof(*tm));
	tm->tm_sec = d[0] & 0x7f;
	tm->tm_min = d[1] & 0x7f;
	tm->tm_hour = d[2] & 0x1f;
	tm->tm_wday = w ? __fls(w) : 0;
	tm->tm_mday = d[4] & 0x1f;
	tm->tm_mon = (d[5] & 0x0f) - 1;
	tm->tm_year = (d[6] & 0x7f) + 100;
	if (!w)
		return -EINVAL;
	return rtc_valid_tm(tm);
}

static time64_t zr_sim_maintenant(struct zr *z)
{
	return ktime_get_real_seconds() + z->sim_decal;
}

static void zr_sim_init(struct zr *z)
{
	struct rtc_time tm;

	memset(z->sim_rtc, 0, sizeof(z->sim_rtc));
	memset(z->sim_pm, 0, sizeof(z->sim_pm));
	z->sim_rtc[ZR_RTC_CTRL] = ZR_MODEL24;
	z->sim_rtc[ZR_RTC_WTSR] = 0x93;		/* E3 of procedure-043 */
	z->sim_rtc[ZR_RTC_CAPSEL] = 0xf0;
	rtc_time64_to_tm(ktime_get_real_seconds(), &tm);
	zr_code(&tm, &z->sim_rtc[ZR_RTC_SEC]);
	memset(&z->sim_pm[0x07], 0xff, 7);	/* INT1M..INT7M as irq19.c:268-283 */
	z->sim_top[ZR_TOP_SRCMASK] = 0xff;	/* irq19.c:299 */
	z->sim_decal = 0;
	z->sim_a0_ok = false;
}

static void zr_sim_planifie(struct zr *z)
{
	struct rtc_time tm;
	time64_t t, n;
	s64 ms = 0;
	int i;

	if (!z->sim_a0_ok)
		return;
	for (i = 0; i < 7; i++)
		if (!(z->sim_a0[i] & ZR_ALARM_EN))
			return;
	if (zr_decode(z->sim_a0, &tm))
		return;
	t = rtc_tm_to_time64(&tm);
	n = zr_sim_maintenant(z);
	/*
	 * At the second boundary of the simulated clock, as the PMIC does, and
	 * computed again at every arming. Whole seconds from "now" came up to
	 * 1 s late: the RTC core, woken by something else, then saw the alarm
	 * time reached, expired the alarm itself and disarmed it before the
	 * simulated interrupt (phone, 2026-12-07).
	 */
	if (t > n)
		ms = (t - n) * 1000 - (s64)(ktime_get_real_ns() % NSEC_PER_SEC) / NSEC_PER_MSEC;
	mod_delayed_work(system_wq, &z->sim_travail, msecs_to_jiffies(ms > 0 ? ms : 0));
}

static int zr_sim(struct zr *z, int f, int t, int reg, u8 val, u8 m, u8 *out)
{
	u8 *r = t == ZR_T_RTC ? z->sim_rtc : t == ZR_T_PMIC ? z->sim_pm : z->sim_top;
	struct rtc_time tm;
	int i;

	if (f == ZR_F_READ) {
		if (t == ZR_T_TOP && reg == ZR_TOP_INTSRC) {
			r[reg] = 0;
			for (i = 0; i < 7; i++)
				if (z->sim_pm[ZR_PM_INT1 + i] & ~z->sim_pm[0x07 + i])
					r[reg] = ZR_SRC_PMIC;
		}
		*out = r[reg];
		if (t == ZR_T_PMIC && reg <= ZR_PM_INT1 + 6)
			r[reg] = 0;			/* cleared on read */
		return 0;
	}
	r[reg] = (r[reg] & ~m) | (val & m);
	if (t == ZR_T_RTC && reg == ZR_RTC_UPDATE) {
		if (r[reg] & ZR_RUDR) {
			rtc_time64_to_tm(zr_sim_maintenant(z), &tm);
			zr_code(&tm, &z->sim_rtc[ZR_RTC_SEC]);
		}
		if ((r[reg] & ZR_WUDR) && !zr_decode(&z->sim_rtc[ZR_RTC_SEC], &tm))
			z->sim_decal = rtc_tm_to_time64(&tm) - ktime_get_real_seconds();
		if (r[reg] & ZR_AUDR) {
			memcpy(z->sim_a0, &z->sim_rtc[ZR_RTC_A0SEC], 7);
			z->sim_a0_ok = true;
			zr_sim_planifie(z);
		}
		r[reg] &= ~(ZR_RUDR | ZR_WUDR | ZR_AUDR);	/* rtc19.c:224-228 */
	}
	return 0;
}

/* ---- ACPM (as zacpm-b1lte.sh: find_channel, consume_rx, send, acpm_call) ---- */

static int zr_srd(struct zr *z, u32 off, u32 *v)
{
	if (off < ZR_SRAM_LO || off > ZR_SRAM_HI || (off & 3)) {
		dev_err(z->dev, "SRAM offset 0x%08x outside [0x%x, 0x%x]: access refused\n",
			off, ZR_SRAM_LO, ZR_SRAM_HI);
		z->sram_bad = true;
		return -EFAULT;
	}
	*v = readl(z->sram + off - ZR_SRAM_LO);
	return 0;
}

static int zr_swr(struct zr *z, u32 off, u32 v)
{
	if (off < ZR_SRAM_LO || off > ZR_SRAM_HI || (off & 3)) {
		dev_err(z->dev, "SRAM offset 0x%08x outside [0x%x, 0x%x]: access refused\n",
			off, ZR_SRAM_LO, ZR_SRAM_HI);
		z->sram_bad = true;
		return -EFAULT;
	}
	writel(v, z->sram + off - ZR_SRAM_LO);
	return 0;
}

static int zr_canal(struct zr *z)
{
	u32 table, apmax, i, b, v, *p[8];
	static const u8 dec[8] = { 16, 20, 24, 40, 44, 48, 52, 56 };
	int k;

	if (zr_srd(z, ZR_INITDATA + 2 * 4, &table) || zr_srd(z, ZR_INITDATA + 6 * 4, &apmax))
		return -EFAULT;
	if (!apmax || apmax >= 32 || table < ZR_SRAM_LO || table >= ZR_SRAM_SIZE) {
		dev_err(z->dev, "no ACPM channel table at initdata 0x%x (table 0x%08x, %u channels)\n",
			ZR_INITDATA, table, apmax);
		return -ENODEV;
	}
	p[0] = &z->txr; p[1] = &z->txf; p[2] = &z->txb; p[3] = &z->rxr;
	p[4] = &z->rxf; p[5] = &z->rxb; p[6] = &z->qlen; p[7] = &z->qsz;
	for (i = 0; i < apmax; i++) {
		b = table + i * 72;
		if (zr_srd(z, b, &v))
			return -EFAULT;
		if ((v & 0xff) != ZR_CHANNEL)
			continue;
		for (k = 0; k < 8; k++)
			if (zr_srd(z, b + dec[k], p[k]))
				return -EFAULT;
		if (z->qlen < 2 || z->qlen > 256 || z->qsz < 16 || z->qsz > 256) {
			dev_err(z->dev, "channel %d unusable (q_len %u, size %u)\n",
				ZR_CHANNEL, z->qlen, z->qsz);
			return -ENODEV;
		}
		for (k = 0; k < 6; k++)
			if (*p[k] < ZR_SRAM_LO || *p[k] > ZR_SRAM_HI)
				goto hors;
		if (z->txb + z->qsz * z->qlen - 4 > ZR_SRAM_HI ||
		    z->rxb + z->qsz * z->qlen - 4 > ZR_SRAM_HI)
			goto hors;
		return 0;
	}
	dev_err(z->dev, "channel %d not among %u\n", ZR_CHANNEL, apmax);
	return -ENODEV;
hors:
	dev_err(z->dev, "channel %d: pointers or queues outside the SRAM\n", ZR_CHANNEL);
	return -ENODEV;
}

static int zr_vide_rx(struct zr *z, u8 seq, u32 *r1, bool *trouve)
{
	u32 f, r, i, w0;

	*trouve = false;
	if (zr_srd(z, z->rxf, &f) || zr_srd(z, z->rxr, &r))
		return -EFAULT;
	if (f >= z->qlen || r >= z->qlen) {
		dev_err(z->dev, "rx queue: indexes %u / %u for q_len %u\n", r, f, z->qlen);
		z->sram_bad = true;
		return -EFAULT;
	}
	for (i = r; i != f; i = (i + 1) % z->qlen) {
		if (zr_srd(z, z->rxb + z->qsz * i, &w0))
			return -EFAULT;
		if (seq && ((w0 >> 16) & 0x3f) == seq) {
			if (zr_srd(z, z->rxb + z->qsz * i + 4, r1))
				return -EFAULT;
			*trouve = true;
		}
	}
	if (r != f && zr_swr(z, z->rxr, f))
		return -EFAULT;
	writel(BIT(ZR_CHANNEL), z->mbox + ZR_INTCR1);
	return 0;
}

static int zr_envoie(struct zr *z, u32 w0, u32 w1)
{
	u32 f, n, v, b;
	int k = 0;

	if (zr_srd(z, z->txf, &f))
		return -EFAULT;
	if (f >= z->qlen) {
		dev_err(z->dev, "tx queue: index %u for q_len %u\n", f, z->qlen);
		z->sram_bad = true;
		return -EFAULT;
	}
	n = (f + 1) % z->qlen;
	for (;;) {
		if (zr_srd(z, z->txr, &v))
			return -EFAULT;
		if (v != n)
			break;
		if (++k > 20)
			return -EBUSY;
		usleep_range(1000, 1100);
	}
	b = z->txb + z->qsz * f;
	if (zr_swr(z, b, w0) || zr_swr(z, b + 4, w1) || zr_swr(z, b + 8, 0) ||
	    zr_swr(z, b + 12, 0) || zr_swr(z, z->txf, n))
		return -EFAULT;
	writel(BIT(ZR_CHANNEL) << 16, z->mbox + ZR_INTGR0);
	return 0;
}

static int zr_appel(struct zr *z, u32 w0, u32 w1, u32 *r1)
{
	u32 p, rr, rf;
	bool trouve;
	int t, k;

	for (t = 0; t < 3; t++) {
		if (zr_vide_rx(z, 0, r1, &trouve))
			return -EFAULT;
		z->seq = z->seq >= ZR_SEQ_MAX || z->seq < ZR_SEQ_MIN ? ZR_SEQ_MIN : z->seq + 1;
		w0 = (w0 & ~(0x3fu << 16)) | (u32)z->seq << 16;
		if (zr_envoie(z, w0, w1)) {
			if (z->sram_bad)
				return -EFAULT;
			usleep_range(2000, 2200);
			continue;
		}
		for (k = 0; k < 600; k++) {
			p = readl(z->mbox + ZR_INTSR1) & BIT(ZR_CHANNEL);
			if (zr_srd(z, z->rxr, &rr) || zr_srd(z, z->rxf, &rf))
				return -EFAULT;
			if (p || rr != rf) {
				if (zr_vide_rx(z, z->seq, r1, &trouve))
					return -EFAULT;
				if (trouve)
					return 0;
			}
			usleep_range(1000, 1100);
		}
	}
	return -ETIMEDOUT;
}

/* zr_xfer: one PMIC access; the only way to the PMIC, real or simulated */
static int zr_xfer(struct zr *z, int f, int t, int reg, u8 val, u8 m, u8 *out)
{
	u32 w0, w1, r1 = 0;
	u8 lu = 0;
	int ret;

	if (!zr_permis(f, t, reg, val, m)) {
		dev_err(z->dev, "type %d reg 0x%02x function %d value 0x%02x mask 0x%02x outside the whitelist: REFUSED, no access\n",
			t, reg, f, val, m);
		return -EPERM;
	}
	if (!zr_mode_permet(z, f, t, reg, m)) {
		dev_warn(z->dev, "mode %s: type %d reg 0x%02x %s 0x%02x/0x%02x: not sent (would write)\n",
			 zr_noms[z->mode], t, reg, f == ZR_F_READ ? "read" : "update", val, m);
		return -EPERM;
	}
	if (z->mode == ZR_DRY) {
		if (f == ZR_F_UPDATE && !(t == ZR_T_RTC && reg == ZR_RTC_UPDATE && m == ZR_RUDR))
			dev_info(z->dev, "simulation: would write type %d reg 0x%02x value 0x%02x mask 0x%02x\n",
				 t, reg, val, m);
		ret = zr_sim(z, f, t, reg, val, m, &lu);
		if (out)
			*out = lu;
		return ret;
	}
	w0 = (ZR_SPEEDY & 0xf) << 12 | (t & 0xf) << 8 | (reg & 0xff);
	w1 = (f & 0xff) | (u32)val << 8 | (u32)m << 16;
	ret = zr_appel(z, w0, w1, &r1);
	if (ret) {
		dev_err(z->dev, "no answer from the APM (type %d reg 0x%02x): %d\n", t, reg, ret);
		return ret;
	}
	if (f == ZR_F_UPDATE && !(t == ZR_T_RTC && reg == ZR_RTC_UPDATE && m == ZR_RUDR)) {
		if (z->heure_muet)
			dev_dbg(z->dev, "written: type %d reg 0x%02x value 0x%02x mask 0x%02x (seq %u)\n",
				t, reg, val, m, z->seq);
		else
			dev_info(z->dev, "written: type %d reg 0x%02x value 0x%02x mask 0x%02x (seq %u)\n",
				 t, reg, val, m, z->seq);
	}
	if ((r1 >> 24) & 0xff) {
		dev_err(z->dev, "the APM returns %u (type %d reg 0x%02x)\n", (r1 >> 24) & 0xff, t, reg);
		return -EIO;
	}
	if (out)
		*out = (r1 >> 8) & 0xff;
	return 0;
}

static int zr_lit(struct zr *z, int t, int reg, u8 *v)
{
	return zr_xfer(z, ZR_F_READ, t, reg, 0, 0, v);
}

static int zr_maj(struct zr *z, int t, int reg, u8 val, u8 m)
{
	return zr_xfer(z, ZR_F_UPDATE, t, reg, val, m, NULL);
}

/*
 * The other user of the APM channel is zacpm-b1lte (mkdir lock in /run):
 * wait while it holds it, 5 s at most, as it does itself. /run was resolved
 * at probe (insmod's root); a kernel thread's root is not the system's.
 */
static bool zr_occupe;
module_param_named(occupe, zr_occupe, bool, 0444);
MODULE_PARM_DESC(occupe, "Y while this module is in an APM operation (read by zacpm-b1lte)");

/*
 * 0.6 (shell 12, veille ; revue du shell 13, défaut 1, demandé par le
 * shell 11) : the lock alone left a window (zacpm could take it between our
 * look and our first command). Each side now posts its mark, THEN reads the
 * other's: zacpm takes /run/zacpm-b1lte.lock, then reads occupe; we set
 * occupe (with a full barrier), then look at the lock. Whoever sees the
 * other backs off (100 ms, as zacpm), so both are never in channel 2 at
 * once. occupe stays Y until zr_rend(), at the end of the operation.
 */
static int zr_verrou(struct zr *z)
{
	struct path p;
	int i;

	if (z->mode == ZR_DRY)
		return 0;
	for (i = 0; i <= 50; i++) {
		WRITE_ONCE(zr_occupe, true);
		smp_mb();
		if (vfs_path_lookup(z->run.dentry, z->run.mnt, ZR_LOCK, 0, &p))
			return 0;	/* no lock: ours until zr_rend() */
		path_put(&p);
		WRITE_ONCE(zr_occupe, false);
		if (i < 50)
			msleep(100);
	}
	dev_warn(z->dev, "/run/" ZR_LOCK " held for 5 s: given up\n");
	return -EBUSY;
}

/* the end of an operation begun by zr_verrou(): zacpm may go */
static void zr_rend(struct zr *z)
{
	smp_mb();
	WRITE_ONCE(zr_occupe, false);
}

/* ---- time and alarm ---- */

static int zr_heure(struct zr *z, u8 *d)
{
	int i, ret;

	if (z->mode != ZR_LECTURE) {
		ret = zr_maj(z, ZR_T_RTC, ZR_RTC_UPDATE, ZR_RUDR, ZR_RUDR);
		if (ret)
			return ret;
		usleep_range(2000, 2200);	/* rtc19.c:156 waits 1 ms, zacpm 2 ms */
	} else if (!z->fige_dit) {
		dev_info(z->dev, "mode read: no RUDR, the time read is the last frozen one\n");
		z->fige_dit = true;
	}
	for (i = 0; i < 7; i++) {
		ret = zr_lit(z, ZR_T_RTC, ZR_RTC_SEC + i, &d[i]);
		if (ret)
			return ret;
	}
	return 0;
}

static int zr_read_time(struct device *dev, struct rtc_time *tm)
{
	struct zr *z = dev_get_drvdata(dev);
	u8 d[7];
	int ret;

	mutex_lock(&z->lock);
	ret = zr_verrou(z);
	if (!ret)
		ret = zr_heure(z, d);
	zr_rend(z);
	mutex_unlock(&z->lock);
	if (ret)
		return ret;
	ret = zr_decode(d, tm);
	if (ret)
		dev_err(dev, "invalid time registers %7ph\n", d);
	return ret;
}

static int zr_set_time(struct device *dev, struct rtc_time *tm)
{
	struct zr *z = dev_get_drvdata(dev);
	u8 d[7], l[7];
	struct rtc_time lu;
	time64_t e;
	int i, ret;

	if (!ecrire_heure || z->mode == ZR_LECTURE) {
		if (!z->refus_dit)
			dev_info(dev, "set_time refused (ecrire_heure=0 or mode read): the RTC is written by zclock-b1lte; RTC_SYSTOHC refused too (logged once)\n");
		z->refus_dit = true;
		/*
		 * -ENODEV, not -EPERM: on any other error the kernel's RTC_SYSTOHC
		 * (sync_hw_clock, kernel/time/ntp.c) tries again every second, for
		 * ever, and each rtc_set_time() makes the RTC core program the
		 * alarm again (drivers/rtc/interface.c): 16 alarm writes a second
		 * while an alarm is armed (phone, 2026-12-07).
		 */
		return -ENODEV;
	}
	if (tm->tm_year < 126 || tm->tm_year > 199) {
		dev_warn(dev, "set_time: year %d outside 2026-2099: nothing written\n", tm->tm_year + 1900);
		/* -ENODEV for the same reason as above: no retry every second */
		return -ENODEV;
	}
	zr_code(tm, d);
	mutex_lock(&z->lock);
	if (z->heure_echecs >= ZR_HEURE_ECHECS) {
		if (!z->heure_coupee_dit)
			dev_err(dev, "set_time: %u failures in a row: THE TIME IS NO LONGER WRITTEN until the next boot (logged once)\n",
				z->heure_echecs);
		z->heure_coupee_dit = true;
		mutex_unlock(&z->lock);
		return -ENODEV;
	}
	ret = zr_verrou(z);
	z->heure_muet = true;
	for (i = 0; !ret && i < 7; i++)
		ret = zr_maj(z, ZR_T_RTC, ZR_RTC_SEC + i, d[i], 0xff);
	if (!ret)
		ret = zr_maj(z, ZR_T_RTC, ZR_RTC_UPDATE, ZR_WUDR, ZR_WUDR);
	z->heure_muet = false;
	if (!ret) {
		usleep_range(2000, 2200);
		ret = zr_heure(z, l);
	}
	e = rtc_tm_to_time64(tm);
	if (!ret && (zr_decode(l, &lu) || abs(rtc_tm_to_time64(&lu) - e) > 2)) {
		dev_err(dev, "set_time: read back %7ph: WRITE NOT CONFIRMED\n", l);
		ret = -EIO;
	}
	if (ret) {
		z->heure_echecs++;
		dev_warn(dev, "set_time: failure %u of %u in a row (%d)\n", z->heure_echecs, ZR_HEURE_ECHECS, ret);
	} else {
		z->heure_echecs = 0;
		dev_info(dev, "time written: %ptR UTC (SEC..YEAR %7ph, WUDR), read back %7ph\n", tm, d, l);
	}
	zr_rend(z);
	mutex_unlock(&z->lock);
	return ret;
}

/* time drift after an alarm write (the defect of rtc19.c:224-228): logged only */
static void zr_controle_heure(struct zr *z)
{
	struct rtc_time tm;
	time64_t d;
	u8 l[7];

	if (zr_heure(z, l) || zr_decode(l, &tm)) {
		dev_warn(z->dev, "alarm: time not read back after the write\n");
		return;
	}
	d = rtc_tm_to_time64(&tm) - (z->mode == ZR_DRY ? zr_sim_maintenant(z) : ktime_get_real_seconds());
	if (abs(d) > 2)
		dev_warn(z->dev, "alarm: the RTC now differs by %lld s from the system time (time overwritten? rtc19.c:224-228): NOT corrected\n",
			 (long long)d);
}

static int zr_ecrit_a0(struct zr *z, bool en)
{
	int i, ret = 0;

	for (i = 0; !ret && i < 7; i++)
		ret = zr_maj(z, ZR_T_RTC, ZR_RTC_A0SEC + i,
			     en ? z->a0[i] | ZR_ALARM_EN : z->a0[i], 0xff);
	if (!ret)
		ret = zr_maj(z, ZR_T_RTC, ZR_RTC_UPDATE, ZR_AUDR, ZR_AUDR);
	if (!ret)
		usleep_range(2000, 2200);
	return ret;
}

/* unmask (on) or put back as found (off) INT2M.RTCA0 and INTSRC_MASK.PMIC */
static int zr_masques(struct zr *z, bool on)
{
	u8 v;
	int ret;

	if (on) {
		if (!z->masques_pris) {
			ret = zr_lit(z, ZR_T_PMIC, ZR_PM_INT2M, &v);
			if (ret)
				return ret;
			z->int2m0 = v & ZR_RTCA0;
			ret = zr_lit(z, ZR_T_TOP, ZR_TOP_SRCMASK, &v);
			if (ret)
				return ret;
			z->srcm0 = v & ZR_SRC_PMIC;
			z->masques_pris = true;
		}
		ret = zr_maj(z, ZR_T_PMIC, ZR_PM_INT2M, 0, ZR_RTCA0);
		if (!ret)
			ret = zr_maj(z, ZR_T_TOP, ZR_TOP_SRCMASK, 0, ZR_SRC_PMIC);
		if (!ret && !z->irq_on) {
			if (z->irq > 0)
				enable_irq(z->irq);
			z->irq_on = true;
		}
		return ret;
	}
	if (z->irq_on) {
		if (z->irq > 0)
			disable_irq_nosync(z->irq);	/* never wait for our own thread */
		z->irq_on = false;
	}
	if (!z->masques_pris)
		return 0;
	ret = zr_maj(z, ZR_T_PMIC, ZR_PM_INT2M, z->int2m0, ZR_RTCA0);
	if (!ret)
		ret = zr_maj(z, ZR_T_TOP, ZR_TOP_SRCMASK, z->srcm0, ZR_SRC_PMIC);
	if (!ret)
		z->masques_pris = false;	/* put back: read again at the next unmask */
	return ret;
}

static int zr_desarme(struct zr *z)
{
	int ret = 0;

	if (z->armee && z->a0_ok) {
		ret = zr_ecrit_a0(z, false);
		if (!ret)
			z->armee = false;
	}
	return ret;
}

static int zr_read_alarm(struct device *dev, struct rtc_wkalrm *a)
{
	struct zr *z = dev_get_drvdata(dev);
	u8 d[7], s = 0;
	int i, ret;

	mutex_lock(&z->lock);
	ret = zr_verrou(z);
	if (!ret && z->mode != ZR_LECTURE) {
		ret = zr_maj(z, ZR_T_RTC, ZR_RTC_UPDATE, ZR_RUDR, ZR_RUDR);	/* rtc19.c:299 */
		usleep_range(2000, 2200);
	}
	for (i = 0; !ret && i < 7; i++)
		ret = zr_lit(z, ZR_T_RTC, ZR_RTC_A0SEC + i, &d[i]);
	if (!ret)
		ret = zr_lit(z, ZR_T_PMIC, ZR_PM_STATUS2, &s);
	if (!ret) {
		a->enabled = z->armee && z->irq_on;
		a->pending = !!(s & ZR_RTCA0);
	}
	zr_rend(z);
	mutex_unlock(&z->lock);
	if (ret)
		return ret;
	zr_decode(d, &a->time);		/* an invalid alarm is checked by the core */
	return 0;
}

static int zr_set_alarm(struct device *dev, struct rtc_wkalrm *a)
{
	struct zr *z = dev_get_drvdata(dev);
	int ret;

	if (z->mode != ZR_ALARME && z->mode != ZR_DRY)
		return -EPERM;
	if (a->time.tm_year < 100 || a->time.tm_year > 199)
		return -EINVAL;
	mutex_lock(&z->lock);
	ret = zr_verrou(z);
	if (!ret) {
		zr_code(&a->time, z->a0);
		z->a0_ok = true;
		dev_info(dev, "alarm 0: %ptR UTC, %s\n", &a->time, a->enabled ? "armed" : "not armed");
		/* rtc19.c:377-405: without the enable bits, AUDR; then with them, AUDR */
		ret = zr_ecrit_a0(z, false);
		z->armee = false;
	}
	if (!ret && a->enabled) {
		ret = zr_ecrit_a0(z, true);
		if (!ret)
			z->armee = true;
	}
	if (!ret)
		zr_controle_heure(z);
	if (!ret)
		ret = zr_masques(z, a->enabled);
	zr_rend(z);
	mutex_unlock(&z->lock);
	return ret;
}

static int zr_alarm_irq_enable(struct device *dev, unsigned int en)
{
	struct zr *z = dev_get_drvdata(dev);
	int ret;

	if (z->mode != ZR_ALARME && z->mode != ZR_DRY)
		return -EPERM;
	mutex_lock(&z->lock);
	ret = zr_verrou(z);
	if (!ret && en) {
		if (!z->armee && z->a0_ok) {
			ret = zr_ecrit_a0(z, true);
			if (!ret)
				z->armee = true;
		}
		if (!ret)
			ret = zr_masques(z, true);
	} else if (!ret) {
		/* unlike Samsung, the alarm is also disarmed: never left armed */
		ret = zr_masques(z, false);
		if (!ret)
			ret = zr_desarme(z);
	}
	zr_rend(z);
	mutex_unlock(&z->lock);
	return ret;
}

static const struct rtc_class_ops zr_ops = {
	.read_time = zr_read_time,
	.set_time = zr_set_time,
	.read_alarm = zr_read_alarm,
	.set_alarm = zr_set_alarm,
	.alarm_irq_enable = zr_alarm_irq_enable,
};

/* ---- interrupt ---- */

/* the RTC has reached alarm 0 (1 s of margin): RTCA0 is not a stale flag */
static bool zr_echue(struct zr *z)
{
	struct rtc_time tm, ta;
	u8 l[7];

	if (!z->a0_ok || zr_decode(z->a0, &ta) || zr_heure(z, l) || zr_decode(l, &tm))
		return false;
	return rtc_tm_to_time64(&tm) + 1 >= rtc_tm_to_time64(&ta);
}

static irqreturn_t zr_irq(int irq, void *data)
{
	struct zr *z = data;
	u8 src = 0, v[7] = { 0 };
	bool a0 = false;
	int i, ret;

	mutex_lock(&z->lock);
	ret = zr_verrou(z);
	if (!ret)
		ret = zr_lit(z, ZR_T_TOP, ZR_TOP_INTSRC, &src);
	for (i = 0; !ret && (src & ZR_SRC_PMIC) && i < 7; i++)
		ret = zr_lit(z, ZR_T_PMIC, ZR_PM_INT1 + i, &v[i]);	/* cleared on read */
	dev_info(z->dev, "interrupt: INTSRC 0x%02x, INT1..INT7 %7ph%s\n", src, v,
		 ret ? " (read incomplete)" : "");
	a0 = !ret && (v[ZR_PM_INT2] & ZR_RTCA0) && z->armee;
	if (a0 && !zr_echue(z)) {
		dev_warn(z->dev, "RTCA0 before the alarm time (an old flag?): ignored\n");
		a0 = false;
	}
	if (a0) {
		z->tempete = 0;
		/* one alarm, one interrupt: disarmed and masks put back */
		zr_masques(z, false);
		zr_desarme(z);
	} else if (z->irq_on) {
		if (time_after(jiffies, z->tempete_t + HZ)) {
			z->tempete = 0;
			z->tempete_t = jiffies;
		}
		if (++z->tempete > 10) {
			dev_err(z->dev, "STORM: 10 interrupts in 1 s without RTCA0: interrupt off, masks put back\n");
			zr_masques(z, false);
		}
	}
	zr_rend(z);
	mutex_unlock(&z->lock);
	if (a0) {
		dev_info(z->dev, "alarm 0 received%s\n", z->mode == ZR_DRY ? " (simulation)" : "");
		rtc_update_irq(z->rtc, 1, RTC_IRQF | RTC_AF);
		pm_wakeup_event(z->dev, 500);
	}
	return IRQ_HANDLED;
}

/* dry: the simulated PMIC reaches the alarm time */
static void zr_sim_travail(struct work_struct *w)
{
	struct zr *z = container_of(to_delayed_work(w), struct zr, sim_travail);
	struct rtc_time tm;
	bool ligne = false;

	mutex_lock(&z->lock);
	if (z->sim_a0_ok && !zr_decode(z->sim_a0, &tm) &&
	    zr_sim_maintenant(z) >= rtc_tm_to_time64(&tm)) {
		z->sim_pm[ZR_PM_INT2] |= ZR_RTCA0;
		z->sim_pm[ZR_PM_STATUS2] |= ZR_RTCA0;
		z->sim_a0_ok = false;
		ligne = !(z->sim_pm[ZR_PM_INT2M] & ZR_RTCA0) &&
			!(z->sim_top[ZR_TOP_SRCMASK] & ZR_SRC_PMIC) && z->irq_on;
	}
	mutex_unlock(&z->lock);
	if (ligne)
		zr_irq(0, z);
}

/* ---- probe ---- */

static int zr_releve(struct zr *z)
{
	u8 c, w, u, k, m = 0, s = 0, st = 0, a[7], d[7];
	struct rtc_time tm;
	int i, ret;

	ret = zr_lit(z, ZR_T_RTC, ZR_RTC_CTRL, &c) ?: zr_lit(z, ZR_T_RTC, ZR_RTC_WTSR, &w) ?:
	      zr_lit(z, ZR_T_RTC, ZR_RTC_UPDATE, &u) ?: zr_lit(z, ZR_T_RTC, ZR_RTC_CAPSEL, &k);
	if (ret)
		return ret;
	dev_info(z->dev, "RTC: CTRL 0x%02x, WTSR_SMPL 0x%02x, UPDATE 0x%02x, CAPSEL 0x%02x\n", c, w, u, k);
	if ((c & (ZR_MODEL24 | ZR_BCD)) != ZR_MODEL24 || (k & 0xf0) != 0xf0) {
		dev_err(z->dev, "RTC LOST or not initialised (CTRL 0x%02x, CAPSEL 0x%02x): STOP, nothing written, nothing registered\n",
			c, k);
		return -ENODEV;
	}
	ret = zr_lit(z, ZR_T_PMIC, ZR_PM_INT2M, &m) ?: zr_lit(z, ZR_T_TOP, ZR_TOP_SRCMASK, &s) ?:
	      zr_lit(z, ZR_T_PMIC, ZR_PM_STATUS2, &st);
	for (i = 0; !ret && i < 7; i++)
		ret = zr_lit(z, ZR_T_RTC, ZR_RTC_A0SEC + i, &a[i]);
	if (ret)
		return ret;
	dev_info(z->dev, "PMIC: INT2M 0x%02x, INTSRC_MASK 0x%02x, STATUS2 0x%02x; alarm 0 found %7ph\n",
		 m, s, st, a);
	ret = zr_heure(z, d);
	if (ret)
		return ret;
	if (zr_decode(d, &tm))
		dev_warn(z->dev, "time registers %7ph invalid\n", d);
	else
		dev_info(z->dev, "time %ptR UTC (%s)\n", &tm,
			 z->mode == ZR_LECTURE ? "FROZEN, without RUDR" : "RUDR");
	return 0;
}

static void zr_fin(struct zr *z)
{
	mutex_lock(&z->lock);
	if (z->mode != ZR_DRY && zr_verrou(z))
		dev_err(z->dev, "end: APM busy, alarm and masks NOT put back\n");
	else if (z->irq_on || z->armee) {
		zr_masques(z, false);
		zr_desarme(z);
	}
	zr_rend(z);
	mutex_unlock(&z->lock);
}

static void zr_run_put(void *data)
{
	path_put(data);
}

static int zr_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct pinctrl *pc;
	struct pinctrl_state *ps;
	struct resource *rs, *rm;
	struct zr *z;
	u32 v[3];
	int i, ret;

	z = devm_kzalloc(dev, sizeof(*z), GFP_KERNEL);
	if (!z)
		return -ENOMEM;
	for (i = 0; i < 4 && strcmp(mode, zr_noms[i]); i++)
		;
	if (i == 4) {
		dev_err(dev, "mode \"%s\" unknown (dry, read, rudr, alarme)\n", mode);
		return -EINVAL;
	}
	z->mode = i;
	z->dev = dev;
	mutex_init(&z->lock);
	platform_set_drvdata(pdev, z);

	if (of_property_read_u32(dev->of_node, "ztos,acpm-channel", &v[0]) ||
	    of_property_read_u32(dev->of_node, "ztos,speedy-channel", &v[1]) ||
	    of_property_read_u32(dev->of_node, "ztos,initdata", &v[2]) ||
	    v[0] != ZR_CHANNEL || v[1] != ZR_SPEEDY || v[2] != ZR_INITDATA) {
		dev_err(dev, "device tree: channel, speedy or initdata other than 2, 0, 0x7000\n");
		return -EINVAL;
	}
	if (z->mode == ZR_DRY) {
		zr_sim_init(z);
	} else {
		rs = platform_get_resource_byname(pdev, IORESOURCE_MEM, "sram");
		rm = platform_get_resource_byname(pdev, IORESOURCE_MEM, "mbox");
		if (!rs || !rm || rs->start != ZR_SRAM_BASE + ZR_SRAM_LO ||
		    resource_size(rs) != ZR_SRAM_SIZE - ZR_SRAM_LO ||
		    rm->start != ZR_MBOX_BASE || resource_size(rm) != ZR_MBOX_SIZE) {
			dev_err(dev, "device tree: sram or mbox other than 0x%x/0x%x, 0x%x/0x%x\n",
				ZR_SRAM_BASE + ZR_SRAM_LO, ZR_SRAM_SIZE - ZR_SRAM_LO,
				ZR_MBOX_BASE, ZR_MBOX_SIZE);
			return -EINVAL;
		}
		/* plain devm_ioremap (not the _resource variant): no busy region,
		 * /dev/mem stays open to zacpm-b1lte */
		z->sram = devm_ioremap(dev, rs->start, resource_size(rs));
		z->mbox = devm_ioremap(dev, rm->start, resource_size(rm));
		if (!z->sram || !z->mbox)
			return -ENOMEM;
		ret = kern_path("/run", LOOKUP_DIRECTORY, &z->run);
		if (ret) {
			dev_err(dev, "/run not found (%d): the zacpm-b1lte lock cannot be honoured\n", ret);
			return ret;
		}
		ret = devm_add_action_or_reset(dev, zr_run_put, &z->run);
		if (ret)
			return ret;
		mutex_lock(&z->lock);
		ret = zr_verrou(z);
		if (!ret)
			ret = zr_canal(z);
		zr_rend(z);
		mutex_unlock(&z->lock);
		if (ret)
			return ret;
	}
	mutex_lock(&z->lock);
	ret = zr_verrou(z);
	if (!ret)
		ret = zr_releve(z);
	zr_rend(z);
	mutex_unlock(&z->lock);
	if (ret)
		return ret;

	INIT_DELAYED_WORK(&z->sim_travail, zr_sim_travail);
	if (z->mode == ZR_ALARME) {
		pc = devm_pinctrl_get(dev);
		ps = IS_ERR(pc) ? NULL : pinctrl_lookup_state(pc, "zrtc-irq");
		if (IS_ERR_OR_NULL(ps) || pinctrl_select_state(pc, ps)) {
			dev_err(dev, "pin state zrtc-irq (gpa0-1) not applied\n");
			return -EINVAL;
		}
		z->irq = platform_get_irq(pdev, 0);
		if (z->irq < 0)
			return z->irq;
		ret = devm_request_threaded_irq(dev, z->irq, NULL, zr_irq,
						IRQF_ONESHOT | IRQF_NO_AUTOEN, "zrtc-b1lte", z);
		if (ret)
			return ret;
	}

	z->rtc = devm_rtc_allocate_device(dev);
	if (IS_ERR(z->rtc))
		return PTR_ERR(z->rtc);
	z->rtc->ops = &zr_ops;
	z->rtc->range_min = RTC_TIMESTAMP_BEGIN_2000;
	z->rtc->range_max = RTC_TIMESTAMP_END_2099;
	clear_bit(RTC_FEATURE_UPDATE_INTERRUPT, z->rtc->features);
	if (z->mode == ZR_ALARME || z->mode == ZR_DRY)
		device_init_wakeup(dev, true);
	else
		clear_bit(RTC_FEATURE_ALARM, z->rtc->features);
	ret = devm_rtc_register_device(z->rtc);
	if (ret) {
		device_init_wakeup(dev, false);
		return ret;
	}
	dev_info(dev, "mode %s, ecrire_heure=%d: %s\n", zr_noms[z->mode], ecrire_heure,
		 z->mode == ZR_DRY ? "SIMULATION, no hardware access" :
		 z->mode == ZR_LECTURE ? "ACPM reads only, no PMIC write" :
		 z->mode == ZR_RUDR_M ? "RUDR only (bit 0 of UPDATE)" :
		 "alarm 0, INT2M.RTCA0, INTSRC_MASK.PMIC, interrupt gpa0-1");
	return 0;
}

static void zr_remove(struct platform_device *pdev)
{
	struct zr *z = platform_get_drvdata(pdev);

	zr_fin(z);
	cancel_delayed_work_sync(&z->sim_travail);
	device_init_wakeup(&pdev->dev, false);
}

static void zr_shutdown(struct platform_device *pdev)
{
	zr_fin(platform_get_drvdata(pdev));
}

static int zr_suspend(struct device *dev)
{
	struct zr *z = dev_get_drvdata(dev);

	if (z->irq > 0 && z->irq_on && device_may_wakeup(dev) && !enable_irq_wake(z->irq))
		z->reveil = true;
	return 0;
}

static int zr_resume(struct device *dev)
{
	struct zr *z = dev_get_drvdata(dev);

	if (z->reveil)
		disable_irq_wake(z->irq);
	z->reveil = false;
	return 0;
}

static DEFINE_SIMPLE_DEV_PM_OPS(zr_pm, zr_suspend, zr_resume);

static const struct of_device_id zr_of[] = {
	{ .compatible = "ztos,beyond1lte-s2mps19-rtc" },
	{ }
};
MODULE_DEVICE_TABLE(of, zr_of);

static struct platform_driver zr_drv = {
	.driver = {
		.name = "zrtc-b1lte",
		.of_match_table = zr_of,
		.pm = pm_sleep_ptr(&zr_pm),
	},
	.probe = zr_probe,
	.remove = zr_remove,
	.shutdown = zr_shutdown,
};
module_platform_driver(zr_drv);

MODULE_DESCRIPTION("Galaxy S10: RTC of the S2MPS19 through the ACPM (ztOS, test)");
MODULE_LICENSE("GPL");

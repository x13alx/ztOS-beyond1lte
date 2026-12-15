// SPDX-License-Identifier: GPL-2.0-only
/*
 * ztOS (Galaxy S10, beyond1lte): zshub, our driver of the BCM4775 sensor
 * hub on SPI17 (docs/etudes/capteurs-06.md). Kernel side: SPI, the five
 * lines, the hub thread, IIO, sleep. The link itself is zshub-boot.c and
 * zshub-proto.c, tried on the PC against a fake hub
 * (scripts/test-zshub-proto.sh).
 *
 * mode= (module parameter, read only):
 *   off  the module refuses to load (-ENODEV), nothing is touched;
 *   sim  (default) no driver is registered and nothing is enabled: on a
 *        faux device (no hardware), the patch is read and checked, what
 *        mode=on would make the kernel write (W1-W7) is read back from this
 *        DTB and logged with its values, and the whole power-up runs against
 *        a silent bus on a virtual clock, every line write and transfer
 *        logged; the module then stays loaded, inert;
 *   on   the driver is registered, then the usi node (status "disabled" in
 *        the DTB, ZSHUB_USI_PATH) is turned "okay" by an of_changeset: the
 *        OF core creates it, exynos-usi sets USI16 to SPI (W1, W2), SPI17
 *        and the hub probe with their pin states (W3-W7), and the hub is
 *        powered, patched and initialised. rmmod reverts it all.
 * A BOOT built with HUB=1 therefore writes nothing at boot (decision of x13alx,
 * 2026-12-12).
 * The boot-time switch is zshub-b1lte, which reads the markers in
 * /var/lib/ztos (hub.off, hub.on) and loads the module with the matching
 * mode; udev never loads it (modprobe.d blacklist).
 *
 * IIO devices (mode=on): zshub-accel (with the DT mount matrix),
 * zshub-light, zshub-prox (the raw count and a near level, as
 * iio-sensor-proxy reads them; the hub's own near/far as a second channel)
 * and, once the hub runs and has a magnetometer, zshub-compass: a
 * tilt-compensated heading, buffered, with its trigger "zshub-compass-devN"
 * (iio-sensor-proxy's iio-buffer-compass).
 *
 * Sources read (no line copied): SAM a412cfa (ssp_dev.c, ssp_bbd.c,
 * bcm_gps_spi.c: power, hello, suspend pulse, 0xd3 at resume), B0
 * afb7f3a2a bcm4775-shub.c (one driver for the whole stack, IIO, delays),
 * beyondx b05e159 (no 0xd1/0xd2, lines low when powered off).
 *
 * Written for ztOS by x13alx, with Claude (Anthropic), 2026-12-12.
 */
#include <linux/delay.h>
#include <linux/device/faux.h>
#include <linux/firmware.h>
#include <linux/freezer.h>
#include <linux/gpio/consumer.h>
#include <linux/iio/buffer.h>
#include <linux/iio/iio.h>
#include <linux/iio/trigger.h>
#include <linux/iio/trigger_consumer.h>
#include <linux/iio/triggered_buffer.h>
#include <linux/interrupt.h>
#include <linux/jiffies.h>
#include <linux/kthread.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/pm.h>
#include <linux/regulator/consumer.h>
#include <linux/slab.h>
#include <linux/spi/spi.h>
#include <linux/sysfs.h>
#include <linux/timekeeping.h>
#include <linux/vmalloc.h>
#include <linux/workqueue.h>

#include "zshub-boot.h"

#define ZSHUB_FW		"brcm/bcm4775-shub.patch"
#define ZSHUB_USI_PATH		"/soc@0/usi@109700c0"	/* status "disabled" in the DTB */
#define ZSHUB_IDLE_OFF_MS	5000	/* a sensor nobody read for 5 s goes off */
#define ZSHUB_FIRST_MS		500	/* wait for a first sample */
#define ZSHUB_TRIES		3
#define ZSHUB_SIM_LOG		12	/* transfers logged one by one in sim */

static char *mode = "sim";
module_param(mode, charp, 0444);
MODULE_PARM_DESC(mode, "off, sim (default: log what would be written, touch nothing) or on");

/*
 * The proximity count above which iio-sensor-proxy says "near" (it adds
 * 10 % of hysteresis). 2400 is the high threshold of Samsung's driver for
 * the beyond phones (AUTOCAL_AMS default, as omonullos-beyondx b05e159
 * docs/s10-5g/PROXIMITY.md read and sent it; no ssp,prox-hi_thresh in our
 * 06-live.dts). Writable: the hub session measures the real counts.
 */
static unsigned int prox_near = 2400;
module_param(prox_near, uint, 0644);
MODULE_PARM_DESC(prox_near, "proximity count reported as near level (default 2400)");

static unsigned int spi_hz = 1000000;
module_param(spi_hz, uint, 0444);
MODULE_PARM_DESC(spi_hz, "SPI clock of the hub transfers, Hz (default 1000000)");

static const char * const pin_names[] = {
	[ZS_PIN_PWR_EN] = "pwr-en", [ZS_PIN_MCU_REQ] = "mcu-req",
	[ZS_PIN_AP_SLEEP] = "ap-sleep", [ZS_PIN_MCU_RESP] = "mcu-resp",
	[ZS_PIN_HOST_REQ] = "host-req",
};

/* the sensors exposed: SAM sensor_list.h types; the magnetometer for the compass */
enum { ZSH_ACC, ZSH_LIGHT, ZSH_PROX, ZSH_MAG, ZSH_N };
static const u8 zsh_type[ZSH_N] = { 0, 9, 7, 4 };
static const u32 zsh_delay[ZSH_N] = { 100, 200, 200, 100 };

struct zshub;

struct zshub_sensor {
	struct zshub *z;
	int idx;
	bool on, fresh;
	unsigned long last_read;	/* jiffies */
	u8 data[24];
	wait_queue_head_t wait;
};

struct zshub {
	struct spi_device *spi;		/* NULL in sim */
	struct device *dev;		/* the hub, or the faux device of sim */
	struct gpio_desc *pin[5];
	struct regulator *vdd;
	bool sim;
	unsigned long sim_ms;		/* virtual clock */
	unsigned int sim_xfers, sim_pins;

	struct mutex lock;		/* the hub link: every zs_* call */
	struct zs_hub *hub;
	u8 *dtx, *drx;			/* DMA-safe copies for spi_sync */
	u8 *blob;
	size_t blob_len;
	u32 asic, entry;

	struct task_struct *thread;
	wait_queue_head_t kick;
	atomic_t irq_seen;
	bool resumed;
	int irq;
	struct zshub_sensor s[ZSH_N];
	struct delayed_work idle;
	bool dying;

	struct iio_mount_matrix orient;	/* the DT's, for iio-sensor-proxy */
	/* the compass: under z->lock, but heading (read by the trigger handler) */
	struct iio_trigger *ctrig;
	struct work_struct cwork;	/* adds zshub-compass once the hub runs */
	bool compass_added, compass_want;
	s32 heading;			/* millidegrees from magnetic north */
};

/* ---------------------------------------------------------------- ops */

static int k_xfer(void *ctx, const u8 *tx, u8 *rx, size_t len)
{
	struct zshub *z = ctx;
	struct spi_transfer t = {
		.tx_buf = z->dtx, .rx_buf = z->drx, .len = len,
		.speed_hz = spi_hz, .bits_per_word = 8,
	};
	int ret;

	if (len > ZS_SSI_BUF)
		return -EMSGSIZE;
	if (z->sim) {
		if (z->sim_xfers++ < ZSHUB_SIM_LOG)
			dev_info(z->dev, "sim: would transfer %zu bytes, command %#04x\n",
				 len, tx[0]);
		memset(rx, 0, len);		/* nobody answers */
		return 0;
	}
	memcpy(z->dtx, tx, len);
	ret = spi_sync_transfer(z->spi, &t, 1);
	if (!ret)
		memcpy(rx, z->drx, len);
	return ret;
}

static void k_pin_set(void *ctx, enum zs_pin pin, int val)
{
	struct zshub *z = ctx;

	if (z->sim) {
		z->sim_pins++;
		dev_info(z->dev, "sim: would set %s to %d\n", pin_names[pin], val);
		return;
	}
	gpiod_set_value_cansleep(z->pin[pin], val);
}

static int k_pin_get(void *ctx, enum zs_pin pin)
{
	struct zshub *z = ctx;

	return z->sim ? 0 : gpiod_get_value_cansleep(z->pin[pin]);
}

static void k_sleep(void *ctx, unsigned int ms)
{
	struct zshub *z = ctx;

	if (z->sim)
		z->sim_ms += ms;
	else
		msleep(ms);
}

static void k_idle(void *ctx)
{
	struct zshub *z = ctx;

	if (z->sim)
		z->sim_ms++;
	else
		usleep_range(300, 600);
}

static unsigned long k_now(void *ctx)
{
	struct zshub *z = ctx;

	return z->sim ? z->sim_ms : jiffies_to_msecs(jiffies);
}

static u64 k_boot_ns(void *ctx)
{
	return ktime_get_boottime_ns();
}

static void k_log(void *ctx, const char *msg)
{
	struct zshub *z = ctx;

	dev_info(z->dev, "%s%s\n", z->sim ? "sim: " : "", msg);
}

/* the heading from the last magnetometer and accelerometer samples (z->lock) */
static s32 zshub_heading(struct zshub *z)
{
	const u8 *m = z->s[ZSH_MAG].data, *a = z->s[ZSH_ACC].data;
	s16 mv[3], av[3];
	int i;

	for (i = 0; i < 3; i++) {
		mv[i] = (s16)(m[2 * i] | m[2 * i + 1] << 8);
		av[i] = (s16)(a[2 * i] | a[2 * i + 1] << 8);
	}
	return zs_heading_mdeg(mv, av);
}

/* under z->lock, from the thread or a command */
static void k_item(void *ctx, const struct zs_item *it)
{
	struct zshub *z = ctx;
	int i;

	if (it->kind != ZS_IT_DATA)
		return;
	for (i = 0; i < ZSH_N; i++) {
		struct zshub_sensor *s = &z->s[i];

		if (zsh_type[i] != it->sensor)
			continue;
		memcpy(s->data, it->data, min_t(size_t, it->len, sizeof(s->data)));
		s->fresh = true;
		wake_up(&s->wait);
	}
	if (it->sensor == zsh_type[ZSH_MAG] && z->compass_want && z->s[ZSH_ACC].fresh && z->ctrig) {
		s32 h = zshub_heading(z);

		if (h >= 0)
			WRITE_ONCE(z->heading, h);
		iio_trigger_poll_nested(z->ctrig);
	}
}

static const struct zs_ops zshub_ops = {
	.xfer = k_xfer, .pin_set = k_pin_set, .pin_get = k_pin_get,
	.sleep_ms = k_sleep, .idle = k_idle, .now_ms = k_now,
	.boottime_ns = k_boot_ns, .log = k_log, .item = k_item,
};

/* ---------------------------------------------------------------- patch */

static int zshub_load_patch(struct zshub *z)
{
	struct device *dev = z->dev;
	const struct firmware *fw;
	struct zs_patch_hdr h;
	int ret, recs;

	ret = request_firmware(&fw, ZSHUB_FW, dev);
	if (ret)
		return dev_err_probe(dev, ret, "no %s\n", ZSHUB_FW);
	ret = zs_patch_header((const char *)fw->data, fw->size, &h);
	if (ret || h.blob_len > fw->size / 2) {
		release_firmware(fw);
		return dev_err_probe(dev, -EINVAL, "%s: header not understood\n", ZSHUB_FW);
	}
	z->blob = vmalloc(h.blob_len);
	if (!z->blob) {
		release_firmware(fw);
		return -ENOMEM;
	}
	z->blob_len = zs_patch_blob((const char *)fw->data, &h, z->blob, h.blob_len);
	release_firmware(fw);
	recs = zs_patch_check(z->blob, z->blob_len);
	if (z->blob_len != h.blob_len || recs <= 0) {
		vfree(z->blob);
		z->blob = NULL;
		return dev_err_probe(dev, -EINVAL, "%s: blob refused\n", ZSHUB_FW);
	}
	z->asic = h.asic;
	z->entry = h.entry;
	dev_info(dev, "patch: chip %#x, entry %#x, %zu bytes, %d records\n",
		 h.asic, h.entry, z->blob_len, recs);
	return 0;
}

/* ---------------------------------------------------------------- sim */

/* the pin states a node would get at its probe (W3-W7), as in this DTB */
static void zshub_sim_states(struct device *dev, struct device_node *np)
{
	struct device_node *st;
	int i;

	for (i = 0; (st = of_parse_phandle(np, "pinctrl-0", i)); i++) {
		const char *pin;
		struct property *pp;
		u32 fn = 0, pud = 0, drv = 0;
		bool has_drv = !of_property_read_u32(st, "samsung,pin-drv", &drv);

		of_property_read_u32(st, "samsung,pin-function", &fn);
		of_property_read_u32(st, "samsung,pin-pud", &pud);
		of_property_for_each_string(st, "samsung,pins", pp, pin) {
			if (has_drv)
				dev_info(dev, "sim: %pOFn would set %s: function %#x, pull %u, drive %u\n",
					 np, pin, fn, pud, drv);
			else
				dev_info(dev, "sim: %pOFn would set %s: function %#x, pull %u\n",
					 np, pin, fn, pud);
		}
		of_node_put(st);
	}
}

/*
 * mode=sim: nothing is probed (the usi node stays disabled). What mode=on
 * would make the OF core and the drivers write is read back from this DTB
 * and logged (W1-W7), then the whole power-up (W4-W6 levels, W9, W10) runs
 * against a silent bus on a virtual clock, on a faux device.
 */
static int zshub_sim(struct zshub *z)
{
	struct device *dev = z->dev;
	struct device_node *usi, *sys, *spi, *hub;
	u32 reg = 0, sw = 0, m = 0;
	unsigned int i;
	int ret;

	usi = of_find_node_by_path(ZSHUB_USI_PATH);
	if (!usi) {
		dev_err(dev, "sim: no %s: this BOOT was not built with HUB=1\n", ZSHUB_USI_PATH);
		return -ENODEV;
	}
	if (of_device_is_available(usi))
		dev_err(dev, "sim: %pOF is NOT disabled: USI16 was configured at boot\n", usi);
	of_property_read_u32_index(usi, "reg", 0, &reg);
	of_property_read_u32(usi, "samsung,mode", &m);
	sys = of_parse_phandle(usi, "samsung,sysreg", 0);
	if (sys) {
		of_property_read_u32_index(sys, "reg", 0, &sw);
		of_node_put(sys);
	}
	dev_info(dev, "sim: W1 exynos-usi would set SW_CONF %#x to mode %u (SPI: 2, mask 7)\n", sw, m);
	dev_info(dev, "sim: W2 exynos-usi would clear bit 0 (RESET) of USI_CON %#x, keep the rest\n",
		 reg + 4);
	spi = of_get_next_available_child(usi, NULL);
	hub = spi ? of_get_next_available_child(spi, NULL) : NULL;
	if (spi) {
		dev_info(dev, "sim: W3 spi-s3c64xx would reset and set up %pOFn\n", spi);
		zshub_sim_states(dev, spi);
	}
	if (hub)
		zshub_sim_states(dev, hub);
	of_node_put(hub);
	of_node_put(spi);
	of_node_put(usi);

	ret = zs_boot(z->hub, z->blob, z->blob_len, z->asic, z->entry);
	dev_info(dev, "sim: power-up stops at %d against a silent bus, after %lu ms (virtual), %u line writes, %u transfers\n",
		 ret, z->sim_ms, z->sim_pins, z->sim_xfers);
	for (i = 0; i < zs_init_s10_n; i++)
		dev_info(dev, "sim: then SSP %#04x, %u bytes%s\n", zs_init_s10[i].cmd,
			 zs_init_s10[i].len, zs_init_s10[i].data || !zs_init_s10[i].len ? "" : " (read)");
	zs_power_off(z->hub);
	dev_info(dev, "sim: nothing written; mode=on needs x13alx's agreement (W1-W10)\n");
	return 0;
}

/* ---------------------------------------------------------------- thread */

static bool zshub_any_on(struct zshub *z)
{
	int i;

	for (i = 0; i < ZSH_N; i++)
		if (z->s[i].on)
			return true;
	return false;
}

static int zshub_bring_up(struct zshub *z)
{
	int ret, i;

	mutex_lock(&z->lock);
	ret = zs_boot(z->hub, z->blob, z->blob_len, z->asic, z->entry);
	if (!ret)
		ret = zs_init_mcu(z->hub, zs_init_s10, zs_init_s10_n);
	/* sensors in use before a reboot come back; the compass's too */
	if (!ret && z->compass_want) {
		z->s[ZSH_ACC].on = z->s[ZSH_MAG].on = true;
		z->s[ZSH_ACC].last_read = z->s[ZSH_MAG].last_read = jiffies;
	}
	for (i = 0; !ret && i < ZSH_N; i++)
		if (z->s[i].on && zs_sensor(z->hub, zsh_type[i], true, zsh_delay[i]))
			z->s[i].on = false;
	if (ret)
		zs_power_off(z->hub);
	mutex_unlock(&z->lock);
	return ret;
}

static int zshub_thread(void *arg)
{
	struct zshub *z = arg;
	struct device *dev = z->dev;
	int tries = 0, i, r;

	set_freezable();
	while (!kthread_should_stop()) {
		if (!z->hub->ready) {
			if (tries >= ZSHUB_TRIES) {
				dev_err(dev, "hub down after %d tries; waiting for the next resume\n", tries);
				wait_event_freezable(z->kick, READ_ONCE(z->resumed) || kthread_should_stop());
				tries = 0;
				continue;
			}
			tries++;
			if (zshub_bring_up(z))
				continue;
			tries = 0;
			WRITE_ONCE(z->resumed, false);
			if (!z->compass_added && (z->hub->present & BIT_ULL(zsh_type[ZSH_MAG]))) {
				z->compass_added = true;
				schedule_work(&z->cwork);
			}
			if (z->compass_want)
				schedule_delayed_work(&z->idle, HZ);
		}
		wait_event_freezable_timeout(z->kick,
			atomic_read(&z->irq_seen) || READ_ONCE(z->resumed) || kthread_should_stop(),
			msecs_to_jiffies(zshub_any_on(z) ? 100 : 1000));
		atomic_set(&z->irq_seen, 0);

		mutex_lock(&z->lock);
		if (READ_ONCE(z->resumed)) {
			WRITE_ONCE(z->resumed, false);
			/* SAM ssp_resume: 0xd3 only, never 0xd1/0xd2 (beyondx) */
			zs_ssp_cmd(z->hub, ZS_AP_RESUME, ZS_AP2HUB_WRITE, NULL, NULL, 0);
		}
		for (i = 0; i < 32; i++) {	/* edge IRQ: read while the line stays up */
			r = zs_poll(z->hub);
			if (r < 0) {
				dev_warn(dev, "transfer failed (%d), rebooting the hub\n", r);
				zs_power_off(z->hub);
				break;
			}
			if (!r && !gpiod_get_value_cansleep(z->pin[ZS_PIN_HOST_REQ]))
				break;
		}
		if (z->hub->timeouts >= 3) {
			dev_warn(dev, "hub stopped answering, rebooting it\n");
			z->hub->timeouts = 0;
			zs_power_off(z->hub);
		}
		mutex_unlock(&z->lock);
	}
	return 0;
}

static irqreturn_t zshub_irq(int irq, void *arg)
{
	struct zshub *z = arg;

	atomic_set(&z->irq_seen, 1);
	wake_up(&z->kick);
	return IRQ_HANDLED;
}

static void zshub_idle_work(struct work_struct *w)
{
	struct zshub *z = container_of(to_delayed_work(w), struct zshub, idle);
	bool any = false;
	int i;

	mutex_lock(&z->lock);
	for (i = 0; i < ZSH_N; i++) {
		struct zshub_sensor *s = &z->s[i];

		if (!s->on)
			continue;
		if (z->compass_want && (i == ZSH_ACC || i == ZSH_MAG))
			s->last_read = jiffies;
		if (time_after(jiffies, s->last_read + msecs_to_jiffies(ZSHUB_IDLE_OFF_MS))) {
			if (z->hub->ready)
				zs_sensor(z->hub, zsh_type[i], false, 0);
			s->on = false;
		} else {
			any = true;
		}
	}
	mutex_unlock(&z->lock);
	if (any && !READ_ONCE(z->dying))
		schedule_delayed_work(&z->idle, HZ);
}

/* ---------------------------------------------------------------- IIO */

static int zshub_sample(struct zshub_sensor *s, u8 *out)
{
	struct zshub *z = s->z;
	int ret = 0;

	mutex_lock(&z->lock);
	if (READ_ONCE(z->dying)) {	/* rmmod: z->hub may be freed (zshub_remove) */
		mutex_unlock(&z->lock);
		return -ENODEV;
	}
	if (!z->hub->ready) {
		mutex_unlock(&z->lock);
		return -EAGAIN;
	}
	if (!(z->hub->present & BIT_ULL(zsh_type[s->idx]))) {
		mutex_unlock(&z->lock);
		return -ENODEV;
	}
	s->last_read = jiffies;
	if (!s->on) {
		s->fresh = false;
		ret = zs_sensor(z->hub, zsh_type[s->idx], true, zsh_delay[s->idx]);
		s->on = !ret;
	}
	mutex_unlock(&z->lock);
	if (ret)
		return ret;
	schedule_delayed_work(&z->idle, HZ);
	wake_up(&z->kick);
	if (!wait_event_timeout(s->wait, s->fresh, msecs_to_jiffies(ZSHUB_FIRST_MS)))
		return -EAGAIN;
	mutex_lock(&z->lock);
	memcpy(out, s->data, sizeof(s->data));
	mutex_unlock(&z->lock);
	return 0;
}

#define ZSH_ACC_CHAN(axis, i) {						\
	.type = IIO_ACCEL, .modified = 1, .channel2 = IIO_MOD_##axis,	\
	.address = i,							\
	.info_mask_separate = BIT(IIO_CHAN_INFO_RAW),			\
	.info_mask_shared_by_type = BIT(IIO_CHAN_INFO_SCALE),		\
	.ext_info = zsh_acc_ext,					\
}

static const struct iio_mount_matrix *zsh_orient(const struct iio_dev *indio,
						 const struct iio_chan_spec *ch)
{
	return &(*(struct zshub_sensor **)iio_priv(indio))->z->orient;
}

static const struct iio_chan_spec_ext_info zsh_acc_ext[] = {
	IIO_MOUNT_MATRIX(IIO_SHARED_BY_DIR, zsh_orient),	/* in_mount_matrix */
	{ }
};

static const struct iio_chan_spec zsh_acc_ch[] = {
	ZSH_ACC_CHAN(X, 0), ZSH_ACC_CHAN(Y, 1), ZSH_ACC_CHAN(Z, 2),
};

/* light item (21 bytes, SAM ssp_data.c, beyondx): lux le32 first */
static const struct iio_chan_spec zsh_light_ch[] = {
	{ .type = IIO_LIGHT, .info_mask_separate = BIT(IIO_CHAN_INFO_PROCESSED) },
};

static ssize_t zsh_nearlevel(struct iio_dev *indio, uintptr_t priv,
			     const struct iio_chan_spec *ch, char *buf)
{
	return sysfs_emit(buf, "%u\n", READ_ONCE(prox_near));
}

static const struct iio_chan_spec_ext_info zsh_prox_ext[] = {
	{ .name = "nearlevel", .shared = IIO_SEPARATE, .read = zsh_nearlevel },
	{ }
};

/*
 * proximity item (7 bytes, SAM ssp_data.c without PROX_LIGHT_DIFF): u8 the
 * hub's near (1) / far (0), le16 the count, then light. in_proximity_raw is
 * the count with in_proximity_nearlevel (iio-sensor-proxy's
 * iio-poll-proximity); in_proximity1_near_raw is the hub's own decision.
 */
static const struct iio_chan_spec zsh_prox_ch[] = {
	{ .type = IIO_PROXIMITY, .info_mask_separate = BIT(IIO_CHAN_INFO_RAW),
	  .ext_info = zsh_prox_ext },
	{ .type = IIO_PROXIMITY, .indexed = 1, .channel = 1, .extend_name = "near",
	  .info_mask_separate = BIT(IIO_CHAN_INFO_RAW) },
};

/* the compass: a heading in millidegrees, buffered for iio-sensor-proxy */
static const struct iio_chan_spec zsh_compass_ch[] = {
	{
		.type = IIO_ROT, .modified = 1, .channel2 = IIO_MOD_NORTH_MAGN_TILT_COMP,
		.info_mask_separate = BIT(IIO_CHAN_INFO_RAW),
		.info_mask_shared_by_type = BIT(IIO_CHAN_INFO_SCALE),
		.scan_index = 0,
		.scan_type = { .sign = 's', .realbits = 32, .storagebits = 32 },
	},
	IIO_CHAN_SOFT_TIMESTAMP(1),
};

static int zsh_read_raw(struct iio_dev *indio, struct iio_chan_spec const *ch,
			int *val, int *val2, long mask)
{
	struct zshub_sensor *s = *(struct zshub_sensor **)iio_priv(indio);
	u8 d[24];
	int ret;

	if (ch->type == IIO_ROT) {
		u8 a[24];

		if (mask == IIO_CHAN_INFO_SCALE) {
			*val = 0;
			*val2 = 1000;		/* millidegrees to degrees */
			return IIO_VAL_INT_PLUS_MICRO;
		}
		ret = zshub_sample(&s->z->s[ZSH_ACC], a);
		if (!ret)
			ret = zshub_sample(s, d);
		if (ret)
			return ret;
		mutex_lock(&s->z->lock);
		ret = zshub_heading(s->z);
		mutex_unlock(&s->z->lock);
		if (ret < 0)
			return -EAGAIN;
		*val = ret;
		return IIO_VAL_INT;
	}
	if (ch->type == IIO_ACCEL && mask == IIO_CHAN_INFO_SCALE) {
		*val = 0;			/* 4096 LSB per g (B0, beyondx) */
		*val2 = 2394202;		/* 9.80665 / 4096 m/s^2, in nano */
		return IIO_VAL_INT_PLUS_NANO;
	}
	ret = zshub_sample(s, d);
	if (ret)
		return ret;
	switch (ch->type) {
	case IIO_ACCEL:
		*val = (s16)(d[2 * ch->address] | d[2 * ch->address + 1] << 8);
		return IIO_VAL_INT;
	case IIO_LIGHT:
		*val = d[0] | d[1] << 8 | d[2] << 16 | d[3] << 24;
		return IIO_VAL_INT;
	case IIO_PROXIMITY:
		if (ch->channel)
			*val = d[0] == 1;	/* 0xff before the first event */
		else
			*val = d[1] | d[2] << 8;
		return IIO_VAL_INT;
	default:
		return -EINVAL;
	}
}

static const struct iio_info zsh_iio_info = { .read_raw = zsh_read_raw };

static int zshub_add_iio(struct zshub *z, int i, const char *name,
			 const struct iio_chan_spec *ch, int n)
{
	struct iio_dev *indio = devm_iio_device_alloc(z->dev, sizeof(void *));

	if (!indio)
		return -ENOMEM;
	z->s[i].z = z;
	z->s[i].idx = i;
	init_waitqueue_head(&z->s[i].wait);
	*(struct zshub_sensor **)iio_priv(indio) = &z->s[i];
	indio->name = name;
	indio->info = &zsh_iio_info;
	indio->modes = INDIO_DIRECT_MODE;
	indio->channels = ch;
	indio->num_channels = n;
	return devm_iio_device_register(z->dev, indio);
}

static irqreturn_t zshub_compass_push(int irq, void *p)
{
	struct iio_poll_func *pf = p;
	struct iio_dev *indio = pf->indio_dev;
	struct zshub *z = (*(struct zshub_sensor **)iio_priv(indio))->z;
	struct {
		s32 heading;
		aligned_s64 ts;
	} scan = { .heading = READ_ONCE(z->heading) };

	iio_push_to_buffers_with_ts(indio, &scan, sizeof(scan), iio_get_time_ns(indio));
	iio_trigger_notify_done(indio->trig);
	return IRQ_HANDLED;
}

/* buffer on: magnetometer and accelerometer stay on; off: the idle work stops them */
static int zshub_compass_set(struct iio_dev *indio, bool on)
{
	struct zshub *z = (*(struct zshub_sensor **)iio_priv(indio))->z;
	static const int used[] = { ZSH_ACC, ZSH_MAG };
	int i, ret = 0;

	mutex_lock(&z->lock);
	if (READ_ONCE(z->dying)) {	/* rmmod: the hub is gone already */
		z->compass_want = false;
		mutex_unlock(&z->lock);
		return 0;
	}
	z->compass_want = on;
	/* the hub is not up (yet): zshub_bring_up() starts them */
	for (i = 0; on && z->hub->ready && !ret && i < ARRAY_SIZE(used); i++) {
		struct zshub_sensor *u = &z->s[used[i]];

		u->last_read = jiffies;
		if (!u->on) {
			u->fresh = false;
			ret = zs_sensor(z->hub, zsh_type[used[i]], true, zsh_delay[used[i]]);
			u->on = !ret;
		}
	}
	mutex_unlock(&z->lock);
	if (on) {
		schedule_delayed_work(&z->idle, HZ);
		wake_up(&z->kick);
	}
	return ret;
}

static int zshub_compass_postenable(struct iio_dev *indio)
{
	return zshub_compass_set(indio, true);
}

static int zshub_compass_predisable(struct iio_dev *indio)
{
	return zshub_compass_set(indio, false);
}

static const struct iio_buffer_setup_ops zshub_compass_ops = {
	.postenable = zshub_compass_postenable,
	.predisable = zshub_compass_predisable,
};

/*
 * Added once the hub runs with a magnetometer (zshub_thread): a buffer
 * without data in its first half second makes iio-sensor-proxy give up on
 * it (B0's finding), and the hub boots in about 2 s.
 */
static void zshub_compass_work(struct work_struct *w)
{
	struct zshub *z = container_of(w, struct zshub, cwork);
	struct device *dev = z->dev;
	struct iio_dev *indio;
	int ret;

	indio = devm_iio_device_alloc(dev, sizeof(void *));
	if (!indio) {
		ret = -ENOMEM;
		goto out;
	}
	z->s[ZSH_MAG].z = z;
	z->s[ZSH_MAG].idx = ZSH_MAG;
	*(struct zshub_sensor **)iio_priv(indio) = &z->s[ZSH_MAG];
	indio->name = "zshub-compass";
	indio->info = &zsh_iio_info;
	indio->modes = INDIO_DIRECT_MODE;
	indio->channels = zsh_compass_ch;
	indio->num_channels = ARRAY_SIZE(zsh_compass_ch);
	/* iio-sensor-proxy looks for "<name>-dev<n>" */
	z->ctrig = devm_iio_trigger_alloc(dev, "%s-dev%d", indio->name, iio_device_id(indio));
	if (!z->ctrig) {
		ret = -ENOMEM;
		goto out;
	}
	ret = devm_iio_trigger_register(dev, z->ctrig);
	if (ret)
		goto out;
	indio->trig = iio_trigger_get(z->ctrig);
	ret = devm_iio_triggered_buffer_setup(dev, indio, NULL, zshub_compass_push,
					      &zshub_compass_ops);
	if (!ret)
		ret = devm_iio_device_register(dev, indio);
out:
	if (ret)
		dev_warn(dev, "no compass: %d\n", ret);
	else
		dev_info(dev, "compass added: %s\n", dev_name(&indio->dev));
}

/* ---------------------------------------------------------------- probe */

static int zshub_alloc(struct zshub *z)
{
	mutex_init(&z->lock);
	init_waitqueue_head(&z->kick);
	INIT_DELAYED_WORK(&z->idle, zshub_idle_work);
	INIT_WORK(&z->cwork, zshub_compass_work);
	init_waitqueue_head(&z->s[ZSH_MAG].wait);
	z->dtx = devm_kmalloc(z->dev, ZS_SSI_BUF, GFP_KERNEL | GFP_DMA);
	z->drx = devm_kmalloc(z->dev, ZS_SSI_BUF, GFP_KERNEL | GFP_DMA);
	z->hub = vzalloc(sizeof(*z->hub));
	if (!z->dtx || !z->drx || !z->hub) {
		vfree(z->hub);
		z->hub = NULL;
		return -ENOMEM;
	}
	zs_hub_init(z->hub, &zshub_ops, z);
	return 0;
}

static int zshub_probe(struct spi_device *spi)
{
	struct device *dev = &spi->dev;
	struct zshub *z;
	int ret, i;

	/* the driver is registered only with mode=on (zshub_init) */
	if (strcmp(mode, "on"))
		return -ENODEV;
	z = devm_kzalloc(dev, sizeof(*z), GFP_KERNEL);
	if (!z)
		return -ENOMEM;
	z->spi = spi;
	z->dev = dev;
	ret = zshub_alloc(z);
	if (ret)
		return ret;
	spi_set_drvdata(spi, z);
	ret = zshub_load_patch(z);
	if (ret)
		goto out_hub;

	/* the lines as SAM leaves them before lhd runs */
	z->pin[ZS_PIN_PWR_EN] = devm_gpiod_get(dev, "pwr-en", GPIOD_OUT_LOW);
	z->pin[ZS_PIN_MCU_REQ] = devm_gpiod_get(dev, "mcu-req", GPIOD_OUT_LOW);
	z->pin[ZS_PIN_AP_SLEEP] = devm_gpiod_get(dev, "ap-sleep", GPIOD_OUT_HIGH);
	z->pin[ZS_PIN_MCU_RESP] = devm_gpiod_get(dev, "mcu-resp", GPIOD_IN);
	z->pin[ZS_PIN_HOST_REQ] = devm_gpiod_get(dev, "host-req", GPIOD_IN);
	for (i = 0; i < ARRAY_SIZE(z->pin); i++)
		if (IS_ERR(z->pin[i])) {
			ret = dev_err_probe(dev, PTR_ERR(z->pin[i]), "line %s\n", pin_names[i]);
			goto out_blob;
		}
	/* LDO21M is always on (06-live.dts); a vdd-supply, if given, is held */
	z->vdd = devm_regulator_get_optional(dev, "vdd");
	if (IS_ERR(z->vdd)) {
		if (PTR_ERR(z->vdd) != -ENODEV) {
			ret = PTR_ERR(z->vdd);
			goto out_blob;
		}
		z->vdd = NULL;
	} else {
		ret = regulator_enable(z->vdd);
		if (ret)
			goto out_blob;
	}
	ret = iio_read_mount_matrix(dev, &z->orient);	/* identity if absent */
	if (ret)
		goto out_reg;
	spi->mode = SPI_MODE_3;
	spi->bits_per_word = 8;
	ret = spi_setup(spi);
	if (ret)
		goto out_reg;

	ret = zshub_add_iio(z, ZSH_ACC, "zshub-accel", zsh_acc_ch, ARRAY_SIZE(zsh_acc_ch));
	if (!ret)
		ret = zshub_add_iio(z, ZSH_LIGHT, "zshub-light", zsh_light_ch, ARRAY_SIZE(zsh_light_ch));
	if (!ret)
		ret = zshub_add_iio(z, ZSH_PROX, "zshub-prox", zsh_prox_ch, ARRAY_SIZE(zsh_prox_ch));
	if (ret)
		goto out_reg;

	z->irq = gpiod_to_irq(z->pin[ZS_PIN_HOST_REQ]);
	if (z->irq > 0 && devm_request_irq(dev, z->irq, zshub_irq, IRQF_TRIGGER_RISING,
					   "zshub", z)) {
		dev_warn(dev, "no host-req interrupt: polling only\n");
		z->irq = 0;
	}
	z->thread = kthread_run(zshub_thread, z, "zshub");
	if (IS_ERR(z->thread)) {
		ret = PTR_ERR(z->thread);
		goto out_reg;
	}
	dev_info(dev, "mode=on, SPI %u Hz: hub starting\n", spi_hz);
	return 0;

out_reg:
	if (z->vdd)
		regulator_disable(z->vdd);
out_blob:
	vfree(z->blob);
out_hub:
	vfree(z->hub);
	return ret;
}

static void zshub_remove(struct spi_device *spi)
{
	struct zshub *z = spi_get_drvdata(spi);

	/*
	 * The IIO devices are devm-registered: they go after this function,
	 * so a read may still run. dying is set first and checked under the
	 * lock (zshub_sample, zshub_compass_set): no read touches the hub once
	 * we hold the lock below. disable_*_sync, not cancel_*_sync: a read
	 * that took the lock before us may still queue idle afterwards, and
	 * a disabled work is never queued again (2026-12-14, shell 16; B0
	 * e4852ec relies on its own dying flag with cancel_delayed_work_sync).
	 */
	WRITE_ONCE(z->dying, true);
	kthread_stop(z->thread);
	disable_work_sync(&z->cwork);
	disable_delayed_work_sync(&z->idle);
	mutex_lock(&z->lock);
	zs_power_off(z->hub);
	mutex_unlock(&z->lock);
	if (z->vdd)
		regulator_disable(z->vdd);
	vfree(z->blob);
	vfree(z->hub);
}

/* SAM ssp_suspend: a 1 ms low pulse on ap-sleep; resume: 0xd3 from the thread */
static int zshub_suspend(struct device *dev)
{
	struct zshub *z = dev_get_drvdata(dev);

	gpiod_set_value_cansleep(z->pin[ZS_PIN_AP_SLEEP], 0);
	usleep_range(1000, 1100);
	gpiod_set_value_cansleep(z->pin[ZS_PIN_AP_SLEEP], 1);
	return 0;
}

static int zshub_resume(struct device *dev)
{
	struct zshub *z = dev_get_drvdata(dev);

	WRITE_ONCE(z->resumed, true);
	wake_up(&z->kick);
	return 0;
}

static DEFINE_SIMPLE_DEV_PM_OPS(zshub_pm, zshub_suspend, zshub_resume);

static const struct of_device_id zshub_of[] = {
	{ .compatible = "brcm,bcm4775-shub" },
	{ }
};
MODULE_DEVICE_TABLE(of, zshub_of);

static const struct spi_device_id zshub_id[] = {
	{ "bcm4775-shub" },
	{ }
};
MODULE_DEVICE_TABLE(spi, zshub_id);

static struct spi_driver zshub_driver = {
	.driver = {
		.name = "zshub",
		.of_match_table = zshub_of,
		.pm = pm_sleep_ptr(&zshub_pm),
	},
	.probe = zshub_probe,
	.remove = zshub_remove,
	.id_table = zshub_id,
};
/* ---------------------------------------------------------------- module */

static struct of_changeset zshub_cs;
static bool zshub_cs_applied, zshub_registered;

/* mode=on: the driver, then the usi node turned on (W1-W7 follow from it) */
static int zshub_on(void)
{
	struct device_node *usi;
	int ret;

	usi = of_find_node_by_path(ZSHUB_USI_PATH);
	if (!usi) {
		pr_err("zshub: no %s: this BOOT was not built with HUB=1\n", ZSHUB_USI_PATH);
		return -ENODEV;
	}
	if (of_device_is_available(usi)) {
		/* someone else enabled it: not ours to own */
		pr_err("zshub: %pOF already enabled, refused\n", usi);
		of_node_put(usi);
		return -EBUSY;
	}
	ret = spi_register_driver(&zshub_driver);
	if (ret) {
		of_node_put(usi);
		return ret;
	}
	zshub_registered = true;
	of_changeset_init(&zshub_cs);
	ret = of_changeset_update_prop_string(&zshub_cs, usi, "status", "okay");
	if (!ret)
		ret = of_changeset_apply(&zshub_cs);
	of_node_put(usi);
	if (ret) {
		of_changeset_destroy(&zshub_cs);
		spi_unregister_driver(&zshub_driver);
		zshub_registered = false;
		return ret;
	}
	zshub_cs_applied = true;
	pr_info("zshub: mode=on: %s enabled\n", ZSHUB_USI_PATH);
	return 0;
}

/* mode=sim: a faux device (no hardware), the patch, the listing */
static int zshub_sim_run(void)
{
	struct faux_device *fd;
	struct zshub *z;
	int ret;

	fd = faux_device_create("zshub-sim", NULL, NULL);
	if (!fd)
		return -ENOMEM;
	z = kzalloc(sizeof(*z), GFP_KERNEL);
	ret = -ENOMEM;
	if (!z)
		goto out_fd;
	z->dev = &fd->dev;
	z->sim = true;
	ret = zshub_alloc(z);
	if (ret)
		goto out_z;
	ret = zshub_load_patch(z);
	if (!ret)
		ret = zshub_sim(z);
	vfree(z->blob);
	vfree(z->hub);
out_z:
	kfree(z);
out_fd:
	faux_device_destroy(fd);	/* releases the devm buffers */
	return ret;
}

static int __init zshub_init(void)
{
	if (!strcmp(mode, "on"))
		return zshub_on();
	if (!strcmp(mode, "sim")) {
		int ret = zshub_sim_run();

		/* the module stays, inert: no driver, no device */
		pr_info("zshub: mode=sim done (%d); nothing enabled, nothing written\n", ret);
		return 0;
	}
	if (!strcmp(mode, "off"))
		pr_info("zshub: mode=off: nothing touched\n");
	else
		pr_err("zshub: mode=%s: off, sim or on\n", mode);
	return -ENODEV;
}

static void __exit zshub_exit(void)
{
	if (zshub_cs_applied) {
		/* the hub is removed (powered off), then exynos-usi resets USI16 */
		of_changeset_revert(&zshub_cs);
		of_changeset_destroy(&zshub_cs);
	}
	if (zshub_registered)
		spi_unregister_driver(&zshub_driver);
}

module_init(zshub_init);
module_exit(zshub_exit);

MODULE_DESCRIPTION("ztOS: BCM4775 sensor hub of the Galaxy S10 (SSP over SPI)");
MODULE_AUTHOR("x13alx");
MODULE_LICENSE("GPL");
MODULE_FIRMWARE(ZSHUB_FW);

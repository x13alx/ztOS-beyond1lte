// SPDX-License-Identifier: GPL-2.0-only
/*
 * ztOS (Galaxy S10, beyond1lte): the hub's link logic. See zshub-boot.h.
 *
 * Written for ztOS by x13alx, with Claude (Anthropic), 2026-12-12.
 */
#include "zshub-boot.h"

#ifdef __KERNEL__
#include <linux/errno.h>
#include <linux/kernel.h>
#include <linux/stdarg.h>
#include <linux/string.h>
#else
#include <errno.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#endif

static void put16(u8 *p, u16 v) { p[0] = (u8)v; p[1] = (u8)(v >> 8); }
static void put32(u8 *p, u32 v) { put16(p, (u16)v); put16(p + 2, (u16)(v >> 16)); }
static u16 get16(const u8 *p) { return p[0] | p[1] << 8; }
static u32 get32(const u8 *p) { return get16(p) | (u32)get16(p + 2) << 16; }

static __attribute__((format(printf, 2, 3)))
void zs_logf(struct zs_hub *h, const char *fmt, ...)
{
	char msg[160];
	va_list ap;

	va_start(ap, fmt);
	vsnprintf(msg, sizeof(msg), fmt, ap);
	va_end(ap);
	h->ops->log(h->ctx, msg);
}

/*
 * The S10 init table: initialize_mcu() then sync_sensor_state() of SAM,
 * values of this phone (docs/etudes/capteurs-hub.md, section 2, checked
 * there against releves/06-live.dts by scripts/test-hub-b1lte.sh):
 * AP type 1 and revision 26; accelerometer and gyroscope position 4,
 * magnetometer 7; glass type 0; the PDC matrix of ssp-mag-array; thermistor
 * entry 18 of ssp-thermi-up/-sub; calibrations at zero (no EFS file read);
 * panel event at zero. Proximity thresholds (0xf2) and light coefficients
 * (0x49) are not sent: the hub keeps its own.
 */
static const u8 c_b6[] = { 0x01, 0x1a };
static const u8 c_f1[] = { 0x04, 0x04, 0x07 };
static const u8 c_ec[] = { 0x00 };
static const u8 c_fd[] = {
	0x69, 0x53, 0xba, 0x25, 0x91, 0x0a, 0x00, 0xdb, 0xd3,
	0x37, 0x5f, 0xee, 0xe1, 0x19, 0x00, 0xa8, 0xff, 0x6c,
	0x86, 0x07, 0xbf, 0xfd, 0x5c, 0x63, 0x0a, 0x99, 0x1c,
};
static const u8 c_zero[13];
static const u8 c_b3[] = { 0x41, 0x04, 0x4a, 0x04 };

const struct zs_init_cmd zs_init_s10[] = {
	{ 0xb6, sizeof(c_b6), c_b6 },	/* AP information */
	{ 0xf1, sizeof(c_f1), c_f1 },	/* sensor positions */
	{ 0xec, sizeof(c_ec), c_ec },	/* glass type */
	{ ZS_SCANNING, 8, NULL },	/* sensors present */
	{ 0x01, 3, NULL },		/* magnetometer fuse ROM */
	{ 0xfd, sizeof(c_fd), c_fd },	/* magnetometer PDC matrix */
	{ 0x46, 13, c_zero },		/* magnetometer calibration */
	{ 0xb3, sizeof(c_b3), c_b3 },	/* thermistor */
	{ ZS_FW_REV, 4, NULL },		/* firmware revision */
	{ 0xe1, 1, NULL },		/* accelerometer range */
	{ 0x91, 8, c_zero },		/* panel event */
	{ 0x96, 1, c_zero },		/* hall IC state */
	{ 0xcd, 12, c_zero },		/* gyroscope calibration */
	{ 0xce, 6, c_zero },		/* accelerometer calibration */
	{ 0xdb, 0, NULL },		/* dump mode: bare command */
};
const unsigned int zs_init_s10_n = sizeof(zs_init_s10) / sizeof(zs_init_s10[0]);

void zs_hub_init(struct zs_hub *h, const struct zs_ops *ops, void *ctx)
{
	memset(h, 0, sizeof(*h));
	h->ops = ops;
	h->ctx = ctx;
	zs_tl_rx_reset(&h->tlrx);
	zs_ssp_rx_reset(&h->ssp);
}

/* ---------------------------------------------------------------- parsing */

static void on_item(void *ctx, const struct zs_item *it)
{
	struct zs_hub *h = ctx;

	if (it->kind == ZS_IT_INIT_DONE)
		h->init_done = true;
	h->ops->item(h->ctx, it);
}

static void on_ssp(void *ctx, enum zs_ssp_ev ev, const u8 *d, size_t len)
{
	struct zs_hub *h = ctx;

	switch (ev) {
	case ZS_EV_WRITE_GO:
		h->tr_go = true;		/* sent once the transfer is over */
		break;
	case ZS_EV_READ_DONE:
		if (h->tr_open && h->tr_rbuf)
			memcpy(h->tr_rbuf, d, len);
		h->tr_done = true;
		break;
	case ZS_EV_FRAME:
		/* as stock: the time again every third frame (ssp_bbd.c) */
		if (++h->frames % 3 == 0)
			h->ts_due = true;
		if (zs_frame_walk(d, len, on_item, h) < 0)
			zs_logf(h, "frame of %u bytes: item not understood, rest dropped",
				(unsigned int)len);
		break;
	case ZS_EV_STRAY:
		h->stray++;
		break;
	}
}

static void on_rack(struct zs_hub *h, u8 seq)
{
	u8 last = h->rack_valid ? h->rack : (u8)(h->tl.rseq - h->rsent - 1);
	u8 d = (u8)(seq - last);

	if (d && d < 0x80) {
		h->racked += d;
		h->rack = seq;
		h->rack_valid = true;
	}
}

static void on_pkt(void *ctx, const u8 *b, size_t n)
{
	struct zs_hub *h = ctx;
	struct zs_tl_pkt p;
	const u8 *q, *d;
	size_t qn, dn;
	u8 id;

	if (zs_tl_parse(b, n, &p)) {
		h->crc_bad++;
		return;
	}
	if (p.flags & ZS_TL_INTERNAL) {
		h->got_sync = true;
		return;
	}
	if (p.flags & ZS_TL_RACK)
		on_rack(h, p.det[2]);
	if (!p.len)
		return;
	h->tl.ack_due = true;
	h->tl.ack_seq = p.seq;
	q = p.data;
	qn = p.len;
	while (zs_rpc_next(&q, &qn, &id, &d, &dn) == 1) {
		switch (id) {
		case ZS_RPC_VERSION:
			if (dn >= 8) {
				h->version[0] = get32(d);
				h->version[1] = get32(d + 4);
				h->got_version = true;
			}
			break;
		case ZS_RPC_SSP_RX:
			if (dn >= 2) {
				size_t l = get16(d);

				zs_ssp_feed(&h->ssp, d + 2, l < dn - 2 ? l : dn - 2, on_ssp, h);
			}
			break;
		default:	/* GNSS and others: number and length only (E-G2) */
			zs_logf(h, "rpc %u, %u bytes, not routed", id, (unsigned int)dn);
		}
	}
}

static int ssp_record(struct zs_hub *h, const u8 *p, size_t n);
static void ssp_timestamp(struct zs_hub *h);

/* parse what came in, then send what parsing asked for (never during a transfer) */
static void deliver(struct zs_hub *h)
{
	if (h->parsing)
		return;
	h->parsing = true;
	while (h->rxq_len) {
		size_t n = h->rxq_len;

		memcpy(h->work, h->rxq, n);
		h->rxq_len = 0;
		h->tlrx.garbage = 0;
		zs_tl_rx_feed(&h->tlrx, h->work, n, on_pkt, h);
		h->tl.garbage += h->tlrx.garbage;
	}
	h->parsing = false;

	if (h->servicing)
		return;
	h->servicing = true;
	if (h->tr_go) {
		h->tr_go = false;
		ssp_record(h, h->tr_wbuf, h->tr_len);
		h->tr_done = true;
	}
	if (h->ts_due) {
		h->ts_due = false;
		ssp_timestamp(h);
	}
	h->servicing = false;
}

static void queue_rx(struct zs_hub *h, const u8 *p, size_t n)
{
	if (h->rxq_len + n > sizeof(h->rxq)) {
		zs_logf(h, "receive queue full, %u bytes lost", (unsigned int)n);
		return;
	}
	memcpy(h->rxq + h->rxq_len, p, n);
	h->rxq_len += n;
}

/* ---------------------------------------------------------------- SSI */

static int ssi_write(struct zs_hub *h, const u8 *data, size_t m)
{
	unsigned int t;
	size_t nread, bw;
	int ret;

	if (m + 5 > sizeof(h->tx))
		return -EMSGSIZE;
	memmove(h->tx + 3, data, m);
	for (t = 0; t < ZS_SSI_TRIES; t++) {
		h->tx[0] = ZS_SSI_WRITE;
		put16(h->tx + 1, (u16)m);
		h->tx[3 + m] = 0;
		h->tx[4 + m] = 0;
		memset(h->rx, 0, m + 5);
		ret = h->ops->xfer(h->ctx, h->tx, h->rx, m + 5);
		if (ret)
			return ret;
		/* full duplex: what the chip sent meanwhile, at most m bytes */
		nread = get16(h->rx + 1);
		if (nread)
			queue_rx(h, h->rx + 3, nread < m ? nread : m);
		bw = get16(h->rx + 3 + m);		/* bytes the chip took */
		if (bw == m) {
			deliver(h);
			return 0;
		}
		if (bw > m) {
			deliver(h);
			return -EIO;
		}
		m -= bw;
		memmove(h->tx + 3, h->tx + 3 + bw, m);
	}
	deliver(h);
	return -EIO;
}

int zs_poll(struct zs_hub *h)
{
	size_t n;
	int ret;

	memset(h->tx, 0, 3);
	h->tx[0] = ZS_SSI_READ;
	ret = h->ops->xfer(h->ctx, h->tx, h->rx, 3);
	if (ret)
		return ret;
	n = get16(h->rx + 1);
	if (!n)
		return 0;
	if (n > ZS_SSI_MAX_READ)
		n = ZS_SSI_MAX_READ;
	memset(h->tx, 0, n + 3);
	h->tx[0] = ZS_SSI_READ;
	ret = h->ops->xfer(h->ctx, h->tx, h->rx, n + 3);
	if (ret)
		return ret;
	if (get16(h->rx + 1) < n)
		n = get16(h->rx + 1);
	queue_rx(h, h->rx + 3, n);
	deliver(h);
	return (int)n;
}

/* poll until *flag or ms elapsed; true if *flag */
static bool wait_flag(struct zs_hub *h, const bool *flag, unsigned int ms)
{
	unsigned long end = h->ops->now_ms(h->ctx) + ms;
	int r;

	while (!*flag) {
		if ((long)(h->ops->now_ms(h->ctx) - end) > 0)
			break;
		r = zs_poll(h);
		if (r < 0)
			break;
		if (!r)
			h->ops->idle(h->ctx);
	}
	return *flag;
}

/* poll until fewer than `limit` reliable packets wait for an ack */
static bool wait_window(struct zs_hub *h, unsigned int limit, unsigned int ms)
{
	unsigned long end = h->ops->now_ms(h->ctx) + ms;
	int r;

	while (h->rsent - h->racked >= limit) {
		if ((long)(h->ops->now_ms(h->ctx) - end) > 0)
			return false;
		r = zs_poll(h);
		if (r < 0)
			return false;
		if (!r)
			h->ops->idle(h->ctx);
	}
	return true;
}

/* ---------------------------------------------------------------- TL, RPC */

static int tl_send(struct zs_hub *h, const u8 *p, size_t n, bool reliable, u16 ext)
{
	size_t f = zs_tl_build(&h->tl, p, n, reliable, ext, h->frame, sizeof(h->frame));

	if (!f)
		return -EMSGSIZE;
	if (reliable)
		h->rsent++;
	return ssi_write(h, h->frame, f);
}

static int rpc_send(struct zs_hub *h, u8 id, const u8 *d, size_t n, bool reliable)
{
	size_t hl;

	if (n + 3 > sizeof(h->out))
		return -EMSGSIZE;
	hl = zs_rpc_head(h->out, id, n);
	memcpy(h->out + hl, d, n);
	return tl_send(h, h->out, hl + n, reliable, 0);
}

static int ssp_record(struct zs_hub *h, const u8 *p, size_t n)
{
	size_t hl;

	/* RPC 32: [le16 n][the SSP bytes], built in place */
	if (n > ZS_SSP_MAX_WRITE)
		return -EMSGSIZE;
	hl = zs_rpc_head(h->out, ZS_RPC_SSP_TX, n + 2);
	put16(h->out + hl, (u16)n);
	memcpy(h->out + hl + 2, p, n);
	return tl_send(h, h->out, hl + 2 + n, false, 0);
}

static void ssp_timestamp(struct zs_hub *h)
{
	u8 b[ZS_SSP_HDR + 8];
	u64 t = h->ops->boottime_ns(h->ctx);

	zs_ssp_head(b, ZS_TIMESTAMP, 8, ZS_AP2HUB_WRITE);
	put32(b + ZS_SSP_HDR, (u32)t);
	put32(b + ZS_SSP_HDR + 4, (u32)(t >> 32));
	ssp_record(h, b, sizeof(b));
}

/* ---------------------------------------------------------------- boot */

static void reset_reliable(struct zs_hub *h)
{
	h->tl.rseq = 0;
	h->tl.ack_due = false;
	h->rsent = h->racked = 0;
	h->rack_valid = false;
}

/* bcm477x_hello (SAM): MCU_REQ up, wait MCU_RESP, nudge every 20 ms */
static bool hello(struct zs_hub *h)
{
	unsigned int i;

	h->ops->pin_set(h->ctx, ZS_PIN_MCU_REQ, 1);
	for (i = 1; i <= 100; i++) {
		if (h->ops->pin_get(h->ctx, ZS_PIN_MCU_RESP))
			return true;
		h->ops->sleep_ms(h->ctx, 1);
		if (i % 20 == 0) {
			h->ops->pin_set(h->ctx, ZS_PIN_MCU_REQ, 0);
			h->ops->sleep_ms(h->ctx, 1);
			h->ops->pin_set(h->ctx, ZS_PIN_MCU_REQ, 1);
			h->ops->sleep_ms(h->ctx, 1);
		}
	}
	return h->ops->pin_get(h->ctx, ZS_PIN_MCU_RESP);
}

static int sync_link(struct zs_hub *h)
{
	static const u8 autobaud[36] = {
		0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80,
		0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80,
		0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80,
	};
	static const u8 sync[2] = { 0x00, 0x01 };
	int ret;

	h->got_sync = false;
	h->tl.garbage = 0;
	ret = ssi_write(h, autobaud, sizeof(autobaud));
	if (ret)
		return ret;
	h->ops->sleep_ms(h->ctx, 110);
	ret = tl_send(h, sync, sizeof(sync), false, ZS_TL_INTERNAL | ZS_TL_IGNORE_SEQ);
	if (ret)
		return ret;
	if (!wait_flag(h, &h->got_sync, 500))
		return -ETIMEDOUT;
	reset_reliable(h);
	return 0;
}

static int get_version(struct zs_hub *h)
{
	static const u8 req[2] = { ZS_RPC_VERSION_REQ, 0 };
	int ret;

	h->got_version = false;
	ret = tl_send(h, req, sizeof(req), true, 0);
	if (ret)
		return ret;
	return wait_flag(h, &h->got_version, 1000) ? 0 : -ETIMEDOUT;
}

/* the blob's F1 records as RPC 5 (address, length, data), packed per TL packet */
static int download(struct zs_hub *h, const u8 *b, size_t n)
{
	u8 *pkt = h->dl;
	size_t i = 0, used = 0;
	unsigned int sent = 0;
	int ret;

	while (i < n) {
		size_t l = get16(b + i + 1), dl = l - 4, rl = 6 + dl, need;

		need = (rl < 0x80 ? 2 : 3) + rl;
		if (need > ZS_PATCH_PAYLOAD)
			return -EINVAL;
		if (used + need > ZS_PATCH_PAYLOAD) {
			if (!wait_window(h, ZS_WINDOW, 1000))
				return -ETIMEDOUT;
			ret = tl_send(h, pkt, used, true, 0);
			if (ret)
				return ret;
			sent++;
			used = 0;
		}
		used += zs_rpc_head(pkt + used, ZS_RPC_MEM_WRITE, rl);
		memcpy(pkt + used, b + i + 3, 4);	/* address */
		put16(pkt + used + 4, (u16)dl);
		memcpy(pkt + used + 6, b + i + 7, dl);
		used += rl;
		i += 3 + l;
	}
	if (used) {
		if (!wait_window(h, ZS_WINDOW, 1000))
			return -ETIMEDOUT;
		ret = tl_send(h, pkt, used, true, 0);
		if (ret)
			return ret;
		sent++;
	}
	if (!wait_window(h, 1, 2000))
		return -ETIMEDOUT;
	return (int)sent;
}

int zs_boot(struct zs_hub *h, const u8 *blob, size_t len, u32 asic, u32 entry)
{
	static const u8 autobaud16[16] = {
		0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80,
		0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80,
	};
	/* sent by B0 once patched, from lhd's traffic; meaning not documented */
	static const u8 dbg[6] = { 0x01, 0x00, 0x21, 0x00, 0x00, 0x00 };
	u8 e[4];
	int ret;

	if (zs_patch_check(blob, len) <= 0)
		return -EINVAL;
	h->ready = false;
	h->init_done = false;
	h->tl = (struct zs_tl_tx){ 0 };
	zs_tl_rx_reset(&h->tlrx);
	zs_ssp_rx_reset(&h->ssp);
	h->rxq_len = 0;
	h->tr_open = h->tr_go = h->tr_done = false;
	reset_reliable(h);

	/* power: the 20 ms low pulse on pwr-en of lhd (beyondx, REA) and B0 */
	h->ops->pin_set(h->ctx, ZS_PIN_AP_SLEEP, 1);
	h->ops->pin_set(h->ctx, ZS_PIN_MCU_REQ, 0);
	h->ops->pin_set(h->ctx, ZS_PIN_PWR_EN, 0);
	h->ops->sleep_ms(h->ctx, 20);
	h->ops->pin_set(h->ctx, ZS_PIN_PWR_EN, 1);
	h->ops->sleep_ms(h->ctx, 20);
	if (!hello(h))
		zs_logf(h, "no MCU_RESP after MCU_REQ, going on");

	ret = ssi_write(h, autobaud16, sizeof(autobaud16));
	if (!ret)
		ret = sync_link(h);
	if (!ret)
		ret = get_version(h);
	if (ret) {
		zs_logf(h, "ROM silent (%d)", ret);
		return ret;
	}
	if (h->version[0] != asic) {
		zs_logf(h, "chip %#x, patch for %#x", h->version[0], asic);
		return -ENODEV;
	}
	zs_logf(h, "ROM %#x %u, sending %u patch bytes", h->version[0], h->version[1],
		(unsigned int)len);
	ret = download(h, blob, len);
	if (ret < 0) {
		zs_logf(h, "patch download failed (%d)", ret);
		return ret;
	}
	zs_logf(h, "patch sent in %d packets, all acknowledged", ret);
	put32(e, entry);
	ret = rpc_send(h, ZS_RPC_JUMP, e, sizeof(e), false);
	if (ret)
		return ret;
	h->ops->sleep_ms(h->ctx, 45);
	ret = sync_link(h);
	if (!ret)
		ret = get_version(h);
	if (ret) {
		zs_logf(h, "patched firmware silent (%d)", ret);
		return ret;
	}
	ret = rpc_send(h, ZS_RPC_DEBUG, dbg, sizeof(dbg), false);
	if (ret)
		return ret;
	h->ready = true;
	zs_logf(h, "patched firmware %u running", h->version[1]);
	return 0;
}

/* ---------------------------------------------------------------- SSP */

int zs_ssp_cmd(struct zs_hub *h, u8 cmd, u16 opts, const u8 *wbuf, u8 *rbuf, u16 len)
{
	u8 hd[ZS_SSP_HDR];
	int ret;

	if (!h->ready)
		return -EAGAIN;
	if (len > ZS_SSP_MAX_WRITE)
		return -EMSGSIZE;
	zs_ssp_head(hd, cmd, len, opts);
	h->tr_wbuf = wbuf;
	h->tr_rbuf = rbuf;
	h->tr_len = len;
	h->tr_go = h->tr_done = false;
	h->tr_open = len != 0;
	if (len)
		zs_ssp_expect(&h->ssp, opts, len);
	ret = ssp_record(h, hd, sizeof(hd));
	if (ret || !len) {
		h->tr_open = false;
		zs_ssp_disarm(&h->ssp);
		return ret;
	}
	if (!wait_flag(h, &h->tr_done, 1000)) {
		zs_ssp_disarm(&h->ssp);
		h->tr_open = false;
		h->timeouts++;
		zs_logf(h, "SSP %#x: no answer (%u in a row)", cmd, h->timeouts);
		return -ETIMEDOUT;
	}
	h->tr_open = false;
	h->timeouts = 0;
	return 0;
}

int zs_init_mcu(struct zs_hub *h, const struct zs_init_cmd *t, unsigned int n)
{
	u8 buf[8];
	unsigned int i;
	int ret;

	/* SAM waits for mcu_init_done (INIT_DONE from the hub), B0 sleeps 900 ms */
	if (!wait_flag(h, &h->init_done, 1500))
		zs_logf(h, "no INIT_DONE from the hub, going on");
	ssp_timestamp(h);
	ret = zs_ssp_cmd(h, ZS_WHOAMI, ZS_AP2HUB_READ, NULL, buf, 1);
	if (ret)
		return ret;
	if (buf[0] != ZS_DEVICE_ID) {
		zs_logf(h, "WHOAMI %#x, expected %#x", buf[0], ZS_DEVICE_ID);
		return -ENODEV;
	}
	for (i = 0; i < n; i++) {
		memset(buf, 0, sizeof(buf));
		if (t[i].data || !t[i].len)
			ret = zs_ssp_cmd(h, t[i].cmd, ZS_AP2HUB_WRITE, t[i].data, NULL, t[i].len);
		else
			ret = zs_ssp_cmd(h, t[i].cmd, ZS_AP2HUB_READ, NULL, buf,
					 t[i].len > sizeof(buf) ? sizeof(buf) : t[i].len);
		if (ret) {
			zs_logf(h, "init %#x: %d", t[i].cmd, ret);
			return ret;
		}
		if (t[i].cmd == ZS_SCANNING)
			h->present = (u64)get32(buf) | (u64)get32(buf + 4) << 32;
		else if (t[i].cmd == ZS_FW_REV)
			h->fw_rev = get32(buf);
	}
	zs_logf(h, "hub ready: revision %u, sensors %#llx", h->fw_rev,
		(unsigned long long)h->present);
	return 0;
}

/*
 * add: type, le32 delay (ms), le32 batch (0), options (0): 10 bytes;
 * remove: type, le32 delay: 5 bytes, as stock (SAM a412cfa, ssp_sysfs.c
 * change_sensor_delay -> send_instruction(REMOVE_SENSOR, type, buf, 4),
 * ssp_i2c.c: length = 4 + 1) and beyondx's ztoscsf-sensord; B0 sends 10.
 * Options AP2HUB_WRITE without a transaction index, as stock
 * send_instruction (ssp_i2c.c l.295; the index is only on ssp_debug.c's
 * big-data reads); beyondx adds one, the hub echoes it either way.
 */
int zs_sensor(struct zs_hub *h, u8 type, bool on, u32 delay_ms)
{
	u8 b[10] = { type };

	put32(b + 1, delay_ms);
	return zs_ssp_cmd(h, on ? ZS_SENSOR_ADD : ZS_SENSOR_REMOVE, ZS_AP2HUB_WRITE,
			  b, NULL, on ? 10 : 5);
}

void zs_power_off(struct zs_hub *h)
{
	h->ready = false;
	h->ops->pin_set(h->ctx, ZS_PIN_MCU_REQ, 0);
	h->ops->pin_set(h->ctx, ZS_PIN_PWR_EN, 0);
}

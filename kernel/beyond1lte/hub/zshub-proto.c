// SPDX-License-Identifier: GPL-2.0-only
/*
 * ztOS (Galaxy S10, beyond1lte): protocol layer of our BCM4775 sensor hub
 * driver. See zshub-proto.h for the layers and the sources read.
 *
 * Written for ztOS by x13alx, with Claude (Anthropic), 2026-12-12.
 */
#include "zshub-proto.h"

#ifdef __KERNEL__
#include <linux/string.h>
#else
#include <string.h>
#endif

static u16 get16(const u8 *p) { return p[0] | p[1] << 8; }
static u32 get32(const u8 *p) { return get16(p) | (u32)get16(p + 2) << 16; }
static u64 get64(const u8 *p) { return get32(p) | (u64)get32(p + 4) << 32; }

/* ---------------------------------------------------------------- TL */

/*
 * CRC-8, polynomial x^8 + x^6 + x^3 + x^2 + 1 (0x4d), MSB first, from 0,
 * over the packet without its first byte (the sequence); the two nibbles of
 * the result are swapped. Check value: the stock sync packet
 * 02 80 03 00 00 00 01 gives b1 (zs_crc on bytes 1..6 of it, the test).
 */
static u8 crc_step(u8 c, const u8 *p, size_t n)
{
	unsigned int b;

	while (n--) {
		c ^= *p++;
		for (b = 0; b < 8; b++)
			c = (c & 0x80) ? (u8)((c << 1) ^ 0x4d) : (u8)(c << 1);
	}
	return c;
}

static u8 nib_swap(u8 c) { return (u8)(c << 4 | c >> 4); }

u8 zs_crc(const u8 *p, size_t n)
{
	return nib_swap(crc_step(0, p, n));
}

static size_t put_esc(u8 *out, size_t o, u8 b)
{
	if (b == ZS_ESC || b == 0x11 || b == 0x13) {
		out[o++] = ZS_ESC;
		out[o++] = b == ZS_ESC ? 0x03 : b == 0x11 ? 0x04 : 0x05;
	} else {
		out[o++] = b;
	}
	return o;
}

size_t zs_tl_build(struct zs_tl_tx *tx, const u8 *payload, size_t n,
		   bool reliable, u16 ext, u8 *out, size_t outsz)
{
	u8 h[16];
	size_t hl = 3, o = 0, i;
	u16 flags = 0;
	u8 crc;

	if (n > ZS_TL_MAX || outsz < 2 * (n + sizeof(h) + 1) + 4)
		return 0;
	/* detail bytes in flag order: ACK, RELIABLE, GARBAGE, SIZE_EXT, EXT */
	if (tx->ack_due && !ext) {
		flags |= ZS_TL_ACK;
		h[hl++] = tx->ack_seq;
	}
	if (reliable) {
		flags |= ZS_TL_RELIABLE;
		h[hl++] = tx->rseq;
	}
	if (tx->garbage && !ext) {
		flags |= ZS_TL_GARBAGE;
		h[hl++] = tx->garbage > 0xff ? 0xff : (u8)tx->garbage;
	}
	if (n > 0xff) {
		flags |= ZS_TL_SIZE_EXT;
		h[hl++] = (u8)(n >> 8);
	}
	if (ext) {
		unsigned int b;

		flags |= ZS_TL_EXT;
		h[hl++] = (u8)(ext >> 8);
		for (b = 8; b < 16; b++)	/* one (empty) detail per extended flag */
			if (ext & (1u << b))
				h[hl++] = 0;
	}
	h[0] = tx->seq;
	h[1] = (u8)n;
	h[2] = (u8)flags;

	crc = nib_swap(crc_step(crc_step(0, h + 1, hl - 1), payload, n));

	out[o++] = ZS_ESC;
	out[o++] = 0x00;
	for (i = 0; i < hl; i++)
		o = put_esc(out, o, h[i]);
	for (i = 0; i < n; i++)
		o = put_esc(out, o, payload[i]);
	o = put_esc(out, o, crc);
	out[o++] = ZS_ESC;
	out[o++] = 0x01;

	/* only now that it is built: the state moves */
	tx->seq++;
	if (reliable)
		tx->rseq++;
	if (flags & ZS_TL_ACK)
		tx->ack_due = false;
	if (flags & ZS_TL_GARBAGE)
		tx->garbage = 0;
	return o;
}

int zs_tl_parse(const u8 *b, size_t len, struct zs_tl_pkt *pkt)
{
	size_t i = 3, n;
	unsigned int bit;

	if (len < 4)
		return -1;
	memset(pkt, 0, sizeof(*pkt));
	pkt->seq = b[0];
	pkt->flags = b[2];
	for (bit = 0; bit < 8; bit++)
		if (pkt->flags & (1u << bit)) {
			if (i >= len)
				return -1;
			pkt->det[bit] = b[i++];
		}
	if (pkt->flags & ZS_TL_EXT) {
		pkt->flags |= (u16)pkt->det[7] << 8;
		for (bit = 8; bit < 16; bit++)
			if (pkt->flags & (1u << bit)) {
				if (i >= len)
					return -1;
				pkt->det[bit] = b[i++];
			}
	}
	n = b[1];
	if (pkt->flags & ZS_TL_SIZE_EXT)
		n |= (size_t)pkt->det[6] << 8;
	if (i + n + 1 != len)
		return -1;
	if (zs_crc(b + 1, len - 2) != b[len - 1])
		return -1;
	pkt->data = b + i;
	pkt->len = n;
	return 0;
}

void zs_tl_rx_reset(struct zs_tl_rx *rx)
{
	rx->len = 0;
	rx->in_frame = rx->esc = rx->over = false;
	rx->garbage = 0;
	rx->dropped = 0;
}

static void rx_put(struct zs_tl_rx *rx, u8 b)
{
	if (rx->len < sizeof(rx->buf))
		rx->buf[rx->len++] = b;
	else
		rx->over = true;
}

void zs_tl_rx_feed(struct zs_tl_rx *rx, const u8 *p, size_t n, zs_pkt_fn fn, void *ctx)
{
	for (; n; n--, p++) {
		u8 b = *p;

		if (!rx->esc) {
			if (b == ZS_ESC)
				rx->esc = true;
			else if (rx->in_frame)
				rx_put(rx, b);
			else
				rx->garbage++;
			continue;
		}
		rx->esc = false;
		switch (b) {
		case 0x00:		/* start: an unfinished frame is lost */
			rx->in_frame = true;
			rx->over = false;
			rx->len = 0;
			break;
		case 0x01:		/* end */
			if (rx->in_frame) {
				if (rx->over)
					rx->dropped++;
				else
					fn(ctx, rx->buf, rx->len);
			}
			rx->in_frame = false;
			break;
		case 0x03:
		case 0x04:
		case 0x05:
			if (rx->in_frame)
				rx_put(rx, b == 0x03 ? ZS_ESC : b == 0x04 ? 0x11 : 0x13);
			break;
		default:		/* not a valid escape: drop the frame */
			if (rx->in_frame)
				rx->dropped++;
			rx->in_frame = false;
		}
	}
}

/* ---------------------------------------------------------------- RPC */

size_t zs_rpc_head(u8 *out, u8 id, size_t n)
{
	out[0] = id;
	if (n < 0x80) {
		out[1] = (u8)n;
		return 2;
	}
	if (n > ZS_RPC_MAX)
		return 0;
	out[1] = (u8)(0x80 | n >> 8);
	out[2] = (u8)n;
	return 3;
}

int zs_rpc_next(const u8 **p, size_t *n, u8 *id, const u8 **d, size_t *dn)
{
	const u8 *b = *p;
	size_t hl = 2, l;

	if (*n == 0)
		return 0;
	if (*n < 2)
		return -1;
	l = b[1];
	if (l & 0x80) {
		if (*n < 3)
			return -1;
		l = (l & 0x7f) << 8 | b[2];
		hl = 3;
	}
	if (hl + l > *n)
		return -1;
	*id = b[0];
	*d = b + hl;
	*dn = l;
	*p += hl + l;
	*n -= hl + l;
	return 1;
}

/* ---------------------------------------------------------------- SSP */

/*
 * Data bytes per sensor type, from SAM sensor_list.h (get_data_len) with
 * this phone's options (exynos9820-beyond1lte_defconfig): LIGHT_MAX_GAIN_2BYTE,
 * LIGHT_MAX_ATIME_2BYTE, LIGHT_ADDING_LUMINANCE (light 21, uncal light 21),
 * IRDATA_FOR_CAMERA (light IR 13), LIGHT_LUX_RAW (light CCT 25),
 * INTERRUPT_GYRO_SENSOR (25: 12), PROX_LIGHT_DIFF not set (proximity 7),
 * not F62 (pocket mode 26). Every item is followed by an 8-byte time.
 */
const u8 zs_data_len[ZS_SENSOR_TYPES] = {
	[0] = 6,	/* accelerometer */
	[1] = 12,	/* gyroscope */
	[2] = 13,	/* uncalibrated magnetometer */
	[3] = 6,	/* magnetometer, raw */
	[4] = 8,	/* magnetometer */
	[5] = 6,	/* pressure */
	[7] = 7,	/* proximity */
	[9] = 21,	/* light */
	[10] = 2,	/* proximity, raw */
	[13] = 1,	/* step detector */
	[14] = 1,	/* significant motion */
	[15] = 24,	/* uncalibrated gyroscope */
	[16] = 17,	/* game rotation vector */
	[17] = 17,	/* rotation vector */
	[18] = 4,	/* step counter */
	[24] = 13,	/* light, IR */
	[25] = 12,	/* interrupt gyroscope */
	[26] = 1,	/* tilt */
	[27] = 1,	/* pick-up gesture */
	[29] = 3,	/* proximity alert */
	[30] = 2,	/* light flicker */
	[31] = 25,	/* light CCT */
	[33] = 12,	/* uncalibrated accelerometer */
	[34] = 3,	/* thermistor */
	[35] = 3,	/* proximity pocket */
	[36] = 1,	/* wake-up motion */
	[37] = 1,	/* move detector */
	[38] = 1,	/* call gesture */
	[39] = 6,	/* proximity ADC calibration */
	[40] = 21,	/* uncalibrated light */
	[41] = 26,	/* pocket mode */
	[42] = 1,	/* LED cover */
	[48] = 1,	/* auto rotation */
	[50] = 1,	/* SAR back-off motion */
};

void zs_ssp_head(u8 out[ZS_SSP_HDR], u8 cmd, u16 len, u16 opts)
{
	memset(out, 0, ZS_SSP_HDR);
	out[0] = cmd;
	out[1] = (u8)len;
	out[2] = (u8)(len >> 8);
	out[3] = (u8)opts;
	out[4] = (u8)(opts >> 8);
}

void zs_ssp_rx_reset(struct zs_ssp_rx *s)
{
	s->need = 4;
	s->have = 0;
	s->state = 0;
	s->armed = false;
}

void zs_ssp_expect(struct zs_ssp_rx *s, u16 opts, u16 len)
{
	s->opts = opts;
	s->len = len;
	s->armed = true;
}

void zs_ssp_disarm(struct zs_ssp_rx *s)
{
	s->armed = false;
	if (s->state == 1) {	/* an answer half received is dropped */
		s->state = 0;
		s->need = 4;
		s->have = 0;
	}
}

static void ssp_header(struct zs_ssp_rx *s, zs_ssp_fn fn, void *ctx)
{
	u16 opts = get16(s->buf), len = get16(s->buf + 2);

	s->have = 0;
	s->need = 4;
	if ((opts & 3) == ZS_HUB2AP_WRITE) {
		if (!len || len > ZS_SSP_MAX_FRAME) {
			s->bad++;
			return;
		}
		s->state = 2;
		s->need = len;
		return;
	}
	if (!s->armed || opts != s->opts) {
		s->strays++;
		fn(ctx, ZS_EV_STRAY, NULL, opts);
		return;
	}
	if ((opts & 3) == ZS_AP2HUB_READ) {
		s->state = 1;
		s->need = s->len;
		return;
	}
	/* a write: the hub is ready for the payload */
	s->armed = false;
	fn(ctx, ZS_EV_WRITE_GO, NULL, s->len);
}

void zs_ssp_feed(struct zs_ssp_rx *s, const u8 *p, size_t n, zs_ssp_fn fn, void *ctx)
{
	while (n) {
		size_t k = s->need - s->have;

		if (k > n)
			k = n;
		memcpy(s->buf + s->have, p, k);
		s->have += k;
		p += k;
		n -= k;
		if (s->have < s->need)
			continue;
		switch (s->state) {
		case 0:
			ssp_header(s, fn, ctx);
			break;
		case 1:
			s->armed = false;
			fn(ctx, ZS_EV_READ_DONE, s->buf, s->need);
			s->state = 0;
			s->need = 4;
			s->have = 0;
			break;
		default:
			s->frames++;
			fn(ctx, ZS_EV_FRAME, s->buf, s->need);
			s->state = 0;
			s->need = 4;
			s->have = 0;
		}
	}
}

int zs_frame_walk(const u8 *f, size_t len, zs_item_fn fn, void *ctx)
{
	size_t i = 0, n;
	int count = 0;
	struct zs_item it;

	while (i < len) {
		memset(&it, 0, sizeof(it));
		it.kind = f[i++];
		switch (it.kind) {
		case ZS_IT_DATA:
		case ZS_IT_VDIS:
			/* VDIS carries an index and flags in place of the time: SAM get_timestamp() */
			if (i >= len)
				goto stop;
			it.sensor = f[i++];
			if (it.sensor >= ZS_SENSOR_TYPES || !zs_data_len[it.sensor])
				goto stop;
			n = zs_data_len[it.sensor];
			if (i + n + 8 > len)
				goto stop;
			it.data = f + i;
			it.len = n;
			it.ts = get64(f + i + n);
			i += n + 8;
			break;
		case ZS_IT_DEBUG:
			if (i + 2 > len)
				goto stop;
			n = get16(f + i);
			i += 2;
			if (i + n > len)
				goto stop;
			it.data = f + i;
			it.len = n;
			i += n;
			break;
		case ZS_IT_META:
			if (i + 2 > len)
				goto stop;
			it.data = f + i;
			it.len = 1;
			it.sensor = f[i + 1];
			i += 2;
			break;
		case ZS_IT_GYRO_CAL:
			if (i + 12 > len)
				goto stop;
			it.data = f + i;
			it.len = 12;
			i += 12;
			break;
		case ZS_IT_TS_OFFSET:
			if (i + 8 > len)
				goto stop;
			it.ts = get64(f + i);
			i += 8;
			break;
		case ZS_IT_INIT_DONE:
		case ZS_IT_TIME_SYNC:
			break;
		default:	/* big data, magnetometer calibration, others: not sized here */
			goto stop;
		}
		fn(ctx, &it);
		count++;
	}
	return count;
stop:
	return -(count + 1);
}

/* ---------------------------------------------------------------- patch */

static const char *find(const char *f, size_t n, const char *key)
{
	size_t k = strlen(key), i;

	for (i = 0; i + k <= n; i++)
		if (!memcmp(f + i, key, k))
			return f + i + k;
	return NULL;
}

static int hexval(char c)
{
	if (c >= '0' && c <= '9')
		return c - '0';
	if (c >= 'a' && c <= 'f')
		return c - 'a' + 10;
	if (c >= 'A' && c <= 'F')
		return c - 'A' + 10;
	return -1;
}

/* a number after key, up to '>': 0x... hexadecimal, otherwise decimal */
static int num_after(const char *f, size_t n, const char *key, u32 *v)
{
	const char *p = find(f, n, key), *end = f + n;
	u64 x = 0;
	int base = 10, d, digits = 0;

	if (!p)
		return -1;
	if (p + 2 <= end && p[0] == '0' && (p[1] == 'x' || p[1] == 'X')) {
		base = 16;
		p += 2;
	}
	for (; p < end && *p != '>'; p++) {
		d = hexval(*p);
		if (d < 0 || d >= base)
			return -1;
		x = x * base + d;
		if (x > 0xffffffffu)
			return -1;
		digits++;
	}
	if (p >= end || !digits)
		return -1;
	*v = (u32)x;
	return 0;
}

int zs_patch_header(const char *f, size_t n, struct zs_patch_hdr *h)
{
	const char *b, *e;

	memset(h, 0, sizeof(*h));
	if (num_after(f, n, "<AsicVersion=", &h->asic) ||
	    num_after(f, n, "<PatchAddress=", &h->entry) ||
	    num_after(f, n, "<BlobLength=", &h->blob_len))
		return -1;
	b = find(f, n, "<Blob=");
	if (!b)
		return -1;
	for (e = b; e < f + n && *e != '>'; e++)
		;
	if (e >= f + n)
		return -1;
	h->blob_off = b - f;
	h->blob_end = e - f;
	return 0;
}

size_t zs_patch_blob(const char *f, const struct zs_patch_hdr *h, u8 *out, size_t outsz)
{
	size_t i, o = 0;
	int hi = -1, v;

	for (i = h->blob_off; i < h->blob_end && o < outsz; i++) {
		v = hexval(f[i]);
		if (v < 0)
			continue;	/* spaces, line breaks */
		if (hi < 0) {
			hi = v;
		} else {
			out[o++] = (u8)(hi << 4 | v);
			hi = -1;
		}
	}
	return o;
}

int zs_patch_check(const u8 *b, size_t n)
{
	size_t i = 0, l;
	int count = 0;

	while (i < n) {
		if (b[i] != 0xf1 || i + 7 > n)
			return -1;
		l = get16(b + i + 1);
		if (l < 4 || i + 3 + l > n)
			return -1;
		i += 3 + l;
		count++;
	}
	return count;
}

/* ---------------------------------------------------------------- compass */

/* atan(k / 32) in millidegrees, k = 0..32; linear in between: 5 mdeg at worst */
static const u16 zs_atan_tab[33] = {
	0, 1790, 3576, 5356, 7125, 8881, 10620, 12339, 14036, 15709, 17354,
	18970, 20556, 22109, 23629, 25115, 26565, 27979, 29358, 30700, 32005,
	33275, 34509, 35707, 36870, 37999, 39094, 40156, 41186, 42184, 43152,
	44091, 45000,
};

s32 zs_atan2_mdeg(s64 y, s64 x)
{
	u64 ay = y < 0 ? -(u64)y : (u64)y, ax = x < 0 ? -(u64)x : (u64)x;
	u64 lo = ay < ax ? ay : ax, hi = ay < ax ? ax : ay, q;
	u32 k, f;
	s32 a;

	if (!hi)
		return 0;
	while (hi >> 40) {		/* lo << 16 must not overflow */
		hi >>= 1;
		lo >>= 1;
	}
	q = (lo << 16) / hi;		/* tan of the angle within the octant, Q16 */
	k = (u32)(q >> 11);
	f = (u32)(q & 0x7ff);
	if (k >= 32)
		a = 45000;
	else
		a = zs_atan_tab[k] + (s32)(((zs_atan_tab[k + 1] - zs_atan_tab[k]) * f) >> 11);
	if (ay > ax)
		a = 90000 - a;
	if (x < 0)
		a = 180000 - a;
	if (y < 0)
		a = 360000 - a;
	return a % 360000;
}

static u64 zs_isqrt(u64 v)
{
	u64 r = 0, b = 1ULL << 62;

	while (b > v)
		b >>= 2;
	while (b) {
		if (v >= r + b) {
			v -= r + b;
			r = (r >> 1) + b;
		} else {
			r >>= 1;
		}
		b >>= 2;
	}
	return r;
}

/*
 * As Android's SensorManager.getRotationMatrix() and getOrientation() define
 * it (the math, not their code): with gravity A and field E, H = E x A
 * points east and N = A x H north, in the device frame; the azimuth is the
 * angle whose sine and cosine are H_y / |H| and N_y / |N|. Since A and H are
 * perpendicular, |N| = |A| |H|, so atan2(H_y |A|, N_y) needs no division.
 */
s32 zs_heading_mdeg(const s16 mag[3], const s16 acc[3])
{
	s64 ex = mag[0], ey = mag[1], ez = mag[2];
	s64 ax = acc[0], ay = acc[1], az = acc[2];
	s64 hx = ey * az - ez * ay, hy = ez * ax - ex * az, hz = ex * ay - ey * ax;
	s64 ny = az * hx - ax * hz;
	u64 na = zs_isqrt((u64)(ax * ax + ay * ay + az * az));

	if (!na || (!hx && !hy && !hz))
		return -1;
	return zs_atan2_mdeg(hy * (s64)na, ny);
}

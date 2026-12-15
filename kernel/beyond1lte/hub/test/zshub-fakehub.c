// SPDX-License-Identifier: GPL-2.0-only
/*
 * ztOS (Galaxy S10): a fake BCM4775 on the PC, behind zshub-boot.c, to try
 * the whole power-up of our hub driver without the phone
 * (scripts/test-zshub-proto.sh, part D). Virtual clock: sleeps cost nothing.
 *
 * What the fake chip does, as the real one is described by SAM a412cfa
 * (bcm_gps_spi.c, ssp_bbd.c), B0 afb7f3a2a and beyondx b05e159:
 *  - SSI: 0x58 write (2-byte length, flow control word after the data),
 *    0x50 read (2-byte length); full duplex: bytes waiting for the host ride
 *    on a write too; powered only after pwr-en goes 0 -> 1;
 *  - TL: answers the sync packet (INTERNAL), acknowledges reliable packets
 *    (RACK, cumulative when asked), checks every CRC;
 *  - ROM: answers the version (ASIC id), takes RPC 5 records and compares
 *    each with the patch it expects, then RPC 46 (jump);
 *  - patched: version 545126, INIT_DONE, SSP: echo of a write header,
 *    answer of a read, timestamps, sensor add and remove, a light sample.
 * Its own packets are built here byte by byte (not by zshub-proto), so a
 * mistake in the driver's TL code does not cancel out.
 *
 * Written for ztOS by x13alx, with Claude (Anthropic), 2026-12-12.
 */
#include <errno.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../zshub-boot.h"

/* ------------------------------------------------------------ fake chip */

struct fake {
	/* behaviour */
	int dead;		/* never powers */
	u32 asic;
	int ack_every;		/* acknowledge every Nth reliable packet (cumulative) */
	int fc_short;		/* take only half of every Nth write */
	int ignore_whoami;
	/* pins */
	int pwr, req;
	/* state: 0 off, 1 ROM, 2 patched */
	int state;
	u8 out[1 << 17];
	size_t out_len;
	struct zs_tl_rx rx;
	u8 seq;
	unsigned int reliable_seen, writes;
	int unacked;		/* a reliable packet not acknowledged yet */
	u8 last_rseq;
	/* patch check */
	const u8 *blob;
	size_t blob_len, blob_pos;
	unsigned int rec_ok, rec_bad;
	size_t remove_len;	/* payload of the last REMOVE (stock: 5) */
	u32 entry;
	int jumped;
	/* SSP */
	int ssp_wait;		/* a write header was echoed */
	u8 pend_cmd;
	u16 pend_len, pend_opts;
	u8 cmds[64];
	unsigned int ncmds, timestamps, frames_sent;
	u64 sensors;
	u8 last_write[32];
};

static struct fake F;
static unsigned long clock_ms;

static void chip_raw(u16 flags, const u8 *det, unsigned int ndet, const u8 *p, size_t n)
{
	u8 b[ZS_TL_MAX + 32];
	size_t l = 0, i;

	b[l++] = F.seq++;
	b[l++] = (u8)n;
	b[l++] = (u8)flags;
	for (i = 0; i < ndet; i++)
		b[l++] = det[i];
	memcpy(b + l, p, n);
	l += n;
	b[l] = zs_crc(b + 1, l - 1);
	l++;
	F.out[F.out_len++] = 0xb0;
	F.out[F.out_len++] = 0x00;
	for (i = 0; i < l; i++) {
		u8 c = b[i];

		if (c == 0xb0 || c == 0x11 || c == 0x13) {
			F.out[F.out_len++] = 0xb0;
			F.out[F.out_len++] = c == 0xb0 ? 3 : c == 0x11 ? 4 : 5;
		} else {
			F.out[F.out_len++] = c;
		}
	}
	F.out[F.out_len++] = 0xb0;
	F.out[F.out_len++] = 0x01;
}

static void chip_rpc(u8 id, const u8 *d, size_t n)
{
	u8 p[ZS_TL_MAX];
	size_t l = 0;

	p[l++] = id;
	if (n < 0x80) {
		p[l++] = (u8)n;
	} else {
		p[l++] = (u8)(0x80 | n >> 8);
		p[l++] = (u8)n;
	}
	memcpy(p + l, d, n);
	chip_raw(0, NULL, 0, p, l + n);
}

static void chip_ssp(const u8 *d, size_t n)
{
	u8 p[ZS_TL_MAX];

	p[0] = (u8)n;
	p[1] = (u8)(n >> 8);
	memcpy(p + 2, d, n);
	chip_rpc(ZS_RPC_SSP_RX, p, n + 2);
}

static void chip_frame(const u8 *f, size_t n)
{
	u8 b[256];

	b[0] = ZS_HUB2AP_WRITE;
	b[1] = 0;
	b[2] = (u8)n;
	b[3] = (u8)(n >> 8);
	memcpy(b + 4, f, n);
	chip_ssp(b, n + 4);
	F.frames_sent++;
}

static void chip_version(void)
{
	u32 v = F.state == 2 ? 545126 : 0x1234;
	u8 d[8] = { (u8)F.asic, (u8)(F.asic >> 8), (u8)(F.asic >> 16), (u8)(F.asic >> 24),
		    (u8)v, (u8)(v >> 8), (u8)(v >> 16), (u8)(v >> 24) };

	chip_rpc(ZS_RPC_VERSION, d, 8);
	if (F.state == 2) {
		static const u8 done[] = { ZS_IT_INIT_DONE };

		chip_frame(done, 1);
	}
}

static void light_sample(void)
{
	u8 f[2 + 21 + 8] = { ZS_IT_DATA, 9 };
	int i;

	for (i = 0; i < 21; i++)
		f[2 + i] = (u8)(0x10 + i);
	f[2 + 21] = 0x2a;		/* time 0x2a */
	chip_frame(f, sizeof(f));
}

static void ssp_answer(u8 cmd, u16 opts, u16 len)
{
	u8 b[4 + 64] = { (u8)opts, (u8)(opts >> 8), (u8)len, (u8)(len >> 8) };

	memset(b + 4, 0, 64);
	switch (cmd) {
	case ZS_WHOAMI:
		b[4] = ZS_DEVICE_ID;
		break;
	case ZS_SCANNING:	/* accel, gyro, mag, pressure, prox, light */
		b[4] = 0xb3;
		b[5] = 0x02;
		break;
	case ZS_FW_REV:
		b[4] = 0x50; b[5] = 0xde; b[6] = 0x22; b[7] = 0x01;	/* 19062352 */
		break;
	}
	chip_ssp(b, 4 + len);
}

static void ssp_in(const u8 *d, size_t n)
{
	u16 len, opts;
	u8 cmd;

	if (F.ssp_wait) {		/* the payload of an echoed write */
		F.ssp_wait = 0;
		if (n != F.pend_len) {
			F.rec_bad++;
			return;
		}
		memcpy(F.last_write, d, n < sizeof(F.last_write) ? n : sizeof(F.last_write));
		if (F.pend_cmd == ZS_SENSOR_ADD) {
			F.sensors |= 1ull << d[0];
			if (d[0] == 9)
				light_sample();
		} else if (F.pend_cmd == ZS_SENSOR_REMOVE) {
			F.remove_len = n;
			F.sensors &= ~(1ull << d[0]);
		}
		return;
	}
	if (n < ZS_SSP_HDR)
		return;
	cmd = d[0];
	len = d[1] | d[2] << 8;
	opts = d[3] | d[4] << 8;
	if (cmd == ZS_TIMESTAMP && n == ZS_SSP_HDR + 8) {	/* header and time together */
		F.timestamps++;
		return;
	}
	if (F.ncmds < sizeof(F.cmds))
		F.cmds[F.ncmds++] = cmd;
	if ((opts & 3) == ZS_AP2HUB_READ) {
		if (cmd == ZS_WHOAMI && F.ignore_whoami)
			return;
		ssp_answer(cmd, opts, len);
	} else if (len) {
		u8 echo[4] = { (u8)opts, (u8)(opts >> 8), (u8)len, (u8)(len >> 8) };

		F.ssp_wait = 1;
		F.pend_cmd = cmd;
		F.pend_len = len;
		F.pend_opts = opts;
		chip_ssp(echo, 4);
	}
}

static void mem_write(const u8 *d, size_t n)
{
	size_t l;

	if (n < 6 || !F.blob)
		return;
	l = d[4] | d[5] << 8;
	/* the next F1 record of the patch: same address, same bytes */
	if (F.blob_pos + 7 + l <= F.blob_len && F.blob[F.blob_pos] == 0xf1 &&
	    (size_t)(F.blob[F.blob_pos + 1] | F.blob[F.blob_pos + 2] << 8) == l + 4 &&
	    !memcmp(F.blob + F.blob_pos + 3, d, 4) && n == 6 + l &&
	    !memcmp(F.blob + F.blob_pos + 7, d + 6, l))
		F.rec_ok++;
	else
		F.rec_bad++;
	F.blob_pos += 7 + l;
}

static void chip_pkt(void *ctx, const u8 *b, size_t n)
{
	struct zs_tl_pkt p;
	const u8 *q, *d;
	size_t qn, dn;
	u8 id;

	(void)ctx;
	if (zs_tl_parse(b, n, &p)) {
		F.rec_bad++;
		return;
	}
	if (p.flags & ZS_TL_INTERNAL) {		/* sync: answer with INTERNAL */
		static const u8 det[3] = { 0x01, 0x00, 0x00 };	/* ext byte, 1 detail */
		static const u8 pl[2] = { 0x00, 0x01 };

		chip_raw(ZS_TL_EXT, det, 2, pl, 2);
		return;
	}
	if (p.flags & ZS_TL_RELIABLE) {
		F.reliable_seen++;
		F.last_rseq = p.det[1];
		F.unacked = 1;
		if (!F.ack_every || F.reliable_seen % F.ack_every == 0) {
			u8 det[1] = { p.det[1] };

			chip_raw(ZS_TL_RACK, det, 1, NULL, 0);
			F.unacked = 0;
		}
	}
	q = p.data;
	qn = p.len;
	while (zs_rpc_next(&q, &qn, &id, &d, &dn) == 1) {
		switch (id) {
		case ZS_RPC_VERSION_REQ:
			chip_version();
			break;
		case ZS_RPC_MEM_WRITE:
			if (F.state == 1)
				mem_write(d, dn);
			break;
		case ZS_RPC_JUMP:
			if (F.state == 1 && dn == 4) {
				F.entry = d[0] | d[1] << 8 | d[2] << 16 | (u32)d[3] << 24;
				F.jumped = 1;
				F.state = 2;
			}
			break;
		case ZS_RPC_SSP_TX:
			if (F.state == 2 && dn >= 2)
				ssp_in(d + 2, d[0] | d[1] << 8);
			break;
		}
	}
}

/* ------------------------------------------------------------ host ops */

static int f_xfer(void *ctx, const u8 *tx, u8 *rx, size_t len)
{
	size_t k, m;

	(void)ctx;
	memset(rx, 0, len);
	if (!F.state)
		return 0;		/* unpowered: MISO stays low */
	k = F.out_len;
	if (tx[0] == ZS_SSI_WRITE) {
		m = tx[1] | tx[2] << 8;
		if (len != m + 5)
			return -1;
		/* full duplex: waiting bytes go out while the host writes */
		rx[1] = (u8)k;
		rx[2] = (u8)(k >> 8);
		if (k > m)
			k = m;
		memcpy(rx + 3, F.out, k);
		memmove(F.out, F.out + k, F.out_len - k);
		F.out_len -= k;
		if (F.fc_short && ++F.writes % F.fc_short == 0 && m > 1)
			m /= 2;			/* the chip takes only part of it */
		zs_tl_rx_feed(&F.rx, tx + 3, m, chip_pkt, NULL);
		rx[3 + (tx[1] | tx[2] << 8)] = (u8)m;
		rx[4 + (tx[1] | tx[2] << 8)] = (u8)(m >> 8);
		return 0;
	}
	if (tx[0] == ZS_SSI_READ) {
		/* the host only polls: a late cumulative ack goes out now */
		if (len == 3 && F.unacked) {
			u8 det[1] = { F.last_rseq };

			chip_raw(ZS_TL_RACK, det, 1, NULL, 0);
			F.unacked = 0;
			k = F.out_len;
		}
		if (len > 3 && k > len - 3)
			k = len - 3;
		rx[1] = (u8)k;
		rx[2] = (u8)(k >> 8);
		if (len > 3) {
			memcpy(rx + 3, F.out, k);
			memmove(F.out, F.out + k, F.out_len - k);
			F.out_len -= k;
		}
		return 0;
	}
	return -1;
}

static void f_pin_set(void *ctx, enum zs_pin pin, int v)
{
	(void)ctx;
	if (pin == ZS_PIN_PWR_EN) {
		if (v && !F.pwr && !F.dead) {	/* power-up: ROM, empty link */
			F.state = 1;
			F.out_len = 0;
			F.seq = 0;
			zs_tl_rx_reset(&F.rx);
			F.blob_pos = 0;
			F.jumped = 0;
		}
		if (!v)
			F.state = 0;
		F.pwr = v;
	} else if (pin == ZS_PIN_MCU_REQ) {
		F.req = v;
	}
}

static int f_pin_get(void *ctx, enum zs_pin pin)
{
	(void)ctx;
	return pin == ZS_PIN_MCU_RESP ? (F.state && F.req) : 0;
}

static void f_sleep(void *ctx, unsigned int ms) { (void)ctx; clock_ms += ms; }
static void f_idle(void *ctx) { (void)ctx; clock_ms += 1; }
static unsigned long f_now(void *ctx) { (void)ctx; return clock_ms; }
static u64 f_boot_ns(void *ctx) { (void)ctx; return (u64)clock_ms * 1000000; }

static int verbose;
static char last_log[160];

static void f_log(void *ctx, const char *m)
{
	(void)ctx;
	snprintf(last_log, sizeof(last_log), "%s", m);
	if (verbose)
		printf("   log: %s\n", m);
}

static int light_items;
static u8 light_data[21];

static void f_item(void *ctx, const struct zs_item *it)
{
	(void)ctx;
	if (it->kind == ZS_IT_DATA && it->sensor == 9 && it->len == 21) {
		light_items++;
		memcpy(light_data, it->data, 21);
	}
}

static const struct zs_ops ops = {
	.xfer = f_xfer, .pin_set = f_pin_set, .pin_get = f_pin_get,
	.sleep_ms = f_sleep, .idle = f_idle, .now_ms = f_now,
	.boottime_ns = f_boot_ns, .log = f_log, .item = f_item,
};

/* ------------------------------------------------------------ tests */

static int ok, ko;

static void check(int c, const char *name)
{
	printf("%s %s\n", c ? "OK" : "KO", name);
	c ? ok++ : ko++;
}

static struct zs_hub H;
static u8 *blob;
static size_t blob_len;
static u32 asic = 0x004775b0, entry = 0x00800161;

static void fresh(void)
{
	memset(&F, 0, sizeof(F));
	F.asic = asic;
	F.blob = blob;
	F.blob_len = blob_len;
	zs_tl_rx_reset(&F.rx);
	clock_ms = 0;
	light_items = 0;
	zs_hub_init(&H, &ops, NULL);
}

/* a small patch: 40 records of 600 bytes, addresses from 0x00800000 */
static void synthetic_patch(void)
{
	size_t i, o = 0, j;

	blob_len = 40 * (7 + 600);
	blob = malloc(blob_len);
	for (i = 0; i < 40; i++) {
		u32 a = 0x00800000 + (u32)i * 600;

		blob[o++] = 0xf1;
		blob[o++] = (u8)(604 & 0xff);
		blob[o++] = (u8)(604 >> 8);
		blob[o++] = (u8)a; blob[o++] = (u8)(a >> 8);
		blob[o++] = (u8)(a >> 16); blob[o++] = (u8)(a >> 24);
		for (j = 0; j < 600; j++)	/* every escaped byte appears */
			blob[o++] = (u8)(j * 7 + i);
	}
}

static int load_patch(const char *path)
{
	struct zs_patch_hdr h;
	FILE *fp = fopen(path, "rb");
	char *f;
	long n;

	if (!fp)
		return -1;
	fseek(fp, 0, SEEK_END);
	n = ftell(fp);
	fseek(fp, 0, SEEK_SET);
	f = malloc(n);
	if (fread(f, 1, n, fp) != (size_t)n || zs_patch_header(f, n, &h)) {
		fclose(fp);
		return -1;
	}
	fclose(fp);
	blob = malloc(h.blob_len);
	blob_len = zs_patch_blob(f, &h, blob, h.blob_len);
	asic = h.asic;
	entry = h.entry;
	free(f);
	return blob_len == h.blob_len ? 0 : -1;
}

int main(int argc, char **argv)
{
	unsigned int i;
	int r, same;
	u64 t0;

	if (argc > 1 && !strcmp(argv[1], "-v")) {
		verbose = 1;
		argc--;
		argv++;
	}
	if (argc > 1 && load_patch(argv[1]) == 0)
		printf("   patch %s: %zu bytes, %d records\n", argv[1], blob_len,
		       zs_patch_check(blob, blob_len));
	else
		synthetic_patch();

	/* D1 the whole power-up */
	fresh();
	r = zs_boot(&H, blob, blob_len, asic, entry);
	check(r == 0 && H.ready, "D1 boot: patched firmware answers");
	check(F.rec_bad == 0 && F.rec_ok == (unsigned int)zs_patch_check(blob, blob_len),
	      "D1 every patch record received intact, in order");
	check(F.jumped && F.entry == entry, "D1 jump to the entry point");
	check(H.version[1] == 545126, "D1 firmware version 545126");
	printf("   boot: %lu ms of virtual time, %u reliable packets\n", clock_ms, F.reliable_seen);

	/* D2 init table */
	r = zs_init_mcu(&H, zs_init_s10, zs_init_s10_n);
	check(r == 0, "D2 init: WHOAMI and table accepted");
	same = F.ncmds == zs_init_s10_n + 1 && F.cmds[0] == ZS_WHOAMI;
	for (i = 0; same && i < zs_init_s10_n; i++)
		same = F.cmds[i + 1] == zs_init_s10[i].cmd;
	check(same, "D2 commands in stock order (WHOAMI, then the 15 of the table)");
	check(H.present == 0x2b3 && H.fw_rev == 19062352, "D2 sensors present and revision read");
	check(F.timestamps >= 1, "D2 time sent to the hub");

	/* D3 a sensor */
	r = zs_sensor(&H, 9, true, 200);
	check(r == 0 && (F.sensors & (1u << 9)) && F.last_write[1] == 200,
	      "D3 light added, 200 ms");
	for (i = 0; i < 5 && !light_items; i++)
		zs_poll(&H);
	check(light_items == 1 && light_data[0] == 0x10 && light_data[20] == 0x24,
	      "D3 light sample, 21 bytes");
	r = zs_sensor(&H, 9, false, 0);
	check(r == 0 && !(F.sensors & (1u << 9)), "D3 light removed");
	check(F.remove_len == 5 && F.last_write[0] == 9,
	      "D3 remove on 5 bytes (type, delay), as stock ssp_sysfs.c");
	/* frames since boot: INIT_DONE, light; one more makes three -> time sent */
	t0 = F.timestamps;
	light_sample();
	zs_poll(&H);
	check(F.timestamps == t0 + 1, "D3 time again every third frame");
	check(zs_ssp_cmd(&H, ZS_AP_RESUME, ZS_AP2HUB_WRITE, NULL, NULL, 0) == 0,
	      "D3 bare command (0xd3) sent without waiting");

	/* D4 power off: both lines low */
	zs_power_off(&H);
	check(!F.pwr && !F.req && !H.ready, "D4 power off: pwr-en and mcu-req low");

	/* D5 dead chip: bounded failure */
	fresh();
	F.dead = 1;
	r = zs_boot(&H, blob, blob_len, asic, entry);
	printf("   dead chip: %d after %lu ms\n", r, clock_ms);
	check(r == -EIO && !H.ready && clock_ms < 5000, "D5 dead chip: takes no byte (flow control 0), -EIO, < 5 s");

	/* D6 wrong chip: nothing downloaded */
	fresh();
	F.asic = 0x004773b0;
	r = zs_boot(&H, blob, blob_len, asic, entry);
	check(r == -ENODEV && F.rec_ok == 0 && !F.jumped, "D6 other chip: refused, nothing sent");

	/* D7 cumulative acknowledgements, D8 flow control */
	fresh();
	F.ack_every = 3;
	r = zs_boot(&H, blob, blob_len, asic, entry);
	check(r == 0 && F.rec_bad == 0, "D7 acks every third packet only (cumulative)");
	fresh();
	F.fc_short = 5;
	r = zs_boot(&H, blob, blob_len, asic, entry);
	check(r == 0 && F.rec_bad == 0, "D8 chip takes half of every fifth write");

	/* D9 SSP without answer */
	fresh();
	F.ignore_whoami = 1;
	zs_boot(&H, blob, blob_len, asic, entry);
	r = zs_init_mcu(&H, zs_init_s10, zs_init_s10_n);
	check(r == -ETIMEDOUT && H.timeouts == 1, "D9 WHOAMI unanswered: timeout counted");

	/* D10 a corrupt patch is refused before powering anything */
	fresh();
	blob[0] = 0xf0;
	r = zs_boot(&H, blob, blob_len, asic, entry);
	check(r < 0 && !F.pwr, "D10 corrupt patch: refused, chip untouched");
	blob[0] = 0xf1;

	printf("%d OK, %d KO\n", ok, ko);
	return ko > 255 ? 255 : ko;
}

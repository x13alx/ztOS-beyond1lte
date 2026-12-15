// SPDX-License-Identifier: GPL-2.0-only
/*
 * ztOS (Galaxy S10): host test of zshub-proto.c, run natively in WSL by
 * scripts/test-zshub-proto.sh (no arm64 emulation, no hardware). Each check
 * prints "OK name" or "KO name"; the exit status is the KO count (max 255).
 *
 * Reference values:
 *  - the stock TL sync packet 02 80 03 00 00 00 01 has CRC b1 (the self-test
 *    pulpoff/linux-beyond0lte afb7f3a2a runs at probe, from lhd's traffic);
 *  - escaping and lengths follow SAM bbdpl/bcm_gps_spi.c and ssp_bbd.c;
 *  - the S10 data lengths follow SAM sensor_list.h with this phone's defconfig.
 *
 * Optional argument: the hub patch file (brcm/bcm4775-shub.patch, out of
 * Git); its header and records are then checked as the driver will.
 *
 * Written for ztOS by x13alx, with Claude (Anthropic), 2026-12-12.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../zshub-proto.h"

static int ko, ok;

static void check(int cond, const char *name)
{
	printf("%s %s\n", cond ? "OK" : "KO", name);
	if (cond)
		ok++;
	else
		ko++;
}

/* ---- TL packets collected by the receiver */
static u8 got[8][ZS_TL_MAX];
static size_t got_len[8];
static int ngot;

static void on_pkt(void *ctx, const u8 *p, size_t n)
{
	(void)ctx;
	if (ngot < 8) {
		memcpy(got[ngot], p, n);
		got_len[ngot++] = n;
	}
}

static void test_tl(void)
{
	static const u8 sync_pkt[] = { 0x02, 0x80, 0x03, 0x00, 0x00, 0x00, 0x01 };
	static const u8 sync_payload[] = { 0x00, 0x01 };
	struct zs_tl_tx tx = { 0 };
	struct zs_tl_rx rx;
	struct zs_tl_pkt pkt;
	u8 frame[ZS_TL_FRAME_MAX], payload[300];
	size_t n, i;
	int escapes = 0;

	check(zs_crc(sync_pkt, sizeof(sync_pkt)) == 0xb1, "crc-sync-b1");

	/* the sync packet as we build it: header 00 02 80 03 00 00, payload, b1 */
	n = zs_tl_build(&tx, sync_payload, 2, false, ZS_TL_INTERNAL | ZS_TL_IGNORE_SEQ,
			frame, sizeof(frame));
	{
		static const u8 want[] = { 0xb0, 0x00, 0x00, 0x02, 0x80, 0x03, 0x00, 0x00,
					   0x00, 0x01, 0xb1, 0xb0, 0x01 };
		check(n == sizeof(want) && !memcmp(frame, want, n), "tl-build-sync");
	}
	check(tx.seq == 1 && tx.rseq == 0, "tl-seq-after-sync");

	/* a reliable packet carrying every byte that needs escaping, size > 255 */
	for (i = 0; i < sizeof(payload); i++)
		payload[i] = (u8)i;
	payload[0] = 0xb0;
	payload[1] = 0x11;
	payload[2] = 0x13;
	tx.ack_due = true;
	tx.ack_seq = 0x42;
	tx.garbage = 7;
	n = zs_tl_build(&tx, payload, sizeof(payload), true, 0, frame, sizeof(frame));
	check(n > 0, "tl-build-300");
	for (i = 2; i + 2 < n; i++)
		if (frame[i] == 0xb0)
			escapes++, i++;
	check(escapes >= 3, "tl-escapes");
	check(!tx.ack_due && !tx.garbage && tx.rseq == 1 && tx.seq == 2, "tl-state-after");

	/* back through the receiver, with garbage before and split in 3 */
	memset(&rx, 0, sizeof(rx));
	zs_tl_rx_reset(&rx);
	ngot = 0;
	zs_tl_rx_feed(&rx, (const u8 *)"\x80\x80\x80", 3, on_pkt, NULL);
	zs_tl_rx_feed(&rx, frame, 5, on_pkt, NULL);
	zs_tl_rx_feed(&rx, frame + 5, 100, on_pkt, NULL);
	zs_tl_rx_feed(&rx, frame + 105, n - 105, on_pkt, NULL);
	check(ngot == 1 && rx.garbage == 3, "tl-rx-one-packet");
	check(ngot == 1 && zs_tl_parse(got[0], got_len[0], &pkt) == 0, "tl-parse-crc");
	check(pkt.len == sizeof(payload) && !memcmp(pkt.data, payload, pkt.len), "tl-roundtrip-data");
	check(pkt.flags == (ZS_TL_ACK | ZS_TL_RELIABLE | ZS_TL_GARBAGE | ZS_TL_SIZE_EXT) &&
	      pkt.det[0] == 0x42 && pkt.det[1] == 0 && pkt.det[5] == 7 && pkt.det[6] == 1,
	      "tl-roundtrip-details");

	/* one bit wrong: refused */
	got[0][got_len[0] / 2] ^= 0x01;
	check(zs_tl_parse(got[0], got_len[0], &pkt) == -1, "tl-bad-crc-refused");

	/* a bad escape drops the frame, the next one passes */
	ngot = 0;
	zs_tl_rx_feed(&rx, (const u8 *)"\xb0\x00\x01\xb0\x09\xb0\x01", 7, on_pkt, NULL);
	check(ngot == 0 && rx.dropped == 1, "tl-bad-escape-dropped");
	tx = (struct zs_tl_tx){ 0 };
	n = zs_tl_build(&tx, sync_payload, 2, false, 0, frame, sizeof(frame));
	zs_tl_rx_feed(&rx, frame, n, on_pkt, NULL);
	check(ngot == 1, "tl-next-frame-passes");

	/* too small an output buffer: nothing built, state unchanged */
	check(zs_tl_build(&tx, payload, sizeof(payload), true, 0, frame, 100) == 0 &&
	      tx.seq == 1 && tx.rseq == 0, "tl-no-room");
}

static void test_rpc(void)
{
	u8 buf[400];
	size_t o = 0, n, dn;
	const u8 *p, *d;
	u8 id;

	o += zs_rpc_head(buf + o, ZS_RPC_SSP_RX, 3);
	memcpy(buf + o, "\x01\x00\xaa", 3);
	o += 3;
	o += zs_rpc_head(buf + o, ZS_RPC_GNSS_RX, 200);
	check(buf[o - 3] == ZS_RPC_GNSS_RX && buf[o - 2] == 0x80 && buf[o - 1] == 200, "rpc-long-head");
	memset(buf + o, 0x5a, 200);
	o += 200;
	p = buf;
	n = o;
	check(zs_rpc_next(&p, &n, &id, &d, &dn) == 1 && id == ZS_RPC_SSP_RX && dn == 3, "rpc-first");
	check(zs_rpc_next(&p, &n, &id, &d, &dn) == 1 && id == ZS_RPC_GNSS_RX && dn == 200, "rpc-second");
	check(zs_rpc_next(&p, &n, &id, &d, &dn) == 0, "rpc-end");
	/* the first RPC whole (5 bytes), then 2 bytes of a 3-byte head */
	p = buf;
	n = 7;
	check(zs_rpc_next(&p, &n, &id, &d, &dn) == 1 && zs_rpc_next(&p, &n, &id, &d, &dn) == -1,
	      "rpc-truncated");
	p = buf;
	n = 4;
	check(zs_rpc_next(&p, &n, &id, &d, &dn) == -1, "rpc-truncated-first");
	check(zs_rpc_head(buf, 1, 0x8000) == 0, "rpc-too-long");
}

/* ---- SSP */
static int ev_count[4];
static u8 ev_data[ZS_SSP_MAX_FRAME];
static size_t ev_len;

static void on_ev(void *ctx, enum zs_ssp_ev ev, const u8 *d, size_t len)
{
	(void)ctx;
	ev_count[ev]++;
	ev_len = len;
	if (d)
		memcpy(ev_data, d, len);
}

static int items, light_seen, debug_seen, init_seen;
static u64 light_ts;

static void on_item(void *ctx, const struct zs_item *it)
{
	(void)ctx;
	items++;
	if (it->kind == ZS_IT_DATA && it->sensor == 9 && it->len == 21) {
		light_seen = 1;
		light_ts = it->ts;
	}
	if (it->kind == ZS_IT_DEBUG && it->len == 5 && !memcmp(it->data, "hello", 5))
		debug_seen = 1;
	if (it->kind == ZS_IT_INIT_DONE)
		init_seen = 1;
}

static void test_ssp(void)
{
	static struct zs_ssp_rx s;
	u8 h[ZS_SSP_HDR], f[64];
	size_t o = 0, i;
	int r;

	zs_ssp_head(h, ZS_SENSOR_ADD, 10, ZS_AP2HUB_WRITE);
	check(h[0] == 0xa1 && h[1] == 10 && h[2] == 0 && h[3] == 1 && h[4] == 0 &&
	      !h[5] && !h[6] && !h[7] && !h[8], "ssp-head");

	zs_ssp_rx_reset(&s);
	memset(ev_count, 0, sizeof(ev_count));

	/* a read of WHOAMI: echo header then 1 byte, fed one byte at a time */
	zs_ssp_expect(&s, ZS_AP2HUB_READ, 1);
	{
		static const u8 ans[] = { 0x00, 0x00, 0x01, 0x00, ZS_DEVICE_ID };

		for (i = 0; i < sizeof(ans); i++)
			zs_ssp_feed(&s, ans + i, 1, on_ev, NULL);
	}
	check(ev_count[ZS_EV_READ_DONE] == 1 && ev_len == 1 && ev_data[0] == 0x55, "ssp-read-whoami");

	/* a write: the echo asks for the payload */
	zs_ssp_expect(&s, ZS_AP2HUB_WRITE, 10);
	zs_ssp_feed(&s, (const u8 *)"\x01\x00\x0a\x00", 4, on_ev, NULL);
	check(ev_count[ZS_EV_WRITE_GO] == 1 && ev_len == 10 && !s.armed, "ssp-write-go");

	/* an echo nobody waits for */
	zs_ssp_feed(&s, (const u8 *)"\x01\x00\x0a\x00", 4, on_ev, NULL);
	check(ev_count[ZS_EV_STRAY] == 1 && s.strays == 1, "ssp-stray");

	/* a data frame: light (21 bytes + time), debug text, init done */
	f[o++] = ZS_IT_DATA;
	f[o++] = 9;
	for (i = 0; i < 21; i++)
		f[o++] = (u8)i;
	for (i = 0; i < 8; i++)
		f[o++] = (u8)(i == 0 ? 0x10 : i == 7 ? 0x01 : 0);
	f[o++] = ZS_IT_DEBUG;
	f[o++] = 5;
	f[o++] = 0;
	memcpy(f + o, "hello", 5);
	o += 5;
	f[o++] = ZS_IT_INIT_DONE;
	{
		u8 fh[4] = { ZS_HUB2AP_WRITE, 0, (u8)o, 0 };

		zs_ssp_feed(&s, fh, 2, on_ev, NULL);
		zs_ssp_feed(&s, fh + 2, 2, on_ev, NULL);
		zs_ssp_feed(&s, f, 10, on_ev, NULL);
		zs_ssp_feed(&s, f + 10, o - 10, on_ev, NULL);
	}
	check(ev_count[ZS_EV_FRAME] == 1 && ev_len == o, "ssp-frame");
	r = zs_frame_walk(ev_data, ev_len, on_item, NULL);
	check(r == 3 && items == 3, "frame-3-items");
	check(light_seen && light_ts == 0x0100000000000010ULL, "frame-light-21-ts");
	check(debug_seen && init_seen, "frame-debug-init");

	/* unknown item: stops, counted items before it */
	items = 0;
	f[0] = 0x0c;
	check(zs_frame_walk(f, o, on_item, NULL) == -1 && items == 0, "frame-unknown-stops");
	/* data for an unknown sensor type stops too */
	f[0] = ZS_IT_DATA;
	f[1] = 6;
	check(zs_frame_walk(f, o, on_item, NULL) == -1, "frame-unknown-sensor");
	/* truncated item */
	f[1] = 9;
	check(zs_frame_walk(f, 20, on_item, NULL) == -1, "frame-truncated");

	/* a frame of length 0 is refused, the parser goes on */
	zs_ssp_feed(&s, (const u8 *)"\x02\x00\x00\x00", 4, on_ev, NULL);
	check(s.bad == 1 && s.state == 0, "ssp-empty-frame");

	/* the S10 table: what differs from the S10e driver of B0 is filled */
	check(zs_data_len[9] == 21 && zs_data_len[7] == 7 && zs_data_len[24] == 13 &&
	      zs_data_len[31] == 25 && zs_data_len[41] == 26 && zs_data_len[6] == 0,
	      "s10-data-lengths");
}

static void test_patch_text(void)
{
	static const char good[] =
		"<FormatVersion=0x00010003><AsicVersion=0x004775B0><PatchAddress=0x00800161>"
		"<BlobLength=10><Blob=f1 07 00 00 00 80 00 aa bb cc>";
	struct zs_patch_hdr h;
	u8 b[16];

	check(zs_patch_header(good, sizeof(good) - 1, &h) == 0 && h.asic == 0x004775b0 &&
	      h.entry == 0x00800161 && h.blob_len == 10, "patch-header");
	check(zs_patch_blob(good, &h, b, sizeof(b)) == 10 && b[0] == 0xf1 && b[9] == 0xcc,
	      "patch-blob");
	check(zs_patch_check(b, 10) == 1, "patch-one-record");
	b[0] = 0xf0;
	check(zs_patch_check(b, 10) == -1, "patch-bad-record");
	check(zs_patch_header("<AsicVersion=0x4775B0>", 22, &h) == -1, "patch-incomplete");
}

static void test_patch_file(const char *path)
{
	struct zs_patch_hdr h;
	char *f;
	u8 *b;
	long n;
	size_t got_b;
	int recs;
	FILE *fp = fopen(path, "rb");

	if (!fp) {
		check(0, "patch-file-open");
		return;
	}
	fseek(fp, 0, SEEK_END);
	n = ftell(fp);
	fseek(fp, 0, SEEK_SET);
	f = malloc(n);
	if (!f || fread(f, 1, n, fp) != (size_t)n) {
		fclose(fp);
		check(0, "patch-file-read");
		return;
	}
	fclose(fp);
	check(zs_patch_header(f, n, &h) == 0, "patch-file-header");
	/* docs/etudes/capteurs-hub.md section 4: the values of this phone's patch */
	check(h.asic == 0x004775b0 && h.entry == 0x00800161 && h.blob_len == 445094,
	      "patch-file-asic-entry-len");
	b = malloc(h.blob_len + 1);
	got_b = zs_patch_blob(f, &h, b, h.blob_len + 1);
	check(got_b == h.blob_len, "patch-file-blob-len");
	recs = zs_patch_check(b, got_b);
	printf("   %d records\n", recs);
	check(recs == 486, "patch-file-486-records");
	free(b);
	free(f);
}

/* ---- compass: atan2 and tilt-compensated heading */
#include <math.h>
static int near_mdeg(long got, double want, long tol)
{
	long w = lround(want * 1000.0) % 360000, d = labs(got - w);

	if (d > 180000)
		d = 360000 - d;
	return d <= tol;
}

/* the device frame after a tilt: pitch about x, then roll about y */
static void tilt(const double v[3], double pitch, double roll, s16 out[3])
{
	double p = pitch * M_PI / 180, r = roll * M_PI / 180;
	double y1 = v[1] * cos(p) + v[2] * sin(p), z1 = -v[1] * sin(p) + v[2] * cos(p);
	double x2 = v[0] * cos(r) - z1 * sin(r), z2 = v[0] * sin(r) + z1 * cos(r);

	out[0] = (s16)lround(x2);
	out[1] = (s16)lround(y1);
	out[2] = (s16)lround(z2);
}

static void test_compass(void)
{
	int i, bad = 0, a, t;
	char name[64];

	/* atan2 against libm, all around, 5 mdeg of table error at most */
	for (i = 0; i < 3600; i++) {
		double r = i * M_PI / 1800;
		long y = lround(sin(r) * 100000), x = lround(cos(r) * 100000);
		double w = atan2((double)y, (double)x) * 180 / M_PI;

		if (!near_mdeg(zs_atan2_mdeg(y, x), w < 0 ? w + 360 : w, 6))
			bad++;
	}
	check(bad == 0, "compass-atan2-3600-angles");
	check(zs_atan2_mdeg(0, 0) == 0 && zs_atan2_mdeg(0, -5) == 180000 &&
	      zs_atan2_mdeg(-7, 0) == 270000, "compass-atan2-axes");
	check(near_mdeg(zs_atan2_mdeg(3000000000000LL, 1), 90, 6) &&
	      near_mdeg(zs_atan2_mdeg(-4000000000000LL, -4000000000000LL), 225, 6),
	      "compass-atan2-large");

	/*
	 * Flat, face up (Android: z = +g, 4096 per g): Paris-like field of
	 * 48 uT, 64 degrees down, in 0.06 uT steps (~800 horizontal). The y
	 * axis pointing at azimuth a: north in the device frame is
	 * (-sin a, cos a, 0), so the field is Bh (-sin a, cos a) and -Bz on z.
	 */
	for (a = 0; a < 360; a += 15) {
		for (t = 0; t < 4; t++) {
			static const double tilts[4][2] = { { 0, 0 }, { 30, 0 }, { -20, 25 }, { 50, -40 } };
			double r = a * M_PI / 180, bh = 350, bz = 720;
			double e[3] = { -bh * sin(r), bh * cos(r), -bz }, g[3] = { 0, 0, 4096 };
			s16 m[3], acc[3];

			tilt(e, tilts[t][0], tilts[t][1], m);
			tilt(g, tilts[t][0], tilts[t][1], acc);
			if (!near_mdeg(zs_heading_mdeg(m, acc), a, 1000)) {
				snprintf(name, sizeof(name), "compass-heading-%d-tilt-%d", a, t);
				check(0, name);
				bad++;
			}
		}
	}
	check(bad == 0, "compass-heading-24-azimuths-4-tilts");
	{
		s16 m[3] = { 0, 0, -700 }, g[3] = { 0, 0, 4096 }, z[3] = { 0, 0, 0 };
		s16 mn[3] = { 0, 350, -720 };

		check(zs_heading_mdeg(m, g) == -1, "compass-field-along-gravity");
		check(zs_heading_mdeg(mn, z) == -1, "compass-no-gravity");
		check(zs_heading_mdeg(z, g) == -1, "compass-no-field");
	}
	{	/* the extremes of s16 stay in range */
		s16 m[3] = { -32768, 32767, -32768 }, g[3] = { 32767, -32768, 32767 };
		s32 h = zs_heading_mdeg(m, g);

		check(h >= 0 && h < 360000, "compass-s16-extremes");
	}
}

int main(int argc, char **argv)
{
	test_compass();
	test_tl();
	test_rpc();
	test_ssp();
	test_patch_text();
	if (argc > 1)
		test_patch_file(argv[1]);
	printf("%d OK, %d KO\n", ok, ko);
	return ko > 255 ? 255 : ko;
}

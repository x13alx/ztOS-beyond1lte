/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * ztOS (Galaxy S10, beyond1lte): protocol layer of our BCM4775 sensor hub
 * driver (docs/etudes/capteurs-06.md). Pure computation, no I/O: the same
 * file builds in the kernel module and in the host test
 * (scripts/test-zshub-proto.sh), so every frame we send or parse is checked
 * on the PC before anything reaches the chip.
 *
 * Three layers, bottom up:
 *  - TL, Broadcom's transport over SSI: frames between B0 00 and B0 01, the
 *    bytes B0, 11 and 13 escaped, a header (sequence, length, flags, one
 *    detail byte per flag set) and a nibble-swapped CRC-8 (polynomial 0x4d);
 *  - RPC: [id][length on 1 or 2 bytes][payload], several per TL packet;
 *  - SSP, Samsung's sensor protocol, inside RPC 32 (to the hub) and 33 (from
 *    the hub): a 9-byte header, the hub's 4-byte answer header, data frames.
 *
 * Sources read before writing (no line copied): Samsung's kernel for this
 * phone (SAM, a412cfa: bbdpl/bcm_gps_spi.c, ssp_bbd.c, ssp_data.c, ssp.h,
 * sensor_list.h, exynos9820-beyond1lte_defconfig), pulpoff/linux-beyond0lte
 * (B0, afb7f3a2a: bcm4775-shub.c, which first described TL in a single
 * driver), omonullos-beyondx (b05e159: sensors/README.md, the S9's BCM4773).
 *
 * Written for ztOS by x13alx, with Claude (Anthropic), 2026-12-12.
 */
#ifndef ZSHUB_PROTO_H
#define ZSHUB_PROTO_H

#ifdef __KERNEL__
#include <linux/types.h>
#else
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
typedef uint8_t u8;
typedef uint16_t u16;
typedef uint32_t u32;
typedef uint64_t u64;
typedef int16_t s16;
typedef int32_t s32;
typedef int64_t s64;
#endif

/* ---------------------------------------------------------------- TL */

#define ZS_ESC			0xb0
#define ZS_TL_MAX		2048	/* largest unescaped packet we accept */
#define ZS_TL_FRAME_MAX		(2 * (ZS_TL_MAX + 24) + 4)	/* worst case escaped */

/* flag bits; each one set carries one detail byte, in bit order */
#define ZS_TL_ACK		0x0001
#define ZS_TL_RELIABLE		0x0002
#define ZS_TL_RACK		0x0004	/* reliable acknowledgement (from the chip) */
#define ZS_TL_GARBAGE		0x0020
#define ZS_TL_SIZE_EXT		0x0040
#define ZS_TL_EXT		0x0080	/* a second flag byte follows */
#define ZS_TL_INTERNAL		0x0100
#define ZS_TL_IGNORE_SEQ	0x0200

u8 zs_crc(const u8 *p, size_t n);

/* what the sender remembers between packets */
struct zs_tl_tx {
	u8 seq;			/* every packet */
	u8 rseq;		/* reliable packets */
	bool ack_due;		/* the chip sent data: acknowledge its seq */
	u8 ack_seq;
	unsigned int garbage;	/* bytes seen outside frames, to report once */
};

/*
 * Build one escaped frame into out (outsz bytes, ZS_TL_FRAME_MAX is always
 * enough). reliable: number it. ext: extended flags (INTERNAL, IGNORE_SEQ),
 * for the sync packet only; an extended packet carries no ACK nor GARBAGE.
 * Returns the frame length, or 0 if it does not fit.
 */
size_t zs_tl_build(struct zs_tl_tx *tx, const u8 *payload, size_t n,
		   bool reliable, u16 ext, u8 *out, size_t outsz);

struct zs_tl_pkt {
	u8 seq;
	u16 flags;
	u8 det[16];
	const u8 *data;
	size_t len;
};

/* Check and split one unescaped packet. 0, or -1 if malformed or bad CRC. */
int zs_tl_parse(const u8 *b, size_t len, struct zs_tl_pkt *pkt);

/* byte stream from the chip -> unescaped packets */
struct zs_tl_rx {
	u8 buf[ZS_TL_MAX];
	size_t len;
	bool in_frame, esc, over;
	unsigned int garbage;	/* bytes outside frames */
	unsigned int dropped;	/* frames too long */
};

typedef void (*zs_pkt_fn)(void *ctx, const u8 *pkt, size_t len);
void zs_tl_rx_reset(struct zs_tl_rx *rx);
void zs_tl_rx_feed(struct zs_tl_rx *rx, const u8 *p, size_t n, zs_pkt_fn fn, void *ctx);

/* ---------------------------------------------------------------- RPC */

#define ZS_RPC_VERSION_REQ	0
#define ZS_RPC_VERSION		3
#define ZS_RPC_MEM_WRITE	5
#define ZS_RPC_GNSS_POWER	28
#define ZS_RPC_GNSS_TX		30
#define ZS_RPC_GNSS_RX		31
#define ZS_RPC_SSP_TX		32
#define ZS_RPC_SSP_RX		33
#define ZS_RPC_DEBUG		43
#define ZS_RPC_JUMP		46
#define ZS_RPC_MAX		0x7fff

/* [id][len] into out; returns 2 or 3 (0 if n > ZS_RPC_MAX) */
size_t zs_rpc_head(u8 *out, u8 id, size_t n);
/* next RPC of a TL payload: 1 found, 0 end, -1 truncated */
int zs_rpc_next(const u8 **p, size_t *n, u8 *id, const u8 **d, size_t *dn);

/* ---------------------------------------------------------------- SSP */

#define ZS_SSP_HDR		9
#define ZS_SSP_MAX_FRAME	4096
#define ZS_SSP_MAX_WRITE	1000	/* MAX_SSP_PACKET_SIZE, SAM ssp.h */

/* options, bits 0-1 (SAM ssp.h, enum after struct ssp_msg) */
#define ZS_AP2HUB_READ		0
#define ZS_AP2HUB_WRITE		1
#define ZS_HUB2AP_WRITE		2
#define ZS_AP2HUB_RETURN	4

/* commands (SAM ssp.h) */
#define ZS_WHOAMI		0x0f
#define ZS_DEVICE_ID		0x55
#define ZS_SENSOR_ADD		0xa1
#define ZS_SENSOR_REMOVE	0xa2
#define ZS_REMOVE_ALL		0xa3
#define ZS_TIMESTAMP		0xa7
#define ZS_AP_SLEEP		0xd2
#define ZS_AP_RESUME		0xd3
#define ZS_FW_REV		0xf0
#define ZS_SCANNING		0xf4

/* frame items from the hub (SAM ssp_data.c, ssp.h) */
#define ZS_IT_DEBUG		0x03
#define ZS_IT_META		0x05
#define ZS_IT_TIME_SYNC		0x06
#define ZS_IT_GYRO_CAL		0x08
#define ZS_IT_INIT_DONE		0x0a
#define ZS_IT_DATA		0x37
#define ZS_IT_VDIS		0x38
#define ZS_IT_TS_OFFSET		0xa8

#define ZS_SENSOR_TYPES		51	/* SENSOR_MAX, sensor_list.h */

/* data bytes per sensor type on this phone (0: unknown) */
extern const u8 zs_data_len[ZS_SENSOR_TYPES];

/* the 9-byte header: cmd, le16 length, le16 options, 4 zero bytes */
void zs_ssp_head(u8 out[ZS_SSP_HDR], u8 cmd, u16 len, u16 opts);

/*
 * The SSP stream from RPC 33. One transaction at a time, as stock
 * (bbd_do_transfer holds comm_mutex from the header to the answer): the
 * caller arms it with zs_ssp_expect() before sending a header.
 */
enum zs_ssp_ev {
	ZS_EV_WRITE_GO,		/* the hub echoed a write: send the payload now */
	ZS_EV_READ_DONE,	/* the answer of a read, data/len */
	ZS_EV_FRAME,		/* data frame, data/len */
	ZS_EV_STRAY,		/* an answer nobody waits for (options in len) */
};

typedef void (*zs_ssp_fn)(void *ctx, enum zs_ssp_ev ev, const u8 *d, size_t len);

struct zs_ssp_rx {
	u8 buf[ZS_SSP_MAX_FRAME];
	size_t need, have;
	int state;		/* 0 header, 1 read answer, 2 frame */
	bool armed;
	u16 opts;		/* the transaction in flight */
	u16 len;
	unsigned int frames, strays, bad;
};

void zs_ssp_rx_reset(struct zs_ssp_rx *s);
void zs_ssp_expect(struct zs_ssp_rx *s, u16 opts, u16 len);
void zs_ssp_disarm(struct zs_ssp_rx *s);
void zs_ssp_feed(struct zs_ssp_rx *s, const u8 *p, size_t n, zs_ssp_fn fn, void *ctx);

/* one item of a data frame */
struct zs_item {
	u8 kind;		/* ZS_IT_* */
	u8 sensor;		/* DATA, VDIS, META */
	const u8 *data;		/* DATA: values; DEBUG: text; GYRO_CAL: 12 bytes */
	size_t len;
	u64 ts;			/* DATA: the hub's time; TS_OFFSET: the hub's time */
};

typedef void (*zs_item_fn)(void *ctx, const struct zs_item *it);

/*
 * Walk a data frame. Returns the number of items, or -(items + 1) when it
 * stopped at an item it cannot size (the rest of that frame is dropped).
 */
int zs_frame_walk(const u8 *f, size_t len, zs_item_fn fn, void *ctx);

/* ---------------------------------------------------------------- patch */

struct zs_patch_hdr {
	u32 asic, entry, blob_len;
	size_t blob_off, blob_end;	/* hex text of the blob in the file */
};

/* the text patch file (<AsicVersion=..><PatchAddress=..><BlobLength=..><Blob=hex>) */
int zs_patch_header(const char *f, size_t n, struct zs_patch_hdr *h);
/* hex -> bytes; returns the byte count */
size_t zs_patch_blob(const char *f, const struct zs_patch_hdr *h, u8 *out, size_t outsz);
/*
 * The blob is a list of records F1 [le16 n][le32 address][n - 4 bytes].
 * Returns the record count, or -1 if one does not fit.
 */
int zs_patch_check(const u8 *b, size_t n);

/* ---------------------------------------------------------------- compass */

/*
 * The heading of the device's y axis from magnetic north, clockwise, in
 * millidegrees (0..359999), tilt compensated, from the hub's magnetometer
 * and accelerometer readings (both in the hub's Android axes: x right, y up
 * the screen, z out of it; any scale). Returns -1 when undefined (a reading
 * at zero, or the field along gravity): keep the previous heading.
 */
s32 zs_heading_mdeg(const s16 mag[3], const s16 acc[3]);
/* the angle of (x, y) from the x axis, counterclockwise, millidegrees 0..359999 */
s32 zs_atan2_mdeg(s64 y, s64 x);

#endif

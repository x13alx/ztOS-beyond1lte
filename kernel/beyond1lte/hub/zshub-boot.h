/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * ztOS (Galaxy S10, beyond1lte): the hub's link logic, above zshub-proto.
 * SSI transfers, TL sending and acknowledgements, sync, version, download
 * of the RAM patch, jump, one SSP transaction at a time, the S10 init
 * table, sensors on and off. No kernel call: everything the hardware does
 * goes through struct zs_ops, given by zshub-core.c in the kernel (real, or
 * "sim" which only logs) and by the fake hub of the host test.
 *
 * Sources read (no line copied): SAM a412cfa bbdpl/bcm_gps_spi.c
 * (bcm477x_hello, bcm_ssi_tx, bcm_ssi_rx, stream setup: 0x58 / 0x50,
 * 2-byte lengths, flow control with 3 tries), ssp_bbd.c, ssp_dev.c
 * (initialize_mcu, relu 2026-12-06); B0 afb7f3a2a bcm4775-shub.c (sync,
 * version, download windows, jump, delays).
 *
 * Written for ztOS by x13alx, with Claude (Anthropic), 2026-12-12.
 */
#ifndef ZSHUB_BOOT_H
#define ZSHUB_BOOT_H

#include "zshub-proto.h"

#define ZS_SSI_BUF		4096
#define ZS_SSI_WRITE		0x58	/* full duplex, 2-byte length, flow control */
#define ZS_SSI_READ		0x50	/* full duplex, 2-byte length */
#define ZS_SSI_MAX_READ		(ZS_SSI_BUF - 3)
#define ZS_SSI_TRIES		3	/* ssi_fc, SAM */
#define ZS_PATCH_PAYLOAD	921	/* RPC 5 records per TL packet, B0 */
#define ZS_WINDOW		8	/* reliable packets not yet acknowledged */

enum zs_pin { ZS_PIN_PWR_EN, ZS_PIN_MCU_REQ, ZS_PIN_AP_SLEEP, ZS_PIN_MCU_RESP, ZS_PIN_HOST_REQ };

struct zs_ops {
	/* one full-duplex SPI transfer; 0 or a negative error */
	int (*xfer)(void *ctx, const u8 *tx, u8 *rx, size_t len);
	void (*pin_set)(void *ctx, enum zs_pin pin, int val);
	int (*pin_get)(void *ctx, enum zs_pin pin);
	void (*sleep_ms)(void *ctx, unsigned int ms);
	void (*idle)(void *ctx);		/* nothing to read: wait a little */
	unsigned long (*now_ms)(void *ctx);
	u64 (*boottime_ns)(void *ctx);
	void (*log)(void *ctx, const char *msg);
	void (*item)(void *ctx, const struct zs_item *it);	/* data from the hub */
};

/* the S10 init table (docs/etudes/capteurs-hub.md, section 2) */
struct zs_init_cmd {
	u8 cmd;
	u8 len;
	const u8 *data;		/* NULL: a read of len bytes */
};
extern const struct zs_init_cmd zs_init_s10[];
extern const unsigned int zs_init_s10_n;

struct zs_hub {
	const struct zs_ops *ops;
	void *ctx;

	u8 tx[ZS_SSI_BUF], rx[ZS_SSI_BUF];
	u8 frame[ZS_TL_FRAME_MAX];
	u8 out[ZS_TL_MAX];		/* RPC or SSP record being wrapped */
	u8 rxq[ZS_SSI_BUF];		/* received, not yet parsed */
	u8 work[ZS_SSI_BUF];		/* what the parser is reading */
	u8 dl[ZS_PATCH_PAYLOAD];	/* patch packet being filled */
	size_t rxq_len;
	bool parsing, servicing;

	struct zs_tl_tx tl;
	struct zs_tl_rx tlrx;
	struct zs_ssp_rx ssp;

	/* what parsing found */
	bool got_sync, got_version, init_done;
	u32 version[2];
	bool rack_valid;
	u8 rack;
	unsigned int rsent, racked;	/* reliable packets since the last sync */

	/* the SSP transaction in flight */
	bool tr_open, tr_go, tr_done;
	const u8 *tr_wbuf;
	u8 *tr_rbuf;
	u16 tr_len;
	unsigned int frames;
	bool ts_due;

	/* state */
	bool ready;
	u64 present;			/* sensors found by the hub */
	u32 fw_rev;
	unsigned int timeouts, stray, crc_bad;
};

void zs_hub_init(struct zs_hub *h, const struct zs_ops *ops, void *ctx);

/* power the chip and bring the patched firmware up; 0 or -errno */
int zs_boot(struct zs_hub *h, const u8 *blob, size_t len, u32 asic, u32 entry);
/* wait for INIT_DONE, check WHOAMI, send the init table; 0 or -errno */
int zs_init_mcu(struct zs_hub *h, const struct zs_init_cmd *t, unsigned int n);
/* one SSP command; wbuf for a write, rbuf for a read, len 0 for a bare one */
int zs_ssp_cmd(struct zs_hub *h, u8 cmd, u16 opts, const u8 *wbuf, u8 *rbuf, u16 len);
int zs_sensor(struct zs_hub *h, u8 type, bool on, u32 delay_ms);
/* read what the hub has; >0 bytes, 0 nothing, <0 error */
int zs_poll(struct zs_hub *h);
/* power off: pins low (beyondx: no line left high into an unpowered chip) */
void zs_power_off(struct zs_hub *h);

#endif

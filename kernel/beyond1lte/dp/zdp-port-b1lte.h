/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * The USB-C port's DisplayPort alternate mode state, from the MAX77705 port
 * driver (0.6 line 3, "prise USB-C") to zdp-b1lte (line 13). Written for
 * ztOS by x13alx, with Claude (Anthropic), 2026-12-12. This header is the
 * contract between the two lines (docs/versions/06-gpu-video.md, 10.4).
 *
 * The port driver owns the MAX77705 and its VDM exchange (Discover
 * Identity / SVIDs / Modes, Enter Mode, DP Status Update, DP Configure,
 * Attention: Samsung's max77705_alternate.c). It exports
 * zb1lte_dp_port_register_notifier() and _unregister_notifier(); the
 * notifier is called once on registration with the current state, then on
 * every change, with the state bits below as its action, from a context
 * that may sleep. zdp-b1lte takes them with symbol_get(): without the port
 * driver it stays "disconnected" and still loads.
 */
#ifndef ZDP_PORT_B1LTE_H
#define ZDP_PORT_B1LTE_H

#include <linux/bits.h>
#include <linux/notifier.h>

#define ZDP_PORT_CONFIGURED	BIT(0)	/* alt mode entered, a pin assignment configured */
#define ZDP_PORT_HPD		BIT(1)	/* HPD level of the last Status Update or Attention */
#define ZDP_PORT_HPD_IRQ	BIT(2)	/* this report carried an IRQ_HPD */
#define ZDP_PORT_FOUR_LANES	BIT(3)	/* pin assignment C or E: DP on the four lanes */

int zb1lte_dp_port_register_notifier(struct notifier_block *nb);
void zb1lte_dp_port_unregister_notifier(struct notifier_block *nb);

#endif

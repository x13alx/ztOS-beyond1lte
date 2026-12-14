/* SPDX-License-Identifier: GPL-2.0 */
/*
 * pktproc : la file par laquelle le modem LTE du Galaxy S10 (S5000AP)
 * livre les paquets de données descendants, au début de modem_spare.
 * Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic),
 * 2026-12-13 (branche 053-donnees-ipv4). Notre propre code, d'après :
 *   - Samsung, noyau d'origine du S10 (~/src/samsung-ref/k9820 a412cfa) :
 *     arch/arm64/configs/exynos9820-beyond1lte_defconfig (CONFIG_CP_PKTPROC=y),
 *     drivers/misc/modem_v1/link_rx_pktproc.h l.20-47 (constantes, en-tête,
 *     descripteur), link_rx_pktproc.c l.26-98 (lecture) et l.131-157
 *     (en-tête), drivers/misc/mcu_ipc/shm_ipc.c l.262-302 (carte de
 *     modem_spare), modem_v1/link_device_memory_sbd.c l.471-475 (taille
 *     annoncée), modem_v1/link_device_shmem.c l.446-494 (ordre à INIT_START) ;
 *   - le S10e (pulpoff/linux-beyond0lte afb7f3a) : drivers/misc/exynos9820-cp.c
 *     l.180-197, l.555-572, l.810-850 ; mobian/docs/PS-DATA-SPEC.md §7.3.
 * Recoupé avec releves/06-live.dts : modem_spare <0xd0000000 0x1600000>
 * (l.4177-4180) ; shmem,ipc_offset 0x0b200000 et shmem,ipc_size 0x500000
 * (l.17746-17747), d'où CP 0x4b200000 + 0x5f00000 = 0x51100000 =
 * modem_spare + 0x1100000 pour la zone zéro-copie.
 */
#ifndef ZRN_PKTPROC_H
#define ZRN_PKTPROC_H

/* modem_spare vu du modem (AP 0xd0000000 = CP 0x50000000) */
#define ZRN_PP_CP_BASE		0x50000000u
/* en-tête (5 mots) au début, descripteurs à +0x100, données à +0x100000 */
#define ZRN_PP_DESC_OFF		0x100u
#define ZRN_PP_NUM		8192u
#define ZRN_PP_DESC_SIZE	24u
#define ZRN_PP_DATA_OFF		0x100000u
#define ZRN_PP_DATA_END		0x1100000u	/* + 0x1000000 de données */
#define ZRN_PP_MAX_LEN		2048u
/* la zone zéro-copie (« legacy ») après pktproc, 0x500000 octets */
#define ZRN_ZMB_OFF		0x1100000u
#define ZRN_ZMB_SIZE		0x500000u
/* sl->shmem_size = IPC 0x500000 + 0x4900000 + pktproc 0x1100000 = 0x5f00000 */
#define ZRN_PP_SHMEM_EXTRA	0x1100000u

struct mem_link_device;
struct sk_buff;

void zrn_pktproc_setup(void);
int zrn_pktproc_rx(struct mem_link_device *mld, int budget,
		   int (*pass)(struct mem_link_device *, struct sk_buff *));

#endif

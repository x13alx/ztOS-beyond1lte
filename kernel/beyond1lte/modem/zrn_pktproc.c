// SPDX-License-Identifier: GPL-2.0
/*
 * pktproc du modem LTE du Galaxy S10 : en-tête écrit à chaque INIT_START,
 * avant PIF_INIT_DONE ; descripteurs lus à chaque passage de la boucle de
 * réception. Sources et recoupements : zrn_pktproc.h.
 * Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-13.
 *
 * Le modem avance fore_ptr ; nous lisons jusqu'à lui et rendons chaque
 * descripteur en avançant rear_ptr, sans rien écrire d'autre (Samsung
 * link_rx_pktproc.c l.26-98 ; PS-DATA-SPEC.md §7.3.3). modem_spare est
 * projetée sans cache (shm_get_databuf_region : ioremap_wc) : rien à
 * invalider, contrairement au noyau d'origine (projection avec cache).
 */
#include <linux/io.h>
#include <linux/netdevice.h>
#include <linux/skbuff.h>
#include <linux/shm_ipc.h>
#include "modem_prj.h"
#include "modem_utils.h"
#include "link_device_memory.h"
#include "zrn_pktproc.h"

/* en-tête (Samsung link_rx_pktproc.h l.28-34) */
#define GD_DESC_BASE	0x00
#define GD_NUM		0x04
#define GD_DATA_BASE	0x08
#define GD_FORE		0x0c	/* écrit par le modem */
#define GD_REAR		0x10	/* écrit par nous */
/* descripteur de 24 octets (l.37-47) */
#define D_ADDR		0x00
#define D_LEN		0x10
#define D_CH		0x12

static void __iomem *pp;	/* début de modem_spare */
static bool pp_vu;		/* premier paquet signalé au journal */

void zrn_pktproc_setup(void)
{
	pp = shm_get_databuf_region();
	if (!pp) {
		mif_err("zrn pktproc : modem_spare non projetée\n");
		return;
	}
	/* descripteurs remis à zéro (S10e l.566 ; Samsung ne le fait pas) */
	memset_io(pp + ZRN_PP_DESC_OFF, 0, ZRN_PP_NUM * ZRN_PP_DESC_SIZE);
	writel(ZRN_PP_CP_BASE | ZRN_PP_DESC_OFF, pp + GD_DESC_BASE);
	writel(ZRN_PP_NUM, pp + GD_NUM);
	writel(ZRN_PP_CP_BASE | ZRN_PP_DATA_OFF, pp + GD_DATA_BASE);
	writel(0, pp + GD_FORE);
	writel(0, pp + GD_REAR);
	wmb();
	pp_vu = false;
	mif_info("zrn pktproc : en-tête 0x%08x %u 0x%08x, zéro-copie à +0x%x\n",
		 ZRN_PP_CP_BASE | ZRN_PP_DESC_OFF, ZRN_PP_NUM,
		 ZRN_PP_CP_BASE | ZRN_PP_DATA_OFF, ZRN_ZMB_OFF);
}

int zrn_pktproc_rx(struct mem_link_device *mld, int budget,
		   int (*pass)(struct mem_link_device *, struct sk_buff *))
{
	struct link_device *ld = &mld->link_dev;
	u32 fore, rear, addr;
	int n = 0;

	if (!pp || budget <= 0)
		return 0;
	fore = readl(pp + GD_FORE);
	rear = readl(pp + GD_REAR);
	if (fore >= ZRN_PP_NUM || rear >= ZRN_PP_NUM) {
		mif_err_limited("zrn pktproc : fore %u rear %u hors limites\n", fore, rear);
		return 0;
	}
	while (rear != fore && n < budget) {
		void __iomem *d = pp + ZRN_PP_DESC_OFF + rear * ZRN_PP_DESC_SIZE;
		struct io_device *iod;
		struct sk_buff *skb;
		u16 len;
		u8 ch;

		rmb();
		addr = readl(d + D_ADDR);
		len = readw(d + D_LEN);
		ch = readb(d + D_CH);
		/* 0xff : descripteur invalide, sauté (l.46-51) ; adresse dans les
		 * données pktproc, longueur 1..2048 (l.41-45, l.55-61) */
		if (ch == 0xff || !len || len > ZRN_PP_MAX_LEN ||
		    addr < (ZRN_PP_CP_BASE | ZRN_PP_DATA_OFF) ||
		    addr - ZRN_PP_CP_BASE > ZRN_PP_DATA_END - len) {
			if (ch != 0xff)
				mif_err_limited("zrn pktproc : %u écarté (0x%08x, %u, ch %u)\n",
						rear, addr, len, ch);
			goto rendu;
		}
		iod = link_get_iod_with_channel(ld, ch);
		if (!iod) {
			mif_err_limited("zrn pktproc : canal %u sans périphérique\n", ch);
			goto rendu;
		}
		skb = napi_alloc_skb(&mld->mld_napi, len);
		if (!skb)
			break;	/* rear inchangé : repris au passage suivant (l.71-74) */
		memcpy_fromio(skb_put(skb, len), pp + (addr - ZRN_PP_CP_BASE), len);
		skbpriv(skb)->lnk_hdr = 0;
		skbpriv(skb)->sipc_ch = ch;
		skbpriv(skb)->iod = iod;
		skbpriv(skb)->ld = ld;
		if (!pp_vu) {
			pp_vu = true;
			mif_info("zrn pktproc : premier paquet, canal %u, %u octets\n", ch, len);
		}
		pass(mld, skb);
		n++;
rendu:
		rear = (rear + 1) % ZRN_PP_NUM;
		writel(rear, pp + GD_REAR);
		if (rear == fore) {
			fore = readl(pp + GD_FORE);
			if (fore >= ZRN_PP_NUM)
				break;
		}
	}
	return n;
}

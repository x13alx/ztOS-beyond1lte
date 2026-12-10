/* SPDX-License-Identifier: GPL-2.0 */
/*
 * ztOS, 2026-12-04 (branche affichage-pitch): the line pitch of the buffer
 * DECON reads, for bx-decon.c. Plain arithmetic only, no register access:
 * scripts/test-pitch-b1lte.sh builds it on the host as well.
 *
 * IDMA_SRC_SIZE (IDMA page + 0x0010) is the size of the WHOLE source buffer
 * in pixels: height in [29:16], width in [15:0]. Samsung,
 * drivers/video/fbdev/exynos/dpu20/cal_9820/regs-dpp.h l.201-205
 * (IDMA_SRC_SIZE, IDMA_SRC_HEIGHT, IDMA_SRC_HEIGHT_MASK 0x3FFF << 16,
 * IDMA_SRC_WIDTH, IDMA_SRC_WIDTH_MASK 0xFFFF). idma_reg_set_coordinates
 * (cal_9820/dpp_reg.c l.103-111) writes it from the layer's f_w x f_h, the
 * buffer's full width (its stride, in pixels), next to IDMA_IMG_SIZE
 * (0x0018), the part that is shown (w x h, here always 1440x3040).
 * Restriction of the stock DT for every IDMA channel: src_f_w = <16 65534 1>,
 * src_f_h = <16 8190 1> (exynos9820.dts l.1714-1715; on this phone,
 * releves/06-live.dts, dpp@0x19071000: <0x10 0xfffe 0x01>, <0x10 0x1ffe 0x01>).
 *
 * S-Boot leaves 1440x3040 there (0x0be005a0): the pitch of a dumb buffer of
 * 1440 XRGB8888 pixels, 5760 bytes. ztMETRO in software rendering
 * (llvmpipe: widths rounded up to 64 pixels) hands over buffers of pitch
 * 5888 (1472 pixels); read 1440 pixels a line, each line slid 32 pixels
 * further (docs/journal.md, 2026-12-04, GPU blocked).
 */
#ifndef BX_PITCH_H
#define BX_PITCH_H

#define IDMA_SRC_SIZE			0x0010
#define  IDMA_SRC_HEIGHT(v)		((u32)(v) << 16)
#define  IDMA_SRC_WIDTH(v)		((u32)(v) << 0)
#define BX_SRC_F_W_MIN			16
#define BX_SRC_F_W_MAX			65534	/* src_f_w */
#define BX_SRC_F_H_MAX			8190	/* src_f_h */

/*
 * IDMA_SRC_SIZE for a buffer of PITCH bytes a line, CPP bytes a pixel, of
 * which W x H pixels are shown; 0 when DECON cannot read it that way (pitch
 * not a whole number of pixels, narrower than what is shown, or outside the
 * DT's restriction).
 */
static inline u32 bx_src_size(u32 pitch, u32 cpp, u32 w, u32 h)
{
	u32 f_w;

	if (!cpp || pitch % cpp)
		return 0;
	f_w = pitch / cpp;
	if (f_w < w || f_w < BX_SRC_F_W_MIN || f_w > BX_SRC_F_W_MAX ||
	    h < 16 || h > BX_SRC_F_H_MAX)
		return 0;
	return IDMA_SRC_HEIGHT(h) | IDMA_SRC_WIDTH(f_w);
}

#endif

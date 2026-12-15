/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * zcam-af-seq.h : ce que le moteur de mise au point AK7374 reçoit, sans
 * accès au matériel (calcul pur), pour zcam-af-b1lte.c et pour sa simulation
 * (scripts/test-zcam-af-b1lte.sh). 0.6, shell 12, vague 2, lot 4
 * (docs/versions/06-journal-s12-camera.md). Écrit pour ztOS (Galaxy S10) par
 * x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Valeurs : Samsung fimc-is-actuator-ak737x.c et .h (a412cfa) : position sur
 * 9 bits, 0x00 <- position >> 1, 0x01 <- (position & 1) << 7, deux écritures
 * d'un octet ; mode 0x02 : 0x00 actif, 0x40 attente, 0x20 sommeil ; identité
 * au registre 0xF3, 0x0E pour l'AK7374 ; notre DT (fimc-is-actuator@0C) :
 * vendor_product_id <0xf3 0x0e>, vendor_first_pos 0x78 (120),
 * vendor_first_delay 0x7d0 (2 000 µs), vendor_use_sleep_mode. Atterrissage
 * doux (pas de 16, 1 ms) et attente de 10 ms à la mise sous tension : B0
 * (ak7374_cdef, e4852ec), en service sur le même moteur.
 */
#ifndef ZCAM_AF_SEQ_H
#define ZCAM_AF_SEQ_H

#define ZAF_REG_POS_H		0x00
#define ZAF_REG_POS_L		0x01
#define ZAF_REG_MODE		0x02
#define ZAF_MODE_ACTIF		0x00
#define ZAF_MODE_ATTENTE	0x40
#define ZAF_MODE_SOMMEIL	0x20
#define ZAF_REG_ID		0xf3
#define ZAF_ID_AK7374		0x0e
#define ZAF_POS_MAX		511
#define ZAF_POS_DEPART		120	/* vendor_first_pos */
#define ZAF_DEPART_US		2000	/* vendor_first_delay */
#define ZAF_MONTEE_US		10000	/* B0 power_delay_us */
#define ZAF_PAS			16	/* B0 ctrl_steps */
#define ZAF_PAS_US		1000	/* B0 ctrl_delay_us */

/* les deux octets d'une position (bornée à 0..511) */
static inline void zaf_position(int pos, unsigned char *haut, unsigned char *bas)
{
	if (pos < 0)
		pos = 0;
	if (pos > ZAF_POS_MAX)
		pos = ZAF_POS_MAX;
	*haut = (unsigned char)((pos & 0x1ff) >> 1);
	*bas = (unsigned char)((pos & 1) << 7);
}

/* atterrissage doux : la position suivante en descendant vers 0, ou -1 une
 * fois à 0 (d'abord au multiple de ZAF_PAS en dessous, comme B0) */
static inline int zaf_atterrir(int pos)
{
	if (pos <= 0)
		return -1;
	if (pos % ZAF_PAS)
		return pos - pos % ZAF_PAS;
	return pos - ZAF_PAS;
}

#endif

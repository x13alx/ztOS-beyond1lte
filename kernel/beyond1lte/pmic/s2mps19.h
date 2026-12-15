/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * Samsung S2MPS19 (PMIC principal du Galaxy S10, Exynos 9820), par l'ACPM.
 * ztOS 0.6, socle, marche S3 (docs/versions/06-socle.md, section 15).
 *
 * Adresses relues dans le pilote de Samsung (k9820,
 * include/linux/mfd/samsung/s2mps19-regulator.h l.28-148 ; enum s2mps19_irq) et
 * recoupées avec B0 (include/linux/mfd/samsung/s2mps19.h) et avec
 * zacpm-b1lte (0x56, 0x57, 0x58, 0x60). Seuls les registres dont ztOS se sert
 * sont nommés.
 *
 * Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12.
 */
#ifndef __LINUX_MFD_S2MPS19_H
#define __LINUX_MFD_S2MPS19_H

#include <linux/bits.h>

/* bloc « common » (type d'accès ACPM 0x00) */
#define S2MPS19_COMMON_CHIPID		0x00
#define S2MPS19_COMMON_INT		0x01	/* INTSRC, se vide à la lecture */
#define S2MPS19_COMMON_INT_MASK		0x02	/* INTSRC_MASK */
#define S2MPS19_COMMON_INT_SRC_PMIC	BIT(0)

/* bloc « pmic » (type d'accès ACPM 0x01) */
#define S2MPS19_PMIC_INT1		0x00	/* INT1 à INT7 : 0x00 à 0x06 */
#define S2MPS19_PMIC_INT1M		0x07	/* INT1M à INT7M : 0x07 à 0x0d */
#define S2MPS19_PMIC_NUM_INT_REGS	7
#define S2MPS19_PMIC_STATUS1		0x0e
#define S2MPS19_PMIC_STATUS2		0x0f	/* bit 2 : alarme 0 en attente */
#define S2MPS19_PMIC_OFFSRC		0x11
#define S2MPS19_PMIC_L17CTRL		0x56
#define S2MPS19_PMIC_L18CTRL		0x57
#define S2MPS19_PMIC_L19CTRL		0x58
#define S2MPS19_PMIC_L21CTRL		0x5a
#define S2MPS19_PMIC_L27CTRL		0x60

/* sorties LDO : marche bits 7:6, tension bits 5:0 */
#define S2MPS19_LDO_ENABLE_MASK		GENMASK(7, 6)
#define S2MPS19_LDO_VSEL_MASK		GENMASK(5, 0)
#define S2MPS19_LDO_N_VOLTAGES		64
#define S2MPS19_ENABLE_TIME_LDO		128	/* µs, Samsung */

/*
 * Interruptions du bloc pmic : numéro = 8 x (INTn - 1) + bit, dans l'ordre de
 * Samsung (enum s2mps19_irq). Seules celles dont ztOS se sert sont nommées ;
 * la table de sec-irq.c déclare les 56 bits, pour que le masquage initial
 * écrive 0xff dans chaque INTxM, comme Samsung (s2mps19_irq.c l.268-283).
 */
#define S2MPS19_IRQ(n, bit)		(8 * ((n) - 1) + (bit))
#define S2MPS19_IRQ_PWRONF		S2MPS19_IRQ(1, 0)
#define S2MPS19_IRQ_PWRONR		S2MPS19_IRQ(1, 1)
#define S2MPS19_IRQ_RTCA1		S2MPS19_IRQ(2, 1)
#define S2MPS19_IRQ_RTCA0		S2MPS19_IRQ(2, 2)
#define S2MPS19_IRQ_NR			(8 * S2MPS19_PMIC_NUM_INT_REGS)

/*
 * bloc « rtc » (type d'accès ACPM 0x02), marche S5 : Samsung k9820
 * include/linux/mfd/samsung/rtc-s2mp.h l.46-105, relus aussi par zrtc-b1lte
 * (en service) ; relevé du 2026-12 : CTRL 0x02, UPDATE 0x00, CAPSEL 0xf0.
 */
#define S2MPS19_RTC_CTRL		0x00	/* bit 1 MODEL24, bit 0 BCD */
#define S2MPS19_RTC_WTSR_SMPL		0x01
#define S2MPS19_RTC_UPDATE		0x02	/* RUDR bit 0, WUDR bit 1, AUDR bit 4 */
#define S2MPS19_RTC_CAP_SEL		0x03
#define S2MPS19_RTC_CAP_SEL_SET		0xf0	/* bits 7:4 à 1 tant que la RTC n'a pas perdu l'alimentation */
#define S2MPS19_RTC_MSEC		0x04
#define S2MPS19_RTC_SEC			0x05	/* MIN, HOUR, WEEK, DAY, MON, YEAR : 0x06 à 0x0b */
#define S2MPS19_RTC_YEAR		0x0b
#define S2MPS19_RTC_A0SEC		0x0c	/* alarme 0 : 0x0c à 0x12 */
#define S2MPS19_RTC_A0YEAR		0x12
#define S2MPS19_RTC_A1SEC		0x13	/* alarme 1 : jamais touchée */
#define S2MPS19_RTC_OSC_CTRL		0x1a

/* interruptions du bloc common */
enum s2mps19_common_irqs {
	S2MPS19_COMMON_IRQ_PMIC,
	S2MPS19_COMMON_IRQ_UNUSED,
};

#endif /* __LINUX_MFD_S2MPS19_H */

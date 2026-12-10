/* SPDX-License-Identifier: GPL-2.0 */
/*
 * zrn-modem-b1lte : mode simulation (marche M1 de docs/etudes/etude-modem.md,
 * tableau 15.2). Écrit pour ztOS beyond1lte (Galaxy S10), 2026-12-06.
 *
 * Toute écriture matérielle du module passe par ces fonctions : PMU du CP,
 * mailbox du CP, AP2CP_CFG et appels au moniteur sécurisé (SMC). Avec
 * sim=1 (le défaut), elles sont écrites dans le journal du noyau au lieu
 * d'être faites ; avec sim=0, elles sont faites (les rares : PMU, SMC,
 * AP2CP_CFG, aussi journalisées).
 */
#pragma once
#include <linux/types.h>
#include <linux/compiler_types.h>

extern bool zrn_sim;

/* adresses physiques, pour le journal (06-live.dts) */
#define ZRN_PHYS_MAILBOX	0x15920000UL	/* mailbox_cp, l.17728 */
#define ZRN_PHYS_PMU		0x15860000UL	/* PMU, l.7702 */

/* écriture de 32 bits : faite (sim=0) ou journalisée (sim=1) ;
 * rare : journalisée aussi en vrai (PMU, AP2CP_CFG) ; les écritures
 * fréquentes de la mailbox (une par message au CP) ne le sont qu'en
 * simulation */
void zrn_hw_writel(u32 val, void __iomem *addr, unsigned long phys,
		   const char *what, bool rare);

/* SMC (exynos_smc de Samsung) : fait, ou journalisé et réputé réussi (0) */
int zrn_hw_smc(unsigned long cmd, unsigned long a1, unsigned long a2,
	       unsigned long a3);

/* une attente sur un registre du PMU que la simulation n'a pas écrit :
 * journalisée, non faite */
void zrn_sim_wait(const char *what, unsigned long phys, u32 mask, u32 want);

/* AP2CP_CFG (0x15020000) : en simulation, ni écrit ni lu (son bloc n'est
 * pas prouvé cadencé, docs/etudes/etude-modem.md 1.5 b) */
void zrn_sim_ap2cp_cfg(unsigned long phys, u32 val);

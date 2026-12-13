// SPDX-License-Identifier: GPL-2.0
/*
 * sim.c : banc de la marche 1 (ligne 4 de la 0.5.2, docs/versions/052-max77705.md).
 * Fait tourner le vrai code des pilotes MAX77705 de Linux 7.3.7 contre la
 * fausse puce de kfake.c, partie de l'état laissé par S-Boot tel que nos
 * relevés le donnent, et compare chaque écriture à la valeur de Samsung.
 *
 * Sources des valeurs :
 *  S-Boot : releves/console-b1-2c.log l.92-93 (0x66:0x00/0x01),
 *           releves/console-b1-base3.log l.15-19 (câble, démarrage à sec),
 *           releves/seance-recue/compte-rendu-seance1.txt l.4153-4156 (sans câble).
 *  Samsung : LineageOS android_kernel_samsung_exynos9820, a412cfaf8,
 *           drivers/battery_v2/max77705_charger.c (charger_initialize l.879-1004,
 *           probe l.2461-2683), drivers/battery_v2/fg/max77705_fuelgauge.c
 *           (fg_init l.1206-1305, alert_init l.1105-1165),
 *           drivers/mfd/max77705-irq.c l.382-490, drivers/motor/max77705_haptic.c
 *           l.87-112 ; valeurs de l'arbre d'origine releves/06-live.dts.
 *
 * Usage : sim <scénario>   (voir main) ; sortie : journal, puis lignes
 * « OK|KO <vérification> » relues par scripts/test-max77705-b1lte.sh.
 */
#include "kfake.h"
#include <stdarg.h>
#include <linux/mfd/max77705-private.h>
#include <linux/power/max17042_battery.h>

#define CHG(off) (0xB0 + (off))
#define R_INT_OK	CHG(MAX77705_CHG_REG_INT_OK)
#define R_INT_MASK	CHG(MAX77705_CHG_REG_INT_MASK)
#define R_CNFG(n)	CHG(MAX77705_CHG_REG_CNFG_00 + (n))	/* CNFG_12 : 0xc3 */

static int nko;

static void check(bool ok, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
static void check(bool ok, const char *fmt, ...)
{
	va_list ap;

	printf("%s ", ok ? "OK" : "KO");
	va_start(ap, fmt);
	vprintf(fmt, ap);
	va_end(ap);
	printf("\n");
	if (!ok)
		nko++;
}

/*
 * ---------- relevé du 2026-12-12 avec câble (mode « releve ») ----------
 * releve-max77705.sh cable, 10:23:48, sous ztOS BOOT #97 (noyau sans pilote
 * de la puce : « pilotes liés sur le bus » vide), zboot.chg=reel, zchg en
 * marche, batterie pleine (RepSOC 100 %, CHG_DTLS 4). Journal de la console,
 * hors Git : releves/forme-b-052/C-console.log l.1711-1802. Aucun identifiant.
 * CE N'EST PAS l'état de S-Boot pour 0x69 : zchg y a écrit CNFG_09 (0xc0,
 * 0x3b), CNFG_02 (0xb9, 0x5e) et la relance du chien de garde (CNFG_06
 * 0xbd, bits 1:0). 0x66 et 0x36 : jamais écrits par nos scripts ; leur état
 * est celui que S-Boot (ou le dernier noyau Samsung, la puce restant
 * alimentée par la batterie) a laissé, plus ce que la jauge calcule seule.
 * Toutes les valeurs sont des octets ou des mots entiers : bits connus.
 */
/* état de départ : 0 supposé, RELEVE_CABLE, RELEVE_SANS_CABLE */
enum { RELEVE_CABLE = 1, RELEVE_SANS_CABLE = 2 };
static int releve;
static bool sc_chargeur_actif;	/* scénario chargeur-* : le câble doit suivre le relevé */
static const struct { unsigned short addr; unsigned int reg; u16 val; } releve_cable[] = {
	{ 0x66, 0x00, 0x15 },
	{ 0x66, 0x01, 0x02 },
	{ 0x66, 0x02, 0x81 },
	{ 0x66, 0x03, 0xff },
	{ 0x66, 0x08, 0xff },
	{ 0x66, 0x10, 0x82 },
	{ 0x66, 0x11, 0x00 },
	{ 0x66, 0x23, 0x07 },
	{ 0x66, 0x25, 0xff },
	{ 0x66, 0x26, 0xdf },
	{ 0x66, 0x27, 0xff },
	{ 0x66, 0x28, 0xff },
	{ 0x66, 0x29, 0xff },
	{ 0x66, 0x4c, 0xff },
	{ 0x66, 0x4f, 0xff },
	{ 0x66, 0x30, 0x00 },
	{ 0x66, 0x31, 0xff },
	{ 0x66, 0x32, 0x00 },
	{ 0x66, 0x33, 0x00 },
	{ 0x66, 0x34, 0x00 },
	{ 0x66, 0x35, 0xff },
	{ 0x66, 0x36, 0x00 },
	{ 0x69, 0xb1, 0x1a },
	{ 0x69, 0xb2, 0xcf },
	{ 0x69, 0xb3, 0xe0 },
	{ 0x69, 0xb4, 0x34 },
	{ 0x69, 0xb5, 0x00 },
	{ 0x69, 0xb6, 0xff },
	{ 0x69, 0xb7, 0x15 },
	{ 0x69, 0xb8, 0x38 },
	{ 0x69, 0xb9, 0x5e },
	{ 0x69, 0xba, 0x99 },
	{ 0x69, 0xbb, 0x13 },
	{ 0x69, 0xbc, 0x6c },
	{ 0x69, 0xbd, 0x0d },
	{ 0x69, 0xbe, 0x34 },
	{ 0x69, 0xbf, 0x02 },
	{ 0x69, 0xc0, 0x3b },
	{ 0x69, 0xc1, 0x14 },
	{ 0x69, 0xc2, 0x00 },
	{ 0x69, 0xc3, 0x68 },
	{ 0x69, 0xc4, 0xff },
	{ 0x69, 0xc5, 0xff },
	{ 0x69, 0xc6, 0xff },
	{ 0x36, 0x00, 0x0080 },
	{ 0x36, 0x01, 0xff9b },
	{ 0x36, 0x02, 0x7f80 },
	{ 0x36, 0x03, 0xff01 },
	{ 0x36, 0x05, 0x0c38 },
	{ 0x36, 0x06, 0x6400 },
	{ 0x36, 0x08, 0x1be6 },
	{ 0x36, 0x09, 0xd832 },
	{ 0x36, 0x0a, 0x0000 },
	{ 0x36, 0x0b, 0x0004 },
	{ 0x36, 0x13, 0x5900 },
	{ 0x36, 0x17, 0x02a6 },
	{ 0x36, 0x18, 0x0cc9 },
	{ 0x36, 0x1d, 0x0310 },
	{ 0x36, 0x1e, 0x0460 },
	{ 0x36, 0x23, 0x0bc8 },
	{ 0x36, 0x28, 0x2476 },
	{ 0x36, 0x29, 0xcea4 },
	{ 0x36, 0x2a, 0x043c },
	{ 0x36, 0x2b, 0x0890 },
	{ 0x36, 0x2e, 0x0400 },
	{ 0x36, 0x2f, 0x0001 },
	{ 0x36, 0x3a, 0xa7e2 },
	{ 0x36, 0xb2, 0x0005 },
	{ 0x36, 0xbb, 0x0055 },
	{ 0x25, 0x00, 0x1a },
	{ 0x25, 0x01, 0x1a },
	{ 0x25, 0x06, 0x37 },
	{ 0x25, 0x07, 0x31 },
	{ 0x25, 0x08, 0x82 },
	{ 0x25, 0x09, 0x10 },
	{ 0x25, 0x0a, 0x51 },
	{ 0x25, 0x0b, 0x08 },
	{ 0x25, 0x0c, 0x19 },
	{ 0x25, 0x0d, 0x47 },
	{ 0x25, 0x0e, 0x00 },
};


/*
 * ---------- relevé du 2026-12-12 sans câble (mode « releve-sans-cable ») ----------
 * releve-max77705.sh sans-cable, 10:29:23, même démarrage que le relevé avec
 * câble (démarré câble branché, câble retiré après), BOOT #97, zchg en
 * marche. Archive de la séance, hors Git (sha256 6df34556…0583) :
 * releves/052-releves/sortie-telephone/sortie/2a-max77705-sans-cable.txt.
 * 0x69 : zchg a écrit CNFG_09 (0xc0, 0x23) et CNFG_02 (0xb9, 0x52) au retrait
 * du câble, et la relance du chien de garde (CNFG_06 bits 1:0). 0x66 et les
 * réglages de 0x36 : identiques au relevé avec câble (seules les mesures de
 * la jauge diffèrent). CNFG_12 0x68 : réglé au démarrage, câble présent,
 * jamais réécrit au retrait. Aucun identifiant.
 */
static const struct { unsigned short addr; unsigned int reg; u16 val; } releve_sans_cable[] = {
	{ 0x66, 0x00, 0x15 },
	{ 0x66, 0x01, 0x02 },
	{ 0x66, 0x02, 0x81 },
	{ 0x66, 0x03, 0xff },
	{ 0x66, 0x08, 0xff },
	{ 0x66, 0x10, 0x82 },
	{ 0x66, 0x11, 0x00 },
	{ 0x66, 0x23, 0x07 },
	{ 0x66, 0x25, 0xff },
	{ 0x66, 0x26, 0xdf },
	{ 0x66, 0x27, 0xff },
	{ 0x66, 0x28, 0xff },
	{ 0x66, 0x29, 0xff },
	{ 0x66, 0x4c, 0xff },
	{ 0x66, 0x4f, 0xff },
	{ 0x66, 0x30, 0x00 },
	{ 0x66, 0x31, 0xff },
	{ 0x66, 0x32, 0x00 },
	{ 0x66, 0x33, 0x00 },
	{ 0x66, 0x34, 0x00 },
	{ 0x66, 0x35, 0xff },
	{ 0x66, 0x36, 0x00 },
	{ 0x69, 0xb1, 0x1a },
	{ 0x69, 0xb2, 0x9f },
	{ 0x69, 0xb3, 0x80 },
	{ 0x69, 0xb4, 0x78 },
	{ 0x69, 0xb5, 0x00 },
	{ 0x69, 0xb6, 0xff },
	{ 0x69, 0xb7, 0x15 },
	{ 0x69, 0xb8, 0x38 },
	{ 0x69, 0xb9, 0x52 },
	{ 0x69, 0xba, 0x99 },
	{ 0x69, 0xbb, 0x13 },
	{ 0x69, 0xbc, 0x6c },
	{ 0x69, 0xbd, 0x0d },
	{ 0x69, 0xbe, 0x34 },
	{ 0x69, 0xbf, 0x02 },
	{ 0x69, 0xc0, 0x23 },
	{ 0x69, 0xc1, 0x14 },
	{ 0x69, 0xc2, 0x00 },
	{ 0x69, 0xc3, 0x68 },
	{ 0x69, 0xc4, 0xff },
	{ 0x69, 0xc5, 0xff },
	{ 0x69, 0xc6, 0xff },
	{ 0x36, 0x00, 0x0080 },
	{ 0x36, 0x01, 0xff9b },
	{ 0x36, 0x02, 0x7f80 },
	{ 0x36, 0x03, 0xff01 },
	{ 0x36, 0x05, 0x0c15 },
	{ 0x36, 0x06, 0x62e3 },
	{ 0x36, 0x08, 0x1be6 },
	{ 0x36, 0x09, 0xd484 },
	{ 0x36, 0x0a, 0xfaf0 },
	{ 0x36, 0x0b, 0xfabb },
	{ 0x36, 0x13, 0x5900 },
	{ 0x36, 0x17, 0x02a6 },
	{ 0x36, 0x18, 0x0cc9 },
	{ 0x36, 0x1d, 0x0310 },
	{ 0x36, 0x1e, 0x0460 },
	{ 0x36, 0x23, 0x0bc8 },
	{ 0x36, 0x28, 0x2476 },
	{ 0x36, 0x29, 0xcea4 },
	{ 0x36, 0x2a, 0x043c },
	{ 0x36, 0x2b, 0x0890 },
	{ 0x36, 0x2e, 0x0400 },
	{ 0x36, 0x2f, 0x0001 },
	{ 0x36, 0x3a, 0xa7e2 },
	{ 0x36, 0xb2, 0x0005 },
	{ 0x36, 0xbb, 0x0055 },
	{ 0x25, 0x00, 0x1a },
	{ 0x25, 0x01, 0x1a },
	{ 0x25, 0x06, 0x07 },
	{ 0x25, 0x07, 0x31 },
	{ 0x25, 0x08, 0x00 },
	{ 0x25, 0x09, 0x10 },
	{ 0x25, 0x0a, 0x00 },
	{ 0x25, 0x0b, 0x00 },
	{ 0x25, 0x0c, 0x00 },
	{ 0x25, 0x0d, 0x47 },
	{ 0x25, 0x0e, 0x00 },
};

/* ---------- état laissé par S-Boot (relevés) ---------- */
static void sboot_state(bool cable)
{
	sim_chip_reset();
	if (releve == RELEVE_CABLE) {
		if (sc_chargeur_actif && !cable) {
			printf("KO scénario sans câble depuis le relevé avec câble\n");
			nko++;
		}
		for (unsigned int i = 0; i < ARRAY_SIZE(releve_cable); i++)
			sim_set(releve_cable[i].addr, releve_cable[i].reg, releve_cable[i].val);
		return;
	}
	if (releve == RELEVE_SANS_CABLE) {
		if (sc_chargeur_actif && cable) {
			printf("KO scénario avec câble depuis le relevé sans câble\n");
			nko++;
		}
		for (unsigned int i = 0; i < ARRAY_SIZE(releve_sans_cable); i++)
			sim_set(releve_sans_cable[i].addr, releve_sans_cable[i].reg, releve_sans_cable[i].val);
		return;
	}
	/* 0x66 : PMICID1, PMICREV (console-b1-2c.log l.92-93) */
	sim_set(0x66, 0x00, 0x15);
	sim_set(0x66, 0x01, 0x02);
	/* 0x69 : seuls les champs relevés */
	sim_set_part(0x69, R_CNFG(0), 0x05, 0x0f);		/* mode 5 (base3 l.15) */
	sim_set(0x69, R_CNFG(2), cable ? 0x52 : 0x49);	/* base3 l.19 ; séance l.4154 */
	sim_set_part(0x69, R_CNFG(4), 0x13, 0x3f);		/* CV 4350 mV (base3 l.15) */
	sim_set_part(0x69, R_CNFG(6), 0x0c, 0x0c);		/* CHGPROT 3 (base3 l.15) */
	sim_set(0x69, R_CNFG(9), 0x23);			/* 900 mA (base3 l.18 ; séance l.4154) */
	sim_set(0x69, R_CNFG(12), cable ? 0x68 : 0x60);	/* base3 l.17 ; séance l.4156 */
	/* hypothèse de banc, NON relevée : CHGIN_OK selon le câble */
	sim_set_part(0x69, R_INT_OK, cable ? 0x40 : 0x00, 0x40);
	/* 0x36 : rien n'est relevé. RepSOC d'exemple 50 % pour suivre SALRT. */
}

/* ---------- arbre matériel ---------- */
static struct device_node n_bat = {
	.name = "battery", .compatible = "simple-battery",
	.props = { { "voltage-max-design-microvolt", 1, { 4350000 } },	/* 06-live.dts l.15854 */
		   { "charge-full-design-microamp-hours", 1, { 3400000 } } },
	.nprops = 2,
};
static struct device_node n_pmic, n_haptic, n_fg, n_chg;

static void build_dt(bool fg_irq, bool fg_rsns, bool haptic_node, bool haptic_disabled)
{
	memset(&n_pmic, 0, sizeof(n_pmic));
	memset(&n_haptic, 0, sizeof(n_haptic));
	memset(&n_fg, 0, sizeof(n_fg));
	memset(&n_chg, 0, sizeof(n_chg));

	n_pmic = (struct device_node){ .name = "pmic@66", .compatible = "maxim,max77705",
		.props = { { "interrupts", 1, { 6 } } }, .nprops = 1 };	/* gpa1-6, 06-live.dts l.10794-10831 */

	n_haptic = (struct device_node){ .name = "haptic", .compatible = "maxim,max77705-haptic",
		.props = { { "pwms", 1, { 48828 } },		/* PWM 1, 48828 ns : 06-live.dts l.16085-16087 */
			   { "haptic-supply", 0, { 0 } } }, .nprops = 2 };
	if (haptic_disabled)
		n_haptic.props[n_haptic.nprops++] = (struct sim_prop){ "disabled", 0, { 0 } };
	if (haptic_node)
		n_pmic.children[n_pmic.nchildren++] = &n_haptic;

	n_fg = (struct device_node){ .name = "fuel-gauge@36", .compatible = "maxim,max77705-battery" };
	if (fg_rsns)	/* fg_resistor 2 = 5 mΩ, 06-live.dts l.15933-15962 */
		n_fg.props[n_fg.nprops++] = (struct sim_prop){ "maxim,rsns-microohm", 1, { 5000 } };
	if (fg_irq) {
		n_fg.props[n_fg.nprops++] = (struct sim_prop){ "interrupts", 1, { 2 } };	/* source FG */
		n_fg.irq_parent = &n_pmic;
	}
	n_fg.props[n_fg.nprops++] = (struct sim_prop){ "monitored-battery", 1, { 0 }, &n_bat };

	n_chg = (struct device_node){ .name = "charger@69", .compatible = "maxim,max77705-charger",
		.props = { { "interrupts", 1, { 0 } },		/* source CHG */
			   { "monitored-battery", 1, { 0 }, &n_bat } }, .nprops = 2, .irq_parent = &n_pmic };
}

static struct i2c_client c_pmic, c_fg, c_chg;

static int probe_pmic(void)
{
	memset(&c_pmic, 0, sizeof(c_pmic));
	c_pmic.addr = 0x66;
	c_pmic.dev.of_node = &n_pmic;
	sim_phase = "sonde du cœur";
	return sim_i2c_probe_node(&c_pmic, NULL);
}

/* Le compatible de la jauge est reconnu par deux pilotes i2c : max17042 (qui
 * refuse, -ENODEV, faute de nom dans sa table i2c) et simple-mfd-i2c. */
static int probe_fg(void)
{
	int ret;

	memset(&c_fg, 0, sizeof(c_fg));
	c_fg.addr = 0x36;
	c_fg.dev.of_node = &n_fg;
	sim_phase = "sonde de la jauge";
	ret = sim_i2c_probe_node(&c_fg, "max17042");
	check(ret == -ENODEV, "jauge : le pilote i2c max17042 refuse le nœud (-ENODEV, %d), table i2c sans max77705-battery", ret);
	return sim_simple_mfd_probe(&c_fg);
}

static int probe_chg(void)
{
	memset(&c_chg, 0, sizeof(c_chg));
	c_chg.addr = 0x69;
	c_chg.dev.of_node = &n_chg;
	sim_phase = "sonde du chargeur";
	return sim_i2c_probe_node(&c_chg, NULL);
}

/* ---------- comparaison avec Samsung ---------- */
struct samsung_field {
	unsigned short addr;
	unsigned int reg;
	u16 mask, val;
	const char *nom, *source;
	int cond;	/* 0 toujours ; 1 avec câble ; 2 sans câble */
};

static const struct samsung_field samsung[] = {
	{ 0x66, 0x02, 0x01, 0x01, "MAINCTRL1 décharge active", "charger.c l.982", 0 },
	{ 0x66, 0x02, 0x80, 0x80, "MAINCTRL1 BIASEN", "charger.c probe (enable_sysovlo_irq, 06-live l.15909) ; haptic.c l.87-112", 0 },
	{ 0x66, 0x23, 0x01, 0x00, "INTSRC_MASK CHG démasqué", "max77705-irq.c l.382-490", 0 },
	{ 0x66, 0x23, 0x04, 0x00, "INTSRC_MASK FG démasqué", "fuelgauge.c alert_init l.1105-1165", 0 },
	{ 0x66, 0x26, 0xff, 0xff, "SYSTEM_INT_MASK tout masqué", "max77705-irq.c l.382-490", 0 },
	{ 0x66, 0x10, 0xff, 0x82, "MCONFIG au repos (LRA, ÷128)", "haptic.c l.87-112 ; 06-live haptic,reg2 0x82", 0 },
	{ 0x69, R_CNFG(0), 0x0f, 0x05, "CNFG_00 mode (charge + buck)", "charger.c set_mode_state", 0 },
	{ 0x69, R_CNFG(0), 0x10, 0x10, "CNFG_00 WDTEN chien de garde", "charger.c l.979", 0 },
	{ 0x69, R_CNFG(1), 0x07, 0x00, "CNFG_01 FCHGTIME coupé", "charger.c charger_initialize", 0 },
	{ 0x69, R_CNFG(1), 0x30, 0x30, "CNFG_01 CHG_RSTRT coupé", "charger.c charger_initialize", 0 },
	{ 0x69, R_CNFG(1), 0x80, 0x00, "CNFG_01 PQEN coupé", "charger.c charger_initialize", 0 },
	{ 0x69, R_CNFG(1), 0x08, 0x08, "CNFG_01 RECYCLE_EN", "charger.c charger_initialize", 0 },
	{ 0x69, R_CNFG(2), 0xc0, 0x40, "CNFG_02 OTG_ILIM 900 mA", "charger.c charger_initialize", 0 },
	{ 0x69, R_CNFG(3), 0x07, 0x00, "CNFG_03 TO_ITH 150 mA", "charger.c charger_initialize", 0 },
	{ 0x69, R_CNFG(3), 0x38, 0x18, "CNFG_03 TO_TIME 30 min", "charger.c (topoff_time 30 par défaut)", 0 },
	{ 0x69, R_CNFG(3), 0x80, 0x80, "CNFG_03 SYS_TRACK_DIS", "charger.c charger_initialize", 0 },
	{ 0x69, R_CNFG(3), 0x40, 0x00, "CNFG_03 arrêt automatique (auto ship) coupé", "charger.c charger_initialize", 0 },
	{ 0x69, R_CNFG(4), 0x3f, 0x13, "CNFG_04 CV 4350 mV", "06-live chg_float_voltage l.15854", 0 },
	{ 0x69, R_CNFG(5), 0x0f, 0x0c, "CNFG_05 B2SOVRC 5,6 A", "charger.c set_b2sovrc (chg_ocp_current 5600 par défaut)", 0 },
	{ 0x69, R_CNFG(5), 0x70, 0x60, "CNFG_05 UNOILIM 1,0 A", "charger.c charger_initialize", 0 },
	{ 0x69, R_CNFG(6), 0x0c, 0x0c, "CNFG_06 CHGPROT ouvert", "charger.c charger_initialize", 0 },
	{ 0x69, R_CNFG(6), 0x60, 0x60, "CNFG_06 LX_SLOPE", "charger.c charger_initialize", 0 },
	{ 0x69, R_CNFG(6), 0x10, 0x00, "CNFG_06 DIS_AICL = 0", "charger.c charger_initialize", 0 },
	{ 0x69, R_CNFG(6), 0x80, 0x00, "CNFG_06 B2SOVRC_DTC", "charger.c set_b2sovrc (ocp_dtc 6 par défaut)", 0 },
	{ 0x69, R_CNFG(7), 0x04, 0x04, "CNFG_07 FMBST", "charger.c charger_initialize", 0 },
	{ 0x69, R_CNFG(7), 0x01, 0x00, "CNFG_07 mode bateau coupé", "charger.c charger_initialize", 0 },
	{ 0x69, R_CNFG(8), 0x03, 0x02, "CNFG_08 FSW 1,5 MHz", "charger.c charger_initialize", 0 },
	{ 0x69, R_CNFG(9), 0x80, 0x80, "CNFG_09 CHG_EN", "charger.c charger_initialize", 0 },
	{ 0x69, R_CNFG(11), 0x7f, 0x00, "CNFG_11 VBYPSET", "charger.c charger_initialize", 0 },
	{ 0x69, R_CNFG(12), 0x18, 0x08, "CNFG_12 VCHGIN 4,6 V (câble)", "charger.c l.953-963, l.1594-1599", 1 },
	{ 0x69, R_CNFG(12), 0x18, 0x00, "CNFG_12 VCHGIN 4,5 V (sans câble)", "charger.c l.953-963", 2 },
	{ 0x69, R_CNFG(12), 0x01, 0x00, "CNFG_12 DISKIP (saut auto)", "charger.c charger_initialize", 0 },
	{ 0x36, MAX17042_SALRT_Th, 0xffff, 0xff01, "SALRT_Th (fuel_alert_soc 1)", "fuelgauge.c alert_init ; 06-live l.15933-15962", 0 },
	{ 0x36, MAX17042_TALRT_Th, 0xffff, 0x7f80, "TALRT_Th", "fuelgauge.c alert_init", 0 },
	{ 0x36, MAX17042_CONFIG, 0x0004, 0x0004, "CONFIG Aen (alerte)", "fuelgauge.c alert_init", 0 },
	{ 0x36, MAX17042_CONFIG, 0x0100, 0x0100, "CONFIG TEx (température fournie)", "fuelgauge.c fg_init", 0 },
	{ 0x36, MAX17042_MiscCFG, 0x0003, 0x0000, "MiscCFG bits 1:0", "fuelgauge.c alert_init", 0 },
};

/* état S-Boot, gardé pour la comparaison (start) */
static u16 sb_val[4][256], sb_km[4][256];

/*
 * Pour chaque champ Samsung : ce que Linux impose (demandes regmap, écrites
 * ou non), sinon ce que S-Boot a laissé, comparé à Samsung. Une ligne par
 * champ : « champ | adresse | S-Boot | Linux | Samsung | verdict | source ».
 */
static void compare_samsung(bool cable, unsigned short only_addr)
{
	printf("\n--- comparaison avec Samsung (%s) : champ | reg | S-Boot | Linux | Samsung | verdict ---\n",
	       cable ? "câble" : "sans câble");
	for (unsigned int i = 0; i < ARRAY_SIZE(samsung); i++) {
		const struct samsung_field *f = &samsung[i];
		int a = sim_idx(f->addr);
		u16 imask = 0, ival = 0, sbv, sbk;
		char sb[16], lx[16];
		const char *verdict;

		if (only_addr && f->addr != only_addr)
			continue;
		if ((f->cond == 1 && !cable) || (f->cond == 2 && cable))
			continue;
		for (int j = 0; j < sim_nreqs; j++)
			if (sim_reqs[j].addr == f->addr && sim_reqs[j].reg == f->reg && (sim_reqs[j].mask & f->mask)) {
				u16 m = sim_reqs[j].mask & f->mask;

				imask |= m;
				ival = (ival & ~m) | (sim_reqs[j].val & m);
			}
		sbv = sb_val[a][f->reg] & f->mask;
		sbk = sb_km[a][f->reg] & f->mask;
		if (sbk == f->mask)
			snprintf(sb, sizeof(sb), "0x%04x", sbv);
		else
			snprintf(sb, sizeof(sb), "non relevé");
		if (imask == f->mask)
			snprintf(lx, sizeof(lx), "0x%04x", ival);
		else if (imask)
			snprintf(lx, sizeof(lx), "en partie");
		else
			snprintf(lx, sizeof(lx), "n'écrit pas");
		if (imask == f->mask)
			verdict = ival == f->val ? "= Samsung" : "ÉCART";
		else if (!imask && sbk == f->mask)
			verdict = sbv == f->val ? "= Samsung (S-Boot gardé)" : "ÉCART (S-Boot gardé)";
		else
			verdict = "à relever";
		printf("  %-44s | 0x%02x:0x%02x | %-10s | %-11s | 0x%04x | %-24s | %s\n",
		       f->nom, f->addr, f->reg, sb, lx, f->val, verdict, f->source);
	}
}

static int count_writes(unsigned short addr)
{
	int n = 0;

	for (int i = 0; i < sim_nwrites; i++)
		if (sim_writes[i].addr == addr)
			n++;
	return n;
}

static bool wrote(unsigned short addr, unsigned int reg, u16 val)
{
	for (int i = 0; i < sim_nwrites; i++)
		if (sim_writes[i].addr == addr && sim_writes[i].reg == reg && sim_writes[i].val == val)
			return true;
	return false;
}

static void list_unknown_reads(void)
{
	static const unsigned short a[] = { 0x66, 0x69, 0x36, 0x25 };

	printf("\n--- registres lus par les pilotes et jamais relevés ---\n");
	for (int i = 0; i < 4; i++)
		for (int r = 0; r < 256; r++)
			if (sim_read_unknown[sim_idx(a[i])][r])
				printf("  0x%02x:0x%02x\n", a[i], r);
}

static void start(const char *titre, bool cable)
{
	printf("\n=========== %s ===========\n", titre);
	sim_kernel_reset();
	sboot_state(cable);
	/* scénarios ligne-* : INTSRC (jamais relevé, effacé à la lecture) suit
	 * les sources en attente posées par le scénario */
	if (sim_src_pending)
		sim_set(0x66, 0x22, sim_src_pending);
	if (!releve)
		sim_set(0x36, MAX17042_RepSOC, 0x3200);
	for (int a = 0; a < 4; a++)
		for (int r = 0; r < 256; r++) {
			static const unsigned short ad[] = { 0x66, 0x69, 0x36, 0x25 };

			sb_val[sim_idx(ad[a])][r] = sim_get(ad[a], r);
			sb_km[sim_idx(ad[a])][r] = sim_known_mask(ad[a], r);
		}
}

/* ---------- scénarios ---------- */

/* Pilote du cœur tel quel : notre puce est en révision 2. */
static void sc_rev_stock(void)
{
	int ret;

	start("rev-stock : cœur de 7.3.7 tel quel, PMICREV 0x02", true);
	build_dt(false, true, false, false);
	ret = probe_pmic();
	check(ret == -ENODEV, "cœur 7.3.7 tel quel : refus de la révision 2 (-ENODEV), %d", ret);
	check(sim_nwrites == 0, "cœur refusé : aucune écriture (%d)", sim_nwrites);
}

/* Marche 2 : cœur (révision 2 acceptée) et jauge ; pas de nœud chargeur. */
static void sc_marche2(bool fg_irq, bool haptic_node)
{
	int ret;

	start(fg_irq ? "marche2-irq : cœur + jauge, alerte de la jauge branchée"
		     : (haptic_node ? "marche2 : cœur + jauge, nœud vibreur désactivé"
				    : "marche2-sans-noeud : cœur + jauge, aucun nœud vibreur"), true);
	build_dt(fg_irq, true, haptic_node, haptic_node);
	ret = probe_pmic();
	check(ret == 0, "cœur accepté avec la règle de révision proposée (%d)", ret);
	ret = probe_fg();
	check(ret == 0, "jauge sondée par simple-mfd-i2c puis max17042 (%d)", ret);
	check(count_writes(0x69) == 0, "marche 2 : aucune écriture au chargeur 0x69 (%d)", count_writes(0x69));
	check(count_writes(0x25) == 0, "marche 2 : aucune écriture à la prise 0x25 (%d)", count_writes(0x25));
	check(wrote(0x66, 0x23, 0x0f) || (sim_get(0x66, 0x23) & 0x0f) == 0x0f || fg_irq,
	      "cœur : INTSRC_MASK, les 4 sources masquées à l'ajout (0x%02x)", sim_get(0x66, 0x23));
	check((sim_get(0x66, 0x02) & 1) == 1, "cœur : MAINCTRL1 bit 0 (décharge active) = Samsung");
	if (!fg_irq) {
		check(wrote(0x36, MAX17042_SALRT_Th, 0xff00), "jauge sans interruption : SALRT_Th <- 0xff00 (Samsung 0xff01)");
		check(count_writes(0x36) == 1, "jauge : une seule écriture à la sonde (%d)", count_writes(0x36));
	} else {
		check((sim_get(0x66, 0x23) & 0x04) == 0, "jauge avec interruption : source FG démasquée (0x%02x)", sim_get(0x66, 0x23));
		check(sim_get(0x36, MAX17042_CONFIG) & 0x0004, "jauge avec interruption : CONFIG Aen posé");
		check(sim_get(0x36, MAX17042_SALRT_Th) == 0x3331, "jauge : SALRT_Th = RepSOC ± 1 %% (0x%04x)",
		      sim_get(0x36, MAX17042_SALRT_Th));
		/* une alerte : le gestionnaire efface STATUS sauf POR et BST */
		sim_set(0x36, MAX17042_STATUS, 0x048a);	/* exemple : SMN, DSOCI, POR, BST */
		sim_phase = "interruption de la jauge";
		for (int i = 0; i < sim_nhandlers; i++)
			sim_handlers[i].fn(sim_handlers[i].virq, sim_handlers[i].data);
		check(sim_get(0x36, MAX17042_STATUS) == 0x000a, "jauge : STATUS effacé sauf POR/BST (0x%04x)",
		      sim_get(0x36, MAX17042_STATUS));
	}
	check(count_writes(0x66) <= (fg_irq ? 3 : 2), "marche 2 : au plus %d écritures au cœur (%d)", fg_irq ? 3 : 2, count_writes(0x66));
	compare_samsung(true, 0x66);
	compare_samsung(true, 0x36);
}

/* La jauge sans résistance de mesure déclarée. */
static void sc_jauge_sans_rsns(void)
{
	start("jauge-sans-rsns : nœud de jauge sans maxim,rsns-microohm", true);
	build_dt(false, false, false, false);
	probe_pmic();
	probe_fg();
	check(wrote(0x36, MAX17042_CGAIN, 0x0000) && wrote(0x36, MAX17042_MiscCFG, 0x0003) &&
	      wrote(0x36, MAX17042_LearnCFG, 0x0007),
	      "sans rsns : CGAIN <- 0, MiscCFG <- 3, LearnCFG <- 7 (à éviter : rsns 5000 obligatoire)");
}

/* Marche 3 : vibreur. Ouverture, un effet, arrêt. */
static void sc_marche3(void)
{
	struct ff_effect e = { 0 };
	int ret;

	start("marche3 : vibreur (nœud, pwms, haptic-supply)", true);
	build_dt(false, true, true, false);
	sim_last_input = NULL;
	ret = probe_pmic();
	check(ret == 0 && sim_last_input, "vibreur sondé, entrée inscrite");
	if (!sim_last_input)
		return;
	check(count_writes(0x66) <= 2, "vibreur : aucune écriture à la sonde (MCONFIG non écrit avant le premier effet)");
	sim_phase = "ouverture /dev/input";
	sim_last_input->open(sim_last_input);
	sim_phase = "effet 0xffff";
	e.u.rumble.strong_magnitude = 0xffff;
	sim_last_input->play(sim_last_input, NULL, &e);
	check(sim_get(0x66, 0x10) == 0xc2, "vibreur en marche : MCONFIG 0x%02x (Samsung 0xc2)", sim_get(0x66, 0x10));
	/* le plafond (scripts/patch-max77693-haptic-plafond.py) : 75 %, Samsung
	 * haptic,duty 0x8f0d = 36621 ns (06-live l.16084) */
	check(sim_npwm >= 1 && sim_pwm[0].period == 48828 && sim_pwm[0].duty_cycle == 36620 && sim_pwm[0].enabled,
	      "vibreur à 0xffff : PWM 48828 ns, rapport 36620 ns, 75 %% (Samsung 36621) (%llu)",
	      sim_npwm ? (unsigned long long)sim_pwm[0].duty_cycle : 0ULL);
	sim_phase = "effet 0";
	e.u.rumble.strong_magnitude = 0;
	sim_last_input->play(sim_last_input, NULL, &e);
	check(sim_get(0x66, 0x10) == 0x82, "vibreur arrêté : MCONFIG 0x%02x (Samsung 0x82)", sim_get(0x66, 0x10));
	/* Linux n'écrit jamais BIASEN : il garde ce qu'il trouve (0 supposé ;
	 * 1 dans le relevé du 2026-12-12, MAINCTRL1 = 0x81) */
	check((sim_get(0x66, 0x02) & 0x80) == (sb_val[sim_idx(0x66)][0x02] & 0x80),
	      "vibreur : BIASEN jamais écrit par Linux, gardé tel quel (%s)",
	      sim_get(0x66, 0x02) & 0x80 ? "1, déjà posé au départ" : "0");
	sim_phase = "fermeture";
	sim_last_input->close(sim_last_input);
	compare_samsung(true, 0x66);
}

/* Marche 4 (pour mémoire, pas dans ce lot) : le chargeur de 7.3.7 tel quel. */
static void sc_chargeur(bool cable)
{
	int ret;

	start(cable ? "chargeur-cable : marche 4 pour mémoire, câble branché"
		    : "chargeur-sans-cable : marche 4 pour mémoire, sans câble", cable);
	build_dt(false, true, false, false);
	probe_pmic();
	ret = probe_chg();
	check(ret == 0, "chargeur sondé (%d)", ret);
	check((sim_get(0x69, R_CNFG(12)) & 0x18) == 0, "chargeur : VCHGIN 4,5 V écrit (CNFG_12 0x%02x)", sim_get(0x69, R_CNFG(12)));
	check((sim_get(0x69, R_CNFG(0)) & 0x10) == 0, "chargeur : chien de garde (WDTEN) coupé");
	check((sim_get(0x69, R_CNFG(5)) & 0x0f) == 0x08, "chargeur : B2SOVRC 4,8 A (Samsung 5,6 A)");
	check((sim_get(0x69, R_CNFG(9)) & 0x80) == 0x80, "chargeur : CHG_EN posé");
	check((sim_get(0x66, 0x23) & 0x01) == 0, "chargeur : source CHG démasquée dans INTSRC_MASK");
	check(sim_get(0x69, R_INT_MASK) == 0x3f, "chargeur : CHG_INT_MASK 0x%02x (CHGIN et AICL démasqués)", sim_get(0x69, R_INT_MASK));
	compare_samsung(cable, 0x69);
	/* après la sonde : courant d'entrée 1500 mA demandé de l'extérieur */
	if (sim_npsys) {
		union power_supply_propval v = { .intval = 1500000 };
		struct power_supply *p = sim_psys[sim_npsys - 1];

		sim_phase = "réglage input_current_limit 1500 mA";
		p->desc->set_property(p, POWER_SUPPLY_PROP_INPUT_CURRENT_LIMIT, &v);
		printf("  CNFG_09 après réglage : 0x%02x (zchg écrit 0x3b pour 1500 mA)\n", sim_get(0x69, R_CNFG(9)));
	}
	sim_phase = "retrait du pilote";
	for (int i = sim_nactions - 1; i >= 0; i--)
		sim_actions[i].fn(sim_actions[i].data);
	check((sim_get(0x69, R_CNFG(9)) & 0x80) == 0, "retrait du pilote : CHG_EN <- 0 (la charge s'arrête)");
}

/*
 * Scénario « dtsi » : l'arbre n'est plus écrit ici, il vient du DTB compilé
 * depuis nos vrais fichiers (exynos9820-beyond1lte-max77705.dtsi compris ou
 * non) : scripts/test-max77705-b1lte.sh en tire les nœuds du bus 15d60000
 * par fdtget et les écrit dans dt-gen.h (gen_nodes, gen_parent, gen_irqpar).
 * Chaque nœud du bus est sondé comme le noyau le ferait : par les pilotes i2c
 * inscrits dont la table OF le reconnaît, le cœur d'abord (il porte le
 * domaine d'interruption des autres).
 */
#include "dt-gen.h"

/* simple-mfd-i2c, inscrit comme un pilote i2c (drivers/mfd/simple-mfd-i2c.c
 * l.126 : « maxim,max77705-battery ») ; sa sonde est reproduite par kfake.c */
static const struct of_device_id simple_mfd_of[] = { { "maxim,max77705-battery" }, { "" } };
static struct i2c_driver simple_mfd_drv = {
	.driver = { .name = "simple-mfd-i2c", .of_match_table = simple_mfd_of },
	.probe = sim_simple_mfd_probe,
};

/* les trois écritures annoncées : état de départ, ce que le noyau demande
 * (masque et valeur), état final, bits changés */
static void trois_ecritures(void)
{
	static const struct { unsigned short a; unsigned int r; const char *nom; } t[] = {
		{ 0x66, 0x02, "MAINCTRL1" }, { 0x66, 0x23, "INTSRC_MASK" }, { 0x36, MAX17042_SALRT_Th, "SALRT_Th" },
	};

	printf("\n--- les trois écritures : registre | départ (%s) | demande du noyau (masque=valeur) | après | bits changés | écrit ---\n",
	       releve ? "relevé" : "supposé");
	for (unsigned int i = 0; i < ARRAY_SIZE(t); i++) {
		int a = sim_idx(t[i].a), w = 0;
		u16 m = 0, v = 0, apres = sim_get(t[i].a, t[i].r), avant = sb_val[a][t[i].r];

		for (int j = 0; j < sim_nreqs; j++)
			if (sim_reqs[j].addr == t[i].a && sim_reqs[j].reg == t[i].r) {
				m |= sim_reqs[j].mask;
				v = (v & ~sim_reqs[j].mask) | (sim_reqs[j].val & sim_reqs[j].mask);
			}
		for (int j = 0; j < sim_nwrites; j++)
			if (sim_writes[j].addr == t[i].a && sim_writes[j].reg == t[i].r)
				w++;
		printf("TROIS 0x%02x:0x%02x %-11s | 0x%04x%s | 0x%04x=0x%04x | 0x%04x | 0x%04x | %s\n",
		       t[i].a, t[i].r, t[i].nom, avant, sb_km[a][t[i].r] ? "" : " (?)", m, v, apres,
		       avant ^ apres, w ? "oui" : "NON (sans effet)");
	}
}

static void sc_dtsi(const char *titre, bool attendu)
{
	static struct i2c_client cl[GEN_N + 1];
	(void)cl; (void)gen_nodes; (void)gen_parent; (void)gen_irqpar;
	int nb = 0;

	start(titre, true);
	i2c_add_driver(&simple_mfd_drv);
#if GEN_N > 0
	for (int i = 0; i < GEN_N; i++) {
		if (gen_parent[i] >= 0)
			gen_nodes[gen_parent[i]].children[gen_nodes[gen_parent[i]].nchildren++] = &gen_nodes[i];
		if (gen_irqpar[i] >= 0)
			gen_nodes[i].irq_parent = &gen_nodes[gen_irqpar[i]];
	}
	for (int pass = 0; pass < 2; pass++)
		for (int i = 0; i < GEN_N; i++) {
			struct device_node *n = &gen_nodes[i];
			u32 reg = 0, off;
			int ret;

			if (gen_parent[i] >= 0 || of_property_read_u32(n, "reg", &reg))
				continue;
			if ((pass == 0) != (reg == 0x66))
				continue;
			nb++;
			printf("  nœud du DTB : %s (%s)%s\n", n->name, n->compatible,
			       of_property_read_u32(n, "disabled", &off) ? "" : " désactivé");
			if (!of_property_read_u32(n, "disabled", &off))
				continue;
			memset(&cl[i], 0, sizeof(cl[i]));
			cl[i].addr = (unsigned short)reg;
			cl[i].dev.of_node = n;
			sim_phase = reg == 0x66 ? "sonde du cœur" : reg == 0x36 ? "sonde de la jauge" : "sonde d'un autre nœud";
			ret = sim_i2c_probe_node(&cl[i], NULL);
			check(ret == 0, "%s : sondé et lié (%d)", n->name, ret);
		}
#endif
	if (attendu)
		trois_ecritures();
	if (attendu && releve) {
		/* partant du relevé : MAINCTRL1 a déjà son bit 0 (0x81) ; update_bits
		 * ne réécrit pas une valeur égale (regmap.c, _regmap_update_bits) */
		check(nb == 2, "DTB : exactement 2 nœuds sur le bus (%d)", nb);
		check(count_writes(0x69) == 0, "aucune écriture au chargeur 0x69 (%d)", count_writes(0x69));
		check(count_writes(0x25) == 0, "aucune écriture à la prise 0x25 (%d)", count_writes(0x25));
		check(sim_nwrites == 2, "relevé : exactement 2 écritures, MAINCTRL1 déjà à 1 (%d)", sim_nwrites);
		check(sim_get(0x66, 0x02) == 0x81, "relevé : 0x66:0x02 reste 0x81, BIASEN compris (0x%02x)", sim_get(0x66, 0x02));
		check(sim_nwrites >= 1 && sim_writes[0].addr == 0x66 && sim_writes[0].reg == 0x23 &&
		      sim_writes[0].old == 0x07 && sim_writes[0].val == 0x0f,
		      "relevé : 0x66:0x23 0x07 -> 0x0f, seul le bit 3 (source USB-C) change");
		check(sim_nwrites >= 2 && sim_writes[1].addr == 0x36 && sim_writes[1].reg == MAX17042_SALRT_Th &&
		      sim_writes[1].old == 0xff01 && sim_writes[1].val == 0xff00,
		      "relevé : 0x36:0x03 0xff01 -> 0xff00, seul le bit 0 (seuil bas 1 %% -> 0 %%) change");
		check((sim_get(0x36, MAX17042_CONFIG) & 0x0004) == 0, "relevé : CONFIG Aen à 0, l'alerte de la jauge reste coupée");
		check(sim_npsys == 1, "une seule alimentation inscrite, max170xx_battery (%d)", sim_npsys);
		compare_samsung(true, 0x66);
		compare_samsung(true, 0x36);
	} else if (attendu) {
		check(nb == 2, "DTB : exactement 2 nœuds sur le bus (%d)", nb);
		check(count_writes(0x69) == 0, "aucune écriture au chargeur 0x69 (%d)", count_writes(0x69));
		check(count_writes(0x25) == 0, "aucune écriture à la prise 0x25 (%d)", count_writes(0x25));
		check(sim_nwrites == 3, "exactement 3 écritures (%d)", sim_nwrites);
		check(sim_nwrites >= 1 && sim_writes[0].addr == 0x66 && sim_writes[0].reg == 0x02 &&
		      ((sim_writes[0].old ^ sim_writes[0].val) & ~0x01) == 0 && (sim_writes[0].val & 1),
		      "1re : 0x66:0x02 MAINCTRL1, bit 0 seul posé");
		check(sim_nwrites >= 2 && sim_writes[1].addr == 0x66 && sim_writes[1].reg == 0x23 &&
		      ((sim_writes[1].old ^ sim_writes[1].val) & ~0x0f) == 0 && (sim_writes[1].val & 0x0f) == 0x0f,
		      "2e : 0x66:0x23 INTSRC_MASK, bits 3:0 seuls, à 0xf");
		check(sim_nwrites >= 3 && sim_writes[2].addr == 0x36 && sim_writes[2].reg == MAX17042_SALRT_Th &&
		      sim_writes[2].val == 0xff00, "3e : 0x36:0x03 SALRT_Th <- 0xff00");
		check(sim_npsys == 1, "une seule alimentation inscrite, max170xx_battery (%d)", sim_npsys);
		compare_samsung(true, 0x66);
		compare_samsung(true, 0x36);
	} else {
		check(nb == 0, "DTB sans MAX77705=1 : aucun nœud sur le bus (%d)", nb);
		check(sim_nwrites == 0, "DTB sans MAX77705=1 : aucune écriture (%d)", sim_nwrites);
	}
}

/*
 * Séance 052-2 (2026-12-12 11:48, BOOT #97, câble branché) : gpa1 DAT
 * 0x15850024 = 0x11, broche 6 à 0 : la ligne est BASSE, INTSRC_MASK 0x07
 * (seule la source USB-C, bit 3, démasquée). Le #101 rejoué depuis cette
 * ligne basse : le dtsi réel, et la ligne suivie à la sonde du cœur
 * (kfake.c, sim_line_*). ungated : l'hypothèse contraire, une source que
 * INTSRC_MASK ne couperait pas.
 */
static void sc_ligne(const char *titre, u8 pending, u8 ungated)
{
	int i_av = -1, i_masque = -1, i_req = -1;

	sim_src_pending = pending;
	sim_src_ungated = ungated;
	sc_dtsi(titre, true);
	for (int i = 0; i < sim_nline_evts; i++) {
		if (strstr(sim_line_evts[i].quoi, "avant le masque"))
			i_av = i;
		else if (strstr(sim_line_evts[i].quoi, "masque écrit"))
			i_masque = i;
		else if (strstr(sim_line_evts[i].quoi, "request_threaded_irq"))
			i_req = i;
	}
	check(i_av == 0 && i_masque == 1 && i_req == 2,
	      "ordre : masque écrit (l.851-855) AVANT request_threaded_irq (l.952) (%d %d %d)", i_av, i_masque, i_req);
	check(i_av >= 0 && sim_line_evts[i_av].low,
	      "départ : la ligne est basse, comme relevée sous #97 (DAT bit 6 = 0)");
	check(sim_get(0x66, 0x23) == 0x0f, "INTSRC_MASK après la sonde : 0x0f (0x%02x)", sim_get(0x66, 0x23));
	check(sim_line_handler_writes == 0,
	      "aucune écriture faite par le gestionnaire d'interruption (%d)", sim_line_handler_writes);
	if (!ungated) {
		check(i_masque >= 0 && !sim_line_evts[i_masque].low, "la ligne remonte dès l'écriture du masque");
		check(i_req >= 0 && !sim_line_evts[i_req].low, "la ligne est haute quand l'interruption est demandée");
		check(sim_line_handler_runs == 0, "le gestionnaire ne tourne pas (%d) : compteur à 0", sim_line_handler_runs);
		check(!sim_line_low(), "fin de sonde : ligne haute");
	} else {
		check(i_req >= 0 && sim_line_evts[i_req].low,
		      "hypothèse contraire : ligne encore basse à request_threaded_irq");
		check(sim_line_handler_runs == 1, "hypothèse contraire : gestionnaire lancé, IRQ_NONE (%d)", sim_line_handler_runs);
		printf("LIGNE  hypothèse contraire : IRQ_NONE à chaque tour, ligne toujours basse ; "
		       "le noyau coupe l'interruption après 100 000 (99 900 non traitées) : « nobody cared », "
		       "« Disabling IRQ » (spurious.c l.360-372) ; lectures de INTSRC seulement, aucune écriture\n");
	}
}

/*
 * Scénario « vibreur » : la marche 3 TELLE QU'ÉCRITE. Le DTB est compilé
 * depuis exynos9820-beyond1lte-max77705.dtsi ET -vibreur.dtsi ; le pilote du
 * vibreur porte le vrai plafond (copie corrigée par le test). Sonde comme la
 * marche 2 (aucune écriture de plus), puis : ouverture, effet 0xffff, effet
 * 0x8000, effet 0, fermeture. Les états du PWM sont écrits en lignes « PWM »
 * que scripts/vibreur-sim/banc-pwm.c rejoue sur le vrai pwm-samsung.c.
 */
static void sc_vibreur(void)
{
	struct ff_effect e = { 0 };
	int n0, nmc = 0, autres = 0;
	u16 bias0;
	u8 mc0;

	sim_last_input = NULL;
	sc_dtsi("vibreur : l'arbre de la marche 3 (cœur, jauge, vibreur), compilé depuis nos fichiers", true);
	check(sim_last_input != NULL, "vibreur : sondé par la cellule max77705-haptic du cœur, entrée inscrite");
	if (!sim_last_input)
		return;
	check(sim_pwm_canal == 1, "vibreur : pwms donne le canal 1 du PWM (%d)", sim_pwm_canal);
	check(sim_npwm == 0, "vibreur : la sonde n'applique rien au PWM (%d)", sim_npwm);
	n0 = sim_nwrites;
	mc0 = (u8)sim_get(0x66, 0x10);
	bias0 = sim_get(0x66, 0x02) & 0x80;
	if (releve)	/* l'état supposé ne connaît pas MCONFIG (« ? ») */
		check(mc0 == 0x82, "vibreur : MCONFIG au départ 0x%02x (relevé 0x82)", mc0);
	sim_phase = "ouverture /dev/input";
	sim_last_input->open(sim_last_input);
	check(sim_nwrites == n0 && sim_npwm == 0, "ouverture : aucune écriture (régulateur toujours en marche)");
	sim_phase = "effet 0xffff";
	e.u.rumble.strong_magnitude = 0xffff;
	sim_last_input->play(sim_last_input, NULL, &e);
	check(sim_get(0x66, 0x10) == 0xc2, "0xffff : MCONFIG 0x%02x (Samsung 0xc2)", sim_get(0x66, 0x10));
	check(sim_npwm == 1 && sim_pwm[0].period == 48828 && sim_pwm[0].duty_cycle == 36620 &&
	      sim_pwm[0].polarity == 0 && sim_pwm[0].enabled,
	      "0xffff : PWM 48828 ns, rapport 36620 ns (75 %%, Samsung 36621), polarité normale, en marche");
	sim_phase = "effet 0x8000";
	e.u.rumble.strong_magnitude = 0x8000;
	sim_last_input->play(sim_last_input, NULL, &e);
	/* (48828 + (48828 * 0x8000 >> 16) / 2) / 2 = 30517 */
	check(sim_npwm == 2 && sim_pwm[1].duty_cycle == 30517 && sim_pwm[1].enabled,
	      "0x8000 : rapport 30517 ns (62,5 %%), MCONFIG inchangé (0x%02x)", sim_get(0x66, 0x10));
	sim_phase = "effet 0";
	e.u.rumble.strong_magnitude = 0;
	sim_last_input->play(sim_last_input, NULL, &e);
	check(sim_get(0x66, 0x10) == 0x82, "0 : MCONFIG 0x%02x (Samsung 0x82)", sim_get(0x66, 0x10));
	check(sim_npwm == 3 && !sim_pwm[2].enabled, "0 : PWM arrêté");
	sim_phase = "fermeture";
	sim_last_input->close(sim_last_input);
	check(sim_npwm == 3, "fermeture : rien de plus au PWM (%d)", sim_npwm);
	for (int i = n0; i < sim_nwrites; i++) {
		if (sim_writes[i].addr == 0x66 && sim_writes[i].reg == 0x10)
			nmc++;
		else
			autres++;
	}
	check(nmc == 2 && autres == 0,
	      "vibreur : exactement 2 écritures, MCONFIG 0x82 -> 0xc2 -> 0x82, rien d'autre (%d, %d)", nmc, autres);
	check((sim_get(0x66, 0x02) & 0x80) == bias0, "vibreur : BIASEN jamais écrit, gardé tel quel (%s)",
	      bias0 ? "1" : "0");
}

int main(int argc, char **argv)
{
	const char *s = argc > 1 ? argv[1] : "";

	setvbuf(stdout, NULL, _IONBF, 0);
	/* 2e argument « releve » ou « releve-sans-cable » : la puce part du
	 * relevé du 2026-12-12 (avec ou sans câble) au lieu de l'état supposé */
	if (argc > 2 && !strcmp(argv[2], "releve"))
		releve = RELEVE_CABLE;
	else if (argc > 2 && !strcmp(argv[2], "releve-sans-cable"))
		releve = RELEVE_SANS_CABLE;
	else if (argc > 2) {
		fprintf(stderr, "état de départ inconnu : %s\n", argv[2]);
		return 2;
	}
	sc_chargeur_actif = !strncmp(s, "chargeur-", 9);
	if (releve == RELEVE_CABLE)
		printf("ÉTAT DE DÉPART : relevé avec câble du 2026-12-12 (sous ztOS, zchg en marche)\n");
	else if (releve == RELEVE_SANS_CABLE)
		printf("ÉTAT DE DÉPART : relevé sans câble du 2026-12-12 (sous ztOS, zchg en marche)\n");
	if (!strcmp(s, "dtsi"))
		sc_dtsi("dtsi : l'arbre de la marche 2, compilé depuis nos fichiers", true);
	else if (!strcmp(s, "ligne"))
		sc_ligne("ligne : #101 depuis la ligne basse, source USB-C en attente (0x08)", 0x08, 0);
	else if (!strcmp(s, "ligne-toutes"))
		sc_ligne("ligne-toutes : #101, les quatre sources en attente (0x0f)", 0x0f, 0);
	else if (!strcmp(s, "ligne-hors-masque"))
		sc_ligne("ligne-hors-masque : hypothèse contraire, USB-C non coupée par INTSRC_MASK", 0x08, 0x08);
	else if (!strcmp(s, "vibreur"))
		sc_vibreur();
	else if (!strcmp(s, "dtsi-sans"))
		sc_dtsi("dtsi-sans : l'arbre sans MAX77705=1 (coupure)", false);
	else if (!strcmp(s, "rev-stock"))
		sc_rev_stock();
	else if (!strcmp(s, "marche2"))
		sc_marche2(false, true);
	else if (!strcmp(s, "marche2-sans-noeud"))
		sc_marche2(false, false);
	else if (!strcmp(s, "marche2-irq"))
		sc_marche2(true, true);
	else if (!strcmp(s, "jauge-sans-rsns"))
		sc_jauge_sans_rsns();
	else if (!strcmp(s, "marche3"))
		sc_marche3();
	else if (!strcmp(s, "chargeur-cable"))
		sc_chargeur(true);
	else if (!strcmp(s, "chargeur-sans-cable"))
		sc_chargeur(false);
	else {
		fprintf(stderr, "scénario inconnu : %s\n", s);
		return 2;
	}
	list_unknown_reads();
	printf("\nBILAN %s : %d KO\n", s, nko);
	return nko ? 1 : 0;
}

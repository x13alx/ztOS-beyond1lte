// SPDX-License-Identifier: GPL-2.0
/*
 * sim-chargeur.c : banc de NOTRE pilote du chargeur
 * (kernel/beyond1lte/chargeur/max77705-chargeur-b1lte.c), 0.6 ligne 2.
 * Écrit pour ztOS beyond1lte, 2026-12-12. Le vrai fichier du pilote est
 * compilé par le gcc du PC avec kfake.h, kfake-chargeur.h et kfake.c, et
 * tourne contre la fausse puce partie des relevés du 2026-12-12 (les
 * valeurs de 0x69 sont tirées de sim.c par scripts/test-chargeur-b1lte.sh
 * dans releve-69.h, jamais recopiées à la main).
 *
 * Chaque scénario dit ce qu'il attend ; tout écart : « KO », code 1.
 * Règle vérifiée partout : AUCUNE écriture hors de 0x69, et à 0x69 aucun
 * bit changé hors des champs listés dans docs/versions/06-charge.md (4).
 *
 * 0.6, lot L5 (2026-12-14, shell 13) : un tour toutes les 10 s ; les règles
 * de sécurité (scénarios regles, dry-regles), SYSOVLO (sysovlo),
 * l'interruption CHG (irq). Les zones thermiques de zsondes-b1lte et la
 * jauge sont fausses, ici : températures et tension réglées par le banc.
 */
#include "kfake-chargeur.h"
#include "releve-69.h"
#include <stdarg.h>

extern char **zc_sim_param_mode;
extern bool *zc_sim_param_r_sante, *zc_sim_param_r_usb, *zc_sim_param_r_gonflement,
	*zc_sim_param_r_froid, *zc_sim_param_r_chg9v, *zc_sim_param_r_mix, *zc_sim_param_r_sysovlo;
extern void max77705_chargeur_b1lte_sysovlo(void);
extern int max77705_chargeur_b1lte_otg(bool on);

static int nko, nok;
unsigned long jiffies = 1000;	/* le temps du banc (kfake-chargeur.h) */
static void check(bool ok, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
static void check(bool ok, const char *fmt, ...)
{
	va_list ap;

	printf(ok ? "  ok  " : "  KO  ");
	va_start(ap, fmt);
	vprintf(fmt, ap);
	va_end(ap);
	printf("\n");
	if (ok)
		nok++;
	else
		nko++;
}

/* ---------- travail différé, tour par tour ---------- */
static struct delayed_work *zc_attente;
static unsigned long zc_delai;	/* le délai demandé au dernier ordonnancement */
bool zc_sim_schedule(struct delayed_work *w, unsigned long delay)
{
	zc_delai = delay;
	zc_attente = w;
	return true;
}
bool zc_sim_cancel(struct delayed_work *w)
{
	if (zc_attente == w)
		zc_attente = NULL;
	return true;
}
static void tour(const char *phase)
{
	struct delayed_work *w = zc_attente;

	if (!w) {
		check(false, "%s : aucun tour planifié", phase);
		return;
	}
	zc_attente = NULL;
	sim_phase = phase;
	w->work.func(&w->work);
}

/* ---------- zones thermiques, jauge, attribut ---------- */
struct thermal_zone_device { const char *nom; int dixiemes; };
static struct thermal_zone_device zones[3] = {
	{ "sonde-bat-thermal", 250 }, { "sonde-chg-thermal", 250 }, { "sonde-usb-thermal", 250 },
};
static bool zones_la = true;
static int jauge_mv = 3988;	/* relevé du 2026-12-14, BOOT #114 */
static struct power_supply jauge;
static const struct attribute_group *groupe;

struct thermal_zone_device *thermal_zone_get_zone_by_name(const char *name)
{
	for (int i = 0; zones_la && i < 3; i++)
		if (!strcmp(name, zones[i].nom))
			return &zones[i];
	return ERR_PTR(-ENODEV);
}
int thermal_zone_get_temp(struct thermal_zone_device *tz, int *temp)
{
	*temp = tz->dixiemes * 100;	/* millidegrés */
	return 0;
}
struct power_supply *power_supply_get_by_name(const char *name)
{
	return !strcmp(name, "max170xx_battery") && jauge_mv > 0 ? &jauge : NULL;
}
int power_supply_get_property(struct power_supply *p, enum power_supply_property pp,
			      union power_supply_propval *v)
{
	if (p != &jauge || pp != POWER_SUPPLY_PROP_VOLTAGE_NOW)
		return -EINVAL;
	v->intval = jauge_mv * 1000;
	return 0;
}
void power_supply_put(struct power_supply *p) { (void)p; }
int devm_device_add_group(struct device *dv, const struct attribute_group *g)
{
	(void)dv;
	groupe = g;
	return 0;
}

static void regles_toutes(bool v)
{
	*zc_sim_param_r_sante = *zc_sim_param_r_usb = *zc_sim_param_r_gonflement = v;
	*zc_sim_param_r_froid = *zc_sim_param_r_chg9v = *zc_sim_param_r_mix = v;
	*zc_sim_param_r_sysovlo = v;
}

/* ---------- registres ---------- */
#define INT_OK	0xb2
#define DTLS_01	0xb4
#define C00 0xb7
#define C02 0xb9
#define C04 0xbb
#define C05 0xbc
#define C06 0xbd
#define C09 0xc0
#define C12 0xc3

/* Champs que le pilote a le droit de changer (docs/versions/06-charge.md, 4) */
static const struct { unsigned int reg; u16 masque; const char *nom; } permis[] = {
	{ C00, 0x1f, "CNFG_00 MODE 3:0, WDTEN 4" },
	{ C02, 0x3f, "CNFG_02 CHG_CC 5:0" },
	{ C04, 0x3f, "CNFG_04 CHG_CV_PRM 5:0" },
	{ C05, 0x0f, "CNFG_05 B2SOVRC 3:0" },
	{ C06, 0x0f, "CNFG_06 WDTCLR 1:0, CHGPROT 3:2" },
	{ C09, 0x7f, "CNFG_09 CHGIN_ILIM 6:0 (jamais CHG_EN, bit 7)" },
	{ C12, 0x18, "CNFG_12 VCHGIN_REG 4:3" },
};

static void controle_ecritures(const char *quoi)
{
	bool bon = true;

	for (int i = 0; i < sim_nwrites; i++) {
		struct sim_write *w = &sim_writes[i];
		u16 change = (w->old ^ w->val) & 0xff;
		bool ok = false;

		if (w->addr != 0x69) {
			printf("    écriture hors de 0x69 : 0x%02x:0x%02x\n", w->addr, w->reg);
			bon = false;
			continue;
		}
		for (unsigned int j = 0; j < ARRAY_SIZE(permis); j++)
			if (permis[j].reg == w->reg && !(change & ~permis[j].masque))
				ok = true;
		if (!ok) {
			printf("    bits hors des champs permis : 0x69:0x%02x 0x%02x -> 0x%02x\n",
			       w->reg, w->old, w->val);
			bon = false;
		}
	}
	check(bon, "%s : %d écriture(s), toutes à 0x69, dans les champs permis", quoi, sim_nwrites);
}

static int ecritures_a(unsigned int reg)
{
	int n = 0;

	for (int i = 0; i < sim_nwrites; i++)
		n += sim_writes[i].addr == 0x69 && sim_writes[i].reg == reg;
	return n;
}

static void liste(void)
{
	printf("  écritures réelles (%d) :\n", sim_nwrites);
	for (int i = 0; i < sim_nwrites; i++)
		printf("    0x%02x:0x%02x 0x%02x -> 0x%02x  [%s]\n", sim_writes[i].addr,
		       sim_writes[i].reg, sim_writes[i].old, sim_writes[i].val, sim_writes[i].phase);
}

/* ---------- départ ---------- */
static struct device_node n_chg;
static struct i2c_client c_chg;
static struct power_supply *psy;

static void depart(const char *titre, bool cable, const char *m)
{
	printf("\n=========== %s ===========\n", titre);
	sim_kernel_reset();
	sim_chip_reset();
	if (cable)
		for (unsigned int i = 0; i < ARRAY_SIZE(r69_cable); i++)
			sim_set(0x69, r69_cable[i].reg, r69_cable[i].val);
	else
		for (unsigned int i = 0; i < ARRAY_SIZE(r69_sans); i++)
			sim_set(0x69, r69_sans[i].reg, r69_sans[i].val);
	sim_nwrites = 0;
	zc_attente = NULL;
	psy = NULL;
	groupe = NULL;
	*zc_sim_param_mode = (char *)m;
	regles_toutes(true);
	zones_la = true;
	zones[0].dixiemes = zones[1].dixiemes = zones[2].dixiemes = 250;
	jauge_mv = 3988;
	n_chg = (struct device_node){ .name = "charger@69",
				      .compatible = "ztos,max77705-chargeur-b1lte" };
	memset(&c_chg, 0, sizeof(c_chg));
	c_chg.addr = 0x69;
	c_chg.dev.of_node = &n_chg;
}

static int sonde(void)
{
	int r;

	sim_phase = "sonde";
	r = sim_i2c_probe_node(&c_chg, NULL);
	if (!r && sim_npsys)
		psy = sim_psys[sim_npsys - 1];
	return r;
}

static int lire(enum power_supply_property p)
{
	union power_supply_propval v = { 0 };

	psy->desc->get_property(psy, p, &v);
	return v.intval;
}

static int regler(enum power_supply_property p, int val, const char *phase)
{
	union power_supply_propval v = { .intval = val };

	sim_phase = phase;
	return psy->desc->set_property(psy, p, &v);
}

static void retrait(void)
{
	sim_phase = "retrait du pilote";
	for (int i = sim_nactions - 1; i >= 0; i--)
		sim_actions[i].fn(sim_actions[i].data);
}

/* veille puis réveil, par les dev_pm_ops du pilote */
static int veille_reveil(const char *phase)
{
	const struct dev_pm_ops *pm = c_chg.dev.driver ? c_chg.dev.driver->pm : NULL;
	int r;

	sim_phase = phase;
	if (!pm || !pm->suspend || !pm->resume) {
		check(false, "%s : pas de dev_pm_ops", phase);
		return -1;
	}
	r = pm->suspend(&c_chg.dev);
	check(zc_attente == NULL, "%s : plus de tour planifié pendant la veille", phase);
	return r ?: pm->resume(&c_chg.dev);
}

/* ---------- scénarios ---------- */

/* dry : aucune écriture, quoi qu'on demande */
static void sc_dry(bool cable)
{
	depart(cable ? "dry-cable : mode dry, relevé avec câble"
		     : "dry-sans-cable : mode dry, relevé sans câble", cable, "dry");
	check(sonde() == 0, "sonde acceptée");
	check(psy && !strcmp(psy->desc->name, "max77705-charger"), "alimentation « max77705-charger » inscrite");
	if (!psy)
		return;
	for (int i = 0; i < 12; i++)
		tour("tour");
	regler(POWER_SUPPLY_PROP_CHARGE_BEHAVIOUR, POWER_SUPPLY_CHARGE_BEHAVIOUR_INHIBIT_CHARGE, "dry : couper");
	regler(POWER_SUPPLY_PROP_CONSTANT_CHARGE_VOLTAGE, 4150000, "dry : 4 150 mV");
	regler(POWER_SUPPLY_PROP_INPUT_CURRENT_LIMIT, 900000, "dry : entrée 900 mA");
	sim_set_part(0x69, INT_OK, cable ? 0x00 : 0x40, 0x40);
	tour("dry : câble inversé");
	veille_reveil("dry : veille et réveil");
	tour("dry : tour du réveil");
	retrait();
	check(sim_nwrites == 0, "dry : AUCUNE écriture à la puce (%d)", sim_nwrites);
}

/* reel, relevé avec câble : ce que le pilote écrit vraiment */
static void sc_reel_cable(void)
{
	int r;

	depart("reel-cable : mode reel, relevé avec câble (2026-12-12, sous #97)", true, "reel");
	check(sonde() == 0, "sonde acceptée");
	if (!psy)
		return;
	liste();
	check(sim_nwrites == 0, "sonde : aucune écriture (CHGPROT, WDTEN, CV, B2SOVRC, ILIM, CC, MODE déjà bons)");
	tour("tour 1");
	check(ecritures_a(C12) == 0, "tour 1 : CNFG_12 0x%02x gardé (4,6 V, câble)", sim_get(0x69, C12));
	check(ecritures_a(C06) == 1, "tour 1 : une relance du chien de garde (WDTCLR)");
	for (int i = 2; i <= 5; i++)
		tour("tours 2 à 5");
	check(ecritures_a(C06) == 3, "5 tours (50 s) : 3 relances, une toutes les 20 s (%d)", ecritures_a(C06));
	check(sim_nwrites == 3, "5 tours à 25 °C : rien d'autre que les relances (%d)", sim_nwrites);
	check(lire(POWER_SUPPLY_PROP_ONLINE) == 1, "online = 1");
	check(lire(POWER_SUPPLY_PROP_STATUS) == POWER_SUPPLY_STATUS_FULL,
	      "status = Full (CHG_DTLS %u)", sim_get(0x69, DTLS_01) & 0x0f);
	check(lire(POWER_SUPPLY_PROP_INPUT_CURRENT_LIMIT) == 1500000, "input_current_limit = 1 500 000 (0x3b, codage de Samsung)");
	check(lire(POWER_SUPPLY_PROP_CONSTANT_CHARGE_VOLTAGE) == 4350000, "constant_charge_voltage = 4 350 000");

	sim_nwrites = 0;
	r = regler(POWER_SUPPLY_PROP_CHARGE_BEHAVIOUR, POWER_SUPPLY_CHARGE_BEHAVIOUR_INHIBIT_CHARGE, "couper la charge");
	check(r == 0 && (sim_get(0x69, C00) & 0x0f) == 0x04, "couper : CNFG_00 mode 5 -> 4 (0x%02x)", sim_get(0x69, C00));
	check(lire(POWER_SUPPLY_PROP_STATUS) == POWER_SUPPLY_STATUS_NOT_CHARGING, "couper : status = Not charging");
	check(sim_get(0x69, C00) & 0x10, "couper : WDTEN gardé");
	r = regler(POWER_SUPPLY_PROP_CHARGE_BEHAVIOUR, POWER_SUPPLY_CHARGE_BEHAVIOUR_AUTO, "reprendre la charge");
	check(r == 0 && (sim_get(0x69, C00) & 0x0f) == 0x05, "reprendre : mode 4 -> 5 (0x%02x)", sim_get(0x69, C00));

	r = regler(POWER_SUPPLY_PROP_CONSTANT_CHARGE_VOLTAGE, 4150000, "tension de fin 4 150 mV (gonflement)");
	check(r == 0 && (sim_get(0x69, C04) & 0x3f) == 0x03, "4 150 mV : CNFG_04 0x13 -> 0x03 (0x%02x)", sim_get(0x69, C04));
	r = regler(POWER_SUPPLY_PROP_CONSTANT_CHARGE_VOLTAGE, 4350000, "tension de fin 4 350 mV");
	check(r == 0 && (sim_get(0x69, C04) & 0x3f) == 0x13, "4 350 mV : retour à 0x13");
	check(regler(POWER_SUPPLY_PROP_CONSTANT_CHARGE_VOLTAGE, 4360000, "refus") == -ERANGE, "4 360 mV refusé (-ERANGE)");
	check(regler(POWER_SUPPLY_PROP_CONSTANT_CHARGE_VOLTAGE, 3990000, "refus") == -ERANGE, "3 990 mV refusé");

	r = regler(POWER_SUPPLY_PROP_INPUT_CURRENT_LIMIT, 900000, "entrée 900 mA");
	check(r == 0 && (sim_get(0x69, C09) & 0x7f) == 0x23, "entrée 900 mA : CNFG_09 0x23 (référence de zchg)");
	r = regler(POWER_SUPPLY_PROP_INPUT_CURRENT_LIMIT, 1500000, "entrée 1 500 mA");
	check(r == 0 && (sim_get(0x69, C09) & 0x7f) == 0x3b, "entrée 1 500 mA : 0x3b (zchg : 0x3b ; 7.3.7 : 0x3c)");
	r = regler(POWER_SUPPLY_PROP_INPUT_CURRENT_LIMIT, 3000000, "entrée 3 000 mA (Rp 3 A)");
	check(r == 0 && (sim_get(0x69, C09) & 0x7f) == 0x77, "entrée 3 000 mA : CNFG_09 0x77 (rp_current_rp3, Q3)");
	check(regler(POWER_SUPPLY_PROP_INPUT_CURRENT_LIMIT, 3025000, "refus") == -ERANGE, "entrée 3 025 mA refusée (plafond 3 000)");
	r = regler(POWER_SUPPLY_PROP_INPUT_CURRENT_LIMIT, 1500000, "entrée 1 500 mA");
	check(r == 0 && (sim_get(0x69, C09) & 0x7f) == 0x3b, "entrée revenue à 1 500 mA");
	check(!(sim_get(0x69, C09) & 0x80), "CHG_EN (bit 7 de CNFG_09) jamais posé");
	r = regler(POWER_SUPPLY_PROP_CONSTANT_CHARGE_CURRENT, 900000, "charge 900 mA");
	check(r == 0 && (sim_get(0x69, C02) & 0x3f) == 0x12, "charge 900 mA : CHG_CC 0x12, OTG_ILIM (7:6) gardé (0x%02x)", sim_get(0x69, C02));
	check(regler(POWER_SUPPLY_PROP_CONSTANT_CHARGE_CURRENT, 2400000, "refus") == -ERANGE, "charge 2 400 mA refusée (plafond 2 350)");

	/* câble retiré, puis rebranché : 4,5 V puis 4,6 V, comme Samsung */
	sim_nwrites = 0;
	sim_set_part(0x69, INT_OK, 0x00, 0x40);
	tour("câble retiré");
	check((sim_get(0x69, C12) & 0x18) == 0x00, "câble retiré : CNFG_12 0x68 -> 0x60 (4,5 V, mc.c:1579-1581)");
	check(lire(POWER_SUPPLY_PROP_STATUS) == POWER_SUPPLY_STATUS_DISCHARGING, "câble retiré : status = Discharging");
	sim_set_part(0x69, INT_OK, 0x40, 0x40);
	tour("câble rebranché");
	check((sim_get(0x69, C12) & 0x18) == 0x08, "câble rebranché : 4,6 V (mc.c:1595-1599)");

	/* chien de garde échu : la puce revient à ses défauts ; le pilote remet */
	sim_set_part(0x69, DTLS_01, 0x0b, 0x0f);
	sim_set_part(0x69, C09, 0x13, 0x7f);
	sim_set_part(0x69, C04, 0x00, 0x3f);
	check(lire(POWER_SUPPLY_PROP_HEALTH) == POWER_SUPPLY_HEALTH_WATCHDOG_TIMER_EXPIRE, "échu : health = Watchdog timer expire");
	tour("chien de garde échu");
	check((sim_get(0x69, C09) & 0x7f) == 0x3b && (sim_get(0x69, C04) & 0x3f) == 0x13,
	      "échu : entrée 1 500 mA et 4 350 mV remis (0x%02x, 0x%02x)", sim_get(0x69, C09), sim_get(0x69, C04));
	sim_set_part(0x69, DTLS_01, 0x04, 0x0f);

	/* retrait, charge coupée : la charge reprend */
	regler(POWER_SUPPLY_PROP_CHARGE_BEHAVIOUR, POWER_SUPPLY_CHARGE_BEHAVIOUR_INHIBIT_CHARGE, "couper avant le retrait");
	retrait();
	check((sim_get(0x69, C00) & 0x1f) == 0x15, "retrait : mode 5, WDTEN gardé (0x%02x)", sim_get(0x69, C00));
	check(zc_attente == NULL, "retrait : plus de tour planifié");
	controle_ecritures("reel-cable");
}

/* E17 et veille, en reel, relevé avec câble */
static void sc_reel_veille(void)
{
	int c06;

	depart("reel-veille : E17 (fournisseur de la batterie), veille et réveil", true, "reel");
	check(sonde() == 0, "sonde acceptée");
	if (!psy)
		return;
	check(psy->num_supplicants == 1 && psy->supplied_to && !strcmp(psy->supplied_to[0], "max170xx_battery"),
	      "E17 : le chargeur fournit « max170xx_battery » (la jauge de 7.3.7)");
	for (int i = 1; i <= 2; i++)
		tour("tours 1 et 2");
	c06 = ecritures_a(C06);
	check(c06 == 1, "2 tours (20 s) : une relance (%d)", c06);
	sim_nwrites = 0;
	check(veille_reveil("veille") == 0, "veille et réveil acceptés");
	check(ecritures_a(C06) == 1 && sim_nwrites == 1, "veille : UNE écriture, la relance (CNFG_06), rien d'autre (%d)", sim_nwrites);
	check(zc_attente != NULL, "réveil : un tour planifié tout de suite");
	sim_nwrites = 0;
	tour("tour du réveil");
	check(ecritures_a(C06) == 1, "tour du réveil : la relance, sans attendre 20 s");
	/* chien de garde échu pendant une longue veille : réglages remis */
	sim_set_part(0x69, DTLS_01, 0x0b, 0x0f);
	sim_set_part(0x69, C09, 0x00, 0x7f);
	veille_reveil("veille longue");
	sim_nwrites = 0;
	tour("réveil, chien de garde échu");
	check((sim_get(0x69, C09) & 0x7f) == 0x3b, "réveil après échéance : CNFG_09 remis à 0x3b (0x%02x)", sim_get(0x69, C09));
	check(lire(POWER_SUPPLY_PROP_HEALTH) == POWER_SUPPLY_HEALTH_WATCHDOG_TIMER_EXPIRE,
	      "health = Watchdog timer expire tant que CHG_DTLS reste 0x0b (ce que zveille lira au lieu de 0x69:0xb4)");
	retrait();
	controle_ecritures("reel-veille");
}

/* reel, relevé sans câble : la seule écriture de départ est 4,5 V */
static void sc_reel_sans(void)
{
	depart("reel-sans-cable : mode reel, relevé sans câble (démarré câble branché, puis retiré)", false, "reel");
	check(sonde() == 0, "sonde acceptée");
	if (!psy)
		return;
	check(sim_nwrites == 0, "sonde : aucune écriture");
	tour("tour 1");
	liste();
	check(ecritures_a(C12) == 1 && (sim_get(0x69, C12) & 0x18) == 0,
	      "tour 1 : CNFG_12 0x68 -> 0x60 (4,5 V sans câble, comme Samsung mc.c:960-963)");
	check(ecritures_a(C06) == 1, "tour 1 : une relance du chien de garde");
	check(sim_nwrites == 2, "tour 1 : deux écritures en tout (%d)", sim_nwrites);
	check(lire(POWER_SUPPLY_PROP_ONLINE) == 0, "online = 0");
	controle_ecritures("reel-sans-cable");
}

/* ---------- 0.6, lot L5 : règles, SYSOVLO, interruption ---------- */
static int mode00(void) { return sim_get(0x69, C00) & 0x0f; }
static int cc02(void) { return sim_get(0x69, C02) & 0x3f; }
static int in09(void) { return sim_get(0x69, C09) & 0x7f; }
static int cv04(void) { return sim_get(0x69, C04) & 0x3f; }

/* temp : les trois sondes (dixièmes de degré), puis un tour */
static void temp(int tb, int tc, int tu, const char *phase)
{
	zones[0].dixiemes = tb;
	zones[1].dixiemes = tc;
	zones[2].dixiemes = tu;
	tour(phase);
}

static void voir(bool ok, const char *quoi, int m, int cc, int in, int cv)
{
	bool bon = ok && (m < 0 || mode00() == m) && (cc < 0 || cc02() == cc) &&
		   (in < 0 || in09() == in) && (cv < 0 || cv04() == cv);

	check(bon, "%s (mode %d, CHG_CC 0x%02x, CHGIN_ILIM 0x%02x, CV 0x%02x)", quoi,
	      mode00(), cc02(), in09(), cv04());
}

static void sc_regles(void)
{
	char buf[4096];

	depart("regles : mode reel, relevé avec câble, les règles de zchg au noyau", true, "reel");
	check(sonde() == 0, "sonde acceptée");
	if (!psy)
		return;
	tour("départ");
	regler(POWER_SUPPLY_PROP_INPUT_CURRENT_LIMIT, 1500000, "ligne 1 500 mA");
	regler(POWER_SUPPLY_PROP_CONSTANT_CHARGE_CURRENT, 1500000, "ligne 1 500 mA");
	voir(true, "25 °C : charge, ligne 1 500 / 1 500", 5, 0x1e, 0x3b, 0x13);

	/* 1. batterie trop chaude (50 / 48), puis le gonflement (41 / 39) la tient coupée */
	temp(500, 250, 250, "batterie 50,0 °C");
	voir(lire(POWER_SUPPLY_PROP_HEALTH) == POWER_SUPPLY_HEALTH_OVERHEAT, "50,0 °C : coupée, health Overheat", 4, -1, -1, -1);
	temp(490, 250, 250, "batterie 49,0 °C");
	voir(true, "49,0 °C : toujours coupée (reprise à 48,0)", 4, -1, -1, -1);
	temp(480, 250, 250, "batterie 48,0 °C");
	voir(lire(POWER_SUPPLY_PROP_HEALTH) == POWER_SUPPLY_HEALTH_GOOD,
	     "48,0 °C : santé bonne, mais gonflement (>= 41,0) : coupée", 4, -1, -1, -1);
	temp(390, 250, 250, "batterie 39,0 °C");
	voir(true, "39,0 °C : fin du gonflement, charge reprise", 5, 0x1e, 0x3b, 0x13);

	/* 1. trop froide (0 / 2), puis le froid 2e palier (5 / 7) et 1er (15 / 17) */
	temp(0, 250, 250, "batterie 0,0 °C");
	voir(lire(POWER_SUPPLY_PROP_HEALTH) == POWER_SUPPLY_HEALTH_COLD, "0,0 °C : coupée, health Cold", 4, -1, -1, -1);
	temp(10, 250, 250, "batterie 1,0 °C");
	voir(true, "1,0 °C : toujours coupée (reprise à 2,0)", 4, -1, -1, -1);
	temp(20, 250, 250, "batterie 2,0 °C");
	voir(true, "2,0 °C : charge reprise à 330 mA (2e palier du froid)", 5, 0x06, 0x3b, -1);
	temp(60, 250, 250, "batterie 6,0 °C");
	voir(true, "6,0 °C : 330 mA (reprise du 2e palier à 7,0)", 5, 0x06, -1, -1);
	temp(70, 250, 250, "batterie 7,0 °C");
	voir(true, "7,0 °C : 750 mA (1er palier)", 5, 0x0f, -1, -1);
	temp(160, 250, 250, "batterie 16,0 °C");
	voir(true, "16,0 °C : 750 mA (reprise à 17,0)", 5, 0x0f, -1, -1);
	temp(170, 250, 250, "batterie 17,0 °C");
	voir(true, "17,0 °C : ligne, 1 500 mA", 5, 0x1e, -1, -1);

	/* 1. prise USB (70 / 68) */
	temp(250, 250, 700, "prise 70,0 °C");
	voir(lire(POWER_SUPPLY_PROP_HEALTH) == POWER_SUPPLY_HEALTH_OVERHEAT, "prise 70,0 °C : coupée, health Overheat", 4, -1, -1, -1);
	temp(250, 250, 690, "prise 69,0 °C");
	voir(true, "prise 69,0 °C : toujours coupée", 4, -1, -1, -1);
	temp(250, 250, 680, "prise 68,0 °C");
	voir(true, "prise 68,0 °C : charge reprise", 5, 0x1e, -1, -1);

	/* 1. sondes illisibles (zsondes absent, ou en dry : pas de zones) */
	zones_la = false;
	tour("sondes illisibles");
	voir(true, "sondes illisibles : coupée", 4, -1, -1, -1);
	zones_la = true;
	tour("sondes revenues");
	voir(true, "sondes revenues, 25 °C : charge reprise", 5, 0x1e, -1, -1);

	/* 2. gonflement : coupure à 41, recharge sous 4 000 mV à 4 150 mV et 1 150 mA */
	temp(410, 250, 250, "batterie 41,0 °C");
	voir(true, "41,0 °C, 3 988 mV : coupée", 4, -1, -1, -1);
	jauge_mv = 4100;
	temp(410, 250, 250, "batterie 41,0 °C, 4 100 mV");
	voir(true, "4 100 mV : toujours coupée (recharge sous 4 000)", 4, -1, -1, -1);
	jauge_mv = 3990;
	temp(410, 250, 250, "batterie 41,0 °C, 3 990 mV");
	voir(true, "3 990 mV : recharge, 4 150 mV et 1 150 mA", 5, 0x17, 0x3b, 0x03);
	temp(390, 250, 250, "batterie 39,0 °C");
	voir(true, "39,0 °C : fin, 4 350 mV et la ligne", 5, 0x1e, 0x3b, 0x13);
	jauge_mv = 3988;

	/* 4. chargeur en haute tension : 46 / 44, notre plafond à 50 */
	check(regler(POWER_SUPPLY_PROP_VOLTAGE_MAX, 12000000, "12 V") == -ERANGE, "source 12 V refusée (plafond 9 V, l.15907)");
	regler(POWER_SUPPLY_PROP_VOLTAGE_MAX, 9000000, "source 9 V");
	regler(POWER_SUPPLY_PROP_INPUT_CURRENT_LIMIT, 1650000, "ligne 9 V");
	regler(POWER_SUPPLY_PROP_CONSTANT_CHARGE_CURRENT, 2350000, "ligne 9 V");
	tour("9 V, 25 °C");
	voir(lire(POWER_SUPPLY_PROP_VOLTAGE_MAX) == 9000000, "9 V : ligne 1 650 / 2 350", 5, 0x2f, 0x41, -1);
	temp(250, 460, 250, "chargeur 46,0 °C");
	voir(true, "chargeur 46,0 °C en 9 V : 1 000 / 1 400", 5, 0x1c, 0x27, -1);
	temp(250, 450, 250, "chargeur 45,0 °C");
	voir(true, "chargeur 45,0 °C : toujours limité (reprise à 44,0)", 5, 0x1c, 0x27, -1);
	temp(250, 500, 250, "chargeur 50,0 °C");
	voir(lire(POWER_SUPPLY_PROP_HEALTH) == POWER_SUPPLY_HEALTH_HOT,
	     "chargeur 50,0 °C en 9 V : notre plafond, coupée, health Hot (la prise revient à 5 V)", 4, -1, -1, -1);
	temp(250, 450, 250, "chargeur 45,0 °C");
	voir(true, "chargeur 45,0 °C : plafond tenu jusqu'à 44,0", 4, -1, -1, -1);
	temp(250, 440, 250, "chargeur 44,0 °C");
	voir(true, "chargeur 44,0 °C : reprise, ligne 9 V", 5, 0x2f, 0x41, -1);
	regler(POWER_SUPPLY_PROP_VOLTAGE_MAX, 5000000, "source 5 V");
	temp(250, 500, 250, "5 V, chargeur 50,0 °C");
	voir(true, "5 V, chargeur 50,0 °C : aucune limite (comme Samsung)", 5, 0x2f, 0x41, -1);

	/* 5. mix : batterie 42 et chargeur 50 ; entrée 400 mA, jusqu'à batterie 39 */
	jauge_mv = 3990;
	temp(420, 500, 250, "batterie 42,0, chargeur 50,0");
	voir(true, "42,0 / 50,0 : gonflement d'abord, coupée", 4, -1, -1, -1);
	temp(420, 500, 250, "batterie 42,0, chargeur 50,0, tour suivant");
	voir(true, "recharge du gonflement, et mix : entrée 400 mA", 5, 0x17, 0x0f, 0x03);
	temp(400, 250, 250, "batterie 40,0");
	voir(true, "batterie 40,0 : mix tenu (fin à 39,0)", 5, -1, 0x0f, -1);
	temp(390, 250, 250, "batterie 39,0");
	voir(true, "batterie 39,0 : fin du mix et du gonflement", 5, 0x2f, 0x41, 0x13);
	jauge_mv = 3988;

	/* une coupure par règle */
	*zc_sim_param_r_sante = false;
	temp(0, 250, 250, "r_sante=0, batterie 0,0 °C");
	voir(true, "r_sante=0 : pas de coupure au froid, le froid (330 mA) joue encore", 5, 0x06, -1, -1);
	*zc_sim_param_r_sante = true;
	*zc_sim_param_r_froid = false;
	temp(100, 250, 250, "r_froid=0, batterie 10,0 °C");
	voir(true, "r_froid=0 : la ligne à 10,0 °C", 5, 0x2f, -1, -1);
	*zc_sim_param_r_froid = true;
	*zc_sim_param_r_gonflement = false;
	temp(450, 250, 250, "r_gonflement=0, batterie 45,0 °C");
	voir(true, "r_gonflement=0 : charge à 45,0 °C", 5, 0x2f, -1, 0x13);
	*zc_sim_param_r_gonflement = true;
	*zc_sim_param_r_usb = false;
	temp(250, 250, 700, "r_usb=0, prise 70,0 °C");
	voir(true, "r_usb=0 : charge, prise à 70,0 °C", 5, -1, -1, -1);
	*zc_sim_param_r_usb = true;
	temp(250, 250, 250, "toutes les règles, 25 °C");
	voir(true, "toutes les règles, 25 °C : ligne", 5, 0x2f, 0x41, 0x13);

	check(groupe && groupe->attrs[0] && !strcmp(groupe->attrs[0]->name, "regles"), "attribut « regles » posé");
	if (groupe && groupe->attrs[0]) {
		struct device_attribute *a = (struct device_attribute *)groupe->attrs[0];

		a->show(&c_chg.dev, a, buf);
		printf("  regles : %s", buf);
		check(strstr(buf, "mode=reel otg=0 cable=1 source_mv=5000 sondes=1 tb=250") != NULL,
		      "regles : mode, câble, source, sondes lus");
	}
	check(!(sim_get(0x69, C09) & 0x80), "CHG_EN (bit 7 de CNFG_09) jamais posé");
	retrait();
	controle_ecritures("regles");
}

/* dry : les règles jouent, rien n'est écrit, chaque SIMULE une seule fois */
static void sc_dry_regles(void)
{
	depart("dry-regles : mode dry, batterie 50,0 °C pendant 5 tours", true, "dry");
	check(sonde() == 0, "sonde acceptée");
	if (!psy)
		return;
	for (int i = 0; i < 5; i++)
		temp(500, 250, 250, "dry, batterie 50,0 °C");
	check(lire(POWER_SUPPLY_PROP_HEALTH) == POWER_SUPPLY_HEALTH_OVERHEAT, "dry : health Overheat (règle jouée)");
	check(mode00() == 5, "dry : CNFG_00 toujours en mode 5 (rien d'écrit)");
	max77705_chargeur_b1lte_sysovlo();
	tour("dry, SYSOVLO");
	retrait();
	check(sim_nwrites == 0, "dry : AUCUNE écriture à la puce (%d)", sim_nwrites);
}

/* SYSOVLO : coupée jusqu'au retrait du câble */
static void sc_sysovlo(void)
{
	depart("sysovlo : mode reel, relevé avec câble", true, "reel");
	max77705_chargeur_b1lte_sysovlo();	/* avant la sonde : rien, pas de plantage */
	check(zc_attente == NULL, "avant la sonde : SYSOVLO sans effet");
	check(sonde() == 0, "sonde acceptée");
	if (!psy)
		return;
	tour("départ");
	voir(true, "départ : charge", 5, -1, -1, -1);
	zc_attente = NULL;
	max77705_chargeur_b1lte_sysovlo();
	check(zc_attente != NULL, "SYSOVLO : un tour tout de suite");
	tour("SYSOVLO reçu");
	voir(lire(POWER_SUPPLY_PROP_HEALTH) == POWER_SUPPLY_HEALTH_OVERVOLTAGE,
	     "SYSOVLO : coupée, health Overvoltage", 4, -1, -1, -1);
	for (int i = 0; i < 3; i++)
		tour("SYSOVLO, câble toujours là");
	voir(true, "câble toujours là : toujours coupée", 4, -1, -1, -1);
	sim_set_part(0x69, INT_OK, 0x00, 0x40);
	tour("câble retiré");
	sim_set_part(0x69, INT_OK, 0x40, 0x40);
	tour("câble rebranché");
	voir(lire(POWER_SUPPLY_PROP_HEALTH) == POWER_SUPPLY_HEALTH_GOOD,
	     "câble retiré puis rebranché : charge reprise", 5, -1, -1, -1);
	*zc_sim_param_r_sysovlo = false;
	max77705_chargeur_b1lte_sysovlo();
	tour("r_sysovlo=0, SYSOVLO");
	voir(true, "r_sysovlo=0 : SYSOVLO sans effet", 5, -1, -1, -1);
	*zc_sim_param_r_sysovlo = true;
	retrait();
	zc_attente = NULL;
	max77705_chargeur_b1lte_sysovlo();
	check(zc_attente == NULL, "après le retrait du pilote : SYSOVLO sans effet");
	controle_ecritures("sysovlo");
}

/* « interrupts = <0> » dans le nœud : la source CHG du cœur. Sans puce mère
 * dans ce banc, le faux noyau donne la ligne 77 (sim_of_irq, kfake.c). */
static void avec_irq(void)
{
	n_chg.props[0] = (struct sim_prop){ .name = "interrupts", .n = 1, .v = { 0 } };
	n_chg.nprops = 1;
}

/* l'interruption CHG du cœur : demandée en reel seulement ; 0xb0 lu par elle seule */
static void sc_irq(void)
{
	depart("irq-dry : mode dry, « interrupts » dans l'arbre", true, "dry");
	avec_irq();
	check(sonde() == 0, "sonde acceptée");
	check(sim_nhandlers == 0, "dry : interruption non demandée (%d)", sim_nhandlers);
	for (int i = 0; i < 3; i++)
		tour("dry");
	check(sim_reads[1][0xb0] == 0, "dry : CHG_INT (0xb0) jamais lu");
	retrait();
	check(sim_nwrites == 0, "dry : aucune écriture");

	depart("irq-reel : mode reel, « interrupts » dans l'arbre", true, "reel");
	avec_irq();
	sim_rc[1][0xb0] = 0xff;	/* CHG_INT s'efface à la lecture */
	sim_set(0x69, 0xb0, 0x40);
	check(sonde() == 0, "sonde acceptée");
	check(sim_nhandlers == 1 && sim_handlers[0].virq == 77 && !strcmp(sim_handlers[0].name, "max77705-chargeur"),
	      "reel : interruption demandée (« max77705-chargeur »)");
	check(sim_reads[1][0xb0] == 0, "sonde : 0xb0 pas lu");
	tour("départ");
	check(sim_reads[1][0xb0] == 0, "tour : 0xb0 pas lu (le fil seul le lit)");
	zc_attente = NULL;
	if (sim_nhandlers == 1)
		sim_handlers[0].fn(77, sim_handlers[0].data);
	check(sim_reads[1][0xb0] == 1 && sim_get(0x69, 0xb0) == 0, "fil : CHG_INT lu une fois, donc effacé");
	check(zc_attente != NULL, "fil : un tour tout de suite");
	sim_set_part(0x69, INT_OK, 0x00, 0x40);
	tour("tour de l'interruption, câble retiré");
	check(lire(POWER_SUPPLY_PROP_ONLINE) == 0 && (sim_get(0x69, C12) & 0x18) == 0,
	      "câble retiré vu au tour de l'interruption : 4,5 V");
	retrait();
	controle_ecritures("irq-reel");
	check(ecritures_a(0xb1) == 0, "CHG_INT_MASK (0xb1) jamais écrit");
}

/* ---------- vague 2, lot 1 : l'OTG (rôle hôte) ---------- */
static void sc_otg(void)
{
	struct i2c_client *cl = &c_chg;

	depart("otg-sans-pilote : avant la sonde", false, "reel");
	check(max77705_chargeur_b1lte_otg(true) == -ENODEV, "sans le pilote : -ENODEV");

	depart("otg : mode reel, relevé sans câble, une clé USB branchée", false, "reel");
	check(sonde() == 0, "sonde acceptée");
	if (!psy)
		return;
	tour("départ");
	sim_nwrites = 0;
	check(max77705_chargeur_b1lte_otg(true) == 0 && mode00() == 0xf && (sim_get(0x69, C00) & 0x10),
	      "OTG : mode 5 -> 0xf (OTG et BOOST, B0), WDTEN gardé (0x%02x)", sim_get(0x69, C00));
	check(sim_nwrites == 1 && ecritures_a(C00) == 1, "une seule écriture (CNFG_00)");
	check(!(sim_get(0x69, C02) & 0xc0) || (sim_get(0x69, C02) & 0xc0) == 0x40, "OTG_ILIM jamais écrit");
	sim_set_part(0x69, INT_OK, 0x40, 0x40);	/* CHGIN : notre propre VBUS */
	sim_nwrites = 0;
	for (int i = 0; i < 3; i++)
		tour("OTG, CHGIN vu (notre VBUS)");
	check(mode00() == 0xf && ecritures_a(C12) == 0, "les tours gardent l'OTG, pas de 4,6 V (ce n'est pas une alimentation)");
	check(lire(POWER_SUPPLY_PROP_ONLINE) == 0 && lire(POWER_SUPPLY_PROP_STATUS) == POWER_SUPPLY_STATUS_DISCHARGING,
	      "online 0, status Discharging pendant l'OTG");
	check(max77705_chargeur_b1lte_otg(true) == 0 && ecritures_a(C00) == 0, "OTG redemandé : rien de plus");
	regler(POWER_SUPPLY_PROP_CHARGE_BEHAVIOUR, POWER_SUPPLY_CHARGE_BEHAVIOUR_INHIBIT_CHARGE, "charge coupée pendant l'OTG");
	check(mode00() == 0xe, "charge coupée pendant l'OTG : 0xe (4 + OTG)");
	regler(POWER_SUPPLY_PROP_CHARGE_BEHAVIOUR, POWER_SUPPLY_CHARGE_BEHAVIOUR_AUTO, "charge permise");
	check(max77705_chargeur_b1lte_otg(false) == 0 && mode00() == 5, "OTG coupé : retour à 5");
	sim_set_part(0x69, INT_OK, 0x00, 0x40);
	tour("après l'OTG");

	/* refus */
	sim_set_part(0x69, INT_OK, 0x40, 0x40);
	tour("une alimentation branchée");
	sim_nwrites = 0;
	check(max77705_chargeur_b1lte_otg(true) == -EBUSY && sim_nwrites == 0, "alimentation branchée : refusé (-EBUSY), rien d'écrit");
	sim_set_part(0x69, INT_OK, 0x00, 0x40);
	tour("débranchée");
	zones[0].dixiemes = 550;
	check(max77705_chargeur_b1lte_otg(true) == -EPERM && mode00() == 5, "batterie 55,0 °C : refusé (-EPERM)");
	zones[0].dixiemes = 250;
	zones_la = false;
	check(max77705_chargeur_b1lte_otg(true) == -EPERM, "sondes illisibles : refusé");
	zones_la = true;

	/* arrêt du téléphone, retrait du pilote */
	check(max77705_chargeur_b1lte_otg(true) == 0 && mode00() == 0xf, "OTG de nouveau");
	{
		struct i2c_driver *d = container_of(cl->dev.driver, struct i2c_driver, driver);

		check(d->shutdown != NULL, "le pilote a un arrêt (.shutdown)");
		if (d->shutdown)
			d->shutdown(cl);
	}
	check(mode00() == 5, "arrêt du téléphone : bits OTG coupés (0x%02x)", sim_get(0x69, C00));
	check(max77705_chargeur_b1lte_otg(true) == 0, "OTG encore");
	retrait();
	check(mode00() == 5, "retrait du pilote : OTG coupé, charge reprise");
	controle_ecritures("otg");

	depart("otg-dry : mode dry", false, "dry");
	check(sonde() == 0, "sonde acceptée");
	tour("départ");
	sim_nwrites = 0;
	check(max77705_chargeur_b1lte_otg(true) == 0 && sim_nwrites == 0 && mode00() == 5, "dry : rien d'écrit");
	retrait();
	check(sim_nwrites == 0, "dry : aucune écriture");
}

/* ---------- vague 2, lot 2 : la revue du shell 11 ---------- */
static void sc_revue11(void)
{
	depart("revue11 R13-2 : sondes illisibles, health le dit", true, "reel");
	check(sonde() == 0, "sonde acceptée");
	if (!psy)
		return;
	zones_la = false;
	tour("sondes illisibles");
	check(mode00() == 4 && lire(POWER_SUPPLY_PROP_HEALTH) == POWER_SUPPLY_HEALTH_UNSPEC_FAILURE,
	      "R13-2 : charge coupée ET health Unspecified failure (plus « Good » en silence)");
	zones_la = true;
	retrait();

	depart("revue11 R13-3 : retrait pendant une coupure par une règle", true, "reel");
	check(sonde() == 0, "sonde acceptée");
	tour("départ");
	temp(500, 250, 250, "batterie 50,0 °C");
	check(mode00() == 4, "batterie 50,0 °C : coupée");
	retrait();
	check(mode00() == 4, "R13-3 : retrait du pilote, la charge reste coupée (une règle la coupait)");
	controle_ecritures("revue11 R13-3");

	depart("revue11 R13-4 : mode 4 trouvé à la sonde (zchg ou S-Boot avaient coupé)", true, "reel");
	sim_set_part(0x69, C00, 0x04, 0x0f);
	check(sonde() == 0, "sonde acceptée, mode 4 trouvé");
	tour("25 °C");
	check(mode00() == 5 && lire(POWER_SUPPLY_PROP_CHARGE_BEHAVIOUR) == POWER_SUPPLY_CHARGE_BEHAVIOUR_AUTO,
	      "R13-4 : les règles décident, la charge reprend seule (décision de x13alx)");
	retrait();

	depart("revue11 R13-5 : interruptions en rafale, un tour toutes les 200 ms au plus", true, "reel");
	avec_irq();
	check(sonde() == 0, "sonde acceptée");
	jiffies = 5000;
	tour("tour à 5000 ms");
	sim_handlers[0].fn(77, sim_handlers[0].data);
	check(zc_attente && zc_delai == 200, "interruption juste après un tour : tour dans 200 ms (%lu)", zc_delai);
	jiffies += 150;
	sim_handlers[0].fn(77, sim_handlers[0].data);
	check(zc_delai == 50, "150 ms plus tard : la même échéance, 50 ms (%lu) ; la rafale ne la repousse pas", zc_delai);
	jiffies += 100;
	sim_handlers[0].fn(77, sim_handlers[0].data);
	check(zc_delai == 0, "échéance passée : tour tout de suite (%lu)", zc_delai);
	retrait();
}

/* refus : mode inconnu, mode de la puce ni 4 ni 5 */
static void sc_refus(void)
{
	depart("refus-mode : paramètre mode=on", true, "on");
	check(sonde() == -EINVAL, "mode=on refusé (-EINVAL)");
	check(sim_nwrites == 0, "aucune écriture");

	depart("refus-puce : CNFG_00 en mode 0 (tout coupé)", true, "reel");
	sim_set_part(0x69, C00, 0x00, 0x0f);
	check(sonde() == -EBUSY, "mode 0 trouvé : sonde refusée (-EBUSY)");
	check(sim_nwrites == 0, "aucune écriture");
}

int main(int argc, char **argv)
{
	const char *s = argc > 1 ? argv[1] : "";

	setvbuf(stdout, NULL, _IONBF, 0);
	if (!strcmp(s, "dry-cable"))
		sc_dry(true);
	else if (!strcmp(s, "dry-sans-cable"))
		sc_dry(false);
	else if (!strcmp(s, "reel-cable"))
		sc_reel_cable();
	else if (!strcmp(s, "reel-veille"))
		sc_reel_veille();
	else if (!strcmp(s, "reel-sans-cable"))
		sc_reel_sans();
	else if (!strcmp(s, "refus"))
		sc_refus();
	else if (!strcmp(s, "regles"))
		sc_regles();
	else if (!strcmp(s, "dry-regles"))
		sc_dry_regles();
	else if (!strcmp(s, "sysovlo"))
		sc_sysovlo();
	else if (!strcmp(s, "irq"))
		sc_irq();
	else if (!strcmp(s, "otg"))
		sc_otg();
	else if (!strcmp(s, "revue11"))
		sc_revue11();
	else {
		fprintf(stderr, "scénario inconnu : %s\n", s);
		return 2;
	}
	printf("\nBILAN %s : %d ok, %d KO\n", s, nok, nko);
	return nko ? 1 : 0;
}

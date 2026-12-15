// SPDX-License-Identifier: GPL-2.0
/*
 * sim-prise : banc de NOTRE pilote de la prise USB-C de la MAX77705
 * (kernel/beyond1lte/prise/max77705-prise-b1lte.c), compilé avec le faux
 * noyau (kfake.h, kfake-chargeur.h, kfake-prise.h). 0.6, ligne 3,
 * docs/versions/06-charge.md, section 11. Écrit pour ztOS beyond1lte,
 * 2026-12-12 ; seconde version (écritures simulées) le même jour.
 *
 *   sim-prise SCÉNARIO
 *     releve-cable, releve-sans-cable, sources     (dry : rien d'écrit)
 *     dry-demandes                                 (dry : 9 V demandé, rien d'écrit)
 *     reel-pd, reel-afc, reel-refus, sans-reponse  (reel : faux CCIC)
 *     refus                                        (mode inconnu)
 *
 * Partout : écritures seulement dans la boîte aux lettres (0x21 à 0x41) ;
 * aucune lecture de 0x03 à 0x05 ; 0x02 (UIC_INT) lu seulement autour d'une
 * commande envoyée (donc jamais en dry).
 *
 * Le faux CCIC (ccic_ecrit, appelé à chaque écriture) : à l'écriture de 0x41,
 * il lit l'opcode à 0x21 et les données après, pose l'écho et la réponse à
 * 0x51, et le bit 7 d'UIC_INT (effacé par la lecture, comme la puce).
 *
 * 0.6, lot L6 (2026-12-14, shell 13) : interruption (le fil, joué par le
 * banc, ou par l'attente d'une commande quand APCmdRes est levé), resets du
 * CCIC, faux chargeur du noyau (sa ligne notée, sa santé réglée), fausse
 * zone de la batterie, temps (jiffies) ; scénarios irq, rapide, rapide-dry,
 * pd-rapide, repli, sans-chargeur.
 */
#include <stdarg.h>
#include "releve-25.h"

extern char **zc_sim_param_mode;	/* module_param du pilote (kfake-chargeur.h) */
extern bool *zc_sim_param_rapide;
extern bool *zc_sim_param_dp;
extern bool *zc_sim_param_hote;
int zb1lte_dp_port_register_notifier(struct notifier_block *nb);
void zb1lte_dp_port_unregister_notifier(struct notifier_block *nb);

static int nko, nok;
static void check(bool ok, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
static void check(bool ok, const char *fmt, ...)
{
	va_list ap;

	printf("  %s  ", ok ? "ok" : "KO");
	va_start(ap, fmt);
	vprintf(fmt, ap);
	va_end(ap);
	printf("\n");
	if (ok)
		nok++;
	else
		nko++;
}

/* ---------- travail différé, tour par tour (kfake-chargeur.h) ---------- */
/* Les travaux du pilote, dans l'ordre où il les pose : 0 le tour, 1 la fin
 * des 3 h de haute tension, 2 la reprise après la minute tenue sûre */
static struct delayed_work *travaux[4];
static bool en_attente[4];
static int ntravaux;
static int num(struct delayed_work *w)
{
	for (int i = 0; i < ntravaux; i++)
		if (travaux[i] == w)
			return i;
	return -1;
}
bool zc_sim_schedule(struct delayed_work *w, unsigned long delay)
{
	int i = num(w);

	(void)delay;
	if (i >= 0)
		en_attente[i] = true;
	return true;
}
bool zc_sim_cancel(struct delayed_work *w)
{
	int i = num(w);

	if (i >= 0)
		en_attente[i] = false;
	return true;
}
static void annule(void *w)
{
	zc_sim_cancel(w);
}
int zp_sim_autocancel(struct device *d, struct delayed_work *w, void (*f)(struct work_struct *))
{
	w->work.func = f;
	if (ntravaux < 4)
		travaux[ntravaux++] = w;
	return devm_add_action_or_reset(d, annule, w);
}
static void travail(int i, const char *phase)
{
	if (i >= ntravaux || !en_attente[i]) {
		check(false, "%s : travail %d non planifié", phase, i);
		return;
	}
	en_attente[i] = false;
	sim_phase = phase;
	travaux[i]->work.func(&travaux[i]->work);
}
static void tour(const char *phase)
{
	travail(0, phase);
}
static bool attente_tour(void)
{
	return ntravaux && en_attente[0];
}

/* ---------- rôle hôte : l'OTG du chargeur, le commutateur de rôle ---------- */
static int otg_n, otg_on, otg_off, otg_occupe;	/* otg_occupe : nombre de -EBUSY à rendre */
static bool otg_etat;
static int faux_otg(bool on)
{
	otg_n++;
	if (on && otg_occupe) {
		if (otg_occupe > 0)
			otg_occupe--;
		return -EBUSY;
	}
	if (on)
		otg_on++;
	else
		otg_off++;
	otg_etat = on;
	return 0;
}
int (*sim_max77705_chargeur_b1lte_otg)(bool on) = faux_otg;
struct usb_role_switch { int x; };
static struct usb_role_switch commutateur;
static bool role_la;
static int role_etat, role_n;
struct usb_role_switch *usb_role_switch_get(struct device *dv) { (void)dv; return role_la ? &commutateur : NULL; }
int usb_role_switch_set_role(struct usb_role_switch *sw, enum usb_role ro) { (void)sw; role_etat = ro; role_n++; return 0; }
void usb_role_switch_put(struct usb_role_switch *sw) { (void)sw; }

/* ---------- temps, chargeur du noyau, zone de la batterie ---------- */
unsigned long jiffies = 1000;
static struct power_supply_desc chg_desc = { .name = "max77705-charger" };
static struct power_supply chg = { .desc = &chg_desc };
static bool chg_la;
static int chg_sante, chg_nset;
static char chg_journal[1024];
static struct notifier_block *notif;
struct thermal_zone_device { int dixiemes; };
static struct thermal_zone_device zbat;
static bool zbat_la;

struct power_supply *power_supply_get_by_name(const char *name)
{
	return chg_la && !strcmp(name, "max77705-charger") ? &chg : NULL;
}
void power_supply_put(struct power_supply *ps) { (void)ps; }
int power_supply_get_property(struct power_supply *ps, enum power_supply_property pp,
			      union power_supply_propval *v)
{
	if (ps != &chg || pp != POWER_SUPPLY_PROP_HEALTH)
		return -EINVAL;
	v->intval = chg_sante;
	return 0;
}
int power_supply_set_property(struct power_supply *ps, enum power_supply_property pp,
			      const union power_supply_propval *v)
{
	char l = pp == POWER_SUPPLY_PROP_VOLTAGE_MAX ? 'V' : pp == POWER_SUPPLY_PROP_INPUT_CURRENT_LIMIT ? 'I' :
		 pp == POWER_SUPPLY_PROP_CONSTANT_CHARGE_CURRENT ? 'C' : '?';
	size_t n = strlen(chg_journal);

	if (ps != &chg)
		return -EINVAL;
	chg_nset++;
	snprintf(chg_journal + n, sizeof(chg_journal) - n, "%c%d ", l, v->intval / 1000);
	return l == '?' ? -EINVAL : 0;
}
int power_supply_reg_notifier(struct notifier_block *nb) { notif = nb; return 0; }
void power_supply_unreg_notifier(struct notifier_block *nb) { if (notif == nb) notif = NULL; }
struct thermal_zone_device *thermal_zone_get_zone_by_name(const char *name)
{
	return zbat_la && !strcmp(name, "sonde-bat-thermal") ? &zbat : ERR_PTR(-ENODEV);
}
int thermal_zone_get_temp(struct thermal_zone_device *tz, int *t)
{
	*t = tz->dixiemes * 100;
	return 0;
}

/* le fil de l'interruption USBC (s'il est demandé) */
static void fil(const char *phase)
{
	sim_phase = phase;
	if (sim_nhandlers)
		sim_handlers[0].fn(sim_handlers[0].virq, sim_handlers[0].data);
}
/* attente d'une commande : la puce lève la ligne avec APCmdRes ; le fil
 * passe alors (et termine l'attente) */
unsigned long wait_for_completion_timeout(struct completion *c, unsigned long t)
{
	(void)t;
	if (!c->fait && (sim_get(0x25, 0x02) & 0x80))
		fil("réponse de la commande");
	return c->fait;
}

/* ---------- faux CCIC ---------- */
#define PDO_FIXE(mv, ma) ((u32)(((mv) / 50) << 10 | ((ma) / 10)))
#define PDO_PPS 0xc8dc213cu	/* type 3 (APDO) : jamais demandé */

static struct {
	bool muet;		/* ne répond jamais (sans-reponse) */
	bool renegocie;		/* après une demande acceptée : PSRDY retombe */
	u32 pdo[7];
	unsigned int npdo, sel;
	u8 req_res;		/* résultat de SRCCAP_REQUEST */
	u8 vdm[0x12][30];	/* réponses VDM du partenaire, par sélecteur (lot M5) */
	u32 vdm_req[8];		/* en-têtes des SET_VDM_REQ reçues */
	int nvdm_req;
	u8 afc_res, afc_vbadc;	/* réponse AFC */
	int ncmd;
	u8 ops[32];
} cc;

static void ccic_ecrit(unsigned short addr, unsigned int reg, unsigned int val)
{
	u8 op, rep[29] = { 0 };
	unsigned int n = 0, i;

	(void)val;
	if (addr != 0x25 || reg != 0x41)
		return;
	op = sim_get(0x25, 0x21);
	if (cc.ncmd < 32)
		cc.ops[cc.ncmd] = op;
	cc.ncmd++;
	if (cc.muet)
		return;
	switch (op) {
	case 0x57:		/* FW_AUTOIBUS : rien à rendre */
	case 0x54:		/* FACTORY_TEST, SET_ALTMODE, CTRL1_W (rôle hôte) : de même */
	case 0x55:
	case 0x06:
		break;
	case 0x30:		/* CURRENT_SRCCAP */
		rep[0] = cc.sel << 3 | cc.npdo;
		for (i = 0; i < cc.npdo; i++) {
			rep[1 + 4 * i] = cc.pdo[i];
			rep[2 + 4 * i] = cc.pdo[i] >> 8;
			rep[3 + 4 * i] = cc.pdo[i] >> 16;
			rep[4 + 4 * i] = cc.pdo[i] >> 24;
		}
		n = 1 + 4 * cc.npdo;
		break;
	case 0x32:		/* SRCCAP_REQUEST [n] : nouveau contrat si accepté */
		rep[0] = cc.req_res;
		n = 1;
		if (!cc.req_res)
			cc.sel = sim_get(0x25, 0x22);
		if (!cc.req_res && cc.renegocie)
			sim_set(0x25, 0x0d, sim_get(0x25, 0x0d) & ~0x10);
		break;
	case 0x48:		/* SET_VDM_REQ : l'en-tête noté, 8 octets rendus */
		if (cc.nvdm_req < 8)
			cc.vdm_req[cc.nvdm_req] = sim_get(0x25, 0x23) | sim_get(0x25, 0x24) << 8 |
						  sim_get(0x25, 0x25) << 16 | (u32)sim_get(0x25, 0x26) << 24;
		cc.nvdm_req++;
		n = 8;
		break;
	case 0x4b:		/* GET_VDM_RESP [sélecteur] */
		i = sim_get(0x25, 0x22);
		if (i < 0x12)
			memcpy(rep, cc.vdm[i], 29);
		rep[0] = i;
		n = 29;
		break;
	case 0x21:		/* AFC [0x46 | 0x08] */
		rep[0] = cc.afc_res;
		rep[1] = cc.afc_vbadc;
		n = 2;
		if (!cc.afc_res)
			sim_set(0x25, 0x06, (sim_get(0x25, 0x22) == 0x46 ? 0x60 : 0x20));
		break;
	default:
		return;		/* opcode inconnu : pas de réponse */
	}
	sim_set(0x25, 0x51, op);
	for (i = 0; i < 29; i++)
		sim_set(0x25, 0x52 + i, i < n ? rep[i] : 0);
	sim_set(0x25, 0x02, sim_get(0x25, 0x02) | 0x80);
}

static struct device_node n_p;
static struct i2c_client c_p;
static struct power_supply *psy;
static bool avec_irq;

static void depart(const char *titre, const char *m)
{
	printf("\n=========== %s ===========\n", titre);
	sim_kernel_reset();
	sim_chip_reset();
	sim_set(0x25, 0x00, 0x1a);
	sim_set(0x25, 0x01, 0x1a);
	sim_set(0x25, 0x09, 0x10);
	for (unsigned int r = 0x02; r <= 0x07; r++)
		sim_set(0x25, r, 0x00);
	for (unsigned int r = 0x0a; r <= 0x11; r++)
		sim_set(0x25, r, 0x00);
	sim_set(0x25, 0x08, 0x00);
	for (unsigned int r = 0x51; r <= 0x71; r++)
		sim_set(0x25, r, 0x00);
	for (unsigned int r = 0x02; r <= 0x05; r++)
		sim_rc[sim_idx(0x25)][r] = 0xff;	/* registres d'interruption : effacés par la lecture */
	sim_write_hook = ccic_ecrit;
	memset(&cc, 0, sizeof(cc));
	ntravaux = 0;
	memset(en_attente, 0, sizeof(en_attente));
	psy = NULL;
	avec_irq = false;
	jiffies = 1000;
	chg_la = true;
	chg_sante = POWER_SUPPLY_HEALTH_GOOD;
	chg_nset = 0;
	chg_journal[0] = 0;
	notif = NULL;
	zbat_la = true;
	zbat.dixiemes = 250;
	*zc_sim_param_rapide = false;
	*zc_sim_param_dp = false;
	*zc_sim_param_hote = false;
	otg_n = otg_on = otg_off = otg_occupe = 0;
	otg_etat = false;
	role_la = true;
	role_etat = -1;
	role_n = 0;
	*zc_sim_param_mode = (char *)m;
	n_p = (struct device_node){ .name = "typec@25", .compatible = "ztos,max77705-prise-b1lte" };
	memset(&c_p, 0, sizeof(c_p));
	c_p.addr = 0x25;
	c_p.dev.of_node = &n_p;
}

static int sonde(void)
{
	int r;

	sim_phase = "sonde";
	r = sim_i2c_probe_node(&c_p, NULL);
	if (!r && sim_npsys)
		psy = sim_psys[sim_npsys - 1];
	return r;
}

static int lire(enum power_supply_property p)
{
	union power_supply_propval v = { 0 };

	if (psy->desc->get_property(psy, p, &v))
		return -1;
	return v.intval;
}

static int viser(int uv, const char *phase)
{
	union power_supply_propval v = { .intval = uv };

	sim_phase = phase;
	return psy->desc->set_property(psy, POWER_SUPPLY_PROP_VOLTAGE_MAX, &v);
}

static void retrait(void)
{
	for (int i = sim_nactions - 1; i >= 0; i--)
		sim_actions[i].fn(sim_actions[i].data);
}

/* écritures : seulement 0x21 à 0x41 ; jamais 0x03-0x05 lus ; 0x02 lu
 * seulement si une commande est partie */
static void propre(const char *quoi, bool dry)
{
	int r3 = 0, i = sim_idx(0x25);

	for (int k = 0; k < sim_nwrites; k++)
		if (sim_writes[k].addr != 0x25 ||
		    !((sim_writes[k].reg >= 0x21 && sim_writes[k].reg <= 0x41) ||
		      (avec_irq && sim_writes[k].reg >= 0x0e && sim_writes[k].reg <= 0x11))) {
			check(false, "%s : écriture hors de la boîte aux lettres%s (0x%02x:0x%02x)", quoi,
			      avec_irq ? " et des masques" : "", sim_writes[k].addr, sim_writes[k].reg);
			return;
		}
	for (unsigned int r = 0x03; r <= 0x05; r++)
		r3 += sim_reads[i][r];
	if (!avec_irq)
		check(r3 == 0, "%s : aucune lecture de 0x03-0x05 (%d)", quoi, r3);
	if (dry) {
		check(sim_nwrites == 0 && chg_nset == 0, "%s : dry, AUCUNE écriture, rien donné au chargeur (%d, %d)",
		      quoi, sim_nwrites, chg_nset);
		check(sim_reads[i][0x02] == 0 && cc.ncmd == 0, "%s : dry, UIC_INT jamais lu, aucune commande (%d, %d)",
		      quoi, sim_reads[i][0x02], cc.ncmd);
	} else {
		check(true, "%s : écritures seulement dans 0x21-0x41 (%d)", quoi, sim_nwrites);
	}
	for (unsigned int r = 0x12; r <= 0xff; r++)
		if (sim_reads[i][r] && (r < 0x51 || r > 0x71)) {
			check(false, "%s : lecture hors des registres permis (0x%02x)", quoi, r);
			return;
		}
	check(true, "%s : lectures seulement dans 0x00-0x02, 0x06-0x11, 0x51-0x71", quoi);
}

static void regs(unsigned int cc0, unsigned int bc, unsigned int pd1)
{
	sim_set(0x25, 0x0a, cc0);
	sim_set(0x25, 0x08, bc);
	sim_set(0x25, 0x0d, pd1);
}

static void attendu(const char *nom, int online, int type, int in_ma, int chg_ma)
{
	tour(nom);
	check(lire(POWER_SUPPLY_PROP_ONLINE) == online && lire(POWER_SUPPLY_PROP_USB_TYPE) == type &&
	      lire(POWER_SUPPLY_PROP_CURRENT_MAX) == in_ma * 1000 &&
	      lire(POWER_SUPPLY_PROP_CONSTANT_CHARGE_CURRENT_MAX) == chg_ma * 1000,
	      "%s : online %d, type %d, entrée %d mA, charge %d mA (lu : %d, %d, %d, %d)", nom, online, type, in_ma, chg_ma,
	      lire(POWER_SUPPLY_PROP_ONLINE), lire(POWER_SUPPLY_PROP_USB_TYPE),
	      lire(POWER_SUPPLY_PROP_CURRENT_MAX), lire(POWER_SUPPLY_PROP_CONSTANT_CHARGE_CURRENT_MAX));
}

static void ecrits(const char *quoi, const unsigned int (*att)[2], int n)
{
	bool ok = sim_nwrites == n;

	for (int k = 0; ok && k < n; k++)
		ok = sim_writes[k].reg == att[k][0] && sim_writes[k].val == att[k][1];
	check(ok, "%s : %d écritures exactes (%d)", quoi, n, sim_nwrites);
	if (!ok)
		for (int k = 0; k < sim_nwrites; k++)
			printf("      0x%02x <- 0x%02x\n", sim_writes[k].reg, sim_writes[k].val);
}

/* le relevé du 2026-12-12 (sim.c), câble branché et sans câble */
static void sc_releve(bool cable)
{
	depart(cable ? "releve-cable : relevé de 0x25 avec câble (2026-12-12)"
		     : "releve-sans-cable : relevé de 0x25 sans câble", "dry");
	if (cable)
		for (unsigned int i = 0; i < ARRAY_SIZE(r25_cable); i++)
			sim_set(0x25, r25_cable[i].reg, r25_cable[i].val);
	else
		for (unsigned int i = 0; i < ARRAY_SIZE(r25_sans); i++)
			sim_set(0x25, r25_sans[i].reg, r25_sans[i].val);
	check(sonde() == 0, "sonde acceptée");
	if (!psy)
		return;
	check(!strcmp(psy->desc->name, "max77705-prise"), "alimentation « max77705-prise » inscrite");
	check(lire(POWER_SUPPLY_PROP_ONLINE) == -1, "avant le premier tour : rien à publier (-EAGAIN)");
	if (cable)
		/* CC_STATUS0 0x51 : CC1, Rp défaut, puits ; BC_STATUS 0x82 : CDP ;
		 * PD_STATUS1 0x47 : pas de contrat (PSRDY 0) */
		attendu("relevé avec câble : CDP (port de PC), Rp défaut", 1, POWER_SUPPLY_USB_TYPE_CDP, 1500, 1500);
	else
		attendu("relevé sans câble : rien", 0, POWER_SUPPLY_USB_TYPE_UNKNOWN, 0, 0);
	for (int i = 0; i < 10; i++)
		tour("10 tours");
	retrait();
	check(!attente_tour(), "retrait : plus de tour planifié");
	propre(cable ? "releve-cable" : "releve-sans-cable", true);
}

/* chaque source, contre la règle de Samsung (sec_battery.c:7460-7505) */
static void sc_sources(void)
{
	depart("sources : la règle de Samsung, source par source (dry)", "dry");
	check(sonde() == 0, "sonde acceptée");
	if (!psy)
		return;
	/* CC_STATUS0 : CCPinStat 7:6, CCIStat 5:4, CCStat 2:0 ; BC_STATUS : ChgTyp 1:0 */
	regs(0x00, 0x00, 0x00);
	attendu("rien de branché", 0, POWER_SUPPLY_USB_TYPE_UNKNOWN, 0, 0);
	regs(0x51, 0x81, 0x00);
	attendu("SDP, Rp défaut : câble USB (4), group_12", 1, POWER_SUPPLY_USB_TYPE_SDP, 475, 550);
	regs(0x51, 0x82, 0x00);
	attendu("CDP, Rp défaut : group_3", 1, POWER_SUPPLY_USB_TYPE_CDP, 1500, 1500);
	regs(0x51, 0x83, 0x00);
	attendu("DCP, Rp défaut : TA (3), défaut 1 800 / 2 100", 1, POWER_SUPPLY_USB_TYPE_DCP, 1800, 2100);
	regs(0x71, 0x83, 0x00);
	attendu("DCP, Rp 3 A : rp_current_rp3, max_charging_current", 1, POWER_SUPPLY_USB_TYPE_DCP, 3000, 2350);
	regs(0xa1, 0x83, 0x00);
	attendu("DCP, Rp 1,5 A (CC2) : rp_current_rp2", 1, POWER_SUPPLY_USB_TYPE_DCP, 1500, 1500);
	regs(0x61, 0x81, 0x00);
	attendu("SDP, Rp 1,5 A : rp_current_rp2", 1, POWER_SUPPLY_USB_TYPE_SDP, 1500, 1500);
	regs(0x51, 0x00, 0x00);
	attendu("Type-C sans BC1.2, Rp défaut : valeur du câble USB", 1, POWER_SUPPLY_USB_TYPE_C, 475, 550);
	regs(0x71, 0x00, 0x00);
	attendu("Type-C sans BC1.2, Rp 3 A", 1, POWER_SUPPLY_USB_TYPE_C, 3000, 2350);
	regs(0x71, 0x83, 0x10);
	attendu("contrat PD (PSRDY), Rp 3 A, dry : offres non lues (SIMULE), courant de Rp",
		1, POWER_SUPPLY_USB_TYPE_PD, 3000, 2350);
	tour("contrat PD, tour suivant (pas de seconde commande)");
	tour("contrat PD, encore un tour");
	regs(0x02, 0x00, 0x00);
	attendu("nous sommes la source (OTG), rien en BC : rien à publier", 0, POWER_SUPPLY_USB_TYPE_UNKNOWN, 0, 0);
	regs(0x00, 0x00, 0x00);
	attendu("débranché", 0, POWER_SUPPLY_USB_TYPE_UNKNOWN, 0, 0);
	check(lire(POWER_SUPPLY_PROP_VOLTAGE_MAX) == 0, "débranché : voltage_max 0");
	regs(0x51, 0x83, 0x00);
	tour("rebranché");
	check(lire(POWER_SUPPLY_PROP_VOLTAGE_MAX) == 5000000, "branché : voltage_max 5 V");
	retrait();
	propre("sources", true);
}

/* voltage_now : VBADC (codes cités seulement) */
static void sc_vbadc(void)
{
	static const struct { u8 s1; int uv; } t[] = {
		{ 0x20, 5000000 }, { 0x50, 8000000 }, { 0x60, 9000000 }, { 0x70, 10000000 },
		{ 0x00, -1 }, { 0x30, -1 }, { 0x80, -1 },
	};

	for (unsigned int i = 0; i < ARRAY_SIZE(t); i++) {
		sim_set(0x25, 0x06, t[i].s1);
		tour("vbadc");
		check(lire(POWER_SUPPLY_PROP_VOLTAGE_NOW) == t[i].uv, "USBC_STATUS1 0x%02x : voltage_now %d (lu %d)",
		      t[i].s1, t[i].uv, lire(POWER_SUPPLY_PROP_VOLTAGE_NOW));
	}
}

/* dry : chaque demande est journalisée SIMULE, rien n'est écrit, la tension
 * publiée reste 5 V */
static void sc_dry_demandes(void)
{
	depart("dry-demandes : 9 V demandé en dry (AFC, puis PD)", "dry");
	check(sonde() == 0, "sonde acceptée");
	if (!psy)
		return;
	regs(0x51, 0x83, 0x00);
	attendu("DCP sans PD", 1, POWER_SUPPLY_USB_TYPE_DCP, 1800, 2100);
	check(viser(9000000, "AFC 9 V (dry)") == 0, "voltage_max <- 9 V accepté (SIMULE)");
	check(lire(POWER_SUPPLY_PROP_VOLTAGE_MAX) == 5000000 && lire(POWER_SUPPLY_PROP_CURRENT_MAX) == 1800000,
	      "dry : toujours 5 V, 1 800 mA (rien d'obtenu)");
	sc_vbadc();
	retrait();
	propre("dry-demandes", true);
}

/* reel, contrat PD : offres, demande jusqu'à 9 V et 15 W, jamais 12 V ni PPS */
static void sc_reel_pd(void)
{
	static const unsigned int sonde_w[][2] = { { 0x21, 0x57 }, { 0x22, 0x01 }, { 0x41, 0x00 } };
	static const unsigned int req_w[][2] = { { 0x21, 0x32 }, { 0x22, 0x02 }, { 0x41, 0x00 } };
	static const unsigned int srccap_w[][2] = { { 0x21, 0x30 }, { 0x41, 0x00 } };
	int n0;

	depart("reel-pd : chargeur PD 5 V 3 A, 9 V 2 A, 12 V 1,5 A, PPS", "reel");
	cc.pdo[0] = PDO_FIXE(5000, 3000);
	cc.pdo[1] = PDO_FIXE(9000, 2000);
	cc.pdo[2] = PDO_FIXE(12000, 1500);
	cc.pdo[3] = PDO_PPS;
	cc.npdo = 4;
	cc.sel = 1;
	check(sonde() == 0, "sonde acceptée");
	if (!psy)
		return;
	ecrits("sonde : FW_AUTOIBUS 0x57 [0x01] (courant d'entrée au noyau seul)", sonde_w, 3);
	regs(0x71, 0x00, 0x10);
	sim_nwrites = 0;
	attendu("contrat PD 5 V : offre 1, 15 W, 3 A", 1, POWER_SUPPLY_USB_TYPE_PD, 3000, 2350);
	ecrits("contrat : CURRENT_SRCCAP 0x30 []", srccap_w, 2);
	tour("contrat, tour suivant");
	check(sim_nwrites == 2, "offres lues une fois par contrat");
	check(viser(12000000, "12 V") == -EINVAL, "voltage_max <- 12 V refusé (-EINVAL), rien d'écrit");
	sim_nwrites = 0;
	check(viser(9000000, "PD 9 V") == 0, "voltage_max <- 9 V accepté");
	/* la demande, puis le nouveau contrat relu tout de suite (0x30) */
	n0 = sim_nwrites;
	sim_nwrites = 3;
	ecrits("demande : SRCCAP_REQUEST 0x32 [2] (9 V 2 A : 15 W, la plus haute tension à égalité)", req_w, 3);
	sim_nwrites = n0;
	check(n0 == 5 && sim_writes[3].reg == 0x21 && sim_writes[3].val == 0x30, "puis CURRENT_SRCCAP relu (%d)", n0);
	attendu("nouveau contrat 9 V : 15 000 / 9 000 = 1 666 mA", 1, POWER_SUPPLY_USB_TYPE_PD, 1666, 2350);
	check(lire(POWER_SUPPLY_PROP_VOLTAGE_MAX) == 9000000, "voltage_max 9 V");
	check(cc.ncmd == 4 && cc.ops[0] == 0x57 && cc.ops[1] == 0x30 && cc.ops[2] == 0x32 && cc.ops[3] == 0x30,
	      "commandes : 0x57, 0x30, 0x32, 0x30 (%d)", cc.ncmd);
	check(viser(5000000, "PD 5 V") == 0 && cc.ops[4] == 0x32 && sim_get(0x25, 0x22) == 0x01,
	      "retour à 5 V : SRCCAP_REQUEST [1]");
	regs(0x00, 0x00, 0x00);
	attendu("débranché", 0, POWER_SUPPLY_USB_TYPE_UNKNOWN, 0, 0);
	/* source sans offre acceptable : PPS seul */
	cc.pdo[0] = PDO_PPS;
	cc.npdo = 1;
	cc.sel = 1;
	regs(0x71, 0x00, 0x10);
	attendu("contrat sur une offre PPS : type PD, courant de Rp (offre non fixe)", 1, POWER_SUPPLY_USB_TYPE_PD, 3000, 2350);
	n0 = cc.ncmd;
	check(viser(9000000, "PPS seul") == -ENOENT && cc.ncmd == n0, "9 V sans offre fixe : -ENOENT, aucune demande");
	retrait();
	for (int k = 0; k < cc.ncmd && k < 32; k++)
		if (cc.ops[k] != 0x57 && cc.ops[k] != 0x30 && cc.ops[k] != 0x32) {
			check(false, "opcode inattendu 0x%02x", cc.ops[k]);
			break;
		}
	for (int k = 0; k < sim_nwrites; k++)
		if (sim_writes[k].reg == 0x22 && sim_writes[k].val == 0x03) {
			check(false, "offre 3 (12 V) demandée");
			break;
		}
	propre("reel-pd", false);
}

/* reel, AFC (EP-TA200) */
static void sc_reel_afc(void)
{
	static const unsigned int afc9[][2] = { { 0x21, 0x21 }, { 0x22, 0x46 }, { 0x41, 0x00 } };
	static const unsigned int afc5[][2] = { { 0x21, 0x21 }, { 0x22, 0x08 }, { 0x41, 0x00 } };

	depart("reel-afc : chargeur Samsung AFC (DCP, sans PD)", "reel");
	check(sonde() == 0, "sonde acceptée");
	if (!psy)
		return;
	regs(0x51, 0x83, 0x00);
	sim_set(0x25, 0x06, 0x20);
	attendu("DCP, 5 V", 1, POWER_SUPPLY_USB_TYPE_DCP, 1800, 2100);
	check(lire(POWER_SUPPLY_PROP_VOLTAGE_NOW) == 5000000, "voltage_now 5 V (VBADC 2)");
	sim_nwrites = 0;
	cc.afc_vbadc = 6;
	check(viser(9000000, "AFC 9 V") == 0, "voltage_max <- 9 V : résultat 0, VBADC 6");
	ecrits("AFC 0x21 [0x46]", afc9, 3);
	check(lire(POWER_SUPPLY_PROP_CURRENT_MAX) == 1650000 && lire(POWER_SUPPLY_PROP_CONSTANT_CHARGE_CURRENT_MAX) == 2350000,
	      "9 V : 1 650 / 2 350 mA (current_group_4)");
	check(lire(POWER_SUPPLY_PROP_VOLTAGE_MAX) == 9000000 && lire(POWER_SUPPLY_PROP_VOLTAGE_NOW) == 9000000,
	      "voltage_max et voltage_now 9 V");
	tour("9 V, tour suivant");
	check(lire(POWER_SUPPLY_PROP_CURRENT_MAX) == 1650000, "9 V gardé au tour suivant");
	sim_nwrites = 0;
	check(viser(5000000, "AFC 5 V") == 0, "voltage_max <- 5 V");
	ecrits("AFC 0x21 [0x08]", afc5, 3);
	check(lire(POWER_SUPPLY_PROP_CURRENT_MAX) == 1800000 && lire(POWER_SUPPLY_PROP_VOLTAGE_MAX) == 5000000,
	      "5 V : 1 800 / 2 100 mA");
	/* VBADC 0 dans la réponse : celui de USBC_STATUS1 (comme Samsung) */
	cc.afc_vbadc = 0;
	check(viser(9000000, "AFC 9 V, VBADC 0 dans la réponse") == 0 &&
	      lire(POWER_SUPPLY_PROP_VOLTAGE_MAX) == 9000000, "VBADC 0 dans la réponse : lu à 0x06 (6), 9 V");
	regs(0x00, 0x00, 0x00);
	sim_set(0x25, 0x06, 0x00);
	attendu("débranché : 9 V oublié", 0, POWER_SUPPLY_USB_TYPE_UNKNOWN, 0, 0);
	regs(0x51, 0x83, 0x00);
	sim_set(0x25, 0x06, 0x20);
	attendu("rebranché : 5 V, 1 800 / 2 100", 1, POWER_SUPPLY_USB_TYPE_DCP, 1800, 2100);
	retrait();
	propre("reel-afc", false);
}

/* reel : ce qui est refusé, et le chargeur qui dit non */
static void sc_reel_refus(void)
{
	int n0;

	depart("reel-refus : demandes refusées", "reel");
	check(sonde() == 0, "sonde acceptée");
	if (!psy)
		return;
	n0 = cc.ncmd;
	check(viser(9000000, "rien de branché") == -ENODEV && cc.ncmd == n0, "rien de branché : -ENODEV, aucune commande");
	regs(0x51, 0x81, 0x00);
	attendu("SDP", 1, POWER_SUPPLY_USB_TYPE_SDP, 475, 550);
	check(viser(9000000, "SDP 9 V") == -EOPNOTSUPP && cc.ncmd == n0, "port de PC : 9 V refusé, aucune commande");
	regs(0x51, 0x82, 0x00);
	tour("CDP");
	check(viser(9000000, "CDP 9 V") == -EOPNOTSUPP && cc.ncmd == n0, "CDP : 9 V refusé, aucune commande");
	check(viser(7000000, "7 V") == -EINVAL && viser(0, "0 V") == -EINVAL, "7 V et 0 V : -EINVAL");
	regs(0x51, 0x83, 0x00);
	tour("DCP");
	cc.afc_res = 2;
	cc.afc_vbadc = 2;
	check(viser(9000000, "AFC refusé par le chargeur") == -EIO, "chargeur sans AFC (résultat 2) : -EIO");
	check(lire(POWER_SUPPLY_PROP_VOLTAGE_MAX) == 5000000 && lire(POWER_SUPPLY_PROP_CURRENT_MAX) == 1800000,
	      "reste à 5 V, 1 800 mA");
	cc.afc_res = 0;
	cc.afc_vbadc = 8;
	check(viser(9000000, "AFC, VBADC 8 (trop haut)") == -EIO && lire(POWER_SUPPLY_PROP_VOLTAGE_MAX) == 5000000,
	      "VBADC 8 (10,5 V et plus) : pas reconnu comme 9 V, -EIO");
	{
		union power_supply_propval v = { .intval = 3000000 };

		check(psy->desc->set_property(psy, POWER_SUPPLY_PROP_CURRENT_MAX, &v) == -EINVAL &&
		      !psy->desc->property_is_writeable(psy, POWER_SUPPLY_PROP_CURRENT_MAX) &&
		      psy->desc->property_is_writeable(psy, POWER_SUPPLY_PROP_VOLTAGE_MAX),
		      "seul voltage_max est écrivable");
	}
	retrait();
	propre("reel-refus", false);
}

/* reel, le CCIC ne répond pas : -ETIMEDOUT, rien d'autre */
static void sc_sans_reponse(void)
{
	depart("sans-reponse : CCIC muet", "reel");
	cc.muet = true;
	check(sonde() == -ETIMEDOUT, "sonde : FW_AUTOIBUS sans réponse, refusée (-ETIMEDOUT)");
	check(psy == NULL, "rien d'inscrit");
	propre("sans-reponse", false);
}

/* ---------- 0.6, lot L6 ---------- */
static bool fin_journal(const char *attendu)
{
	size_t a = strlen(attendu), n = strlen(chg_journal);

	return n >= a && !strcmp(chg_journal + n - a, attendu);
}

/* « interrupts = <3> » dans le nœud : la source USBC du cœur */
static void avec_interruption(void)
{
	n_p.props[0] = (struct sim_prop){ .name = "interrupts", .n = 1, .v = { 3 } };
	n_p.nprops = 1;
	avec_irq = true;
}

static void reset_ccic(const char *phase)
{
	sim_set(0x25, 0x07, 0x05);	/* SYSMsg BOOT_POR */
	sim_set(0x25, 0x02, 0x40);
	fil(phase);
	tour(phase);
}

static void sc_irq(void)
{
	static const unsigned int init_w[][2] = {
		{ 0x0e, 0x04 }, { 0x0f, 0x20 }, { 0x10, 0x00 }, { 0x11, 0xf0 },
		{ 0x21, 0x57 }, { 0x22, 0x01 }, { 0x41, 0x00 },
	};
	int i = sim_idx(0x25), r2;

	depart("irq : reel, interruption USBC (source 3 du cœur)", "reel");
	avec_interruption();
	check(sonde() == 0, "sonde acceptée");
	if (!psy)
		return;
	ecrits("sonde : masques 0x04 0x20 0x00 0xf0 (B0), puis FW_AUTOIBUS", init_w, 7);
	check(sim_nhandlers == 1 && !strcmp(sim_handlers[0].name, "max77705-prise"),
	      "interruption demandée APRÈS les masques et FW_AUTOIBUS (« max77705-prise »)");
	check(sim_reads[i][0x03] == 0, "sonde : 0x03-0x05 pas lus");
	tour("premier tour");
	check(!attente_tour(), "avec l'interruption : pas de tour toutes les 2 s");
	regs(0x51, 0x83, 0x00);
	sim_set(0x25, 0x06, 0x20);
	sim_set(0x25, 0x03, 0x01);
	fil("branchement (CC_INT)");
	check(sim_reads[i][0x03] == 1 && sim_reads[i][0x05] == 1 && sim_get(0x25, 0x03) == 0,
	      "fil : 0x02 à 0x05 lus une fois, donc effacés");
	check(attente_tour(), "fil : un tour demandé tout de suite");
	attendu("tour du branchement : DCP", 1, POWER_SUPPLY_USB_TYPE_DCP, 1800, 2100);
	check(!strcmp(chg_journal, "V5000 I1800 C2100 "), "chargeur : la ligne du DCP (%s)", chg_journal);
	cc.afc_vbadc = 6;
	r2 = sim_reads[i][0x02];
	check(viser(9000000, "AFC 9 V, réponse par l'interruption") == 0 && lire(POWER_SUPPLY_PROP_VOLTAGE_MAX) == 9000000,
	      "AFC 9 V : la réponse arrive par le fil");
	check(sim_reads[i][0x02] - r2 == 1, "UIC_INT lu une fois, par le fil seul (pas d'interrogation : %d)", sim_reads[i][0x02] - r2);
	check(fin_journal("I500 V9000 I1650 C2350 "), "chargeur : 500 mA avant la demande, puis 1 650 / 2 350 à 9 V (%s)", chg_journal);
	check(en_attente[1], "les 3 h de haute tension comptent");
	sim_nwrites = 0;
	reset_ccic("reset du CCIC (SYSMsg BOOT_POR)");
	ecrits("reset : masques reposés, FW_AUTOIBUS renvoyé", init_w, 7);
	check(lire(POWER_SUPPLY_PROP_VOLTAGE_MAX) == 5000000 && !en_attente[1],
	      "reset : 9 V oublié (le micrologiciel a tout oublié), les 3 h annulées");
	sim_set(0x25, 0x0e, 0xff);
	sim_set(0x25, 0x03, 0x01);
	fil("masques changés");
	tour("masques changés");
	check(sim_get(0x25, 0x0e) == 0x04, "masques changés sans SYSMsg : vus, reposés");
	reset_ccic("reset 3");
	reset_ccic("reset 4");
	check(lire(POWER_SUPPLY_PROP_CURRENT_MAX) == 1800000, "quatre reprises dans la minute : la prise suit");
	reset_ccic("reset 5");
	check(lire(POWER_SUPPLY_PROP_CURRENT_MAX) == 500000 && en_attente[2],
	      "cinquième reset dans la minute : tenue sûre, entrée 500 mA (%d)", lire(POWER_SUPPLY_PROP_CURRENT_MAX));
	check(fin_journal("I500 "), "chargeur : 500 mA (%s)", chg_journal);
	check(viser(9000000, "9 V pendant la tenue sûre") == -EPERM, "tenue sûre : 9 V refusé (-EPERM)");
	jiffies += 60001;
	travail(2, "la minute passée");
	tour("après la reprise");
	check(lire(POWER_SUPPLY_PROP_CURRENT_MAX) == 1800000 && fin_journal("I1800 "), "la minute passée : réinitialisé, 1 800 mA");
	retrait();
	propre("irq", false);
}

static void sc_rapide(void)
{
	int n0;

	depart("rapide : reel, rapide=1, chargeur Samsung AFC", "reel");
	*zc_sim_param_rapide = true;
	check(sonde() == 0, "sonde acceptée");
	if (!psy)
		return;
	regs(0x51, 0x83, 0x00);
	sim_set(0x25, 0x06, 0x20);
	cc.afc_vbadc = 6;
	tour("branchement");
	check(!strcmp(chg_journal, "V5000 I1800 C2100 I500 V9000 I1650 C2350 "),
	      "montée dans l'ordre prouvé : 5 V 1 800, 500 mA, AFC, 9 V 1 650 / 2 350 (%s)", chg_journal);
	check(cc.ncmd == 2 && cc.ops[1] == 0x21 && sim_get(0x25, 0x22) == 0x46, "commandes : FW_AUTOIBUS, AFC [0x46]");
	check(lire(POWER_SUPPLY_PROP_CURRENT_MAX) == 1650000 && lire(POWER_SUPPLY_PROP_VOLTAGE_MAX) == 9000000, "9 V publié");
	check(en_attente[1], "les 3 h comptent");
	n0 = cc.ncmd;
	tour("9 V, tour suivant");
	check(cc.ncmd == n0, "pas de seconde montée");
	chg_sante = POWER_SUPPLY_HEALTH_HOT;
	tour("chargeur au plafond (health Hot)");
	check(cc.ops[cc.ncmd - 1] == 0x21 && sim_get(0x25, 0x22) == 0x08 && fin_journal("V5000 I1800 C2100 "),
	      "chargeur pas en bonne santé : AFC 5 V, ligne du DCP (%s)", chg_journal);
	check(!en_attente[1], "les 3 h annulées");
	chg_sante = POWER_SUPPLY_HEALTH_GOOD;
	n0 = cc.ncmd;
	tour("chargeur revenu");
	check(cc.ncmd == n0, "une montée par branchement : pas de nouvelle tentative");
	regs(0x00, 0x00, 0x00);
	sim_set(0x25, 0x06, 0x00);
	tour("débranché");
	regs(0x51, 0x83, 0x00);
	sim_set(0x25, 0x06, 0x20);
	tour("rebranché");
	check(lire(POWER_SUPPLY_PROP_VOLTAGE_MAX) == 9000000, "rebranché : nouvelle montée, 9 V");
	travail(1, "3 h de haute tension");
	check(lire(POWER_SUPPLY_PROP_VOLTAGE_MAX) == 5000000 && sim_get(0x25, 0x22) == 0x08, "3 h : retour à 5 V");
	regs(0x00, 0x00, 0x00);
	sim_set(0x25, 0x06, 0x00);
	tour("débranché");
	zbat.dixiemes = 380;
	regs(0x51, 0x83, 0x00);
	sim_set(0x25, 0x06, 0x20);
	n0 = cc.ncmd;
	tour("rebranché, batterie 38,0 °C");
	check(cc.ncmd == n0 && lire(POWER_SUPPLY_PROP_VOLTAGE_MAX) == 5000000, "batterie à 38,0 °C : pas de montée");
	regs(0x00, 0x00, 0x00);
	tour("débranché");
	zbat.dixiemes = 250;
	zbat_la = false;
	regs(0x51, 0x83, 0x00);
	tour("rebranché, sonde de la batterie absente");
	check(cc.ncmd == n0, "sonde de la batterie illisible : pas de montée");
	retrait();
	propre("rapide", false);
}

static void sc_rapide_dry(void)
{
	depart("rapide-dry : dry, rapide=1, chargeur AFC : tout simulé", "dry");
	*zc_sim_param_rapide = true;
	check(sonde() == 0, "sonde acceptée");
	if (!psy)
		return;
	regs(0x51, 0x83, 0x00);
	tour("branchement");
	tour("tour suivant");
	check(lire(POWER_SUPPLY_PROP_VOLTAGE_MAX) == 5000000, "dry : 5 V (rien d'obtenu)");
	retrait();
	propre("rapide-dry", true);
}

static void sc_pd_rapide(void)
{
	int n0;

	depart("pd-rapide : reel, rapide=1, interruption, source PD 5 V 3 A et 9 V 2 A", "reel");
	*zc_sim_param_rapide = true;
	avec_interruption();
	cc.pdo[0] = PDO_FIXE(5000, 3000);
	cc.pdo[1] = PDO_FIXE(9000, 2000);
	cc.npdo = 2;
	cc.sel = 1;
	check(sonde() == 0, "sonde acceptée");
	if (!psy)
		return;
	tour("premier tour");
	regs(0x71, 0x00, 0x10);
	sim_set(0x25, 0x04, 0x40);
	fil("contrat PD (PSRDY)");
	tour("contrat PD");
	check(!strcmp(chg_journal, "V5000 I3000 C2350 I500 V9000 I1666 "),
	      "contrat 5 V puis montée : 3 000, 500 mA, demande, 9 V 1 666 (%s)", chg_journal);
	check(lire(POWER_SUPPLY_PROP_VOLTAGE_MAX) == 9000000, "contrat 9 V publié");
	/* la source refuse la seconde fois : hard reset après la demande */
	check(viser(5000000, "retour à 5 V") == 0 && lire(POWER_SUPPLY_PROP_VOLTAGE_MAX) == 5000000, "retour à 5 V par voltage_max");
	cc.renegocie = true;
	check(viser(9000000, "9 V, la source renégocie") == 0, "demande 9 V acceptée, contrat en cours");
	sim_set(0x25, 0x0c, 0x16);	/* PDMsg HARDRESET_RECEIVED */
	sim_set(0x25, 0x04, 0x80);
	fil("hard reset après la demande");
	tour("hard reset");
	cc.sel = 1;
	sim_set(0x25, 0x0d, 0x10);
	sim_set(0x25, 0x04, 0x40);
	fil("contrat 5 V après le hard reset");
	tour("contrat 5 V");
	n0 = cc.ncmd;
	check(viser(9000000, "9 V juste après le hard reset") == -EAGAIN && cc.ncmd == n0,
	      "hard reset après notre demande : plus de demande pendant une minute (-EAGAIN)");
	jiffies += 60001;
	cc.renegocie = false;
	check(viser(9000000, "9 V une minute après") == 0, "une minute après : demande permise");
	check(viser(5000000, "5 V") == 0 && viser(9000000, "4e demande de 9 V") == -EAGAIN,
	      "trois demandes de 9 V par branchement, pas plus (-EAGAIN)");
	retrait();
	propre("pd-rapide", false);
}

static void sc_repli(void)
{
	depart("repli : reel, DCP qui décroche (sans PD)", "reel");
	check(sonde() == 0, "sonde acceptée");
	if (!psy)
		return;
	regs(0x51, 0x83, 0x00);
	tour("branchement");
	for (int k = 0; k < 4; k++)
		notif->notifier_call(notif, PSY_EVENT_PROP_CHANGED, &chg);
	tour("4 changements du chargeur juste après le branchement");
	check(lire(POWER_SUPPLY_PROP_CURRENT_MAX) == 1800000, "juste après le branchement : pas de repli (le chargeur se pose)");
	jiffies += 3000;
	for (int k = 0; k < 3; k++)
		notif->notifier_call(notif, PSY_EVENT_PROP_CHANGED, &chg);
	tour("3 changements");
	check(lire(POWER_SUPPLY_PROP_CURRENT_MAX) == 1800000, "3 changements en 5 s : rien");
	notif->notifier_call(notif, PSY_EVENT_PROP_CHANGED, &chg);
	tour("4e changement");
	check(lire(POWER_SUPPLY_PROP_CURRENT_MAX) == 1700000 && fin_journal("I1700 "),
	      "4 changements en 5 s : entrée 1 700 mA (B0 : 100 mA de moins) (%s)", chg_journal);
	jiffies += 3000;
	for (int k = 0; k < 4; k++)
		notif->notifier_call(notif, PSY_EVENT_PROP_CHANGED, &chg);
	tour("encore 4");
	check(lire(POWER_SUPPLY_PROP_CURRENT_MAX) == 1600000, "encore : 1 600 mA");
	regs(0x00, 0x00, 0x00);
	tour("débranché");
	regs(0x51, 0x83, 0x00);
	tour("rebranché");
	check(lire(POWER_SUPPLY_PROP_CURRENT_MAX) == 1800000, "rebranché : plafond oublié, 1 800 mA");
	retrait();
	propre("repli", false);
}

static void sc_sans_chargeur(void)
{
	depart("sans-chargeur : reel, rapide=1, chargeur du noyau absent", "reel");
	*zc_sim_param_rapide = true;
	chg_la = false;
	check(sonde() == 0, "sonde acceptée");
	if (!psy)
		return;
	regs(0x51, 0x83, 0x00);
	tour("branchement");
	check(cc.ncmd == 1, "pas de montée sans le chargeur du noyau (seulement FW_AUTOIBUS)");
	check(viser(9000000, "9 V sans chargeur") == -EPERM, "9 V demandé sans chargeur : refusé (-EPERM)");
	check(chg_nset == 0, "rien donné");
	retrait();
	propre("sans-chargeur", false);
}

/* ---------- 0.6, lot M5 : le mode alterné DisplayPort ---------- */
static unsigned long dp_recu[16];
static int dp_n;
static int dp_note(struct notifier_block *nb, unsigned long e, void *data)
{
	(void)nb;
	(void)data;
	if (dp_n < 16)
		dp_recu[dp_n] = e;
	dp_n++;
	return NOTIFY_OK;
}
static void mets32(u8 *b, u32 v)
{
	b[0] = v;
	b[1] = v >> 8;
	b[2] = v >> 16;
	b[3] = v >> 24;
}
/* une réponse VDM du partenaire : en-tête VDM (octets 3-6), VDO (7…) */
static void vdm(u8 id, u32 hdr, u32 vdo0, u32 vdo2)
{
	mets32(&cc.vdm[id][3], hdr);
	mets32(&cc.vdm[id][7], vdo0);
	mets32(&cc.vdm[id][15], vdo2);
}
static void evt(unsigned int reg, u8 v, const char *phase)
{
	sim_set(0x25, reg, v);
	fil(phase);
	tour(phase);
}
static unsigned long dernier(void)
{
	return dp_n ? dp_recu[(dp_n - 1) % 16] : 99;
}

/* un dock DisplayPort : nous sommes puits (il fournit le courant) et DFP */
static void sc_dp(void)
{
	struct notifier_block nb = { .notifier_call = dp_note };
	int n0;

	depart("dp : reel, dp=1, interruption, dock DisplayPort (nous : puits et DFP)", "reel");
	*zc_sim_param_dp = true;
	avec_interruption();
	cc.pdo[0] = PDO_FIXE(5000, 3000);
	cc.npdo = 1;
	cc.sel = 1;
	vdm(0x01, 0xff008041, 0x000004e8, 0x12340000);	/* identité : VID 04e8, PID 1234 */
	vdm(0x02, 0xff008042, 0xff010000, 0);		/* SVID : DisplayPort */
	vdm(0x03, 0xff018143, 0x000c0045, 0);		/* mode : UFP_D, prise, broches C et D */
	vdm(0x04, 0xff018144, 0, 0);			/* entrée : DisplayPort */
	vdm(0x10, 0xff018150, 0x00000082, 0);		/* état : UFP_D connecté, HPD haut */
	vdm(0x11, 0xff018151, 0, 0);			/* configuration acceptée */
	vdm(0x06, 0xff018146, 0x00000182, 0);		/* attention : HPD haut, IRQ_HPD */
	dp_n = 0;
	check(sonde() == 0, "sonde acceptée");
	if (!psy)
		return;
	check(zb1lte_dp_port_register_notifier(&nb) == 0 && dp_n == 1 && dernier() == 0,
	      "contrat : inscription, l'état courant tout de suite (rien : 0)");
	tour("premier tour");
	regs(0x71, 0x00, 0x90);		/* puits, Rp 3 A ; PSRDY et DFP */
	evt(0x04, 0x40, "contrat PD, nous DFP");
	check(cc.nvdm_req == 1 && cc.vdm_req[0] == 0xff008001, "Discover Identity demandée une fois (%d, %08x)",
	      cc.nvdm_req, cc.vdm_req[0]);
	evt(0x03, 0x01, "un autre évènement CC");
	check(cc.nvdm_req == 1, "pas de seconde découverte");
	evt(0x05, 0x01, "VDM : identité");
	evt(0x05, 0x02, "VDM : SVID");
	n0 = cc.nvdm_req;
	evt(0x05, 0x04, "VDM : modes");
	check(cc.nvdm_req == n0 + 1 && cc.vdm_req[n0] == 0xff018104, "mode DisplayPort : entrée demandée (%08x)",
	      cc.vdm_req[n0]);
	evt(0x05, 0x08, "VDM : entrée");
	n0 = cc.nvdm_req;
	evt(0x04, 0x04, "PD : état DP (UFP_D, HPD haut)");
	check(cc.nvdm_req == n0 + 1 && cc.vdm_req[n0] == 0xff018111 && sim_get(0x25, 0x27) == 0x06 &&
	      sim_get(0x25, 0x28) == 0x04, "configuration demandée : UFP_D, broches C (quatre voies)");
	check(dernier() == 0xa, "contrat : HPD haut, broches C choisies (quatre voies), pas encore configuré (%lx)", dernier());
	evt(0x04, 0x08, "PD : configuration");
	check(dernier() == 0xb, "contrat : configuré, HPD, quatre voies (%lx)", dernier());
	evt(0x04, 0x10, "PD : attention (IRQ_HPD)");
	check(dernier() == 0xf, "contrat : l'IRQ_HPD transmise (%lx)", dernier());
	regs(0x00, 0x00, 0x00);
	evt(0x03, 0x01, "débranché");
	check(dernier() == 0, "débranché : contrat à 0 (%lx)", dernier());
	for (int k = 0; k < cc.ncmd && k < 32; k++)
		if (cc.ops[k] != 0x57 && cc.ops[k] != 0x30 && cc.ops[k] != 0x48 && cc.ops[k] != 0x4b) {
			check(false, "opcode inattendu 0x%02x", cc.ops[k]);
			break;
		}
	zb1lte_dp_port_unregister_notifier(&nb);
	retrait();
	propre("dp", false);
}

/* dp=0 : les mêmes évènements, aucun échange VDM */
static void sc_dp_coupe(void)
{
	struct notifier_block nb = { .notifier_call = dp_note };

	depart("dp-coupe : reel, dp=0 (défaut), dock DisplayPort", "reel");
	avec_interruption();
	cc.pdo[0] = PDO_FIXE(5000, 3000);
	cc.npdo = 1;
	cc.sel = 1;
	dp_n = 0;
	check(sonde() == 0, "sonde acceptée");
	if (!psy)
		return;
	zb1lte_dp_port_register_notifier(&nb);
	tour("premier tour");
	regs(0x71, 0x00, 0x90);
	evt(0x04, 0x40, "contrat PD, nous DFP");
	evt(0x05, 0x0f, "VDM");
	evt(0x04, 0x1c, "PD : DP");
	check(cc.nvdm_req == 0, "dp=0 : aucune requête VDM");
	for (int k = 0; k < cc.ncmd && k < 32; k++)
		if (cc.ops[k] == 0x48 || cc.ops[k] == 0x4b) {
			check(false, "dp=0 : opcode VDM 0x%02x envoyé", cc.ops[k]);
			break;
		}
	check(dp_n == 1 && dernier() == 0, "dp=0 : le contrat reste à 0");
	zb1lte_dp_port_unregister_notifier(&nb);
	retrait();
	propre("dp-coupe", false);
}

/* ---------- vague 2, lot 1 : le rôle hôte ---------- */
static int ops_de(u8 op)
{
	int n = 0;

	for (int k = 0; k < cc.ncmd && k < 32; k++)
		n += cc.ops[k] == op;
	return n;
}

static void sc_hote(void)
{
	static const unsigned int init_w[][2] = {
		{ 0x0e, 0x04 }, { 0x0f, 0x20 }, { 0x10, 0x00 }, { 0x11, 0xf0 },
		{ 0x21, 0x57 }, { 0x22, 0x01 }, { 0x41, 0x00 },
		{ 0x21, 0x54 }, { 0x22, 0x00 }, { 0x41, 0x00 },
		{ 0x21, 0x55 }, { 0x22, 0x03 }, { 0x41, 0x00 },
	};

	depart("hote : reel, hote=1, interruption, une clé USB", "reel");
	*zc_sim_param_hote = true;
	avec_interruption();
	check(sonde() == 0, "sonde acceptée");
	if (!psy)
		return;
	ecrits("sonde : masques, FW_AUTOIBUS, FACTORY_TEST [0x00], SET_ALTMODE [0x03] (B0)", init_w, 13);
	tour("premier tour");
	regs(0x02, 0x00, 0x00);		/* CCStat 2 : nous sommes la source */
	evt(0x03, 0x01, "une clé USB branchée");
	check(otg_on == 1 && otg_etat, "VBUS demandé au chargeur (OTG)");
	check(ops_de(0x06) == 1 && sim_get(0x25, 0x22) == 0x09, "CTRL1_W [0x09] : D+/D- vers l'USB");
	check(role_etat == USB_ROLE_HOST, "commutateur de rôle USB : hôte");
	check(lire(POWER_SUPPLY_PROP_ONLINE) == 0, "online 0 : ce n'est pas une alimentation");
	evt(0x03, 0x01, "un autre évènement, toujours source");
	check(otg_n == 1, "pas de seconde demande de VBUS");
	regs(0x00, 0x00, 0x00);
	evt(0x03, 0x01, "clé retirée");
	check(otg_off == 1 && !otg_etat && role_etat == USB_ROLE_DEVICE, "retirée : VBUS coupé, rôle périphérique");

	/* -EBUSY : un VBUS d'avant qui tombe ; redemandé toutes les 100 ms */
	otg_occupe = 2;
	regs(0x02, 0x00, 0x00);
	evt(0x03, 0x01, "branchée, chargeur occupé");
	check(!otg_etat && en_attente[3], "-EBUSY : redemande planifiée");
	travail(3, "100 ms");
	check(!otg_etat && en_attente[3], "encore -EBUSY : redemande");
	travail(3, "200 ms");
	check(otg_etat && !en_attente[3], "troisième essai : VBUS fourni");

	/* hard reset en source : coupé, puis rendu après 760 ms */
	sim_set(0x25, 0x0c, 0x16);
	evt(0x04, 0x80, "hard reset (PDMsg 0x16)");
	check(!otg_etat && en_attente[3], "hard reset : VBUS coupé, rendu plus tard");
	travail(3, "760 ms");
	check(otg_etat, "VBUS rendu");
	sim_set(0x25, 0x0c, 0x18);
	evt(0x04, 0x80, "PDMsg VBUS_TURN_OFF");
	check(!otg_etat, "VBUS_TURN_OFF : coupé");
	regs(0x00, 0x00, 0x00);
	evt(0x03, 0x01, "retirée");

	/* toujours occupé : dix essais, puis abandon */
	otg_occupe = -1;
	regs(0x02, 0x00, 0x00);
	evt(0x03, 0x01, "branchée, chargeur toujours occupé");
	for (int k = 0; k < 12 && en_attente[3]; k++)
		travail(3, "essai");
	check(!otg_etat && !en_attente[3] && otg_n >= 10, "dix essais au plus, puis abandon (%d appels)", otg_n);
	otg_occupe = 0;
	regs(0x00, 0x00, 0x00);
	evt(0x03, 0x01, "retirée");

	/* retrait avec VBUS fourni */
	regs(0x02, 0x00, 0x00);
	evt(0x03, 0x01, "branchée");
	check(otg_etat, "VBUS fourni");
	retrait();
	check(!otg_etat && role_etat == USB_ROLE_DEVICE, "retrait du pilote : VBUS coupé, rôle rendu");
	propre("hote", false);

	depart("hote-sans-commutateur : pas de lien de rôle USB dans l'arbre", "reel");
	*zc_sim_param_hote = true;
	role_la = false;
	avec_interruption();
	check(sonde() == 0, "sonde acceptée");
	tour("premier tour");
	regs(0x02, 0x00, 0x00);
	evt(0x03, 0x01, "branchée");
	check(otg_etat && role_n == 0, "VBUS seulement, aucun rôle posé");
	retrait();

	depart("hote-coupe : reel, hote=0 (défaut)", "reel");
	avec_interruption();
	check(sonde() == 0, "sonde acceptée");
	tour("premier tour");
	regs(0x02, 0x00, 0x00);
	evt(0x03, 0x01, "branchée");
	check(otg_n == 0 && ops_de(0x54) == 0 && ops_de(0x55) == 0 && ops_de(0x06) == 0 && role_n == 0,
	      "hote=0 : ni VBUS, ni commande de l'hôte, ni rôle");
	retrait();

	depart("hote-dry : dry, hote=1", "dry");
	*zc_sim_param_hote = true;
	avec_interruption();
	check(sonde() == 0, "sonde acceptée");
	regs(0x02, 0x00, 0x00);
	tour("branchée");
	check(otg_n == 0 && role_n == 0, "dry : ni VBUS ni rôle");
	retrait();
	propre("hote-dry", true);
}

/* ---------- vague 2, lot 2 : la revue du shell 11 ---------- */
static void sc_revue11(void)
{
	depart("revue11 R13-1 : offre PD en cours hostile (0 mV, puis 20 V)", "reel");
	avec_interruption();
	cc.pdo[0] = 0x0000012c;		/* fixe, 0 mV, 3 A */
	cc.pdo[1] = PDO_FIXE(9000, 2000);
	cc.npdo = 2;
	cc.sel = 1;
	check(sonde() == 0, "sonde acceptée");
	if (!psy)
		return;
	tour("premier tour");
	regs(0x71, 0x00, 0x10);
	evt(0x04, 0x40, "contrat sur l'offre à 0 mV");
	check(lire(POWER_SUPPLY_PROP_USB_TYPE) == POWER_SUPPLY_USB_TYPE_PD && lire(POWER_SUPPLY_PROP_CURRENT_MAX) == 3000000 &&
	      lire(POWER_SUPPLY_PROP_VOLTAGE_MAX) == 5000000,
	      "R13-1 : offre à 0 mV : pas de division par zéro ; type PD, courant de Rp (3 A), source 5 V");
	cc.pdo[0] = 0x0006412c;		/* fixe, 20 V, 3 A */
	sim_set(0x25, 0x0d, 0x00);
	evt(0x04, 0x40, "PSRDY retombé");
	sim_set(0x25, 0x0d, 0x10);
	evt(0x04, 0x40, "contrat sur l'offre à 20 V");
	check(lire(POWER_SUPPLY_PROP_VOLTAGE_MAX) == 5000000 && !strstr(chg_journal, "V20000"),
	      "R13-1 : offre en cours à 20 V : jamais donnée au chargeur (%s)", chg_journal);
	retrait();

	depart("revue11 R13-6 : 9 V demandé à la main, batterie à 45 °C", "reel");
	check(sonde() == 0, "sonde acceptée");
	regs(0x51, 0x83, 0x00);
	tour("DCP");
	zbat.dixiemes = 450;
	check(viser(9000000, "9 V à la main, batterie 45,0 °C") == -EPERM && cc.ncmd == 1,
	      "R13-6 : refusé (-EPERM), aucune commande AFC (la règle des 38 °C vaut aussi à la main)");
	zbat.dixiemes = 250;
	retrait();

	depart("revue11 R13-7 : nos propres écritures au chargeur ne sont pas des décrochages", "reel");
	check(sonde() == 0, "sonde acceptée");
	regs(0x51, 0x83, 0x00);
	tour("DCP, 1 800 mA");
	jiffies += 3000;
	regs(0x71, 0x83, 0x00);
	tour("Rp 3 A : 3 000 mA donnés au chargeur");
	for (int k = 0; k < 4; k++)
		notif->notifier_call(notif, PSY_EVENT_PROP_CHANGED, &chg);
	tour("4 changements dans la seconde de notre écriture");
	check(lire(POWER_SUPPLY_PROP_CURRENT_MAX) == 3000000, "R13-7 : pas de repli (ce sont nos changements)");
	jiffies += 1100;
	for (int k = 0; k < 4; k++)
		notif->notifier_call(notif, PSY_EVENT_PROP_CHANGED, &chg);
	tour("4 changements plus tard");
	check(lire(POWER_SUPPLY_PROP_CURRENT_MAX) == 2900000, "après : un vrai décrochage replie toujours (2 900 mA)");
	retrait();
}

static void sc_refus(void)
{
	depart("refus : mode inconnu", "ecrire");
	check(sonde() == -EINVAL, "mode=ecrire refusé (-EINVAL)");
	check(psy == NULL, "rien d'inscrit");
	propre("refus", true);
}

int main(int argc, char **argv)
{
	const char *s = argc > 1 ? argv[1] : "";

	setvbuf(stdout, NULL, _IONBF, 0);
	if (!strcmp(s, "releve-cable"))
		sc_releve(true);
	else if (!strcmp(s, "releve-sans-cable"))
		sc_releve(false);
	else if (!strcmp(s, "sources"))
		sc_sources();
	else if (!strcmp(s, "dry-demandes"))
		sc_dry_demandes();
	else if (!strcmp(s, "reel-pd"))
		sc_reel_pd();
	else if (!strcmp(s, "reel-afc"))
		sc_reel_afc();
	else if (!strcmp(s, "reel-refus"))
		sc_reel_refus();
	else if (!strcmp(s, "sans-reponse"))
		sc_sans_reponse();
	else if (!strcmp(s, "refus"))
		sc_refus();
	else if (!strcmp(s, "irq"))
		sc_irq();
	else if (!strcmp(s, "rapide"))
		sc_rapide();
	else if (!strcmp(s, "rapide-dry"))
		sc_rapide_dry();
	else if (!strcmp(s, "pd-rapide"))
		sc_pd_rapide();
	else if (!strcmp(s, "repli"))
		sc_repli();
	else if (!strcmp(s, "sans-chargeur"))
		sc_sans_chargeur();
	else if (!strcmp(s, "dp"))
		sc_dp();
	else if (!strcmp(s, "dp-coupe"))
		sc_dp_coupe();
	else if (!strcmp(s, "hote"))
		sc_hote();
	else if (!strcmp(s, "revue11"))
		sc_revue11();
	else {
		fprintf(stderr, "scénario inconnu : %s\n", s);
		return 2;
	}
	printf("\nBILAN %s : %d ok, %d KO\n", s, nok, nko);
	return nko ? 1 : 0;
}

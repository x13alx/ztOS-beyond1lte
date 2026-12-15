// SPDX-License-Identifier: GPL-2.0-only
/*
 * sim-w7.c : simulation de l'écriture W7 du socle, la RTC du S2MPS19 tenue
 * par le noyau (docs/versions/06-socle.md section 20). VRAI code, inclus sans
 * modification :
 *   - RTC_C : drivers/rtc/rtc-s5m.c de Linux 7.3.7 après
 *     scripts/patch-rtc-s5m-s2mps19.py (sonde, heure, alarme) ;
 *   - SEC_ACPM_C : notre sec-acpm.c (7.3.7 + patch-sec-s2mps19.py +
 *     patch-rtc-s5m-s2mps19.py) : fonctions du bus, tables du regmap « rtc » ;
 *   - ACPM_PMIC_C : exynos-acpm-pmic.c après patch-acpm-exynos9820.py : le
 *     codage des commandes, avec les variantes du 9820 (mot 3 à 0).
 * Le regmap est réduit (kstub-rtc.h) ; acpm_do_xfer est un modèle du PMIC :
 * blocs common, pmic et rtc ; RUDR copie l'heure courante dans les registres,
 * WUDR l'inverse, AUDR arme l'alarme ; les trois bits s'effacent seuls.
 * Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include "kstub-rtc.h"
#include <linux/mfd/samsung/s2mps19.h>
#include <stdarg.h>

/* --- modèle du PMIC --- */
static u8 blk[3][256];
static u8 heure[7], alarme[7];		/* compteur et alarme armée (7 octets, SEC..YEAR) */
static int ncmd, nfaute, necrit;
static int ecrits[3][256];
static unsigned long attente_us;
static const char *etape_nom = "-";

ktime_t ktime_get(void) { return 123456; }	/* visible si un mot 3 n'est pas mis à 0 */
void sim_attend(unsigned long us) { attente_us += us; printf("ATTEND %lu us\n", us); }
static void etape(const char *e) { etape_nom = e; printf("== %s\n", e); }
static void faute(const char *m) { nfaute++; printf("FAUTE  %s  [%s]\n", m, etape_nom); }

struct acpm_xfer;
void acpm_set_xfer(struct acpm_xfer *xfer, u32 *cmd, size_t cmdcnt, unsigned int chan, bool response);
int acpm_do_xfer(struct acpm_handle *handle, const struct acpm_xfer *xfer);

#include ACPM_PMIC_C

void acpm_set_xfer(struct acpm_xfer *xfer, u32 *cmd, size_t cmdcnt, unsigned int chan, bool response)
{
	xfer->txd = cmd;
	xfer->txcnt = cmdcnt;
	xfer->acpm_chan_id = chan;
	if (response) {
		xfer->rxd = cmd;
		xfer->rxcnt = cmdcnt;
	}
}

static const char *const fn[] = { "READ", "WRITE", "UPDATE", "BULK_READ", "BULK_WRITE" };
static const char *const bloc[] = { "common", "pmic", "rtc" };

/* ce que fait la RTC quand un bit de UPDATE est posé */
static void udr(void)
{
	u8 *u = &blk[2][S2MPS19_RTC_UPDATE];

	if (*u & 0x01)
		memcpy(&blk[2][S2MPS19_RTC_SEC], heure, 7);
	if (*u & 0x02)
		memcpy(heure, &blk[2][S2MPS19_RTC_SEC], 7);
	if (*u & 0x10)
		memcpy(alarme, &blk[2][S2MPS19_RTC_A0SEC], 7);
	*u &= ~0x13;
}

static void ecrit(unsigned int t, unsigned int r, u8 v)
{
	blk[t][r] = v;
	ecrits[t][r]++;
	necrit++;
	if (t == 2 && r == S2MPS19_RTC_UPDATE)
		udr();
}

int acpm_do_xfer(struct acpm_handle *handle, const struct acpm_xfer *x)
{
	u32 *c = (u32 *)x->txd;	/* la réponse revient dans le même tampon (acpm_set_xfer) */
	unsigned int t = FIELD_GET(ACPM_PMIC_TYPE, c[0]), r = FIELD_GET(ACPM_PMIC_REG, c[0]);
	unsigned int sp = FIELD_GET(ACPM_PMIC_CHANNEL, c[0]), f = FIELD_GET(ACPM_PMIC_FUNC, c[1]);
	unsigned int v = FIELD_GET(ACPM_PMIC_VALUE, c[1]), m = FIELD_GET(ACPM_PMIC_MASK, c[1]), i;
	u32 w2 = c[2], w3 = c[3];

	(void)handle;
	ncmd++;
	printf("CMD    canal %u w0=0x%08x w1=0x%08x w2=0x%08x w3=0x%08x : %s %s 0x%02x", x->acpm_chan_id,
	       c[0], c[1], w2, w3, f < 5 ? fn[f] : "?", t < 3 ? bloc[t] : "?", r);
	if (t > 2 || f > 4 || sp != 0 || x->acpm_chan_id != 2) {
		printf("\n");
		faute("commande inattendue (bloc, fonction, SPEEDY ou canal)");
		c[1] = FIELD_PREP(ACPM_PMIC_RETURN, 2);
		return 0;
	}
	if (f <= ACPM_PMIC_UPDATE && w3 != 0)
		faute("mot 3 non nul (l'heure du noyau) dans une commande simple");
	switch (f) {
	case ACPM_PMIC_READ:
		printf(" -> 0x%02x\n", blk[t][r]);
		c[1] = FIELD_PREP(ACPM_PMIC_VALUE, blk[t][r]);
		break;
	case ACPM_PMIC_WRITE:
		printf(" <- 0x%02x\n", v);
		ecrit(t, r, v);
		c[1] = 0;
		break;
	case ACPM_PMIC_UPDATE:
		printf(" valeur 0x%02x masque 0x%02x : 0x%02x", v, m, blk[t][r]);
		ecrit(t, r, (blk[t][r] & ~m) | (v & m));
		printf(" -> 0x%02x\n", blk[t][r]);
		c[1] = 0;
		break;
	case ACPM_PMIC_BULK_READ:
		printf(" x%u ->", v);
		c[2] = c[3] = 0;
		for (i = 0; i < v; i++) {
			printf(" %02x", blk[t][r + i]);
			c[2 + i / 4] |= (u32)blk[t][r + i] << (8 * (i % 4));
		}
		printf("\n");
		c[1] = 0;
		break;
	case ACPM_PMIC_BULK_WRITE:
		printf(" x%u <-", v);
		for (i = 0; i < v; i++) {
			u8 b = (i < 4 ? w2 : w3) >> (8 * (i % 4));

			printf(" %02x", b);
			ecrit(t, r + i, b);
		}
		printf("\n");
		c[1] = 0;
		break;
	}
	return 0;
}

/* --- ce que sec-acpm.c référence sans que la simulation l'appelle --- */
const void *device_get_match_data(struct device *dev) { (void)dev; return NULL; }
void *devm_kzalloc(struct device *d, size_t n, gfp_t g) { (void)d; (void)g; return calloc(1, n); }
int dev_err_probe(struct device *d, int e, const char *f, ...)
{
	va_list ap;

	(void)d;
	printf("REFUS  (%d) ", e);
	va_start(ap, f);
	vprintf(f, ap);
	va_end(ap);
	return e;
}
void *dev_err_cast_probe(struct device *d, const void *p, const char *f, ...) { (void)d; (void)f; return (void *)p; }
void *dev_err_ptr_probe(struct device *d, int e, const char *f, ...) { (void)d; (void)f; return ERR_PTR(e); }
struct regmap *devm_regmap_init(struct device *d, const struct regmap_bus *b, void *c, const struct regmap_config *cfg)
{ (void)d; (void)b; (void)c; (void)cfg; return NULL; }
int regmap_attach_dev(struct device *d, struct regmap *m, const struct regmap_config *c) { (void)d; (void)m; (void)c; return 0; }
int platform_get_irq(struct platform_device *p, unsigned int n) { (void)p; (void)n; return 1; }
bool device_property_read_bool(struct device *d, const char *n) { (void)d; (void)n; return false; }
int devm_device_init_wakeup(struct device *d) { (void)d; return 0; }
struct acpm_handle *devm_acpm_get_by_node(struct device *d, struct device_node *n) { (void)d; (void)n; return NULL; }
const struct dev_pm_ops sec_pmic_pm_ops;
int sec_pmic_probe(struct device *d, int t, unsigned int irq, struct regmap *r, struct i2c_client *c)
{ (void)d; (void)t; (void)irq; (void)r; (void)c; return 0; }
void sec_pmic_shutdown(struct device *d) { (void)d; }

#include SEC_ACPM_C

/* --- regmap réduit : tables vérifiées, chaque accès par le vrai bus --- */
struct regmap { const struct regmap_config *cfg; struct sec_pmic_acpm_bus_context *ctx; };

static bool dans(const struct regmap_access_table *t, unsigned int r)
{
	unsigned int i;

	if (!t)
		return true;
	for (i = 0; i < t->n_no_ranges; i++)
		if (r >= t->no_ranges[i].range_min && r <= t->no_ranges[i].range_max)
			return false;
	for (i = 0; i < t->n_yes_ranges; i++)
		if (r >= t->yes_ranges[i].range_min && r <= t->yes_ranges[i].range_max)
			return true;
	return false;
}
static bool lisible(struct regmap *m, unsigned int r) { return r <= m->cfg->max_register && dans(m->cfg->rd_table, r); }
static bool inscriptible(struct regmap *m, unsigned int r) { return r <= m->cfg->max_register && dans(m->cfg->wr_table, r); }
static int refuse(struct regmap *m, const char *quoi, unsigned int r, int e)
{
	char b[96];

	snprintf(b, sizeof(b), "regmap « %s » : %s 0x%02x hors de la table", m->cfg->name, quoi, r);
	faute(b);
	return e;
}

int regmap_read(struct regmap *m, unsigned int reg, unsigned int *val)
{
	u8 rb = reg, v = 0;
	int ret;

	if (!lisible(m, reg))
		return refuse(m, "lecture", reg, -EIO);
	ret = sec_pmic_acpm_regmap_bus.read(m->ctx, &rb, 1, &v, 1);
	*val = v;
	return ret;
}
int regmap_bulk_read(struct regmap *m, unsigned int reg, void *val, size_t count)
{
	u8 rb = reg;
	size_t i;

	for (i = 0; i < count; i++)
		if (!lisible(m, reg + i))
			return refuse(m, "lecture", reg + i, -EIO);
	return sec_pmic_acpm_regmap_bus.read(m->ctx, &rb, 1, val, count);
}
int regmap_raw_write(struct regmap *m, unsigned int reg, const void *val, size_t len)
{
	u8 b[16];
	size_t i;

	for (i = 0; i < len; i++)
		if (!inscriptible(m, reg + i))
			return refuse(m, "écriture", reg + i, -EINVAL);
	b[0] = reg;
	memcpy(b + 1, val, len);
	return sec_pmic_acpm_regmap_bus.write(m->ctx, b, len + 1);
}
int regmap_write(struct regmap *m, unsigned int reg, unsigned int val)
{
	u8 v = val;

	return regmap_raw_write(m, reg, &v, 1);
}
int regmap_update_bits(struct regmap *m, unsigned int reg, unsigned int mask, unsigned int val)
{
	if (!inscriptible(m, reg))
		return refuse(m, "écriture", reg, -EINVAL);
	return sec_pmic_acpm_regmap_bus.reg_update_bits(m->ctx, reg, mask, val);
}

/* --- appareils --- */
static struct acpm_ops ops;
static struct acpm_handle handle = { .ops = &ops };
static struct sec_pmic_acpm_shared_bus_context shared;
static struct sec_pmic_acpm_bus_context ctx_pmic = { .shared = &shared, .type = SEC_PMIC_ACPM_ACCESSTYPE_PMIC };
static struct sec_pmic_acpm_bus_context ctx_rtc = { .shared = &shared, .type = SEC_PMIC_ACPM_ACCESSTYPE_RTC };
static struct regmap map_pmic, map_rtc;
static struct sec_pmic_dev pmic;
static struct platform_device parent_pdev, rtc_pdev;
static struct rtc_device rtcdev;
static const struct platform_device_id id_rtc = { "s2mps19-rtc", S2MPS19 };

struct regmap *dev_get_regmap(struct device *dev, const char *name)
{ return dev == &parent_pdev.dev && !strcmp(name, "rtc") ? &map_rtc : NULL; }
struct i2c_client *devm_i2c_new_dummy_device(struct device *d, struct i2c_adapter *a, u16 addr)
{ (void)d; (void)a; (void)addr; faute("chemin I2C pris"); return ERR_PTR(-ENODEV); }
const struct platform_device_id *platform_get_device_id(struct platform_device *p) { (void)p; return &id_rtc; }
int platform_get_irq_byname_optional(struct platform_device *p, const char *n) { (void)p; return strcmp(n, "alarm") ? -6 : 42; }
bool of_device_is_system_power_controller(const struct device_node *np) { (void)np; return false; }
int devm_request_threaded_irq(struct device *d, unsigned int irq, void *h, irqreturn_t (*t)(int, void *),
			      unsigned long f, const char *n, void *data)
{ (void)d; (void)h; (void)t; (void)f; (void)data; printf("IRQ    %u « %s » demandée (regmap-irq : INT2M bit 2, W7a)\n", irq, n); return 0; }
int devm_register_sys_off_handler(struct device *d, int m, int p, int (*cb)(struct sys_off_data *), void *data)
{ (void)d; (void)m; (void)p; (void)cb; (void)data; faute("gestionnaire de redémarrage déclaré"); return 0; }
struct rtc_device *devm_rtc_allocate_device(struct device *d) { (void)d; memset(&rtcdev, 0, sizeof(rtcdev)); rtcdev.features[0] = 1; return &rtcdev; }
int devm_rtc_register_device(struct rtc_device *r) { printf("INFO   rtc enregistrée, alarme %s\n", r->features[0] & 1 ? "oui" : "non"); return 0; }
void rtc_update_irq(struct rtc_device *r, unsigned long n, unsigned long e) { (void)r; (void)n; (void)e; }

#include RTC_C

/* --- scénario --- */
static void pmic_depart(u8 ctrl, u8 capsel)
{
	static const u8 h0[7] = { 30, 20, 10, 1 << 1, 14, 12, 26 };	/* 2026-12-14 10:20:30, lundi */

	memset(blk, 0, sizeof(blk));
	memset(ecrits, 0, sizeof(ecrits));
	blk[2][S2MPS19_RTC_CTRL] = ctrl;
	blk[2][S2MPS19_RTC_WTSR_SMPL] = 0x93;
	blk[2][S2MPS19_RTC_CAP_SEL] = capsel;
	memcpy(heure, h0, 7);
	memset(alarme, 0, 7);
	ncmd = nfaute = necrit = 0;
}

static void bilan(const char *nom)
{
	printf("BILAN  %s : commandes %d, ecritures %d, fautes %d\n", nom, ncmd, necrit, nfaute);
	ncmd = necrit = 0;
}

static void montre(const char *quoi, const struct rtc_time *t)
{
	printf("HEURE  %s %04d-%02d-%02d %02d:%02d:%02d\n", quoi, t->tm_year + 1900, t->tm_mon + 1,
	       t->tm_mday, t->tm_hour, t->tm_min, t->tm_sec);
}

int main(void)
{
	struct device *d = &rtc_pdev.dev;
	struct rtc_time tm;
	struct rtc_wkalrm a;
	int r, t, i, total = 0;

	setvbuf(stdout, NULL, _IOLBF, 0);
	ops.pmic.read_reg = acpm_pmic_read_reg_exynos9820;
	ops.pmic.bulk_read = acpm_pmic_bulk_read;
	ops.pmic.write_reg = acpm_pmic_write_reg_exynos9820;
	ops.pmic.bulk_write = acpm_pmic_bulk_write;
	ops.pmic.update_reg = acpm_pmic_update_reg_exynos9820;
	shared.acpm = &handle;
	shared.acpm_chan_id = s2mps19_data.acpm_chan_id;
	shared.speedy_channel = s2mps19_data.speedy_channel;
	map_pmic = (struct regmap){ s2mps19_data.regmap_cfg_pmic, &ctx_pmic };
	if (!s2mps19_data.regmap_cfg_rtc) { printf("FAUTE  pas de regmap rtc dans s2mps19_data\n"); return 1; }
	map_rtc = (struct regmap){ s2mps19_data.regmap_cfg_rtc, &ctx_rtc };
	pmic = (struct sec_pmic_dev){ .dev = &parent_pdev.dev, .regmap_pmic = &map_pmic, .device_type = S2MPS19 };
	parent_pdev.dev.drvdata = &pmic;
	rtc_pdev.dev.parent = &parent_pdev.dev;

	etape("1 sonde, RTC du releve (CTRL 0x02, CAP_SEL 0xf0)");
	pmic_depart(0x02, 0xf0);
	r = s5m_rtc_probe(&rtc_pdev);
	printf("SONDE  %d\n", r);
	bilan("sonde");
	if (r)
		return 1;

	etape("2 lecture de l'heure");
	r = s5m_rtc_ops.read_time(d, &tm);
	printf("CODE   %d\n", r);
	montre("lue", &tm);
	bilan("lecture");

	etape("3 ecriture de l'heure (RTC_SYSTOHC) : 2026-12-14 10:21:07");
	tm = (struct rtc_time){ .tm_sec = 7, .tm_min = 21, .tm_hour = 10, .tm_mday = 14, .tm_mon = 11, .tm_year = 126, .tm_wday = 1 };
	r = s5m_rtc_ops.set_time(d, &tm);
	printf("CODE   %d\n", r);
	printf("COMPTEUR %02d:%02d:%02d\n", heure[2], heure[1], heure[0]);
	bilan("ecriture");
	r = s5m_rtc_ops.read_time(d, &tm);
	montre("relue", &tm);
	bilan("relecture");

	etape("4 alarme a 2026-12-15 07:00:00, armee");
	a = (struct rtc_wkalrm){ .enabled = 1, .time = { .tm_sec = 0, .tm_min = 0, .tm_hour = 7, .tm_mday = 15, .tm_mon = 11, .tm_year = 126, .tm_wday = 2 } };
	r = s5m_rtc_ops.set_alarm(d, &a);
	printf("CODE   %d\n", r);
	printf("ALARME armee :");
	for (i = 0; i < 7; i++)
		printf(" %02x", alarme[i]);
	printf("\n");
	bilan("alarme");

	etape("5 lecture de l'alarme, puis alarme en attente (STATUS2 bit 2)");
	r = s5m_rtc_ops.read_alarm(d, &a);
	printf("LUE    code %d, armee %d, en attente %d\n", r, a.enabled, a.pending);
	montre("alarme", &a.time);
	blk[1][S2MPS19_PMIC_STATUS2] = 0x04;
	r = s5m_rtc_ops.read_alarm(d, &a);
	printf("LUE    code %d, armee %d, en attente %d\n", r, a.enabled, a.pending);
	bilan("lecture-alarme");

	etape("6 alarme desarmee");
	r = s5m_rtc_ops.alarm_irq_enable(d, 0);
	printf("CODE   %d\n", r);
	printf("ALARME armee :");
	for (i = 0; i < 7; i++)
		printf(" %02x", alarme[i]);
	printf("\n");
	bilan("desarme");

	/* registres écrits depuis le départ (étapes 1 à 6) */
	printf("ECRITS");
	for (t = 0; t < 3; t++)
		for (i = 0; i < 256; i++)
			if (ecrits[t][i]) {
				printf(" %s:0x%02x", bloc[t], i);
				total += ecrits[t][i];
			}
	printf("\n");
	printf("ATTENTE totale %lu us\n", attente_us);
	printf("FAUTES %d\n", nfaute);

	etape("7 sonde, RTC qui a perdu l'alimentation (CTRL 0x00)");
	pmic_depart(0x00, 0xf0);
	r = s5m_rtc_probe(&rtc_pdev);
	printf("SONDE  %d\n", r);
	bilan("perdue-ctrl");
	etape("8 sonde, CAP_SEL 0x00");
	pmic_depart(0x02, 0x00);
	r = s5m_rtc_probe(&rtc_pdev);
	printf("SONDE  %d\n", r);
	bilan("perdue-capsel");
	etape("9 sonde, mode BCD (CTRL 0x03)");
	pmic_depart(0x03, 0xf0);
	r = s5m_rtc_probe(&rtc_pdev);
	printf("SONDE  %d\n", r);
	bilan("bcd");
	printf("== fin, fautes %d\n", nfaute);
	return 0;
}
